// ---------- Configurações > Vendas (permitir venda sem estoque) ----------
async function carregarOpcoesOperacionais(){
  const chk = $('cfg-venda-sem-estoque');
  $('cfg-operacional-msg').innerHTML = '';
  chk.disabled = !podeAcessar('configuracoes');
  const { data, error } = await supabase.from('configuracoes_empresa').select('permitir_venda_sem_estoque').maybeSingle();
  if(error){
    chk.checked = false; chk.disabled = true;
    $('cfg-operacional-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  chk.checked = !!(data && data.permitir_venda_sem_estoque);
  pdvPermitirSemEstoque = chk.checked;
}
$('cfg-venda-sem-estoque').addEventListener('change', async (e) => {
  const chk = e.target;
  const novo = chk.checked;
  chk.disabled = true;
  $('cfg-operacional-msg').innerHTML = '';
  const { error } = await supabase.rpc('configuracao_venda_sem_estoque_definir', { p_permitir: novo });
  chk.disabled = false;
  if(error){
    chk.checked = !novo;
    $('cfg-operacional-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  pdvPermitirSemEstoque = novo;
  $('cfg-operacional-msg').innerHTML = `<div class="msg success">${novo ? 'Venda sem estoque ATIVADA: o PDV poderá vender mesmo sem saldo e o estoque poderá ficar negativo.' : 'Venda sem estoque desativada: o PDV volta a bloquear vendas acima do estoque disponível.'}</div>`;
});

// ---------- Impressoras (Fase A — Migration 029) ----------
// UMA fonte de dados (impConfig, vinda de impressao_configuracao_obter) e UM renderizador para as duas
// telas: ERP → Configurações → Impressoras (Caixa e Adicional) e Bar → Configurações → Impressoras
// (Bar, Cozinha, Caixa e Adicional). Caixa e Adicional são a MESMA linha no banco (impressao_destino_impressora
// por empresa) — o Bar só as exibe; nada é copiado. A empresa nunca é enviada: as RPCs a derivam do usuário.
// Não existe cadastro manual de nome/IP/porta: só se escolhe entre impressoras detectadas pelo Florest Print
// Agent (programa Windows; Migration 030 — ver a seção "Florest Print Agent" mais abaixo). O navegador NUNCA varre
// a rede: "Buscar impressoras" pede ao Agent conectado uma nova sincronização (impressao_varredura_solicitar) e
// relê impressao_configuracao_obter(); quem não pode administrar o Agent apenas relê o que já foi sincronizado.
let impConfig = null;      // último retorno de impressao_configuracao_obter() (null = ainda não carregado/erro)
let impSeq = 0;            // descarta respostas antigas quando há duas leituras em andamento
let impOcupado = false;    // uma gravação por vez
const IMP_DESTINOS_POR_TELA = { erp: ['caixa', 'adicional'], bar: ['bar', 'cozinha', 'caixa', 'adicional'] };
const IMP_CONEXAO_ROTULO = { usb: 'USB', windows: 'Instalada no Windows', rede: 'Rede', compartilhada: 'Compartilhada', outro: 'Outro' };
const IMP_TEXTO_AGENTE = 'Florest Print Agent não está conectado neste estabelecimento.';

function impMensagemErro(error){
  const m = (error && error.message) || '';
  if(error && (error.code === 'PGRST202' || error.code === '42883' || /could not find the function|does not exist/i.test(m))){
    return 'O recurso de impressoras ainda não foi ativado no banco de dados (faltam as Migrations 029/030).';
  }
  return m || 'Erro inesperado.';
}

function impAgenteConectado(){
  return !!(impConfig && impConfig.agente && impConfig.agente.conectado);
}

// Status visual de uma impressora já escolhida. O status que o agente informa só vale com o agente conectado.
function impStatusVisual(imp){
  if(!imp) return null;
  if(!imp.ativa) return { texto: 'Indisponível', cls: 'indisp' };
  if(!impAgenteConectado()) return { texto: 'Agente desconectado', cls: 'agente' };
  if(imp.status === 'disponivel') return { texto: 'Conectada', cls: 'ok' };
  if(imp.status === 'offline') return { texto: 'Offline', cls: 'off' };
  return { texto: 'Indisponível', cls: 'indisp' };
}

function impTextoConexao(c){
  return IMP_CONEXAO_ROTULO[c] || (c ? String(c) : 'Não informado');
}

// Só mostra IP/porta quando o agente realmente informou — nada é inventado.
function impDetalhesHtml(imp){
  const linhas = [['Estação', imp.estacao_nome || '—'], ['Conexão', impTextoConexao(imp.conexao)]];
  if(imp.ip) linhas.push(['Endereço IP', imp.ip]);
  if(imp.porta) linhas.push(['Porta', String(imp.porta)]);
  if(imp.porta_windows) linhas.push(['Porta no Windows', imp.porta_windows]);
  return '<dl class="imp-det">' + linhas.map(([k, v]) => `<dt>${escapeHtml(k)}</dt><dd>${escapeHtml(v)}</dd>`).join('') + '</dl>';
}

function impCardHtml(d, tela){
  const atual = d.impressora;
  const st = impStatusVisual(atual);
  const central = d.modulo_exigido === null || d.modulo_exigido === undefined;
  const disponiveis = (impConfig && impConfig.impressoras) || [];

  let atualHtml;
  if(atual){
    atualHtml = `<div class="imp-atual-nome"><span>${escapeHtml(atual.nome)}</span><span class="imp-badge ${st.cls}">${escapeHtml(st.texto)}</span></div>${impDetalhesHtml(atual)}`;
  } else {
    atualHtml = '<div class="imp-atual-vazia">Nenhuma impressora selecionada.</div>';
  }

  let corpo;
  if(!d.pode_alterar){
    corpo = `<div class="imp-somente">${tela === 'bar' && d.permissao_configurar === 'configuracoes'
      ? 'Esta impressora é configurada em Configurações → Impressoras.'
      : 'Você não tem permissão para alterar esta impressora.'}</div>`;
  } else {
    const noSeletor = atual && disponiveis.some(i => i.id === d.impressora_id);
    const opcoes = ['<option value="">Selecione uma impressora...</option>'].concat(disponiveis.map(i =>
      `<option value="${escapeHtml(i.id)}"${noSeletor && i.id === d.impressora_id ? ' selected' : ''}>${escapeHtml(i.nome)} — ${escapeHtml(i.estacao_nome || '')}</option>`)).join('');
    corpo = `<div class="imp-escolha">
        <div class="field"><label>${atual ? 'Trocar impressora' : 'Impressora'}</label>
          <select data-imp-select ${disponiveis.length === 0 ? 'disabled' : ''}>${opcoes}</select></div>
        <div class="imp-acoes">
          <button type="button" class="btn-accent" data-imp-acao="salvar" ${disponiveis.length === 0 ? 'disabled' : ''}>${atual ? 'Salvar troca' : 'Salvar'}</button>
          <button type="button" class="btn-secondary" data-imp-acao="limpar" ${atual ? '' : 'disabled'}>Limpar configuração</button>
        </div>
      </div>`;
  }

  return `<div class="bar-config-card imp-card" data-imp-destino="${escapeHtml(d.codigo)}">
      <div class="imp-card-topo">
        <div class="rel-secao-titulo">${escapeHtml(d.rotulo)}</div>
        ${central ? '<span class="imp-tag">Configuração central da empresa</span>' : ''}
      </div>
      <div class="imp-atual"><div class="imp-atual-rotulo">Impressora selecionada</div>${atualHtml}
        ${atual ? `<div class="imp-acoes" style="margin-top:8px;"><button type="button" class="btn-secondary" data-imp-acao="teste">Imprimir teste</button></div>` : ''}</div>
      ${corpo}
    </div>`;
}

function impAvisoHtml(){
  if(!impConfig) return '';
  const qtd = (impConfig.impressoras || []).length;
  if(!impAgenteConectado()){
    return `<div class="imp-aviso"><strong>${IMP_TEXTO_AGENTE}</strong>${qtd === 0
      ? 'Nenhuma impressora foi detectada ainda. Instale o Florest Print Agent no computador das impressoras e conecte-o em Configurações → Impressoras → Florest Print Agent; as impressoras encontradas aparecerão aqui para você escolher — não é preciso informar nome, IP ou porta.'
      : 'As impressoras listadas foram detectadas anteriormente; o status delas só é confirmado com o agente conectado.'}</div>`;
  }
  if(qtd === 0) return '<div class="imp-aviso info"><strong>Nenhuma impressora encontrada.</strong>O agente está conectado, mas não informou nenhuma impressora disponível.</div>';
  return '';
}

function impMsg(tela, html){
  const el = $('imp-' + tela + '-msg');
  if(el) el.innerHTML = html || '';
}

function renderImpressoras(){
  ['erp', 'bar'].forEach(tela => {
    const cont = $('imp-' + tela + '-cards');
    const aviso = $('imp-' + tela + '-aviso');
    if(!cont || !aviso) return;
    if(!impConfig){ cont.innerHTML = ''; aviso.innerHTML = ''; return; }
    aviso.innerHTML = impAvisoHtml();
    const destinos = impConfig.destinos || [];
    const cartoes = IMP_DESTINOS_POR_TELA[tela].map(cod => destinos.find(d => d.codigo === cod)).filter(Boolean);
    cont.innerHTML = cartoes.length ? cartoes.map(d => impCardHtml(d, tela)).join('')
      : '<p class="modal-section-hint">Nenhum destino de impressão disponível para esta empresa.</p>';
  });
}

async function carregarImpressoras(manterMensagens){
  const seq = ++impSeq;
  if(!manterMensagens) ['erp', 'bar'].forEach(t => impMsg(t, ''));
  if(!impConfig){
    ['erp', 'bar'].forEach(t => { const c = $('imp-' + t + '-cards'); if(c) c.innerHTML = '<p class="modal-section-hint">Carregando impressoras...</p>'; });
  }
  const { data, error } = await supabase.rpc('impressao_configuracao_obter');
  if(seq !== impSeq) return false;   // chegou uma leitura mais nova
  if(error){
    impConfig = null;
    renderImpressoras();
    ['erp', 'bar'].forEach(t => impMsg(t, `<div class="msg error">${escapeHtml(impMensagemErro(error))}</div>`));
    return false;
  }
  impConfig = data || null;
  renderImpressoras();
  return true;
}

// "Buscar impressoras" (ERP e Bar). Quem pode administrar o Print Agent (permissão 'configuracoes') pede ao Agent
// conectado uma nova varredura/sincronização (paBuscar → impressao_varredura_solicitar). Quem só tem
// 'bar_configurar' não pode chamar as RPCs administrativas do Agent: para esses usuários o botão apenas relê
// impressao_configuracao_obter() (o que o Agent já sincronizou). O navegador nunca varre a rede.
async function impBuscar(tela){
  if(podeAcessar('configuracoes')){ await paBuscar(tela, null); return; }
  const btn = $('btn-imp-buscar-' + tela);
  btn.disabled = true;
  const textoOriginal = btn.textContent;
  btn.textContent = 'Buscando...';
  const ok = await carregarImpressoras();
  btn.disabled = false;
  btn.textContent = textoOriginal;
  if(!ok) return;
  const qtd = ((impConfig && impConfig.impressoras) || []).length;
  impMsg(tela, qtd > 0
    ? `<div class="msg success">Lista atualizada: ${qtd} impressora${qtd > 1 ? 's' : ''} ${qtd > 1 ? 'disponíveis' : 'disponível'}.</div>`
    : '');   // sem impressoras: o aviso permanente acima já explica (sem agente / sem impressoras)
}
$('btn-imp-buscar-erp').addEventListener('click', () => impBuscar('erp'));
$('btn-imp-buscar-bar').addEventListener('click', () => impBuscar('bar'));

// Recibo NÃO FISCAL do Caixa (Migration 033): enfileira o papel para a impressora do destino "Caixa". Nunca bloqueia nem
// avisa erro ao operador: a venda/pagamento já está gravado e, sem impressora configurada, simplesmente não imprime.
// Não tem relação com NFC-e/NFS-e (o fiscal segue o fluxo próprio).
function impEnfileirarRecibo(tipo, id){
  if(!id) return;
  try {
    const bar = tipo === 'bar';
    Promise.resolve(supabase.rpc(bar ? 'impressao_recibo_bar_enfileirar' : 'impressao_recibo_venda_enfileirar',
      bar ? { p_pagamento_id: id } : { p_venda_id: id })).catch(() => {});
  } catch(e){ /* sem recibo: segue */ }
}

// Acompanha o job de teste na fila (somente leitura; o RLS limita à empresa e à permissão de configuração) e mostra o resultado
// real: aguardando o agente, impresso ou falha com o motivo. Para sozinho ao terminar, ao passar de ~40 s ou ao sair da tela.
let impAcompanhaSeq = 0;
async function impAcompanharTeste(tela, rotulo, jobId){
  const seq = ++impAcompanhaSeq;
  const inicio = Date.now();
  const nomes = { pendente: 'aguardando o Florest Print Agent', processando: 'o agente recebeu e está imprimindo', impresso: 'IMPRESSO — o papel deve ter saído', falhou: 'FALHOU', cancelado: 'cancelado' };
  while(seq === impAcompanhaSeq && Date.now() - inicio < 40000){
    await new Promise(r => setTimeout(r, 3000));
    if(seq !== impAcompanhaSeq || !$('imp-' + tela + '-msg')) return;
    let linha = null;
    try {
      const { data } = await supabase.from('impressao_jobs').select('status, tentativas, max_tentativas, erro_mensagem').eq('id', jobId).maybeSingle();
      linha = data || null;
    } catch(e){ linha = null; }
    if(!linha) continue;
    const final = linha.status === 'impresso' || linha.status === 'falhou' || linha.status === 'cancelado';
    const ok = linha.status === 'impresso';
    let texto = `${escapeHtml(rotulo)}: teste ${escapeHtml(nomes[linha.status] || linha.status)}.`;
    if(linha.status === 'pendente' && linha.erro_mensagem) texto += ` Última tentativa (${Number(linha.tentativas) || 0}/${Number(linha.max_tentativas) || 0}): ${escapeHtml(linha.erro_mensagem)}`;
    if(linha.status === 'falhou' && linha.erro_mensagem) texto += ` ${escapeHtml(linha.erro_mensagem)}`;
    impMsg(tela, `<div class="msg ${ok ? 'success' : (final ? 'error' : 'success')}">${texto}</div>`);
    if(final) return;
  }
}

async function impAgir(tela, card, acao){
  if(impOcupado) return;
  const codigo = card.dataset.impDestino;
  const destino = ((impConfig && impConfig.destinos) || []).find(d => d.codigo === codigo);
  if(!destino) return;
  const rotulo = destino.rotulo;

  // "Imprimir teste": enfileira um papel de teste (Migration 033). Quem imprime é o Florest Print Agent do computador da
  // impressora; o navegador NÃO imprime. Só enfileira — não altera a configuração.
  if(acao === 'teste'){
    impOcupado = true;
    impMsg(tela, '');
    const btnT = card.querySelector('button[data-imp-acao="teste"]');
    if(btnT) btnT.disabled = true;
    const { data: dt, error: et } = await supabase.rpc('impressao_teste_enfileirar', { p_destino: codigo });
    impOcupado = false;
    if(btnT) btnT.disabled = false;
    if(et){
      const semMig = et.code === 'PGRST202' || et.code === '42883';
      impMsg(tela, `<div class="msg error">${escapeHtml(semMig ? 'O recurso de impressão de pedidos ainda não foi ativado no banco de dados (falta a Migration 033).' : (et.message || 'Não foi possível enviar o teste.'))}</div>`);
      return;
    }
    if(dt && dt.impressora_configurada === false){
      impMsg(tela, `<div class="msg error">${escapeHtml(rotulo)}: nenhuma impressora selecionada.</div>`);
      return;
    }
    impMsg(tela, `<div class="msg success">${escapeHtml(rotulo)}: teste enviado. O Florest Print Agent do computador da impressora imprime em alguns segundos. Se o papel não sair, abra o Tray do agente e veja "Última impressão".</div>`);
    if(dt && dt.job_id) impAcompanharTeste(tela, rotulo, dt.job_id);
    return;
  }

  let rpc, params, sucesso;
  if(acao === 'salvar'){
    const id = card.querySelector('[data-imp-select]').value;
    if(!id){ impMsg(tela, '<div class="msg error">Escolha uma impressora na lista antes de salvar.</div>'); return; }
    rpc = 'impressao_destino_definir';
    params = { p_destino: codigo, p_impressora_id: id };
    sucesso = `${rotulo}: configuração salva.`;
  } else {
    if(!confirm(`Limpar a configuração de "${rotulo}"?`)) return;
    rpc = 'impressao_destino_limpar';
    params = { p_destino: codigo };
    sucesso = `${rotulo}: configuração removida.`;
  }

  impOcupado = true;
  impMsg(tela, '');
  document.querySelectorAll('#imp-erp-cards button, #imp-bar-cards button').forEach(b => { b.disabled = true; });
  const { error } = await supabase.rpc(rpc, params);
  impOcupado = false;
  // sempre relê: o estado pode ter mudado (outra tela, outro usuário) e os cartões voltam ao estado real
  const releu = await carregarImpressoras();
  if(!releu && !error) return;   // a própria releitura já mostrou o erro dela
  impMsg(tela, error
    ? `<div class="msg error">${escapeHtml(impMensagemErro(error))}</div>`
    : `<div class="msg success">${escapeHtml(sucesso)}</div>`);
}

['erp', 'bar'].forEach(tela => {
  $('imp-' + tela + '-cards').addEventListener('click', (e) => {
    const btn = e.target.closest('button[data-imp-acao]');
    if(!btn || btn.disabled) return;
    const card = btn.closest('[data-imp-destino]');
    if(card) impAgir(tela, card, btn.dataset.impAcao);
  });
});

// =====================================================================
// FLOREST PRINT AGENT (Migration 030) — administração dos computadores/estações da empresa
// ---------------------------------------------------------------------
// Tudo aqui usa SOMENTE as RPCs administrativas autenticadas da Migration 030 (permissão 'configuracoes'):
//   impressao_estacoes_listar, impressao_pareamento_gerar / _consultar / _cancelar,
//   impressao_estacao_renomear, impressao_estacao_revogar, impressao_varredura_solicitar.
// A empresa NUNCA é enviada: as RPCs a derivam do usuário autenticado. As rotas /agent/* da Edge Function
// pertencem exclusivamente ao programa Windows — o navegador não as chama, não conhece token do agente (fpa_),
// segredo, hash de credencial nem chave de serviço. O status "conectado" vem pronto do banco (heartbeat do
// Agent); o navegador só apresenta. O código de conexão vem da RPC, vive só no DOM do modal (sem
// localStorage/sessionStorage, console ou URL) e é apagado ao fechar.
// Temporizadores: no máximo UM intervalo (contagem do modal de código, 1 s) e esperas curtas e finitas da
// busca de impressoras; ambos são encerrados ao fechar/cancelar/parear/expirar/sair da tela.
// =====================================================================
let paDados = null;          // último retorno de impressao_estacoes_listar() (null = ainda não carregado/erro)
let paSeq = 0;               // descarta respostas antigas
let paModal = null;          // { id, expiraEm, ticks, falhas, consultando, estacaoId } enquanto o modal do código está aberto
let paTimer = null;          // único setInterval do modal do código
let paBuscando = false;      // uma busca por vez
let paBuscaSeq = 0;          // invalida uma busca em andamento (tela fechada / nova busca)
let paRenomearId = null;
let paOcupado = false;       // gravações administrativas (renomear/desvincular/cancelar código) uma por vez
const PA_POLL_A_CADA_TICKS = 4;                              // consulta o pareamento a cada 4 s
const PA_POLL_MAX_FALHAS = 3;                                // 3 falhas seguidas: para de consultar sozinho
const PA_BUSCA_ESPERAS_MS = [3000, 4000, 5000, 6000, 6000, 6000]; // ~30 s no máximo; depois o usuário tenta de novo

function paFmtData(v){
  if(!v) return '—';
  const d = new Date(v);
  if(isNaN(d.getTime())) return '—';
  const p = n => String(n).padStart(2, '0');
  return `${p(d.getDate())}/${p(d.getMonth() + 1)}/${d.getFullYear()} ${p(d.getHours())}:${p(d.getMinutes())}`;
}

function paMsg(html){ const el = $('pa-msg'); if(el) el.innerHTML = html || ''; }
function paMsgOk(texto){ paMsg(`<div class="msg success">${escapeHtml(texto)}</div>`); }
function paMsgErro(texto){ paMsg(`<div class="msg error">${escapeHtml(texto)}</div>`); }
function paEsperar(ms){ return new Promise(r => setTimeout(r, ms)); }

function paAplicar(dados){
  paSeq++;
  paDados = dados || null;
  paRender();
}

function paEstadoEstacao(e){
  if(!e.ativa) return { cls: 'off', texto: 'Desvinculado' };
  if(e.conectada) return { cls: 'ok', texto: 'Conectado' };
  return { cls: 'off', texto: 'Desconectado' };
}

function paCartaoHtml(e){
  const st = paEstadoEstacao(e);
  const linhas = [
    ['Computador', e.nome_computador || '—'],
    ['Versão', e.versao_agente || '—'],
    ['Última comunicação', paFmtData(e.ultimo_contato_em)],
    ['Última sincronização', paFmtData(e.ultima_sincronizacao_em)],
    ['Impressoras', String(e.impressoras_ativas === null || e.impressoras_ativas === undefined ? 0 : e.impressoras_ativas)],
  ];
  if(e.sistema_operacional) linhas.splice(1, 0, ['Sistema', e.sistema_operacional]);
  const id = escapeHtml(e.id);
  const desab = (paBuscando || paOcupado) ? ' disabled' : '';
  let acoes;
  if(e.ativa){
    acoes = `<button type="button" class="btn-secondary" data-pa-acao="buscar" data-pa-estacao="${id}"${desab}>Buscar impressoras</button>
      <button type="button" class="btn-secondary" data-pa-acao="renomear" data-pa-estacao="${id}"${desab}>Renomear estação</button>
      <button type="button" class="btn-secondary pa-perigo" data-pa-acao="desvincular" data-pa-estacao="${id}"${desab}>Desvincular</button>`;
  } else {
    acoes = `<button type="button" class="btn-accent" data-pa-acao="reconectar" data-pa-estacao="${id}"${desab}>Reconectar este computador</button>
      <button type="button" class="btn-secondary" data-pa-acao="renomear" data-pa-estacao="${id}"${desab}>Renomear estação</button>`;
  }
  const aguardando = (e.ativa && e.varredura_pendente)
    ? '<span class="pa-badge wait">Busca solicitada — aguardando o Agent</span>' : '';
  return `<div class="pa-card${e.ativa ? '' : ' inativa'}" data-pa-card="${id}">
      <div class="pa-card-topo">
        <div class="pa-card-nome"><span class="pa-dot ${st.cls}"></span><span>${escapeHtml(e.nome || 'Estação')}</span></div>
        <span class="pa-badge ${st.cls}">${escapeHtml(st.texto)}</span>
      </div>
      ${aguardando ? `<div>${aguardando}</div>` : ''}
      <dl class="imp-det">${linhas.map(([k, v]) => `<dt>${escapeHtml(k)}</dt><dd>${escapeHtml(v)}</dd>`).join('')}</dl>
      <div class="pa-acoes">${acoes}</div>
    </div>`;
}

function paRender(){
  const area = $('pa-estacoes');
  const bloco = $('pa-area');
  if(!area || !bloco) return;
  const pode = podeAcessar('configuracoes');
  bloco.classList.toggle('hidden', !pode);
  if(!pode) return;
  if(!paDados){ area.innerHTML = ''; return; }

  const estacoes = paDados.estacoes || [];
  const ativas = estacoes.filter(e => e.ativa);
  const inativas = estacoes.filter(e => !e.ativa);
  const pendentes = paDados.pareamentos_pendentes || [];
  const desab = (paBuscando || paOcupado) ? ' disabled' : '';
  let html = '';

  if(ativas.length === 0){
    html += `<div class="pa-vazio">
        <div class="pa-vazio-titulo"><span class="pa-dot off"></span>Nenhum computador conectado</div>
        <p>Instale o Florest Print Agent no computador que possui acesso às impressoras deste estabelecimento.</p>
        <button type="button" class="btn-accent" data-pa-acao="conectar"${desab}>Conectar este computador</button>
      </div>`;
  } else {
    html += `<div class="pa-grid">${ativas.map(paCartaoHtml).join('')}</div>
      <div class="pa-rodape"><button type="button" class="btn-secondary" data-pa-acao="conectar"${desab}>Conectar outro computador</button></div>`;
  }

  if(inativas.length){
    html += `<div class="pa-secao-rotulo">Computadores desvinculados</div>
      <div class="pa-grid">${inativas.map(paCartaoHtml).join('')}</div>`;
  }

  if(pendentes.length){
    html += pendentes.map(p => `<div class="pa-pendente">
        <span>Há um código de conexão aguardando uso (expira às ${escapeHtml(paFmtData(p.expira_em).slice(11))}).</span>
        <button type="button" class="link-btn pa-perigo" data-pa-acao="cancelar-pendente" data-pa-pareamento="${escapeHtml(p.pareamento_id)}"${desab}>Cancelar código</button>
      </div>`).join('');
  }
  area.innerHTML = html;
}

async function paCarregar(){
  if(!podeAcessar('configuracoes')){ paRender(); return false; }
  const seq = ++paSeq;
  if(!paDados){ const a = $('pa-estacoes'); if(a) a.innerHTML = '<p class="modal-section-hint">Carregando estações...</p>'; }
  const { data, error } = await supabase.rpc('impressao_estacoes_listar');
  if(seq !== paSeq) return false;     // chegou uma leitura mais nova
  if(error){
    paDados = null;
    paRender();
    paMsgErro(impMensagemErro(error));
    return false;
  }
  paDados = data || null;
  paRender();
  return true;
}

// ---------- Modal do código de conexão ----------
function paFormatarTempo(seg){
  const m = Math.floor(seg / 60), s = seg % 60;
  return String(m).padStart(2, '0') + ':' + String(s).padStart(2, '0');
}

function paPararTimer(){
  if(paTimer !== null){ clearInterval(paTimer); paTimer = null; }
}

function paModalEstado(estado){
  // estado: 'gerando' | 'ativo' | 'expirado' | 'erro'
  const ativo = estado === 'ativo';
  $('pa-modal-corpo').classList.toggle('hidden', estado === 'erro' || estado === 'expirado');
  $('btn-pa-copiar').classList.toggle('hidden', !ativo);
  $('btn-pa-cancelar-codigo').classList.toggle('hidden', !ativo);
  $('btn-pa-novo').classList.toggle('hidden', estado !== 'expirado');
}

function paLimparCodigo(){
  const el = $('pa-codigo');
  if(el) el.textContent = '••••-••••';
}

// Fecha o modal sem falar com o servidor (o código pendente continua válido até expirar ou ser cancelado)
function paFecharModal(recarregar){
  paPararTimer();
  paModal = null;
  paLimparCodigo();
  $('pa-modal-msg').innerHTML = '';
  $('modal-pa-pareamento').classList.add('hidden');
  if(recarregar) paCarregar();
}

// Encerra TUDO que a tela do Agent mantém vivo (chamado ao sair da tela de Configurações)
function paEncerrarTudo(){
  paBuscaSeq++;
  if(paModal || paTimer !== null) paFecharModal(false);
  $('modal-pa-renomear').classList.add('hidden');
  paRenomearId = null;
}

async function paAbrirPareamento(estacaoId){
  if(paOcupado) return;
  paPararTimer();
  const m = { id: null, expiraEm: 0, ticks: 0, falhas: 0, consultando: false, estacaoId: estacaoId || null };
  paModal = m;
  paLimparCodigo();
  $('pa-contagem').textContent = '--:--';
  $('pa-modal-msg').innerHTML = '';
  paModalEstado('gerando');
  $('modal-pa-pareamento').classList.remove('hidden');

  const params = estacaoId ? { p_estacao_id: estacaoId } : {};
  const { data, error } = await supabase.rpc('impressao_pareamento_gerar', params);
  if(paModal !== m) return;           // modal fechado enquanto a RPC respondia
  if(error || !data || !data.pareamento_id || !data.codigo){
    paModalEstado('erro');
    $('pa-modal-msg').innerHTML = `<div class="msg error">${escapeHtml(error ? impMensagemErro(error) : 'Não foi possível gerar o código de conexão. Tente novamente.')}</div>`;
    return;
  }

  m.id = data.pareamento_id;
  const validade = Number(data.validade_segundos) > 0 ? Number(data.validade_segundos) : 600;
  const exp = Date.parse(data.expira_em);
  m.expiraEm = isNaN(exp) ? Date.now() + validade * 1000 : exp;
  $('pa-codigo').textContent = String(data.codigo);
  $('pa-validade').textContent = String(Math.max(1, Math.round(validade / 60)));
  $('pa-contagem').textContent = paFormatarTempo(Math.max(0, Math.round((m.expiraEm - Date.now()) / 1000)));
  paModalEstado('ativo');
  paTimer = setInterval(paTick, 1000);
}

function paTick(){
  const m = paModal;
  const view = $('view-configuracoes');
  // saiu da tela de Configurações (ou o modal sumiu): encerra o intervalo — nunca fica órfão
  if(!m || !m.id || !view || view.offsetParent === null || $('modal-pa-pareamento').classList.contains('hidden')){
    paFecharModal(false);
    return;
  }
  const restante = Math.max(0, Math.round((m.expiraEm - Date.now()) / 1000));
  $('pa-contagem').textContent = paFormatarTempo(restante);
  if(restante <= 0){ paExpirou(); return; }
  m.ticks++;
  if(m.ticks % PA_POLL_A_CADA_TICKS === 0) paConsultar();
}

function paExpirou(){
  paPararTimer();
  paLimparCodigo();
  paModalEstado('expirado');
  $('pa-modal-msg').innerHTML = '<div class="msg error">Este código expirou. Gere um novo código para conectar o computador.</div>';
}

async function paConsultar(){
  const m = paModal;
  if(!m || !m.id || m.consultando) return;
  m.consultando = true;
  const { data, error } = await supabase.rpc('impressao_pareamento_consultar', { p_pareamento_id: m.id });
  m.consultando = false;
  if(paModal !== m) return;           // modal fechado/trocado durante a consulta
  if(error){
    m.falhas++;
    if(m.falhas >= PA_POLL_MAX_FALHAS){
      paPararTimer();
      $('pa-modal-msg').innerHTML = '<div class="msg error">Não foi possível confirmar a conexão automaticamente. Se você já informou o código no Agent, feche esta janela e clique em Atualizar.</div>';
    }
    return;
  }
  m.falhas = 0;
  const st = data && data.status;
  if(st === 'usado') paConcluido();
  else if(st === 'expirado') paExpirou();
  else if(st === 'cancelado'){
    paPararTimer();
    paLimparCodigo();
    paModalEstado('expirado');
    $('pa-modal-msg').innerHTML = '<div class="msg error">Este código foi cancelado. Gere um novo código para conectar o computador.</div>';
  }
}

async function paConcluido(){
  if(!paModal) return;                // já tratado
  paFecharModal(false);
  paMsgOk('Florest Print Agent conectado com sucesso.');
  await paCarregar();
  await carregarImpressoras(true);
}

async function paCancelarCodigo(){
  const m = paModal;
  if(!m || !m.id || paOcupado) return;
  paOcupado = true;
  $('btn-pa-cancelar-codigo').disabled = true;
  const { error } = await supabase.rpc('impressao_pareamento_cancelar', { p_pareamento_id: m.id });
  paOcupado = false;
  $('btn-pa-cancelar-codigo').disabled = false;
  if(error){
    $('pa-modal-msg').innerHTML = `<div class="msg error">${escapeHtml(impMensagemErro(error))}</div>`;
    return;
  }
  paFecharModal(false);
  paMsgOk('Código cancelado.');
  await paCarregar();
}

async function paCopiarCodigo(){
  const el = $('pa-codigo');
  const texto = (el.textContent || '').trim();
  if(!/^[A-Z0-9]{4}-[A-Z0-9]{4}$/.test(texto)) return;
  let copiou = false;
  try{
    if(navigator.clipboard && navigator.clipboard.writeText){
      await navigator.clipboard.writeText(texto);
      copiou = true;
    }
  } catch(e){ copiou = false; }
  if(!copiou){
    try{
      const r = document.createRange();
      r.selectNodeContents(el);
      const sel = window.getSelection();
      sel.removeAllRanges();
      sel.addRange(r);
      copiou = document.execCommand('copy');
    } catch(e){ copiou = false; }
  }
  $('pa-modal-msg').innerHTML = copiou
    ? '<div class="msg success">Código copiado.</div>'
    : '<div class="msg error">Não foi possível copiar automaticamente. Selecione o código e copie manualmente.</div>';
}

// ---------- Renomear / desvincular / cancelar código pendente ----------
function paEstacaoPorId(id){
  return ((paDados && paDados.estacoes) || []).find(e => e.id === id) || null;
}

function paAbrirRenomear(id){
  const e = paEstacaoPorId(id);
  if(!e) return;
  paRenomearId = id;
  $('pa-renomear-nome').value = e.nome || '';
  $('pa-renomear-msg').innerHTML = '';
  $('modal-pa-renomear').classList.remove('hidden');
  $('pa-renomear-nome').focus();
}

async function paSalvarRenomear(){
  if(paOcupado || !paRenomearId) return;
  const nome = $('pa-renomear-nome').value.trim();
  if(!nome){ $('pa-renomear-msg').innerHTML = '<div class="msg error">Informe o nome da estação.</div>'; return; }
  paOcupado = true;
  $('btn-pa-renomear-salvar').disabled = true;
  const { error } = await supabase.rpc('impressao_estacao_renomear', { p_estacao_id: paRenomearId, p_nome: nome });
  paOcupado = false;
  $('btn-pa-renomear-salvar').disabled = false;
  if(error){ $('pa-renomear-msg').innerHTML = `<div class="msg error">${escapeHtml(impMensagemErro(error))}</div>`; return; }
  $('modal-pa-renomear').classList.add('hidden');
  paRenomearId = null;
  paMsgOk('Estação renomeada.');
  await paCarregar();
  await carregarImpressoras(true);    // o nome da estação aparece nos cartões/seletores de impressoras
}

async function paDesvincular(id){
  if(paOcupado) return;
  if(!confirm('Desvincular este computador do Florest ERP?\n\nO Print Agent deste computador deixará de sincronizar as impressoras desta empresa.')) return;
  paOcupado = true;
  paRender();
  const { error } = await supabase.rpc('impressao_estacao_revogar', { p_estacao_id: id });
  paOcupado = false;
  if(error){ paRender(); paMsgErro(impMensagemErro(error)); return; }
  paMsgOk('Computador desvinculado. As impressoras e as configurações já feitas foram mantidas.');
  await paCarregar();
  await carregarImpressoras(true);
}

async function paCancelarPendente(pareamentoId){
  if(paOcupado) return;
  paOcupado = true;
  paRender();
  const { error } = await supabase.rpc('impressao_pareamento_cancelar', { p_pareamento_id: pareamentoId });
  paOcupado = false;
  if(error){ paRender(); paMsgErro(impMensagemErro(error)); return; }
  paMsgOk('Código cancelado.');
  await paCarregar();
}

// ---------- "Buscar impressoras": pede ao Agent conectado uma nova varredura/sincronização ----------
async function paBuscar(tela, estacaoId){
  if(paBuscando) return;
  const btn = $('btn-imp-buscar-' + tela);
  const alvoMsg = (html) => impMsg(tela === 'bar' ? 'bar' : 'erp', html);
  const textoOriginal = btn ? btn.textContent : '';
  const visivel = () => !btn || btn.offsetParent !== null;   // saiu da tela: para de esperar
  paBuscando = true;
  const seq = ++paBuscaSeq;
  if(btn){ btn.disabled = true; btn.textContent = 'Solicitando...'; }
  paRender();
  alvoMsg('');
  try{
    const { data: lista, error: erroLista } = await supabase.rpc('impressao_estacoes_listar');
    if(seq !== paBuscaSeq) return;
    if(erroLista){ alvoMsg(`<div class="msg error">${escapeHtml(impMensagemErro(erroLista))}</div>`); return; }
    paAplicar(lista);

    const ativas = ((lista && lista.estacoes) || []).filter(e => e.ativa && (!estacaoId || e.id === estacaoId));
    if(ativas.length === 0){
      alvoMsg('<div class="msg error">Nenhum computador conectado. Use “Conectar este computador” para vincular o Florest Print Agent.</div>');
      await carregarImpressoras(true);
      return;
    }
    if(!ativas.some(e => e.conectada)){
      alvoMsg('<div class="msg error">Florest Print Agent está desconectado. Verifique se o computador está ligado e se o Agent está em execução.</div>');
      await carregarImpressoras(true);
      return;
    }

    const params = estacaoId ? { p_estacao_id: estacaoId } : {};
    const { error: erroSol } = await supabase.rpc('impressao_varredura_solicitar', params);
    if(seq !== paBuscaSeq) return;
    if(erroSol){ alvoMsg(`<div class="msg error">${escapeHtml(impMensagemErro(erroSol))}</div>`); return; }
    alvoMsg('<div class="msg success">Solicitação enviada ao Florest Print Agent.</div>');

    // poucas releituras controladas (~30 s no máximo); o Agent atende no próximo contato com o servidor
    let respondeu = false;
    for(const espera of PA_BUSCA_ESPERAS_MS){
      await paEsperar(espera);
      if(seq !== paBuscaSeq || !visivel()) return;
      const { data: l2, error: e2 } = await supabase.rpc('impressao_estacoes_listar');
      if(seq !== paBuscaSeq) return;
      if(e2) break;
      paAplicar(l2);
      const pendente = ((l2 && l2.estacoes) || []).some(e => e.ativa && e.conectada && (!estacaoId || e.id === estacaoId) && e.varredura_pendente);
      if(!pendente){ respondeu = true; break; }
    }
    if(seq !== paBuscaSeq) return;
    const okLeitura = await carregarImpressoras(true);
    if(!okLeitura) return;              // a própria releitura já mostrou o erro
    const qtd = ((impConfig && impConfig.impressoras) || []).length;
    alvoMsg(respondeu
      ? `<div class="msg success">Lista atualizada: ${qtd} impressora${qtd === 1 ? '' : 's'} ${qtd === 1 ? 'disponível' : 'disponíveis'}.</div>`
      : '<div class="msg success">Solicitação enviada ao Florest Print Agent. Ele ainda não respondeu; a lista é atualizada no próximo contato do Agent (até cerca de 2 minutos). Você pode clicar em Buscar impressoras novamente em instantes.</div>');
  } finally {
    paBuscando = false;
    if(btn){ btn.disabled = false; btn.textContent = textoOriginal; }
    paRender();
  }
}

// ---------- Eventos da área do Agent ----------
$('painel-impressoras').addEventListener('click', (e) => {
  const b = e.target.closest('[data-pa-acao]');
  if(!b || b.disabled) return;
  const acao = b.dataset.paAcao;
  const id = b.dataset.paEstacao || null;
  if(acao === 'conectar') paAbrirPareamento(null);
  else if(acao === 'reconectar') paAbrirPareamento(id);
  else if(acao === 'atualizar'){ paMsg(''); paCarregar(); }
  else if(acao === 'buscar') paBuscar('erp', id);
  else if(acao === 'renomear') paAbrirRenomear(id);
  else if(acao === 'desvincular') paDesvincular(id);
  else if(acao === 'cancelar-pendente') paCancelarPendente(b.dataset.paPareamento);
});
$('btn-pa-copiar').addEventListener('click', paCopiarCodigo);
$('btn-pa-cancelar-codigo').addEventListener('click', paCancelarCodigo);
$('btn-pa-fechar').addEventListener('click', () => paFecharModal(true));
$('btn-pa-novo').addEventListener('click', () => { const alvo = paModal && paModal.estacaoId; paAbrirPareamento(alvo || null); });
$('btn-pa-renomear-cancelar').addEventListener('click', () => { $('modal-pa-renomear').classList.add('hidden'); paRenomearId = null; });
$('btn-pa-renomear-salvar').addEventListener('click', paSalvarRenomear);
$('pa-renomear-nome').addEventListener('keydown', (e) => { if(e.key === 'Enter'){ e.preventDefault(); paSalvarRenomear(); } });
