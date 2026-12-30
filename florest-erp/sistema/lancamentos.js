const ORIGENS = {
  pdv: 'PDV',
  pdv_movel: 'PDV Móvel',
  bar: 'Bar',
  gastronomia: 'Gastronomia',
  rotisseria: 'Rotisseria',
  express: 'Express',
  pacote: 'Pacotes Pet',
  entrada_xml: 'Nota XML',
  entrada_manual: 'Entrada manual',
};
const MODELOS = {
  '55': '55 NF-e',
  '65': '65 NFC-e',
  nfse: 'NFS-e',
  entrada_manual: 'Entrada manual',
  sem_documento: 'Sem documento',
};

const estado = {
  periodo: 'hoje',
  inicio: '',
  fim: '',
  busca: '',
  movimento: '',
  origem: [],
  modelo: [],
  situacao: [],
  valorMin: '',
  valorMax: '',
  offset: 0,
  limite: 40,
  total: 0,
  seq: 0,
};

function app(){
  if(!window.florestApp) throw Error('O ERP ainda não terminou de carregar.');
  return window.florestApp;
}
function $(id){ return document.getElementById(id); }
function hojeISO(){
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(new Date());
}
function dataSaoPaulo(iso){
  const [ano, mes, dia] = iso.split('-').map(Number);
  return new Date(Date.UTC(ano, mes - 1, dia, 15));
}
function isoDe(d){
  return new Intl.DateTimeFormat('en-CA', { timeZone: 'America/Sao_Paulo' }).format(d);
}
function inicioSemanaISO(){
  const hoje = dataSaoPaulo(hojeISO());
  const dia = hoje.getUTCDay() || 7;
  hoje.setUTCDate(hoje.getUTCDate() - dia + 1);
  return isoDe(hoje);
}
function inicioMesISO(){
  return hojeISO().slice(0, 8) + '01';
}
function aplicarPeriodo(periodo){
  estado.periodo = periodo;
  if(periodo === 'hoje'){ estado.inicio = hojeISO(); estado.fim = hojeISO(); }
  else if(periodo === 'semana'){ estado.inicio = inicioSemanaISO(); estado.fim = hojeISO(); }
  else if(periodo === 'mes'){ estado.inicio = inicioMesISO(); estado.fim = hojeISO(); }
  $('lc-inicio').value = estado.inicio;
  $('lc-fim').value = estado.fim;
  document.querySelectorAll('#view-lancamentos .lc-periodos button').forEach(b => b.classList.toggle('active', b.dataset.periodo === periodo));
}
function marcarPeriodoLivre(){
  estado.periodo = 'livre';
  document.querySelectorAll('#view-lancamentos .lc-periodos button').forEach(b => b.classList.remove('active'));
}
function dinheiro(n){ return app().formatarReais(Number(n) || 0); }
function dataHora(v){ return v ? new Date(v).toLocaleString('pt-BR') : '—'; }
function rotuloModelo(m){ return MODELOS[m] || m || '—'; }
function rotuloOrigem(o){ return ORIGENS[o] || o || '—'; }

function listaFiltro(valor){
  return Array.isArray(valor) ? valor.filter(Boolean) : (valor ? [valor] : []);
}
function textoFiltro(valor){
  const lista = listaFiltro(valor);
  return lista.length ? lista.join(',') : null;
}
function marcarGrupo(filtro){
  const grupo = document.querySelector(`#view-lancamentos .lc-opcoes[data-filtro="${filtro}"]`);
  if(!grupo) return;
  if(grupo.dataset.modo === 'unico'){
    grupo.querySelectorAll('input').forEach(inp => { inp.checked = (inp.value || '') === (estado.movimento || ''); });
    return;
  }
  const escolhidos = listaFiltro(estado[filtro]);
  grupo.querySelectorAll('input').forEach(inp => {
    inp.checked = inp.dataset.todos !== undefined ? escolhidos.length === 0 : escolhidos.includes(inp.value);
  });
}
function marcarFiltros(){
  marcarGrupo('movimento');
  marcarGrupo('origem');
  marcarGrupo('modelo');
  marcarGrupo('situacao');
}
function aplicarOpcao(grupo, input){
  const filtro = grupo.dataset.filtro;
  if(grupo.dataset.modo === 'unico'){
    estado.movimento = input.value || '';
    marcarGrupo('movimento');
    return;
  }
  if(input.dataset.todos !== undefined){
    estado[filtro] = [];
    marcarGrupo(filtro);
    return;
  }
  const atual = new Set(listaFiltro(estado[filtro]));
  if(input.checked) atual.add(input.value); else atual.delete(input.value);
  estado[filtro] = [...atual];
  marcarGrupo(filtro);
}
function lerCampos(){
  estado.busca = $('lc-busca').value.trim();
  estado.inicio = $('lc-inicio').value || hojeISO();
  estado.fim = $('lc-fim').value || estado.inicio;
  estado.valorMin = $('lc-valor-min').value.trim();
  estado.valorMax = $('lc-valor-max').value.trim();
}

function argsPesquisa(){
  const num = (v) => {
    if(!v) return null;
    const n = Number(String(v).replace(/\./g, '').replace(',', '.'));
    return Number.isFinite(n) ? n : null;
  };
  return {
    p_inicio: estado.inicio,
    p_fim: estado.fim,
    p_busca: estado.busca || null,
    p_movimento: estado.movimento || null,
    p_origem: textoFiltro(estado.origem),
    p_modelo: textoFiltro(estado.modelo),
    p_situacao: textoFiltro(estado.situacao),
    p_valor_min: num(estado.valorMin),
    p_valor_max: num(estado.valorMax),
    p_limite: estado.limite,
    p_offset: estado.offset,
  };
}

function renderTags(){
  const box = $('lc-tags');
  box.replaceChildren();
  const tags = [];
  if(estado.busca) tags.push(['busca', 'Busca: ' + estado.busca]);
  if(estado.valorMin) tags.push(['valorMin', 'Mín. ' + estado.valorMin]);
  if(estado.valorMax) tags.push(['valorMax', 'Máx. ' + estado.valorMax]);
  for(const [chave, texto] of tags){
    const b = document.createElement('button');
    b.type = 'button';
    b.textContent = texto + ' ×';
    b.onclick = () => {
      if(chave === 'busca'){ estado.busca = ''; $('lc-busca').value = ''; }
      if(chave === 'valorMin'){ estado.valorMin = ''; $('lc-valor-min').value = ''; }
      if(chave === 'valorMax'){ estado.valorMax = ''; $('lc-valor-max').value = ''; }
      estado.offset = 0;
      pesquisar();
    };
    box.append(b);
  }
}

function linhaTabela(item){
  const tr = document.createElement('tr');
  tr.className = 'lc-linha';
  tr.tabIndex = 0;
  tr.innerHTML = `
    <td>${app().escapeHtml(dataHora(item.data_hora))}</td>
    <td>${item.movimento === 'entrada' ? 'Entrada' : 'Saída'}</td>
    <td>${app().escapeHtml(rotuloOrigem(item.origem))}</td>
    <td>${app().escapeHtml(item.numero || '—')}</td>
    <td>${app().escapeHtml(item.pessoa || '—')}</td>
    <td>${app().escapeHtml(dinheiro(item.valor))}</td>
    <td>${app().escapeHtml(rotuloModelo(item.modelo))}${item.numero_fiscal ? '<br><small>' + app().escapeHtml(item.numero_fiscal) + '</small>' : ''}</td>
    <td>${app().escapeHtml(item.situacao || '—')}</td>`;
  const abrir = () => abrirDetalhe(item);
  tr.addEventListener('click', abrir);
  tr.addEventListener('keydown', (e) => { if(e.key === 'Enter' || e.key === ' '){ e.preventDefault(); abrir(); } });
  return tr;
}

function cardItem(item){
  const b = document.createElement('button');
  b.type = 'button';
  b.className = 'lc-card';
  b.innerHTML = `
    <div class="lc-card-topo"><span>${item.movimento === 'entrada' ? 'Entrada' : 'Saída'} · ${app().escapeHtml(rotuloOrigem(item.origem))}</span><span>${app().escapeHtml(dataHora(item.data_hora))}</span></div>
    <p>${app().escapeHtml((item.movimento === 'entrada' ? 'Nota ' : 'Venda #') + (item.numero || '—'))} · ${app().escapeHtml(item.pessoa || '—')}</p>
    <p><strong>${app().escapeHtml(dinheiro(item.valor))}</strong> · ${app().escapeHtml(rotuloModelo(item.modelo))}</p>
    <p>${app().escapeHtml(item.situacao || '—')}</p>`;
  b.onclick = () => abrirDetalhe(item);
  return b;
}

async function pesquisar(){
  const seq = ++estado.seq;
  const msg = $('lc-msg');
  msg.textContent = 'Carregando lançamentos…';
  $('lc-body').replaceChildren();
  $('lc-cards').replaceChildren();
  try{
    const { data, error } = await app().supabase.rpc('lancamentos_pesquisar', argsPesquisa());
    if(seq !== estado.seq) return;
    if(error) throw error;
    const itens = data?.itens || [];
    estado.total = Number(data?.total || 0);
    const r = data?.resumo || {};
    $('lc-resumo-entradas').textContent = String(r.entradas || 0);
    $('lc-resumo-saidas').textContent = String(r.saidas || 0);
    $('lc-resumo-total').textContent = dinheiro(r.total_saidas || 0);
    $('lc-resumo-canceladas').textContent = String(r.canceladas || 0);
    for(const item of itens){
      $('lc-body').append(linhaTabela(item));
      $('lc-cards').append(cardItem(item));
    }
    $('lc-vazio').classList.toggle('hidden', itens.length > 0);
    const ini = estado.total ? estado.offset + 1 : 0;
    const fim = estado.offset + itens.length;
    msg.textContent = estado.total ? `Exibindo ${ini} a ${fim} de ${estado.total}.` : '';
    $('lc-anterior').disabled = estado.offset === 0;
    $('lc-proxima').disabled = estado.offset + itens.length >= estado.total;
    marcarFiltros();
    renderTags();
  }catch(e){
    if(seq !== estado.seq) return;
    msg.textContent = e.message || 'Não foi possível carregar os lançamentos.';
    $('lc-vazio').classList.add('hidden');
  }
}

function fecharDetalhe(){
  $('lc-detalhe')?.remove();
}

function botao(texto, fn, classe = 'btn-secondary'){
  const b = document.createElement('button');
  b.type = 'button';
  b.className = classe;
  b.textContent = texto;
  b.onclick = fn;
  return b;
}

async function abrirDetalhe(item){
  if(item.movimento === 'entrada'){
    await app().abrirDetalheNotaEntrada(item.id);
    return;
  }
  fecharDetalhe();
  const overlay = document.createElement('div');
  overlay.id = 'lc-detalhe';
  overlay.className = 'lc-overlay';
  overlay.innerHTML = `<div class="lc-painel"><p>Carregando detalhe…</p></div>`;
  overlay.addEventListener('click', (e) => { if(e.target === overlay) fecharDetalhe(); });
  document.body.append(overlay);
  try{
    const { data, error } = await app().supabase.rpc('lancamentos_detalhar', { p_movimento: item.movimento, p_id: item.id });
    if(error) throw error;
    const painel = overlay.querySelector('.lc-painel');
    const venda = data.venda || {};
    painel.replaceChildren();
    const titulo = document.createElement('h3');
    titulo.textContent = 'Venda #' + (venda.numero_venda || item.numero || '—');
    painel.append(titulo);
    const resumo = document.createElement('p');
    resumo.textContent = `${dataHora(venda.criado_em)} · ${rotuloOrigem(data.origem)} · ${data.cliente_nome || 'Consumidor'} · ${dinheiro(venda.total)}`;
    painel.append(resumo);
    if(venda.cancelada_em){
      const cancelada = document.createElement('p');
      cancelada.textContent = 'Venda cancelada em ' + dataHora(venda.cancelada_em);
      painel.append(cancelada);
    }
    const tabela = document.createElement('table');
    tabela.innerHTML = '<thead><tr><th>Produto</th><th>Qtd.</th><th>Valor</th></tr></thead>';
    const tb = document.createElement('tbody');
    for(const i of data.itens || []){
      const tr = document.createElement('tr');
      tr.innerHTML = `<td>${app().escapeHtml(i.nome)}</td><td>${app().escapeHtml(String(i.quantidade))}</td><td>${app().escapeHtml(dinheiro(i.subtotal))}</td>`;
      tb.append(tr);
    }
    tabela.append(tb);
    painel.append(tabela);
    if((data.pagamentos || []).length){
      const pags = document.createElement('p');
      pags.textContent = 'Pagamentos: ' + data.pagamentos.map(p => `${p.forma_pagamento} ${dinheiro(p.valor)}`).join(' · ');
      painel.append(pags);
    }
    const documentos = (data.documentos || []).filter(d => d.status && d.status !== 'nao_emitida');
    if(documentos.length){
      const docs = document.createElement('p');
      docs.textContent = 'Documentos: ' + documentos.map(d => `${(d.tipo_documento || '').toUpperCase()} ${d.numero || '—'} · ${d.status}`).join(' | ');
      painel.append(docs);
    }
    const acoes = document.createElement('div');
    acoes.className = 'lc-detalhe-acoes';
    if(data.origem === 'pdv' || data.origem === 'pdv_movel'){
      acoes.append(botao('Editar ou consultar venda', async () => {
        fecharDetalhe();
        await app().pdvhAbrir(venda.id);
      }, 'btn-accent'));
    }
    if(data.origem === 'bar' && app().barHistoricoPode('bar_historico_detalhar')){
      acoes.append(botao('Ações da venda do Bar', async () => {
        fecharDetalhe();
        await app().barHistoricoDetalhar(venda.id);
      }, 'btn-accent'));
    }
    if(app().podeAcessar('fiscal') && venda.numero_venda){
      acoes.append(botao('Abrir no Fiscal', async () => {
        fecharDetalhe();
        app().abrirView('fiscal');
        app().fcpTrocarAba('nfce');
        const campo = document.getElementById('fiscal-busca-numero');
        if(campo) campo.value = String(venda.numero_venda);
        await app().buscarVendaFiscal();
      }));
    }
    for(const doc of documentos){
      if(doc.tipo_documento === 'nfce' && doc.status === 'autorizada' && app().podeAcessar('fiscal')){
        acoes.append(botao('Cancelar NFC-e', async () => {
          const empresaId = await app().obterEmpresaId();
          const { data: linha, error: e2 } = await app().supabase.from('documentos_fiscais').select('*').eq('empresa_id', empresaId).eq('id', doc.id).maybeSingle();
          if(e2) throw e2;
          if(!linha) throw Error('Documento fiscal não encontrado.');
          fecharDetalhe();
          app().abrirModalCancelarNfce(linha, venda.numero_venda);
        }));
      }
    }
    if((data.origem === 'rotisseria' || data.origem === 'express' || data.origem === 'bar') && !venda.cancelada_em){
      acoes.append(botao('Reimprimir comprovante', async () => {
        const { error: e3 } = await app().supabase.rpc('impressao_recibo_venda_enfileirar', { p_venda_id: venda.id, p_reimpressao: true });
        if(e3) throw e3;
        alert('Comprovante enviado à fila de impressão.');
      }));
    }
    if(data.origem === 'express' && data.atendimento_express && !venda.cancelada_em){
      acoes.append(botao('Cancelar venda', async () => {
        const motivo = prompt('Motivo do cancelamento (mínimo 3 caracteres):');
        if(motivo == null) return;
        if(motivo.trim().length < 3) throw Error('Informe o motivo com pelo menos 3 caracteres.');
        const detalhe = await app().supabase.rpc('express_rpc', { p_acao: 'detalhe', p_dados: { id: data.atendimento_express }, p_chave: null });
        if(detalhe.error) throw detalhe.error;
        const cancelar = await app().supabase.rpc('express_rpc', {
          p_acao: 'cancelar',
          p_dados: { id: data.atendimento_express, venda_id: venda.id, versao: detalhe.data?.versao, historico: true, corrigir: false, motivo: motivo.trim(), devolver_estoque: true },
          p_chave: crypto.randomUUID(),
        });
        if(cancelar.error) throw cancelar.error;
        fecharDetalhe();
        await pesquisar();
      }));
    }
    acoes.append(botao('Fechar', fecharDetalhe));
    painel.append(acoes);
  }catch(e){
    const painel = overlay.querySelector('.lc-painel');
    if(painel){
      painel.replaceChildren();
      const p = document.createElement('p');
      p.textContent = e.message || 'Não foi possível abrir o detalhe.';
      painel.append(p, botao('Fechar', fecharDetalhe));
    }
  }
}

function ligarEventos(){
  if($('view-lancamentos').dataset.pronto === '1') return;
  $('view-lancamentos').dataset.pronto = '1';
  document.querySelectorAll('#view-lancamentos .lc-periodos button').forEach(b => {
    b.onclick = () => { aplicarPeriodo(b.dataset.periodo); estado.offset = 0; pesquisar(); };
  });
  $('lc-buscar').onclick = () => { lerCampos(); estado.offset = 0; pesquisar(); };
  $('lc-busca').onkeydown = (e) => { if(e.key === 'Enter'){ e.preventDefault(); $('lc-buscar').click(); } };
  $('lc-inicio').onchange = () => { lerCampos(); marcarPeriodoLivre(); estado.offset = 0; pesquisar(); };
  $('lc-fim').onchange = () => { lerCampos(); marcarPeriodoLivre(); estado.offset = 0; pesquisar(); };
  $('lc-aplicar').onclick = () => { lerCampos(); estado.offset = 0; pesquisar(); };
  document.querySelectorAll('#view-lancamentos .lc-opcoes input').forEach(input => {
    input.onchange = () => {
      aplicarOpcao(input.closest('.lc-opcoes'), input);
      estado.offset = 0;
      pesquisar();
    };
  });
  $('lc-limpar').onclick = () => {
    $('lc-busca').value = '';
    $('lc-valor-min').value = '';
    $('lc-valor-max').value = '';
    estado.busca = '';
    estado.movimento = '';
    estado.origem = [];
    estado.modelo = [];
    estado.situacao = [];
    estado.valorMin = '';
    estado.valorMax = '';
    aplicarPeriodo('hoje');
    lerCampos();
    marcarFiltros();
    estado.offset = 0;
    pesquisar();
  };
  $('lc-anterior').onclick = () => { estado.offset = Math.max(0, estado.offset - estado.limite); pesquisar(); };
  $('lc-proxima').onclick = () => { estado.offset += estado.limite; pesquisar(); };
}

export async function abrirLancamentos(){
  ligarEventos();
  if(!estado.inicio) aplicarPeriodo('hoje');
  lerCampos();
  await pesquisar();
}

window.lancamentosRecarregar = () => {
  if(document.getElementById('view-lancamentos') && !document.getElementById('view-lancamentos').classList.contains('hidden')) pesquisar();
};
