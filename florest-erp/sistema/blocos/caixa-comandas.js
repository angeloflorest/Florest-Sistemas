// =====================================================================
// COMANDAS DO PDV + CONTAS A RECEBER  (Migration 031)
// ---------------------------------------------------------------------
// Tudo que é dado vem das RPCs da Migration 031 — o banco é a autoridade (estoque, total, vencimento, baixa):
//   pdv_comandas_listar · pdv_comanda_abrir · pdv_comanda_obter · pdv_comanda_item_adicionar ·
//   pdv_comanda_item_cancelar · pdv_comanda_cancelar · pdv_comanda_finalizar ·
//   contas_receber_resumo · contas_receber_listar · contas_receber_receber · contas_receber_cancelar
// O frontend NUNCA mexe em estoque, NUNCA chama registrar_venda/registrar_venda_mista e NUNCA grava em tabela.
// Não usa nada do Módulo Bar (bar_mesas/bar_comandas/bar_pedidos/bar_pagamentos). Depois de abrir, lançar, cancelar,
// finalizar ou receber, a tela é SEMPRE recarregada pelas RPCs (nada de confiar no estado local).
// =====================================================================

// ----- utilitários compartilhados (comandas + contas a receber) -----
function msgBox(id, texto, tipo){
  const el = $(id);
  if(!el) return;
  el.innerHTML = texto ? `<div class="msg ${tipo === 'success' ? 'success' : 'error'}">${escapeHtml(texto)}</div>` : '';
}

// Chave de idempotência: uma por TENTATIVA lógica (comanda / seleção de títulos). Nunca derivada de dado do usuário.
function novaChaveUuid(){
  try {
    if(window.crypto && typeof window.crypto.randomUUID === 'function') return window.crypto.randomUUID();
    const b = new Uint8Array(16); window.crypto.getRandomValues(b);
    b[6] = (b[6] & 0x0f) | 0x40; b[8] = (b[8] & 0x3f) | 0x80;
    const h = Array.from(b, x => x.toString(16).padStart(2, '0')).join('');
    return `${h.slice(0,8)}-${h.slice(8,12)}-${h.slice(12,16)}-${h.slice(16,20)}-${h.slice(20)}`;
  } catch(e){
    return 'k-' + Date.now().toString(36) + '-' + Math.random().toString(36).slice(2, 12) + Math.random().toString(36).slice(2, 12);
  }
}

const centavos = (n) => Math.round((Number(n) || 0) * 100);
const reaisDeCentavos = (c) => Math.round(c) / 100;                 // 68450 -> 684.5 (número JSON com até 2 casas)
const brlCent = (c) => formatarReais(reaisDeCentavos(c));
const brl = (n) => formatarReais(Number(n) || 0);
const pad2 = (n) => String(n).padStart(2, '0');
function semAcentoMin(s){ return String(s || '').normalize('NFD').replace(/[̀-ͯ]/g, '').toLowerCase(); }
function dataBR(s){                                                   // 'YYYY-MM-DD' -> 'DD/MM/AAAA' (sem fuso)
  const m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(s || ''));
  return m ? `${m[3]}/${m[2]}/${m[1]}` : '—';
}

// Erro de RPC -> mensagem curta em português para o operador. O erro técnico completo vai para o console.
function msgErroRpc(err, padrao){
  console.error('[Comandas/Contas a Receber] erro de RPC:', err);
  const m = String((err && (err.message || err.msg)) || '');
  const code = err && err.code;
  if(code === 'CX001' || code === 'CX002' || code === 'CX003') return m;   // Controle de caixa: texto já vem pronto do banco
  const rede = !code && (err instanceof TypeError || /failed to fetch|networkerror|load failed|network request failed|timeout|timed out|fetch/i.test(m));
  if(rede) return 'Sem conexão com o servidor. Verifique a internet e tente de novo.';
  if(typeof pdxRpcInexistente === 'function' && pdxRpcInexistente(err)) return 'Esta função ainda não está disponível no sistema. Avise o suporte.';
  if(/permission denied|JWT|not authenticated|row-level security/i.test(m) || code === '42501' && /permission denied/i.test(m)) return 'Você não tem permissão para esta ação.';
  let r;
  if((r = /Estoque insuficiente para "(.+)": dispon[ií]vel ([-\d.,]+), solicitado ([-\d.,]+)/i.exec(m))){
    return `Estoque insuficiente para "${r[1]}": disponível ${formatarQuantidade(Number(r[2]))}.`;
  }
  if(/Estoque insuficiente/i.test(m)) return 'Estoque insuficiente.';
  if(/j[aá] est[aá] aberta para outro cliente/i.test(m)) return 'Comanda já está aberta. Atualize a tela e tente novamente.';
  if(/n[aã]o est[aá] aberta|j[aá] foi finalizada|foi cancelada|j[aá] foi finalizada ou cancelada/i.test(m)) return 'Esta comanda foi atualizada por outro usuário. Atualize a tela.';
  if(/n[aã]o est[aá] mais em aberto|j[aá] foi pago/i.test(m)) return 'Este título já foi recebido (ou cancelado). Atualize a tela e tente novamente.';
  if(/n[aã]o foi encontrado nesta empresa|Atualize a lista/i.test(m)) return 'Atualize a tela e tente novamente.';
  if(/soma dos pagamentos/i.test(m)) return 'O valor mudou. Atualize a tela e tente novamente.';
  if(/Selecione ao menos um t[ií]tulo/i.test(m)) return 'Selecione ao menos um título.';
  if(/Informe o cliente/i.test(m)) return 'Selecione um cliente.';
  // exceções de regra de negócio da própria migration (P0001 / 42501 com texto em português) podem ser mostradas
  if((code === 'P0001' || code === '42501') && m && m.length < 220 && !/\bpublic\.|\bprivate\.|SQLSTATE|violates|syntax|relation|constraint/i.test(m)) return m;
  return padrao || 'Não foi possível concluir. Atualize a tela e tente novamente.';
}

// =====================================================================
// CONTROLE DE CAIXA (Migration 032) — Caixa PDV e Caixa do Bar, independentes
// =====================================================================
// Duas sessões de caixa por empresa, uma de cada tipo (PDV e BAR), que nunca se misturam. A FONTE DA
// VERDADE É O BANCO: o frontend só consulta (caixa_atual), abre (caixa_abrir), fecha (caixa_fechar) e
// lê relatórios (caixa_listar/caixa_detalhe). Os totais por forma de pagamento vêm sempre calculados
// no banco a partir dos movimentos vinculados ao caixa — nada é digitado nem somado aqui.
//   • PDV: sem Caixa PDV aberto não há venda (balcão, comanda paga ou Nota a Prazo). O PDV avisa na
//     tela, mas quem realmente barra é o banco (registrar_venda_mista / pdv_comanda_finalizar).
//   • Bar: abrir mesa, lançar e enviar pedidos NÃO exigem caixa; só RECEBER pagamento exige o Caixa do
//     Bar aberto (bar_comanda_pagar_valor). A tela "Caixa" fica no próprio Módulo Bar (aba ao lado de
//     Mesas), sem novo item no menu lateral.
// Se o banco ainda não tem a Migration 032, o PDV continua funcionando como antes (a faixa avisa).
const CX_TIPOS = {
  PDV: { nome: 'Caixa PDV', painel: 'pdv-caixa-painel' },
  BAR: { nome: 'Caixa do Bar', painel: 'bar-caixa-painel' },
};
const CX_MSG_PDV_FECHADO = 'Não existe Caixa PDV aberto. Abra o caixa para continuar.';
const CX_MSG_BAR_FECHADO = 'O Caixa do Bar está fechado. Abra o caixa para receber este pagamento.';
const CX_ROTULO_FORMA = { 'Pix': 'PIX' };
const CX_PERMISSOES_BAR = ['bar_caixa'];   // proprietário ou funcionário com permissão de caixa
const cxEstado = { PDV: null, BAR: null };   // última resposta de caixa_atual(tipo); null = ainda não consultado
const cxSeq = { PDV: 0, BAR: 0 };            // descarta resposta de consulta antiga que chega depois de uma mais nova
let cxOcupado = false;                       // trava de abrir/fechar-preparar
let cxFechando = false;                      // trava do botão CONFIRMAR FECHAMENTO
let cxFecharTipo = null;
let cxFecharCaixaId = null;

const cxRotuloForma = (f) => CX_ROTULO_FORMA[f] || f;
function cxDataHora(iso){
  if(!iso) return '—';
  const d = new Date(iso);
  return isNaN(d) ? '—' : d.toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', year: 'numeric', hour: '2-digit', minute: '2-digit' });
}
function cxHora(iso){
  const d = new Date(iso);
  return isNaN(d) ? '—' : d.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit' });
}
// "1.234,50" / "1234,5" / "1234.50" / "" (vazio = 0) -> número com 2 casas; inválido -> null
function cxParseValor(txt){
  let s = String(txt == null ? '' : txt).replace(/R\$/gi, '').replace(/\s/g, '');
  if(s === '') return 0;
  if(s.includes(',')) s = s.replace(/\./g, '').replace(',', '.');
  if(!/^\d+(\.\d{1,2})?$/.test(s)) return null;
  const n = Number(s);
  if(!isFinite(n) || n < 0 || n > 99999999999.99) return null;
  return Math.round(n * 100) / 100;
}
function cxMsgErro(err, padrao){
  const code = err && err.code;
  const m = String((err && err.message) || '');
  if(code === 'CX001' || code === 'CX002' || code === 'CX003') return m;   // mensagens do próprio banco, já no texto pedido
  if(typeof pdxRpcInexistente === 'function' && pdxRpcInexistente(err)) return 'O controle de caixa ainda não foi ativado no banco (falta executar a Migration 032).';
  return msgErroRpc(err, padrao || 'Não foi possível concluir a operação do caixa. Tente novamente.');
}
function cxMsg(tipo, texto, tipoMsg){ msgBox('cx-msg-' + tipo, texto, tipoMsg); }

function cxBarCaixaPermitido(caixa, empresaId){
  return !!(caixa && empresaId && caixa.empresa_id === empresaId && acesso.userId && acesso.ativo &&
    (acesso.papel === 'proprietario' ||
      (podeAcessarBar('bar_caixa') && caixa.aberto_por === acesso.userId)));
}
async function cxValidarCaixa(caixa){
  if(caixa && caixa.tipo_caixa === 'BAR' && !cxBarCaixaPermitido(caixa, await obterEmpresaId())){
    throw new Error('Você só pode acessar caixas do Bar abertos por você na sua empresa.');
  }
}

// ---- estado ----
async function cxCarregar(tipo){
  const sq = ++cxSeq[tipo];
  let resp;
  try {
    if(tipo === 'BAR' && !cxBarPodeVer()) throw new Error('Você não tem permissão para acessar o caixa do Bar.');
    resp = await supabase.rpc('caixa_atual', { p_tipo: tipo });
    if(!resp.error) await cxValidarCaixa(resp.data && resp.data.caixa);
  }
  catch(e){ resp = { data: null, error: e }; }
  if(sq !== cxSeq[tipo]) return cxEstado[tipo];              // chegou depois de uma consulta mais nova
  const { data, error } = resp;
  if(error){
    // aberto:null = não sei (sem Migration 032, sem rede, sem permissão): a tela NÃO barra nada sozinha; o banco decide.
    cxEstado[tipo] = { aberto: null, erro: cxMsgErro(error), indisponivel: !!(typeof pdxRpcInexistente === 'function' && pdxRpcInexistente(error)) };
    return cxEstado[tipo];
  }
  cxEstado[tipo] = {
    aberto: !!(data && data.aberto),
    caixa: (data && data.caixa) || null,
    resumo: (data && data.resumo) || null,
    pode_operar: !!(data && data.pode_operar),
    bloqueado_por_outro: tipo === 'BAR' && !!(data && data.bloqueado_por_outro),
  };
  return cxEstado[tipo];
}
const cxFechadoCerto = (tipo) => !!cxEstado[tipo] && cxEstado[tipo].aberto === false &&
  !(tipo === 'BAR' && cxEstado[tipo].bloqueado_por_outro);

function cxAposMudanca(tipo){
  cxRenderPainel(tipo);
  if(tipo === 'PDV') cxPdvUI(); else cxBarChipRender();
}

// ---- HTML dos painéis ----
function cxHtmlResumo(r){
  const formas = (r && r.por_forma) || [];
  const linhas = formas.map(f => `<tr><td>${escapeHtml(cxRotuloForma(f.forma))}</td><td class="cx-num">${Number(f.qtd) || 0}</td><td class="cx-num">${brl(f.total)}</td></tr>`).join('');
  const extras = [];
  const par = (o) => ({ qtd: Number(o && o.qtd) || 0, total: Number(o && o.total) || 0 });
  const prazo = par(r.a_prazo), canc = par(r.canceladas), est = par(r.estornos);
  const recebimentos = par(r.recebimentos_titulos);
  if(r.recebimentos_titulos){
    extras.push(`<tr class="cx-extra"><td>Vendas/pagamentos recebidos no ato</td><td></td><td class="cx-num">${brl(r.vendas_recebidas)}</td></tr>`);
    extras.push(`<tr class="cx-extra"><td>Recebimentos de Notas a Prazo (incluídos no total)</td><td class="cx-num">${recebimentos.qtd}</td><td class="cx-num">${brl(recebimentos.total)}</td></tr>`);
  }
  if(prazo.qtd > 0) extras.push(`<tr class="cx-extra"><td>Vendas a prazo (valor a receber, fora do total)</td><td class="cx-num">${prazo.qtd}</td><td class="cx-num">${brl(prazo.total)}</td></tr>`);
  if(r.tipo_caixa === 'PDV' && canc.qtd > 0) extras.push(`<tr class="cx-extra"><td>Vendas canceladas (fora do total)</td><td class="cx-num">${canc.qtd}</td><td class="cx-num">${brl(canc.total)}</td></tr>`);
  if(r.tipo_caixa === 'BAR' && est.qtd > 0) extras.push(`<tr class="cx-extra"><td>Pagamentos estornados (fora do total)</td><td class="cx-num">${est.qtd}</td><td class="cx-num">${brl(est.total)}</td></tr>`);
  const rotuloOper = r.tipo_caixa === 'PDV' ? 'vendas' : 'recebimentos';
  if(r.saidas_contas_pagar){
    const saidas = r.saidas_contas_pagar;
    extras.push(`<tr class="cx-extra"><td>Saídas — Contas a Pagar</td><td class="cx-num">${Number(saidas.qtd)||0}</td><td class="cx-num">− ${brl(saidas.total)}</td></tr>`);
    (saidas.por_forma || []).forEach(f => extras.push(`<tr class="cx-extra"><td>Saída em ${escapeHtml(f.forma)}</td><td class="cx-num">${Number(f.qtd)||0}</td><td class="cx-num">− ${brl(f.total)}</td></tr>`));
    extras.push(`<tr class="cx-extra"><td>Entradas menos despesas pagas (todas as formas)</td><td></td><td class="cx-num">${brl(r.saldo_apos_despesas)}</td></tr>`);
  }
  return `<table class="cx-tabela">
    <thead><tr><th>Forma de pagamento</th><th class="cx-num">Lanç.</th><th class="cx-num">Valor</th></tr></thead>
    <tbody>${linhas}${extras.join('')}</tbody>
    <tfoot><tr><td>Total recebido <small style="font-weight:600;">(${Number(r.qtd_operacoes) || 0} ${rotuloOper})</small></td><td></td><td class="cx-num">${brl(r.total_recebido)}</td></tr></tfoot>
  </table>`;
}

function cxHtmlAberto(tipo, est){
  const c = est.caixa, r = est.resumo;
  return `<div class="cx-painel">
    <div class="cx-topo"><span class="cx-badge cx-badge-aberto">CAIXA ABERTO</span><span class="cx-sub">${escapeHtml(CX_TIPOS[tipo].nome)} nº ${Number(c.numero)}</span></div>
    <div class="cx-info">
      <div><small>Operador</small><b>${escapeHtml(c.aberto_por_nome || '—')}</b></div>
      <div><small>Aberto em</small><b>${escapeHtml(cxDataHora(c.aberto_em))}</b></div>
      <div><small>Valor inicial</small><b>${brl(c.valor_inicial)}</b></div>
    </div>
    ${cxHtmlResumo(r)}
    <div class="cx-saldo-dinheiro">Dinheiro esperado no caixa <b>${brl(r.saldo_dinheiro_esperado)}</b> (valor inicial + entradas em dinheiro − saídas em dinheiro)</div>
    <div class="cx-msg" id="cx-msg-${tipo}"></div>
    <div class="cx-acoes">
      <button type="button" class="btn-secondary" data-cx-acao="atualizar" data-cx-tipo="${tipo}">Atualizar</button>
      ${est.pode_operar ? `<button type="button" class="btn-perigo" data-cx-acao="fechar" data-cx-tipo="${tipo}">FECHAR CAIXA</button>` : ''}
    </div>
    <div class="cx-hist" id="cx-hist-${tipo}"></div>
  </div>`;
}

function cxHtmlFechado(tipo, est){
  const dica = tipo === 'PDV'
    ? 'Abra o caixa para começar a vender no PDV.'
    : 'Abra o caixa para receber os pagamentos das mesas. Os garçons continuam lançando pedidos normalmente com o caixa fechado.';
  const abrir = est.pode_operar
    ? `<p class="cx-texto">${escapeHtml(dica)}</p>
       <div class="field cx-campo-valor">
         <label for="cx-valor-ini-${tipo}">Valor inicial (troco), R$</label>
         <input type="text" inputmode="decimal" id="cx-valor-ini-${tipo}" value="0,00" maxlength="16" autocomplete="off">
       </div>
       <button type="button" class="btn-accent" data-cx-acao="abrir" data-cx-tipo="${tipo}">ABRIR CAIXA</button>`
    : `<p class="cx-texto">${est.bloqueado_por_outro ? 'O caixa aberto pertence a outro operador. Você pode receber pagamentos das mesas, mas somente o responsável ou o proprietário pode consultar os valores e fechar o caixa.' : 'Você não tem permissão para abrir este caixa.'}</p>`;
  return `<div class="cx-painel">
    <div class="cx-topo"><span class="cx-badge ${est.bloqueado_por_outro ? 'cx-badge-aberto' : 'cx-badge-fechado'}">${est.bloqueado_por_outro ? 'CAIXA EM USO' : 'CAIXA FECHADO'}</span><span class="cx-sub">${escapeHtml(CX_TIPOS[tipo].nome)}</span></div>
    ${abrir}
    <div class="cx-msg" id="cx-msg-${tipo}"></div>
    <div class="cx-hist" id="cx-hist-${tipo}"></div>
  </div>`;
}

function cxRenderPainel(tipo){
  const el = $(CX_TIPOS[tipo].painel);
  if(!el) return;
  const est = cxEstado[tipo];
  if(!est){ el.innerHTML = '<p class="cx-vazio">Carregando o caixa...</p>'; return; }
  if(est.aberto === null){
    el.innerHTML = `<div class="msg error">${escapeHtml(est.erro || 'Não foi possível consultar o caixa.')}</div>
      <div class="cx-acoes"><button type="button" class="btn-secondary" data-cx-acao="atualizar" data-cx-tipo="${tipo}">Tentar de novo</button></div>`;
    return;
  }
  el.innerHTML = est.aberto ? cxHtmlAberto(tipo, est) : cxHtmlFechado(tipo, est);
  cxCarregarHist(tipo);
}

// Últimos fechamentos (até 5) — só leitura; some em silêncio se o usuário não puder listar.
async function cxCarregarHist(tipo){
  const sq = cxSeq[tipo];
  let resp;
  try { resp = await supabase.rpc('caixa_listar', { p_tipo: tipo, p_limite: 8 }); } catch(e){ return; }
  const el = $('cx-hist-' + tipo);
  if(!el || resp.error || !resp.data) return;
  let empresaId;
  try { if(tipo === 'BAR') empresaId = await obterEmpresaId(); } catch(e){ return; }
  if(sq !== cxSeq[tipo]) return;
  const fechados = (resp.data.itens || []).filter(i => i.caixa && i.caixa.status === 'fechado' &&
    (tipo !== 'BAR' || cxBarCaixaPermitido(i.caixa, empresaId))).slice(0, 5);
  if(!fechados.length){ el.innerHTML = ''; return; }
  el.innerHTML = `<h4 class="cx-hist-titulo">Últimos fechamentos</h4>
    <table class="cx-tabela"><thead><tr><th>Caixa</th><th>Fechado em</th><th>Operador</th><th class="cx-num">Total</th><th></th></tr></thead><tbody>` +
    fechados.map(i => `<tr><td>nº ${Number(i.caixa.numero)}</td><td>${escapeHtml(cxDataHora(i.caixa.fechado_em))}</td><td>${escapeHtml(i.caixa.fechado_por_nome || '—')}</td><td class="cx-num">${brl(i.resumo.total_recebido)}</td><td class="cx-num"><button type="button" class="link-btn" data-cx-acao="detalhe" data-cx-id="${escapeHtml(i.caixa.id)}">Detalhes</button></td></tr>`).join('') +
    '</tbody></table>';
}

// ---- abrir ----
async function cxAbrir(tipo){
  if(cxOcupado) return;
  if(tipo === 'BAR' && !cxBarPodeVer()) return;
  const campo = $('cx-valor-ini-' + tipo);
  const valor = cxParseValor(campo ? campo.value : '0');
  if(valor === null){ cxMsg(tipo, 'Informe um valor inicial válido (zero ou maior).'); if(campo) campo.focus(); return; }
  cxOcupado = true;
  document.querySelectorAll(`[data-cx-acao="abrir"][data-cx-tipo="${tipo}"]`).forEach(b => { b.disabled = true; });
  try {
    const { data, error } = await supabase.rpc('caixa_abrir', { p_tipo: tipo, p_valor_inicial: valor });
    if(error){
      if(error.code === 'CX002'){                      // alguém abriu antes: mostra o caixa que já está aberto
        await cxCarregar(tipo); cxAposMudanca(tipo); cxMsg(tipo, error.message, 'error');
      } else {
        cxMsg(tipo, cxMsgErro(error));
        document.querySelectorAll(`[data-cx-acao="abrir"][data-cx-tipo="${tipo}"]`).forEach(b => { b.disabled = false; });
      }
      return;
    }
    await cxValidarCaixa(data.caixa);
    cxEstado[tipo] = { aberto: true, caixa: data.caixa, resumo: data.resumo, pode_operar: true };
    cxAposMudanca(tipo);
    cxMsg(tipo, `${CX_TIPOS[tipo].nome} aberto.`, 'success');
    if(tipo === 'PDV') cxPdvFecharModal();            // abriu: volta direto para a venda
  } catch(e){
    cxMsg(tipo, cxMsgErro(e));
    document.querySelectorAll(`[data-cx-acao="abrir"][data-cx-tipo="${tipo}"]`).forEach(b => { b.disabled = false; });
  } finally {
    cxOcupado = false;
  }
}

// ---- fechar (resumo + CANCELAR / CONFIRMAR FECHAMENTO) ----
function cxHtmlConfirmacao(tipo, est){
  const c = est.caixa;
  return `<div class="cx-info">
      <div><small>Operador</small><b>${escapeHtml(c.aberto_por_nome || '—')}</b></div>
      <div><small>Aberto em</small><b>${escapeHtml(cxDataHora(c.aberto_em))}</b></div>
      <div><small>Valor inicial</small><b>${brl(c.valor_inicial)}</b></div>
    </div>
    ${cxHtmlResumo(est.resumo)}
    <div class="cx-saldo-dinheiro">Dinheiro esperado no caixa <b>${brl(est.resumo.saldo_dinheiro_esperado)}</b></div>
    <p class="cx-confirma-aviso">Confirma o fechamento do ${escapeHtml(CX_TIPOS[tipo].nome)}? Depois de fechado, ele não recebe mais ${tipo === 'PDV' ? 'vendas' : 'pagamentos'} e não pode ser reaberto.</p>`;
}

async function cxFecharFluxo(tipo){
  if(cxOcupado) return;
  cxOcupado = true;
  try {
    const est = await cxCarregar(tipo);                // sempre com os números de agora
    if(!est || est.aberto !== true){
      cxAposMudanca(tipo);
      cxMsg(tipo, est && est.bloqueado_por_outro ? 'Somente o responsável ou o proprietário pode fechar este caixa.' : (est && est.aberto === false ? 'Este caixa já está fechado.' : ((est && est.erro) || 'Não foi possível consultar o caixa.')));
      return;
    }
    if(tipo === 'BAR' && !est.pode_operar){ cxMsg(tipo, 'Você não tem permissão para fechar este caixa.'); return; }
    cxFecharTipo = tipo; cxFecharCaixaId = est.caixa.id;
    $('cx-fechar-titulo').textContent = 'Fechar ' + CX_TIPOS[tipo].nome;
    $('cx-fechar-corpo').innerHTML = cxHtmlConfirmacao(tipo, est);
    $('cx-fechar-msg').innerHTML = '';
    $('btn-cx-fechar-cancelar').classList.remove('hidden'); $('btn-cx-fechar-cancelar').disabled = false;
    $('btn-cx-fechar-confirmar').classList.remove('hidden'); $('btn-cx-fechar-confirmar').disabled = false;
    $('btn-cx-fechar-ok').classList.add('hidden');
    $('modal-caixa-fechar').classList.remove('hidden');
    $('btn-cx-fechar-cancelar').focus();
  } finally {
    cxOcupado = false;
  }
}

function cxFecharModalFechamento(){
  if(cxFechando) return;
  $('modal-caixa-fechar').classList.add('hidden');
  cxFecharCaixaId = null;
}

function cxFechamentoConcluido(tipo, data){
  $('cx-fechar-titulo').textContent = CX_TIPOS[tipo].nome + ' fechado';
  const c = data && data.caixa;
  $('cx-fechar-corpo').innerHTML = `<div class="msg success">${escapeHtml(CX_TIPOS[tipo].nome)} fechado${c ? ` por ${escapeHtml(c.fechado_por_nome || '—')} em ${escapeHtml(cxDataHora(c.fechado_em))}` : ''}.</div>
    ${data && data.resumo ? cxHtmlResumo(data.resumo) : ''}`;
  $('cx-fechar-msg').innerHTML = '';
  $('btn-cx-fechar-cancelar').classList.add('hidden');
  $('btn-cx-fechar-confirmar').classList.add('hidden');
  $('btn-cx-fechar-ok').classList.remove('hidden');
  $('btn-cx-fechar-ok').focus();
}

async function cxConfirmarFechamento(){
  if(cxFechando || !cxFecharCaixaId) return;
  const tipo = cxFecharTipo, id = cxFecharCaixaId;
  if(tipo === 'BAR'){
    const est = cxEstado.BAR;
    if(!est || !est.pode_operar || !est.caixa || est.caixa.id !== id){
      msgBox('cx-fechar-msg', 'Você não tem permissão para fechar este caixa.', 'error'); return;
    }
    try { await cxValidarCaixa(est.caixa); }
    catch(e){ msgBox('cx-fechar-msg', e.message, 'error'); return; }
    if(cxFechando || cxFecharCaixaId !== id) return;
  }
  const pode = !(cxEstado[tipo] && cxEstado[tipo].pode_operar === false);
  cxFechando = true;
  const btn = $('btn-cx-fechar-confirmar');
  btn.disabled = true; $('btn-cx-fechar-cancelar').disabled = true; btn.textContent = 'Fechando...';
  try {
    const { data, error } = await supabase.rpc('caixa_fechar', { p_caixa_id: id });
    if(error){
      if(error.code === 'CX003'){                      // já tinha sido fechado (outro operador / clique anterior)
        await cxCarregar(tipo); cxAposMudanca(tipo);
        msgBox('cx-fechar-msg', error.message, 'error');
        btn.classList.add('hidden'); $('btn-cx-fechar-cancelar').classList.add('hidden');
        $('btn-cx-fechar-ok').classList.remove('hidden');
      } else {
        msgBox('cx-fechar-msg', cxMsgErro(error), 'error');
        btn.disabled = false; $('btn-cx-fechar-cancelar').disabled = false;
      }
      return;
    }
    cxEstado[tipo] = { aberto: false, caixa: null, resumo: null, pode_operar: pode };
    cxAposMudanca(tipo);
    cxFechamentoConcluido(tipo, data);
    cxFecharCaixaId = null;
  } catch(e){
    // resposta desconhecida (queda de rede): confere no banco antes de deixar tentar de novo
    await cxCarregar(tipo);
    if(cxFechadoCerto(tipo)){ cxAposMudanca(tipo); cxFechamentoConcluido(tipo, null); cxFecharCaixaId = null; }
    else {
      msgBox('cx-fechar-msg', 'Não foi possível confirmar o fechamento (falha de conexão). Confira o caixa e tente de novo.', 'error');
      btn.disabled = false; $('btn-cx-fechar-cancelar').disabled = false;
    }
  } finally {
    cxFechando = false;
    btn.textContent = 'CONFIRMAR FECHAMENTO';
  }
}

// ---- detalhe de um caixa (relatório / histórico) ----
async function cxAbrirDetalhe(id){
  if(!id) return;
  $('cx-det-titulo').textContent = 'Detalhe do caixa';
  $('cx-det-corpo').innerHTML = '<p class="cx-vazio">Carregando...</p>';
  $('modal-caixa-detalhe').classList.remove('hidden');
  let resp;
  try { resp = await supabase.rpc('caixa_detalhe', { p_caixa_id: id }); } catch(e){ resp = { data: null, error: e }; }
  if(resp.error || !resp.data){
    $('cx-det-corpo').innerHTML = `<div class="msg error">${escapeHtml(cxMsgErro(resp.error || {}, 'Não foi possível carregar o caixa.'))}</div>`;
    return;
  }
  const { caixa: c, resumo: r, resumo_fechamento: snap, movimentos } = resp.data;
  try { await cxValidarCaixa(c); }
  catch(e){ $('cx-det-corpo').innerHTML = `<div class="msg error">${escapeHtml(e.message)}</div>`; return; }
  const tipo = c.tipo_caixa;
  $('cx-det-titulo').textContent = `${CX_TIPOS[tipo] ? CX_TIPOS[tipo].nome : 'Caixa'} nº ${Number(c.numero)} — ${c.status === 'aberto' ? 'aberto' : 'fechado'}`;
  const dif = snap && Math.abs(Number(snap.total_recebido) - Number(r.total_recebido)) > 0.004;
  const mov = (movimentos || []).map(m => {
    if(m.tipo === 'venda'){
      const aPrazo = m.forma_pagamento === 'Nota a Prazo';
      const formas = aPrazo ? `Nota a Prazo · Recebido: ${brl(m.valor_recebido || 0)}` : (m.pagamentos || []).map(p => `${escapeHtml(cxRotuloForma(p.forma))} ${brl(p.valor)}`).join(' · ') || escapeHtml(m.forma_pagamento || '—');
      const cliente = aPrazo && m.cliente ? `<br>Cliente: ${escapeHtml(m.cliente)}` : '';
      return `<tr><td>Venda nº ${escapeHtml(m.numero)}${cliente}${m.cancelada ? ' <span class="cx-tag-cancel">CANCELADA</span>' : ''}</td><td>${escapeHtml(cxDataHora(m.em))}</td><td>${formas}</td><td class="cx-num">${brl(m.total)}</td></tr>`;
    }
    const formas = (m.formas || []).map(p => `${escapeHtml(cxRotuloForma(p.forma))} ${brl(p.valor)}`).join(' · ');
    return `<tr><td>Mesa ${m.mesa != null ? escapeHtml(m.mesa) : '—'}${m.estornado ? ' <span class="cx-tag-cancel">ESTORNADO</span>' : ''}</td><td>${escapeHtml(cxDataHora(m.em))}</td><td>${formas}</td><td class="cx-num">${brl(m.total)}</td></tr>`;
  }).join('');
  const recebimentosCaixa = (resp.data.recebimentos_titulos || []).map(r => {
    const titulos = (r.titulos || []).map(t => `Venda nº ${escapeHtml(t.numero_venda)} · Título ${escapeHtml(t.titulo_id)} · ${brl(t.valor)}`).join('<br>');
    const formas = (r.formas || []).map(f => `${escapeHtml(f.forma)} ${brl(f.valor)}`).join(' · ');
    return `<tr><td><b>RECEBIMENTO NOTA A PRAZO</b><br>${titulos}<br>Cliente: ${escapeHtml(r.cliente || '—')}<br>Usuário: ${escapeHtml(r.usuario || '—')}</td><td>${escapeHtml(cxDataHora(r.em))}</td><td>${formas}</td><td class="cx-num">${brl(r.total)}</td></tr>`;
  }).join('');
  $('cx-det-corpo').innerHTML = `
    <div class="cx-info">
      <div><small>Aberto por</small><b>${escapeHtml(c.aberto_por_nome || '—')}</b><small>${escapeHtml(cxDataHora(c.aberto_em))}</small></div>
      <div><small>Fechado por</small><b>${escapeHtml(c.fechado_por_nome || '—')}</b><small>${escapeHtml(c.fechado_em ? cxDataHora(c.fechado_em) : 'ainda aberto')}</small></div>
      <div><small>Valor inicial</small><b>${brl(c.valor_inicial)}</b></div>
    </div>
    ${cxHtmlResumo(r)}
    <div class="cx-saldo-dinheiro">Dinheiro esperado no caixa <b>${brl(r.saldo_dinheiro_esperado)}</b></div>
    ${dif ? `<div class="cx-comp-aviso">Total no fechamento: <b>${brl(snap.total_recebido)}</b>. Os valores acima já refletem estornos/cancelamentos feitos depois.</div>` : ''}
    <h4 class="cx-hist-titulo">${tipo === 'PDV' ? 'Vendas deste caixa' : 'Recebimentos deste caixa'}</h4>
    ${mov || recebimentosCaixa ? `<div class="cx-det-mov"><table class="cx-tabela"><tbody>${mov}${recebimentosCaixa}</tbody></table></div>` : '<p class="cx-vazio">Nenhuma entrada neste caixa.</p>'}
    ${resp.data.pagamentos_despesas && resp.data.pagamentos_despesas.length ? `<h4>Saídas — Contas a Pagar</h4><div class="cx-det-mov"><table class="cx-tabela"><tbody>${resp.data.pagamentos_despesas.map(d => `<tr><td><b>PAGAMENTO DE DESPESA</b><br>${escapeHtml(d.descricao)}<br>Conta: ${escapeHtml(d.despesa_id)}<br>Usuário: ${escapeHtml(d.usuario)}</td><td>${escapeHtml(cxDataHora(d.em))}</td><td>${(d.formas||[]).map(f=>escapeHtml(f.forma)+' '+brl(f.valor)).join(' · ')}</td><td class="cx-num">− ${brl(d.total)}</td></tr>`).join('')}</tbody></table></div>` : ''}`;
}

// ---- cliques (um único ouvinte para todos os painéis/relatórios) ----
document.addEventListener('click', (e) => {
  const b = e.target.closest('[data-cx-acao]');
  if(b){
    const tipo = b.dataset.cxTipo;
    const acao = b.dataset.cxAcao;
    if(acao === 'abrir') cxAbrir(tipo);
    else if(acao === 'fechar') cxFecharFluxo(tipo);
    else if(acao === 'atualizar') cxCarregar(tipo).then(() => cxAposMudanca(tipo));
    else if(acao === 'detalhe') cxAbrirDetalhe(b.dataset.cxId);
    return;
  }
  const d = e.target.closest('[data-cx-detalhe]');
  if(d) cxAbrirDetalhe(d.dataset.cxDetalhe);
});
document.addEventListener('keydown', (e) => {
  if(e.key === 'Enter' && e.target && /^cx-valor-ini-(PDV|BAR)$/.test(e.target.id || '')){
    e.preventDefault(); cxAbrir(e.target.id.slice(-3));
  } else if(e.key === 'Escape'){
    if(!$('modal-caixa-detalhe').classList.contains('hidden')){ $('modal-caixa-detalhe').classList.add('hidden'); e.stopPropagation(); }
    else if(!$('modal-caixa-fechar').classList.contains('hidden')){ cxFecharModalFechamento(); e.stopPropagation(); }
    else if(!$('modal-caixa-pdv').classList.contains('hidden')){ cxPdvFecharModal(); e.stopPropagation(); }
  }
});
$('btn-cx-fechar-cancelar').addEventListener('click', cxFecharModalFechamento);
$('btn-cx-fechar-confirmar').addEventListener('click', cxConfirmarFechamento);
$('btn-cx-fechar-ok').addEventListener('click', () => { $('modal-caixa-fechar').classList.add('hidden'); if(!$('view-pdv').classList.contains('hidden') && $('modal-caixa-pdv').classList.contains('hidden')) focarCampoPdv(); });
$('btn-cx-det-fechar').addEventListener('click', () => $('modal-caixa-detalhe').classList.add('hidden'));

// ---- PDV: faixa, cabeçalho, modal ----
function cxPdvUI(){
  const est = cxEstado.PDV;
  const st = $('pdx-caixa-status');
  const faixa = $('pdx-caixa-faixa');
  const btnAbrir = $('btn-pdx-caixa-abrir');
  const btnGer = $('btn-pdx-caixa-gerenciar');
  st.classList.remove('cx-st-aberto', 'cx-st-fechado');
  faixa.classList.remove('cx-faixa-aberto', 'cx-faixa-fechado', 'cx-faixa-neutro');
  if(!est){ st.textContent = '—'; faixa.classList.add('hidden'); return; }
  faixa.classList.remove('hidden');
  if(est.aberto === true){
    const c = est.caixa;
    st.textContent = 'ABERTO'; st.classList.add('cx-st-aberto');
    faixa.classList.add('cx-faixa-aberto');
    $('pdx-caixa-faixa-badge').textContent = 'CAIXA ABERTO';
    $('pdx-caixa-faixa-txt').textContent = `Operador: ${c.aberto_por_nome || '—'} · aberto às ${cxHora(c.aberto_em)} · valor inicial ${brl(c.valor_inicial)}`;
    btnAbrir.classList.add('hidden'); btnGer.classList.remove('hidden');
    // se a venda tinha sido barrada por "caixa fechado" e o caixa foi aberto (aqui ou em outro terminal), limpa o aviso
    if($('pdv-msg').textContent.includes(CX_MSG_PDV_FECHADO)) pdvMensagem('');
  } else if(est.aberto === false){
    st.textContent = 'FECHADO'; st.classList.add('cx-st-fechado');
    faixa.classList.add('cx-faixa-fechado');
    $('pdx-caixa-faixa-badge').textContent = 'CAIXA FECHADO';
    $('pdx-caixa-faixa-txt').textContent = est.pode_operar ? 'Abra o caixa para vender.' : 'Peça a quem tem permissão para abrir o caixa.';
    btnAbrir.classList.toggle('hidden', !est.pode_operar); btnGer.classList.add('hidden');
  } else {
    st.textContent = est.indisponivel ? 'INDISPONÍVEL' : '—';
    if(est.indisponivel){
      faixa.classList.add('cx-faixa-neutro');
      $('pdx-caixa-faixa-badge').textContent = 'CAIXA';
      $('pdx-caixa-faixa-txt').textContent = 'Controle de caixa indisponível: falta executar a Migration 032 no banco.';
      btnAbrir.classList.add('hidden'); btnGer.classList.add('hidden');
    } else {
      faixa.classList.add('hidden');
    }
  }
}
async function cxPdvAtualizar(){
  await cxCarregar('PDV');
  cxPdvUI();
  if(!$('modal-caixa-pdv').classList.contains('hidden')) cxRenderPainel('PDV');
}
async function cxPdvAbrirModal(){
  $('modal-caixa-pdv').classList.remove('hidden');
  cxRenderPainel('PDV');
  await cxPdvAtualizar();
  const campo = $('cx-valor-ini-PDV');
  if(campo){ campo.focus(); campo.select(); }
}
function cxPdvFecharModal(){
  $('modal-caixa-pdv').classList.add('hidden');
  if(!$('view-pdv').classList.contains('hidden')) focarCampoPdv();
}
$('btn-pdx-caixa-abrir').addEventListener('click', cxPdvAbrirModal);
$('btn-pdx-caixa-gerenciar').addEventListener('click', cxPdvAbrirModal);
$('btn-cx-pdv-fechar-janela').addEventListener('click', cxPdvFecharModal);

// ---- Bar: aba "Caixa" + indicador nas Mesas + aviso dentro da mesa ----
const cxBarPodeVer = () => CX_PERMISSOES_BAR.some(p => podeAcessarBar(p));
async function cxBarAbrirSub(){
  cxRenderPainel('BAR');
  await cxCarregar('BAR');
  cxAposMudanca('BAR');
}
async function cxBarChipAtualizar(){
  if(!cxBarPodeVer()){ cxBarChipRender(); return; }
  await cxCarregar('BAR');
  cxBarChipRender();
}
function cxBarChipRender(){
  const chip = $('bar-caixa-chip');
  const est = cxEstado.BAR;
  if(chip){
    chip.classList.remove('aberto', 'fechado');
    if(!cxBarPodeVer() || !est || est.aberto === null){ chip.classList.add('hidden'); }
    else {
      chip.classList.remove('hidden');
      const aberto = est.aberto || est.bloqueado_por_outro;
      chip.classList.add(aberto ? 'aberto' : 'fechado');
      chip.textContent = aberto ? 'Caixa do Bar: ABERTO' : 'Caixa do Bar: FECHADO' + (est.pode_operar ? ' — abrir' : '');
    }
  }
  cxBarAvisoMesaAtualizar();
}
function cxBarAvisoMesaAtualizar(){
  const el = $('bar-mesa-caixa-aviso');
  if(!el) return;
  const mostrar = podeAcessarBar('bar_caixa') && cxFechadoCerto('BAR');
  el.classList.toggle('hidden', !mostrar);
  el.textContent = mostrar ? CX_MSG_BAR_FECHADO : '';
}
$('bar-caixa-chip').addEventListener('click', () => { if(visivelBarSubview('caixa')) abrirSubViewBar('caixa'); });

// Atualiza o estado quando a aba volta a ficar visível (outro terminal pode ter aberto/fechado o caixa).
document.addEventListener('visibilitychange', () => {
  if(document.hidden) return;
  if(!$('view-pdv').classList.contains('hidden')) cxPdvAtualizar();
  else if(!$('view-bar').classList.contains('hidden')) {
    if(barSubViewAtual === 'caixa') cxBarAbrirSub(); else cxBarChipAtualizar();
  }
});

// ---- Relatório "Controle de caixa" (Central de Relatórios) ----
async function relatorioControleCaixa(filtros){
  const tipo = ['PDV','BAR','EXPRESS'].includes(filtros.tipoCaixa) ? filtros.tipoCaixa : null;
  const { data, error } = await supabase.rpc('caixa_listar', { p_tipo: tipo, p_de: filtros.dataInicio, p_ate: filtros.dataFim, p_limite: 500 });
  if(error) throw new Error(cxMsgErro(error, 'Não foi possível consultar os caixas.'));
  const itens = (data && data.itens) || [];
  const porTipo = (data && data.totais && data.totais.por_tipo) || {};
  // total por forma de pagamento somando só os caixas listados (cada um já calculado no banco)
  const formas = new Map();
  itens.forEach(i => (i.resumo.por_forma || []).forEach(f => formas.set(f.forma, (formas.get(f.forma) || 0) + Number(f.total))));
  const textoFormas = [...formas.entries()].filter(([, v]) => v > 0).map(([k, v]) => `${cxRotuloForma(k)} ${brl(v)}`).join(' · ') || '—';
  const metricas = [
    { label: 'Caixas no período', valor: String(itens.length) },
    { label: 'Total recebido', valor: brl(data && data.totais ? data.totais.total_recebido : 0) },
  ];
  if(!tipo){
    const nCx = (n) => `${n} ${n === 1 ? 'caixa' : 'caixas'}`;
    metricas.push({ label: 'Caixa PDV', valor: `${brl(porTipo.PDV ? porTipo.PDV.total_recebido : 0)} (${nCx(porTipo.PDV ? porTipo.PDV.caixas : 0)})` });
    metricas.push({ label: 'Caixa do Bar', valor: `${brl(porTipo.BAR ? porTipo.BAR.total_recebido : 0)} (${nCx(porTipo.BAR ? porTipo.BAR.caixas : 0)})` });
  }
  metricas.push({ label: 'Por forma de pagamento', valor: textoFormas });
  const saidas = itens.reduce((s,i)=>s+Number(i.resumo.saidas_contas_pagar?.total||0),0);
  const vendas = itens.reduce((s,i)=>s+Number(i.resumo.vendas_recebidas||0),0);
  const recebimentos = itens.reduce((s,i)=>s+Number(i.resumo.recebimentos_titulos?.total||0),0);
  metricas.push({label:'Entradas de vendas',valor:brl(vendas)}, {label:'Entradas de Contas a Receber',valor:brl(recebimentos)}, {label:'Saídas de Contas a Pagar',valor:brl(saidas)});
  const linhas = itens.map(i => {
    const c = i.caixa, r = i.resumo;
    const f = (r.por_forma || []).filter(x => Number(x.total) > 0).map(x => `${escapeHtml(cxRotuloForma(x.forma))} ${brl(x.total)}`).join('<br>') || '—';
    return [
      `${escapeHtml(CX_TIPOS[c.tipo_caixa] ? CX_TIPOS[c.tipo_caixa].nome : c.tipo_caixa)} nº ${Number(c.numero)}`,
      `${escapeHtml(cxDataHora(c.aberto_em))}<br>${escapeHtml(c.aberto_por_nome || '')}`,
      c.status === 'fechado' ? `${escapeHtml(cxDataHora(c.fechado_em))}<br>${escapeHtml(c.fechado_por_nome || '')}` : 'Aberto',
      brl(c.valor_inicial),
      f,
      `<strong>${brl(r.total_recebido)}</strong>`,
      brl(r.saidas_contas_pagar?.total||0),
      brl(r.saldo_dinheiro_esperado),
      `<button type="button" class="link-btn cx-no-print" data-cx-detalhe="${escapeHtml(c.id)}">Detalhes</button>`,
    ];
  });
  return {
    titulo: 'Controle de caixa',
    metricas,
    colunas: ['Caixa', 'Abertura / operador', 'Fechamento / operador', 'Valor inicial', 'Entradas por forma', 'Total recebido', 'Saídas de despesas', 'Dinheiro esperado', ''],
    linhas,
    totalizadores: ['Total', '', '', '', '', `<strong>${brl(data && data.totais ? data.totais.total_recebido : 0)}</strong>`,brl(saidas),'',''],
    rodape: data && data.limitado ? ['Mostrando os 500 caixas mais recentes do período; reduza o período para ver os demais.'] : [],
  };
}

// =====================================================================
// A) PDV > COMANDAS
// =====================================================================
let cmdLista = [];               // última resposta de pdv_comandas_listar (só para desenhar os cartões)
let cmdClientes = null;          // [{id, nome}] — clientes já cadastrados (sem cadastro rápido)
let cmdClientesPromessa = null;
let cmdAbrirSel = null;          // { comandaId, numero, clienteId, clienteNome }
let cmdAtual = null;             // resposta de pdv_comanda_obter da comanda aberta na tela
let cmdFin = null;               // { sessaoId, nome, totalCent, forma }
let cmdConf = null;              // { onOk } do modal genérico de confirmação (só Nota a Prazo)
// Modais próprios (não dependem de cmdOcupado nem de closures): remover item, cancelar comanda, quantidade.
let cmdRem = null, cmdCanc = null, cmdQtdSt = null;
let cmdRemOcup = false, cmdCancOcup = false, cmdQtdOcup = false, cmdBuscandoProd = false;
let cmdOcupado = false;          // trava de operações de escrita (abrir/cancelar/finalizar): impede duplo clique
let cmdPend = 0;                 // lançamentos de produto em andamento (fila)
let cmdFila = Promise.resolve();
let cmdSeq = 0;                  // muda no logout: descarta respostas que chegam depois
let cmdListaSeq = 0, cmdObterSeq = 0, cmdBuscaSeq = 0;
let cmdResultados = [], cmdIdx = -1;
const cmdChaves = new Map();     // sessao_id -> chave de idempotência da finalização (reutilizada em reenvio da MESMA tentativa)

const CMD_MODAIS = ['cmd-modal-ok', 'cmd-modal-qtd', 'cmd-modal-rem', 'cmd-modal-canc', 'cmd-modal-conf', 'cmd-modal-fin', 'cmd-modal-comanda', 'cmd-modal-abrir', 'cmd-painel'];   // do topo para o fundo
function cmdVisivel(id){ return !$(id).classList.contains('hidden'); }
function cmdMostrar(id){ $(id).classList.remove('hidden'); }
function cmdOcultar(id){ $(id).classList.add('hidden'); }
function cmdMsg(zona, texto, tipo){
  const ids = { painel: 'cmd-painel-msg', abrir: 'cmd-abrir-msg', com: 'cmd-com-msg', fin: 'cmd-fin-msg', conf: 'cmd-conf-msg', qtd: 'cmd-qtd-msg', rem: 'cmd-rem-msg', canc: 'cmd-canc-msg' };
  msgBox(ids[zona], texto, tipo);
}
function cmdTrava(sim){
  cmdOcupado = sim;
  cmdAtualizarBotoes();
}
// Botão de um modal próprio: ocupado = desabilitado + texto de andamento
function cmdBtnOcupado(idOk, idVoltar, ocupado, textoOcupado, textoNormal){
  const ok = $(idOk), v = $(idVoltar);
  ok.disabled = !!ocupado; v.disabled = !!ocupado;
  ok.textContent = ocupado ? textoOcupado : textoNormal;
  ok.setAttribute('aria-busy', ocupado ? 'true' : 'false');
}
const CMD_PROPRIOS = [
  ['btn-cmd-qtd-ok', 'btn-cmd-qtd-cancelar', 'ADICIONAR'],
  ['btn-cmd-rem-ok', 'btn-cmd-rem-voltar', 'REMOVER ITEM'],
  ['btn-cmd-canc-ok', 'btn-cmd-canc-voltar', 'CANCELAR COMANDA']
];
function cmdResetModaisProprios(){
  ['cmd-modal-qtd', 'cmd-modal-rem', 'cmd-modal-canc'].forEach(cmdOcultar);
  cmdRem = null; cmdCanc = null; cmdQtdSt = null;
  cmdRemOcup = false; cmdCancOcup = false; cmdQtdOcup = false; cmdBuscandoProd = false;
  CMD_PROPRIOS.forEach(([ok, v, t]) => cmdBtnOcupado(ok, v, false, '', t));
  ['cmd-qtd-msg', 'cmd-rem-msg', 'cmd-canc-msg'].forEach(id => { $(id).innerHTML = ''; });
  delete $('cmd-modal-rem').dataset.itemId; delete $('cmd-modal-rem').dataset.sessaoId;
  delete $('cmd-modal-canc').dataset.sessaoId;
}

// ---- lista de comandas (grade de 10 posições) ----
async function cmdCarregarLista(){
  const seq = ++cmdListaSeq, sq = cmdSeq;
  try {
    const { data, error } = await supabase.rpc('pdv_comandas_listar');
    if(error) throw error;
    if(seq !== cmdListaSeq || sq !== cmdSeq) return;
    cmdLista = Array.isArray(data) ? data : [];
    cmdRenderGrid();
  } catch(e){
    if(seq !== cmdListaSeq || sq !== cmdSeq) return;
    cmdMsg('painel', msgErroRpc(e, 'Não foi possível carregar as comandas. Toque em Atualizar.'));
  }
}

function cmdRenderGrid(flashId){
  const grid = $('cmd-grid');
  if(!cmdLista.length){
    grid.innerHTML = '<div class="cmd-vazio">Nenhuma comanda disponível.</div>';
    return;
  }
  grid.innerHTML = cmdLista.map(c => {
    const aberta = c.status === 'aberta';
    const num = pad2(c.numero);
    const flash = flashId && c.comanda_id === flashId ? ' flash' : '';
    if(!aberta){
      return `<button type="button" class="cmd-card livre${flash}" data-comanda="${escapeHtml(c.comanda_id)}" aria-label="Comanda ${num} livre">
        <span class="cmd-card-topo"><span class="cmd-card-rot">Comanda</span><span class="cmd-card-num">${num}</span></span>
        <span class="cmd-card-meio">Livre</span>
        <span class="cmd-card-baixo"><small>&nbsp;</small></span>
      </button>`;
    }
    const n = Number(c.qtd_itens) || 0;
    return `<button type="button" class="cmd-card aberta${flash}" data-comanda="${escapeHtml(c.comanda_id)}" aria-label="Comanda ${num} aberta">
      <span class="cmd-card-topo"><span class="cmd-card-rot">Comanda</span><span class="cmd-card-num">${num}</span></span>
      <span class="cmd-card-meio">${escapeHtml(c.cliente_nome || 'Cliente')}</span>
      <span class="cmd-card-baixo"><small>${n === 1 ? '1 item' : n + ' itens'}</small>${brl(c.total)}</span>
    </button>`;
  }).join('');
}

function cmdAbrirPainel(){
  cmdMsg('painel', '');
  cmdMostrar('cmd-painel');
  cmdCarregarLista();
  cmdCarregarClientes();            // já deixa a lista de clientes pronta para "abrir comanda"
  setTimeout(() => { const b = $('cmd-grid').querySelector('.cmd-card'); if(b) b.focus(); }, 0);
}
function cmdFecharPainel(){
  if(cmdOcupado) return;
  cmdOcultar('cmd-painel');
  focarCampoPdv();
}
function cmdFecharTudo(){                                      // ao (re)entrar no PDV: o banco é a autoridade, nada de tela velha
  CMD_MODAIS.forEach(cmdOcultar);
  cmdResetModaisProprios();
  cmdAtual = null; cmdFin = null; cmdConf = null; cmdAbrirSel = null;
  cmdBuscaSeq++; cmdResultados = []; cmdIdx = -1;
}

// ---- abrir comanda livre (cliente obrigatório, só cadastrados) ----
function cmdCarregarClientes(){
  if(cmdClientesPromessa) return cmdClientesPromessa;
  const sq = cmdSeq;
  cmdClientesPromessa = (async () => {
    try {
      const { data, error } = await buscarTodos(() => supabase.from('clientes').select('id, nome')
        .order('nome', { ascending: true }).order('id', { ascending: true }));
      if(error) throw error;
      if(sq === cmdSeq) cmdClientes = (data || []).filter(c => c && c.id && c.nome).map(c => ({ id: c.id, nome: c.nome, _n: semAcentoMin(c.nome) }));
    } catch(e){
      console.error('[Comandas] clientes:', e);
      if(sq === cmdSeq) cmdClientes = null;
    } finally {
      cmdClientesPromessa = null;
    }
  })();
  return cmdClientesPromessa;
}

async function cmdAbrirModalAbrir(comandaId){
  const c = cmdLista.find(x => x.comanda_id === comandaId);
  if(!c) return;
  cmdAbrirSel = { comandaId, numero: c.numero, clienteId: null, clienteNome: '' };
  $('cmd-abrir-titulo').textContent = 'ABRIR COMANDA ' + pad2(c.numero);
  $('cmd-cli-busca').value = '';
  cmdMsg('abrir', '');
  cmdRenderClientesAbrir();
  cmdMostrar('cmd-modal-abrir');
  setTimeout(() => $('cmd-cli-busca').focus(), 0);
  if(cmdClientes === null){                       // ainda carregando (ou falhou antes): tenta de novo
    $('cmd-cli-lista').innerHTML = '<div class="pdx-vazio" style="padding:20px;">Carregando clientes...</div>';
    await cmdCarregarClientes();
    if(cmdAbrirSel && cmdVisivel('cmd-modal-abrir')) cmdRenderClientesAbrir();
  }
}

function cmdRenderClientesAbrir(){
  const lista = $('cmd-cli-lista');
  if(cmdClientes === null){
    lista.innerHTML = '<div class="pdx-vazio" style="padding:20px;">Não foi possível carregar os clientes. Feche e tente de novo.</div>';
    return;
  }
  const termo = semAcentoMin($('cmd-cli-busca').value.trim());
  if(!termo){                                       // nenhum cliente é mostrado antes de digitar
    lista.innerHTML = '';
    cmdAtualizarSelCliente();
    return;
  }
  const achados = cmdClientes.filter(c => c._n.includes(termo))
    .sort((a, b) => ((b._n.startsWith(termo) ? 1 : 0) - (a._n.startsWith(termo) ? 1 : 0)) || a._n.localeCompare(b._n, 'pt-BR'));
  const mostrar = achados.slice(0, 60);
  const sel = cmdAbrirSel && cmdAbrirSel.clienteId;
  lista.innerHTML = mostrar.map(c =>
    `<button type="button" class="pdx-cliente-item${c.id === sel ? ' sel' : ''}" data-cli="${escapeHtml(c.id)}">${escapeHtml(c.nome)}</button>`).join('')
    + (achados.length > mostrar.length ? `<div class="pdx-vazio" style="padding:10px;">Mostrando ${mostrar.length} de ${achados.length}. Digite mais letras para filtrar.</div>` : '')
    + (!achados.length ? '<div class="pdx-vazio" style="padding:20px;">Nenhum cliente encontrado. Cadastre o cliente no módulo Clientes.</div>' : '');
  cmdAtualizarSelCliente();
}

function cmdAtualizarSelCliente(){
  const s = cmdAbrirSel;
  $('cmd-cli-sel').innerHTML = s && s.clienteId ? `Cliente: <b>${escapeHtml(s.clienteNome)}</b>` : 'Nenhum cliente selecionado.';
  $('btn-cmd-abrir-ok').disabled = !(s && s.clienteId) || cmdOcupado;
}

function cmdSelecionarCliente(id){
  const c = (cmdClientes || []).find(x => x.id === id);
  if(!c || !cmdAbrirSel) return;
  cmdAbrirSel.clienteId = c.id;
  cmdAbrirSel.clienteNome = c.nome;
  cmdMsg('abrir', '');
  cmdRenderClientesAbrir();
}

async function cmdConfirmarAbrir(){
  const s = cmdAbrirSel;
  if(cmdOcupado) return;
  if(!s || !s.clienteId){ cmdMsg('abrir', 'Selecione um cliente.'); return; }
  const sq = cmdSeq;
  cmdTrava(true);
  const btn = $('btn-cmd-abrir-ok'); const txt = btn.textContent; btn.textContent = 'Abrindo...';
  try {
    const { data, error } = await supabase.rpc('pdv_comanda_abrir', { p_comanda_id: s.comandaId, p_cliente_id: s.clienteId });
    if(error) throw error;
    if(sq !== cmdSeq) return;
    cmdOcultar('cmd-modal-abrir');
    cmdAbrirSel = null;
    await cmdCarregarLista();                       // o cartão passa a mostrar o nome do cliente
    cmdRenderGrid(data && data.comanda_id);
  } catch(e){
    if(sq === cmdSeq){
      cmdMsg('abrir', msgErroRpc(e, 'Não foi possível abrir a comanda. Atualize a tela e tente novamente.'));
      cmdCarregarLista();                           // pode ter sido aberta por outro usuário
    }
  } finally {
    btn.textContent = txt;
    cmdTrava(false);
  }
}

// ---- tela da comanda aberta ----
async function cmdAbrirComanda(comandaId){
  const sq = cmdSeq;
  cmdMsg('painel', '');
  try {
    const { data, error } = await supabase.rpc('pdv_comanda_obter', { p_comanda_id: comandaId });
    if(error) throw error;
    if(sq !== cmdSeq) return;
    if(!data || data.status !== 'aberta' || !data.sessao_id){
      cmdMsg('painel', 'Esta comanda foi atualizada por outro usuário. Veja a situação atual abaixo.');
      cmdCarregarLista();
      return;
    }
    cmdObterSeq++;
    cmdAtual = data;
    cmdResultados = []; cmdIdx = -1;
    $('cmd-prod-busca').value = '';
    $('cmd-prod-res').classList.add('hidden');
    cmdMsg('com', '');
    cmdRenderComanda();
    cmdMostrar('cmd-modal-comanda');
    setTimeout(() => $('cmd-prod-busca').focus(), 0);
  } catch(e){
    cmdMsg('painel', msgErroRpc(e, 'Não foi possível abrir a comanda. Toque em Atualizar.'));
  }
}

function cmdFecharTelaComanda(){
  cmdOcultar('cmd-modal-comanda');
  cmdOcultar('cmd-modal-fin');
  cmdOcultar('cmd-modal-conf');
  cmdResetModaisProprios();
  cmdAtual = null; cmdFin = null; cmdConf = null;
  cmdBuscaSeq++; cmdResultados = []; cmdIdx = -1;
  $('cmd-prod-res').classList.add('hidden');
}

function cmdRenderComanda(){
  const c = cmdAtual;
  if(!c) return;
  $('cmd-com-titulo').textContent = 'COMANDA ' + pad2(c.numero);
  $('cmd-com-cliente').textContent = c.cliente_nome || '—';
  const itens = Array.isArray(c.itens) ? c.itens : [];
  const box = $('cmd-itens');
  if(!itens.length){
    box.innerHTML = '<div class="cmd-itens-vazio">Nenhum item lançado ainda. Bipe ou pesquise um produto acima.</div>';
  } else {
    box.innerHTML = itens.map(i => `<div class="cmd-item">
        <span class="q">${escapeHtml(formatarQuantidade(i.quantidade))}</span>
        <span class="n">${escapeHtml(i.produto_nome)}</span>
        <span class="u">${brl(i.preco_unitario)}</span>
        <span class="s">${brl(i.subtotal)}</span>
        <button type="button" data-item="${escapeHtml(i.item_id)}" title="Remover item" aria-label="Remover ${escapeHtml(i.produto_nome)}">&#10005;</button>
      </div>`).join('');
    box.scrollTop = box.scrollHeight;
  }
  $('cmd-total').textContent = brl(c.total);
  cmdAtualizarBotoes();
}

function cmdAtualizarBotoes(){
  const c = cmdAtual;
  const itens = c && Array.isArray(c.itens) ? c.itens.length : 0;
  $('btn-cmd-finalizar').disabled = !c || itens === 0 || cmdOcupado || cmdPend > 0;
  $('btn-cmd-cancelar-comanda').classList.toggle('hidden', !c);
  $('btn-cmd-cancelar-comanda').disabled = cmdOcupado || cmdPend > 0;
  $('cmd-itens').querySelectorAll('button[data-item]').forEach(b => { b.disabled = cmdOcupado; });
  $('btn-cmd-abrir-ok').disabled = !(cmdAbrirSel && cmdAbrirSel.clienteId) || cmdOcupado;
}

// Relê a comanda no banco. Se ela foi finalizada/cancelada por outro usuário, fecha a tela e avisa.
async function cmdRecarregarAtual(){
  if(!cmdAtual) return null;
  const sq = cmdSeq, seq = ++cmdObterSeq, id = cmdAtual.comanda_id, sessao = cmdAtual.sessao_id;
  const { data, error } = await supabase.rpc('pdv_comanda_obter', { p_comanda_id: id });
  if(error) throw error;
  if(sq !== cmdSeq || seq !== cmdObterSeq || !cmdAtual || cmdAtual.sessao_id !== sessao) return null;   // resposta antiga
  if(!data || data.status !== 'aberta' || data.sessao_id !== sessao){
    cmdFecharTelaComanda();
    cmdMsg('painel', 'Esta comanda foi atualizada por outro usuário.');
    cmdCarregarLista();
    return null;
  }
  cmdAtual = data;
  cmdRenderComanda();
  return data;
}

// ---- lançar produto: escolher/bipar -> modal de Quantidade -> pdv_comanda_item_adicionar ----
// Nenhum produto é lançado sem passar pelo modal de quantidade (nem pelo leitor de código de barras).
function cmdAvisoLancamento(texto, tipo){
  cmdMsg('com', texto, tipo);
}

function cmdFecharResultados(){
  cmdBuscaSeq++;
  cmdResultados = []; cmdIdx = -1;
  const r = $('cmd-prod-res');
  r.classList.add('hidden'); r.innerHTML = '';
}

function cmdRenderResultados(){
  const r = $('cmd-prod-res');
  if(!cmdResultados.length){ r.classList.add('hidden'); r.innerHTML = ''; return; }
  r.innerHTML = cmdResultados.map((p, idx) => `<div class="search-result-item${idx === cmdIdx ? ' active' : ''}" data-idx="${idx}">
      <span>${p.codigo ? `<strong>${escapeHtml(p.codigo)}</strong> — ` : ''}${escapeHtml(p.nome)}<br><span class="sr-qtd">${escapeHtml(formatarQuantidade(p.quantidade_estoque))} em estoque${p.gtin ? ' · ' + escapeHtml(p.gtin) : ''}</span></span>
      <span class="sr-preco">${brl(p.preco_venda)}</span>
    </div>`).join('');
  r.classList.remove('hidden');
}

// Quantidade digitada no modal: só dígitos com vírgula/ponto (até 3 casas), > 0 e <= 99999.
function cmdLerQtdModal(){
  const raw = $('cmd-qtd-input').value.trim();
  if(!/^\d+([.,]\d{1,3})?$/.test(raw)) return 0;
  const n = Number(raw.replace(',', '.'));
  return n > 0 && n <= 99999 ? n : 0;
}

function cmdAbrirQtd(produto){
  if(!cmdAtual || !produto || cmdQtdOcup) return;
  cmdFecharResultados();
  $('cmd-prod-busca').value = '';
  cmdQtdSt = { produto, sessaoId: cmdAtual.sessao_id };
  $('cmd-qtd-produto').textContent = produto.nome || 'Produto';
  $('cmd-qtd-preco').textContent = produto.preco_venda != null ? brl(produto.preco_venda) + ' cada' : '';
  $('cmd-qtd-input').value = '1';
  cmdMsg('qtd', '');
  cmdBtnOcupado('btn-cmd-qtd-ok', 'btn-cmd-qtd-cancelar', false, '', 'ADICIONAR');
  cmdMostrar('cmd-modal-qtd');
  setTimeout(() => { const i = $('cmd-qtd-input'); i.focus(); i.select(); }, 0);
}

function cmdFecharQtd(){
  if(cmdQtdOcup) return;
  cmdOcultar('cmd-modal-qtd');
  cmdQtdSt = null;
  $('cmd-prod-busca').value = '';
  cmdFecharResultados();
  if(cmdVisivel('cmd-modal-comanda')) setTimeout(() => $('cmd-prod-busca').focus(), 0);
}

async function cmdConfirmarQtd(){
  if(cmdQtdOcup) return;                                        // proteção contra duplo clique / Enter repetido
  const st = cmdQtdSt;
  if(!st || !st.produto || !st.produto.id){ cmdMsg('qtd', 'Produto não identificado. Feche e tente de novo.'); return; }
  if(!cmdAtual || cmdAtual.sessao_id !== st.sessaoId){ cmdMsg('qtd', 'A comanda mudou. Feche e tente de novo.'); return; }
  const qtd = cmdLerQtdModal();
  if(!qtd){
    cmdMsg('qtd', 'Informe uma quantidade maior que zero.');
    $('cmd-qtd-input').focus(); $('cmd-qtd-input').select();
    return;
  }
  const sq = cmdSeq;
  cmdQtdOcup = true; cmdPend = 1; cmdAtualizarBotoes();
  cmdBtnOcupado('btn-cmd-qtd-ok', 'btn-cmd-qtd-cancelar', true, 'ADICIONANDO...', 'ADICIONAR');
  cmdMsg('qtd', '');
  let ok = false;
  try {
    const { error } = await supabase.rpc('pdv_comanda_item_adicionar', { p_sessao_id: st.sessaoId, p_produto_id: st.produto.id, p_quantidade: qtd });
    if(error) throw error;
    ok = true;
  } catch(e){
    if(sq === cmdSeq){ cmdMsg('qtd', msgErroRpc(e, 'Não foi possível lançar o produto. Tente de novo.')); beepPdv(); }
  }
  if(sq !== cmdSeq) return;                                     // logout/troca de tela: cmdReset já limpou tudo
  cmdQtdOcup = false; cmdPend = 0;
  cmdBtnOcupado('btn-cmd-qtd-ok', 'btn-cmd-qtd-cancelar', false, '', 'ADICIONAR');
  if(ok){
    cmdOcultar('cmd-modal-qtd'); cmdQtdSt = null;
    $('cmd-prod-busca').value = ''; cmdFecharResultados();
    $('cmd-prod-busca').focus();
  } else {
    $('cmd-qtd-input').focus(); $('cmd-qtd-input').select();
  }
  cmdAtualizarBotoes();
  // sempre relê do banco (também depois de erro: numa falha de rede o item pode ter sido gravado)
  if(cmdAtual && cmdAtual.sessao_id === st.sessaoId){
    try { await cmdRecarregarAtual(); }
    catch(e){ if(ok && sq === cmdSeq) cmdMsg('com', msgErroRpc(e, 'Item lançado, mas não foi possível atualizar a comanda. Feche e abra a comanda de novo.')); }
  }
}

// Escolheu um produto da lista: abre o modal de quantidade.
function cmdEscolherProduto(produto){
  cmdAbrirQtd(produto);
}

async function cmdProcessarEntrada(){
  if(!cmdAtual || cmdBuscandoProd || cmdQtdOcup || cmdVisivel('cmd-modal-qtd')) return;
  const campo = $('cmd-prod-busca');
  const texto = campo.value.trim();
  if(!texto) return;
  if(cmdIdx >= 0 && cmdResultados[cmdIdx]){ cmdAbrirQtd(cmdResultados[cmdIdx]); return; }

  const sessaoId = cmdAtual.sessao_id, sq = cmdSeq;
  cmdFecharResultados();
  campo.value = ''; campo.focus();                              // o leitor já pode bipar o próximo enquanto a busca roda
  cmdBuscandoProd = true;
  let produto = null;
  try {
    produto = await buscarProdutoPorCodigo(texto);              // código de barras ou código interno (busca exata)
    if(!produto){
      const lista = await pesquisarProdutosPdv(texto);          // por nome
      if(sq !== cmdSeq || !cmdAtual || cmdAtual.sessao_id !== sessaoId) return;
      if(lista.length === 1) produto = lista[0];
      else if(lista.length > 1){
        campo.value = texto;
        cmdResultados = lista; cmdIdx = -1; cmdRenderResultados();
        cmdAvisoLancamento('Vários produtos encontrados: escolha um da lista.', 'error');
        return;
      }
    }
  } catch(e){
    if(sq === cmdSeq) cmdAvisoLancamento(msgErroRpc(e, 'Não foi possível buscar o produto. Tente de novo.'), 'error');
    return;
  } finally {
    if(sq === cmdSeq) cmdBuscandoProd = false;
  }
  if(sq !== cmdSeq || !cmdAtual || cmdAtual.sessao_id !== sessaoId) return;
  if(!produto){ cmdAvisoLancamento(`Produto não encontrado: "${texto}".`, 'error'); beepPdv(); return; }
  cmdMsg('com', '');
  cmdAbrirQtd(produto);                                         // sempre pergunta a quantidade (nada de lançar 1 automático)
}

const cmdBuscarPorNome = debounce(async (termo) => {
  if(!cmdAtual) return;
  if(termo !== $('cmd-prod-busca').value.trim()) return;      // o campo já mudou (Enter/bipe): não abre lista antiga
  const seq = ++cmdBuscaSeq, sq = cmdSeq;
  if(termo.length < 2 || /^\d{6,}$/.test(termo)){ cmdResultados = []; cmdIdx = -1; cmdRenderResultados(); return; }   // leitura de código de barras não abre lista
  try {
    const lista = await pesquisarProdutosPdv(termo);
    if(seq !== cmdBuscaSeq || sq !== cmdSeq) return;
    cmdResultados = lista; cmdIdx = -1; cmdRenderResultados();
  } catch(e){ console.error('[Comandas] busca:', e); }
}, 250);

// ---- modal genérico de confirmação (usado só pela Nota a Prazo) ----
function cmdConfAbrir({ titulo, corpoHtml, motivo, okTexto, voltarTexto, onOk }){
  $('cmd-conf-titulo').textContent = titulo;
  $('cmd-conf-corpo').innerHTML = corpoHtml;
  $('cmd-conf-motivo-wrap').classList.toggle('hidden', !motivo);
  $('cmd-conf-motivo').value = '';
  $('btn-cmd-conf-ok').textContent = okTexto || 'CONFIRMAR';
  $('btn-cmd-conf-voltar').textContent = voltarTexto || 'VOLTAR';
  cmdMsg('conf', '');
  cmdConf = { onOk };
  cmdMostrar('cmd-modal-conf');
  setTimeout(() => (motivo ? $('cmd-conf-motivo') : $('btn-cmd-conf-voltar')).focus(), 0);
}
function cmdConfFechar(){
  if(cmdOcupado) return;
  cmdOcultar('cmd-modal-conf');
  cmdConf = null;
  if(cmdVisivel('cmd-modal-comanda') && !cmdVisivel('cmd-modal-fin')) setTimeout(() => $('cmd-prod-busca').focus(), 0);
}

// ---- remover item (modal próprio; usa só pdv_comanda_item_cancelar) ----
function cmdPedirRemoverItem(itemId){
  const c = cmdAtual;
  const it = c && (c.itens || []).find(i => String(i.item_id) === String(itemId));
  if(!it){
    cmdMsg('com', 'Item não encontrado. Atualizando a comanda...');
    cmdRecarregarAtual().catch(e => cmdMsg('com', msgErroRpc(e, 'Não foi possível atualizar a comanda.')));
    return;
  }
  if(cmdRemOcup) return;
  cmdRem = { itemId: it.item_id, sessaoId: c.sessao_id };
  const m = $('cmd-modal-rem');
  m.dataset.itemId = String(it.item_id);                        // o id lido no clique é o do DOM, não de uma closure antiga
  m.dataset.sessaoId = String(c.sessao_id);
  $('cmd-rem-corpo').innerHTML = `<p class="cmd-conf-texto">Remover <b>${escapeHtml(formatarQuantidade(it.quantidade))} × ${escapeHtml(it.produto_nome)}</b> (${brl(it.subtotal)}) da comanda? O produto volta ao estoque.</p>`;
  $('cmd-rem-motivo').value = '';
  cmdMsg('rem', '');
  cmdBtnOcupado('btn-cmd-rem-ok', 'btn-cmd-rem-voltar', false, '', 'REMOVER ITEM');
  cmdMostrar('cmd-modal-rem');
  setTimeout(() => $('cmd-rem-motivo').focus(), 0);
}

function cmdFecharRem(){
  if(cmdRemOcup) return;
  cmdOcultar('cmd-modal-rem');
  cmdRem = null;
  if(cmdVisivel('cmd-modal-comanda')) setTimeout(() => $('cmd-prod-busca').focus(), 0);
}

async function cmdConfirmarRemover(){
  if(cmdRemOcup) return;                                        // duplo clique / Enter repetido
  const m = $('cmd-modal-rem');
  const itemId = m.dataset.itemId || (cmdRem && cmdRem.itemId) || '';
  if(!itemId){ cmdMsg('rem', 'Item não identificado. Feche e tente de novo.'); return; }
  const motivo = $('cmd-rem-motivo').value.trim();
  const params = { p_item_id: itemId };
  if(motivo) params.p_motivo = motivo;
  const sq = cmdSeq;
  cmdRemOcup = true;
  cmdBtnOcupado('btn-cmd-rem-ok', 'btn-cmd-rem-voltar', true, 'REMOVENDO...', 'REMOVER ITEM');
  cmdMsg('rem', '');
  let ok = false;
  try {
    const { error } = await supabase.rpc('pdv_comanda_item_cancelar', params);
    if(error) throw error;
    ok = true;
  } catch(e){
    if(sq === cmdSeq) cmdMsg('rem', msgErroRpc(e, 'Não foi possível remover o item. Tente novamente.'));
  }
  if(sq !== cmdSeq) return;
  cmdRemOcup = false;
  cmdBtnOcupado('btn-cmd-rem-ok', 'btn-cmd-rem-voltar', false, '', 'REMOVER ITEM');
  if(ok){
    cmdOcultar('cmd-modal-rem'); cmdRem = null;
    delete m.dataset.itemId; delete m.dataset.sessaoId;
  }
  // relê a comanda com pdv_comanda_obter (também depois de erro, para mostrar a situação real)
  try { await cmdRecarregarAtual(); }
  catch(e){ if(ok && sq === cmdSeq) cmdMsg('com', msgErroRpc(e, 'Item removido, mas não foi possível atualizar a comanda. Feche e abra a comanda de novo.')); }
  if(ok && sq === cmdSeq && cmdVisivel('cmd-modal-comanda')) $('cmd-prod-busca').focus();
}

// ---- cancelar comanda (modal próprio; usa só pdv_comanda_cancelar) ----
function cmdPedirCancelarComanda(){
  const c = cmdAtual;
  if(!c || cmdCancOcup) return;
  if((c.itens || []).length > 0){
    cmdMsg('com', 'Para cancelar a comanda, remova todos os itens antes.', 'error');
    return;
  }
  cmdCanc = { sessaoId: c.sessao_id };
  const m = $('cmd-modal-canc');
  m.dataset.sessaoId = String(c.sessao_id);
  $('cmd-canc-titulo').textContent = 'Cancelar comanda ' + pad2(c.numero);
  $('cmd-canc-corpo').innerHTML = `<p class="cmd-conf-texto">Cancelar a comanda de <b>${escapeHtml(c.cliente_nome || '')}</b>? A posição volta a ficar livre.</p>`;
  $('cmd-canc-motivo').value = '';
  cmdMsg('canc', '');
  cmdBtnOcupado('btn-cmd-canc-ok', 'btn-cmd-canc-voltar', false, '', 'CANCELAR COMANDA');
  cmdMostrar('cmd-modal-canc');
  setTimeout(() => $('cmd-canc-motivo').focus(), 0);
}

function cmdFecharCanc(){
  if(cmdCancOcup) return;
  cmdOcultar('cmd-modal-canc');
  cmdCanc = null;
  if(cmdVisivel('cmd-modal-comanda')) setTimeout(() => $('cmd-prod-busca').focus(), 0);
}

async function cmdConfirmarCancelar(){
  if(cmdCancOcup) return;
  const m = $('cmd-modal-canc');
  const sessaoId = m.dataset.sessaoId || (cmdCanc && cmdCanc.sessaoId) || '';
  if(!sessaoId){ cmdMsg('canc', 'Comanda não identificada. Feche e tente de novo.'); return; }
  const motivo = $('cmd-canc-motivo').value.trim();
  const params = { p_sessao_id: sessaoId };
  if(motivo) params.p_motivo = motivo;
  const sq = cmdSeq;
  cmdCancOcup = true;
  cmdBtnOcupado('btn-cmd-canc-ok', 'btn-cmd-canc-voltar', true, 'CANCELANDO...', 'CANCELAR COMANDA');
  cmdMsg('canc', '');
  let ok = false;
  try {
    const { error } = await supabase.rpc('pdv_comanda_cancelar', params);
    if(error) throw error;
    ok = true;
  } catch(e){
    if(sq === cmdSeq) cmdMsg('canc', msgErroRpc(e, 'Não foi possível cancelar a comanda. Tente novamente.'));
  }
  if(sq !== cmdSeq) return;
  cmdCancOcup = false;
  cmdBtnOcupado('btn-cmd-canc-ok', 'btn-cmd-canc-voltar', false, '', 'CANCELAR COMANDA');
  if(!ok){ cmdCarregarLista(); return; }                         // erro: o aviso fica no modal; a grade é atualizada ao fundo
  cmdFecharTelaComanda();                                        // fecha comanda + modais próprios
  cmdMsg('painel', 'Comanda cancelada.', 'success');
  await cmdCarregarLista();                                      // pdv_comandas_listar: a posição volta a "Livre"
  setTimeout(() => { const b = $('cmd-grid').querySelector('.cmd-card'); if(b) b.focus(); }, 0);
}

// ---- finalizar ----
async function cmdAbrirFinalizar(){
  if(cmdOcupado || !cmdAtual) return;
  const sq = cmdSeq;
  try { await cmdFila; } catch(_){ /* a fila nunca rejeita */ }
  cmdTrava(true);
  let c;
  try { c = await cmdRecarregarAtual(); }                      // total e itens vêm do banco neste instante
  catch(e){ cmdMsg('com', msgErroRpc(e, 'Não foi possível atualizar a comanda. Tente de novo.')); return; }
  finally { cmdTrava(false); }
  if(sq !== cmdSeq || !c) return;
  if(!(c.itens || []).length){ cmdMsg('com', 'A comanda não tem itens.'); return; }
  if(centavos(c.total) <= 0){ cmdMsg('com', 'A comanda não tem valor a cobrar.'); return; }
  cmdFin = { sessaoId: c.sessao_id, nome: c.cliente_nome || '', totalCent: centavos(c.total), forma: null };
  $('cmd-fin-titulo').textContent = 'FINALIZAR — ' + String(cmdFin.nome).toLocaleUpperCase('pt-BR');
  $('cmd-fin-total').textContent = brlCent(cmdFin.totalCent);
  cmdMsg('fin', '');
  cmdFinMarcarForma(null);
  cmdMostrar('cmd-modal-fin');
  setTimeout(() => { const b = $('cmd-formas').querySelector('.cmd-forma'); if(b) b.focus(); }, 0);
}

function cmdFinMarcarForma(forma){
  if(cmdFin) cmdFin.forma = forma;
  $('cmd-formas').querySelectorAll('.cmd-forma').forEach(b => b.classList.toggle('sel', !!forma && b.dataset.forma === forma));
  $('btn-cmd-fin-ok').disabled = !forma || cmdOcupado;
}

function cmdVencimentoPrevisto(){                                // SÓ para exibir; o banco calcula e grava o vencimento real
  try {
    const hoje = new Date().toLocaleDateString('en-CA', { timeZone: 'America/Sao_Paulo' });   // YYYY-MM-DD
    const [a, m] = hoje.split('-').map(Number);
    const ultimo = new Date(Date.UTC(a, m, 0)).getUTCDate();
    return `${pad2(ultimo)}/${pad2(m)}/${a}`;
  } catch(e){ return 'último dia do mês'; }
}

function cmdPedirNotaPrazo(){
  if(!cmdFin || cmdOcupado) return;
  cmdConfAbrir({
    titulo: 'NOTA A PRAZO',
    corpoHtml: `<div class="cmd-resumo">
        <div><span>Cliente</span><b>${escapeHtml(cmdFin.nome)}</b></div>
        <div><span>Total</span><b>${brlCent(cmdFin.totalCent)}</b></div>
        <div><span>Vencimento</span><b>${escapeHtml(cmdVencimentoPrevisto())}</b></div>
      </div>
      <p class="cmd-conf-texto">O valor <b>não é recebido agora</b>: fica em Contas a Receber do cliente e vence no último dia do mês.</p>`,
    motivo: false, okTexto: 'CONFIRMAR NOTA A PRAZO', voltarTexto: 'VOLTAR',
    onOk: () => cmdFinalizar(true)
  });
}

async function cmdFinalizar(prazo){
  const f = cmdFin;
  if(cmdOcupado || !f) return;                                  // um clique só: o segundo é ignorado
  if(!prazo && !f.forma){ cmdMsg('fin', 'Escolha como deseja receber.'); return; }
  const sq = cmdSeq;
  const zona = prazo ? 'conf' : 'fin';
  const btn = $(prazo ? 'btn-cmd-conf-ok' : 'btn-cmd-fin-ok');
  const txt = btn.textContent;
  let chave = cmdChaves.get(f.sessaoId);
  if(!chave){ chave = novaChaveUuid(); cmdChaves.set(f.sessaoId, chave); }   // mesma tentativa = mesma chave (reenvio não duplica)
  cmdTrava(true);
  btn.disabled = true; btn.textContent = 'Finalizando...';
  $('btn-cmd-fin-voltar').disabled = true; $('btn-cmd-conf-voltar').disabled = true;
  $('cmd-formas').querySelectorAll('.cmd-forma').forEach(b => { b.disabled = true; });
  cmdMsg(zona, '');
  let ok = false;
  try {
    const args = { p_sessao_id: f.sessaoId, p_chave_idempotencia: chave, p_nota_prazo: !!prazo };
    if(!prazo) args.p_pagamentos = [{ forma_pagamento: f.forma, valor: reaisDeCentavos(f.totalCent) }];   // 1 forma = 100% do total
    const { data, error } = await supabase.rpc('pdv_comanda_finalizar', args);
    if(error) throw error;
    if(sq !== cmdSeq) return;
    ok = true;
    cmdChaves.delete(f.sessaoId);
    const r = data || {};
    impEnfileirarRecibo('venda', r.venda_id);                   // recibo não fiscal na impressora do Caixa (se configurada)
    cmdFecharTelaComanda();                                     // fecha comanda + finalizar + confirmação
    if(prazo){
      cmdMostrarOk('Nota a Prazo registrada.', [
        ['Venda nº', r.numero_venda != null ? String(r.numero_venda) : '—'],
        ['Cliente', f.nome],
        ['Valor', brl(r.total != null ? r.total : reaisDeCentavos(f.totalCent))],
        ['Vencimento', dataBR(r.vencimento)]
      ]);
    } else {
      cmdMostrarOk('Venda finalizada com sucesso.', [
        ['Venda nº', r.numero_venda != null ? String(r.numero_venda) : '—'],
        ['Cliente', f.nome],
        ['Total', brl(r.total != null ? r.total : reaisDeCentavos(f.totalCent))],
        ['Recebido em', ({ 'Cartão de Débito': 'Débito', 'Cartão de Crédito': 'Crédito' })[f.forma] || f.forma]
      ]);
    }
    cmdCarregarLista();                                         // a posição aparece Livre
  } catch(e){
    if(sq === cmdSeq){
      const m = String((e && e.message) || '');
      const rede = !(e && e.code) && (e instanceof TypeError || /failed to fetch|network|load failed|timeout/i.test(m));
      if(e && e.code === 'CX001'){                                // Controle de caixa: sem Caixa PDV aberto não finaliza
        cmdMsg(zona, m || CX_MSG_PDV_FECHADO);
        cxPdvAtualizar();
      } else if(rede){
        cmdMsg(zona, 'Não foi possível confirmar a finalização (falha de conexão). Toque de novo em finalizar: a mesma tentativa é protegida contra venda duplicada.');
        console.error('[Comandas] finalizar (resultado desconhecido):', e);
      } else if(/soma dos pagamentos|n[aã]o est[aá] aberta|j[aá] foi finalizada|foi cancelada/i.test(m)){
        cmdMsg(zona, msgErroRpc(e));
        try {                                                   // o total pode ter mudado: mostra o valor atual
          const c = await cmdRecarregarAtual();
          if(c && cmdFin){ cmdFin.totalCent = centavos(c.total); $('cmd-fin-total').textContent = brlCent(cmdFin.totalCent); }
        } catch(_){ /* mantém */ }
      } else {
        cmdMsg(zona, msgErroRpc(e, 'Não foi possível finalizar. Atualize a tela e tente novamente.'));
      }
    }
  } finally {
    if(sq === cmdSeq){
      btn.textContent = txt;
      $('btn-cmd-fin-voltar').disabled = false; $('btn-cmd-conf-voltar').disabled = false;
      $('cmd-formas').querySelectorAll('.cmd-forma').forEach(b => { b.disabled = false; });
    }
    cmdOcupado = false;
    if(!ok && sq === cmdSeq){ cmdAtualizarBotoes(); cmdFinMarcarForma(cmdFin ? cmdFin.forma : null); }
  }
}

function cmdMostrarOk(titulo, linhas){
  $('cmd-ok-titulo').textContent = titulo;
  $('cmd-ok-corpo').innerHTML = linhas.map(([k, v]) => `<div><span>${escapeHtml(k)}</span><b>${escapeHtml(v)}</b></div>`).join('');
  cmdMostrar('cmd-modal-ok');
  setTimeout(() => $('btn-cmd-ok').focus(), 0);
}

// ---- ligações (registradas UMA vez) ----
$('btn-pdv-comandas').addEventListener('click', cmdAbrirPainel);
$('btn-cmd-painel-fechar').addEventListener('click', cmdFecharPainel);
$('btn-cmd-atualizar').addEventListener('click', () => { cmdMsg('painel', ''); cmdCarregarLista(); });
$('cmd-grid').addEventListener('click', (e) => {
  const b = e.target.closest('.cmd-card');
  if(!b || cmdOcupado) return;
  const id = b.dataset.comanda;
  const c = cmdLista.find(x => x.comanda_id === id);
  if(!c) return;
  if(c.status === 'aberta') cmdAbrirComanda(id); else cmdAbrirModalAbrir(id);
});
$('cmd-cli-busca').addEventListener('input', cmdRenderClientesAbrir);
$('cmd-cli-busca').addEventListener('keydown', (e) => {
  if(e.key !== 'Enter') return;
  e.preventDefault();
  if(cmdAbrirSel && cmdAbrirSel.clienteId){ cmdConfirmarAbrir(); return; }
  const primeiro = $('cmd-cli-lista').querySelector('.pdx-cliente-item');
  if(primeiro) cmdSelecionarCliente(primeiro.dataset.cli);
});
$('cmd-cli-lista').addEventListener('click', (e) => {
  const b = e.target.closest('.pdx-cliente-item');
  if(b) cmdSelecionarCliente(b.dataset.cli);
});
$('btn-cmd-abrir-cancelar').addEventListener('click', () => { if(cmdOcupado) return; cmdOcultar('cmd-modal-abrir'); cmdAbrirSel = null; });
$('btn-cmd-abrir-ok').addEventListener('click', cmdConfirmarAbrir);

$('btn-cmd-comanda-fechar').addEventListener('click', () => {
  if(cmdOcupado) return;
  cmdFecharTelaComanda();
  cmdCarregarLista();
});
$('cmd-prod-busca').addEventListener('input', () => cmdBuscarPorNome($('cmd-prod-busca').value.trim()));
$('cmd-prod-busca').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); cmdProcessarEntrada(); }
  else if(e.key === 'ArrowDown' && cmdResultados.length){ e.preventDefault(); cmdIdx = Math.min(cmdResultados.length - 1, cmdIdx + 1); cmdRenderResultados(); }
  else if(e.key === 'ArrowUp' && cmdResultados.length){ e.preventDefault(); cmdIdx = Math.max(0, cmdIdx - 1); cmdRenderResultados(); }
  else if(e.key === 'Escape' && cmdResultados.length){ e.preventDefault(); e.stopPropagation(); cmdFecharResultados(); }
});
$('cmd-prod-res').addEventListener('mousedown', (e) => {
  const d = e.target.closest('.search-result-item');
  if(!d) return;
  e.preventDefault();
  const p = cmdResultados[Number(d.dataset.idx)];
  if(!p) return;
  cmdEscolherProduto(p);
});
$('cmd-itens').addEventListener('click', (e) => {
  const b = e.target.closest('button[data-item]');
  if(b && !b.disabled) cmdPedirRemoverItem(b.dataset.item);
});
$('btn-cmd-cancelar-comanda').addEventListener('click', cmdPedirCancelarComanda);
$('btn-cmd-finalizar').addEventListener('click', cmdAbrirFinalizar);

$('cmd-formas').addEventListener('click', (e) => {
  const b = e.target.closest('.cmd-forma');
  if(!b || cmdOcupado || !cmdFin) return;
  if(b.dataset.forma === 'prazo'){ cmdFinMarcarForma(null); cmdPedirNotaPrazo(); return; }
  cmdMsg('fin', '');
  cmdFinMarcarForma(b.dataset.forma);
});
$('btn-cmd-fin-voltar').addEventListener('click', () => {
  if(cmdOcupado) return;
  cmdOcultar('cmd-modal-fin'); cmdFin = null;
  setTimeout(() => $('cmd-prod-busca').focus(), 0);
});
$('btn-cmd-fin-ok').addEventListener('click', () => cmdFinalizar(false));
$('btn-cmd-conf-voltar').addEventListener('click', cmdConfFechar);
$('btn-cmd-conf-ok').addEventListener('click', () => { if(cmdConf && !cmdOcupado) cmdConf.onOk(); });

// modais próprios: quantidade / remover item / cancelar comanda
$('btn-cmd-qtd-ok').addEventListener('click', cmdConfirmarQtd);
$('btn-cmd-qtd-cancelar').addEventListener('click', cmdFecharQtd);
$('cmd-qtd-input').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); e.stopPropagation(); cmdConfirmarQtd(); }
});
$('cmd-qtd-input').addEventListener('input', () => cmdMsg('qtd', ''));
$('btn-cmd-rem-ok').addEventListener('click', cmdConfirmarRemover);
$('btn-cmd-rem-voltar').addEventListener('click', cmdFecharRem);
$('cmd-rem-motivo').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); e.stopPropagation(); cmdConfirmarRemover(); }
});
$('btn-cmd-canc-ok').addEventListener('click', cmdConfirmarCancelar);
$('btn-cmd-canc-voltar').addEventListener('click', cmdFecharCanc);
$('cmd-canc-motivo').addEventListener('keydown', (e) => {
  if(e.key === 'Enter'){ e.preventDefault(); e.stopPropagation(); cmdConfirmarCancelar(); }
});
$('btn-cmd-ok').addEventListener('click', () => { cmdOcultar('cmd-modal-ok'); cmdCarregarLista(); setTimeout(() => { const b = $('cmd-grid').querySelector('.cmd-card'); if(b) b.focus(); }, 0); });

// ESC fecha só a camada de cima (as teclas F do PDV já ficam bloqueadas enquanto há .pdx-modal aberto)
document.addEventListener('keydown', (e) => {
  if(e.key !== 'Escape' || $('view-pdv').classList.contains('hidden')) return;
  const topo = CMD_MODAIS.find(cmdVisivel);
  if(!topo || cmdOcupado) return;
  e.preventDefault();
  if(topo === 'cmd-modal-ok') $('btn-cmd-ok').click();
  else if(topo === 'cmd-modal-qtd') cmdFecharQtd();
  else if(topo === 'cmd-modal-rem') cmdFecharRem();
  else if(topo === 'cmd-modal-canc') cmdFecharCanc();
  else if(topo === 'cmd-modal-conf') cmdConfFechar();
  else if(topo === 'cmd-modal-fin') $('btn-cmd-fin-voltar').click();
  else if(topo === 'cmd-modal-comanda') $('btn-cmd-comanda-fechar').click();
  else if(topo === 'cmd-modal-abrir') $('btn-cmd-abrir-cancelar').click();
  else if(topo === 'cmd-painel') cmdFecharPainel();
});

// Logout / troca de usuário: nada de comanda pode passar para o próximo.
function cmdReset(){
  cmdSeq++;
  cmdLista = []; cmdClientes = null; cmdClientesPromessa = null; cmdAbrirSel = null; cmdAtual = null; cmdFin = null; cmdConf = null;
  cmdOcupado = false; cmdPend = 0; cmdFila = Promise.resolve(); cmdResultados = []; cmdIdx = -1;
  cmdChaves.clear();
  CMD_MODAIS.forEach(cmdOcultar);
  cmdResetModaisProprios();
  $('cmd-grid').innerHTML = '';
  $('cmd-itens').innerHTML = '';
  $('cmd-prod-busca').value = '';
  ['cmd-painel-msg', 'cmd-abrir-msg', 'cmd-com-msg', 'cmd-fin-msg', 'cmd-conf-msg', 'cmd-qtd-msg', 'cmd-rem-msg', 'cmd-canc-msg'].forEach(id => { $(id).innerHTML = ''; });
}

// =====================================================================
// B) FINANCEIRO > CONTAS A RECEBER
// =====================================================================
let finAbaAtual = 'resumo';
let crClientes = [];                 // clientes do resumo (contas_receber_resumo)
let crClienteAtual = null;           // { cliente_id, cliente_nome }
let crTitulos = [];                  // títulos em aberto do cliente (contas_receber_listar)
let crTotalRegistros = 0;
const crSel = new Set();             // titulo_id selecionados
const crChaves = new Map();          // títulos e formas -> chave de idempotência da mesma operação
let crOcupado = false;
let crFiscalValidando = false;
let crSeq = 0, crResumoSeq = 0, crTitSeq = 0;
let crReceber = null;                // seleção, saldos, caixa de destino, formas e tentativa idempotente
let crCancelar = null;               // titulo em cancelamento
let crMsgTimer = null;

function finAbrir(){
  if(finAbaAtual === 'historico') finAbaAtual = 'resumo';
  if(finAbaAtual === 'pagar') cpCarregar(); else if(finAbaAtual === 'receber') crRecarregar(); else carregarFinanceiro();
}

function finSelecionarAba(aba){
  if(aba === 'historico'){ abrirView('lancamentos'); return; }
  if(aba !== 'resumo' && aba !== 'receber' && aba !== 'pagar') return;
  finAbaAtual = aba;
  $('fin-aba-resumo').classList.toggle('active', aba === 'resumo');
  $('fin-aba-receber').classList.toggle('active', aba === 'receber');
  $('fin-aba-resumo').setAttribute('aria-selected', aba === 'resumo' ? 'true' : 'false');
  $('fin-aba-receber').setAttribute('aria-selected', aba === 'receber' ? 'true' : 'false');
  $('fin-pane-resumo').classList.toggle('hidden', aba !== 'resumo');
  $('fin-pane-receber').classList.toggle('hidden', aba !== 'receber');
  $('fin-aba-pagar').classList.toggle('active', aba === 'pagar');
  $('fin-aba-pagar').setAttribute('aria-selected', aba === 'pagar' ? 'true' : 'false');
  $('fin-pane-pagar').classList.toggle('hidden', aba !== 'pagar');
  $('fin-aba-historico').classList.toggle('active', aba === 'historico');
  $('fin-aba-historico').setAttribute('aria-selected', aba === 'historico' ? 'true' : 'false');
  $('fin-pane-historico').classList.toggle('hidden', aba !== 'historico');
  $('btn-nova-despesa').classList.toggle('hidden', aba !== 'resumo');
  if(aba === 'historico') pdvhListar(true); else if(aba === 'pagar') cpCarregar(); else if(aba === 'receber') crRecarregar(); else carregarFinanceiro();
}


let pdvhOffset=0,pdvhData=null,pdvhItens=[],pdvhPag=[];
const pdvhEl=(tag,text)=>{const e=document.createElement(tag);if(text!==undefined)e.textContent=String(text);return e;};
const pdvhMoney=n=>formatarReais(Number(n)||0);
function pdvhAviso(s){$('pdvh-msg').textContent=s||'';}
async function pdvhListar(reset){
 try{
  if(reset){pdvhOffset=0;$('pdvh-lista').replaceChildren();$('pdvh-detalhe').replaceChildren();}
  const {data,error}=await supabase.rpc('pdv_historico_listar',{p_busca:$('pdvh-busca').value.trim()||null,p_limite:100,p_offset:pdvhOffset});if(error)throw error;
  for(const v of data||[]){const line=pdvhEl('div');line.style.cssText='padding:10px;border-bottom:1px solid var(--border);display:flex;gap:12px;justify-content:space-between;flex-wrap:wrap';line.append(pdvhEl('span','#'+v.numero_venda+' · '+new Date(v.criado_em).toLocaleString('pt-BR')+' · '+v.cliente_nome+' · '+pdvhMoney(v.total)+(v.origem==='PDV Móvel'?' · PDV Móvel · Caixa móvel #'+v.caixa_numero+' · '+v.operador_nome:'')+(v.cancelada_em?' · Cancelada':'')));const b=pdvhEl('button','Detalhes');b.className='btn-secondary';b.onclick=()=>pdvhAbrir(v.id);line.append(b);$('pdvh-lista').append(line);}
  pdvhOffset+=(data||[]).length;$('pdvh-mais').classList.toggle('hidden',(data||[]).length<100);pdvhAviso('');
 }catch(e){pdvhAviso(e.message||e);}
}
async function pdvhAbrir(id){
 try{const {data,error}=await supabase.rpc('pdv_historico_detalhar',{p_venda:id});if(error)throw error;pdvhData=data;pdvhItens=(data.itens||[]).map(i=>({produto_id:i.produto_id,nome:i.nome,quantidade:Number(i.quantidade),preco_unitario:Number(i.preco_unitario)}));pdvhPag=(data.pagamentos||[]).map(p=>({forma_pagamento:p.forma_pagamento,valor:Number(p.valor)}));pdvhModo='consulta';pdvhRender();}catch(e){pdvhAviso(e.message||e); if(viewAtual==='lancamentos') alert(e.message||e);}
}
let pdvhModo='consulta',pdvhModal=null;
function pdvhFechar(){if(pdvhModal){pdvhModal.remove();pdvhModal=null;}}
function pdvhRender(){
 const d=pdvhData,root=$('pdvh-detalhe');root.replaceChildren();if(!d)return;
 pdvhFechar();
 const overlay=document.createElement('div');overlay.style.cssText='position:fixed;inset:0;background:rgba(7,25,46,.7);z-index:99999;display:flex;align-items:center;justify-content:center;padding:16px';
 const panel=document.createElement('div');panel.style.cssText='background:white;color:#142b46;width:min(760px,100%);max-height:92vh;overflow:auto;padding:26px;border-radius:16px;box-shadow:0 20px 70px #0006';
 overlay.append(panel);document.body.append(overlay);pdvhModal=overlay;
 overlay.onclick=e=>{if(e.target===overlay)pdvhFechar()};
 const header=pdvhEl('div');header.style.cssText='display:flex;justify-content:space-between;align-items:center;gap:12px';
 const heading=pdvhEl('h2',(pdvhModo==='consulta'?'Venda #':'Editar venda #')+d.venda.numero_venda);heading.style.margin='0';
 const close=pdvhEl('button','Fechar ✕');close.className='btn-secondary';close.onclick=pdvhFechar;header.append(heading,close);panel.append(header);
 const summary=pdvhEl('div','Cliente: '+(d.cliente_nome||'Consumidor')+'  •  Total: '+pdvhMoney(d.venda.total)+(d.venda.pdv_movel_caixa_id?' · PDV Móvel · Caixa móvel #'+d.venda.caixa_numero+' · '+(d.venda.operador_nome||'') : ''));
 summary.style.cssText='background:#edf5ff;padding:16px;border-radius:10px;margin:18px 0;font-weight:bold';panel.append(summary);
 const content=pdvhEl('div');panel.append(content);
 const section=(title)=>{const x=pdvhEl('div');x.style.cssText='border:1px solid #d8e1ed;border-radius:12px;padding:15px;margin:14px 0';const h=pdvhEl('h3',title);h.style.margin='0 0 12px';x.append(h);content.append(x);return x};
 const edit=pdvhModo==='edicao'&&d.editavel;
 const products=section('Produtos');
 for(let i=0;i<pdvhItens.length;i++){const item=pdvhItens[i],line=pdvhEl('div');line.style.cssText='display:flex;gap:10px;align-items:center;flex-wrap:wrap;padding:9px 0;border-bottom:1px solid #eee';
 line.append(pdvhEl('strong',item.nome));
 if(edit){for(const field of ['quantidade','preco_unitario']){const label=pdvhEl('label',field==='quantidade'?'Quantidade ':'Preço R$ ');const inp=pdvhEl('input');inp.type='number';inp.step=field==='quantidade'?'0.0001':'0.01';inp.min=field==='quantidade'?'0.0001':'0';inp.value=item[field];inp.style.width='100px';inp.oninput=()=>{item[field]=Number(inp.value);updateTotals()};label.append(inp);line.append(label)}
 const remove=pdvhEl('button','Remover');remove.className='btn-secondary';remove.onclick=()=>{pdvhItens.splice(i,1);pdvhRender()};line.append(remove);
 }else line.append(pdvhEl('span',item.quantidade+' × '+pdvhMoney(item.preco_unitario)+' = '+pdvhMoney(item.quantidade*item.preco_unitario)));products.append(line)}
 const payments=section('Pagamentos');
 for(let i=0;i<pdvhPag.length;i++){const item=pdvhPag[i],line=pdvhEl('div');line.style.cssText='display:flex;gap:10px;align-items:center;flex-wrap:wrap;padding:9px 0';
 if(edit){const sel=pdvhEl('select');for(const name of ['Dinheiro','Pix','Cartão de Débito','Cartão de Crédito']){const opt=pdvhEl('option',name);opt.value=name;sel.append(opt)}sel.value=item.forma_pagamento;sel.onchange=()=>item.forma_pagamento=sel.value;
 const inp=pdvhEl('input');inp.type='number';inp.step='0.01';inp.min='0.01';inp.value=item.valor;inp.style.width='120px';inp.oninput=()=>{item.valor=Number(inp.value);updateTotals()};
 const remove=pdvhEl('button','Remover');remove.className='btn-secondary';remove.onclick=()=>{pdvhPag.splice(i,1);pdvhRender()};line.append(sel,inp,remove);
 }else line.append(pdvhEl('span',item.forma_pagamento+' · '+pdvhMoney(item.valor)));payments.append(line)}
 const totalBox=pdvhEl('div');totalBox.style.cssText='background:#edf5ff;border-radius:10px;padding:15px;margin:16px 0;font-weight:bold';panel.append(totalBox);
 const updateTotals=()=>{const total=pdvhItens.reduce((n,i)=>n+i.quantidade*i.preco_unitario,0),paid=pdvhPag.reduce((n,p)=>n+p.valor,0);totalBox.textContent='Total dos produtos: '+pdvhMoney(total)+'   |   Pagamentos: '+pdvhMoney(paid)};
 updateTotals();
 const feedback=pdvhEl('div');feedback.style.cssText='color:#a61c1c;margin:10px 0';panel.append(feedback);
 const actions=pdvhEl('div');actions.style.cssText='display:flex;gap:10px;justify-content:flex-end;flex-wrap:wrap;margin-top:18px';panel.append(actions);
 if(!edit){
 if(d.editavel){const b=pdvhEl('button','Editar venda');b.className='btn-accent';b.onclick=()=>{pdvhModo='edicao';pdvhRender()};actions.append(b)}
 else if(d.cancelavel!==true) actions.append(pdvhEl('span','Somente consulta: venda protegida pelas regras de caixa, fiscal ou vínculos.'));
 if(d.cancelavel===true){
   const cancelarVenda=pdvhEl('button','Cancelar venda');cancelarVenda.className='btn-secondary';cancelarVenda.style.color='#b42318';
   cancelarVenda.onclick=async()=>{
     if(!confirm('Confirma cancelar a venda #'+d.venda.numero_venda+'? O estoque será devolvido e o histórico da venda e do cupom será mantido.'))return;
     cancelarVenda.disabled=true;feedback.textContent='Cancelando venda…';
     try{const {error}=await supabase.rpc('pdv_historico_alterar',{p_venda:d.venda.id,p_itens:null,p_pagamentos:null,p_cliente:null,p_excluir:true});if(error)throw error;pdvhFechar();if(viewAtual==='lancamentos') window.lancamentosRecarregar?.(); else await pdvhListar(true);pdvhAviso('Venda cancelada. Estoque devolvido e histórico preservado.');}
     catch(e){feedback.textContent='Não foi possível cancelar: '+(e.message||e);cancelarVenda.disabled=false;}
   };actions.append(cancelarVenda);
 }
 actions.append(close.cloneNode(true));actions.lastChild.onclick=pdvhFechar;return;
 }
 const addPayment=pdvhEl('button','+ Pagamento');addPayment.className='btn-secondary';addPayment.onclick=()=>{pdvhPag.push({forma_pagamento:'Dinheiro',valor:0});pdvhRender()};payments.append(addPayment);
 const productSearch=section('Adicionar produto'),query=pdvhEl('input'),results=pdvhEl('div');query.placeholder='Nome ou código do produto';
 const search=pdvhEl('button','Buscar produto');search.className='btn-secondary';search.onclick=async()=>{const term=query.value.trim().replace(/[%,()]/g,'');if(!term)return;const {data,error}=await supabase.from('produtos').select('id,nome,codigo,preco_venda').or('nome.ilike.%'+term+'%,codigo.ilike.%'+term+'%').limit(15);if(error){feedback.textContent=error.message;return}results.replaceChildren();for(const p of data||[]){const b=pdvhEl('button',p.nome+' · '+pdvhMoney(p.preco_venda));b.className='btn-secondary';b.onclick=()=>{pdvhItens.push({produto_id:p.id,nome:p.nome,quantidade:1,preco_unitario:Number(p.preco_venda)});pdvhRender()};results.append(b)}};
 productSearch.append(query,search,results);
 const customer=section('Cliente'),customerQuery=pdvhEl('input'),customerSelect=pdvhEl('select');customerQuery.placeholder='Pesquisar cliente';
 const empty=pdvhEl('option','Consumidor');empty.value='';customerSelect.append(empty);
 if(d.venda.cliente_id){const opt=pdvhEl('option',d.cliente_nome||'Cliente');opt.value=d.venda.cliente_id;customerSelect.append(opt);customerSelect.value=opt.value}
 const customerSearch=pdvhEl('button','Buscar cliente');customerSearch.className='btn-secondary';customerSearch.onclick=async()=>{const t=customerQuery.value.trim().replace(/[%,()]/g,'');const {data,error}=await supabase.from('clientes').select('id,nome').ilike('nome','%'+t+'%').limit(30);if(error){feedback.textContent=error.message;return}customerSelect.replaceChildren(empty);for(const c of data||[]){const o=pdvhEl('option',c.nome);o.value=c.id;customerSelect.append(o)}};
 customer.append(customerQuery,customerSearch,customerSelect);
 const cancel=pdvhEl('button','Cancelar');cancel.className='btn-secondary';cancel.onclick=()=>{pdvhModo='consulta';pdvhAbrir(d.venda.id)};actions.append(cancel);
 for(const del of [false,true]){const b=pdvhEl('button',del?'Excluir venda':'Salvar alterações');b.className=del?'btn-secondary':'btn-accent';b.onclick=async()=>{
 const total=Math.round(pdvhItens.reduce((n,i)=>n+i.quantidade*i.preco_unitario,0)*100),paid=Math.round(pdvhPag.reduce((n,p)=>n+p.valor,0)*100);
 if(!del&&(pdvhItens.length===0||pdvhPag.length===0||total!==paid)){feedback.textContent='Não é possível salvar: o total dos pagamentos precisa ser igual ao total dos produtos.';return}
 if(!del&&(pdvhItens.some(i=>!i.produto_id||!(i.quantidade>0)||i.preco_unitario<0)||pdvhPag.some(p=>!(p.valor>0)))){feedback.textContent='Confira quantidades, preços e valores dos pagamentos.';return}
 if(!confirm(del?'Confirma excluir esta venda?':'Confirma salvar as alterações?'))return;
 b.disabled=true;feedback.textContent='';
 try{const {error}=await supabase.rpc('pdv_historico_alterar',{p_venda:d.venda.id,p_itens:pdvhItens.map(({produto_id,quantidade,preco_unitario})=>({produto_id,quantidade,preco_unitario})),p_pagamentos:pdvhPag,p_cliente:customerSelect.value||null,p_excluir:del});if(error)throw error;pdvhFechar();if(viewAtual==='lancamentos') window.lancamentosRecarregar?.(); else await pdvhListar(true);pdvhAviso(del?'Venda excluída.':'Alterações salvas com sucesso.')}catch(e){feedback.textContent='Não foi possível salvar: '+(e.message||e)}finally{b.disabled=false}
 };actions.append(b)}
}
$('pdvh-buscar').onclick=()=>pdvhListar(true);$('pdvh-mais').onclick=()=>pdvhListar(false);$('pdvh-busca').onkeydown=e=>{if(e.key==='Enter'){e.preventDefault();pdvhListar(true)}};

function crAviso(id, texto, tipo){
  msgBox(id, texto, tipo);
  if(id === 'cr-msg-det'){
    clearTimeout(crMsgTimer);
    if(tipo === 'success') crMsgTimer = setTimeout(() => msgBox('cr-msg-det', ''), 6000);
  }
}

// ---- lista de clientes com títulos em aberto ----
function crRecarregar(){
  if(crClienteAtual) crCarregarTitulos();
  else crCarregarResumo();
}

async function crCarregarResumo(){
  const seq = ++crResumoSeq, sq = crSeq;
  const busca = $('cr-busca').value.trim();
  try {
    const { data, error } = await supabase.rpc('contas_receber_resumo', { p_busca: busca || null });
    if(error) throw error;
    if(seq !== crResumoSeq || sq !== crSeq) return;
    crClientes = (data && Array.isArray(data.clientes)) ? data.clientes : [];
    crRenderClientes(data && data.totais, !!busca);
  } catch(e){
    if(seq !== crResumoSeq || sq !== crSeq) return;
    crAviso('cr-msg', msgErroRpc(e, 'Não foi possível carregar as contas a receber. Tente de novo.'));
  }
}

function crRenderClientes(totais, comBusca){
  try { $('btn-cr-recuperar').classList.toggle('hidden', !crLerTentativa()); } catch(e){ $('btn-cr-recuperar').classList.remove('hidden'); }
  msgBox('cr-msg', '');
  const box = $('cr-clientes');
  const t = totais || {};
  $('cr-resumo-linha').textContent = crClientes.length
    ? `${crClientes.length === 1 ? '1 cliente' : crClientes.length + ' clientes'} com valores em aberto · total ${brl(t.saldo_aberto)}${Number(t.saldo_vencido) > 0 ? ' · vencido ' + brl(t.saldo_vencido) : ''}`
    : '';
  if(!crClientes.length){
    box.innerHTML = `<div class="cr-vazio">${comBusca ? 'Nenhum cliente encontrado com valores em aberto.' : 'Nenhum cliente com valores em aberto. 🎉'}</div>`;
    return;
  }
  box.innerHTML = crClientes.map(c => {
    const n = Number(c.qtd_titulos) || 0;
    const tags = (Number(c.saldo_vencido) > 0 ? `<span class="cr-tag venc">Vencido ${brl(c.saldo_vencido)}</span>` : '')
               + (Number(c.qtd_titulos_venda_cancelada) > 0 ? '<span class="cr-tag aviso">⚠ Venda cancelada</span>' : '');
    return `<button type="button" class="cr-cliente" data-cliente="${escapeHtml(c.cliente_id)}">
      <span class="cr-cliente-nome">${escapeHtml(c.cliente_nome)}</span>
      <span class="cr-cliente-qtd">${n === 1 ? '1 título em aberto' : n + ' títulos em aberto'}</span>
      <span class="cr-cliente-saldo">${brl(c.saldo_aberto)}</span>
      ${tags ? `<span>${tags}</span>` : ''}
    </button>`;
  }).join('');
}

function crAbrirCliente(clienteId){
  const c = crClientes.find(x => x.cliente_id === clienteId);
  if(!c) return;
  crClienteAtual = { cliente_id: c.cliente_id, cliente_nome: c.cliente_nome };
  $('cr-status-titulos').value = 'aberto';
  crSel.clear(); crTitulos = [];
  msgBox('cr-msg-det', '');
  $('cr-det-nome').textContent = c.cliente_nome;
  $('cr-det-sub').textContent = '';
  $('cr-titulos').innerHTML = '<div class="cr-vazio" style="grid-column:auto;border:none;">Carregando...</div>';
  $('cr-tela-clientes').classList.add('hidden');
  $('cr-tela-cliente').classList.remove('hidden');
  crAtualizarBarra();
  crCarregarTitulos();
}

function crVoltarParaClientes(){
  if(crOcupado) return;
  crClienteAtual = null; crTitulos = []; crSel.clear();
  $('cr-tela-cliente').classList.add('hidden');
  $('cr-tela-clientes').classList.remove('hidden');
  crCarregarResumo();
}

async function crCarregarTitulos(){
  const cli = crClienteAtual;
  if(!cli) return false;
  const seq = ++crTitSeq, sq = crSeq;
  try {
    const { data, error } = await supabase.rpc('contas_receber_listar',
      { p_cliente_id: cli.cliente_id, p_status: $('cr-status-titulos').value, p_limite: 500, p_offset: 0 });
    if(error) throw error;
    if(seq !== crTitSeq || sq !== crSeq || !crClienteAtual || crClienteAtual.cliente_id !== cli.cliente_id) return false;
    crTitulos = (data && Array.isArray(data.titulos)) ? data.titulos : [];
    crTotalRegistros = Number(data && data.total_registros) || crTitulos.length;
    const vivos = new Set(crTitulos.filter(t => ['aberto','parcialmente_pago'].includes(t.status)).map(t => t.titulo_id));
    Array.from(crSel).forEach(id => { if(!vivos.has(id)) crSel.delete(id); });      // selecionado que já não está em aberto sai
    crRenderTitulos();
    return true;
  } catch(e){
    if(seq === crTitSeq && sq === crSeq) crAviso('cr-msg-det', msgErroRpc(e, 'Não foi possível carregar os títulos. Tente de novo.'));
    return false;
  }
}

function crRenderTitulos(){
  const box = $('cr-titulos');
  const n = crTitulos.length;
  $('cr-det-sub').textContent = n === 1 ? '1 título' : `${n} títulos`;
  if(!n){
    box.innerHTML = '<div class="cr-vazio" style="grid-column:auto;border:none;">Nenhum título neste filtro.</div>';
    crAtualizarBarra();
    return;
  }
  box.innerHTML = crTitulos.map(t => {
    const sel = crSel.has(t.titulo_id);
    const aberto = t.status === 'aberto';                       // só título totalmente em aberto pode ser cancelado
    const selecionavel = ['aberto','parcialmente_pago'].includes(t.status);
    const historico = (t.recebimentos || []).map(h => `<p>${escapeHtml(cxDataHora(h.recebido_em))} · ${brl(h.valor)} · saldo após ${brl(h.saldo_depois)} · ${escapeHtml(h.caixa_tipo ? `Caixa ${h.caixa_tipo} nº ${h.caixa_numero}` : 'Recebimento antigo sem caixa identificado')} · ${escapeHtml(h.usuario || '—')}<br>${(h.formas || []).map(f => `${escapeHtml(f.forma)}: ${brl(f.valor)}`).join(' · ')}</p>`).join('');
    return `<div class="cr-tit${sel ? ' sel' : ''}" data-titulo="${escapeHtml(t.titulo_id)}">
      <input type="checkbox" ${sel ? 'checked' : ''} ${selecionavel ? '' : 'disabled'} aria-label="Selecionar título da venda ${escapeHtml(t.numero_venda)}">
      <span class="cr-tit-venc">${escapeHtml(dataBR(t.vencimento))}${t.vencido ? ' <span class="cr-tag venc">Vencido</span>' : ''}</span>
      <span class="cr-tit-venda">Venda nº ${escapeHtml(t.numero_venda)}<small>${escapeHtml(t.status)} · ${escapeHtml(t.tipo_caixa ? 'Origem: '+t.tipo_caixa : 'Origem não identificada')}</small>${t.venda_cancelada ? '<small><span class="cr-tag aviso">⚠ Venda de origem cancelada</span></small>' : ''}</span>
      <span class="cr-tit-valor">${brl(t.saldo_aberto)}</span>
      ${aberto ? '<button type="button" class="cr-mais" aria-label="Mais ações" title="Mais ações">&#8942;</button>' : '<span></span>'}
      ${historico ? `<details style="grid-column:1/-1"><summary>Histórico de recebimentos</summary>${historico}</details>` : ''}
    </div>`;
  }).join('') + (crTotalRegistros > crTitulos.length ? `<div class="cr-vazio" style="grid-column:auto;border:none;">Mostrando os ${crTitulos.length} primeiros de ${crTotalRegistros} títulos.</div>` : '');
  crAtualizarBarra();
}

function crSelCentavos(){
  return crTitulos.reduce((s, t) => s + (crSel.has(t.titulo_id) ? centavos(t.saldo_aberto) : 0), 0);
}

function crAtualizarBarra(){
  const n = crSel.size, c = crSelCentavos();
  $('cr-sel-qtd').textContent = n === 0 ? 'Nenhum título selecionado' : n === 1 ? '1 título selecionado' : `${n} títulos selecionados`;
  $('cr-sel-total').textContent = brlCent(c);
  const b = $('btn-cr-receber');
  const fiscal = $('btn-cr-fiscal');
  fiscal.classList.toggle('hidden', !podeAcessar('fiscal'));
  fiscal.disabled = !n || crOcupado || crFiscalValidando;
  let pendente = false;
  try { pendente = !!crLerTentativa(); } catch(e){ pendente = true; }
  $('btn-cr-recuperar').classList.toggle('hidden', !pendente);
  b.disabled = (n === 0 && !pendente) || crOcupado;
  b.textContent = pendente ? 'RECUPERAR RECEBIMENTO PENDENTE' : n === 0 ? 'RECEBER' : 'RECEBER ' + brlCent(c);
  const todos = $('cr-sel-todos');
  const aptos = crTitulos.filter(t => ['aberto','parcialmente_pago'].includes(t.status)).length;
  todos.checked = aptos > 0 && n === aptos;
  todos.indeterminate = n > 0 && n < aptos;
  todos.disabled = aptos === 0;
}

function crAlternar(id, marcar){
  const titulo = crTitulos.find(t => t.titulo_id === id);
  if(!titulo || !['aberto','parcialmente_pago'].includes(titulo.status)) return;
  if(marcar === undefined) marcar = !crSel.has(id);
  if(marcar) crSel.add(id); else crSel.delete(id);
  const row = $('cr-titulos').querySelector(`.cr-tit[data-titulo="${CSS.escape(id)}"]`);
  if(row){ row.classList.toggle('sel', marcar); const cb = row.querySelector('input[type=checkbox]'); if(cb) cb.checked = marcar; }
  crAtualizarBarra();
}

function crFecharMenus(){ document.querySelectorAll('.cr-menu').forEach(m => m.remove()); }

$('btn-cr-fiscal').addEventListener('click', async ()=>{
  if(crOcupado || crFiscalValidando || viewAtual!=='financeiro' || !crClienteAtual || !podeAcessar('fiscal')) return;
  const cliente=crClienteAtual.cliente_id, sequencia=crSeq, carregamento=crTitSeq;
  const selecionados=new Set(crSel);
  const ids=[...new Set(crTitulos.filter(t=>crSel.has(t.titulo_id)&&t.cliente_id===cliente&&t.venda_id&&!t.venda_cancelada).map(t=>t.venda_id))];
  if(!ids.length){ crAviso('cr-msg-det','Selecione títulos de vendas válidas.'); return; }
  crFiscalValidando=true;
  crAtualizarBarra();
  try {
    const {data}=await supabase.auth.getSession();
    const usuario=data?.session?.user?.id, empresa=await obterEmpresaId();
    if(!usuario || !empresa) throw Error('Não foi possível validar a sessão fiscal.');
    const {listarVendasSemEmissao}=await import(new URL('./fiscal-nfe55.js?v=20261126-fila-financeiro', location.href).href);
    const vendas=await listarVendasSemEmissao(supabase,empresa,cliente,ids);
    const sessao=await supabase.auth.getSession();
    const empresaAtual=await obterEmpresaId();
    if(sequencia!==crSeq || carregamento!==crTitSeq || crOcupado ||
       crSel.size!==selecionados.size || [...selecionados].some(id=>!crSel.has(id)) || viewAtual!=='financeiro' || crClienteAtual?.cliente_id!==cliente ||
       sessao.data?.session?.user?.id!==usuario || empresaAtual!==empresa) return;
    if(!vendas.length){ crAviso('cr-msg-det','Nenhuma das vendas selecionadas está sem registro fiscal e disponível para conferência.'); return; }
    abrirView('fiscal',{empresa,usuario,cliente,vendas,ignoradas:ids.length-vendas.length});
  } catch(e) {
    if(sequencia===crSeq) crAviso('cr-msg-det','Não foi possível preparar a seleção no Fiscal. Confira o acesso e tente novamente.');
  } finally { crFiscalValidando=false; crAtualizarBarra(); }
});

// ---- receber títulos selecionados ----
function crAssinatura(ids){ return ids.slice().sort().join(','); }
function crLerTentativa(){
  const texto = sessionStorage.getItem('florest.cr.tentativa.' + acesso.userId);
  return texto ? JSON.parse(texto) : null;
}
function crSalvarTentativa(r){
  const chave = 'florest.cr.tentativa.' + acesso.userId;
  if(r) sessionStorage.setItem(chave, JSON.stringify(r));
  else sessionStorage.removeItem(chave);
}
function crMostrarReceber(r){
  crReceber = r;
  $('cr-rec-cliente').textContent = r.cliente_nome;
  $('cr-rec-qtd').textContent = r.ids.length === 1 ? '1 título' : r.ids.length + ' títulos';
  $('cr-rec-total').textContent = 'Saldo da seleção: ' + brlCent(r.saldoCent);
  $('cr-rec-caixa').textContent = 'Destino automático: Caixa ' + r.caixa.tipo_caixa + ' nº ' + r.caixa.numero;
  $('cr-rec-valor').value = pdvCentavosParaTexto(r.alvoCent);
  msgBox('cr-rec-msg', r.pendente ? 'Há uma tentativa com resultado desconhecido. Confirme novamente para recuperar a mesma operação, sem duplicar a baixa.' : '');
  crRenderReceber();
  $('modal-cr-receber').classList.remove('hidden');
}
async function crAbrirReceber(){
  if(crOcupado) return;
  try {
    const pendente = crLerTentativa();
    if(pendente){ crMostrarReceber({ ...pendente, pendente: true }); return; }
  } catch(e){ crAviso('cr-msg', 'Não foi possível ler a tentativa pendente desta sessão. Confira antes de receber.'); return; }
  if(!crClienteAtual || crSel.size === 0) return;
  const antes = crAssinatura(Array.from(crSel));
  crOcupado = true; crAtualizarBarra();
  try {
    const ok = await crCarregarTitulos();
    const ids = Array.from(crSel);
    if(!ok || !ids.length || crAssinatura(ids) !== antes){
      crAviso('cr-msg-det', 'A seleção mudou. Confira os títulos antes de receber.'); return;
    }
    const {data,error} = await supabase.rpc('contas_receber_preparar', {p_titulos:ids});
    if(error) throw error;
    crMostrarReceber({ids,cliente_nome:data.cliente_nome,titulos:data.titulos,caixa:data.caixa,
      saldoCent:centavos(data.saldo_total),alvoCent:centavos(data.saldo_total),pagamentos:[],chave:null,pendente:false});
  } catch(e){ crAviso('cr-msg-det', msgErroRpc(e,'Não foi possível preparar o recebimento.')); }
  finally { crOcupado = false; if(crReceber) crRenderReceber(); crAtualizarBarra(); }
}
function crRenderReceber(){
  const r = crReceber;
  if(!r) return;
  const soma = r.pagamentos.reduce((s,p) => s+p.centavos,0);
  const valido = Number.isSafeInteger(r.alvoCent) && r.alvoCent > 0 && r.alvoCent <= r.saldoCent;
  $('cr-rec-valor').disabled = crOcupado || r.pendente;
  $('cr-rec-valor-forma').disabled = crOcupado || r.pendente || !valido || soma >= r.alvoCent;
  $('cr-rec-valor-forma').value = valido && soma < r.alvoCent ? pdvCentavosParaTexto(r.alvoCent-soma) : '';
  $('cr-formas').querySelectorAll('.cmd-forma').forEach(b => { b.disabled = crOcupado || r.pendente || !valido || soma >= r.alvoCent; });
  $('cr-rec-pagamentos').innerHTML = r.pagamentos.map((p,i) =>
    '<p>' + escapeHtml(p.forma_pagamento) + ': ' + brlCent(p.centavos) +
    (r.pendente || crOcupado ? '' : ' <button type="button" class="link-btn" data-cr-remover="' + i + '">Remover</button>') + '</p>').join('');
  $('cr-rec-restante').textContent = valido ? 'Falta distribuir nas formas: ' + brlCent(Math.max(0,r.alvoCent-soma)) : 'Informe um valor maior que zero e até o saldo da seleção.';
  let restante = valido ? r.alvoCent : 0;
  $('cr-rec-titulos').innerHTML = r.titulos.map(t => {
    const valor = Math.min(centavos(t.saldo_aberto),restante);
    restante -= valor;
    return '<p><b>Venda nº ' + escapeHtml(t.numero_venda) + '</b><br>Original: ' + brl(t.valor_original) +
      ' · Já recebido: ' + brl(t.valor_recebido) + ' · Saldo: ' + brl(t.saldo_aberto) +
      '<br>Receber agora neste título: ' + brlCent(valor) + '</p>';
  }).join('') + (r.ids.length > 1 ? '<small>Distribuição automática por vencimento, criação e ID, na ordem exibida.</small>' : '');
  $('btn-cr-rec-ok').disabled = crOcupado || !valido || soma !== r.alvoCent;
}
function crMarcarForma(forma){
  const r = crReceber;
  if(!r || crOcupado || r.pendente || !forma) return;
  const valor = pdvParseValorCentavos($('cr-rec-valor-forma').value);
  const soma = r.pagamentos.reduce((s,p) => s+p.centavos,0);
  if(valor === null || valor <= 0 || valor > r.alvoCent-soma || r.pagamentos.length >= 10){
    msgBox('cr-rec-msg','Informe um valor válido para esta forma, até o restante (máximo de 10 lançamentos).'); return;
  }
  r.pagamentos.push({forma_pagamento:forma,centavos:valor});
  crRenderReceber();
}
function crFecharReceber(){
  if(crOcupado) return;
  $('modal-cr-receber').classList.add('hidden');
  crReceber = null;
}
async function crConfirmarReceber(){
  const r = crReceber;
  if(crOcupado || !r) return;
  const soma = r.pagamentos.reduce((s,p) => s+p.centavos,0);
  if(!Number.isSafeInteger(r.alvoCent) || r.alvoCent <= 0 || r.alvoCent > r.saldoCent || soma !== r.alvoCent){
    msgBox('cr-rec-msg','Confira o valor recebido e distribua exatamente esse valor nas formas.'); return;
  }
  const pagamentos = r.pagamentos.map(p => ({forma_pagamento:p.forma_pagamento,valor:reaisDeCentavos(p.centavos)}));
  const assinatura = JSON.stringify({ids:r.ids.slice().sort(),pagamentos});
  const sq = crSeq;
  crOcupado = true;
  const btn = $('btn-cr-rec-ok'); const txt = btn.textContent;
  btn.textContent = 'Recebendo...'; $('btn-cr-rec-cancelar').disabled = true;
  let ok = false;
  try {
    if(!r.chave){ r.chave = crChaves.get(assinatura) || novaChaveUuid(); crChaves.set(assinatura,r.chave); }
    crSalvarTentativa(r); // persistir ANTES da chamada; nunca enviar sem a chave durável
    r.pendente = true; crRenderReceber();
    const {data,error} = await supabase.rpc('contas_receber_receber', {
      p_titulos:r.ids,p_pagamentos:pagamentos,p_chave_idempotencia:r.chave
    });
    if(error) throw error;
    if(!data || !data.recebimento_id || !data.caixa || !Array.isArray(data.rateio)) throw new Error('Resposta incompleta do recebimento; repita a mesma tentativa.');
    if(sq !== crSeq) return;
    crSalvarTentativa(null);
    ok = true; crChaves.delete(assinatura);
    const d = data || {};
    $('modal-cr-receber').classList.add('hidden'); crReceber = null;
    const saldo = (d.rateio || []).reduce((s,t) => s+Number(t.saldo_depois),0);
    $('cr-ok-corpo').innerHTML = [
      ['Cliente',r.cliente_nome],['Títulos com recebimento',String(d.quantidade_titulos || r.ids.length)],
      ['Valor recebido',brl(d.valor_total)],['Saldo dos títulos movimentados',brl(saldo)],
      ['Caixa',d.caixa ? d.caixa.tipo_caixa + ' nº ' + d.caixa.numero : '—'],
      ['Formas',r.pagamentos.map(p => p.forma_pagamento + ': ' + brlCent(p.centavos)).join(' · ')]
    ].map(([k,v]) => '<div><span>' + escapeHtml(k) + '</span><b>' + escapeHtml(v) + '</b></div>').join('');
    crSel.clear(); $('modal-cr-ok').classList.remove('hidden');
    crOcupado = false;
    if(crClienteAtual) await crCarregarTitulos(); else await crCarregarResumo();
  } catch(e){
    if(sq === crSeq){
      if(e && e.details === 'CR_ETAPA2_SEM_RECEBIMENTO'){
        crSalvarTentativa(null); r.pendente = false; r.chave = null; crChaves.delete(assinatura);
        msgBox('cr-rec-msg',msgErroRpc(e,'Nada foi recebido. Confira os valores e o caixa e tente de novo.'));
        crCarregarTitulos();
      } else {
        msgBox('cr-rec-msg','Não foi possível confirmar o resultado. Confirme novamente a mesma tentativa para recuperar o recibo sem duplicar. ' + msgErroRpc(e,'Confira a conexão.'));
      }
    }
  } finally {
    crOcupado = false;
    if(sq === crSeq){
      btn.textContent = txt; $('btn-cr-rec-cancelar').disabled = false;
      if(!ok && crReceber) crRenderReceber();
      crAtualizarBarra();
    }
  }
}

// ---- cancelar título (ação financeira; NÃO cancela a venda) ----
function crAbrirCancelar(tituloId){
  const t = crTitulos.find(x => x.titulo_id === tituloId);
  if(!t || crOcupado) return;
  crCancelar = t;
  $('cr-can-cliente').textContent = crClienteAtual ? crClienteAtual.cliente_nome : (t.cliente_nome || '');
  $('cr-can-info').textContent = `Venda nº ${t.numero_venda} · vence em ${dataBR(t.vencimento)}`;
  $('cr-can-valor').textContent = brl(t.saldo_aberto);
  $('cr-can-motivo').value = '';
  msgBox('cr-can-msg', '');
  $('modal-cr-cancelar').classList.remove('hidden');
  setTimeout(() => $('cr-can-motivo').focus(), 0);
}
function crFecharCancelar(){
  if(crOcupado) return;
  $('modal-cr-cancelar').classList.add('hidden');
  crCancelar = null;
}
async function crConfirmarCancelar(){
  const t = crCancelar;
  if(crOcupado || !t) return;
  const motivo = $('cr-can-motivo').value.trim();
  if(motivo.length < 3){ msgBox('cr-can-msg', 'Informe o motivo do cancelamento (mínimo 3 letras).'); $('cr-can-motivo').focus(); return; }
  const sq = crSeq;
  crOcupado = true;
  const btn = $('btn-cr-can-ok'); const txt = btn.textContent;
  btn.disabled = true; btn.textContent = 'Cancelando...';
  $('btn-cr-can-voltar').disabled = true;
  try {
    const { error } = await supabase.rpc('contas_receber_cancelar', { p_titulo_id: t.titulo_id, p_motivo: motivo });
    if(error) throw error;
    if(sq !== crSeq) return;
    $('modal-cr-cancelar').classList.add('hidden');
    crCancelar = null;
    crSel.delete(t.titulo_id);
    crAviso('cr-msg-det', 'Título cancelado. A venda NÃO foi cancelada.', 'success');
    crOcupado = false;
    await crCarregarTitulos();
  } catch(e){
    if(sq === crSeq){
      msgBox('cr-can-msg', msgErroRpc(e, 'Não foi possível cancelar o título. Atualize a tela e tente novamente.'));
      crCarregarTitulos();
    }
  } finally {
    crOcupado = false;
    btn.disabled = false; btn.textContent = txt;
    $('btn-cr-can-voltar').disabled = false;
    if(sq === crSeq) crAtualizarBarra();
  }
}

// ---- ligações (registradas UMA vez) ----
$('fin-aba-resumo').addEventListener('click', () => finSelecionarAba('resumo'));
$('fin-aba-receber').addEventListener('click', () => finSelecionarAba('receber'));
$('fin-aba-historico').addEventListener('click', () => finSelecionarAba('historico'));
$('cr-busca').addEventListener('input', debounce(() => { if(!crClienteAtual) crCarregarResumo(); }, 300));
$('cr-clientes').addEventListener('click', (e) => {
  const b = e.target.closest('.cr-cliente');
  if(b) crAbrirCliente(b.dataset.cliente);
});
$('btn-cr-voltar').addEventListener('click', crVoltarParaClientes);
$('cr-sel-todos').addEventListener('change', (e) => {
  if(e.target.checked) crTitulos.filter(t => ['aberto','parcialmente_pago'].includes(t.status)).forEach(t => crSel.add(t.titulo_id)); else crSel.clear();
  crRenderTitulos();
});
$('cr-titulos').addEventListener('click', (e) => {
  if(e.target.closest('details')) return;
  const mais = e.target.closest('.cr-mais');
  const menuItem = e.target.closest('.cr-menu button');
  const row = e.target.closest('.cr-tit');
  if(menuItem && row){ crFecharMenus(); crAbrirCancelar(row.dataset.titulo); return; }
  if(mais && row){
    const aberto = row.querySelector('.cr-menu');
    crFecharMenus();
    if(!aberto){
      const m = document.createElement('div');
      m.className = 'cr-menu';
      m.innerHTML = '<button type="button">Cancelar título</button>';
      row.appendChild(m);
    }
    e.stopPropagation();
    return;
  }
  crFecharMenus();
  if(!row) return;
  if(e.target.matches('input[type=checkbox]')) crAlternar(row.dataset.titulo, e.target.checked);   // a própria caixa já mudou
  else crAlternar(row.dataset.titulo);                                                              // clicar na linha também marca
});
document.addEventListener('click', (e) => { if(!e.target.closest('.cr-mais, .cr-menu')) crFecharMenus(); });
$('btn-cr-receber').addEventListener('click', crAbrirReceber);
$('btn-cr-recuperar').addEventListener('click', crAbrirReceber);
$('cr-status-titulos').addEventListener('change', () => { if(crOcupado) return; crSel.clear(); crCarregarTitulos(); });
$('cr-rec-valor').addEventListener('input', () => {
  if(!crReceber || crOcupado || crReceber.pendente) return;
  crReceber.alvoCent = pdvParseValorCentavos($('cr-rec-valor').value);
  crReceber.pagamentos = []; crReceber.chave = null; crRenderReceber();
});
$('cr-rec-pagamentos').addEventListener('click', e => {
  const b = e.target.closest('[data-cr-remover]');
  if(!b || !crReceber || crReceber.pendente || crOcupado) return;
  crReceber.pagamentos.splice(Number(b.dataset.crRemover),1); crReceber.chave = null; crRenderReceber();
});
$('cr-formas').addEventListener('click', (e) => {
  const b = e.target.closest('.cmd-forma');
  if(!b || crOcupado || !crReceber) return;
  msgBox('cr-rec-msg', '');
  crMarcarForma(b.dataset.forma);
});
$('btn-cr-rec-cancelar').addEventListener('click', crFecharReceber);
$('btn-cr-rec-ok').addEventListener('click', crConfirmarReceber);
$('modal-cr-receber').addEventListener('click', (e) => { if(e.target.id === 'modal-cr-receber') crFecharReceber(); });
$('btn-cr-ok').addEventListener('click', () => { $('modal-cr-ok').classList.add('hidden'); });
$('btn-cr-can-voltar').addEventListener('click', crFecharCancelar);
$('btn-cr-can-ok').addEventListener('click', crConfirmarCancelar);
$('cr-can-motivo').addEventListener('keydown', (e) => { if(e.key === 'Enter'){ e.preventDefault(); crConfirmarCancelar(); } });
$('modal-cr-cancelar').addEventListener('click', (e) => { if(e.target.id === 'modal-cr-cancelar') crFecharCancelar(); });
document.addEventListener('keydown', (e) => {
  if(e.key !== 'Escape') return;
  if(!$('modal-cr-ok').classList.contains('hidden')){ $('btn-cr-ok').click(); }
  else if(!$('modal-cr-cancelar').classList.contains('hidden')){ crFecharCancelar(); }
  else if(!$('modal-cr-receber').classList.contains('hidden')){ crFecharReceber(); }
});

// Logout / troca de usuário
function crReset(){
  crSeq++;
  crClientes = []; crClienteAtual = null; crTitulos = []; crTotalRegistros = 0; crSel.clear(); crChaves.clear();
  crOcupado = false; crReceber = null; crCancelar = null;
  ['modal-cr-receber', 'modal-cr-ok', 'modal-cr-cancelar'].forEach(id => $(id).classList.add('hidden'));
  $('cr-clientes').innerHTML = ''; $('cr-titulos').innerHTML = ''; $('cr-busca').value = '';
  $('cr-tela-cliente').classList.add('hidden'); $('cr-tela-clientes').classList.remove('hidden');
  ['cr-msg', 'cr-msg-det', 'cr-rec-msg', 'cr-can-msg'].forEach(id => { $(id).innerHTML = ''; });
  finAbaAtual = 'resumo';
  $('fin-aba-resumo').classList.add('active'); $('fin-aba-receber').classList.remove('active');
  $('fin-pane-resumo').classList.remove('hidden'); $('fin-pane-receber').classList.add('hidden');
  $('btn-nova-despesa').classList.remove('hidden');
}

// ---------- ETAPA 3: Contas a Pagar (somente RPCs; sem saldo editável no cliente) ----------
let cpItens = [], cpOffset = 0, cpBusy = false, cpSeq = 0, cpLoadSeq = 0;
let cpEmpresa = null, cpPagamento = null, cpCriacao = null;
function cpStorage(valor){
  if(!cpEmpresa || !acesso.userId) throw new Error('Empresa ou sessão indisponível.');
  const k = 'florest.cp.' + acesso.userId + '.' + cpEmpresa;
  if(arguments.length){ if(valor) sessionStorage.setItem(k,JSON.stringify(valor)); else sessionStorage.removeItem(k); }
  else { const v=sessionStorage.getItem(k); return v ? JSON.parse(v) : null; }
}
function cpFormEstado(){
  const travado = cpBusy || !!cpCriacao;
  $('form-cp').querySelectorAll('input,select,textarea,button[type="submit"]').forEach(e => { e.disabled=travado; });
  if(!travado) $('cp-quantidade').disabled=$('cp-tipo').value==='unica';
}
function cpTipo(){
  const recorrente=$('cp-tipo').value==='recorrente';
  $('cp-dia-campo').classList.toggle('hidden',!recorrente);
  $('cp-valor-rotulo').textContent=recorrente ? 'Valor de cada mês' : 'Valor total';
  if($('cp-tipo').value==='unica') $('cp-quantidade').value='1';
  $('cp-regra').textContent=recorrente
    ? 'Uma conta por mês, sem pagamento automático. Dias inexistentes usam o último dia do mês.'
    : 'Só gera obrigações, sem saída de caixa. Parcelas mensais dividem o total e os centavos, preservando o dia original quando possível.';
  cpFormEstado();
}
async function cpCarregar(){
  const sq=cpSeq, load=++cpLoadSeq;
  try {
    const empresa=await obterEmpresaId();
    if(sq!==cpSeq || load!==cpLoadSeq) return;
    cpEmpresa=empresa;
    const pend=cpStorage();
    $('btn-cp-recuperar').classList.toggle('hidden',!pend);
    const {data,error}=await supabase.rpc('contas_pagar_listar',{p_status:$('cp-status').value,p_offset:cpOffset});
    if(error) throw error;
    if(sq!==cpSeq || load!==cpLoadSeq) return;
    cpItens=data.itens || [];
    $('cp-alerta').textContent=String(data.vencidas||0)+' conta(s) vencida(s) e '+String(data.proximas||0)+' a vencer nos próximos 7 dias.';
    $('cp-lista').innerHTML=cpItens.map(d => {
      const hist=(d.historico||[]).map(p => '<p>'+escapeHtml(cxDataHora(p.em))+' · '+brl(p.valor)+' · Caixa '+escapeHtml(p.caixa.tipo_caixa)+' nº '+escapeHtml(p.caixa.numero)+' · '+escapeHtml(p.usuario)+'<br>'+(p.formas||[]).map(f=>escapeHtml(f.forma)+': '+brl(f.valor)).join(' · ')+'</p>').join('');
      const origem=d.origem ? escapeHtml(d.origem) : (Number(d.saldo)>0 ? '<select data-cp-origem="'+escapeHtml(d.id)+'"><option value="">Definir origem</option><option>PDV</option><option>BAR</option><option>GASTRONOMIA</option>'+(modulosComerciais.express?'<option>EXPRESS</option>':'')+'</select><button type="button" class="link-btn" data-cp-definir="'+escapeHtml(d.id)+'">Salvar origem</button>' : 'Não informada');
      return '<tr'+(d.vencido ? ' style="background:#FFF0ED;"' : '')+'><td><b>'+escapeHtml(d.descricao)+'</b>'+
        (d.parcela ? '<br>Parcela / mês '+escapeHtml(d.parcela)+'/'+escapeHtml(d.quantidade) : '')+
        (d.observacoes ? '<br>'+escapeHtml(d.observacoes) : '')+
        (hist ? '<details><summary>Histórico de pagamentos</summary>'+hist+'</details>' : (d.status==='pago' ? '<br><small>Pagamento legado sem histórico nesta etapa</small>' : ''))+
        '</td><td>'+brl(d.valor_original)+'</td><td>'+brl(d.valor_pago)+'</td><td>'+brl(d.saldo)+'</td><td>'+escapeHtml(d.vencimento||'Não informado')+
        (d.vencido ? '<br><b>VENCIDA</b>' : '')+'</td><td>'+escapeHtml(d.status.replaceAll('_',' '))+'</td><td>'+origem+
        '</td><td>'+(Number(d.saldo)>0 ? '<button type="button" class="btn-secondary" data-cp-pagar="'+escapeHtml(d.id)+'"'+(!d.origem ? ' disabled' : '')+'>Pagar</button>' : '')+'</td></tr>';
    }).join('') || '<tr><td colspan="8">Nenhuma conta neste filtro.</td></tr>';
    $('cp-pagina').textContent=cpOffset+'–'+(cpOffset+cpItens.length)+' de '+data.total;
    $('btn-cp-ant').disabled=cpOffset===0;
    $('btn-cp-prox').disabled=cpOffset+cpItens.length>=Number(data.total);
  } catch(e){ if(sq===cpSeq && load===cpLoadSeq) msgBox('cp-msg',msgErroRpc(e,'Não foi possível carregar as contas.')); }
}
function cpNova(){
  if(cpBusy) return;
  try {
    if(cpStorage()){ cpRecuperar(); return; }
    cpCriacao=null; $('form-cp').reset(); cpTipo(); $('form-cp').classList.remove('hidden');
  } catch(e){ msgBox('cp-msg',e.message); }
}
async function cpCadastrar(e){
  if(e) e.preventDefault();
  if(cpBusy) return;
  const sq=cpSeq;
  let eraPendente=false;
  try {
    const anterior=cpStorage();
    if(anterior && anterior.tipo!=='criar'){ msgBox('cp-msg','Recupere o pagamento pendente antes de cadastrar.'); return; }
    eraPendente=!!anterior;
    if(!cpCriacao){
      const cent=pdvParseValorCentavos($('cp-valor').value);
      if(!Number.isSafeInteger(cent)||cent<=0) throw new Error('Informe um valor positivo com até duas casas decimais.');
      const tipo=$('cp-tipo').value, qtd=tipo==='unica' ? 1 : Number($('cp-quantidade').value);
      if(!Number.isInteger(qtd)||qtd<1||qtd>600) throw new Error('Informe de 1 a 600 parcelas ou meses.');
      const dados={descricao:$('cp-descricao').value.trim(),valor:cent/100,vencimento:$('cp-vencimento').value,
        tipo,origem:$('cp-origem').value,quantidade:qtd,dia:tipo==='recorrente' ? Number($('cp-dia').value) : null,observacoes:$('cp-observacoes').value.trim()||null};
      if(!dados.descricao||!dados.vencimento||!dados.origem) throw new Error('Informe descrição, vencimento e origem.');
      cpCriacao={tipo:'criar',chave:novaChaveUuid(),dados};
    }
    if(!eraPendente && !confirm('Cadastrar '+cpCriacao.dados.quantidade+' obrigação(ões), sem movimentar caixa?')){ cpCriacao=null; return; }
    cpStorage(cpCriacao); cpBusy=true; cpFormEstado();
    const {data,error}=await supabase.rpc('contas_pagar_criar',{p_dados:cpCriacao.dados,p_chave:cpCriacao.chave});
    if(error) throw error;
    if(!data || !Array.isArray(data.ids) || !data.ids.length) throw new Error('Resposta incompleta. Recupere a mesma tentativa.');
    if(sq!==cpSeq) return;
    cpStorage(null); cpCriacao=null; $('form-cp').classList.add('hidden');
    msgBox('cp-msg',data.quantidade+' conta(s) cadastrada(s). Nenhuma saída de caixa realizada.','success');
    await cpCarregar();
  } catch(e){
    if(sq===cpSeq){
      if(e.code && !eraPendente){ cpStorage(null); cpCriacao=null; }
      if(cpCriacao) msgBox('cp-msg','Resultado não confirmado. Use “Recuperar tentativa pendente” para repetir os mesmos dados sem duplicar. '+msgErroRpc(e,''));
      else msgBox('cp-msg',msgErroRpc(e,e.message||'Não foi possível cadastrar.'));
      $('btn-cp-recuperar').classList.toggle('hidden',!cpCriacao);
    }
  } finally { cpBusy=false; if(sq===cpSeq) cpFormEstado(); }
}
function cpMostrarPagamento(r){
  cpPagamento=r;
  $('cp-pag-detalhe').innerHTML='<p><b>'+escapeHtml(r.descricao)+'</b><br>Original: '+brl(r.valor_original)+' · Pago: '+brl(r.valor_pago)+' · Saldo: '+brl(r.saldo)+
    '<br>Saída automática: Caixa '+escapeHtml(r.caixa.tipo_caixa)+' nº '+escapeHtml(r.caixa.numero)+'</p>';
  $('cp-pag-valor').value=pdvCentavosParaTexto(r.alvo);
  msgBox('cp-pag-msg',r.pendente ? 'Resultado pendente: confirme a mesma tentativa para recuperar sem duplicar.' : '');
  cpRenderPagamento(); $('modal-cp-pagar').classList.remove('hidden');
}
async function cpAbrirPagamento(id){
  if(cpBusy) return;
  const sq=cpSeq;
  try {
    if(cpStorage()){ await cpRecuperar(); return; }
    cpBusy=true;
    const {data,error}=await supabase.rpc('contas_pagar_preparar',{p_despesa:id}); if(error) throw error;
    if(sq!==cpSeq) return;
    cpMostrarPagamento({...data,tipo:'pagar',alvo:centavos(data.saldo),formas:[],chave:null,pendente:false});
  } catch(e){ if(sq===cpSeq) msgBox('cp-msg',msgErroRpc(e,'Não foi possível preparar o pagamento.')); }
  finally { cpBusy=false; if(sq===cpSeq && cpPagamento) cpRenderPagamento(); }
}
function cpRenderPagamento(){
  const r=cpPagamento; if(!r) return;
  const soma=r.formas.reduce((s,f)=>s+f.centavos,0), valido=Number.isSafeInteger(r.alvo)&&r.alvo>0&&r.alvo<=centavos(r.saldo);
  ['cp-pag-valor','cp-pag-parte','cp-pag-forma','btn-cp-forma'].forEach(id=>{$(id).disabled=cpBusy||r.pendente;});
  $('cp-pag-parte').value=valido ? pdvCentavosParaTexto(Math.max(0,r.alvo-soma)) : '';
  $('cp-pag-formas').innerHTML=r.formas.map((f,i)=>'<p>'+escapeHtml(f.forma_pagamento)+': '+brlCent(f.centavos)+
    (!cpBusy&&!r.pendente ? ' <button type="button" class="link-btn" data-cp-remover="'+i+'">Remover</button>' : '')+'</p>').join('');
  $('cp-pag-restante').textContent=valido ? 'Falta distribuir: '+brlCent(Math.max(0,r.alvo-soma)) : 'Informe valor positivo, até o saldo da conta.';
  $('btn-cp-pagar').disabled=cpBusy||!valido||soma!==r.alvo;
  $('btn-cp-fechar').disabled=cpBusy;
}
async function cpConfirmarPagamento(){
  const r=cpPagamento, sq=cpSeq;
  if(!r||cpBusy) return;
  const soma=r.formas.reduce((s,f)=>s+f.centavos,0);
  if(!Number.isSafeInteger(r.alvo)||r.alvo<=0||r.alvo>centavos(r.saldo)||soma!==r.alvo) return;
  const eraPendente=r.pendente;
  try {
    if(!eraPendente && !confirm('Confirmar saída de '+brlCent(soma)+' no Caixa '+r.caixa.tipo_caixa+' nº '+r.caixa.numero+'?')) return;
    r.chave=r.chave||novaChaveUuid(); cpStorage(r); r.pendente=true; cpBusy=true; cpRenderPagamento();
    const {data,error}=await supabase.rpc('contas_pagar_pagar',{p_despesa:r.id,p_pagamentos:r.formas.map(f=>({forma_pagamento:f.forma_pagamento,valor:f.centavos/100})),p_chave:r.chave});
    if(error) throw error;
    if(!data || !data.pagamento_id || !data.caixa) throw new Error('Resposta incompleta. Recupere a mesma tentativa.');
    if(sq!==cpSeq) return;
    cpStorage(null); cpPagamento=null; $('modal-cp-pagar').classList.add('hidden');
    msgBox('cp-msg','Pagamento de '+brl(data.valor)+' confirmado no Caixa '+data.caixa.tipo_caixa+' nº '+data.caixa.numero+'.','success');
    await cpCarregar();
  } catch(e){
    if(sq===cpSeq){
      if(e.details==='CP_ETAPA3_SEM_PAGAMENTO' || (e.code&&!eraPendente)){ cpStorage(null); r.pendente=false; r.chave=null; }
      msgBox('cp-pag-msg',r.pendente ? 'Resultado desconhecido. Confirme a mesma tentativa para recuperar sem duplicar. '+msgErroRpc(e,'') : msgErroRpc(e,'Nada foi pago.'));
      $('btn-cp-recuperar').classList.toggle('hidden',!r.pendente);
    }
  } finally { cpBusy=false; if(sq===cpSeq) cpRenderPagamento(); }
}
async function cpRecuperar(){
  if(cpBusy) return;
  try {
    const p=cpStorage(); if(!p) return;
    if(p.tipo==='pagar'){ cpMostrarPagamento({...p,pendente:true}); return; }
    cpCriacao=p;
    const d=p.dados;
    for(const k of ['descricao','valor','vencimento','tipo','origem','quantidade','dia','observacoes']) $('cp-'+k).value=k==='valor' ? pdvCentavosParaTexto(centavos(d[k])) : d[k]??'';
    cpTipo(); $('form-cp').classList.remove('hidden');
    await cpCadastrar();
  } catch(e){ msgBox('cp-msg',msgErroRpc(e,e.message)); }
}
function cpReset(){
  cpSeq++; cpLoadSeq++; cpItens=[]; cpOffset=0; cpBusy=false; cpEmpresa=null; cpPagamento=null; cpCriacao=null;
  $('fin-pane-pagar').classList.add('hidden'); $('fin-aba-pagar').classList.remove('active');
  $('fin-aba-pagar').setAttribute('aria-selected','false'); $('modal-cp-pagar').classList.add('hidden');
  $('form-cp').classList.add('hidden'); $('form-cp').reset(); $('cp-lista').innerHTML='';
  ['cp-msg','cp-pag-msg','cp-alerta'].forEach(id=>{$(id).textContent='';});
}
$('fin-aba-pagar').addEventListener('click',()=>finSelecionarAba('pagar'));
$('btn-cp-nova').addEventListener('click',cpNova);
$('cp-tipo').addEventListener('change',cpTipo);
$('form-cp').addEventListener('submit',cpCadastrar);
$('btn-cp-cancelar').addEventListener('click',()=>{if(!cpBusy) $('form-cp').classList.add('hidden');});
$('btn-cp-atualizar').addEventListener('click',cpCarregar);
$('btn-cp-recuperar').addEventListener('click',cpRecuperar);
$('cp-status').addEventListener('change',()=>{cpOffset=0;cpCarregar();});
$('btn-cp-ant').addEventListener('click',()=>{cpOffset=Math.max(0,cpOffset-100);cpCarregar();});
$('btn-cp-prox').addEventListener('click',()=>{cpOffset+=100;cpCarregar();});
$('cp-lista').addEventListener('click',async e=>{
  const b=e.target.closest('[data-cp-pagar],[data-cp-definir]');if(!b||cpBusy) return;
  if(b.dataset.cpPagar){ cpAbrirPagamento(b.dataset.cpPagar);return; }
  const sq=cpSeq;
  try {
    const id=b.dataset.cpDefinir, origem=b.parentElement.querySelector('[data-cp-origem]').value;
    if(!origem || !confirm('Vincular permanentemente esta conta antiga ao Caixa '+origem+'? Nenhum pagamento será realizado.')) return;
    cpBusy=true;
    const {error}=await supabase.rpc('contas_pagar_definir_origem',{p_despesa:id,p_origem:origem});if(error) throw error;
    if(sq===cpSeq) await cpCarregar();
  } catch(err){if(sq===cpSeq) msgBox('cp-msg',msgErroRpc(err,'Não foi possível definir origem.'));}
  finally {cpBusy=false;}
});
$('cp-pag-valor').addEventListener('input',()=>{const r=cpPagamento;if(!r||cpBusy||r.pendente)return;r.alvo=pdvParseValorCentavos($('cp-pag-valor').value);r.formas=[];r.chave=null;cpRenderPagamento();});
$('btn-cp-forma').addEventListener('click',()=>{
  const r=cpPagamento;if(!r||cpBusy||r.pendente)return;
  const valor=pdvParseValorCentavos($('cp-pag-parte').value),soma=r.formas.reduce((s,f)=>s+f.centavos,0),forma=$('cp-pag-forma').value;
  if(!['Dinheiro','Pix','Cartão de Débito'].includes(forma)||!Number.isSafeInteger(valor)||valor<=0||valor>r.alvo-soma||r.formas.length>=10){msgBox('cp-pag-msg','Informe valor positivo até o restante e no máximo 10 formas.');return;}
  r.formas.push({forma_pagamento:forma,centavos:valor});cpRenderPagamento();
});
$('cp-pag-formas').addEventListener('click',e=>{const b=e.target.closest('[data-cp-remover]');if(!b||!cpPagamento||cpBusy||cpPagamento.pendente)return;cpPagamento.formas.splice(Number(b.dataset.cpRemover),1);cpRenderPagamento();});
$('btn-cp-pagar').addEventListener('click',cpConfirmarPagamento);
$('btn-cp-fechar').addEventListener('click',()=>{if(!cpBusy){$('modal-cp-pagar').classList.add('hidden');cpPagamento=null;}});
// ---------- Fim da Etapa 3 ----------

// Ligações para outros blocos clássicos: const/let deste arquivo não viram globais sozinhos.
for (const [nome, ler] of [["brl", () => brl], ["CX_MSG_PDV_FECHADO", () => CX_MSG_PDV_FECHADO], ["cxFechadoCerto", () => cxFechadoCerto], ["cpEmpresa", () => cpEmpresa]]) {
  if (typeof globalThis[nome] === "undefined") Object.defineProperty(globalThis, nome, { configurable: true, get: ler });
}
