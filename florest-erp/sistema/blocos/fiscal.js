// ---------- Fiscal ----------
function fiscalStatusInfo(status, doc){
  // P1: "processando" com tentativa marcada pela Edge NÃO é necessariamente "em andamento": se o envio já
  // começou e o resultado não foi confirmado, a nota pode ter sido autorizada/denegada. Mostra o estado real.
  const tent = doc && doc.retorno_provedor && doc.retorno_provedor.emissao_tentativa;
  if(status === 'processando' && tent){
    // Migration 041: NFC-e emitida em CONTINGÊNCIA offline (tpEmis=9) — nunca aparece como "Processando" nem como autorizada.
    if(tent.modo === 'contingencia') return tent.situacao === 'desconhecida' ? { texto: 'Contingência — resultado desconhecido', classe: 'status-baixo' } : { texto: 'Contingência — pendente de autorização', classe: 'status-aviso2' };
    // P2: a consulta já confirmou algo que exige o suporte fiscal (divergência, nota cancelada na SEFAZ, denegada confirmada).
    if(tent.conciliacao && FISCAL_ESTADOS_SUPORTE.includes(tent.conciliacao.estado)) return { texto: 'Precisa de análise do suporte', classe: 'status-baixo' };
    if(tent.situacao === 'denegada') return { texto: 'Denegada — consultar', classe: 'status-baixo' };
    if(tent.situacao === 'desconhecida') return { texto: 'Situação desconhecida', classe: 'status-baixo' };
    // "enviando": recente = envio em curso (a Edge espera até 60 s); parado = a Edge foi interrompida durante o envio.
    if(tent.situacao === 'enviando'){
      const idadeMs = doc.atualizado_em ? Date.now() - new Date(doc.atualizado_em).getTime() : Infinity;
      if(idadeMs > 2 * 60 * 1000) return { texto: 'Situação desconhecida', classe: 'status-baixo' };
    }
  }
  if(status === 'autorizada' && doc && doc.tipo_documento === 'nfce' && !doc.xml_conteudo && !doc.xml_url) return { texto: 'Autorizada — XML pendente', classe: 'status-ok' };
  const mapa = {
    nao_emitida: { texto: 'Não emitida', classe: 'status-neutro' },
    processando: { texto: 'Processando', classe: 'status-aviso2' },
    autorizada: { texto: 'Autorizada', classe: 'status-ok' },
    rejeitada: { texto: 'Rejeitada', classe: 'status-baixo' },
    cancelada: { texto: 'Cancelada', classe: 'status-baixo' },
  };
  return mapa[status] || { texto: status, classe: 'status-neutro' };
}
function fiscalTipoLabel(tipo){
  return { nfce: 'NFC-e', nfse: 'NFS-e', nfe: 'NF-e' }[tipo] || tipo;
}

// ---------- Fiscal › Documentos fiscais: pesquisa por filtros (Migration 042) ----------
// A aba abre VAZIA. A lista só aparece depois de "Pesquisar" (8 filtros independentes ou combinados, decididos no banco com RLS/empresa_id).
// As ações fiscais de cada linha (abrir venda, cancelar NFC-e, status) são as mesmas de antes: só a origem da lista mudou.
const FPQ = { args: null, pagina: 0, tam: 50, total: 0, indisponivel: false, req: 0 };
let fiscalVendaReq = 0;
function fpqLimparResultados(limparVenda = true){
  $('tabela-fiscal-body').innerHTML = '';
  $('fiscal-empty').classList.add('hidden');
  $('fpq-pag').classList.add('hidden');
  FPQ.total = 0;
  if(!limparVenda) return; // atualização após ação fiscal preserva a venda que será recarregada
  ++fiscalVendaReq; // invalida também uma abertura de venda ainda em andamento
  fiscalVendaAbertaId = null;
  ['fiscal-venda-msg', 'fiscal-venda-titulo', 'fiscal-venda-sub',
    'fiscal-venda-itens', 'fiscal-venda-documentos', 'fiscal-venda-acoes'].forEach(id => { $(id).innerHTML = ''; });
  $('fiscal-busca-numero').value = '';
  $('fiscal-venda-resultado').classList.add('hidden');
  $('fiscal-venda-teste-ctg').innerHTML = '';
  $('fiscal-venda-teste-ctg').classList.add('hidden');
}
function fpqParseValor(t){
  let s = String(t || '').replace(/R\$/gi, '').replace(/\s/g, '');
  if(!s) return { vazio: true };
  if(s.includes(',')) s = s.replace(/\./g, '').replace(',', '.');
  if(!/^\d+(\.\d{1,2})?$/.test(s)) return { erro: true };
  return { valor: Number(s) };
}
function fpqLerFiltros(){
  const v = (id) => String($(id).value || '').trim();
  const val = fpqParseValor(v('fpq-valor'));
  if(val.erro) return { erro: 'Valor da venda inválido. Use, por exemplo, 150,00.' };
  const a = {
    p_numero_nota: v('fpq-nota') || null, p_numero_venda: v('fpq-venda') || null, p_valor: val.vazio ? null : val.valor,
    p_status: v('fpq-status') || null, p_data_ini: v('fpq-ini') || null, p_data_fim: v('fpq-fim') || null,
    p_cliente: v('fpq-cliente') || null, p_cpf: v('fpq-cpf') || null
  };
  if(a.p_data_ini && a.p_data_fim && a.p_data_ini > a.p_data_fim) return { erro: 'A data inicial não pode ser maior que a data final.' };
  if(Object.values(a).every(x => x === null)) return { erro: 'Informe ao menos um filtro para pesquisar.' };
  return { args: a };
}
function fpqResetar(){
  ++FPQ.req;
  $('btn-fpq-pesquisar').disabled = false;
  ['fpq-nota', 'fpq-venda', 'fpq-valor', 'fpq-status', 'fpq-ini', 'fpq-fim', 'fpq-cliente', 'fpq-cpf'].forEach(id => { $(id).value = ''; });
  FPQ.args = null; FPQ.pagina = 0; FPQ.total = 0;
  fpqLimparResultados();
  $('fpq-msg').innerHTML = '';
  $('fpq-resumo').textContent = 'Use os filtros acima e clique em Pesquisar para listar documentos fiscais.';
}
async function fiscalPesquisar(pagina, silencioso){
  const pag = Math.max(0, Number(pagina) || 0);
  const req = ++FPQ.req;
  const btn = $('btn-fpq-pesquisar');
  fpqLimparResultados(!silencioso || pag !== FPQ.pagina);
  $('fpq-msg').innerHTML = '';
  $('fpq-resumo').textContent = 'Use os filtros acima e clique em Pesquisar para listar documentos fiscais.';
  btn.disabled = false;
  if(!silencioso){
    FPQ.args = null; FPQ.pagina = 0;
    const f = fpqLerFiltros();
    if(f.erro){ $('fpq-msg').innerHTML = `<div class="msg error">${escapeHtml(f.erro)}</div>`; return; }
    FPQ.args = f.args;
  }
  if(!FPQ.args) return;
  const args = { ...FPQ.args }; // filtros desta consulta, independentes de chamadas posteriores
  $('fpq-msg').innerHTML = '';
  $('fpq-resumo').textContent = 'Pesquisando documentos fiscais...';
  btn.disabled = true;
  try {
    const { data, error } = await supabase.rpc('fiscal_documentos_pesquisar', { ...args, p_limite: FPQ.tam, p_offset: pag * FPQ.tam });
    if(req !== FPQ.req) return;
    if(error){
      $('fpq-msg').innerHTML = `<div class="msg error">${escapeHtml(ctgFuncaoAusente(error) ? 'A pesquisa de documentos fiscais ainda não foi instalada no banco (Migration 042).' : ctgMsgErro(error))}</div>`;
      return;
    }
    const ids = (data && data.ids) || [];
    const semDoc = (data && data.vendas_sem_documento) || [];
    const total = Number((data && data.total) || 0);
    let lista = [];
    if(ids.length){
      const empresaId = await obterEmpresaId();
      if(req !== FPQ.req) return;
      const { data: docs, error: e2 } = await supabase.from('documentos_fiscais').select('*, vendas(numero_venda, clientes(nome))').eq('empresa_id', empresaId).in('id', ids);
      if(req !== FPQ.req) return;
      if(e2){ $('fpq-msg').innerHTML = `<div class="msg error">${escapeHtml(e2.message)}</div>`; return; }
      const porId = new Map((docs || []).map(d => [d.id, d]));
      lista = ids.map(id => porId.get(id)).filter(Boolean);       // mantém a ordem decidida pelo banco (mais recentes primeiro)
    }
    FPQ.total = total; FPQ.pagina = pag;
    fiscalRenderLinhas(lista, pag === 0 ? semDoc : []);
    const ini = FPQ.total ? pag * FPQ.tam + 1 : 0, fim = pag * FPQ.tam + lista.length;
    $('fpq-resumo').textContent = FPQ.total || semDoc.length
      ? `${FPQ.total} documento(s) encontrado(s)${FPQ.total ? ' — exibindo ' + ini + ' a ' + fim : ''}${semDoc.length && pag === 0 ? ' · ' + semDoc.length + ' venda(s) sem documento fiscal' : ''}.`
      : 'Nenhum documento encontrado.';
    const temPag = FPQ.total > FPQ.tam;
    $('fpq-pag').classList.toggle('hidden', !temPag);
    $('btn-fpq-ant').disabled = pag === 0;
    $('btn-fpq-prox').disabled = fim >= FPQ.total;
  } catch(error){
    if(req === FPQ.req) $('fpq-msg').innerHTML = `<div class="msg error">${escapeHtml(ctgMsgErro(error))}</div>`;
  } finally {
    if(req === FPQ.req){
      btn.disabled = false;
      if($('fpq-msg').innerHTML) $('fpq-resumo').textContent = 'Não foi possível concluir a pesquisa.';
    }
  }
}
function fiscalRenderLinhas(lista, semDoc){
  const body = $('tabela-fiscal-body');
  const empty = $('fiscal-empty');
  body.innerHTML = '';

  if(lista.length === 0 && (!semDoc || semDoc.length === 0)){
    empty.textContent = 'Nenhum documento fiscal encontrado para os filtros informados.';
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  (semDoc || []).forEach(v => {
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>#${escapeHtml(String(v.numero_venda))}</td>
      <td>—</td>
      <td>—</td>
      <td>${escapeHtml(v.cliente_nome || '—')}</td>
      <td>${formatarReais(v.total)}</td>
      <td>${v.criado_em ? new Date(v.criado_em).toLocaleDateString('pt-BR') : '—'}</td>
      <td><span class="status-badge status-neutro">${v.cancelada ? 'Venda cancelada — sem documento' : 'Sem documento fiscal'}</span></td>
      <td style="text-align:right;"><button class="link-btn btn-fiscal-abrir-venda">Abrir venda</button></td>
    `;
    tr.querySelector('.btn-fiscal-abrir-venda').addEventListener('click', () => fiscalAbrirVendaDaLista(v.numero_venda));
    body.appendChild(tr);
  });

  lista.forEach(doc => {
    const venda = doc.vendas;
    const status = fiscalStatusInfo(doc.status, doc);
    const tr = document.createElement('tr');
    if(doc.status === 'cancelada') tr.className = 'fiscal-linha-cancelada';
    const podeCancelarNfce = docPodeCancelarNfce(doc);
    tr.innerHTML = `
      <td>${venda ? '#' + venda.numero_venda : '—'}</td>
      <td>${fiscalTipoLabel(doc.tipo_documento)}</td>
      <td>${escapeHtml(doc.numero || '—')}</td>
      <td>${escapeHtml(venda && venda.clientes ? venda.clientes.nome : '—')}</td>
      <td>${formatarReais(doc.valor)}</td>
      <td>${new Date(doc.created_at).toLocaleDateString('pt-BR')}</td>
      <td><span class="status-badge ${status.classe}">${status.texto}</span></td>
      <td style="text-align:right;">
        <button class="link-btn btn-fiscal-abrir-venda" data-venda="${venda ? venda.numero_venda : ''}">Abrir venda</button>
        ${podeCancelarNfce ? '<button type="button" class="link-btn link-btn-perigo btn-fiscal-cancelar-nfce" style="margin-left:12px;">Cancelar NFC-e</button>' : ''}
      </td>
    `;
    const btnCancelarNfce = tr.querySelector('.btn-fiscal-cancelar-nfce');
    if(btnCancelarNfce) btnCancelarNfce.addEventListener('click', () => abrirModalCancelarNfce(doc, venda ? venda.numero_venda : null));
    const btnAbrir = tr.querySelector('.btn-fiscal-abrir-venda');
    if(venda) btnAbrir.addEventListener('click', () => fiscalAbrirVendaDaLista(venda.numero_venda));
    body.appendChild(tr);
  });
}
async function fiscalAbrirVendaDaLista(numeroVenda){
  fcpTrocarAba('nfce');
  $('fiscal-busca-numero').value = numeroVenda;
  await buscarVendaFiscal();
  const painel = $('fiscal-venda-resultado');
  if(painel && !painel.classList.contains('hidden')) painel.scrollIntoView({ behavior: 'smooth', block: 'start' });
}
// Depois de emitir/cancelar/consultar, as telas chamam carregarFiscal(): refaz SOMENTE a última pesquisa (se houver). Nunca carrega tudo.
async function carregarFiscal(){
  $('btn-fiscal-configuracoes').classList.toggle('hidden', !podeAcessar('configuracoes'));
  if(FPQ.args) await fiscalPesquisar(FPQ.pagina, true);
}
$('btn-fiscal-configuracoes').addEventListener('click', () => {
  if(!podeAcessar('configuracoes')) return;
  abrirView('configuracoes');
  $('cf-emite-nota-fiscal').scrollIntoView({ block: 'center' });
});
$('fpq-form').addEventListener('submit', (ev) => { ev.preventDefault(); fiscalPesquisar(0, false); });
$('btn-fpq-limpar').addEventListener('click', fpqResetar);
$('btn-fpq-ant').addEventListener('click', () => fiscalPesquisar(FPQ.pagina - 1, true));
$('btn-fpq-prox').addEventListener('click', () => fiscalPesquisar(FPQ.pagina + 1, true));

$('btn-fiscal-buscar').addEventListener('click', buscarVendaFiscal);
$('fiscal-busca-numero').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); buscarVendaFiscal(); }
});

async function buscarVendaFiscal(){
  const req = ++fiscalVendaReq;
  const numero = parseInt($('fiscal-busca-numero').value, 10);
  $('fiscal-venda-msg').innerHTML = '';
  $('fiscal-venda-resultado').classList.add('hidden');

  if(!numero){
    $('fiscal-venda-msg').innerHTML = '<div class="msg error">Informe um número de venda válido.</div>';
    return;
  }

  const empresaId = await obterEmpresaId();
  const { data: venda, error } = await supabase
    .from('vendas')
    .select('id, numero_venda, total, forma_pagamento, criado_em, cliente_id, cancelada_em, motivo_cancelamento, clientes(nome)')
    .eq('empresa_id', empresaId)
    .eq('numero_venda', numero)
    .maybeSingle();

  if(req !== fiscalVendaReq) return;
  if(error || !venda){
    $('fiscal-venda-msg').innerHTML = '<div class="msg error">Venda não encontrada.</div>';
    return;
  }

  await renderVendaFiscal(venda, req);
}

async function abrirVendaFiscalPorId(vendaId){
  const req = ++fiscalVendaReq;
  const empresaId = await obterEmpresaId();
  const { data: venda, error } = await supabase
    .from('vendas')
    .select('id, numero_venda, total, forma_pagamento, criado_em, cliente_id, cancelada_em, motivo_cancelamento, clientes(nome)')
    .eq('empresa_id', empresaId)
    .eq('id', vendaId)
    .maybeSingle();

  if(req !== fiscalVendaReq || error || !venda) return;
  fcpTrocarAba('nfce');
  $('fiscal-busca-numero').value = venda.numero_venda;
  await renderVendaFiscal(venda, req);
}

// Permite emitir mais tarde uma NFC-e pendente, sem liberar notas já emitidas ou incertas.
function fiscalPodeEmitirVenda(venda, documentos){
  if(venda.cancelada_em) return false;
  if(documentos.length === 0) return true;
  const nfces = documentos.filter(d => d.tipo_documento === 'nfce');
  return nfces.some(d => d.status === 'nao_emitida') && nfces.every(d => {
    const tentativa = docMarcador(d);
    return ['nao_emitida', 'rejeitada'].includes(d.status) && !docPrecisaSuporte(d)
      && !['enviando', 'desconhecida', 'denegada'].includes(tentativa?.situacao);
  });
}

async function renderVendaFiscal(venda, req = ++fiscalVendaReq){
  const empresaId = await obterEmpresaId();
  if(req !== fiscalVendaReq) return;
  $('fiscal-venda-titulo').textContent = `Venda #${venda.numero_venda}`;
  $('fiscal-venda-sub').textContent =
    `${venda.clientes ? venda.clientes.nome : 'Cliente não identificado'} · ${new Date(venda.criado_em).toLocaleDateString('pt-BR')} · ${venda.forma_pagamento} · ${formatarReais(venda.total)}`;

  // Venda cancelada/estornada (ex.: bar_pagamento_estornar, Módulo Bar) — nunca emitir nota fiscal
  // para uma venda que não conta mais como faturamento real. Ver renderDocumentosDaVenda/botão
  // "Emitir nota" logo abaixo, que também respeita isto.
  const avisoCancelada = $('fiscal-venda-cancelada-aviso');
  if(avisoCancelada){
    avisoCancelada.classList.toggle('hidden', !venda.cancelada_em);
    if(venda.cancelada_em){
      avisoCancelada.textContent = `Esta venda foi cancelada/estornada em ${new Date(venda.cancelada_em).toLocaleString('pt-BR')}${venda.motivo_cancelamento ? ' — motivo: ' + venda.motivo_cancelamento : ''}. Não é possível emitir nota fiscal para ela.`;
    }
  }

  const { data: itens } = await supabase
    .from('itens_venda')
    .select('quantidade, preco_unitario, subtotal, produtos(nome)')
    .eq('empresa_id', empresaId)
    .eq('venda_id', venda.id);

  if(req !== fiscalVendaReq) return;
  const containerItens = $('fiscal-venda-itens');
  containerItens.innerHTML = '';
  (itens || []).forEach(it => {
    const row = document.createElement('div');
    row.className = 'cart-row';
    row.style.gridTemplateColumns = '1fr 70px 90px 90px';
    row.innerHTML = `
      <span>${escapeHtml(it.produtos ? it.produtos.nome : '—')}</span>
      <span>${it.quantidade}</span>
      <span>${formatarReais(it.preco_unitario)}</span>
      <span>${formatarReais(it.subtotal)}</span>
    `;
    containerItens.appendChild(row);
  });

  const { data: documentos, error: erroDocumentos } = await supabase
    .from('documentos_fiscais')
    .select('*')
    .eq('empresa_id', empresaId)
    .eq('venda_id', venda.id)
    .order('created_at', { ascending: true });

  if(req !== fiscalVendaReq) return;
  fiscalVendaAbertaId = venda.id;
  renderDocumentosDaVenda(venda.id, documentos || []);

  const acoes = $('fiscal-venda-acoes');
  acoes.innerHTML = '';
  if(erroDocumentos){
    $('fiscal-venda-msg').textContent = 'Não foi possível consultar os documentos fiscais. Atualize a venda antes de emitir.';
  }
  if(!erroDocumentos && fiscalPodeEmitirVenda(venda, documentos || [])){
    const btn = document.createElement('button');
    btn.className = 'btn-accent';
    btn.textContent = 'Emitir cupom fiscal';
    btn.addEventListener('click', async () => {
      if(btn.disabled) return;
      btn.disabled = true;
      try { await emitirNotaDaVenda(venda.id); }
      catch(e){ $('fiscal-venda-msg').textContent = e.message || 'Não foi possível concluir a emissão. Consulte a situação na tela Fiscal.'; }
      finally { btn.disabled = false; }
    });
    acoes.appendChild(btn);
  }
  const cupomIncerto = (documentos || []).find(doc => doc.tipo_documento === 'nfce' && docBloqueadoParaReenvio(doc));
  if(!erroDocumentos && cupomIncerto){
    const aviso = document.createElement('p'); aviso.className='msg error';
    aviso.textContent='NFC-e nº '+(cupomIncerto.numero||'—')+' sem confirmação. Consulte o cupom existente antes de emitir novamente.';
    const consultar = document.createElement('button'); consultar.type='button';consultar.className='btn-accent';consultar.textContent='Consultar cupom fiscal na SEFAZ';
    consultar.addEventListener('click',()=>{const painel=[...$('fiscal-venda-documentos').querySelectorAll('[data-fiscal-doc-id]')].find(x=>x.dataset.fiscalDocId===cupomIncerto.id);if(painel){painel.scrollIntoView({behavior:'smooth',block:'center'});painel.querySelector('.btn-consultar-nfce')?.click();}});
    acoes.appendChild(aviso);acoes.appendChild(consultar);
  }
  await ctgTesteMontarBotao(venda, documentos || [], acoes);     // "Testar contingência (homologação)": só Fiscal + homologação
  if(req !== fiscalVendaReq) return;
  ctgTesteRenderUltimo(venda.id);

  $('fiscal-venda-resultado').classList.remove('hidden');
}

// Gerador de QR Code (modo byte, correção de erro nível M, versões 1–40) — implementação própria,
// sem dependência externa. Devolve a matriz de módulos; o texto codificado é exatamente o recebido.
function florestQrMatriz(texto){
  var ECC_POR_BLOCO = [-1,10,16,26,18,24,16,18,22,22,26,30,22,22,24,24,28,28,26,26,26,26,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28,28];
  var NUM_BLOCOS    = [-1,1,1,1,2,2,4,4,4,5,5,5,8,9,9,10,10,11,13,14,16,17,17,18,20,21,23,25,26,28,29,31,33,35,37,38,40,43,45,47,49];
  var dados = Array.prototype.slice.call(new TextEncoder().encode(String(texto)));

  function modulosBrutos(v){
    var r = (16*v + 128)*v + 64;
    if(v >= 2){ var n = Math.floor(v/7) + 2; r -= (25*n - 10)*n - 55; if(v >= 7) r -= 36; }
    return r;
  }
  function codewordsDeDados(v){ return Math.floor(modulosBrutos(v)/8) - ECC_POR_BLOCO[v]*NUM_BLOCOS[v]; }

  var ver = 1;
  for(;; ver++){
    if(ver > 40) throw new Error('Texto grande demais para QR Code.');
    var bitsCont = ver <= 9 ? 8 : 16;
    if(4 + bitsCont + 8*dados.length <= codewordsDeDados(ver)*8) break;
  }

  // ---- fluxo de bits
  var bits = [];
  function add(val, len){ for(var i = len-1; i >= 0; i--) bits.push((val >>> i) & 1); }
  add(4, 4); add(dados.length, ver <= 9 ? 8 : 16);
  dados.forEach(function(b){ add(b, 8); });
  var cap = codewordsDeDados(ver)*8;
  add(0, Math.min(4, cap - bits.length));
  add(0, (8 - bits.length % 8) % 8);
  for(var pad = 0xEC; bits.length < cap; pad ^= 0xEC ^ 0x11) add(pad, 8);
  var cw = [];
  for(var i = 0; i < bits.length; i += 8){ var by = 0; for(var k = 0; k < 8; k++) by = (by << 1) | bits[i+k]; cw.push(by); }

  // ---- Reed-Solomon
  function mul(x, y){ var z = 0; for(var i = 7; i >= 0; i--){ z = (z << 1) ^ ((z >>> 7) * 0x11D); z ^= ((y >>> i) & 1) * x; } return z & 255; }
  function divisor(grau){
    var r = []; for(var i = 0; i < grau; i++) r.push(0); r[grau-1] = 1; var raiz = 1;
    for(var i2 = 0; i2 < grau; i2++){ for(var j = 0; j < grau; j++){ r[j] = mul(r[j], raiz); if(j+1 < grau) r[j] ^= r[j+1]; } raiz = mul(raiz, 2); }
    return r;
  }
  function resto(bloco, div){
    var r = div.map(function(){ return 0; });
    bloco.forEach(function(b){ var f = b ^ r.shift(); r.push(0); div.forEach(function(c, i){ r[i] ^= mul(c, f); }); });
    return r;
  }
  var nBlocos = NUM_BLOCOS[ver], eccLen = ECC_POR_BLOCO[ver], bruto = Math.floor(modulosBrutos(ver)/8);
  var blocosCurtos = nBlocos - bruto % nBlocos, tamCurto = Math.floor(bruto / nBlocos);
  var blocos = [], div = divisor(eccLen);
  for(var b = 0, p = 0; b < nBlocos; b++){
    var d = cw.slice(p, p + tamCurto - eccLen + (b < blocosCurtos ? 0 : 1)); p += d.length;
    var e = resto(d, div);
    if(b < blocosCurtos) d.push(0);
    blocos.push(d.concat(e));
  }
  var final = [];
  for(var c = 0; c < blocos[0].length; c++){
    blocos.forEach(function(bl, idx){ if(c !== tamCurto - eccLen || idx >= blocosCurtos) final.push(bl[c]); });
  }

  // ---- matriz
  var N = ver*4 + 17, mod = [], fn = [];
  for(var y = 0; y < N; y++){ mod.push(new Array(N).fill(false)); fn.push(new Array(N).fill(false)); }
  function setF(x, y, v){ mod[y][x] = v; fn[y][x] = true; }
  function bit(x, i){ return ((x >>> i) & 1) !== 0; }

  for(var t = 0; t < N; t++){ setF(6, t, t % 2 === 0); setF(t, 6, t % 2 === 0); }
  function finder(cx, cy){
    for(var dy = -4; dy <= 4; dy++) for(var dx = -4; dx <= 4; dx++){
      var dist = Math.max(Math.abs(dx), Math.abs(dy)), xx = cx + dx, yy = cy + dy;
      if(xx >= 0 && xx < N && yy >= 0 && yy < N) setF(xx, yy, dist !== 2 && dist !== 4);
    }
  }
  finder(3, 3); finder(N-4, 3); finder(3, N-4);
  var pos = [];
  if(ver > 1){
    var nAl = Math.floor(ver/7) + 2, passo = ver === 32 ? 26 : Math.ceil((ver*4 + 4) / (nAl*2 - 2)) * 2;
    pos = [6]; for(var q = N - 7; pos.length < nAl; q -= passo) pos.splice(1, 0, q);
  }
  pos.forEach(function(ax, i){ pos.forEach(function(ay, j){
    if((i === 0 && j === 0) || (i === 0 && j === pos.length-1) || (i === pos.length-1 && j === 0)) return;
    for(var dy = -2; dy <= 2; dy++) for(var dx = -2; dx <= 2; dx++) setF(ax+dx, ay+dy, Math.max(Math.abs(dx), Math.abs(dy)) !== 1);
  }); });
  function formato(mask){
    var data = (0 << 3) | mask, rem = data;          // nível M = 00
    for(var i = 0; i < 10; i++) rem = (rem << 1) ^ ((rem >>> 9) * 0x537);
    var bs = ((data << 10) | rem) ^ 0x5412;
    for(var a = 0; a <= 5; a++) setF(8, a, bit(bs, a));
    setF(8, 7, bit(bs, 6)); setF(8, 8, bit(bs, 7)); setF(7, 8, bit(bs, 8));
    for(var c2 = 9; c2 < 15; c2++) setF(14 - c2, 8, bit(bs, c2));
    for(var d2 = 0; d2 < 8; d2++) setF(N-1-d2, 8, bit(bs, d2));
    for(var e2 = 8; e2 < 15; e2++) setF(8, N-15+e2, bit(bs, e2));
    setF(8, N-8, true);
  }
  formato(0);
  if(ver >= 7){
    var rem2 = ver; for(var i3 = 0; i3 < 12; i3++) rem2 = (rem2 << 1) ^ ((rem2 >>> 11) * 0x1F25);
    var vb = (ver << 12) | rem2;
    for(var i4 = 0; i4 < 18; i4++){ var cor = bit(vb, i4), aa = N - 11 + i4 % 3, bb = Math.floor(i4/3); setF(aa, bb, cor); setF(bb, aa, cor); }
  }
  var idx = 0;
  for(var dir = N - 1; dir >= 1; dir -= 2){
    if(dir === 6) dir = 5;
    for(var vert = 0; vert < N; vert++) for(var j2 = 0; j2 < 2; j2++){
      var x = dir - j2, up = ((dir + 1) & 2) === 0, y2 = up ? N - 1 - vert : vert;
      if(!fn[y2][x] && idx < final.length*8){ mod[y2][x] = bit(final[idx >>> 3], 7 - (idx & 7)); idx++; }
    }
  }
  function mascara(m){
    for(var y = 0; y < N; y++) for(var x = 0; x < N; x++){
      var inv;
      switch(m){
        case 0: inv = (x + y) % 2 === 0; break;
        case 1: inv = y % 2 === 0; break;
        case 2: inv = x % 3 === 0; break;
        case 3: inv = (x + y) % 3 === 0; break;
        case 4: inv = (Math.floor(x/3) + Math.floor(y/2)) % 2 === 0; break;
        case 5: inv = x*y % 2 + x*y % 3 === 0; break;
        case 6: inv = (x*y % 2 + x*y % 3) % 2 === 0; break;
        default: inv = ((x + y) % 2 + x*y % 3) % 2 === 0;
      }
      if(!fn[y][x] && inv) mod[y][x] = !mod[y][x];
    }
  }
  function penalidade(){
    var r = 0, x, y, k;
    function linha(get){
      var total = 0;
      for(var a = 0; a < N; a++){
        var corAtual = false, seq = 0, hist = '';
        for(var b = 0; b < N; b++){
          var v = get(a, b);
          hist += v ? '1' : '0';
          if(b > 0 && v === corAtual){ seq++; if(seq === 5) total += 3; else if(seq > 5) total++; }
          else { corAtual = v; seq = 1; }
        }
        var m1 = hist.match(/10111010000/g), m2 = hist.match(/00001011101/g);
        total += 40 * ((m1 ? m1.length : 0) + (m2 ? m2.length : 0));
      }
      return total;
    }
    r += linha(function(a, b){ return mod[a][b]; });
    r += linha(function(a, b){ return mod[b][a]; });
    for(y = 0; y < N-1; y++) for(x = 0; x < N-1; x++){ var c0 = mod[y][x]; if(c0 === mod[y][x+1] && c0 === mod[y+1][x] && c0 === mod[y+1][x+1]) r += 3; }
    var escuros = 0; for(y = 0; y < N; y++) for(x = 0; x < N; x++) if(mod[y][x]) escuros++;
    k = Math.ceil(Math.abs(escuros*20 - N*N*10) / (N*N)) - 1; r += k*10;
    return r;
  }
  var melhor = 0, menor = Infinity;
  for(var m = 0; m < 8; m++){
    mascara(m); formato(m);
    var pen = penalidade(); if(pen < menor){ menor = pen; melhor = m; }
    mascara(m);
  }
  mascara(melhor); formato(melhor);
  return mod;
}

// SVG do QR Code (módulos escuros em preto sobre fundo branco, com margem de silêncio).
function florestQrSvg(texto, borda){
  var m = florestQrMatriz(texto), b = borda == null ? 2 : borda, n = m.length, d = '';
  for(var y = 0; y < n; y++) for(var x = 0; x < n; x++) if(m[y][x]) d += 'M' + (x+b) + ',' + (y+b) + 'h1v1h-1z';
  var t = n + b*2;
  return '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ' + t + ' ' + t + '" shape-rendering="crispEdges"><rect width="100%" height="100%" fill="#fff"/><path d="' + d + '" fill="#000"/></svg>';
}
// ---------- DANFE NFC-e (impressão a partir da NFC-e AUTORIZADA) ----------
// Fonte única de impressão da NFC-e, usada pelo PDV e pela tela Fiscal (mesmo documento nos dois lugares).
// 'xml_local'    -> monta o DANFE NFC-e (bobina 80 mm) SOMENTE com os dados reais da nota autorizada: o XML
//                   devolvido pela Dados Jah (emitente, itens, pagamentos, chave, QR Code fiscal da própria
//                   tag infNFeSupl/qrCode) + protocolo/data de autorização gravados na emissão. Nada é
//                   inventado: se faltar chave, protocolo ou QR Code no XML, NÃO monta e usa o PDF do provedor.
// 'pdf_provedor' -> abre sempre o PDF devolvido pela Dados Jah (comportamento anterior).
const DANFE_NFCE_FONTE = 'xml_local';
// Largura do cupom em colunas de texto (bobina de 80 mm, fonte monoespaçada de 10 px).
const DANFE_NFCE_COLS = 44;

const NFCE_TPAG = { '01':'Dinheiro','02':'Cheque','03':'Cartão de Crédito','04':'Cartão de Débito','05':'Crédito Loja','10':'Vale Alimentação','11':'Vale Refeição','12':'Vale Presente','13':'Vale Combustível','15':'Boleto Bancário','16':'Depósito Bancário','17':'PIX','18':'Transferência/Carteira Digital','19':'Programa de Fidelidade','20':'PIX','21':'Crédito em Loja','90':'Sem pagamento','99':'Outros' };

function nfceDecodificarXml(conteudo){
  if(!conteudo) return null;
  let s = String(conteudo).trim();
  if(s.charAt(0) !== '<'){
    try {
      const bin = atob(s.replace(/\s+/g, ''));
      const bytes = Uint8Array.from(bin, c => c.charCodeAt(0));
      s = new TextDecoder('utf-8').decode(bytes);
    } catch(e){ return null; }
  }
  return s.charAt(0) === '<' || s.charAt(0) === '﻿' ? s.replace(/^﻿/, '') : null;
}

// Lê só o que existe no XML autorizado. `doc` (linha de documentos_fiscais) completa apenas o que a
// emissão gravou separadamente (protocolo, data de autorização, número, série, chave).
function nfceLerDadosDanfe(doc){
  const xml = nfceDecodificarXml(doc && doc.xml_conteudo);
  if(!xml) return null;
  const dom = new DOMParser().parseFromString(xml, 'application/xml');
  if(dom.getElementsByTagName('parsererror').length) return null;
  const ns = (raiz, nome) => { const l = raiz ? raiz.getElementsByTagNameNS('*', nome) : []; return l.length ? l[0] : null; };
  const tx = (raiz, nome) => { const e = ns(raiz, nome); return e ? (e.textContent || '').trim() : ''; };
  const inf = ns(dom, 'infNFe');
  if(!inf) return null;
  const emit = ns(inf, 'emit'), ender = ns(emit, 'enderEmit'), ide = ns(inf, 'ide'), dest = ns(inf, 'dest');
  const tot = ns(ns(inf, 'total'), 'ICMSTot'), pag = ns(inf, 'pag'), supl = ns(dom, 'infNFeSupl'), prot = ns(dom, 'infProt');
  const itens = Array.from(inf.getElementsByTagNameNS('*', 'det')).map(det => {
    const p = ns(det, 'prod');
    return { n: det.getAttribute('nItem') || '', cod: tx(p, 'cProd'), desc: tx(p, 'xProd'), un: tx(p, 'uCom'), qtd: tx(p, 'qCom'),
             vun: tx(p, 'vUnCom'), vprod: tx(p, 'vProd'), vdesc: tx(p, 'vDesc'), voutro: tx(p, 'vOutro') };
  });
  const pagamentos = pag ? Array.from(pag.getElementsByTagNameNS('*', 'detPag')).map(d => ({ tPag: tx(d, 'tPag'), desc: tx(d, 'xPag'), v: tx(d, 'vPag') })) : [];
  const idAttr = (inf.getAttribute('Id') || '').replace(/^NFe/, '');
  return {
    emit: { cnpj: tx(emit, 'CNPJ'), ie: tx(emit, 'IE'), nome: tx(emit, 'xNome'), fantasia: tx(emit, 'xFant'),
            end: [tx(ender, 'xLgr'), tx(ender, 'nro'), tx(ender, 'xCpl'), tx(ender, 'xBairro')].filter(Boolean),
            cidade: tx(ender, 'xMun'), uf: tx(ender, 'UF'), cep: tx(ender, 'CEP'), fone: tx(ender, 'fone') },
    tpEmis: tx(ide, 'tpEmis'),
    numero: tx(ide, 'nNF') || (doc && doc.numero) || '',
    serie: tx(ide, 'serie') || (doc && doc.serie) || '',
    dhEmi: tx(ide, 'dhEmi') || (doc && doc.dh_emissao) || '',
    tpAmb: tx(prot, 'tpAmb') || tx(ide, 'tpAmb') || (doc && doc.tp_ambiente) || '',
    itens, pagamentos,
    vProd: tx(tot, 'vProd'), vDesc: tx(tot, 'vDesc'), vOutro: tx(tot, 'vOutro'), vNF: tx(tot, 'vNF') || (doc && doc.valor != null ? String(doc.valor) : ''),
    vTotTrib: tx(tot, 'vTotTrib'), vTroco: tx(pag, 'vTroco'),
    dest: { cpf: tx(dest, 'CPF'), cnpj: tx(dest, 'CNPJ'), nome: tx(dest, 'xNome') },
    infCpl: tx(ns(inf, 'infAdic'), 'infCpl'),
    chave: tx(prot, 'chNFe') || (doc && doc.chave_acesso) || idAttr,
    protocolo: tx(prot, 'nProt') || (doc && doc.protocolo) || '',
    dhAut: tx(prot, 'dhRecbto') || (doc && doc.dh_recebimento) || '',
    qrCode: tx(supl, 'qrCode'), urlChave: tx(supl, 'urlChave'),
    cancelada: !!(doc && doc.status === 'cancelada')
  };
}

function nfceNum(v){ const n = Number(String(v == null ? '' : v).replace(',', '.')); return Number.isFinite(n) ? n : 0; }
function nfceMoeda(v){ return nfceNum(v).toLocaleString('pt-BR', { minimumFractionDigits: 2, maximumFractionDigits: 2 }); }
function nfceQtd(v){
  const n = nfceNum(v);
  if(Number.isInteger(n)) return String(n);
  const s = n.toLocaleString('pt-BR', { minimumFractionDigits: 3, maximumFractionDigits: 4 });
  return s;
}
function nfceDataHora(s){
  const m = /(\d{4})-(\d{2})-(\d{2})[T ](\d{2}):(\d{2}):(\d{2})/.exec(String(s || ''));
  return m ? `${m[3]}/${m[2]}/${m[1]} ${m[4]}:${m[5]}:${m[6]}` : '';
}
function nfceCnpjFmt(c){ const d = String(c || '').replace(/\D/g, ''); return d.length === 14 ? d.replace(/(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})/, '$1.$2.$3/$4-$5') : d; }
function nfceCpfFmt(c){ const d = String(c || '').replace(/\D/g, ''); return d.length === 11 ? d.replace(/(\d{3})(\d{3})(\d{3})(\d{2})/, '$1.$2.$3-$4') : d; }


// Texto ASCII puro: o cupom térmico não pode depender do code page do driver da impressora (acentos
// saem trocados quando o driver imprime só texto). Nada de dado fiscal muda: só a grafia do que é impresso.
function nfceAscii(s){
  return String(s == null ? '' : s).normalize('NFD').replace(/[̀-ͯ]/g, '')
    .replace(/º/g, 'o').replace(/ª/g, 'a').replace(/°/g, 'o').replace(/[–—]/g, '-').replace(/[‘’]/g, "'").replace(/[“”]/g, '"')
    .replace(/[^\x20-\x7E]/g, '?');
}
function nfceQuebrar(texto, n){
  const palavras = nfceAscii(texto).split(/\s+/).filter(Boolean), linhas = [];
  let atual = '';
  palavras.forEach(p => {
    while(p.length > n){ if(atual){ linhas.push(atual); atual = ''; } linhas.push(p.slice(0, n)); p = p.slice(n); }
    if(!atual) atual = p;
    else if((atual + ' ' + p).length <= n) atual += ' ' + p;
    else { linhas.push(atual); atual = p; }
  });
  if(atual) linhas.push(atual);
  return linhas;
}

// Quebra uma URL preferindo o fim de um segmento ("/"), para a linha não cortar uma palavra ao meio.
function nfceQuebrarUrl(url, n){
  const partes = nfceAscii(url).match(/[^/]*\/?/g).filter(Boolean), linhas = [];
  let atual = '';
  partes.forEach(p => {
    while(p.length > n){ if(atual){ linhas.push(atual); atual = ''; } linhas.push(p.slice(0, n)); p = p.slice(n); }
    if((atual + p).length <= n) atual += p; else { linhas.push(atual); atual = p; }
  });
  if(atual) linhas.push(atual);
  return linhas;
}

// Monta o HTML do DANFE NFC-e (bobina 80 mm, texto monoespaçado em colunas fixas, QR Code fiscal do XML).
// Retorna null se a nota não tem o mínimo real exigido (chave, protocolo e QR Code): nada é inventado.
function nfceMontarDanfeHtml(d, qrSvg){
  if(!d || !d.chave || !d.qrCode || !qrSvg) return null;
  // Migration 041: NFC-e emitida em CONTINGÊNCIA (tpEmis=9) ainda sem protocolo é impressa com a legenda "Emitida em Contingência -
  // Pendente de Autorização" e SEM protocolo. Sem protocolo e sem tpEmis=9, continua não montando (nada é inventado).
  const pendenteCtg = !d.protocolo && String(d.tpEmis) === '9';
  if(!d.protocolo && !pendenteCtg) return null;
  const N = DANFE_NFCE_COLS, e = escapeHtml;
  const blocos = [[]];                         // blocos de linhas; o QR Code fica entre o bloco 0 e o bloco 1
  const L = (t, b) => blocos[blocos.length - 1].push({ t: String(t), b: !!b });
  const centro = (t, b) => nfceQuebrar(t, N).forEach(l => L(' '.repeat(Math.floor((N - l.length) / 2)) + l, b));
  const esq = (t, b) => nfceQuebrar(t, N).forEach(l => L(l, b));
  const lr = (a, c, b) => { a = nfceAscii(a); c = nfceAscii(c); if(a.length + c.length + 1 > N) a = a.slice(0, Math.max(0, N - c.length - 1)); L(a + ' '.repeat(N - a.length - c.length) + c, b); };
  const sep = () => L('-'.repeat(N));

  const homolog = String(d.tpAmb) === '2';
  const nomeEmp = d.emit.fantasia && d.emit.fantasia !== d.emit.nome ? d.emit.fantasia : d.emit.nome;
  centro(nomeEmp, true);
  if(d.emit.fantasia && d.emit.fantasia !== d.emit.nome) centro(d.emit.nome);
  centro('CNPJ: ' + nfceCnpjFmt(d.emit.cnpj) + (d.emit.ie ? '  IE: ' + d.emit.ie : ''));
  centro([d.emit.end.join(', '), [d.emit.cidade, d.emit.uf].filter(Boolean).join(' - '), d.emit.cep ? 'CEP ' + d.emit.cep : ''].filter(Boolean).join(' - '));
  if(d.emit.fone) centro('Tel. ' + d.emit.fone);
  sep();
  centro('DANFE NFC-e', true);
  centro('Documento Auxiliar da Nota Fiscal de Consumidor Eletronica');
  if(pendenteCtg){ L(''); centro('Emitida em Contingencia - Pendente de Autorizacao', true); }
  if(d.cancelada){ L(''); centro('*** NFC-e CANCELADA ***', true); }
  if(homolog){ L(''); centro('EMITIDA EM AMBIENTE DE HOMOLOGACAO', true); centro('SEM VALOR FISCAL', true); }
  sep();
  d.itens.forEach(it => {
    esq(String(it.n).padStart(3, '0') + ' ' + [it.cod, it.desc].filter(Boolean).join(' '));
    const desconto = nfceNum(it.vdesc) > 0 ? ' (desc -' + nfceMoeda(it.vdesc) + ')' : '';
    lr('  ' + nfceQtd(it.qtd) + ' ' + it.un + ' x ' + nfceMoeda(it.vun) + desconto, nfceMoeda(it.vprod));
  });
  sep();
  lr('Qtd. total de itens', String(d.itens.length));
  lr('Valor total R$', nfceMoeda(d.vProd));
  if(nfceNum(d.vDesc) > 0) lr('Desconto R$', '-' + nfceMoeda(d.vDesc));
  if(nfceNum(d.vOutro) > 0) lr('Acrescimos R$', nfceMoeda(d.vOutro));
  lr('VALOR A PAGAR R$', nfceMoeda(d.vNF), true);
  sep();
  lr('Forma de pagamento', 'Valor pago R$', true);
  d.pagamentos.forEach(p => lr(NFCE_TPAG[p.tPag] || p.desc || 'Outros', nfceMoeda(p.v)));
  if(nfceNum(d.vTroco) > 0) lr('Troco R$', nfceMoeda(d.vTroco));
  if(nfceNum(d.vTotTrib) > 0){ sep(); esq('Tributos totais incidentes (Lei Federal 12.741/2012): R$ ' + nfceMoeda(d.vTotTrib)); }
  if(d.infCpl){ sep(); esq(d.infCpl); }
  sep();
  centro('NFC-e No ' + d.numero + ' Serie ' + d.serie, true);
  centro('Emissao: ' + nfceDataHora(d.dhEmi));
  centro('Via Consumidor');
  sep();
  if(d.urlChave){ centro('Consulte pela Chave de Acesso em:'); nfceQuebrarUrl(d.urlChave, N).forEach(l => centro(l)); }
  const grupos = String(d.chave).replace(/\D/g, '').match(/\d{1,4}/g) || [];
  for(let i = 0; i < grupos.length; i += 6) centro(grupos.slice(i, i + 6).join(' '), true);
  centro(d.dest.cpf ? 'CONSUMIDOR - CPF ' + nfceCpfFmt(d.dest.cpf) + (d.dest.nome ? ' - ' + d.dest.nome : '')
        : d.dest.cnpj ? 'CONSUMIDOR - CNPJ ' + nfceCnpjFmt(d.dest.cnpj) + (d.dest.nome ? ' - ' + d.dest.nome : '')
        : 'CONSUMIDOR NAO IDENTIFICADO');
  blocos.push([]);                              // ---- QR Code entre os dois blocos
  if(pendenteCtg){ centro('SEM PROTOCOLO DE AUTORIZACAO', true); centro('Emitida em Contingencia - Pendente de Autorizacao', true); centro('Guarde esta via ate a autorizacao pela SEFAZ'); }
  else {
    centro('Protocolo de autorizacao: ' + d.protocolo, true);
    if(d.dhAut) centro('Data de autorizacao: ' + nfceDataHora(d.dhAut));
  }
  const pre = b => '<pre>' + b.map(l => l.b ? '<b>' + e(l.t) + '</b>' : e(l.t)).join('\n') + '</pre>';
  return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><title>DANFE NFC-e ${e(nfceAscii(d.numero))}</title><style>
    @page{ margin:0; }
    html,body{ margin:0; padding:0; background:#fff; color:#000; }
    body{ width:80mm; box-sizing:border-box; padding:2mm 4mm 3mm; }
    pre{ margin:0; font:700 10px/12px "Courier New",Courier,"Liberation Mono",monospace; white-space:pre; color:#000; }
    b{ font-weight:700; -webkit-text-stroke:0.15px #000; }
    .qr{ text-align:center; margin:2mm 0; }
    .qr svg{ width:34mm; height:34mm; display:block; margin:0 auto; }
    @media print{ html,body{ height:auto !important; min-height:0 !important; overflow:visible !important; } }
  </style></head><body>${pre(blocos[0])}<div class="qr">${qrSvg}</div>${pre(blocos[1])}</body></html>`;
}

// Altura da página = altura REAL do conteúdo. O navegador usa o papel padrão do driver quando o @page não
// define o tamanho (e "size: 80mm auto" não é válido em CSS): foi isso que fazia a impressora avançar papel em
// branco. Aqui medimos o cupom já montado e fixamos @page em 80 mm × (altura do conteúdo + 1 mm).
function nfceAjustarPaginaAoConteudo(quadro){
  const doc = quadro.contentDocument;
  if(!doc || !doc.body) return 0;
  const px = Math.ceil(doc.body.getBoundingClientRect().height);
  if(!(px > 0)) return 0;
  const mm = Math.ceil(px * 25.4 / 96) + 1;
  const st = doc.createElement('style');
  st.textContent = '@page{ size:80mm ' + mm + 'mm; margin:0; }';
  doc.head.appendChild(st);
  return mm;
}

// Imprime em um iframe oculto: o operador continua na tela em que está (PDV ou Fiscal) e vê só o diálogo
// de impressão do navegador. O HTML é montado com texto escapado e sem scripts.
function nfceImprimirHtmlEmIframe(html){
  const antigo = document.getElementById('nfce-print-frame');
  if(antigo) antigo.remove();
  const f = document.createElement('iframe');
  f.id = 'nfce-print-frame';
  f.setAttribute('sandbox', 'allow-same-origin allow-modals');
  f.setAttribute('aria-hidden', 'true');
  f.style.cssText = 'position:fixed;left:-9999px;top:0;width:80mm;height:200px;border:0;visibility:hidden;';
  f.onload = () => {
    try { nfceAjustarPaginaAoConteudo(f); } catch(err){ console.error('Falha ao ajustar o tamanho da página do DANFE', err); }
    setTimeout(() => {
      try { f.contentWindow.focus(); f.contentWindow.print(); }
      catch(err){ console.error('Falha ao abrir a impressão da NFC-e', err); }
      setTimeout(() => { if(f.parentNode) f.remove(); }, 120000);
    }, 80);
  };
  f.srcdoc = html;
  document.body.appendChild(f);
}

// Abre o PDF devolvido pela Dados Jah. Devolve false se não houver PDF ou se o navegador bloquear a aba.
function nfceAbrirPdfProvedor(doc){
  if(!doc) return false;
  if(doc.pdf_conteudo){
    const janela = window.open('', '_blank');
    if(!janela) return false;
    janela.document.write(`<iframe src="data:application/pdf;base64,${doc.pdf_conteudo}" style="width:100%;height:100vh;border:none;"></iframe>`);
    return true;
  }
  if(doc.pdf_url){ return !!window.open(doc.pdf_url, '_blank'); }
  return false;
}

const NFCE_COLUNAS_IMPRESSAO = 'id, status, numero, serie, valor, chave_acesso, protocolo, tp_ambiente, dh_emissao, dh_recebimento, xml_conteudo, pdf_conteudo, pdf_url';
let nfceUltimaImpressao = { id: null, em: 0 };

// Ponto único de impressão da NFC-e (PDV e Fiscal). Devolve { ok, via } — via = 'danfe_local' | 'pdf_provedor'.
// Duas chamadas para o mesmo documento em menos de 4 s viram uma só (nunca 2 diálogos de impressão).
function nfceImprimirDocumento(doc){
  if(!doc) return { ok: false };
  if(doc.id && nfceUltimaImpressao.id === doc.id && Date.now() - nfceUltimaImpressao.em < 4000) return { ok: true, via: 'duplicada_ignorada' };
  if(DANFE_NFCE_FONTE === 'xml_local'){
    try {
      const d = nfceLerDadosDanfe(doc);
      const html = d && d.qrCode ? nfceMontarDanfeHtml(d, florestQrSvg(d.qrCode, 2)) : null;
      if(html){ nfceUltimaImpressao = { id: doc.id || null, em: Date.now() }; nfceImprimirHtmlEmIframe(html); return { ok: true, via: 'danfe_local' }; }
    } catch(err){ console.error('DANFE NFC-e local indisponível, usando o PDF do provedor', err); }
  }
  if(nfceAbrirPdfProvedor(doc)){ nfceUltimaImpressao = { id: doc.id || null, em: Date.now() }; return { ok: true, via: 'pdf_provedor' }; }
  return { ok: false };
}

function abrirBase64EmNovaAba(base64, mime){
  const janela = window.open('', '_blank');
  if(!janela) return;
  janela.document.write(`<iframe src="data:${mime};base64,${base64}" style="width:100%;height:100vh;border:none;"></iframe>`);
}

function renderDocumentosDaVenda(vendaId, documentos){
  const container = $('fiscal-venda-documentos');

  if(documentos.length === 0){
    container.innerHTML = '<p class="modal-section-hint">Nenhum documento fiscal emitido para esta venda ainda.</p>';
    return;
  }

  container.innerHTML = '<div class="modal-section-label">Documentos desta venda</div>';
  documentos.forEach(doc => {
    const status = fiscalStatusInfo(doc.status, doc);
    const dependeIntegracao = doc.status === 'nao_emitida';
    const temPdf = !!(doc.pdf_conteudo || doc.pdf_url);
    const temXml = !!(doc.xml_conteudo || doc.xml_url);
    const temDanfe = temPdf || !!doc.xml_conteudo;

    let acoesHtml = '';
    if(temDanfe) acoesHtml += `<button type="button" class="link-btn btn-imprimir-nfce" data-id="${doc.id}" style="margin-right:12px;">Imprimir NFC-e</button>`;
    if(temPdf && doc.xml_conteudo && DANFE_NFCE_FONTE === 'xml_local') acoesHtml += `<button type="button" class="link-btn btn-pdf-provedor" data-id="${doc.id}" style="margin-right:12px;">PDF do provedor</button>`;
    if(temXml) acoesHtml += `<button type="button" class="link-btn btn-baixar-xml" data-id="${doc.id}" style="margin-right:12px;">Baixar XML</button>`;
    // Cancelar NFC-e: só NFC-e AUTORIZADA e só para quem tem o módulo Fiscal (o backend revalida).
    const cancelada = doc.status === 'cancelada';
    if(docPodeCancelarNfce(doc)) acoesHtml += '<button type="button" class="link-btn link-btn-perigo btn-cancelar-nfce">Cancelar NFC-e</button>';
    // P2: consulta da situação (histórico, XML pendente) e verificação da liberação do reenvio. A emissão NUNCA é chamada daqui.
    if(docPodeConsultar(doc)) acoesHtml += '<button type="button" class="link-btn btn-consultar-nfce" style="margin-right:12px;">Consultar situação na SEFAZ</button>';
    if(docAguardaXml(doc)) acoesHtml += '<button type="button" class="link-btn btn-recuperar-xml" style="margin-right:12px;">Recuperar XML</button>';
    if(docTemHistoricoConsulta(doc)) acoesHtml += '<button type="button" class="link-btn btn-historico-consultas" style="margin-right:12px;">Histórico de consultas</button>';
    if(docPodeLiberarTentativa(doc)) acoesHtml += '<button type="button" class="link-btn btn-liberar-tentativa">Verificar liberação do reenvio</button>';

    let subtexto;
    if(dependeIntegracao){
      subtexto = 'Aguardando emissão.';
    } else if(doc.status === 'rejeitada'){
      subtexto = escapeHtml(doc.mensagem_rejeicao || 'Rejeitada pela SEFAZ.');
    } else if(doc.status === 'processando' && doc.mensagem_rejeicao && (status.texto === 'Situação desconhecida' || status.texto === 'Denegada — consultar' || status.texto === 'Precisa de análise do suporte')){
      // P1: orientação de consulta gravada pela Edge (documento bloqueado para reemissão).
      subtexto = escapeHtml(doc.mensagem_rejeicao);
    } else if(doc.numero){
      subtexto = 'Número: ' + escapeHtml(doc.numero) + (doc.chave_acesso ? ' · Chave: ' + escapeHtml(doc.chave_acesso) : '');
    } else {
      subtexto = '—';
    }

    const div = document.createElement('div');
    div.className = 'lista-item' + (cancelada ? ' doc-cancelado' : '');
    div.dataset.fiscalDocId = doc.id;
    div.innerHTML = `
      <span class="status-badge ${status.classe}" style="min-width:110px; text-align:center;">${status.texto}</span>
      <div class="lista-info">
        ${cancelada ? `<div class="doc-cancelado-selo">${fiscalTipoLabel(doc.tipo_documento)} CANCELADA</div>` : ''}
        <div class="lista-titulo">${fiscalTipoLabel(doc.tipo_documento)} — ${formatarReais(doc.valor)}</div>
        <div class="lista-sub">${subtexto}</div>
        ${cancelada ? `<div class="doc-cancelado-info" data-cancelamento-info="${doc.id}">Documento cancelado na SEFAZ.</div>` : ''}
        ${acoesHtml ? `<div style="margin-top:6px;">${acoesHtml}</div>` : ''}
      </div>
    `;

    const btnCancelarNfce = div.querySelector('.btn-cancelar-nfce');
    if(btnCancelarNfce) btnCancelarNfce.addEventListener('click', () => abrirModalCancelarNfce(doc, null));

    // P2: reenvio bloqueado — visual e funcional (não existe botão de emitir/reenviar para este documento; o banco também recusa).
    if(docBloqueadoParaReenvio(doc)){
      const aviso = document.createElement('div');
      aviso.className = 'reenvio-bloqueado-aviso';
      aviso.style.cssText = 'margin-top:6px; padding:8px 10px; border:1px solid #c0392b; border-radius:8px; background:#fdecea; font-size:13px;';
      aviso.innerHTML = '<strong>Reenvio bloqueado.</strong> Esta NFC-e pode já ter sido autorizada pela SEFAZ. <strong>Não emita novamente.</strong> Consulte a situação'
        + (docPrecisaSuporte(doc) ? ' — a consulta já indicou que o caso <strong>precisa de análise do suporte fiscal</strong>.' : '; só um novo envio com o MESMO número é possível, e apenas depois de a consulta comprovar que a nota não existe.');
      div.querySelector('.lista-info').appendChild(aviso);
    }
    const infoBox = () => {
      let b = div.querySelector('.consulta-box');
      if(!b){ b = document.createElement('div'); b.className = 'consulta-box'; b.style.cssText = 'margin-top:8px; padding:10px; border:1px solid #cfd8dc; border-radius:8px; background:#f7f9fa; font-size:13px;'; div.querySelector('.lista-info').appendChild(b); }
      return b;
    };
    const recarregar = async () => { try { await carregarFiscal(); if(vendaId && vendaId === fiscalVendaAbertaId) await abrirVendaFiscalPorId(vendaId); } catch(_){ /* a tela se atualiza na próxima abertura */ } };

    const rodarConsulta = async (btn, acao) => {
      if(fiscalConsultasEmAndamento.has(doc.id)) return;     // clique duplo: uma consulta por vez por documento
      fiscalConsultasEmAndamento.add(doc.id); btn.disabled = true;
      const box = infoBox(); box.innerHTML = 'Consultando... (cada consulta pode gerar cobrança da Dados Jah; aguarde)';
      let res;
      try { res = await chamarConsultaFiscal(doc.id, acao); } finally { fiscalConsultasEmAndamento.delete(doc.id); btn.disabled = false; }
      box.innerHTML = mensagemConsultaFiscalHtml(res);
      if(res && res.status === 'consultado') await recarregar();
    };
    const btnConsultar = div.querySelector('.btn-consultar-nfce');
    if(btnConsultar) btnConsultar.addEventListener('click', () => rodarConsulta(btnConsultar, 'consultar'));
    const btnRecXml = div.querySelector('.btn-recuperar-xml');
    if(btnRecXml) btnRecXml.addEventListener('click', () => rodarConsulta(btnRecXml, 'recuperar_xml'));

    const btnHist = div.querySelector('.btn-historico-consultas');
    if(btnHist) btnHist.addEventListener('click', async () => {
      const box = infoBox(); box.innerHTML = 'Carregando histórico...';
      const empresaId = await obterEmpresaId();
      const { data, error } = await supabase.from('fiscal_consultas_documento')
        .select('id, origem, classe, c_stat, x_motivo, motivo, http_status, identidade_ok, tem_xml, fora_de_prazo, dh_consulta')
        .eq('empresa_id', empresaId).eq('documento_fiscal_id', doc.id).order('dh_consulta', { ascending: false }).limit(50);
      box.innerHTML = error ? '<span style="color:#c0392b;">Não foi possível carregar o histórico.</span>' : historicoConsultasHtml(data || []);
    });

    const btnLiberar = div.querySelector('.btn-liberar-tentativa');
    if(btnLiberar) btnLiberar.addEventListener('click', async () => {
      const box = infoBox(); box.innerHTML = 'Verificando se o reenvio pode ser liberado...';
      const { data: el, error: elErr } = await supabase.rpc('fiscal_liberacao_elegibilidade', { p_documento_fiscal_id: doc.id });
      if(elErr || !el){ box.innerHTML = '<span style="color:#c0392b;">Não foi possível verificar a liberação agora. O reenvio continua bloqueado.</span>'; return; }
      if(el.elegivel !== true){ box.innerHTML = elegibilidadeBloqueadaHtml(el); return; }
      box.innerHTML = `
        <div style="margin-bottom:6px;">As consultas diretas à SEFAZ exigidas confirmaram que a NFC-e nº <strong>${escapeHtml(doc.numero || '?')}</strong> (série ${escapeHtml(doc.serie || '?')}) <strong>não consta</strong>. O reenvio usará o MESMO número. Se houver qualquer dúvida, não libere — acione o suporte.</div>
        <textarea class="liberar-obs" rows="2" style="width:100%;" placeholder="Justificativa (mín. ${LIBERACAO_OBS_MIN} caracteres). Ela NÃO substitui a evidência das consultas."></textarea>
        <div style="margin-top:6px;"><button type="button" class="btn-accent liberar-enviar" disabled>Liberar reenvio</button> <button type="button" class="link-btn liberar-cancelar">Cancelar</button> <span class="liberar-msg"></span></div>`;
      const obs = box.querySelector('.liberar-obs'), enviar = box.querySelector('.liberar-enviar'), msg = box.querySelector('.liberar-msg');
      const atualiza = () => { enviar.disabled = String(obs.value || '').replace(/\s+/g, ' ').trim().length < LIBERACAO_OBS_MIN; };
      obs.addEventListener('input', atualiza);
      box.querySelector('.liberar-cancelar').addEventListener('click', () => box.remove());
      enviar.addEventListener('click', async () => {
        enviar.disabled = true; msg.textContent = 'Registrando...';
        const { error } = await supabase.rpc('fiscal_liberar_tentativa', {
          p_documento_fiscal_id: doc.id,
          p_observacao: String(obs.value || '').replace(/\s+/g, ' ').trim()
        });
        if(error){ msg.textContent = 'Não foi possível liberar: ' + (error.message || 'erro'); atualiza(); return; }
        msg.textContent = 'Liberação registrada. A NFC-e poderá ser reenviada com o mesmo número.';
        await recarregar();   // quem manda é o status gravado pelo banco
      });
    });

    const btnImprimir = div.querySelector('.btn-imprimir-nfce');
    if(btnImprimir) btnImprimir.addEventListener('click', () => {
      const r = nfceImprimirDocumento(doc);
      if(!r.ok) $('fiscal-venda-msg').innerHTML = '<div class="msg error">O documento desta NFC-e não está disponível para impressão.</div>';
    });
    const btnPdfProv = div.querySelector('.btn-pdf-provedor');
    if(btnPdfProv) btnPdfProv.addEventListener('click', () => nfceAbrirPdfProvedor(doc));
    const btnXml = div.querySelector('.btn-baixar-xml');
    if(btnXml) btnXml.addEventListener('click', () => {
      if(doc.xml_conteudo){
        const blob = new Blob([atob(doc.xml_conteudo)], { type: 'application/xml' });
        const url = URL.createObjectURL(blob);
        const a = document.createElement('a');
        a.href = url; a.download = `nfce-${doc.numero || doc.id}.xml`;
        a.click();
        URL.revokeObjectURL(url);
      } else if(doc.xml_url){
        window.open(doc.xml_url, '_blank');
      }
    });

    container.appendChild(div);
  });

  if(documentos.some(d => d.status === 'nao_emitida')){
    container.innerHTML += '<p class="modal-section-hint" style="margin-top:10px;">Documento ainda não emitido. Use “Emitir cupom fiscal” nas ações da venda, quando disponível.</p>';
  }

  // Notas canceladas: preenche, sem bloquear a tela, data/justificativa/protocolo do cancelamento.
  const idsCancelados = documentos.filter(d => d.status === 'cancelada').map(d => d.id);
  if(idsCancelados.length) carregarInfoCancelamentoNfce(idsCancelados);
}

// ---------- Cancelamento de NFC-e (Edge Function fiscal-cancelar-documento) ----------
// Quem decide é SEMPRE o backend (autenticação, permissão Fiscal/proprietário, empresa, status e
// cStat da SEFAZ). Aqui só se coleta a justificativa, se chama a função e se reflete o resultado:
// a nota só aparece como CANCELADA depois de recarregar do banco o status gravado pelo backend.
const CANCELAMENTO_NFCE_MIN = 15;
let cancelamentoNfceDoc = null;          // documento (linha de documentos_fiscais) em cancelamento
let cancelamentoNfceEmAndamento = false; // trava de clique duplo durante a requisição
let fiscalVendaAbertaId = null;          // venda atualmente aberta no painel "Buscar venda"

function normalizarJustificativaNfce(v){
  return String(v || '').replace(/\s+/g, ' ').trim();
}
// P2: consulta e conciliação de NFC-e. Quem decide é SEMPRE o backend (Edge fiscal-consultar-documento + Migration 037):
// aqui só se pede a consulta, se mostra o resultado/histórico e se coleta a justificativa da liberação. Nenhum botão
// desta tela emite ou reemite NFC-e a partir de um documento bloqueado.
const LIBERACAO_OBS_MIN = 20;
const FISCAL_ESTADOS_SUPORTE = ['divergente_requer_suporte', 'cancelada_na_sefaz_requer_suporte', 'denegada_confirmada'];
const fiscalConsultasEmAndamento = new Set();
function docMarcador(doc){ return doc && doc.retorno_provedor && doc.retorno_provedor.emissao_tentativa || null; }
function docBloqueadoParaReenvio(doc){
  const t = docMarcador(doc);
  return !!doc && doc.tipo_documento === 'nfce' && doc.status === 'processando' && !!t && ['enviando', 'desconhecida', 'denegada'].includes(t.situacao);
}
function docPrecisaSuporte(doc){
  const t = docMarcador(doc);
  return !!t && !!t.conciliacao && FISCAL_ESTADOS_SUPORTE.includes(t.conciliacao.estado);
}
function docPodeConsultar(doc){ return docBloqueadoParaReenvio(doc) && podeAcessar('fiscal'); }
function docAguardaXml(doc){
  return !!doc && doc.tipo_documento === 'nfce' && doc.status === 'autorizada' && !doc.xml_conteudo && !doc.xml_url && podeAcessar('fiscal');
}
function docTemHistoricoConsulta(doc){
  const t = docMarcador(doc);
  return !!doc && doc.tipo_documento === 'nfce' && podeAcessar('fiscal') && (docBloqueadoParaReenvio(doc) || (!!t && !!t.conciliacao));
}
function docPodeLiberarTentativa(doc){
  const t = docMarcador(doc);
  return !!doc && doc.tipo_documento === 'nfce' && doc.status === 'processando' && !!t
    && (t.situacao === 'desconhecida' || t.situacao === 'enviando') && !docPrecisaSuporte(doc) && podeAcessar('fiscal');
}
const FISCAL_MOTIVOS_BLOQUEIO = {
  documento_nao_esta_bloqueado: 'o documento não está bloqueado aguardando consulta',
  denegada_nunca_libera: 'a nota foi denegada: a numeração foi consumida e nunca é liberada',
  situacao_do_marcador_nao_liberavel: 'a situação registrada da tentativa não permite liberação',
  documento_tem_chave_protocolo_ou_id_dfe: 'o documento já tem chave, protocolo ou identificador do provedor (a nota pode existir)',
  chave_prevista_nao_validada_com_a_dados_jah: 'a chave de acesso prevista ainda não foi validada com a Dados Jah (pendência técnica) — sem isso a ausência da nota não pode ser comprovada',
  tentativa_sem_chave_prevista_registrada: 'a tentativa não registrou a chave prevista (emitida antes desta versão): só o suporte pode analisar',
  envio_sem_chave_prevista_valida: 'um envio não tem chave prevista válida',
  consulta_encontrou_a_nota: 'uma consulta encontrou a nota na SEFAZ',
  consulta_indica_processamento_em_andamento: 'a SEFAZ indica processamento em andamento',
  sem_data_de_envio: 'não há registro de quando o envio ocorreu',
  janela_minima_nao_decorrida: 'ainda não passou o tempo mínimo desde o envio',
  consultas_negativas_insuficientes: 'faltam consultas diretas à SEFAZ (espaçadas) confirmando que a nota não consta',
  documento_nao_encontrado: 'documento não encontrado'
};
function elegibilidadeBloqueadaHtml(el){
  const itens = (el && Array.isArray(el.motivos) ? el.motivos : []).map(m => '<li>' + escapeHtml(FISCAL_MOTIVOS_BLOQUEIO[m] || String(m)) + '</li>').join('');
  const ate = el && el.aguardar_ate ? '<div>Aguarde até ' + escapeHtml(new Date(el.aguardar_ate).toLocaleString('pt-BR')) + ' para consultar de novo.</div>' : '';
  return '<strong>Reenvio NÃO liberado.</strong> Motivos:<ul style="margin:4px 0 4px 18px;">' + itens + '</ul>' + ate
    + '<div>Use "Consultar situação na SEFAZ". Se o caso persistir, acione o suporte fiscal. <strong>Não emita novamente.</strong></div>';
}
const FISCAL_ROTULOS_CLASSE = {
  autorizada: 'Autorizada', cancelada: 'Cancelada na SEFAZ', denegada: 'Denegada', rejeitada: 'Rejeitada', nao_encontrada: 'Não consta (SEFAZ)',
  em_processamento: 'Em processamento', inconclusiva: 'Inconclusiva', erro_integracao: 'Falha de comunicação'
};
const FISCAL_ROTULOS_ORIGEM = { sefaz_direta: 'SEFAZ (consulta direta)', dadosjah_idexternal: 'Dados Jah (idExternal)' };
function historicoConsultasHtml(linhas){
  if(!linhas.length) return 'Nenhuma consulta registrada para este documento.';
  const trs = linhas.map(c => '<tr><td>' + escapeHtml(new Date(c.dh_consulta).toLocaleString('pt-BR')) + '</td><td>' + escapeHtml(FISCAL_ROTULOS_ORIGEM[c.origem] || c.origem)
    + '</td><td>' + escapeHtml(FISCAL_ROTULOS_CLASSE[c.classe] || c.classe) + '</td><td>' + escapeHtml(c.c_stat || '—') + '</td><td>' + escapeHtml(c.x_motivo || c.motivo || '') + '</td></tr>').join('');
  return '<strong>Histórico de consultas</strong> (somente leitura)<table style="width:100%; margin-top:4px; font-size:12px;"><thead><tr><th align="left">Quando</th><th align="left">Origem</th><th align="left">Resultado</th><th align="left">cStat</th><th align="left">Motivo</th></tr></thead><tbody>' + trs + '</tbody></table>';
}
async function chamarConsultaFiscal(documentoFiscalId, acao){
  try {
    const { data, error } = await supabase.functions.invoke('fiscal-consultar-documento', { body: { documento_fiscal_id: documentoFiscalId, acao } });
    let corpo = data;
    if(!corpo && error && error.context && typeof error.context.json === 'function'){ try { corpo = await error.context.json(); } catch(_){ corpo = null; } }
    if(corpo && corpo.error) return { status: 'erro', mensagem: corpo.error };
    if(corpo && corpo.status) return corpo;
    return { status: 'erro', mensagem: 'Não foi possível concluir a consulta. O documento continua bloqueado — tente novamente em instantes.' };
  } catch(err){
    return { status: 'erro', mensagem: 'Não foi possível concluir a consulta. O documento continua bloqueado — tente novamente em instantes.' };
  }
}
function mensagemConsultaFiscalHtml(res){
  if(!res) return '<span style="color:#c0392b;">Resposta inesperada. O documento continua bloqueado.</span>';
  if(res.motor==='conector_supabase'){
    const ok=['autorizada','cancelada'].includes(res.status);
    return '<div style="color:'+(ok?'#1e7e34':'#8a6d00')+';"><strong>'+escapeHtml(res.xMotivo||res.mensagem||'Consulta do conector concluída. Confira a situação do cupom.')+'</strong></div>';
  }
  const bom = ['autorizada_conciliada', 'xml_recuperado', 'ja_conciliada', 'autorizada_xml_pendente'];
  const cor = res.status === 'consultado' ? (bom.includes(res.resultado) ? '#1e7e34' : '#8a6d00') : '#c0392b';
  let html = '<div style="color:' + cor + ';"><strong>' + escapeHtml(res.mensagem || 'Consulta concluída.') + '</strong></div>';
  if(res.status === 'consultado' && res.elegibilidade && res.elegibilidade.elegivel !== true && ['nao_encontrada', 'inconclusiva', 'erro_integracao', 'em_processamento'].includes(res.resultado)){
    html += '<div style="margin-top:4px;">Reenvio ainda <strong>bloqueado</strong>. Use "Verificar liberação do reenvio" para ver o que falta.</div>';
  }
  return html;
}
function docPodeCancelarNfce(doc){
  return !!doc && doc.tipo_documento === 'nfce' && doc.status === 'autorizada' && podeAcessar('fiscal');
}

function atualizarEstadoModalCancelarNfce(){
  const n = normalizarJustificativaNfce($('fiscal-cancelar-justificativa').value).length;
  const ok = n >= CANCELAMENTO_NFCE_MIN;
  $('fiscal-cancelar-contador').textContent = ok
    ? `${n} caracteres`
    : `${n} / ${CANCELAMENTO_NFCE_MIN} caracteres mínimos`;
  $('btn-fiscal-cancelar-confirmar').disabled = !ok || cancelamentoNfceEmAndamento;
}

function abrirModalCancelarNfce(doc, numeroVenda){
  if(!docPodeCancelarNfce(doc)) return;
  cancelamentoNfceDoc = doc;
  cancelamentoNfceEmAndamento = false;
  const partes = [];
  if(numeroVenda) partes.push(`Venda #${escapeHtml(numeroVenda)}`);
  partes.push(`NFC-e nº ${escapeHtml(doc.numero || '—')}${doc.serie ? ' · série ' + escapeHtml(doc.serie) : ''}`);
  partes.push(`Valor: ${formatarReais(doc.valor)}`);
  const dadosHtml = partes.join(' · ') + (doc.chave_acesso ? `<br>Chave: ${escapeHtml(doc.chave_acesso)}` : '');
  $('fiscal-cancelar-dados').innerHTML = dadosHtml;
  $('fiscal-cancelar-msg').innerHTML = '';
  $('fiscal-cancelar-justificativa').value = '';
  $('fiscal-cancelar-justificativa').disabled = false;
  $('btn-fiscal-cancelar-voltar').disabled = false;
  $('btn-fiscal-cancelar-confirmar').textContent = 'Cancelar NFC-e';
  atualizarEstadoModalCancelarNfce();
  $('modal-fiscal-cancelar-nfce').classList.remove('hidden');
  $('fiscal-cancelar-justificativa').focus();
}

function fecharModalCancelarNfce(){
  if(cancelamentoNfceEmAndamento) return; // não fecha no meio da requisição
  $('modal-fiscal-cancelar-nfce').classList.add('hidden');
  cancelamentoNfceDoc = null;
}

// Mesmo padrão de chamarEmissaoRealNFCe: a mensagem específica do backend vem em `data.error`
// (o supabase-js marca `error` em respostas 4xx/5xx mas o corpo JSON continua em `data`).
async function chamarCancelamentoNFCe(documentoFiscalId, justificativa){
  try {
    const { data, error } = await supabase.functions.invoke('fiscal-cancelar-documento', {
      body: { documento_fiscal_id: documentoFiscalId, justificativa }
    });
    if(data && data.error){
      return { ok: false, mensagem: data.error, cStat: data.cStat || null, xMotivo: data.xMotivo || null };
    }
    if(error){
      return { ok: false, mensagem: 'Não foi possível concluir o cancelamento. A nota continua autorizada — confira a conexão e tente novamente.' };
    }
    if(data && data.status === 'cancelada') return { ok: true, dados: data };
    return { ok: false, mensagem: 'Resposta inesperada do servidor. A nota continua autorizada — atualize a tela e confira o status antes de tentar de novo.' };
  } catch(err){
    return { ok: false, mensagem: 'Não foi possível concluir o cancelamento. A nota continua autorizada — confira a conexão e tente novamente.' };
  }
}

async function confirmarCancelamentoNfce(){
  if(cancelamentoNfceEmAndamento || !cancelamentoNfceDoc) return;
  const justificativa = normalizarJustificativaNfce($('fiscal-cancelar-justificativa').value);
  if(justificativa.length < CANCELAMENTO_NFCE_MIN){
    $('fiscal-cancelar-msg').innerHTML = `<div class="msg error">A justificativa precisa ter no mínimo ${CANCELAMENTO_NFCE_MIN} caracteres.</div>`;
    return;
  }

  const doc = cancelamentoNfceDoc;
  cancelamentoNfceEmAndamento = true;
  $('fiscal-cancelar-msg').innerHTML = '';
  $('fiscal-cancelar-justificativa').disabled = true;
  $('btn-fiscal-cancelar-voltar').disabled = true;
  $('btn-fiscal-cancelar-confirmar').disabled = true;
  $('btn-fiscal-cancelar-confirmar').textContent = 'Cancelando na SEFAZ...';

  const resultado = await chamarCancelamentoNFCe(doc.id, justificativa);

  cancelamentoNfceEmAndamento = false;
  $('fiscal-cancelar-justificativa').disabled = false;
  $('btn-fiscal-cancelar-voltar').disabled = false;
  $('btn-fiscal-cancelar-confirmar').textContent = 'Cancelar NFC-e';

  if(!resultado.ok){
    // Rejeição/erro: o modal continua aberto, a nota continua AUTORIZADA, mensagem clara
    // (inclui "cStat X: xMotivo" quando a SEFAZ rejeitou) e o usuário pode corrigir e tentar de novo.
    let texto = escapeHtml(resultado.mensagem);
    if(resultado.cStat && !String(resultado.mensagem).includes(String(resultado.cStat))){
      texto += `<br>cStat ${escapeHtml(resultado.cStat)}${resultado.xMotivo ? ' — ' + escapeHtml(resultado.xMotivo) : ''}`;
    }
    $('fiscal-cancelar-msg').innerHTML = `<div class="msg error">${texto}</div>`;
    atualizarEstadoModalCancelarNfce();
    return;
  }

  // Sucesso confirmado pelo backend (status gravado como 'cancelada'): fecha o modal e recarrega
  // tudo do banco — a tela nunca "inventa" o status localmente.
  const jaCancelada = !!resultado.dados.jaCancelada;
  const vendaId = doc.venda_id;
  cancelamentoNfceDoc = null;
  $('modal-fiscal-cancelar-nfce').classList.add('hidden');

  const textoOk = jaCancelada
    ? 'Esta NFC-e já estava cancelada na SEFAZ — o status foi sincronizado.'
    : `NFC-e cancelada com sucesso.${resultado.dados.protocoloCancelamento ? ' Protocolo do cancelamento: ' + escapeHtml(resultado.dados.protocoloCancelamento) : ''}`;
  $('fiscal-venda-msg').innerHTML = `<div class="msg success">${textoOk}</div>`;

  await carregarFiscal(); // atualiza a tabela e os contadores (Autorizados / Cancelados)
  if(vendaId && vendaId === fiscalVendaAbertaId && !$('fiscal-venda-resultado').classList.contains('hidden')){
    await abrirVendaFiscalPorId(vendaId);
  }
}

// Preenche "Cancelada em ... — motivo: ... — protocolo: ..." a partir do evento de auditoria
// (documentos_fiscais_eventos, tipo_evento = 'cancelamento_nfce', status = 'cancelada'). Se não
// houver evento legível (ou a leitura falhar), o texto padrão "Documento cancelado na SEFAZ." fica.
async function carregarInfoCancelamentoNfce(ids){
  try {
    const empresaId = await obterEmpresaId();
    const { data, error } = await supabase
      .from('documentos_fiscais_eventos')
      .select('documento_fiscal_id, created_at, c_stat, justificativa:payload->>justificativa, protocolo:payload->>nProtCan')
      .eq('empresa_id', empresaId)
      .eq('tipo_evento', 'cancelamento_nfce')
      .eq('status', 'cancelada')
      .in('documento_fiscal_id', ids)
      .order('created_at', { ascending: true });
    if(error || !data) return;

    const primeiroPorDoc = {};
    data.forEach(ev => { if(!primeiroPorDoc[ev.documento_fiscal_id]) primeiroPorDoc[ev.documento_fiscal_id] = ev; });

    Object.keys(primeiroPorDoc).forEach(docId => {
      const ev = primeiroPorDoc[docId];
      const el = document.querySelector(`[data-cancelamento-info="${docId}"]`);
      if(!el) return;
      let txt = `Cancelada em ${new Date(ev.created_at).toLocaleString('pt-BR')}`;
      if(ev.justificativa) txt += ` — motivo: ${ev.justificativa}`;
      if(ev.protocolo) txt += ` — protocolo do cancelamento: ${ev.protocolo}`;
      el.textContent = txt;
    });
  } catch(err){
    console.error('Falha ao carregar dados do cancelamento da NFC-e', err);
  }
}

$('fiscal-cancelar-justificativa').addEventListener('input', atualizarEstadoModalCancelarNfce);
$('btn-fiscal-cancelar-voltar').addEventListener('click', fecharModalCancelarNfce);
$('btn-fiscal-cancelar-confirmar').addEventListener('click', confirmarCancelamentoNfce);

// ---------- Chamada real de emissão (Edge Function) + mensagens padronizadas ----------
// REVISÃO FISCAL 2 (Módulo Bar): a ordem das duas checagens abaixo foi invertida. Quando a Edge
// Function responde com um status HTTP de erro (4xx/5xx — ex.: a nova trava "comanda ainda possui
// saldo pendente" do Ponto 3, ou a já existente "venda cancelada/estornada"), o supabase-js marca
// `error` como verdadeiro MAS o corpo JSON da resposta (com a mensagem específica, em `data.error`)
// continua chegando em `data` — mesmo padrão já usado (e correto) em chamarUploadCertificado/
// btn-registrar-emitente (fiscal-upload-certificado/fiscal-configurar-emitente), poucas linhas
// abaixo neste mesmo arquivo: `(data && data.error) || error.message`. Antes desta revisão, este
// bloco checava `error` PRIMEIRO e retornava sempre a mensagem genérica "Não foi possível concluir
// a emissão...", descartando a mensagem específica em `data.error` (isto incluía, por exemplo, a
// mensagem "Esta comanda ainda possui saldo pendente e não pode emitir documento fiscal." e também
// a mensagem — já existente — de venda cancelada/estornada, que nunca chegava a aparecer para o
// usuário). Corrigido checando `data?.error` primeiro.
// P1: fiscal_emitir_nota devolve TODOS os documentos da venda (do mais antigo ao mais novo). Uma NFC-e antiga
// REJEITADA não pode ser a escolhida quando já existe uma ativa (nao_emitida/processando/autorizada): o índice
// único do banco só admite UMA NFC-e ativa por venda, e é nela que a Edge informa o estado real (inclusive
// "situação desconhecida"). Sem nenhuma ativa, usa a mais recente.
function nfceDocParaEmitir(docs){
  const nfces = (docs || []).filter(d => d.tipo_documento === 'nfce');
  return nfces.find(d => d.status !== 'rejeitada' && d.status !== 'cancelada') || nfces[nfces.length - 1] || undefined;
}

async function chamarEmissaoRealNFCe(documentoFiscalId){
  try {
    const { data, error } = await supabase.functions.invoke('fiscal-emitir-documento', {
      body: { documento_fiscal_id: documentoFiscalId }
    });
    if(data && data.error){
      return { status: 'erro', mensagem: data.error };
    }
    if(error){
      let resposta=data;
      if(!resposta && typeof error.context?.json === 'function'){try{resposta=await error.context.json();}catch{}}
      return { status: 'erro', mensagem: resposta?.error || 'Não foi possível concluir a emissão. Tente novamente ou verifique a configuração fiscal.' };
    }
    return data;
  } catch(err){
    return { status: 'erro', mensagem: 'Não foi possível concluir a emissão. Tente novamente ou verifique a configuração fiscal.' };
  }
}

function mensagemResultadoFiscal(resultado){
  if(resultado.status === 'autorizada'){
    return `<div class="msg success">NFC-e autorizada com sucesso.${resultado.numero ? ' Número: ' + escapeHtml(String(resultado.numero)) : ''}</div>`;
  }
  if(resultado.status === 'rejeitada'){
    return `<div class="msg error">NFC-e rejeitada pela SEFAZ: ${escapeHtml(resultado.xMotivo || 'motivo não informado')}</div>`;
  }
  if(resultado.status === 'processando'){
    return '<div class="msg error">Emissão ainda em processamento. Consulte novamente em instantes.</div>';
  }
  if(resultado.status === 'situacao_desconhecida'){
    // P1: a Edge não sabe se a SEFAZ autorizou. Não oferece "tentar de novo": orienta a consulta.
    const titulo = resultado.categoria === 'denegacao' ? 'NFC-e denegada pela SEFAZ.' : 'Situação da NFC-e desconhecida.';
    return `<div class="msg error"><strong>${titulo}</strong> ${escapeHtml(resultado.mensagem || 'Não emita novamente; consulte a situação da nota antes de qualquer nova tentativa.')}</div>`;
  }
  return `<div class="msg error">${escapeHtml(resultado.mensagem || 'Não foi possível concluir a emissão. Tente novamente ou verifique a configuração fiscal.')}</div>`;
}

async function emitirNotaDaVenda(vendaId){
  $('fiscal-venda-msg').innerHTML = '<div class="msg success">Emitindo NFC-e...</div>';
  if(await ctgContingenciaAtiva()){      // Migration 041
    await ctgFluxoEmitir(vendaId, $('fiscal-venda-msg'));
    await abrirVendaFiscalPorId(vendaId);
    carregarFiscal();
    return;
  }
  const { data: docs, error } = await supabase.rpc('fiscal_emitir_nota', { p_venda_id: vendaId });
  if(error){
    $('fiscal-venda-msg').innerHTML = `<div class="msg error">Erro ao preparar emissão: ${error.message}</div>`;
    return;
  }

  const docNfce = nfceDocParaEmitir(docs);
  if(docNfce){
    const resultado = await chamarEmissaoRealNFCe(docNfce.id);
    $('fiscal-venda-msg').innerHTML = mensagemResultadoFiscal(resultado);
    if(ctgFalhaTecnicaDoResultado(resultado)) await ctgTentarContingenciaPorFalha(docNfce.id, vendaId, $('fiscal-venda-msg'));   // Migration 042
  }

  await abrirVendaFiscalPorId(vendaId);
  carregarFiscal();
}

// =====================================================================
// TESTE-CTG:BEGIN — "Testar contingência (homologação)" (teste CONTROLADO; não é a contingência real nem automática)
// Só aparece para quem tem o módulo Fiscal e quando a configuração fiscal da empresa é EXATAMENTE "homologacao" (lida do banco, nunca de variável
// da tela). A trava de verdade está no backend (Edge fiscal-emitir-documento: secret FISCAL_CTG_TESTE_HOMOLOG, ambiente, permissão). Reaproveita
// fiscal_emitir_nota (cria/localiza o documento sem duplicar) e a mesma Edge da emissão normal com o pedido de teste. NUNCA marca autorizada sem
// cStat 100/150 + protocolo + chave vindos da SEFAZ; nunca reenvia nota de situação desconhecida; não aciona a contingência real.
// =====================================================================
let ctgTesteUltimo = null;      // { vendaId, resposta } — último diagnóstico mostrado
function ctgTesteTentativaDe(doc){
  const t = doc && doc.retorno_provedor && doc.retorno_provedor.emissao_tentativa;
  return t && typeof t === 'object' ? t : {};
}
// O teste só roda em venda SEM NFC-e, com NFC-e ainda "nao_emitida", ou "rejeitada" por um teste anterior (a SEFAZ não recebeu nada).
function ctgTesteDocElegivel(docs){
  const nfces = (docs || []).filter(d => d.tipo_documento === 'nfce');
  if(nfces.length === 0) return true;
  const ativo = nfceDocParaEmitir(nfces);
  if(!ativo) return false;
  if(ativo.status === 'nao_emitida') return true;
  if(ativo.status === 'rejeitada'){
    const envios = ctgTesteTentativaDe(ativo).envios;
    const ult = Array.isArray(envios) ? envios[envios.length - 1] : null;
    return !!(ult && ult.modo === 'teste_contingencia_homologacao');
  }
  return false;
}
async function ctgTesteAmbienteHomologacao(){
  try {
    const empresaId = await obterEmpresaId();
    const { data, error } = await supabase.from('configuracoes_fiscais').select('nfce_ambiente').eq('empresa_id', empresaId).maybeSingle();
    return !error && !!data && data.nfce_ambiente === 'homologacao';
  } catch(_){ return false; }
}
async function ctgTesteMontarBotao(venda, documentos, acoes){
  try {
    if(venda.cancelada_em || !podeAcessar('fiscal') || !ctgTesteDocElegivel(documentos)) return;
    if(!(await ctgTesteAmbienteHomologacao())) return;
    if(fiscalVendaAbertaId !== venda.id || acoes.querySelector('#btn-fiscal-testar-ctg')) return;     // outra venda foi aberta enquanto isto carregava
    const btn = document.createElement('button');
    btn.type = 'button'; btn.className = 'btn-secondary'; btn.id = 'btn-fiscal-testar-ctg'; btn.style.marginLeft = '8px';
    btn.textContent = 'Testar contingência (homologação)';
    btn.title = 'Teste controlado em HOMOLOGAÇÃO: envia uma NFC-e de teste com tpEmis=9 à Dados Jah. Não é a contingência real.';
    btn.addEventListener('click', () => ctgTesteConfirmar(venda.id));
    acoes.appendChild(btn);
  } catch(_){ /* sem botão: a emissão normal não é afetada */ }
}
function ctgTesteConfirmar(vendaId){
  ctgAbrirModal({
    titulo: 'Testar contingência (homologação)',
    corpo: '<p class="modal-section-hint" style="margin-top:0;">Este é um <b>teste controlado em homologação</b>, não a contingência real. Ao confirmar:</p>'
      + '<p class="modal-section-hint">1. É enviada <b>uma</b> NFC-e de teste à Dados Jah com <b>tpEmis=9</b>, <b>dhCont</b> e <b>xJust</b>, usando o documento fiscal desta venda (nenhum documento duplicado).</p>'
      + '<p class="modal-section-hint">2. É consumido o <b>próximo número</b> da série; o contador nunca volta atrás. A nota <b>não tem validade fiscal</b>.</p>'
      + '<p class="modal-section-hint">3. HTTP 200/201 ou "processed" <b>não</b> é autorização. Se não vier cStat 100/150 com protocolo e chave, o documento fica <b>bloqueado em "processando"</b>: não reenvie, consulte a situação.</p>'
      + '<p class="modal-section-hint">4. Notas já autorizadas não são alteradas nem reenviadas.</p>',
    acoes: [
      { texto: 'Cancelar', fecha: true },
      { texto: 'Enviar teste', classe: 'btn-accent', id: 'btn-ctg-teste-confirmar', fn: async () => { ctgFecharModalConcluido(); await ctgTesteExecutar(vendaId); } }
    ]
  });
}
async function ctgTesteChamarEdge(documentoFiscalId){
  const falha = { status: 'erro', mensagem: 'Não foi possível concluir o teste. Se o envio chegou a sair, o documento fica bloqueado: consulte a situação antes de qualquer nova ação.' };
  try {
    const { data, error } = await supabase.functions.invoke('fiscal-emitir-documento', { body: { documento_fiscal_id: documentoFiscalId, teste_contingencia_homologacao: true } });
    let r = data;
    if(!r && error && error.context && typeof error.context.json === 'function'){ try { r = await error.context.json(); } catch(_){ r = null; } }
    return (r && typeof r === 'object') ? r : falha;
  } catch(_){ return falha; }
}
async function ctgTesteExecutar(vendaId){
  const msg = $('fiscal-venda-msg');
  if(!podeAcessar('fiscal') || !(await ctgTesteAmbienteHomologacao())){
    msg.innerHTML = '<div class="msg error">O teste de contingência só está disponível em HOMOLOGAÇÃO, para usuários do módulo Fiscal. Nada foi enviado.</div>';
    return;
  }
  msg.innerHTML = '<div class="msg success">Preparando o documento fiscal da venda...</div>';
  const { data: docs, error } = await supabase.rpc('fiscal_emitir_nota', { p_venda_id: vendaId });
  if(error){ msg.innerHTML = `<div class="msg error">Erro ao preparar o teste: ${escapeHtml(error.message || '')}. Nada foi enviado.</div>`; return; }
  const doc = nfceDocParaEmitir(docs);
  if(!doc){ msg.innerHTML = '<div class="msg error">Esta venda não tem item de mercadoria para gerar NFC-e. Nada foi enviado.</div>'; return; }
  if(!ctgTesteDocElegivel([doc])){
    msg.innerHTML = `<div class="msg error">Esta venda já tem NFC-e na situação "${escapeHtml(String(doc.status))}". O teste só roda em documento ainda não emitido. Nada foi enviado.</div>`;
    await abrirVendaFiscalPorId(vendaId);
    return;
  }
  msg.innerHTML = '<div class="msg success">Enviando o teste de contingência à Dados Jah (homologação)... não feche esta tela.</div>';
  const r = await ctgTesteChamarEdge(doc.id);
  ctgTesteUltimo = { vendaId, resposta: r };
  if(r.status === 'teste_contingencia_recusado' || r.status === 'teste_contingencia_abortado') msg.innerHTML = `<div class="msg error">${escapeHtml(r.mensagem || 'Teste recusado.')} Nada foi autorizado.</div>`;
  else if(r.error) msg.innerHTML = `<div class="msg error">${escapeHtml(String(r.error))}</div>`;
  else msg.innerHTML = mensagemResultadoFiscal(r);
  await abrirVendaFiscalPorId(vendaId);
  carregarFiscal();
}
const ctgTesteSN = (v) => v === true ? '<b>Sim</b>' : v === false ? '<b>Não</b>' : '—';
const ctgTesteTxt = (v) => (v === null || v === undefined || v === '') ? '—' : escapeHtml(String(v));
function ctgTesteRenderUltimo(vendaId){
  const box = $('fiscal-venda-teste-ctg'); if(!box) return;
  const u = ctgTesteUltimo;
  const d = u && u.vendaId === vendaId && u.resposta ? u.resposta.teste_contingencia : null;
  if(!d){ box.innerHTML = ''; box.classList.add('hidden'); return; }
  const l = (rot, val) => `<tr><td style="padding:3px 12px 3px 0;color:var(--ink-soft,#666);">${rot}</td><td style="padding:3px 0;">${val}</td></tr>`;
  const ide = d.payload_ide_enviado || {};
  const x = d.xml || {}; const dn = d.danfe || {};
  const chaveEnv = d.chDfe ? ctgChaveGrupos(d.chDfe) : '—';
  const chavePrev = d.chave_prevista ? ctgChaveGrupos(d.chave_prevista) : '—';
  const classe = d.classificacao_do_erp;
  const classeTxt = classe === 'autorizada' ? 'Autorizada pela SEFAZ' : classe === 'rejeitada' ? 'Rejeitada pela SEFAZ' : classe === 'denegada' ? 'Denegada' : 'Desconhecida (NÃO é autorização)';
  box.innerHTML = '<div class="ctg-card" id="ctg-teste-diag"><h3>Teste de contingência (homologação) — diagnóstico</h3>'
    + `<p><b>${escapeHtml(d.leitura || '')}</b></p>`
    + `<p style="font-size:12px;">${escapeHtml(d.aviso || '')}</p>`
    + '<h4 style="margin:12px 0 4px;">O que o ERP enviou (grupo ide)</h4><table>'
    + l('tpEmis', ctgTesteTxt(ide.tpEmis)) + l('tpAmb', ctgTesteTxt(ide.tpAmb)) + l('dhEmi', ctgTesteTxt(ide.dhEmi)) + l('dhCont', ctgTesteTxt(ide.dhCont)) + l('xJust', ctgTesteTxt(ide.xJust))
    + l('Série / nº / cNF', `${ctgTesteTxt(ide.serie)} / ${ctgTesteTxt(ide.nNF)} / ${ctgTesteTxt(ide.cNF)}`)
    + l('Payload tem tpEmis=9, dhCont e xJust', ctgTesteSN(d.payload_tem_tpEmis_dhCont_xJust))
    + l('Chave prevista pelo ERP', `${escapeHtml(chavePrev)} (DV válido: ${ctgTesteSN(d.chave_prevista_valida)}; tpEmis na chave: <b>${ctgTesteTxt(d.chave_prevista_tpEmis)}</b>)`)
    + '</table>'
    + '<h4 style="margin:12px 0 4px;">Resposta da API</h4><table>'
    + l('Resposta recebida', ctgTesteSN(d.resposta_recebida)) + l('HTTP', ctgTesteTxt(d.http_status)) + l('cStat', ctgTesteTxt(d.cStat)) + l('xMotivo', ctgTesteTxt(d.xMotivo))
    + l('situation / situationDfe', `${ctgTesteTxt(d.situation)} / ${ctgTesteTxt(d.situationDfe)}`) + l('Protocolo de autorização', ctgTesteSN(d.tem_protocolo))
    + l('Classificação do ERP', escapeHtml(classeTxt))
    + l('Chave devolvida', `${escapeHtml(chaveEnv)} (DV válido: ${ctgTesteSN(d.chDfe_dv_valido)}; tpEmis: <b>${ctgTesteTxt(d.chDfe_tpEmis)}</b>; igual à prevista: ${ctgTesteSN(d.chDfe_igual_a_prevista)})`)
    + (d.corpo_http_erro ? l('Corpo do erro (sem credenciais)', escapeHtml(d.corpo_http_erro)) : '')
    + '</table>'
    + '<h4 style="margin:12px 0 4px;">XML devolvido (conteúdo não exibido)</h4><table>'
    + l('XML presente', `${ctgTesteSN(x.presente)}${x.tamanho ? ' (' + escapeHtml(String(x.tamanho)) + ' caracteres)' : ''}${x.via_link ? ' · via link' : ''}`)
    + l('tpEmis = 9', ctgTesteSN(x.tem_tpEmis_9)) + l('dhCont (igual ao enviado)', `${ctgTesteSN(x.tem_dhCont)} (${ctgTesteSN(x.dhCont_igual_ao_enviado)})`) + l('xJust (igual ao enviado)', `${ctgTesteSN(x.tem_xJust)} (${ctgTesteSN(x.xJust_igual_ao_enviado)})`)
    + l('Assinatura (Signature)', ctgTesteSN(x.tem_assinatura)) + l('QR Code (infNFeSupl)', ctgTesteSN(x.tem_infNFeSupl && x.tem_qrCode)) + l('Protocolo no XML (protNFe)', ctgTesteSN(x.tem_protNFe))
    + '</table>'
    + '<h4 style="margin:12px 0 4px;">DANFE</h4><table>' + l('PDF presente', ctgTesteSN(dn.pdf_presente)) + l('Link do PDF presente', ctgTesteSN(dn.pdf_link_presente)) + '</table>'
    + '<h4 style="margin:12px 0 4px;">Conferir manualmente</h4>'
    + '<ul style="margin:4px 0 0 18px;">' + (Array.isArray(d.conferir_manualmente) ? d.conferir_manualmente.map(c => `<li>${escapeHtml(String(c))}</li>`).join('') : '') + '</ul></div>';
  box.classList.remove('hidden');
}
// TESTE-CTG:END

// =====================================================================
// CTG:BEGIN — Contingência offline de NFC-e (modelo 65, tpEmis=9) — Migration 041
// Princípios: (1) o navegador NUNCA guarda certificado, senha ou chave privada e NUNCA é o único armazenamento da nota pendente (o documento,
// o XML e o histórico ficam no banco); (2) nada aqui declara "autorizada" sem o protocolo gravado pelo banco; (3) nenhuma entrada automática em
// contingência: o usuário do módulo Fiscal ativa (motivo técnico + justificativa) OU, só se o servidor permitir (Migration 42: chave ligada, motor confirmado,
// falha técnica comprovada e nenhuma autorização na SEFAZ), a ativação por falha técnica; rejeição/erro cadastral NUNCA aciona; (4) "emitida" = DANFE impresso e confirmado pelo
// operador (art. 42 §3) — impressão que falha NÃO marca a nota como emitida.
// =====================================================================
const CTG_MOTIVOS = {
  indisponibilidade_sefaz: 'Indisponibilidade da SEFAZ (problema técnico)',
  falha_internet: 'Falha de internet / comunicação no estabelecimento',
  falha_comunicacao_provedor: 'Falha de comunicação com o provedor fiscal (Dados Jah)',
  falha_tecnica_emissor: 'Falha técnica no sistema emissor',
  outro_tecnico: 'Outro problema técnico (descreva na justificativa)'
};
const CTG_ROTULO_STATUS = {
  preparando: { texto: 'Preparando — sem XML, NÃO emitida', classe: 'status-aviso2' },
  preparado: { texto: 'Documento preparado — DANFE ainda não impresso', classe: 'status-aviso2' },
  danfe_impresso: { texto: 'DANFE impresso — pendente de autorização', classe: 'status-aviso2' },
  transmitindo: { texto: 'Transmitindo...', classe: 'status-aviso2' },
  resultado_desconhecido: { texto: 'Resultado desconhecido — consultar', classe: 'status-baixo' },
  rejeitado: { texto: 'Rejeitado pela SEFAZ — regenerar', classe: 'status-baixo' },
  denegado: { texto: 'Denegado pela SEFAZ', classe: 'status-baixo' },
  autorizado: { texto: 'Autorizado (protocolo recebido)', classe: 'status-ok' },
  descartado: { texto: 'Descartado (nunca impresso)', classe: 'status-neutro' }
};
const CTG_STATUS_PENDENTES = ['preparando', 'preparado', 'danfe_impresso', 'transmitindo', 'resultado_desconhecido', 'rejeitado', 'denegado'];
const CTG_ROTULO_RECONC = { nota_sem_retorno: 'Nota enviada sem resposta (antes da contingência)', numero_descartado: 'Número reservado e descartado', lacuna_numeracao: 'Lacuna na numeração' };
const CTG_ACAO_SUGERIDA = {
  consultar_e_cancelar_art40: 'Consultar a SEFAZ; se autorizada e a operação não ocorreu, cancelar (art. 40)',
  inutilizar_art41: 'Inutilizar a faixa na SEFAZ (art. 41)',
  consultar_art44: 'Consultar a SEFAZ e conciliar (art. 44)'
};
const CTG = { status: null, indisponivel: false, itens: [], reconc: [], filtro: 'pendentes', ultimaLeitura: 0, timer: null };

function ctgPodeFiscal(){ return podeAcessar('fiscal'); }
function ctgFmtDh(iso){
  if(!iso) return '—';
  const d = new Date(iso); if(isNaN(d)) return '—';
  return d.toLocaleDateString('pt-BR') + ' ' + d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });
}
function ctgChaveGrupos(c){ return String(c || '').replace(/\D/g, '').replace(/(\d{4})(?=\d)/g, '$1 ').trim(); }
function ctgMsgErro(err){
  const m = String((err && err.message) || err || 'Erro desconhecido.');
  return m.replace(/^[^:]*\b(FISCAL_[A-Z_]+):\s*/, '').replace(/^EVIDÊNCIA INSUFICIENTE:\s*/i, 'Evidência insuficiente: ').slice(0, 400);
}
function ctgFuncaoAusente(err){
  const m = String((err && (err.message || err.details)) || '');
  return !!err && (err.code === 'PGRST202' || err.code === '42883' || /Could not find the function|does not exist/i.test(m));
}
// Espelha private.fiscal_ctg_xjust_valida (SQL) e problemaNaJustificativa (Edge): o banco é quem decide; isto só evita ida e volta.
function ctgProblemaJustificativa(x){
  if(typeof x !== 'string') return 'Informe a justificativa.';
  if(x.length < 15) return 'A justificativa precisa ter pelo menos 15 caracteres.';
  if(x.length > 256) return 'A justificativa pode ter no máximo 256 caracteres.';
  if(x !== x.trim()) return 'Remova os espaços no início e no fim da justificativa.';
  if(/\s{2,}/.test(x)) return 'Remova os espaços duplos da justificativa.';
  if(/[<>&"']/.test(x)) return 'Não use os símbolos < > & " \' na justificativa.';
  if(/[^ -~ -ÿ]/.test(x)) return 'Use apenas letras, números e acentos comuns (sem emojis ou símbolos especiais).';
  return null;
}
function ctgStatusInfo(s){ return CTG_ROTULO_STATUS[s] || { texto: String(s || '—'), classe: 'status-neutro' }; }
function ctgVencido(r){ return !!r && r.vencido === true; }

// ---------- status (RPC) ----------
async function ctgCarregarStatus(forcar){
  if(!forcar && Date.now() - CTG.ultimaLeitura < 15000 && CTG.status) return CTG.status;
  try {
    const { data, error } = await supabase.rpc('fiscal_contingencia_status');
    if(error){
      if(ctgFuncaoAusente(error)){ CTG.indisponivel = true; CTG.status = null; }
      // sem permissão (nem fiscal nem pdv) ou falha de rede: não derruba nenhuma tela; apenas não há faixa
      else CTG.status = null;
    } else { CTG.indisponivel = false; CTG.status = data; CTG.ultimaLeitura = Date.now(); }
  } catch(_){ CTG.status = null; }
  ctgAtualizarFaixas();
  return CTG.status;
}
// Usado antes de qualquer emissão: leitura sempre FRESCA. Falha de leitura NÃO bloqueia a emissão normal (o banco também a bloqueia se houver episódio ativo).
async function ctgContingenciaAtiva(){
  const st = await ctgCarregarStatus(true);
  return !!(st && st.ativa === true);
}
function ctgAtualizarFaixas(){
  const st = CTG.status;
  const faixa = $('ctg-pdv-faixa');
  if(faixa){
    if(st && st.ativa && st.contingencia){
      const pend = Object.entries(st.contagens || {}).filter(([k]) => CTG_STATUS_PENDENTES.includes(k)).reduce((a, [, n]) => a + Number(n || 0), 0);
      $('ctg-pdv-faixa-txt').innerHTML = '<b>CONTINGÊNCIA OFFLINE DE NFC-e ATIVA</b> — as NFC-e emitidas ficam <b>PENDENTES DE AUTORIZAÇÃO</b> (não valem como autorizadas até a SEFAZ responder). '
        + '<small>Desde ' + escapeHtml(ctgFmtDh(st.contingencia.dh_inicio)) + ' · ' + escapeHtml(CTG_MOTIVOS[st.contingencia.motivo_codigo] || '') + ' · pendentes: ' + pend + (st.vencidos > 0 ? ' · <u>' + st.vencidos + ' com prazo vencido</u>' : '') + '</small>';
      faixa.classList.remove('hidden');
    } else if(st && !st.ativa && ((st.contagens && CTG_STATUS_PENDENTES.some(k => Number(st.contagens[k] || 0) > 0)) || st.reconciliacao_pendente > 0)){
      // contingência encerrada, mas ainda há notas a transmitir/reconciliar: lembrete discreto, não bloqueia nada
      const pend = CTG_STATUS_PENDENTES.reduce((a, k) => a + Number((st.contagens || {})[k] || 0), 0);
      $('ctg-pdv-faixa-txt').innerHTML = '<b>NFC-e em contingência aguardando autorização: ' + pend + '</b> <small>' + (st.vencidos > 0 ? '· ' + st.vencidos + ' com prazo vencido ' : '') + '· abra Fiscal › Notas em contingência</small>';
      faixa.classList.remove('hidden');
    } else faixa.classList.add('hidden');
  }
  const badge = $('ctg-tab-badge');
  if(badge){
    const n = st ? CTG_STATUS_PENDENTES.reduce((a, k) => a + Number((st.contagens || {})[k] || 0), 0) : 0;
    badge.textContent = String(n); badge.classList.toggle('hidden', !(n > 0 || (st && st.ativa)));
    if(st && st.ativa && n === 0) badge.textContent = '!';
  }
}
function ctgIniciarAtualizacaoPeriodica(){
  if(CTG.timer) return;
  CTG.timer = setInterval(() => {
    const pdvAberto = !$('view-pdv').classList.contains('hidden');
    const fiscalAberto = !$('view-fiscal').classList.contains('hidden');
    if(!pdvAberto && !fiscalAberto) return;
    ctgCarregarStatus(true).then(() => { if(fiscalAberto && FCP.aba === 'contingencia') ctgRenderStatus(); });
  }, 60000);
}

// ---------- aba Fiscal › Notas em contingência ----------
async function ctgAbrirAba(){
  $('ctg-msg').innerHTML = ''; ctgMsgLote('');
  $('btn-ctg-ativar').classList.add('hidden'); $('btn-ctg-encerrar').classList.add('hidden');
  const st = await ctgCarregarStatus(true);
  if(CTG.indisponivel){
    $('ctg-status-card').innerHTML = '<div class="ctg-card ctg-indisp"><h3>Contingência ainda não instalada no banco</h3><p>A Migration 041 não foi aplicada neste projeto. Nada muda na emissão normal de NFC-e.</p></div>';
    $('ctg-tabela-body').innerHTML = ''; $('ctg-vazio').classList.remove('hidden'); $('ctg-reconc-body').innerHTML = ''; $('ctg-reconc-vazio').classList.remove('hidden');
    return;
  }
  if(!st){ $('ctg-msg').innerHTML = '<div class="msg error">Não foi possível ler a situação da contingência. Verifique a conexão e permissão do usuário (Fiscal ou PDV).</div>'; return; }
  ctgRenderStatus();
  await Promise.all([ctgCarregarLista(), ctgCarregarReconc()]);
  ctgRegularizarAutomatico('aba');
}
function ctgRenderStatus(){
  const st = CTG.status; if(!st) return;
  const card = $('ctg-status-card');
  const c = st.contagens || {};
  const n = (k) => Number(c[k] || 0);
  const pend = CTG_STATUS_PENDENTES.reduce((a, k) => a + n(k), 0);
  const kpis = '<div class="ctg-kpis">'
    + `<div class="ctg-kpi"><b>${pend}</b><span>pendentes de autorização</span></div>`
    + `<div class="ctg-kpi"><b>${n('preparando') + n('preparado')}</b><span>preparadas, sem DANFE impresso</span></div>`
    + `<div class="ctg-kpi"><b>${n('danfe_impresso')}</b><span>DANFE impresso, a transmitir</span></div>`
    + `<div class="ctg-kpi ${n('resultado_desconhecido') ? 'ctg-kpi-alerta' : ''}"><b>${n('resultado_desconhecido')}</b><span>resultado desconhecido</span></div>`
    + `<div class="ctg-kpi ${n('rejeitado') + n('denegado') ? 'ctg-kpi-alerta' : ''}"><b>${n('rejeitado') + n('denegado')}</b><span>rejeitadas / denegadas</span></div>`
    + `<div class="ctg-kpi ${st.vencidos ? 'ctg-kpi-alerta' : ''}"><b>${Number(st.vencidos || 0)}</b><span>com prazo vencido</span></div>`
    + `<div class="ctg-kpi"><b>${Number(st.reconciliacao_pendente || 0)}</b><span>pendências de reconciliação</span></div></div>`;
  const amb = st.tp_amb === '1' ? 'Produção' : 'Homologação';
  const prox = st.proximo_prazo ? `<p>Próximo prazo de transmissão: <b>${escapeHtml(ctgFmtDh(st.proximo_prazo))}</b>.</p>` : '';
  let html;
  if(st.ativa && st.contingencia){
    html = `<div class="ctg-card ctg-ativa"><h3>Contingência ATIVA — ${escapeHtml(amb)}</h3>`
      + `<p>Desde <b>${escapeHtml(ctgFmtDh(st.contingencia.dh_inicio))}</b> · Motivo: ${escapeHtml(CTG_MOTIVOS[st.contingencia.motivo_codigo] || st.contingencia.motivo_codigo)}.</p>`
      + `<p>Justificativa (vai no XML): <i>${escapeHtml(st.contingencia.justificativa || '')}</i></p>`
      + `<p>A emissão normal de NFC-e está <b>suspensa</b> neste ambiente enquanto a contingência estiver ativa. No PDV, as vendas passam a gerar NFC-e em contingência, que ficam <b>pendentes de autorização</b>.</p>${prox}${kpis}</div>`;
  } else if(!st.motor_apto){
    html = `<div class="ctg-card ctg-indisp"><h3>Emissão em contingência INDISPONÍVEL</h3>`
      + `<p>O serviço em nuvem que gera e assina a NFC-e tpEmis=9 <b>ainda não foi confirmado</b> neste sistema (motor atual: <b>${escapeHtml(st.motor_ativo || 'nenhum')}</b>). Por isso a contingência não pode ser ativada e <b>a emissão normal continua funcionando como sempre</b>.</p>`
      + `<p>Para habilitar é preciso confirmar, por escrito, a capacidade do serviço em nuvem que gera e assina a NFC-e (Dados Jah ou serviço seguro próprio). Veja a documentação de publicação.</p>${prox}${kpis}</div>`;
  } else if(!st.uf_habilitada){
    html = `<div class="ctg-card ctg-indisp"><h3>Contingência não habilitada para esta UF</h3><p>Esta versão foi validada apenas para Minas Gerais. UF da empresa: <b>${escapeHtml(st.uf || '—')}</b>.</p>${prox}${kpis}</div>`;
  } else {
    html = `<div class="ctg-card"><h3>Contingência inativa — ${escapeHtml(amb)}</h3><p>A emissão normal de NFC-e está em uso. Ative a contingência <b>somente</b> se houver problema técnico (internet, SEFAZ, provedor ou emissor). Rejeição de dados fiscais <b>não</b> é motivo.</p>${prox}${kpis}</div>`;
  }
  card.innerHTML = html;
  const podeF = ctgPodeFiscal();
  $('btn-ctg-ativar').classList.toggle('hidden', !(podeF && !st.ativa && st.motor_apto && st.uf_habilitada));
  $('btn-ctg-encerrar').classList.toggle('hidden', !(podeF && st.ativa));
}
// ---------- Notas em contingência: pendências da empresa (Migration 042) ----------
// A aba abre carregando TODAS as pendências, sem pesquisa. "Emitida" = DANFE impresso em contingência; "aguardando emissão fiscal" = venda
// salva cuja NFC-e NÃO foi emitida (nada fiscalmente válido existe ainda). Só sai da lista quando a SEFAZ autoriza.
CTG.sel = new Set();
CTG.pendentesIndisponivel = false;
CTG.paramsLista = { motor_apto: false, ativacao_automatica: false };
function ctgChaveLinha(r){ return r.origem === 'emissao_normal_pendente' ? r.documento_fiscal_id : r.id; }
function ctgSelecionavel(r){
  return ctgPodeFiscal() && r.origem !== 'emissao_normal_pendente' && (r.transmissivel === true || (r.exige_consulta === true && r.acao !== 'aguardar'));
}
async function ctgCarregarLista(){
  const { data, error } = await supabase.rpc('fiscal_contingencia_pendentes_listar', { p_limite: 500 });
  if(error){
    if(ctgFuncaoAusente(error)){
      CTG.pendentesIndisponivel = true; CTG.itens = [];
      $('ctg-msg').innerHTML = '<div class="msg error">A lista de notas pendentes ainda não foi instalada no banco (Migration 042).</div>';
    } else $('ctg-msg').innerHTML = `<div class="msg error">${escapeHtml(ctgMsgErro(error))}</div>`;
    ctgRenderLista(); return;
  }
  CTG.pendentesIndisponivel = false;
  CTG.itens = (data && data.itens) || [];
  CTG.paramsLista = { motor_apto: !!(data && data.motor_apto), ativacao_automatica: !!(data && data.ativacao_automatica), retransmissao_automatica: !!(data && data.retransmissao_automatica), modo_post: !!(data && data.modo_post) };
  const vivos = new Set(CTG.itens.map(ctgChaveLinha));
  CTG.sel.forEach(k => { if(!vivos.has(k)) CTG.sel.delete(k); });          // saiu da lista (autorizada/descartada): sai da seleção
  ctgRenderLista();
}
function ctgAcoesDaLinha(r){
  const podeF = ctgPodeFiscal(); const b = [];
  const btn = (acao, txt, cls, idv) => `<button type="button" class="${cls || 'btn-secondary'}" data-ctg-acao="${acao}" data-ctg-id="${escapeHtml(idv || r.id)}">${txt}</button>`;
  if(r.origem === 'emissao_normal_pendente'){
    if(podeF){ b.push(btn('consultar', 'Consultar situação', 'btn-secondary', r.documento_fiscal_id)); b.push(btn('ativarfalha', 'Verificar contingência', 'btn-secondary', r.documento_fiscal_id)); }
    return b.join('');
  }
  if(r.status === 'preparando') b.push(btn('preparar', CTG.paramsLista.modo_post ? 'Tentar enviar agora' : 'Preparar XML', 'btn-accent'), btn('descartar', 'Descartar'));
  else if(r.status === 'preparado') b.push(btn('imprimir', 'Imprimir DANFE', 'btn-accent'), btn('descartar', 'Descartar'));
  else if(r.status === 'danfe_impresso'){ b.push(btn('imprimir', 'Reimprimir DANFE')); if(podeF) b.push(btn('transmitir', 'Transmitir à SEFAZ', 'btn-accent')); }
  else if(r.status === 'resultado_desconhecido'){ if(r.emitida || !CTG.paramsLista.modo_post) b.push(btn('imprimir', 'Reimprimir DANFE')); if(podeF) b.push(btn('consultar', 'Consultar situação')); }
  else if(r.status === 'transmitindo'){ if(r.acao === 'consultar' && podeF) b.push(btn('consultar', 'Consultar situação')); }
  else if(r.status === 'rejeitado'){ if(r.emitida || !CTG.paramsLista.modo_post) b.push(btn('imprimir', 'Reimprimir DANFE')); if(podeF) b.push(btn('regenerar', 'Regenerar', 'btn-accent')); }
  b.push(btn('detalhes', 'Detalhes'));
  return b.join('');
}
function ctgRenderLista(){
  const body = $('ctg-tabela-body'); body.innerHTML = '';
  $('ctg-vazio').classList.toggle('hidden', CTG.itens.length > 0);
  CTG.itens.forEach(r => {
    const normal = r.origem === 'emissao_normal_pendente';
    const post = !normal && CTG.paramsLista.modo_post && !r.emitida;      // Migration 44: sem DANFE fiscal antes da autorização
    let st = normal ? { texto: 'Aguardando emissão fiscal', classe: 'status-neutro' } : ctgStatusInfo(r.status);
    if(post && r.status === 'preparando') st = { texto: 'Pendente de autorização — NÃO autorizada (aguardando a SEFAZ)', classe: 'status-aviso2' };
    const tag = r.emitida
      ? '<span class="ctg-tag ctg-tag-emitida">NFC-e emitida em contingência</span>'
      : '<span class="ctg-tag ctg-tag-aguarda">' + (normal ? 'Venda aguardando emissão fiscal — NFC-e NÃO emitida' : (post ? 'Pendente de autorização — sem DANFE fiscal até a SEFAZ autorizar' : 'Aguardando emissão fiscal — DANFE não impresso')) + '</span>';
    const sel = ctgSelecionavel(r);
    const chave = ctgChaveLinha(r);
    const tr = document.createElement('tr');
    tr.innerHTML = `<td>${sel ? `<input type="checkbox" class="ctg-sel" data-ctg-sel="${escapeHtml(chave)}" ${CTG.sel.has(chave) ? 'checked' : ''} aria-label="Selecionar nota ${escapeHtml(String(r.numero || ''))}">` : ''}</td>`
      + `<td>${r.numero ? '<b>' + escapeHtml(String(r.numero)) + '</b> / ' + escapeHtml(String(r.serie || '')) : '—'}${normal && r.numero ? '<div class="ctg-contador">número reservado</div>' : ''}${r.chave_acesso ? '<div class="ctg-chave">' + escapeHtml(ctgChaveGrupos(r.chave_acesso)) + '</div>' : ''}</td>`
      + `<td>${escapeHtml(ctgFmtDh(r.data_hora))}</td>`
      + `<td>${r.numero_venda ? '#' + escapeHtml(String(r.numero_venda)) : '—'}</td>`
      + `<td>${escapeHtml(r.cliente_nome || '—')}${r.cpf_nota ? '<div class="ctg-contador">CPF na nota: ' + escapeHtml(r.cpf_nota) + '</div>' : ''}</td>`
      + `<td>${escapeHtml(formatarReais(r.valor))}</td>`
      + `<td>${tag}<br><span class="status-badge ${st.classe}">${escapeHtml(st.texto)}</span>`
        + (normal ? '' : `<div class="ctg-contador">transmissões: ${Number(r.tentativas_transmissao || 0)}${r.ultima_tentativa_em ? ' · última ' + escapeHtml(ctgFmtDh(r.ultima_tentativa_em)) : ''}</div>`
        + `<div class="ctg-contador">prazo: ${escapeHtml(ctgFmtDh(r.prazo_transmissao))}${ctgVencido(r) ? ' <span class="status-badge status-baixo">VENCIDO</span>' : ''}</div>`
        + (post && CTG.paramsLista.retransmissao_automatica ? `<div class="ctg-contador">tentativas automáticas: ${Number(r.tentativas_auto || 0)}${r.proxima_tentativa_em && r.status === 'preparando' ? ' · próxima ' + escapeHtml(ctgFmtDh(r.proxima_tentativa_em)) : ''}</div>` : '')
        + (r.reimpressao_pendente ? '<div class="ctg-contador">reimpressão do DANFE pendente</div>' : '')) + `</td>`
      + `<td>${r.erro ? '<div class="ctg-erro">' + escapeHtml(String(r.erro).slice(0, 300)) + '</div>' : '—'}</td>`
      + `<td>${ctgAcoesDaLinha(r)}</td>`;
    body.appendChild(tr);
  });
  ctgAtualizarSelecao();
}
function ctgAtualizarSelecao(){
  const selecionaveis = CTG.itens.filter(ctgSelecionavel);
  const n = CTG.sel.size;
  const bt = $('btn-ctg-transmitir-sel'); if(bt){ bt.disabled = n === 0; bt.textContent = n ? 'Transmitir selecionadas (' + n + ')' : 'Transmitir selecionadas'; }
  const todas = $('ctg-sel-todas');
  if(todas){ todas.disabled = selecionaveis.length === 0; todas.checked = selecionaveis.length > 0 && n === selecionaveis.length; todas.indeterminate = n > 0 && n < selecionaveis.length; }
  const r = $('ctg-sel-resumo'); if(r) r.textContent = selecionaveis.length ? selecionaveis.length + ' nota(s) podem ser transmitidas agora ou precisam de consulta antes do reenvio. Notas rejeitadas, denegadas ou ainda não impressas não entram na transmissão em lote.' : '';
}
async function ctgCarregarReconc(){
  if(!ctgPodeFiscal()){ $('ctg-reconc-secao').classList.add('hidden'); return; }
  $('ctg-reconc-secao').classList.remove('hidden');
  const { data, error } = await supabase.rpc('fiscal_contingencia_reconciliacao_listar', { p_contingencia_id: null, p_situacao: 'pendente' });
  if(error){ CTG.reconc = []; } else CTG.reconc = Array.isArray(data) ? data : [];
  const body = $('ctg-reconc-body'); body.innerHTML = '';
  $('ctg-reconc-vazio').classList.toggle('hidden', CTG.reconc.length > 0);
  CTG.reconc.forEach(r => {
    const faixa = r.numero_ini === r.numero_fim || r.numero_fim == null ? String(r.numero_ini ?? '—') : `${r.numero_ini} a ${r.numero_fim}`;
    const tr = document.createElement('tr');
    tr.innerHTML = `<td>${escapeHtml(CTG_ROTULO_RECONC[r.tipo] || r.tipo)}</td><td>série ${escapeHtml(String(r.serie || '—'))}, nº ${escapeHtml(faixa)}</td>`
      + `<td>${escapeHtml(CTG_ACAO_SUGERIDA[r.acao_sugerida] || r.acao_sugerida || '—')}</td><td><span class="status-badge status-aviso2">Pendente</span></td>`
      + `<td><button type="button" class="btn-secondary" data-ctg-acao="resolver" data-ctg-id="${escapeHtml(r.id)}">Registrar providência</button></td>`;
    body.appendChild(tr);
  });
}

// ---------- modal genérico ----------
let ctgModalFecharAoClicarFora = true;
let ctgModalAoFechar = null;     // chamado quando o modal é fechado SEM passar por um botão de conclusão (Esc, clique fora, "Voltar")
function ctgAbrirModal({ titulo, corpo, acoes, aoFechar }){
  ctgModalAoFechar = aoFechar || null;
  $('modal-ctg-titulo').textContent = titulo;
  $('modal-ctg-corpo').innerHTML = corpo || '';
  $('modal-ctg-msg').innerHTML = '';
  const el = $('modal-ctg-acoes'); el.innerHTML = '';
  (acoes || []).forEach(a => {
    const b = document.createElement('button'); b.type = 'button'; b.className = a.classe || 'btn-secondary'; b.textContent = a.texto;
    if(a.id) b.id = a.id;
    b.addEventListener('click', async () => {
      if(a.fecha){ ctgFecharModal(); if(a.fn) a.fn(); return; }
      b.disabled = true;
      try { await a.fn(b); } finally { b.disabled = false; }
    });
    el.appendChild(b);
  });
  $('modal-ctg').classList.remove('hidden');
}
function ctgFecharModal(){
  const f = ctgModalAoFechar; ctgModalAoFechar = null;
  $('modal-ctg').classList.add('hidden');
  if(f) f();
}
function ctgFecharModalConcluido(){ ctgModalAoFechar = null; $('modal-ctg').classList.add('hidden'); }
function ctgMsgModal(html, tipo){ $('modal-ctg-msg').innerHTML = html ? `<div class="msg ${tipo || 'error'}" style="margin-top:12px;">${html}</div>` : ''; }
function ctgMsgPagina(html, tipo){ $('ctg-msg').innerHTML = html ? `<div class="msg ${tipo || 'success'}">${html}</div>` : ''; }

// ---------- ativar / encerrar ----------
function ctgAbrirAtivacao(){
  const st = CTG.status; if(!st || !st.motor_apto) return;
  const agora = new Date(); agora.setSeconds(0, 0);
  const local = new Date(agora.getTime() - agora.getTimezoneOffset() * 60000).toISOString().slice(0, 16);
  ctgAbrirModal({
    titulo: 'Ativar contingência offline de NFC-e',
    corpo: '<p class="modal-section-hint" style="margin-top:0;">Use somente quando houver <b>problema técnico</b>. Rejeição de dados fiscais, cStat 999 ou erro de cadastro <b>não</b> justificam contingência. A justificativa e o horário vão no XML (dhCont e xJust).</p>'
      + '<label class="ctg-campo" for="ctg-ativ-motivo">Motivo técnico</label><select id="ctg-ativ-motivo" style="width:100%;">'
      + Object.entries(CTG_MOTIVOS).map(([k, v]) => `<option value="${k}">${escapeHtml(v)}</option>`).join('') + '</select>'
      + '<label class="ctg-campo" for="ctg-ativ-just">Justificativa (15 a 256 caracteres)</label><textarea id="ctg-ativ-just" rows="3" style="width:100%;" maxlength="256" placeholder="Ex.: Falha de comunicação com a SEFAZ"></textarea><div class="ctg-contador" id="ctg-ativ-cont">0/256</div>'
      + `<label class="ctg-campo" for="ctg-ativ-inicio">Início real do problema</label><input type="datetime-local" id="ctg-ativ-inicio" value="${local}" max="${local}" style="width:100%;">`
      + '<label class="ctg-campo" for="ctg-ativ-cenario">Cenário</label><select id="ctg-ativ-cenario" style="width:100%;"><option value="A">A — internet funciona, SEFAZ/provedor indisponível</option><option value="B" disabled>B — sem internet (exige serviço fiscal local — não habilitado)</option></select>',
    acoes: [
      { texto: 'Cancelar', fecha: true },
      { texto: 'Ativar contingência', classe: 'btn-accent', id: 'btn-ctg-ativar-confirmar', fn: async () => {
        const just = $('ctg-ativ-just').value; const prob = ctgProblemaJustificativa(just);
        if(prob){ ctgMsgModal(escapeHtml(prob)); return; }
        const ini = $('ctg-ativ-inicio').value;
        const args = { p_motivo_codigo: $('ctg-ativ-motivo').value, p_justificativa: just, p_cenario: $('ctg-ativ-cenario').value };
        if(ini){ const d = new Date(ini); if(!isNaN(d)) args.p_dh_inicio = d.toISOString(); }
        const { data, error } = await supabase.rpc('fiscal_contingencia_ativar', args);
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModal(); await ctgAbrirAba();
        ctgMsgPagina('Contingência ATIVADA. A emissão normal de NFC-e está suspensa neste ambiente. ' + escapeHtml((data && data.aviso) || ''), 'success');
      } }
    ]
  });
  $('ctg-ativ-just').addEventListener('input', () => { $('ctg-ativ-cont').textContent = $('ctg-ativ-just').value.length + '/256'; });
}
function ctgAbrirEncerramento(){
  const st = CTG.status; if(!st || !st.ativa) return;
  ctgAbrirModal({
    titulo: 'Encerrar contingência',
    corpo: '<p class="modal-section-hint" style="margin-top:0;">Encerre quando o problema técnico cessar. As notas já impressas continuam <b>pendentes de transmissão</b> dentro do prazo; o sistema gera as pendências de reconciliação (arts. 40, 41 e 44). Documentos preparados e ainda não impressos precisam ser impressos ou descartados antes.</p>'
      + '<label class="ctg-campo" for="ctg-enc-obs">Observação (opcional)</label><textarea id="ctg-enc-obs" rows="2" style="width:100%;" maxlength="500"></textarea>',
    acoes: [
      { texto: 'Voltar', fecha: true },
      { texto: 'Encerrar contingência', classe: 'btn-accent', fn: async () => {
        const { data, error } = await supabase.rpc('fiscal_contingencia_encerrar', { p_contingencia_id: st.contingencia.id, p_observacao: $('ctg-enc-obs').value || null });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModal(); await ctgAbrirAba();
        ctgMsgPagina('Contingência encerrada. Pendências de reconciliação geradas: ' + Number((data && data.pendencias_reconciliacao) || 0) + '. ' + escapeHtml((data && data.aviso) || ''), 'success');
      } }
    ]
  });
}

// ---------- DANFE em contingência: imprimir e CONFIRMAR ----------
function ctgMontarDanfePendente(xml, meta){
  const d = nfceLerDadosDanfe({ xml_conteudo: xml, numero: meta.numero, serie: meta.serie, chave_acesso: meta.chave_acesso, dh_emissao: meta.dh_emissao, tp_ambiente: meta.tp_amb, valor: meta.valor_total });
  if(!d || !d.qrCode) return { ok: false, motivo: 'O XML emitido não traz o QR Code (infNFeSupl/qrCode); o DANFE não pode ser montado.' };
  if(String(d.tpEmis) !== '9') return { ok: false, motivo: 'O XML não é de emissão em contingência (tpEmis diferente de 9).' };
  const html = nfceMontarDanfeHtml(d, florestQrSvg(d.qrCode, 2));
  if(!html) return { ok: false, motivo: 'Faltam dados mínimos para montar o DANFE (chave ou QR Code).' };
  return { ok: true, html };
}
// Abre a impressão do DANFE (pendente ou já autorizado). NÃO marca nada: quem confirma é o operador.
async function ctgImprimir(ctgId, linha){
  const { data: x, error } = await supabase.rpc('fiscal_contingencia_obter_xml', { p_ctg_documento_id: ctgId });
  if(error) return { ok: false, motivo: ctgMsgErro(error) };
  if(x.status === 'autorizado' && x.xml_autorizado){
    const { data: doc } = await supabase.from('documentos_fiscais').select(NFCE_COLUNAS_IMPRESSAO).eq('id', linha.documento_fiscal_id).maybeSingle();
    if(doc && doc.status === 'autorizada' && nfceImprimirDocumento(doc).ok) return { ok: true, autorizado: true };
    return { ok: false, motivo: 'O DANFE da nota autorizada não pôde ser aberto (XML autorizado indisponível). O DANFE de contingência pendente não é reimpresso depois da autorização.' };
  }
  if(!x.xml_emitido) return { ok: false, motivo: 'Este documento ainda não tem XML emitido (não foi preparado).' };
  const m = ctgMontarDanfePendente(x.xml_emitido, linha);
  if(!m.ok) return m;
  nfceImprimirHtmlEmIframe(m.html);
  const fr = document.getElementById('nfce-print-frame');
  if(fr) fr.addEventListener('load', () => { try { fr.contentWindow.addEventListener('keydown', ctgEscapeGlobal); } catch(_){ /* sem acesso ao iframe: o Esc continua valendo quando o foco está na página */ } });
  return { ok: true, autorizado: false };
}
// Pergunta ao operador se o DANFE saiu corretamente. Só então o banco marca "emitida" (status danfe_impresso).
function ctgConfirmarImpressao(ctgId, linha, aoConcluir){
  const primeira = linha.status === 'preparado';
  ctgAbrirModal({
    titulo: 'O DANFE foi impresso corretamente?',
    corpo: '<p class="modal-section-hint" style="margin-top:0;">A NFC-e em contingência só é considerada <b>emitida</b> quando o DANFE é impresso (art. 42 §3). O navegador não sabe se a impressora realmente imprimiu — confirme olhando o papel.</p>'
      + (primeira ? '<label style="display:flex;gap:8px;align-items:flex-start;margin:10px 0;"><input type="checkbox" id="ctg-conf-via" style="margin-top:3px;"> <span>Uma via do DANFE ficará <b>arquivada neste estabelecimento</b> até a autorização da NFC-e (obrigatório).</span></label>' : '<input type="hidden" id="ctg-conf-via" value="1">')
      + '<div id="ctg-conf-falha" class="hidden"><label class="ctg-campo" for="ctg-conf-motivo">O que aconteceu?</label><input type="text" id="ctg-conf-motivo" maxlength="300" style="width:100%;" placeholder="Ex.: impressora sem papel"></div>',
    acoes: [
      { texto: 'Ainda não decidi', fecha: true },
      { texto: 'Não saiu / saiu errado', fn: async (b) => {
        const f = $('ctg-conf-falha');
        if(f.classList.contains('hidden')){ f.classList.remove('hidden'); b.textContent = 'Registrar falha de impressão'; $('ctg-conf-motivo').focus(); return; }
        const { error } = await supabase.rpc('fiscal_contingencia_registrar_falha_impressao', { p_ctg_documento_id: ctgId, p_motivo: $('ctg-conf-motivo').value || 'falha de impressão', p_dispositivo: null, p_origem: 'navegador' });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModalConcluido(); if(aoConcluir) aoConcluir({ falha: true });
      } },
      { texto: 'Sim, saiu corretamente', classe: 'btn-accent', id: 'btn-ctg-conf-sim', fn: async () => {
        const via = $('ctg-conf-via');
        if(primeira && !(via && via.checked)){ ctgMsgModal('Confirme que uma via do DANFE ficará arquivada no estabelecimento.'); return; }
        const { data, error } = await supabase.rpc('fiscal_contingencia_marcar_danfe_impresso', { p_ctg_documento_id: ctgId, p_via_arquivada: true, p_dispositivo: null, p_origem: 'navegador' });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModalConcluido(); if(aoConcluir) aoConcluir({ marcado: true, dados: data });
      } }
    ],
    aoFechar: () => { if(aoConcluir) aoConcluir({}); }
  });
}
async function ctgImprimirEConfirmar(ctgId, linha, aoConcluir){
  const r = await ctgImprimir(ctgId, linha);
  if(!r.ok){ if(aoConcluir) aoConcluir({ erro: r.motivo }); return r; }
  // documento já autorizado só pede confirmação quando a reimpressão está pendente; os demais sempre pedem
  if(linha.status === 'autorizado' && !linha.reimpressao_pendente){ if(aoConcluir) aoConcluir({ reimpresso: true }); return r; }
  ctgConfirmarImpressao(ctgId, linha, aoConcluir);
  return r;
}

// ---------- chamadas às Edge Functions ----------
async function ctgInvocarEdge(corpo){
  try {
    const { data, error } = await supabase.functions.invoke('fiscal-contingencia', { body: corpo });
    let r = data;
    if(!r && error && error.context && typeof error.context.json === 'function'){ try { r = await error.context.json(); } catch(_){ r = null; } }
    if(r && r.error) return { status: 'erro', mensagem: r.error };
    if(r && r.status) return r;
    return { status: 'erro', mensagem: 'Resposta inesperada da função de contingência. O documento continua guardado; nada foi alterado.' };
  } catch(_){ return { status: 'erro', mensagem: 'Não foi possível falar com a função de contingência. O documento continua guardado; tente novamente.' }; }
}
// Prepara o documento: pede à Edge "preparar" (serviço em nuvem que gera e assina o XML tpEmis=9). Sem serviço confirmado/homologado a Edge
// responde "integracao_pendente" SEM gerar nada: o número continua reservado e o documento fica "preparando". O navegador não assina nem guarda certificado.
async function ctgPrepararDocumento(ctgId, vendaId){
  const { data: ident, error } = await supabase.rpc('fiscal_contingencia_obter', { p_ctg_documento_id: ctgId });
  if(error) return { ok: false, mensagem: ctgMsgErro(error) };
  if(ident.status !== 'preparando') return { ok: false, mensagem: 'O documento está "' + ident.status + '" e não precisa de preparo.' };
  const r = await ctgInvocarEdge({ acao: 'preparar', ctg_documento_id: ctgId, venda_id: vendaId || null });
  if(r.status === 'preparado') return { ok: true, mensagem: r.mensagem };
  // Migration 44 (modo "re-envio tpEmis=9 pela Dados Jah"): a Edge envia a MESMA requisição, com o mesmo número, e devolve o desfecho.
  // Só 'autorizado' (cStat 100 + protocolo + chave conferidos pelo servidor) é autorização; todo o resto é PENDENTE (nunca apresentado como autorizado).
  if(r.status === 'autorizado') return { ok: true, autorizada: true, status: r.status, mensagem: r.mensagem };
  if(['sefaz_indisponivel', 'nao_enviado', 'resultado_desconhecido', 'rejeitado', 'denegado', 'sem_requisicao', 'limite_de_tentativas', 'automatica_desligada', 'em_andamento', 'conciliacao_pendente'].includes(r.status)){
    return { ok: false, pendente: true, status: r.status, mensagem: escapeHtml(r.mensagem || 'A NFC-e continua pendente.') + ' A NFC-e continua <b>PENDENTE (NÃO autorizada)</b>, com o mesmo número, e fica em Fiscal › Notas em contingência.' };   // mensagem já em HTML seguro
  }
  return { ok: false, status: r.status, mensagem: (r.mensagem || 'O preparo não foi concluído.') + ' O número continua reservado e o documento fica pendente em Fiscal › Notas em contingência.' };
}

// ---------- ações da tabela ----------
async function ctgAcaoLinha(acao, id){
  const linha = CTG.itens.find(x => x.id === id || (x.origem === 'emissao_normal_pendente' && x.documento_fiscal_id === id)) || CTG.reconc.find(x => x.id === id);
  if(!linha) return;
  ctgMsgPagina('');
  const recarregar = async () => { await ctgCarregarStatus(true); ctgRenderStatus(); await Promise.all([ctgCarregarLista(), ctgCarregarReconc()]); };
  if(acao === 'detalhes') return ctgAbrirDetalhes(id);
  if(acao === 'preparar'){
    ctgMsgPagina('Enviando a NFC-e em contingência... não feche esta tela. (Se houver dúvida sobre o resultado, o sistema bloqueia o reenvio.)', 'success');
    const r = await ctgPrepararDocumento(id, linha.venda_id);
    ctgMsgPagina(r.pendente ? r.mensagem : escapeHtml(r.mensagem || ''), r.ok ? 'success' : 'error');
    return recarregar();
  }
  if(acao === 'imprimir'){
    const r = await ctgImprimirEConfirmar(id, linha, async (res) => {
      if(res && res.erro) ctgMsgPagina(escapeHtml(res.erro), 'error');
      else if(res && res.marcado) ctgMsgPagina('DANFE impresso e confirmado. A NFC-e está <b>emitida em contingência e PENDENTE DE AUTORIZAÇÃO</b> — guarde a via impressa até a autorização.', 'success');
      else if(res && res.falha) ctgMsgPagina('Falha de impressão registrada. A NFC-e <b>NÃO</b> foi marcada como emitida: reimprima o DANFE.', 'error');
      await recarregar();
    });
    if(!r.ok) ctgMsgPagina(escapeHtml(r.motivo || 'Não foi possível imprimir.'), 'error');
    return;
  }
  if(acao === 'transmitir'){
    ctgMsgPagina('Transmitindo... não feche esta tela. (Se houver dúvida sobre o resultado, o sistema bloqueia o reenvio.)', 'success');
    const r = await ctgInvocarEdge({ acao: 'transmitir', ctg_documento_id: id });
    const ok = r.status === 'autorizado';
    ctgMsgPagina(escapeHtml(r.mensagem || r.status) + (r.xMotivo ? ' (' + escapeHtml((r.cStat ? r.cStat + ' — ' : '') + r.xMotivo) + ')' : '') + (r.fora_de_prazo ? ' Autorizada FORA DO PRAZO.' : ''), ok ? 'success' : 'error');
    return recarregar();
  }
  if(acao === 'ativarfalha'){
    ctgMsgPagina('Verificando se a venda pode entrar em contingência...', 'success');
    const r = await ctgAtivarPorFalha(linha.documento_fiscal_id);
    const msgs = { contingencia: 'Contingência aberta para esta venda. Prepare o XML e imprima o DANFE.', consulta_necessaria: 'Antes de entrar em contingência é preciso consultar a situação na SEFAZ. Use "Consultar situação".',
      autorizada_encontrada: 'A SEFAZ já tem esta NFC-e autorizada: nenhuma contingência é necessária.', aguardando_evidencia: 'Ainda não há evidência suficiente de que a SEFAZ não recebeu a nota. Consulte novamente em alguns minutos.' };
    ctgMsgPagina(escapeHtml(msgs[r.resultado] || r.mensagem || 'Não foi possível verificar.'), r.resultado === 'contingencia' || r.resultado === 'autorizada_encontrada' ? 'success' : 'error');
    return recarregar();
  }
  if(acao === 'consultar'){
    ctgMsgPagina('Consultando a situação pela chave (pode gerar cobrança da Dados Jah)...', 'success');
    const res = await chamarConsultaFiscal(linha.documento_fiscal_id, 'consultar');
    $('ctg-msg').innerHTML = `<div class="msg ${res && res.status === 'consultado' ? 'success' : 'error'}">${mensagemConsultaFiscalHtml(res)}</div>`;
    return recarregar();
  }
  if(acao === 'regenerar'){
    ctgAbrirModal({
      titulo: 'Regenerar NFC-e rejeitada',
      corpo: '<p class="modal-section-hint" style="margin-top:0;">A NFC-e será corrigida com a <b>mesma numeração, série, datas, valores e partes</b> (art. 43, parágrafo único). Depois de regenerada: preparar o XML, transmitir e, após a autorização, <b>reimprimir o DANFE</b>.</p><label class="ctg-campo" for="ctg-reg-obs">Observação (o que foi corrigido)</label><textarea id="ctg-reg-obs" rows="2" style="width:100%;" maxlength="500"></textarea>',
      acoes: [{ texto: 'Voltar', fecha: true }, { texto: 'Regenerar', classe: 'btn-accent', fn: async () => {
        const { error } = await supabase.rpc('fiscal_contingencia_regenerar', { p_ctg_documento_id: id, p_observacao: $('ctg-reg-obs').value || null });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModal(); ctgMsgPagina('Documento regenerado com a mesma numeração. Próximo passo: "Preparar XML".', 'success'); await recarregar();
      } }]
    });
    return;
  }
  if(acao === 'descartar'){
    ctgAbrirModal({
      titulo: 'Descartar documento nunca impresso',
      corpo: '<p class="modal-section-hint" style="margin-top:0;">Só é possível descartar documento cujo DANFE <b>nunca foi impresso</b>. O número fica registrado para inutilização (art. 41). Informe o motivo (mínimo 10 caracteres).</p><input type="text" id="ctg-desc-motivo" maxlength="300" style="width:100%;">',
      acoes: [{ texto: 'Voltar', fecha: true }, { texto: 'Descartar', classe: 'btn-accent', fn: async () => {
        const { error } = await supabase.rpc('fiscal_contingencia_descartar', { p_ctg_documento_id: id, p_motivo: $('ctg-desc-motivo').value });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModal(); ctgMsgPagina('Documento descartado. O número foi registrado para reconciliação.', 'success'); await recarregar();
      } }]
    });
    return;
  }
  if(acao === 'resolver'){
    ctgAbrirModal({
      titulo: 'Registrar providência de reconciliação',
      corpo: '<p class="modal-section-hint" style="margin-top:0;">Este sistema <b>não</b> cancela nem inutiliza na SEFAZ. Faça a providência no portal da SEFAZ (ou no provedor) e registre aqui, com o protocolo quando houver.</p>'
        + '<label class="ctg-campo" for="ctg-res-tipo">Providência realizada</label><select id="ctg-res-tipo" style="width:100%;"><option value="autorizada">A nota foi autorizada (conciliada no ERP)</option><option value="cancelada">A nota foi cancelada (art. 40)</option><option value="inutilizada">A numeração foi inutilizada (art. 41)</option><option value="sem_acao">Nenhuma ação necessária (justifique)</option></select>'
        + '<label class="ctg-campo" for="ctg-res-prot">Protocolo (obrigatório na inutilização)</label><input type="text" id="ctg-res-prot" inputmode="numeric" style="width:100%;">'
        + '<label class="ctg-campo" for="ctg-res-obs">Observação</label><textarea id="ctg-res-obs" rows="2" style="width:100%;" maxlength="500"></textarea>',
      acoes: [{ texto: 'Voltar', fecha: true }, { texto: 'Registrar', classe: 'btn-accent', fn: async () => {
        const { error } = await supabase.rpc('fiscal_contingencia_reconciliacao_resolver', { p_id: id, p_resolucao: $('ctg-res-tipo').value, p_observacao: $('ctg-res-obs').value || null, p_protocolo: $('ctg-res-prot').value.trim() || null });
        if(error){ ctgMsgModal(escapeHtml(ctgMsgErro(error))); return; }
        ctgFecharModal(); ctgMsgPagina('Providência registrada.', 'success'); await recarregar();
      } }]
    });
  }
}
async function ctgAbrirDetalhes(id){
  const { data, error } = await supabase.rpc('fiscal_contingencia_obter', { p_ctg_documento_id: id });
  if(error){ ctgMsgPagina(escapeHtml(ctgMsgErro(error)), 'error'); return; }
  const st = ctgStatusInfo(data.status);
  const linhas = (data.tentativas || []).map(t => `<tr><td>${escapeHtml(ctgFmtDh(t.dh))}</td><td>${escapeHtml(t.tipo)}</td><td>${escapeHtml(t.resultado)}</td><td>${escapeHtml([t.http_status, t.c_stat, t.x_motivo].filter(Boolean).join(' · '))}</td><td>${escapeHtml(t.motor || '')}</td></tr>`).join('');
  ctgAbrirModal({
    titulo: 'NFC-e ' + data.nNF + ' / série ' + data.serie + ' — contingência',
    corpo: `<p><span class="status-badge ${st.classe}">${escapeHtml(st.texto)}</span></p>`
      + `<p class="ctg-chave">${escapeHtml(ctgChaveGrupos(data.chave_acesso))}</p>`
      + `<p>Emissão (dhEmi): <b>${escapeHtml(data.dhEmi)}</b><br>Entrada em contingência (dhCont): <b>${escapeHtml(data.dhCont)}</b><br>Justificativa (xJust): <i>${escapeHtml(data.xJust)}</i><br>Prazo de transmissão: <b>${escapeHtml(ctgFmtDh(data.prazo_transmissao))}</b><br>Motor: ${escapeHtml(data.motor)} · regenerações: ${Number(data.regeneracoes || 0)} · impressões do DANFE: ${Number(data.danfe_impressoes || 0)} · transmissões: ${Number(data.tentativas_transmissao || 0)}`
      + (data.protocolo ? `<br>Protocolo: <b>${escapeHtml(data.protocolo)}</b> (cStat ${escapeHtml(data.c_stat || '')})${data.fora_de_prazo ? ' — fora do prazo' : ''}` : '<br>Protocolo: <b>nenhum — ainda não autorizada</b>')
      + (data.descarte_motivo ? `<br>Motivo do descarte: ${escapeHtml(data.descarte_motivo)}` : '') + '</p>'
      + '<div style="max-height:230px;overflow:auto;"><table class="ctg-hist"><thead><tr><th>Quando</th><th>Evento</th><th>Resultado</th><th>Detalhe</th><th>Motor</th></tr></thead><tbody>' + (linhas || '<tr><td colspan="5">Sem registros.</td></tr>') + '</tbody></table></div>',
    acoes: [{ texto: 'Fechar', fecha: true }]
  });
}

// ---------- emissão em contingência a partir de uma venda (PDV / Fiscal / Bar) ----------
// Reserva o número, pede o XML ao motor, imprime o DANFE e pede a confirmação. Escreve o andamento em `el`. Nunca afirma "autorizada".
async function ctgFluxoEmitir(vendaId, el){
  const say = (html, tipo) => { el.innerHTML = html ? `<div class="msg ${tipo || 'success'}">${html}</div>` : ''; };
  say('Contingência ATIVA: reservando a numeração da NFC-e...');
  const { data: docs, error } = await supabase.rpc('fiscal_emitir_nota', { p_venda_id: vendaId });
  if(error){ say('Erro ao preparar o documento fiscal: ' + escapeHtml(error.message), 'error'); return { ok: false }; }
  const docNfce = nfceDocParaEmitir(docs);
  if(!docNfce){ say('Esta venda não tem item de mercadoria para gerar NFC-e.', 'error'); return { ok: false }; }
  if(docNfce.status === 'autorizada'){ say('Esta venda já tem NFC-e autorizada.', 'success'); return { ok: true, jaAutorizada: true }; }
  const { data: ident, error: e2 } = await supabase.rpc('fiscal_contingencia_iniciar_documento', { p_documento_fiscal_id: docNfce.id });
  if(e2){ say(escapeHtml(ctgMsgErro(e2)) + ' Nenhuma NFC-e foi emitida e nenhum número foi consumido por esta tentativa.', 'error'); return { ok: false }; }
  const rotulo = `NFC-e nº ${escapeHtml(String(ident.nNF))} série ${escapeHtml(String(ident.serie))}`;
  // Repetir o clique é seguro: o banco devolve o MESMO documento (nenhum número novo). Cada estágio segue de onde parou.
  if(['danfe_impresso', 'transmitindo'].includes(ident.status)){
    say(`${rotulo} já foi emitida em contingência: <b>${escapeHtml(ctgStatusInfo(ident.status).texto)}</b>. Acompanhe e transmita em Fiscal › Notas em contingência.`, 'success');
    return { ok: true, ctgId: ident.ctg_documento_id, jaEmitida: true };
  }
  if(['resultado_desconhecido', 'rejeitado', 'denegado'].includes(ident.status)){
    say(`${rotulo} <b>NÃO está autorizada</b>: <b>${escapeHtml(ctgStatusInfo(ident.status).texto)}</b>. Não emita novamente. Acompanhe em Fiscal › Notas em contingência.`, 'error');
    return { ok: false, ctgId: ident.ctg_documento_id, pendente: true };
  }
  if(ident.status === 'autorizado'){ say(`${rotulo} já está autorizada (protocolo recebido).`, 'success'); return { ok: true, jaAutorizada: true }; }
  if(ident.status === 'descartado'){ say(`${rotulo} foi descartada. Acione o suporte fiscal.`, 'error'); return { ok: false }; }
  if(ident.status === 'preparando'){
    say(`Venda registrada. Número reservado: ${rotulo} (<b>ainda NÃO autorizada</b>). Enviando em contingência...`);
    const prep = await ctgPrepararDocumento(ident.ctg_documento_id, vendaId);
    if(prep.autorizada){
      say(`<b>${rotulo} AUTORIZADA pela SEFAZ</b> (protocolo e chave conferidos). Imprima o DANFE autorizado em <b>Fiscal › Notas em contingência</b> (Reimprimir).`, 'success');
      ctgCarregarStatus(true);
      return { ok: true, ctgId: ident.ctg_documento_id, jaAutorizada: true, autorizada: true };
    }
    if(prep.pendente){
      // NFC-e pendente de autorização: NÃO há DANFE fiscal a imprimir (a Dados Jah assina e transmite no mesmo envio). Nunca apresentada como autorizada.
      say(`<b>${rotulo} PENDENTE DE AUTORIZAÇÃO — NÃO autorizada.</b> ${prep.mensagem} <b>Nenhum DANFE fiscal pode ser impresso antes da autorização.</b> Não emita esta venda de novo.`, 'error');
      ctgCarregarStatus(true);
      return { ok: false, ctgId: ident.ctg_documento_id, pendente: true, status: prep.status };
    }
    if(!prep.ok){
      say(`${rotulo} reservada, <b>mas o XML NÃO foi preparado</b>: ${escapeHtml(prep.mensagem)}<br>O documento ficou pendente em <b>Fiscal › Notas em contingência</b>. Não emita esta venda pelo caminho normal.`, 'error');
      return { ok: false, ctgId: ident.ctg_documento_id, preparado: false };
    }
  }
  say(`Documento preparado (${rotulo}). Abrindo a impressão do DANFE — a nota só será considerada <b>emitida</b> depois que você confirmar a impressão.`);
  const linha = { id: ident.ctg_documento_id, documento_fiscal_id: docNfce.id, venda_id: vendaId, status: 'preparado', numero: ident.nNF, serie: ident.serie, chave_acesso: ident.chave_acesso, dh_emissao: ident.dhEmi, tp_amb: ident.tpAmb, valor_total: ident.vNF };
  return await new Promise(resolve => {
    ctgImprimirEConfirmar(ident.ctg_documento_id, linha, (res) => {
      if(res && res.erro) say(`${rotulo}: documento preparado, <b>DANFE NÃO impresso</b> — ${escapeHtml(res.erro)} Reimprima em Fiscal › Notas em contingência.`, 'error');
      else if(res && res.marcado) say(`<b>${rotulo} emitida em CONTINGÊNCIA — PENDENTE DE AUTORIZAÇÃO.</b> Guarde a via impressa do DANFE até a autorização. A transmissão à SEFAZ é feita em Fiscal › Notas em contingência.`, 'success');
      else if(res && res.falha) say(`Falha de impressão registrada. ${rotulo} <b>não</b> foi emitida: reimprima o DANFE em Fiscal › Notas em contingência.`, 'error');
      else say(`${rotulo}: documento preparado, DANFE <b>ainda não confirmado</b>. Conclua em Fiscal › Notas em contingência.`, 'error');
      ctgCarregarStatus(true);
      resolve({ ok: !!(res && res.marcado), ctgId: ident.ctg_documento_id, emitida: !!(res && res.marcado) });
    });
  });
}


// ---------- Transmissão (lote manual e regularização automática) — Migration 042 ----------
// Regras: (1) NUNCA reenvia sem consultar a situação quando há dúvida (transmitindo vencido / resultado desconhecido): consulta primeiro e só
// transmite se o BANCO liberou o reenvio com evidência; (2) o documento transmitido é sempre o MESMO já emitido (mesma identidade);
// (3) rejeitada/denegada nunca é reenviada automaticamente (precisa de correção/regeneração); (4) falha de comunicação tem espera crescente.
const CTG_REG = { rodando: false, indisponivel: false, pausaAte: 0, tent: {}, LOTE: 5, MAX_FALHAS: 6, INTERVALO_MS: 5 * 60 * 1000, ultimo: 0 };
function ctgEsperaMs(n){ return Math.min(60, 5 * Math.pow(2, Math.max(0, n - 1))) * 60000; }
async function ctgRelerPendentes(){
  const { data, error } = await supabase.rpc('fiscal_contingencia_pendentes_listar', { p_limite: 500 });
  if(error && ctgFuncaoAusente(error)) CTG_REG.indisponivel = true;           // Migration 042 não instalada: a regularização automática se desliga
  return error ? null : data;
}
// Processa UMA nota pendente de contingência. Devolve { resultado, mensagem }.
//   resultado: autorizado | conciliada | rejeitado | denegado | desconhecido | consultada | falha_comunicacao | indisponivel | ignorada
async function ctgProcessarLinha(r){
  let atual = r;
  if(!atual.transmissivel && atual.exige_consulta && atual.acao !== 'aguardar'){
    const c = await chamarConsultaFiscal(atual.documento_fiscal_id, 'consultar');
    if(!(c && c.status === 'consultado')) return { resultado: 'falha_comunicacao', mensagem: (c && c.mensagem) || 'Não foi possível consultar a situação.' };
    const d = await ctgRelerPendentes();
    atual = d ? (d.itens || []).find(x => x.id === r.id) : null;
    if(d && !atual) return { resultado: 'conciliada', mensagem: 'A consulta mostrou a nota na SEFAZ: ela saiu da lista de pendentes.' };
    if(!atual) return { resultado: 'falha_comunicacao', mensagem: 'Não foi possível reler a lista após a consulta.' };
    if(!atual.transmissivel) return { resultado: 'consultada', mensagem: 'Situação consultada. O reenvio continua bloqueado até haver evidência suficiente de que a SEFAZ não recebeu a nota.' };
  }
  if(!atual.transmissivel) return { resultado: 'ignorada', mensagem: 'A nota não está em condição de transmissão.' };
  const e = await ctgInvocarEdge({ acao: 'transmitir', ctg_documento_id: atual.id });
  switch(e.status){
    case 'autorizado': return { resultado: 'autorizado', mensagem: e.mensagem };
    case 'rejeitado': return { resultado: 'rejeitado', mensagem: (e.cStat ? e.cStat + ' — ' : '') + (e.xMotivo || e.mensagem || '') };
    case 'denegado': return { resultado: 'denegado', mensagem: e.mensagem };
    case 'resultado_desconhecido': return { resultado: 'desconhecido', mensagem: e.mensagem };
    case 'integracao_pendente': case 'capacidade_nao_confirmada': return { resultado: 'indisponivel', mensagem: e.mensagem };
    default: return { resultado: 'falha_comunicacao', mensagem: e.mensagem || 'Falha na transmissão.' };
  }
}
// Venda cuja emissão normal falhou por motivo técnico: consulta a SEFAZ (pode encontrar a nota já autorizada) e, se o banco permitir, ativa a contingência.
async function ctgProcessarEmissaoNormal(r, params){
  const c = await chamarConsultaFiscal(r.documento_fiscal_id, 'consultar');
  if(!(c && c.status === 'consultado')) return { resultado: 'falha_comunicacao', mensagem: (c && c.mensagem) || 'Não foi possível consultar a situação.' };
  if(!params.ativacao_automatica || !params.motor_apto) return { resultado: 'consultada', mensagem: 'Situação consultada.' };
  const a = await ctgAtivarPorFalha(r.documento_fiscal_id);
  if(a.resultado === 'contingencia') return { resultado: 'contingencia', mensagem: 'Contingência aberta para a venda. Prepare e imprima o DANFE na aba Notas em contingência.' };
  if(a.resultado === 'autorizada_encontrada') return { resultado: 'conciliada', mensagem: a.mensagem };
  return { resultado: 'consultada', mensagem: a.mensagem || 'Aguardando evidência suficiente.' };
}
function ctgRegistrarResultado(chave, res, manual){
  const t = CTG_REG.tent[chave] || { n: 0, proxima: 0, parado: false };
  if(['autorizado', 'conciliada', 'contingencia'].includes(res.resultado)) { delete CTG_REG.tent[chave]; return; }
  if(['rejeitado', 'denegado', 'desconhecido'].includes(res.resultado)) { t.parado = true; }          // nunca reenviar sozinho
  else { t.n += 1; t.proxima = Date.now() + ctgEsperaMs(t.n); if(t.n >= CTG_REG.MAX_FALHAS) t.parado = true; }
  if(manual) t.parado = false;
  CTG_REG.tent[chave] = t;
}
async function ctgRegularizarAutomatico(motivo){
  if(CTG_REG.rodando || CTG_REG.indisponivel || Date.now() < CTG_REG.pausaAte) return;
  if(typeof navigator !== 'undefined' && navigator.onLine === false) return;
  if(typeof ctgPodeFiscal !== 'function' || !ctgPodeFiscal()) return;
  CTG_REG.rodando = true;
  let alterou = false; const resumo = [];
  try {
    const dados = await ctgRelerPendentes();
    if(!dados){ return; }
    const params = { motor_apto: !!dados.motor_apto, ativacao_automatica: !!dados.ativacao_automatica };
    const agora = Date.now();
    const fila = (dados.itens || []).filter(r => {
      // Migration 44: com a retransmissão automática do servidor ligada (cron), o navegador NÃO envia nem consulta notas de contingência
      // (evita tentativas em dobro e respeita a espera crescente); continua tratando só as vendas "aguardando emissão fiscal".
      if(dados.retransmissao_automatica && dados.modo_post && r.origem !== 'emissao_normal_pendente') return false;
      const t = CTG_REG.tent[ctgChaveLinha(r)];
      if(t && (t.parado || t.proxima > agora)) return false;
      if(r.ultima_tentativa_em && agora - new Date(r.ultima_tentativa_em).getTime() < 5 * 60000) return false;   // tentativa recente (qualquer máquina)
      if(r.origem === 'emissao_normal_pendente') return true;
      return r.transmissivel === true || (r.exige_consulta === true && r.acao !== 'aguardar');
    }).sort((a, b) => String(a.prazo_transmissao || '9999').localeCompare(String(b.prazo_transmissao || '9999'))).slice(0, CTG_REG.LOTE);
    for(const r of fila){
      if(typeof navigator !== 'undefined' && navigator.onLine === false) break;
      const chave = ctgChaveLinha(r);
      const res = r.origem === 'emissao_normal_pendente' ? await ctgProcessarEmissaoNormal(r, params) : await ctgProcessarLinha(r);
      if(res.resultado === 'indisponivel'){ CTG_REG.pausaAte = Date.now() + 30 * 60000; break; }      // motor/contrato não confirmado: para por 30 min, sem insistir (a Edge nem chama a Dados Jah)
      ctgRegistrarResultado(chave, res, false);
      if(['autorizado', 'conciliada', 'contingencia', 'rejeitado', 'denegado', 'desconhecido'].includes(res.resultado)){ alterou = true; resumo.push(res.resultado); }
    }
  } catch(_){ /* a regularização automática nunca derruba a tela */ }
  finally { CTG_REG.rodando = false; CTG_REG.ultimo = Date.now(); }
  if(alterou){
    await ctgCarregarStatus(true);
    const aberta = !$('view-fiscal').classList.contains('hidden') && typeof FCP !== 'undefined' && FCP.aba === 'contingencia';
    if(aberta){
      await Promise.all([ctgCarregarLista(), ctgCarregarReconc()]); ctgRenderStatus();
      const n = (k) => resumo.filter(x => x === k).length;
      ctgMsgLote('Regularização automática: ' + n('autorizado') + ' autorizada(s) pela SEFAZ' + (n('conciliada') ? ', ' + n('conciliada') + ' conciliada(s) por consulta' : '')
        + (n('rejeitado') + n('denegado') ? ', ' + (n('rejeitado') + n('denegado')) + ' rejeitada(s)/denegada(s) (corrigir antes de reenviar)' : '') + (n('desconhecido') ? ', ' + n('desconhecido') + ' com resultado desconhecido (consultar)' : '')
        + (n('contingencia') ? ', ' + n('contingencia') + ' venda(s) em contingência (preparar/imprimir o DANFE)' : '') + '.', n('rejeitado') + n('denegado') + n('desconhecido') ? 'error' : 'success');
    }
  }
}
function ctgMsgLote(html, tipo){ $('ctg-lote-msg').innerHTML = html ? `<div class="msg ${tipo || 'success'}">${html}</div>` : ''; }
function ctgIniciarRegularizacao(){
  window.addEventListener('online', () => setTimeout(() => ctgRegularizarAutomatico('conexao_restabelecida'), 3000));
  document.addEventListener('visibilitychange', () => { if(!document.hidden && Date.now() - CTG_REG.ultimo > CTG_REG.INTERVALO_MS) ctgRegularizarAutomatico('retorno_a_tela'); });
  setInterval(() => { if(!document.hidden) ctgRegularizarAutomatico('periodico'); }, CTG_REG.INTERVALO_MS);
}
// Lote manual: "Transmitir selecionadas". Sequencial, uma nota por vez, cada uma revalidada pelo banco.
function ctgConfirmarTransmitirSelecionadas(){
  const linhas = [...CTG.sel].map(k => CTG.itens.find(x => ctgChaveLinha(x) === k)).filter(Boolean);
  if(!linhas.length) return;
  ctgAbrirModal({
    titulo: 'Transmitir NFC-e selecionadas',
    corpo: `<p class="modal-section-hint" style="margin-top:0;">Serão processadas <b>${linhas.length}</b> NFC-e, uma por vez. Antes de qualquer reenvio em caso de dúvida o sistema <b>consulta a situação na SEFAZ</b>; notas rejeitadas ou com resultado desconhecido não são reenviadas sem a verificação.</p>`,
    acoes: [{ texto: 'Voltar', fecha: true }, { texto: 'Transmitir', classe: 'btn-accent', fn: async () => { ctgFecharModalConcluido(); await ctgTransmitirSelecionadas(linhas); } }]
  });
}
async function ctgTransmitirSelecionadas(linhas){
  if(CTG_REG.rodando){ ctgMsgLote('Já existe uma regularização em andamento. Aguarde alguns segundos e tente novamente.', 'error'); return; }
  CTG_REG.rodando = true;
  const cont = { autorizado: 0, conciliada: 0, rejeitado: 0, denegado: 0, desconhecido: 0, consultada: 0, falha_comunicacao: 0, indisponivel: 0, ignorada: 0 };
  const erros = [];
  $('btn-ctg-transmitir-sel').disabled = true;
  try {
    for(let i = 0; i < linhas.length; i++){
      const r = linhas[i];
      ctgMsgLote(`Transmitindo ${i + 1} de ${linhas.length} (NFC-e nº ${escapeHtml(String(r.numero || ''))})... não feche esta tela.`, 'success');
      const res = await ctgProcessarLinha(r);
      cont[res.resultado] = (cont[res.resultado] || 0) + 1;
      ctgRegistrarResultado(ctgChaveLinha(r), res, true);
      if(res.resultado !== 'autorizado' && res.resultado !== 'conciliada') erros.push('NFC-e ' + (r.numero || '') + ': ' + (res.mensagem || res.resultado));
      if(res.resultado === 'indisponivel') break;
    }
  } finally { CTG_REG.rodando = false; CTG.sel.clear(); }
  const partes = [];
  if(cont.autorizado) partes.push(cont.autorizado + ' autorizada(s) pela SEFAZ');
  if(cont.conciliada) partes.push(cont.conciliada + ' conciliada(s) por consulta');
  if(cont.rejeitado) partes.push(cont.rejeitado + ' rejeitada(s)');
  if(cont.denegado) partes.push(cont.denegado + ' denegada(s)');
  if(cont.desconhecido) partes.push(cont.desconhecido + ' com resultado desconhecido');
  if(cont.consultada) partes.push(cont.consultada + ' consultada(s), reenvio ainda bloqueado');
  if(cont.falha_comunicacao) partes.push(cont.falha_comunicacao + ' sem comunicação (tente de novo mais tarde)');
  if(cont.indisponivel) partes.push('transmissão indisponível: contrato/motor não confirmado');
  ctgMsgLote('Transmissão concluída: ' + (partes.join('; ') || 'nada processado') + '.' + (erros.length ? '<br><small>' + erros.slice(0, 6).map(escapeHtml).join('<br>') + '</small>' : ''), erros.length ? 'error' : 'success');
  await ctgCarregarStatus(true); ctgRenderStatus(); await Promise.all([ctgCarregarLista(), ctgCarregarReconc()]);
}

// ---------- Entrada em contingência por FALHA TÉCNICA (decisão do servidor) — Migration 042 ----------
// O front só pergunta: o servidor decide se pode (falha técnica comprovada + nenhuma autorização na SEFAZ + motor confirmado + chave ligada).
// Rejeição, denegação, erro cadastral/validação/autenticação NUNCA chegam aqui. Sem a chave ligada ou sem motor, nada muda na emissão normal.
const CTG_FALHAS_TECNICAS = ['falha_transporte', 'falha_http', 'servico'];
function ctgFalhaTecnicaDoResultado(res){ return !!res && res.status === 'situacao_desconhecida' && CTG_FALHAS_TECNICAS.includes(res.categoria); }
async function ctgAtivarPorFalha(docId){
  try {
    const { data, error } = await supabase.rpc('fiscal_contingencia_ativar_por_falha', { p_documento_fiscal_id: docId });
    if(error){
      if(ctgFuncaoAusente(error)) return { resultado: 'indisponivel', silencioso: true, mensagem: 'Entrada automática em contingência não instalada (Migration 042).' };
      const cod = (String(error.message || '').match(/FISCAL_CTG_[A-Z_]+/) || [''])[0];
      return { resultado: 'recusada', codigo: cod, silencioso: ['FISCAL_CTG_AUTOMATICA_DESLIGADA', 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO', 'FISCAL_CTG_UF_NAO_HABILITADA'].includes(cod), mensagem: ctgMsgErro(error) };
    }
    return data || { resultado: 'recusada', mensagem: 'Resposta inesperada.' };
  } catch(_){ return { resultado: 'recusada', silencioso: true, mensagem: 'Não foi possível verificar a contingência agora.' }; }
}
// Devolve { acionada, ... }. Se acionada, a emissão em contingência segue em `el` (preparo, impressão e confirmação do DANFE).
// Se não, só ACRESCENTA um aviso em `el` (a mensagem da emissão normal é preservada) — nada é inventado nem simulado.
async function ctgTentarContingenciaPorFalha(docId, vendaId, el){
  if(!docId) return { acionada: false };
  let r = await ctgAtivarPorFalha(docId);
  if(r.resultado === 'consulta_necessaria'){
    const c = await chamarConsultaFiscal(docId, 'consultar');
    if(c && c.status === 'consultado') r = await ctgAtivarPorFalha(docId);
    else { r = { resultado: 'aguardando_evidencia', mensagem: 'Não foi possível consultar a SEFAZ agora.' }; }
  }
  const nota = (html, tipo) => { if(el) el.insertAdjacentHTML('beforeend', `<div class="msg ${tipo || 'error'}" style="margin-top:8px;">${html}</div>`); };
  if(r.resultado === 'contingencia'){
    if(!el) return { acionada: true };
    await ctgFluxoEmitir(vendaId, el);
    return { acionada: true };
  }
  if(r.resultado === 'autorizada_encontrada'){ nota('A SEFAZ já tem esta NFC-e <b>autorizada</b>: nenhuma contingência é necessária. Confira em Fiscal › Documentos fiscais.', 'success'); return { acionada: false, resultado: r.resultado }; }
  if(r.resultado === 'aguardando_evidencia'){ nota('<b>Venda aguardando emissão fiscal</b> (nenhuma NFC-e foi emitida). Para evitar nota duplicada o sistema ainda precisa de novas consultas à SEFAZ antes de entrar em contingência. Acompanhe em <b>Fiscal › Notas em contingência</b>.'); return { acionada: false, resultado: r.resultado }; }
  if(r.silencioso) return { acionada: false, resultado: r.resultado };
  nota('Contingência não acionada: ' + escapeHtml(r.mensagem || ''));
  return { acionada: false, resultado: r.resultado };
}

// ---------- eventos ----------
$('fiscal-aba-btn-contingencia').addEventListener('click', () => fcpTrocarAba('contingencia'));
$('btn-ctg-ativar').addEventListener('click', ctgAbrirAtivacao);
$('btn-ctg-encerrar').addEventListener('click', ctgAbrirEncerramento);
$('btn-ctg-atualizar').addEventListener('click', () => ctgAbrirAba());
$('btn-ctg-transmitir-sel').addEventListener('click', ctgConfirmarTransmitirSelecionadas);
$('fiscal-aba-contingencia').addEventListener('change', (ev) => {
  const t = ev.target; if(!(t instanceof HTMLInputElement)) return;
  if(t.id === 'ctg-sel-todas'){ CTG.sel.clear(); if(t.checked) CTG.itens.filter(ctgSelecionavel).forEach(r => CTG.sel.add(ctgChaveLinha(r))); ctgRenderLista(); return; }
  const k = t.getAttribute('data-ctg-sel');
  if(k){ if(t.checked) CTG.sel.add(k); else CTG.sel.delete(k); ctgAtualizarSelecao(); }
});
$('fiscal-aba-contingencia').addEventListener('click', (ev) => {
  const b = ev.target instanceof Element ? ev.target.closest('[data-ctg-acao]') : null;
  if(b && !b.disabled) ctgAcaoLinha(b.getAttribute('data-ctg-acao'), b.getAttribute('data-ctg-id'));
});
$('modal-ctg').addEventListener('click', (ev) => { if(ev.target === $('modal-ctg') && ctgModalFecharAoClicarFora) ctgFecharModal(); });
// Esc fecha o diálogo mesmo quando o foco do teclado está no iframe oculto da impressão (a função de impressão existente dá o foco a ele).
function ctgEscapeGlobal(ev){ if(ev.key === 'Escape' && !$('modal-ctg').classList.contains('hidden')) ctgFecharModal(); }
document.addEventListener('keydown', ctgEscapeGlobal);
ctgIniciarAtualizacaoPeriodica();
ctgIniciarRegularizacao();
// CTG:END

// ---------- Configurações Fiscais ----------
let configuracaoFiscalId = null;

async function carregarConfiguracoesFiscais(){
  nfe55ConfiguracaoAbrir();
  $('config-fiscal-msg').innerHTML = '';
  $('cf-emite-nota-fiscal').disabled = true;

  const { data, error } = await supabase
    .from('configuracoes_fiscais')
    .select('*')
    .maybeSingle();

  if(error){
    $('config-fiscal-msg').innerHTML = `<div class="msg error">Erro ao carregar: ${error.message}</div>`;
    return;
  }

  if(!data){
    configuracaoFiscalId = null;
    await atualizarEmissorNfceNaTela(null);
    $('form-config-fiscal').reset();
    $('cf-emite-nota-fiscal').disabled = false;
    definirAmbienteFiscalNaTela(null);
    $('cert-info').classList.add('hidden');
    atualizarStatusIntegracao(null);
    return;
  }

  configuracaoFiscalId = data.id;
  $('cf-emite-nota-fiscal').checked = data.emite_nota_fiscal !== false;
  $('cf-emite-nota-fiscal').disabled = false;
  $('cf-razao-social').value = data.razao_social || '';
  $('cf-nome-fantasia').value = data.nome_fantasia || '';
  $('cf-cnpj').value = data.cnpj || '';
  $('cf-telefone').value = data.telefone || '';
  $('cf-regime-tributario').value = data.regime_tributario || '';
  $('cf-crt').value = data.crt || '';
  $('cf-ie').value = data.inscricao_estadual || '';
  $('cf-im').value = data.inscricao_municipal || '';
  $('cf-cep').value = data.cep || '';
  $('cf-municipio').value = data.municipio || '';
  $('cf-uf').value = data.uf || '';
  $('cf-ibge').value = data.codigo_ibge || '';
  $('cf-endereco').value = data.endereco || '';
  $('cf-numero').value = data.numero || '';
  $('cf-complemento').value = data.complemento || '';
  $('cf-bairro').value = data.bairro || '';
  $('cf-nfce-serie').value = data.nfce_serie || '';
  definirAmbienteFiscalNaTela(data.nfce_ambiente);
  $('cf-nfce-csc').value = data.nfce_csc || '';
  $('cf-nfce-idcsc').value = data.nfce_id_csc || '';
  $('cf-nfce-versao-qrcode').value = data.nfce_versao_qrcode || '';
  $('cf-nfse-im').value = data.nfse_inscricao_municipal || '';
  $('cf-nfse-municipio').value = data.nfse_municipio || '';

  if(data.certificado_status === 'ativo'){
    $('cert-info').classList.remove('hidden');
    $('cert-info-razao').textContent = data.certificado_razao_social || '—';
    $('cert-info-detalhes').textContent =
      `CNPJ: ${data.certificado_cnpj || '—'} · Validade: ${data.certificado_validade || '—'} · ${data.certificado_certificadora || ''} · Nº série: ${data.certificado_numero_serie || '—'}`;
  } else {
    $('cert-info').classList.add('hidden');
  }

  atualizarStatusIntegracao(data);
  await atualizarEmissorNfceNaTela(data);
  await carregarNumeracaoNfceAtual(data.nfce_serie);
}

let motorNfceAtual = 'dadosjah';
async function chamarConectorNativo(acao,campos={}){
  const {data,error}=await supabase.functions.invoke('fiscal-conector-supabase',{body:{acao,...campos}});
  if(error||data?.error){let motivo=data?.error;try{if(!motivo&&error?.context)motivo=(await error.context.json()).error;}catch(_e){}throw new Error(motivo||error?.message||'Não foi possível concluir a operação no conector.');}
  return data;
}
async function atualizarEmissorNfceNaTela(config){
  motorNfceAtual=config?.nfce_motor==='conector_supabase'?'conector_supabase':'dadosjah';
  const nativo=motorNfceAtual==='conector_supabase';
  for(const [id,ativo] of [['cf-motor-dadosjah',!nativo],['cf-motor-conector',nativo]]){
    const b=$(id);b.disabled=!config;b.setAttribute('aria-pressed',String(ativo));b.className=ativo?'btn-accent':'btn-secondary';
  }
  $('cf-motor-atual').textContent=!config?'Salve o cadastro fiscal da empresa para escolher o emissor.':nativo?'Emissor selecionado: Conector Florest — homologação.':'Emissor selecionado: Dados Jah.';
  $('cf-conector-rt').classList.toggle('hidden',!nativo);
  $('cf-conector-certificado').classList.toggle('hidden',!nativo);
  $('btn-registrar-emitente').classList.toggle('hidden',nativo);
  $('btn-conferir-qrcode').classList.toggle('hidden',nativo);
  if(!nativo)return;
  try{
    const d=await chamarConectorNativo('diagnostico');
    const rt=d.responsavel_tecnico;for(const [id,campo]of [['cf-rt-cnpj','cnpj'],['cf-rt-contato','contato'],['cf-rt-email','email'],['cf-rt-fone','telefone']])$(id).value=rt?.[campo]||'';
    $('cf-rt-situacao').textContent=d.responsavel_tecnico_configurado?'Usando o responsável técnico já configurado no ERP. Não é necessário cadastrar novamente.':'Cadastre os dados reais do responsável técnico antes de emitir.';
    const cert=d.certificado,certOk=!!cert&&Date.parse(cert.validade)>Date.now();
    $('cf-conector-cert-status').textContent=certOk?`Certificado instalado no conector. Validade: ${cert.validade}.`:'Envie aqui o A1 desta empresa para emitir o cupom da venda pelo conector em homologação.';
    $('status-certificado').textContent=certOk?'Instalado no conector':'Envie o A1 para o conector';
    $('status-usuario-dadosjah').textContent='Não exigido pelo conector';$('status-emitente').textContent='Cadastro fiscal do ERP';$('status-csc').textContent='QR Code do conector';
    $('cert-info').classList.toggle('hidden',!cert);
    if(cert){$('cert-info-razao').textContent=cert.titular||'A1 do conector';$('cert-info-detalhes').textContent=`Conector Florest · Validade: ${cert.validade}`;}
    integracaoFiscalPronta=d.pronto_para_emitir===true;renderIntegracaoGeral();
    $('cf-motor-atual').textContent=integracaoFiscalPronta?'Conector selecionado — cadastro pronto para emitir em homologação. O cupom solicitado na venda será enviado automaticamente ao conector.':'Conector selecionado — complete as pendências abaixo para emitir em homologação.';
    $('cf-motor-msg').textContent=(d.pendencias||[]).map(p=>p.mensagem).join('\n');
  }catch(e){$('cf-motor-msg').textContent=e.message;integracaoFiscalPronta=false;renderIntegracaoGeral();}
}
async function selecionarMotorNfce(motor){
  $('cf-motor-msg').textContent='Alterando o emissor desta empresa…';$('cf-motor-dadosjah').disabled=true;$('cf-motor-conector').disabled=true;
  try{await chamarConectorNativo('definir_motor',{motor});await carregarConfiguracoesFiscais();if(motor==='dadosjah')$('cf-motor-msg').textContent='Dados Jah selecionada para os próximos cupons desta empresa.';}
  catch(e){$('cf-motor-msg').textContent=e.message;}
  finally{$('cf-motor-dadosjah').disabled=!configuracaoFiscalId;$('cf-motor-conector').disabled=!configuracaoFiscalId;}
}
$('cf-motor-dadosjah').addEventListener('click',()=>selecionarMotorNfce('dadosjah'));
$('cf-motor-conector').addEventListener('click',()=>selecionarMotorNfce('conector_supabase'));
$('cf-conector-cert-enviar').addEventListener('click',async()=>{
  const arquivoInput=$('cf-conector-cert-arquivo'),senhaInput=$('cf-conector-cert-senha'),btn=$('cf-conector-cert-enviar'),msg=$('cf-conector-cert-msg');
  const arquivo=arquivoInput.files[0],senha=senhaInput.value;
  if(motorNfceAtual!=='conector_supabase'){msg.textContent='Selecione Emitir pelo conector nesta empresa.';return;}
  if(!arquivo||!senha){msg.textContent='Selecione o arquivo A1 e informe a senha do certificado.';return;}
  if(!/\.(pfx|p12)$/i.test(arquivo.name)||arquivo.size>100000){msg.textContent='Envie um arquivo .pfx ou .p12 de até 100 KB.';return;}
  btn.disabled=true;btn.textContent='Enviando certificado…';msg.textContent='Validando e instalando o A1 no conector…';
  try{
    const arquivoBase64=await arquivoParaBase64(arquivo);
    await chamarConectorNativo('certificado',{arquivo:arquivoBase64,senha});
    arquivoInput.value='';senhaInput.value='';await carregarConfiguracoesFiscais();
    msg.textContent='Certificado instalado no conector. Confira as pendências acima e emita o cupom da venda em homologação.';
  }catch(e){msg.textContent=e.message||'Não foi possível enviar o certificado ao conector.';}
  finally{senhaInput.value='';btn.disabled=false;btn.textContent='Enviar certificado para o conector';}
});
$('cf-rt-salvar').addEventListener('click',async()=>{
  const btn=$('cf-rt-salvar');btn.disabled=true;
  try{await chamarConectorNativo('responsavel_tecnico',{responsavel_tecnico:{cnpj:$('cf-rt-cnpj').value.replace(/\D/g,''),contato:$('cf-rt-contato').value.trim(),email:$('cf-rt-email').value.trim(),telefone:$('cf-rt-fone').value.replace(/\D/g,'')}});await carregarConfiguracoesFiscais();$('cf-motor-msg').textContent='Responsável técnico salvo.';}
  catch(e){$('cf-motor-msg').textContent=e.message;}finally{btn.disabled=false;}
});

async function carregarNumeracaoNfceAtual(serie){
  if(!serie){ $('cf-nfce-ultimo-numero').value = ''; return; }

  const { data, error } = await supabase
    .from('contadores_fiscais')
    .select('ultimo_numero')
    .eq('tipo_documento', 'nfce')
    .eq('serie', serie)
    .maybeSingle();

  if(!error && data){
    $('cf-nfce-ultimo-numero').value = data.ultimo_numero;
    $('cf-nfce-ultimo-numero').dataset.atual = data.ultimo_numero;
  } else {
    $('cf-nfce-ultimo-numero').value = '';
    $('cf-nfce-ultimo-numero').dataset.atual = '0';
  }
}

$('btn-atualizar-numeracao-nfce').addEventListener('click', async () => {
  $('numeracao-nfce-msg').innerHTML = '';

  const serie = $('cf-nfce-serie').value.trim();
  const valor = parseInt($('cf-nfce-ultimo-numero').value, 10);

  if(!serie){
    $('numeracao-nfce-msg').innerHTML = '<div class="msg error">Informe a série da NFC-e antes de atualizar a numeração.</div>';
    return;
  }
  if(isNaN(valor) || valor < 0){
    $('numeracao-nfce-msg').innerHTML = '<div class="msg error">Informe um número válido.</div>';
    return;
  }

  const btn = $('btn-atualizar-numeracao-nfce');
  btn.disabled = true;
  btn.textContent = 'Atualizando...';

  const { data, error } = await supabase.rpc('fiscal_inicializar_contador', {
    p_tipo_documento: 'nfce',
    p_serie: serie,
    p_ultimo_numero: valor,
  });

  btn.disabled = false;
  btn.textContent = 'Atualizar numeração';

  if(error){
    $('numeracao-nfce-msg').innerHTML = `<div class="msg error">Erro: ${error.message}</div>`;
    return;
  }

  $('cf-nfce-ultimo-numero').value = data;
  const anterior = parseInt($('cf-nfce-ultimo-numero').dataset.atual || '0', 10);
  $('cf-nfce-ultimo-numero').dataset.atual = data;

  if(Number(data) < valor){
    $('numeracao-nfce-msg').innerHTML = `<div class="msg error">O número informado (${valor}) é menor que o já registrado (${data}). Por segurança, o contador não pode ser diminuído — mantido em ${data}.</div>`;
  } else {
    $('numeracao-nfce-msg').innerHTML = `<div class="msg success">Numeração atualizada. A próxima NFC-e desta série sairá como ${Number(data) + 1}.</div>`;
  }
});

function atualizarStatusIntegracao(data){
  const dadosOk = !!(data && data.razao_social && data.cnpj && data.cep && data.endereco && data.numero && data.bairro && data.municipio && data.uf && data.codigo_ibge);
  const certOk = !!(data && data.certificado_status === 'ativo');
  const cscOk = !!(data && data.nfce_csc && data.nfce_id_csc && String(data.nfce_versao_qrcode || '').trim());
  const usuarioOk = !!(data && data.dadosjah_usuario_criado);
  const emitenteOk = !!(data && data.emitente_registrado);

  $('status-dados-empresa').textContent = dadosOk ? 'Configurado' : 'Incompleto';
  $('status-certificado').textContent = certOk ? 'Instalado' : 'Não configurado';
  $('status-csc').textContent = cscOk ? 'Configurado' : 'Não configurado';
  $('status-usuario-dadosjah').textContent = usuarioOk ? 'Criado' : 'Não criado';
  $('status-emitente').textContent = emitenteOk ? 'Registrado' : 'Não registrado';
  integracaoFiscalPronta = !!(dadosOk && certOk && cscOk && usuarioOk && emitenteOk);
  renderIntegracaoGeral();
}

// Rótulo do status geral conforme o ambiente (homologação = teste; produção = emissão com validade fiscal).
let integracaoFiscalPronta = false;
function renderIntegracaoGeral(){
  $('status-integracao-geral').textContent = !integracaoFiscalPronta
    ? 'Incompleta'
    : (ambienteFiscalAtual === 'producao' ? 'Pronta para emitir (produção)' : 'Pronta para teste');
}

$('form-config-fiscal').addEventListener('submit', async (e) => {
  e.preventDefault();
  if($('cf-emite-nota-fiscal').disabled){
    $('config-fiscal-msg').textContent = 'Aguarde o carregamento das configurações antes de salvar.';
    return;
  }

  const payload = {
    emite_nota_fiscal: $('cf-emite-nota-fiscal').checked,
    razao_social: $('cf-razao-social').value.trim() || null,
    nome_fantasia: $('cf-nome-fantasia').value.trim() || null,
    cnpj: $('cf-cnpj').value.trim() || null,
    telefone: $('cf-telefone').value.trim() || null,
    regime_tributario: $('cf-regime-tributario').value || null,
    crt: $('cf-crt').value || null,
    inscricao_estadual: $('cf-ie').value.trim() || null,
    inscricao_municipal: $('cf-im').value.trim() || null,
    cep: $('cf-cep').value.trim() || null,
    municipio: $('cf-municipio').value.trim() || null,
    uf: $('cf-uf').value.trim() || null,
    codigo_ibge: $('cf-ibge').value.trim() || null,
    endereco: $('cf-endereco').value.trim() || null,
    numero: $('cf-numero').value.trim() || null,
    complemento: $('cf-complemento').value.trim() || null,
    bairro: $('cf-bairro').value.trim() || null,
    nfce_serie: $('cf-nfce-serie').value.trim() || null,
    nfce_csc: $('cf-nfce-csc').value.trim() || null,
    nfce_id_csc: $('cf-nfce-idcsc').value.trim() || null,
    nfce_versao_qrcode: $('cf-nfce-versao-qrcode').value.trim() || null,
    nfse_inscricao_municipal: $('cf-nfse-im').value.trim() || null,
    nfse_municipio: $('cf-nfse-municipio').value.trim() || null,
    atualizado_em: new Date().toISOString(),
  };

  const btn = $('btn-salvar-config-fiscal');
  btn.disabled = true;
  btn.textContent = 'Salvando...';

  let error;
  try {
  if(configuracaoFiscalId){
    ({ error } = await supabase.from('configuracoes_fiscais').update(payload).eq('id', configuracaoFiscalId).eq('empresa_id', await obterEmpresaId()).select('id').single());
  } else {
    const { data: perfil } = await supabase
      .from('perfis')
      .select('empresa_id')
      .eq('id', (await supabase.auth.getUser()).data.user.id)
      .single();
    ({ error } = await supabase.from('configuracoes_fiscais').insert({ ...payload, empresa_id: perfil.empresa_id }));
  }
  } catch(e){ error = e; }

  btn.disabled = false;
  btn.textContent = 'Salvar configurações';

  if(error){
    $('config-fiscal-msg').innerHTML = `<div class="msg error">Erro ao salvar: ${error.message}</div>`;
    return;
  }

  $('config-fiscal-msg').innerHTML = '<div class="msg success">Configurações fiscais salvas.</div>';
  carregarConfiguracoesFiscais();
});

// ---------- Ambiente fiscal da NFC-e (Homologação / Produção) ----------
// configuracoes_fiscais.nfce_ambiente é PROTEGIDO no banco (trigger proteger_config_fiscal): o navegador não
// consegue gravá-lo. A troca passa pela Edge Function fiscal-definir-ambiente, que confere a permissão, a
// empresa do usuário, os pré-requisitos fiscais da produção e a confirmação. Homologação = tpAmb 2; Produção = tpAmb 1.
let ambienteFiscalAtual = 'homologacao';

function definirAmbienteFiscalNaTela(valor){
  ambienteFiscalAtual = valor === 'producao' ? 'producao' : 'homologacao';
  const sel = $('cf-nfce-ambiente');
  sel.value = ambienteFiscalAtual;
  sel.disabled = !configuracaoFiscalId;
  const aviso = $('cf-nfce-aviso-ambiente');
  if(ambienteFiscalAtual === 'producao'){
    aviso.style.background = 'var(--danger-soft)';
    aviso.style.color = 'var(--danger)';
    aviso.textContent = '🔴 Ambiente de PRODUÇÃO — as notas emitidas têm validade fiscal.';
  } else {
    aviso.style.background = 'var(--accent-soft)';
    aviso.style.color = 'var(--ink)';
    aviso.textContent = '⚠️ Ambiente de Homologação — documentos emitidos aqui não têm validade fiscal.';
  }
  $('cf-nfce-ambiente-dica').textContent = configuracaoFiscalId
    ? 'A troca de ambiente é aplicada na hora, depois da sua confirmação — não depende do botão "Salvar configurações". Vale só para esta empresa.'
    : 'Salve as configurações fiscais da empresa primeiro para poder alterar o ambiente.';
  $('status-ambiente').textContent = ambienteFiscalAtual === 'producao' ? 'Produção' : 'Homologação';
  renderIntegracaoGeral();
}

async function chamarFiscalAmbiente(corpo){
  const { data, error } = await supabase.functions.invoke('fiscal-definir-ambiente', { body: corpo });
  if(!error && data && !data.error) return { ok: true, dados: data };
  let j = data;
  try {
    if(error && error.context && typeof error.context.json === 'function') j = await error.context.json();
  } catch(e){ /* corpo ilegível: cai na mensagem genérica */ }
  let erro = (j && j.error) || '';
  if(!erro){
    const st = error && error.context && typeof error.context.status === 'number' ? error.context.status : 0;
    erro = (st === 404 || /failed to send|not found/i.test((error && error.message) || ''))
      ? 'A função fiscal-definir-ambiente ainda não foi publicada no Supabase.'
      : 'Não foi possível concluir agora. Tente novamente.';
  }
  return { ok: false, erro, codigo: j && j.codigo, pendencias: (j && Array.isArray(j.pendencias)) ? j.pendencias : [] };
}

let ambienteModalDestino = null;
const normalizarConfirmacaoAmbiente = (v) =>
  String(v || '').normalize('NFD').replace(/[̀-ͯ]/g, '').trim().toUpperCase();

function fecharModalAmbiente(){
  $('modal-ambiente').classList.add('hidden');
  ambienteModalDestino = null;
  $('cf-nfce-ambiente').value = ambienteFiscalAtual; // o select só muda depois de confirmado e gravado
}

async function abrirModalAmbiente(destino){
  ambienteModalDestino = destino;
  const btn = $('btn-amb-confirmar');
  const campo = $('amb-confirm-wrap');
  const input = $('amb-confirm-texto');
  $('amb-msg').innerHTML = '';
  input.value = '';
  campo.style.display = 'none';
  btn.disabled = true;
  btn.textContent = 'Confirmar';
  $('modal-ambiente').classList.remove('hidden');

  if(destino === 'homologacao'){
    $('amb-titulo').textContent = 'Voltar para Homologação?';
    $('amb-corpo').innerHTML = 'As próximas NFC-e desta empresa serão emitidas em <strong>ambiente de testes, sem validade fiscal</strong>. Notas já emitidas em produção continuam válidas. CSC, idCSC e numeração não são alterados.';
    btn.textContent = 'Voltar para Homologação';
    btn.disabled = false;
    return;
  }

  $('amb-titulo').textContent = 'Ativar o ambiente de PRODUÇÃO?';
  $('amb-corpo').textContent = 'Verificando os pré-requisitos fiscais...';
  const r = await chamarFiscalAmbiente({ acao: 'verificar' });
  if(ambienteModalDestino !== 'producao') return; // o usuário fechou o modal enquanto verificava

  if(!r.ok){
    $('amb-corpo').innerHTML = '';
    $('amb-msg').innerHTML = `<div class="msg error">${escapeHtml(r.erro)}</div>`;
    return;
  }
  const pend = r.dados.pendencias_producao || [];
  if(pend.length > 0){
    $('amb-corpo').innerHTML = '<strong>A produção ainda não pode ser ativada.</strong> Corrija os itens abaixo, salve as configurações e tente de novo:'
      + '<ul style="margin:10px 0 0 18px;">' + pend.map(p => `<li>${escapeHtml(p)}</li>`).join('') + '</ul>';
    return;
  }
  const serie = r.dados.serie ? escapeHtml(r.dados.serie) : '—';
  const ultimo = Number.isFinite(Number(r.dados.ultimo_numero)) ? Number(r.dados.ultimo_numero) : null;
  $('amb-corpo').innerHTML =
    '<p style="margin:0 0 10px;"><strong>A partir da confirmação, as NFC-e desta empresa serão emitidas em PRODUÇÃO, com validade fiscal perante a SEFAZ.</strong> Isso vale só para esta empresa.</p>'
    + '<ul style="margin:0 0 0 18px;">'
    + `<li>Série ${serie}${ultimo !== null ? ` — último número já usado no contador: ${ultimo}. A próxima NFC-e sairá com o número <strong>${ultimo + 1}</strong>.` : '.'}</li>`
    + '<li>O contador de numeração é <strong>único por série e compartilhado</strong> entre Homologação e Produção: o sistema não o separa por ambiente nem o reinicia ao trocar.'
    + (ultimo !== null && ultimo > 0
        ? ` Os números gastos nos testes não voltam: a primeira nota de produção será a ${ultimo + 1}, e os números de 1 a ${ultimo} ficarão sem uso em produção. Isso não gera duplicidade nem erro de emissão; se quiser tratar essa falta de sequência, consulte seu contador.`
        : (ultimo === 0 ? ' Como nenhum número foi usado ainda, a primeira nota de produção será a 1.' : ''))
    + '</li>'
    + '<li>O CSC, o idCSC e a versão do QR Code <strong>não são alterados</strong> — confira que os salvos nesta tela são os de <strong>PRODUÇÃO</strong> e use "Conferir CSC/idCSC/versão na Dados Jah" para ver se o cadastro da empresa lá tem os mesmos valores (a Dados Jah guarda um único conjunto por empresa).</li>'
    + '<li>A verificação usou os dados já <strong>salvos</strong>; salve as alterações pendentes antes de continuar.</li>'
    + '</ul>';
  campo.style.display = '';
  input.focus();
}

$('cf-nfce-ambiente').addEventListener('change', (e) => {
  const novo = e.target.value;
  if(novo === ambienteFiscalAtual) return;
  e.target.value = ambienteFiscalAtual;       // volta ao ambiente real até a troca ser confirmada e gravada
  abrirModalAmbiente(novo);
});

$('amb-confirm-texto').addEventListener('input', () => {
  if(ambienteModalDestino === 'producao') $('btn-amb-confirmar').disabled = normalizarConfirmacaoAmbiente($('amb-confirm-texto').value) !== 'PRODUCAO';
});

$('btn-amb-cancelar').addEventListener('click', fecharModalAmbiente);

$('btn-amb-confirmar').addEventListener('click', async () => {
  const destino = ambienteModalDestino;
  if(!destino) return;
  const btn = $('btn-amb-confirmar');
  const rotulo = btn.textContent;
  btn.disabled = true;
  btn.textContent = 'Aplicando...';
  $('amb-msg').innerHTML = '';

  const corpo = { acao: 'definir', ambiente: destino };
  if(destino === 'producao') corpo.confirmacao = $('amb-confirm-texto').value;
  const r = await chamarFiscalAmbiente(corpo);

  if(!r.ok){
    btn.textContent = rotulo;
    btn.disabled = destino === 'producao' && normalizarConfirmacaoAmbiente($('amb-confirm-texto').value) !== 'PRODUCAO';
    let html = `<div class="msg error">${escapeHtml(r.erro)}</div>`;
    if(r.pendencias.length) html += '<ul style="margin:0 0 0 18px;">' + r.pendencias.map(p => `<li>${escapeHtml(p)}</li>`).join('') + '</ul>';
    $('amb-msg').innerHTML = html;
    return;
  }

  const ambienteGravado = r.dados.ambiente === 'producao' ? 'producao' : 'homologacao';
  ambienteModalDestino = null;
  $('modal-ambiente').classList.add('hidden');
  definirAmbienteFiscalNaTela(ambienteGravado);
  $('config-fiscal-msg').innerHTML = ambienteGravado === 'producao'
    ? '<div class="msg success">Ambiente alterado para PRODUÇÃO. As próximas NFC-e desta empresa serão emitidas com validade fiscal.</div>'
    : '<div class="msg success">Ambiente alterado para Homologação. As próximas NFC-e serão emitidas em ambiente de testes.</div>';
});

// ---------- Certificado A1 (arquivo + senha vão direto para a Edge Function) ----------
function arquivoParaBase64(file){
  return new Promise((resolve, reject) => {
    const reader = new FileReader();
    reader.onload = () => resolve(reader.result.split(',')[1]);
    reader.onerror = reject;
    reader.readAsDataURL(file);
  });
}

$('btn-enviar-certificado').addEventListener('click', async () => {
  $('cert-upload-msg').innerHTML = '';

  const arquivoInput = $('cf-cert-arquivo');
  const senha = $('cf-cert-senha').value;
  const arquivo = arquivoInput.files[0];

  if(!arquivo || !senha){
    $('cert-upload-msg').innerHTML = '<div class="msg error">Selecione o arquivo do certificado e informe a senha.</div>';
    return;
  }

  const extensao = arquivo.name.split('.').pop().toLowerCase();
  const btn = $('btn-enviar-certificado');
  btn.disabled = true;
  btn.textContent = 'Enviando...';

  try{
    const fileBase64 = await arquivoParaBase64(arquivo);
    const { data, error } = await supabase.functions.invoke('fiscal-upload-certificado', {
      body: { file_base64: fileBase64, password: senha, extension: extensao }
    });

    if(error || data?.error){
      $('cert-upload-msg').innerHTML = `<div class="msg error">${escapeHtml((data && data.error) || error.message)}</div>`;
    } else {
      $('cert-upload-msg').innerHTML = '<div class="msg success">Certificado validado e instalado com sucesso.</div>';
      $('cf-cert-senha').value = '';
      arquivoInput.value = '';
      carregarConfiguracoesFiscais();
    }
  } catch(err){
    $('cert-upload-msg').innerHTML = '<div class="msg error">Erro ao enviar o certificado. Tente novamente.</div>';
  }

  btn.disabled = false;
  btn.textContent = 'Enviar certificado';
});

// ---------- Conferência SOMENTE LEITURA de CSC / idCSC / versão do QR Code (ERP × Dados Jah) ----------
// Chama fiscal-verificar-qrcode. Não altera nada, não mostra o CSC. "Coincide" não prova que o CSC é o do ambiente atual.
const ROTULO_SITUACAO_QR = {
  igual: 'igual', diferente: 'DIFERENTE', ausente_na_dadosjah: 'ausente na Dados Jah', ausente_no_erp: 'ausente no ERP', ambos_ausentes: 'ausente nos dois',
};
$('btn-conferir-qrcode').addEventListener('click', async () => {
  const msg = $('conferir-qrcode-msg'); msg.innerHTML = '';
  const btn = $('btn-conferir-qrcode'); btn.disabled = true; btn.textContent = 'Conferindo...';
  const { data, error } = await supabase.functions.invoke('fiscal-verificar-qrcode', { body: {} });
  btn.disabled = false; btn.textContent = 'Conferir CSC/idCSC/versão na Dados Jah';
  if(error || data?.error){ msg.innerHTML = `<div class="msg error">${escapeHtml((data && data.error) || (error && error.message) || 'Falha ao conferir.')}</div>`; return; }
  if(data.estado === 'usuario_nao_criado' || data.estado === 'indisponivel' || data.estado === 'inconclusivo'){
    msg.innerHTML = `<div class="msg error">${escapeHtml(data.mensagem || 'Conferência inconclusiva.')}</div>`; return;
  }
  const linhas = [
    `CSC: ${ROTULO_SITUACAO_QR[data.csc.situacao] || data.csc.situacao}`,
    `idCSC: ${ROTULO_SITUACAO_QR[data.idCsc.situacao] || data.idCsc.situacao} (ERP ${escapeHtml(data.idCsc.erp || '—')} · Dados Jah ${escapeHtml(data.idCsc.dadosjah || '—')})`,
    `Versão do QR Code: ${ROTULO_SITUACAO_QR[data.versao.situacao] || data.versao.situacao} (ERP ${escapeHtml(data.versao.erp || '—')} · Dados Jah ${escapeHtml(data.versao.dadosjah || '—')})`,
  ];
  if(Array.isArray(data.faltando_no_erp) && data.faltando_no_erp.length) linhas.push(`Faltando no ERP: ${escapeHtml(data.faltando_no_erp.join(', '))}`);
  msg.innerHTML = `<div class="msg ${data.coincide ? 'success' : 'error'}">${data.coincide ? 'O ERP e a Dados Jah guardam os mesmos valores.' : 'Há diferença entre o ERP e a Dados Jah.'}<br>${linhas.join('<br>')}<br><small>${escapeHtml(data.aviso || '')}</small></div>`;
});

// ---------- Registrar empresa (usuário + emitente) na Dados Jah ----------
$('btn-registrar-emitente').addEventListener('click', async () => {
  $('registrar-emitente-msg').innerHTML = '';
  const btn = $('btn-registrar-emitente');
  btn.disabled = true;
  btn.textContent = 'Registrando...';

  const { data, error } = await supabase.functions.invoke('fiscal-configurar-emitente', { body: {} });

  btn.disabled = false;
  btn.textContent = 'Registrar empresa na Dados Jah';

  if(error || data?.error){
    $('registrar-emitente-msg').innerHTML = `<div class="msg error">${escapeHtml((data && data.error) || error.message)}</div>`;
    return;
  }

  $('registrar-emitente-msg').innerHTML = '<div class="msg success">Empresa registrada com sucesso na Dados Jah.</div>';
  carregarConfiguracoesFiscais();
});

if (typeof globalThis.NFCE_COLUNAS_IMPRESSAO === "undefined") Object.defineProperty(globalThis, "NFCE_COLUNAS_IMPRESSAO", { configurable: true, get: () => NFCE_COLUNAS_IMPRESSAO });
