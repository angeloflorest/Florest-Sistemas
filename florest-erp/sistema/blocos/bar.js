function pedidosBarApp(){
 return barPedidosApp ||= criarPedidosBar({supabase,escopo:()=>[acesso?.userId,empresaCache?.empresaId],permitido:podeAcessarBar,perguntarCupom:perguntarCupomVenda,prepararTaxas:formas=>prepararTaxasRecebimentoMesa(supabase,formas),visivel:()=>!$('view-bar').classList.contains('hidden')&&barSubViewAtual==='pedidos'});
}
let barSubViewAtual = 'mesas';
let barCanalRealtime = null;
let barMesaAtual = null; // mesa atualmente aberta no modal-bar-mesa (objeto bar_mesas, recarregado após cada ação)
let barComandaAtualId = null;
let barCardapioCache = [];
let barDestinoCache = [];
let barDestinoSelecionados = new Set();
let barGruposEdicao = []; // [{ nome, quantidade_escolhas, ordem, opcoes:[{produto_id,nome,ordem}] }]
let barItemParaCancelar = null;
let barMesaQtdItensValidos = 0;   // itens da comanda aberta que NÃO estão cancelados (pré-checagem do "Cancelar mesa"; o banco confere de novo)
let barMesaQtdPagamentos = 0;     // pagamentos já registrados na comanda aberta (qualquer status)
let barCancelandoMesa = false;    // bloqueia duplo clique no "Sim, cancelar mesa"
let barProdutoBarEditandoId = null;
let barProdutosCatalogoCache = null;
let barProdutoModalReq = 0;
let barProdutoBaseEditandoId = null;
let barProdutoSalvando = false;
let barProdutoExcluindo = false;
let barProdutosListaReq = 0;
let barEstornoPagamentoId = null;
let barEstornoPagamentoCallback = null; // função chamada após um estorno confirmado, para recarregar a tela certa
let barFiscalComandaAtual = null;
let barFiscalVendaIdAtual = null; // REVISÃO 3: 1 comanda = 1 venda — nunca mais uma lista de venda_ids
let barMesaResumoAtual = null; // último resultado de bar_comanda_resumo_financeiro (nunca um valor digitado pelo usuário)
let barMesaItemSelecionado = null; // item do cardápio (bar_produtos) escolhido na busca, antes de "+ Adicionar ao pedido"
let barMesaCarrinho = []; // itens já adicionados ao "novo pedido" nesta sessão do modal, ainda não enviados por bar_pedido_lancar — [{ barProdutoId, nome, quantidade, precoUnitario, observacao, escolhas }]
let barMesaAjustesTocados = false; // true assim que o operador abre/edita "Ajustes da conta" nesta sessão do modal — controla se desconto/acréscimo/taxa são enviados (substituindo o que já está salvo) ou omitidos (nulo = mantém o que já estava) no próximo pagamento
let barEstornarBuscaComandaId = null; // comanda encontrada pela busca "Estornar pagamento" (histórico de mesa já liberada)
let barConfigSubViewAtual = 'mesas'; // sub-aba interna ativa dentro de Bar → Configurações (Fase 3: mesas | destino | impressoras)

function podeAcessarBar(permissao){
  return acesso.papel === 'proprietario' || acesso.permissoes.includes(permissao);
}

// Requisito de navegação (Migration 018): só 3 telas. "Mesas" fica visível para qualquer
// permissão operacional do Bar (mesmo as antigas bar_caixa/bar_portaria, mantidas aqui só para
// ninguém perder acesso por causa de um perfil já configurado) — o próprio modal da mesa
// esconde/mostra cada ação (lançar pedido, receber pagamento, estornar) conforme a permissão de
// quem está logado.
const BAR_SUBVIEW_PERMISSOES = {
  pedidos: ['bar_pedidos','bar_caixa'],
  historico: ['bar_historico_consultar'],
  mesas: ['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_portaria','bar_configurar','bar_estornar_pagamento'],
  // Caixa do Bar: proprietário ou bar_caixa; funcionário acessa somente o próprio caixa.
  caixa: ['bar_caixa'],
  // Garçons (Fase 4 — correção): administrar contas de garçom (cadastrar/editar/excluir/redefinir
  // senha) é restrito EXCLUSIVAMENTE ao proprietário nesta primeira versão — bar_configurar NÃO
  // autoriza (ver bar_garcons_listar/bar_garcom_atualizar/bar_garcom_excluir, Migration 020). Por
  // isso esta aba não usa a lista de permissões abaixo: a visibilidade é tratada à parte, em
  // visivelBarSubview(), checando papel==='proprietario' diretamente.
  garcons: [],
  produtos: ['bar_configurar'],
  // Relatórios financeiros do Bar são exclusivos do proprietário.
  relatorios: [],
  // Configurações (Fase 3): reúne Mesas/Destino dos Produtos/Impressoras — mesma permissão que já
  // protegia "Destino dos Produtos" e "Configurar mesas" (bar_configurar).
  configuracoes: ['bar_configurar'],
};

// Garçons e Relatórios são exclusivos do proprietário, independentemente das permissões operacionais.
function visivelBarSubview(view){
  if(view === 'garcons' || view === 'relatorios') return !!acesso && acesso.papel === 'proprietario';
  return (BAR_SUBVIEW_PERMISSOES[view] || []).some(p => podeAcessarBar(p));
}

async function carregarBarView(){
  document.querySelectorAll('#bar-subnav .bar-subnav-item[data-barview]').forEach(btn => {
    btn.classList.toggle('hidden', !visivelBarSubview(btn.dataset.barview));
  });
  configurarRealtimeBar();
  const primeiraDisponivel = Object.keys(BAR_SUBVIEW_PERMISSOES).find(v => visivelBarSubview(v));
  await abrirSubViewBar(visivelBarSubview(barSubViewAtual) ? barSubViewAtual : (primeiraDisponivel || 'mesas'));
}

document.querySelectorAll('#bar-subnav .bar-subnav-item[data-barview]').forEach(btn => {
  btn.addEventListener('click', () => abrirSubViewBar(btn.dataset.barview));
});

async function abrirSubViewBar(sub){
  if(!visivelBarSubview(sub)) return;
  barPedidosApp?.stop();
  barSubViewAtual = sub;
  document.querySelectorAll('#bar-subnav .bar-subnav-item[data-barview]').forEach(b => b.classList.toggle('active', b.dataset.barview === sub));
  ['mesas','pedidos','caixa','garcons','produtos','relatorios','configuracoes','historico'].forEach(v => $('bar-sub-' + v).classList.toggle('hidden', v !== sub));
  if(sub === 'mesas'){ cxBarChipAtualizar(); await carregarBarMesas(); }
  else if(sub === 'pedidos') await pedidosBarApp().start($('bar-sub-pedidos'));
  else if(sub === 'caixa') await cxBarAbrirSub();
  else if(sub === 'garcons') await carregarBarGarcons();
  else if(sub === 'produtos') await carregarBarProdutos();
  else if(sub === 'historico'){ $('bar-historico-auditoria').classList.toggle('hidden',acesso.papel!=='proprietario'); await carregarBarHistorico(); }
  else if(sub === 'relatorios') carregarBarRelatorios();
  else if(sub === 'configuracoes') await abrirConfigSubViewBar(barConfigSubViewAtual);
}

// Bar → Configurações: navegação interna (Fase 3) entre as sub-abas Mesas / Destino dos Produtos /
// Impressoras — mesmo padrão de abrirSubViewBar, só que aninhado dentro da aba "Configurações".
document.querySelectorAll('#bar-config-subnav .bar-subnav-item[data-barconfigview]').forEach(btn => {
  btn.addEventListener('click', () => abrirConfigSubViewBar(btn.dataset.barconfigview));
});

async function abrirConfigSubViewBar(sub){
  barConfigSubViewAtual = sub;
  document.querySelectorAll('#bar-config-subnav .bar-subnav-item[data-barconfigview]').forEach(b => b.classList.toggle('active', b.dataset.barconfigview === sub));
  barPedidosApp?.stop();
  ['mesas','destino','impressoras','cardapio'].forEach(v => $('bar-config-sub-' + v).classList.toggle('hidden', v !== sub));
  if(sub === 'cardapio') await pedidosBarApp().configure($('bar-config-sub-cardapio'));
  else if(sub === 'mesas') await carregarBarConfigMesas();
  else if(sub === 'destino') await carregarBarDestino();
  else if(sub === 'impressoras') await carregarImpressoras();
}

// Supabase Realtime (Migration 016 adiciona bar_mesas/bar_comandas/bar_pedidos_itens à publicação
// supabase_realtime, se ela existir no projeto). Se o projeto não tiver Realtime habilitado, a
// assinatura simplesmente não recebe eventos — a tela continua funcionando normalmente, só sem
// atualização automática entre usuários.
function configurarRealtimeBar(){
  if(barCanalRealtime) return;
  try{
    // Realtime apenas sinaliza dados antigos. Leituras ficam no ciclo de 60 s,
    // no botão Atualizar e nas chamadas já existentes após cada operação local.
    barCanalRealtime = supabase.channel('bar-realtime')
      .on('postgres_changes', { event: '*', schema: 'public', table: 'bar_mesas' }, p => barSinalizarMudancaMesa(p, true))
      .on('postgres_changes', { event: '*', schema: 'public', table: 'bar_pedidos_itens' }, p => barSinalizarMudancaMesa(p, false))
      .subscribe();
  }catch(e){
    console.warn('Realtime do Módulo Bar indisponível; as mesas continuam atualizando a cada 60 segundos.', e);
  }
}

// ---------- Relatórios (Módulo Bar) ----------
// Mesma filosofia e o MESMO componente de documento da Central de Relatórios geral (ver
// montarHtmlDocumentoRelatorio/obterNomeEmpresaImpressaoRelatorio, definidos junto da Central) —
// só que com um catálogo próprio, só de relatórios do Bar. Nada daqui aparece na Central geral, e
// nada da Central geral aparece aqui (Correção 3, itens 5/6/7). Reaproveita só tabelas/colunas já
// confirmadas nas Migrations 016/018 (bar_pedidos, bar_pedidos_itens, bar_mesas) — nenhuma
// migration, RPC, RLS ou permissão nova.
let barRelRelatorioAtual = null;
let barRelCsvAtual = null;

const SECOES_RELATORIOS_BAR = [
  { id: 'bar_novo_periodo', titulo: 'Vendas por Período', descricao: 'Vendas por dia e comanda, recebimentos parciais e cancelamentos.', filtros: ['periodo', 'novos'], gerar: f => barNovoGerar('periodo', f) },
  { id: 'bar_novo_caixa', titulo: 'Vendas por Caixa', descricao: 'Recebimentos e estornos por caixa e forma de pagamento.', filtros: ['periodo', 'novos', 'novo_caixa'], gerar: f => barNovoGerar('caixa', f) },
  { id: 'bar_novo_produto', titulo: 'Vendas por Produto', descricao: 'Itens comerciais simples e compostos, com preço praticado.', filtros: ['periodo', 'novos', 'novo_produto'], gerar: f => barNovoGerar('produto', f) },
  { id: 'bar_novo_comparativo', titulo: 'Comparativo de 5 Produtos', descricao: 'Vendas diretas e consumo histórico de até cinco produtos por dia.', filtros: ['periodo', 'novos', 'novo_comparativo'], gerar: f => barNovoGerar('comparativo', f) },
  { id: 'bar_historico_mesa', titulo: 'Histórico completo por mesa', descricao: 'Cada abertura de mesa e seus pedidos, pagamentos e caixas, sem filtro por data.', filtros: ['mesa_historico'], gerar: relatorioBarHistoricoMesaCaixa },
  { id: 'bar_mesas_caixa', titulo: 'Mesas discriminadas por caixa fechado', descricao: 'Escolha um caixa fechado e veja cada mesa, cada comanda e seus recebimentos.', filtros: ['caixa_historico'], gerar: relatorioBarHistoricoMesaCaixa },
  { id: 'bar_faturamento_periodo', titulo: 'Faturamento do Bar por período', descricao: 'Itens lançados (não estornados) e faturamento total do período.', filtros: ['periodo'], gerar: relatorioBarFaturamentoPeriodo },
  { id: 'bar_produtos_mais_vendidos', titulo: 'Produtos mais vendidos', descricao: 'Top 10 produtos por quantidade lançada em pedidos do Bar, no período.', filtros: ['periodo'], gerar: relatorioBarProdutosMaisVendidos },
  { id: 'bar_pedidos_periodo', titulo: 'Pedidos por período', descricao: 'Pedidos lançados no Bar, com mesa, usuário e valor.', filtros: ['periodo'], gerar: relatorioBarPedidosPeriodo },
  { id: 'bar_pedidos_por_usuario', titulo: 'Pedidos lançados por usuário', descricao: 'Quantidade de pedidos do Bar lançados por cada usuário, no período.', filtros: ['periodo'], gerar: relatorioBarPedidosPorUsuario },
  { id: 'bar_vendas_por_mesa', titulo: 'Vendas por mesa', descricao: 'Pedidos, itens e valor lançados no período, agrupados por mesa.', filtros: ['periodo'], gerar: relatorioBarVendasPorMesa },
  { id: 'bar_atendimento_por_garcom', titulo: 'Atendimento por garçom', descricao: 'Pedidos, itens e valor movimentado por garçom, no período.', filtros: ['periodo'], gerar: relatorioBarAtendimentoPorGarcom },
  { id: 'bar_detalhamento_garcom', titulo: 'Detalhamento do garçom', descricao: 'Todos os itens lançados por um garçom específico, no período.', filtros: ['periodo', 'garcom'], gerar: relatorioBarDetalhamentoGarcom },
  { id: 'bar_comparativo_garcons', titulo: 'Comparativo de garçons', descricao: 'Números de cada garçom lado a lado, no período.', filtros: ['periodo'], gerar: relatorioBarComparativoGarcons },
];

function carregarBarRelatorios(){
  if(!visivelBarSubview('relatorios')) return;
  renderizarListaRelatoriosBar();
  mostrarPassoRelatorioBar('lista');
}

function renderizarListaRelatoriosBar(){
  const cont = $('bar-rel-lista-relatorios');
  cont.innerHTML = '';
  SECOES_RELATORIOS_BAR.forEach(rel => {
    const item = document.createElement('div');
    item.className = 'rel-relatorio-item';
    item.innerHTML = `<div><div class="rel-relatorio-nome">${escapeHtml(rel.titulo)}</div><div class="rel-relatorio-desc">${escapeHtml(rel.descricao)}</div></div><span class="rel-relatorio-seta">&rsaquo;</span>`;
    item.addEventListener('click', () => abrirFiltrosRelatorioBar(rel));
    cont.appendChild(item);
  });
}

function mostrarPassoRelatorioBar(passo){
  ['lista', 'filtros', 'documento'].forEach(p => {
    $('bar-rel-passo-' + p).classList.toggle('hidden', p !== passo);
  });
}

$('btn-bar-rel-voltar-lista').addEventListener('click', () => mostrarPassoRelatorioBar('lista'));
$('btn-bar-rel-doc-voltar').addEventListener('click', () => mostrarPassoRelatorioBar('filtros'));

function abrirFiltrosRelatorioBar(rel){
  if(!visivelBarSubview('relatorios')) return;
  ++barNovoFiltroSeq;
  barNovoXlsx = null;
  barRelRelatorioAtual = rel;
  $('bar-rel-filtro-titulo').textContent = rel.titulo;
  $('bar-rel-filtro-descricao').textContent = rel.descricao;
  $('bar-rel-filtro-msg').innerHTML = '';

  const campos = $('bar-rel-filtro-campos');
  campos.innerHTML = '';
  if(rel.filtros.includes('periodo')){
    const hoje = new Date();
    const inicioMes = new Date(hoje.getFullYear(), hoje.getMonth(), 1);
    campos.innerHTML = `
      <div class="field" style="margin-bottom:0; flex:none;">
        <label>De</label>
        <input type="date" id="bar-rel-filtro-data-inicio" value="${dataLocalISO(inicioMes)}">
      </div>
      <div class="field" style="margin-bottom:0; flex:none;">
        <label>Até</label>
        <input type="date" id="bar-rel-filtro-data-fim" value="${dataLocalISO(hoje)}">
      </div>
    `;
  } else {
    campos.innerHTML = '';
  }
  if(rel.filtros.includes('mesa_historico')){
    campos.innerHTML = `<div class="field" style="margin-bottom:0;min-width:240px"><label>Mesa</label><select id="bar-rel-filtro-mesa-hist"><option value="">Carregando mesas...</option></select></div>`;
    popularMesasHistoricoBar();
  }
  if(rel.filtros.includes('caixa_historico')){
    campos.innerHTML = `<div class="field" style="margin-bottom:0;min-width:320px"><label>Caixa do Bar fechado</label><select id="bar-rel-filtro-caixa-hist"><option value="">Carregando caixas...</option></select></div>`;
    popularCaixasHistoricoBar();
  }
  // Fase 4: "Detalhamento do garçom" — seleção obrigatória de um garçom, igual em espírito ao
  // filtro "Cliente" da Central de Relatórios (mesmo padrão: <select> populado em segundo plano),
  // mas sem opção "Todos" porque este relatório é sempre de UM garçom por vez.
  if(rel.filtros.includes('garcom')){
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:1; min-width:220px;">
        <label>Garçom</label>
        <select id="bar-rel-filtro-garcom"><option value="">Selecione um garçom</option></select>
      </div>
    `;
    popularSelectGarconsRelatorioBar();
  }
  if(rel.filtros.length === 0){
    campos.innerHTML = '<p class="rel-passo-descricao" style="margin:0;">Este relatório não tem filtros — é sempre gerado com os dados atuais.</p>';
  }
  $('btn-bar-rel-novos-limpar').classList.toggle('hidden', !rel.filtros.includes('novos'));
  if(rel.filtros.includes('novos')) barNovoPrepararFiltros(rel);
  mostrarPassoRelatorioBar('filtros');
}

// Popula o <select> de garçom do filtro "Detalhamento do garçom" — bar_funcionarios_nomes() (não
// bar_garcons_listar, que exige bar_configurar) porque qualquer permissão de leitura do Bar já
// pode abrir esta aba; inclui garçons já excluídos, para dar para consultar o histórico deles.
async function popularSelectGarconsRelatorioBar(){
  const select = $('bar-rel-filtro-garcom');
  if(!select) return;
  const nomesPorId = await resolverNomesFuncionariosBar();
  Object.entries(nomesPorId)
    .sort((a, b) => a[1].localeCompare(b[1], 'pt-BR'))
    .forEach(([id, nome]) => {
      const opt = document.createElement('option');
      opt.value = id;
      opt.textContent = nome;
      select.appendChild(opt);
    });
}

$('btn-bar-rel-gerar').addEventListener('click', gerarRelatorioBarAtual);

async function gerarRelatorioBarAtual(){
  if(!visivelBarSubview('relatorios')) return;
  const rel = barRelRelatorioAtual;
  if(!rel) return;
  const novoSeq = barNovoFiltroSeq;
  if(rel.filtros.includes('novos')){
    barNovoXlsx = null;
    $('bar-rel-doc-folha').innerHTML = '';
    try { await barNovoAguardarFiltros(); } catch(error){ $('bar-rel-filtro-msg').textContent = error.message; return; }
  }

  const filtros = {};
  if(rel.filtros.includes('periodo')){
    const dataInicio = $('bar-rel-filtro-data-inicio').value;
    const dataFim = $('bar-rel-filtro-data-fim').value;
    if(!dataInicio || !dataFim){
      $('bar-rel-filtro-msg').innerHTML = '<div class="msg error">Informe as duas datas do período.</div>';
      return;
    }
    if(dataInicio > dataFim){
      $('bar-rel-filtro-msg').innerHTML = '<div class="msg error">A data inicial não pode ser depois da data final.</div>';
      return;
    }
    filtros.dataInicio = dataInicio;
    filtros.dataFim = dataFim;
  }
  if(rel.filtros.includes('garcom')){
    const selectGarcom = $('bar-rel-filtro-garcom');
    if(!selectGarcom.value){
      $('bar-rel-filtro-msg').innerHTML = '<div class="msg error">Selecione um garçom.</div>';
      return;
    }
    filtros.garcomId = selectGarcom.value;
    filtros.garcomNome = selectGarcom.options[selectGarcom.selectedIndex].textContent;
  }

  if(rel.filtros.includes('mesa_historico')){
    filtros.mesaId = $('bar-rel-filtro-mesa-hist')?.value;
    if(!filtros.mesaId){ $('bar-rel-filtro-msg').innerHTML='<div class="msg error">Selecione a mesa.</div>'; return; }
  }
  if(rel.filtros.includes('caixa_historico')){
    filtros.caixaId = $('bar-rel-filtro-caixa-hist')?.value;
    if(!filtros.caixaId){ $('bar-rel-filtro-msg').innerHTML='<div class="msg error">Selecione o caixa fechado.</div>'; return; }
  }
  const btn = $('btn-bar-rel-gerar');
  if(rel.filtros.includes('novos')){
    filtros.caixaId = $('bar-novo-caixa')?.value || null;
    filtros.produtos = Array.from(document.querySelectorAll('[data-bar-novo-produto]')).map(s => s.value).filter(Boolean);
    if(new Set(filtros.produtos).size !== filtros.produtos.length){ $('bar-rel-filtro-msg').textContent = 'Selecione produtos diferentes.'; return; }
    if(rel.filtros.includes('novo_comparativo') && !filtros.produtos.length){ $('bar-rel-filtro-msg').textContent = 'Selecione ao menos um produto.'; return; }
  }
  btn.disabled = true;
  $('bar-rel-filtro-msg').innerHTML = '';
  barRelCsvAtual = null;
  try {
    const resultado = await rel.gerar(filtros);
    if(rel.filtros.includes('novos') && (novoSeq !== barNovoFiltroSeq || rel !== barRelRelatorioAtual || !visivelBarSubview('relatorios'))) return;
    barRelCsvAtual = resultado.csvLinhas || null;
    const nomeEmpresa = await obterNomeEmpresaImpressaoRelatorio();
    if(rel.filtros.includes('novos') && (novoSeq !== barNovoFiltroSeq || rel !== barRelRelatorioAtual || !visivelBarSubview('relatorios'))) return;
    const tituloDocumento = (resultado.titulo || rel.titulo).toUpperCase() + ' — MÓDULO BAR';
    const partesFiltro = [];
    if(rel.filtros.includes('periodo')) partesFiltro.push(`Período: ${formatarDataBR(filtros.dataInicio)} a ${formatarDataBR(filtros.dataFim)}`);
    if(rel.filtros.includes('garcom')) partesFiltro.push(`Garçom: ${filtros.garcomNome}`);
    if(filtros.mesaId) partesFiltro.push('Mesa selecionada');
    if(filtros.caixaId) partesFiltro.push(rel.filtros.includes('novos') ? 'Caixa selecionado' : 'Caixa fechado selecionado');
    const descricaoFiltros = partesFiltro.length ? partesFiltro.join(' · ') : 'Sem filtros';
    $('bar-rel-doc-folha').innerHTML = montarHtmlDocumentoRelatorio(tituloDocumento, nomeEmpresa, descricaoFiltros, resultado) + (resultado.htmlDetalhe || '');
    const b=$('btn-bar-rel-exportar-csv'); if(b) b.classList.toggle('hidden', !barRelCsvAtual);
    $('btn-bar-rel-exportar-xlsx').classList.toggle('hidden', !rel.filtros.includes('novos'));
    if(rel.filtros.includes('novos')) $('btn-bar-rel-exportar-csv').classList.add('hidden');
    mostrarPassoRelatorioBar('documento');
  } catch(err){
    console.error(err);
    $('bar-rel-filtro-msg').innerHTML = `<div class="msg error">Não foi possível gerar o relatório: ${escapeHtml(err.message || err)}</div>`;
  } finally {
    btn.disabled = false;
  }
}

$('btn-bar-rel-exportar-csv').addEventListener('click',()=>{
  if(!barRelCsvAtual) return;
  const csv='\uFEFF'+barRelCsvAtual.map(l=>l.map(v=>'"'+String(v??'').replace(/"/g,'""')+'"').join(';')).join('\r\n');
  const blob=new Blob([csv],{type:'text/csv;charset=utf-8;'});
  const url=URL.createObjectURL(blob), a=document.createElement('a');
  a.href=url;a.download='florest-historico-mesas-'+new Date().toISOString().slice(0,10)+'.csv';a.click();
  setTimeout(()=>URL.revokeObjectURL(url),1000);
});
$('btn-bar-rel-doc-imprimir').addEventListener('click', () => {
  // Mesma área/lógica de impressão da Central de Relatórios geral (#rel-impressao-area,
  // body.rel-imprimindo) — reaproveitada aqui também, sem duplicar CSS/mecânica de impressão.
  $('rel-impressao-area').innerHTML = $('bar-rel-doc-folha').innerHTML;
  document.body.classList.add('rel-imprimindo');
  window.print();
});


// ---------- Novos relatórios do Bar: cálculos puros, sem mutações ----------
const barNovoDia = v => v ? new Intl.DateTimeFormat('sv-SE', { timeZone: 'America/Sao_Paulo' }).format(new Date(v)) : '';
const barNovoCentavos = v => Math.round((Number(v) || 0) * 100);
function barNovoCalcular(tipo, f, d){
  const dentro = v => { const dia = barNovoDia(v); return dia && dia >= f.dataInicio && dia <= f.dataFim; };
  const produtos = new Map(d.produtos.map(p => [p.id,p]));
  const comandas = new Map(d.comandas.map(c => [c.id,c]));
  const vendas = new Map(d.vendas.map(v => [v.id,v]));
  const mesas = new Map(d.mesas.map(m => [m.id,m.numero]));
  const caixas = new Map(d.caixas.map(c => [c.id,c]));
  const vinculos = new Map(d.barProdutos.map(p => [p.id,p.produto_id]));
  const formas = new Map();
  for(const p of d.formas){ if(!formas.has(p.pagamento_id)) formas.set(p.pagamento_id,[]); formas.get(p.pagamento_id).push(p); }
  const pid = i => i.produto_id || vinculos.get(i.bar_produto_id);
  const valido = i => {
    const c = comandas.get(i.comanda_id), v = vendas.get(c?.venda_id);
    return !i.estornado && !c?.cancelada_em && c?.status !== 'cancelada' && !v?.cancelada_em;
  };
  const nome = id => produtos.get(id)?.nome || 'Produto não identificado';
  const dinheiro = v => Number((v / 100).toFixed(2));
  let colunas = [], linhas = [], resumos = [], notas = [];
  if(tipo === 'periodo'){
    colunas = ['Data da venda','Venda','Comanda','Mesa','Situação','Valor vendido','Formas de pagamento','Recebido líquido atual','Saldo atual'];
    const diarios = new Map(); let total = 0, quantidade = 0;
    for(const v of d.vendas.filter(v => dentro(v.criado_em)).sort((a,b) => a.criado_em.localeCompare(b.criado_em))){
      const c = d.comandas.find(c => c.venda_id === v.id);
      if(!c) continue;
      const cancelada = !!(v.cancelada_em || c.cancelada_em || c.status === 'cancelada');
      const pags = d.pagamentos.filter(p => p.comanda_id === c.id && !p.estornado);
      const recebido = pags.reduce((s,p) => s + barNovoCentavos(p.total),0);
      const valor = cancelada ? 0 : barNovoCentavos(v.total);
      const dia = barNovoDia(v.criado_em);
      const diario = diarios.get(dia) || { total:0, quantidade:0 };
      diario.total += valor; diario.quantidade += cancelada ? 0 : 1; diarios.set(dia,diario);
      total += valor; quantidade += cancelada ? 0 : 1;
      linhas.push([dia,v.numero_venda,c.id,mesas.get(c.mesa_id) ?? '—',cancelada ? 'Cancelada' : c.status,
        dinheiro(valor),pags.map(p => (formas.get(p.id)||[]).map(x => `${x.forma_pagamento}: ${dinheiro(barNovoCentavos(x.valor))}`).join(' + ') || 'Não detalhado').join(' / ') || 'Sem recebimento',dinheiro(recebido),dinheiro(cancelada ? 0 : Math.max(0,valor-recebido))]);
    }
    resumos = [['Total geral do período',dinheiro(total)],['Quantidade de vendas',quantidade], ...[...diarios].map(([dia,x]) => [`${dia} — ${x.quantidade} venda(s)`,dinheiro(x.total)])];
    notas = ['Competência pela data da venda. Cada venda/comanda é somada uma vez; vendas canceladas têm valor zero.', 'Recebido e saldo mostram a situação atual da venda, incluindo pagamentos parciais posteriores ao período. Pagamentos estornados não entram no recebido.'];
  } else if(tipo === 'caixa'){
    colunas = ['Caixa','Operador','Abertura','Fechamento','Forma','Quantidade de vendas','Recebido no período','Estornos no período','Total líquido'];
    const grupos = new Map(); let bruto = 0, estornos = 0;
    for(const p of d.pagamentos){
      if(f.caixaId && p.caixa_id !== f.caixaId) continue;
      const c = caixas.get(p.caixa_id);
      if(p.caixa_id && !c) continue;
      const entrada = dentro(p.criado_em), saida = p.estornado && dentro(p.estornado_em);
      if(!entrada && !saida) continue;
      const fs = formas.get(p.id) || [];
      const partes = fs.length ? fs.map(x => ({forma:x.forma_pagamento,valor:barNovoCentavos(x.valor)})) : [{forma:'Não detalhado',valor:barNovoCentavos(p.total)}];
      const diferenca = barNovoCentavos(p.total) - partes.reduce((s,x) => s+x.valor,0);
      if(diferenca) partes.push({forma:'Diferença não detalhada',valor:diferenca});
      for(const parte of partes){
        const key = `${p.caixa_id || 'sem-caixa'}|${parte.forma}`;
        const g = grupos.get(key) || { c, forma:parte.forma, vendas:new Set(), bruto:0, estornos:0 };
        if(entrada){ g.bruto += parte.valor; g.vendas.add(p.comanda_id); bruto += parte.valor; }
        if(saida){ g.estornos += parte.valor; estornos += parte.valor; }
        grupos.set(key,g);
      }
    }
    const vendasCaixa = new Map();
    for(const p of d.pagamentos.filter(p => dentro(p.criado_em) && (!f.caixaId || p.caixa_id === f.caixaId) && (!p.caixa_id || caixas.has(p.caixa_id)))){
      const key=p.caixa_id || 'Sem caixa'; if(!vendasCaixa.has(key)) vendasCaixa.set(key,new Set()); vendasCaixa.get(key).add(p.comanda_id);
    }
    linhas = [...grupos.values()].map(g => [g.c?.numero ?? 'Sem caixa',g.c?.aberto_por_nome || '—',g.c?.aberto_em || '—',g.c?.fechado_em || 'Aberto',g.forma,g.vendas.size,dinheiro(g.bruto),dinheiro(g.estornos),dinheiro(g.bruto-g.estornos)]);
    resumos = [['Total recebido',dinheiro(bruto)],['Estornos',dinheiro(estornos)],['Total líquido',dinheiro(bruto-estornos)], ...[...vendasCaixa].map(([id,ids]) => [`Vendas distintas — caixa ${caixas.get(id)?.numero ?? id}`,ids.size])];
    notas = ['Recebimentos pela data do pagamento e estornos pela data do estorno, sempre no caixa original. Não soma movimentos de caixa novamente.', 'Quantidade de vendas: comandas distintas com recebimento no período, incluindo recebimentos depois estornados. Uma comanda com pagamentos parciais conta uma vez por caixa; quantidades por forma não devem ser somadas entre formas.'];
    if(d.pagamentos.some(p => p.estornado && !p.estornado_em)) notas.push('Há pagamentos legados estornados sem data de estorno; não é possível atribuí-los a um dia do período.');
  } else if(tipo === 'produto'){
    colunas = ['Produto','Data da venda','Quantidade','Valor unitário praticado','Total vendido'];
    const grupos = new Map(), totais = new Map(); let total = 0;
    for(const i of d.itens){
      const id = pid(i); if(!valido(i) || !dentro(i.criado_em) || (f.produtos?.length && !f.produtos.includes(id))) continue;
      const preco = barNovoCentavos(i.preco_unitario), valor = Math.round(Number(i.quantidade)*preco);
      const key = `${id}|${barNovoDia(i.criado_em)}|${preco}`;
      const g = grupos.get(key) || {id,dia:barNovoDia(i.criado_em),preco,qtd:0,total:0};
      g.qtd += Number(i.quantidade); g.total += valor; grupos.set(key,g);
      totais.set(id,(totais.get(id)||0)+valor); total += valor;
    }
    linhas = [...grupos.values()].sort((a,b) => a.dia.localeCompare(b.dia)||nome(a.id).localeCompare(nome(b.id))).map(g => [nome(g.id),g.dia,g.qtd,dinheiro(g.preco),dinheiro(g.total)]);
    resumos = [['Total geral',dinheiro(total)], ...[...totais].map(([id,v]) => [nome(id),dinheiro(v)])];
    notas = ['Itens comerciais simples e compostos, pela data do lançamento. Preços históricos praticados; itens e comandas cancelados excluídos. Valores brutos dos itens, antes dos ajustes da comanda; não soma componentes novamente.'];
  } else if(tipo === 'comparativo'){
    const selecionados = [...new Set(f.produtos || [])];
    if(!selecionados.length || selecionados.length > 5 || selecionados.length !== f.produtos.length || selecionados.some(id => !produtos.has(id))) throw new Error('Selecione de um a cinco produtos diferentes da empresa.');
    colunas = ['Produto','Data da movimentação','Quantidade','Unidade','Origem','Produto composto de origem'];
    const itens = new Map(d.itens.map(i => [i.id,i]));
    const baixasPorItem = new Map();
    for(const b of d.baixas){ if(!baixasPorItem.has(b.pedido_item_id)) baixasPorItem.set(b.pedido_item_id,[]); baixasPorItem.get(b.pedido_item_id).push(b); }
    const grupos = new Map(), diarios = new Map(), totais = new Map(selecionados.map(id => [id,0]));
    const adicionar = (id,data,qtd,origem,composto='') => {
      if(!selecionados.includes(id) || !dentro(data)) return;
      const dia = barNovoDia(data), key = JSON.stringify([id,dia,origem,composto]);
      const g = grupos.get(key) || {id,dia,qtd:0,origem,composto}; g.qtd += Number(qtd); grupos.set(key,g);
      totais.set(id,totais.get(id)+Number(qtd));
      if(!diarios.has(dia)) diarios.set(dia,new Map()); const ds=diarios.get(dia); ds.set(id,(ds.get(id)||0)+Number(qtd));
    };
    for(const i of d.itens){
      if(!valido(i)) continue;
      const id = pid(i), diretas = (baixasPorItem.get(i.id)||[]).filter(b => b.produto_id === id);
      if(diretas.length && !diretas.some(b => !b.estornada)) continue;
      adicionar(id,i.criado_em,i.quantidade,'Venda direta');
    }
    for(const b of d.baixas){
      const i = itens.get(b.pedido_item_id);
      if(b.estornada || !i || !valido(i) || b.produto_id === pid(i)) continue;
      adicionar(b.produto_id,b.criado_em,b.quantidade,'Componente de produto composto',nome(pid(i)));
    }
    linhas = [...grupos.values()].sort((a,b) => selecionados.indexOf(a.id)-selecionados.indexOf(b.id)||a.dia.localeCompare(b.dia)).map(g => [nome(g.id),g.dia,g.qtd,produtos.get(g.id)?.unidade_comercial || 'Não informada',g.origem,g.composto || '—']);
    resumos = selecionados.map(id => [`${nome(id)} (${produtos.get(id)?.unidade_comercial || 'unidade não informada'})`,totais.get(id)]);
    const comparacao = { colunas:['Data',...selecionados.map(id => `${nome(id)} (${produtos.get(id)?.unidade_comercial || 'unidade não informada'})`)], linhas:[...diarios].sort(([a],[b]) => a.localeCompare(b)).map(([dia,ds]) => [dia,...selecionados.map(id => ds.get(id)||0)]) };
    notas = ['Consumo de componentes extraído exclusivamente das baixas históricas. Itens cancelados e baixas estornadas excluídos. A baixa do próprio produto vendido não é contada novamente.', 'Unidade exibida conforme cadastro atual: as baixas históricas não armazenam um retrato da unidade. Não se somam quantidades de produtos com unidades diferentes.'];
    return {colunas,linhas,resumos,notas,comparacao};
  } else throw new Error('Relatório inválido.');
  return {colunas,linhas,resumos,notas};
}
// ---------- Fim dos cálculos puros dos novos relatórios ----------

let barNovoCargaFiltros = Promise.resolve(), barNovoFiltroSeq = 0, barNovoXlsx = null;
async function barNovoLer(tabela, colunas, empresa){
  if(!visivelBarSubview('relatorios')) throw new Error('Sem permissão para relatórios do Bar.');
  const {data,error} = await buscarTodos(() => supabase.from(tabela).select(colunas).eq('empresa_id',empresa).order('id'), {tamanhoPagina:500,maximo:Infinity});
  if(error) throw error;
  if(empresa !== await obterEmpresaId() || !visivelBarSubview('relatorios')) throw new Error('A sessão mudou. Gere o relatório novamente.');
  return data || [];
}
function barNovoPrepararFiltros(rel){
  const seq = ++barNovoFiltroSeq, campos = $('bar-rel-filtro-campos');
  barNovoXlsx = null; $('bar-rel-doc-folha').innerHTML = '';
  if(rel.filtros.includes('novo_caixa')) campos.insertAdjacentHTML('beforeend','<div class="field"><label>Caixa do Bar</label><select id="bar-novo-caixa"><option value="">Todos os caixas</option></select></div>');
  const quantidade = rel.filtros.includes('novo_comparativo') ? 5 : rel.filtros.includes('novo_produto') ? 1 : 0;
  for(let i=1;i<=quantidade;i++) campos.insertAdjacentHTML('beforeend',`<div class="field" style="min-width:220px"><label for="bar-novo-busca-${i}">Produto ${i}</label><input type="search" id="bar-novo-busca-${i}" placeholder="Pesquisar pelo nome"><select id="bar-novo-produto-${i}" data-bar-novo-produto><option value="">${quantidade===1?'Todos os produtos':'Selecione um produto'}</option></select></div>`);
  barNovoCargaFiltros = (async () => {
    const empresa = await obterEmpresaId();
    const [produtos,caixas] = await Promise.all([
      quantidade ? barNovoLer('produtos','id,nome',empresa) : [],
      rel.filtros.includes('novo_caixa') ? barNovoLer('caixas','id,numero,tipo_caixa,aberto_por_nome,aberto_em',empresa) : [],
    ]);
    if(seq !== barNovoFiltroSeq) return;
    if($('bar-novo-caixa')) $('bar-novo-caixa').innerHTML = '<option value="">Todos os caixas</option>'+caixas.filter(c => c.tipo_caixa==='BAR').map(c => `<option value="${escapeHtml(c.id)}">Caixa ${c.numero} — ${escapeHtml(c.aberto_por_nome || '—')} — ${escapeHtml(cxDataHora(c.aberto_em))}</option>`).join('');
    const atualizar = () => {
      const selecionados = Array.from(document.querySelectorAll('[data-bar-novo-produto]')).map(s => s.value);
      for(let i=1;i<=quantidade;i++){
        const sel=$('bar-novo-produto-'+i), atual=sel.value, termo=$('bar-novo-busca-'+i).value.trim().toLocaleLowerCase('pt-BR');
        sel.innerHTML = `<option value="">${quantidade===1?'Todos os produtos':'Selecione um produto'}</option>`+produtos.filter(p => (p.id===atual || !selecionados.includes(p.id)) && (p.id===atual || p.nome.toLocaleLowerCase('pt-BR').includes(termo))).sort((a,b) => a.nome.localeCompare(b.nome)).map(p => `<option value="${escapeHtml(p.id)}">${escapeHtml(p.nome)}</option>`).join('');
        sel.value=atual;
      }
    };
    for(let i=1;i<=quantidade;i++){ $('bar-novo-busca-'+i).oninput=atualizar; $('bar-novo-produto-'+i).onchange=atualizar; }
    atualizar();
  })();
  barNovoCargaFiltros.catch(e => { if(seq===barNovoFiltroSeq) $('bar-rel-filtro-msg').textContent='Não foi possível carregar os filtros: '+mensagemBancoAcesso(e); });
}
async function barNovoAguardarFiltros(){ await barNovoCargaFiltros; }
$('btn-bar-rel-novos-limpar').onclick = () => {
  ++barNovoFiltroSeq; barNovoXlsx=null; barRelCsvAtual=null;
  abrirFiltrosRelatorioBar(barRelRelatorioAtual);
  $('bar-rel-filtro-data-inicio').value=''; $('bar-rel-filtro-data-fim').value='';
};
async function barNovoGerar(tipo,f){
  if(!visivelBarSubview('relatorios')) throw new Error('Sem permissão para relatórios do Bar.');
  const empresa = await obterEmpresaId();
  const seq = barNovoFiltroSeq;
  const {data:d,error}=await supabase.rpc('bar_relatorio_dados',{
    p_tipo:tipo,p_inicio:f.dataInicio,p_fim:f.dataFim,p_caixa:f.caixaId||null,p_produtos:f.produtos||[]
  });
  if(error)throw error;
  if(!d||d.empresa_id!==empresa||empresa!==await obterEmpresaId()||!visivelBarSubview('relatorios'))throw new Error('A sessão mudou. Gere o relatório novamente.');
  if(seq !== barNovoFiltroSeq) throw new Error('Os filtros mudaram. Gere o relatório novamente.');
  d.vendas=d.vendas.filter(v => v.tipo==='bar'); d.caixas=d.caixas.filter(c => c.tipo_caixa==='BAR');
  const r = barNovoCalcular(tipo,f,d);
  barNovoXlsx = {empresa,seq:barNovoFiltroSeq,tipo,f:{...f},r};
  const monetaria = titulo => /valor vendido|recebido|saldo|valor unitário|total vendido|estornos|total líquido/i.test(titulo);
  return {colunas:r.colunas,linhas:r.linhas.map(l => l.map((v,i) => escapeHtml(monetaria(r.colunas[i]) ? brl(v) : String(v ?? '')))),metricas:r.resumos.map(([label,valor]) => ({label,valor:tipo === 'comparativo' || /quantidade|vendas distintas/i.test(label) ? String(valor) : brl(valor)})),rodape:r.notas,
    htmlDetalhe:r.comparacao ? barHistTabela('Comparação diária',r.comparacao.colunas,r.comparacao.linhas) : ''};
}
$('btn-bar-rel-exportar-xlsx').onclick = async () => {
  const resultado=barNovoXlsx, btn=$('btn-bar-rel-exportar-xlsx');
  if(!resultado || !visivelBarSubview('relatorios')) return;
  btn.disabled=true;
  try {
    const XLSX=await import('https://cdn.sheetjs.com/xlsx-0.20.3/package/xlsx.mjs');
    if(resultado !== barNovoXlsx || resultado.empresa !== await obterEmpresaId() || !visivelBarSubview('relatorios')) throw new Error('Gere o relatório novamente para exportar.');
    const wb=XLSX.utils.book_new(), r=resultado.r;
    for(const [nome,rows] of [['Dados',[r.colunas,...r.linhas]],['Totais',[['Descrição','Total'],...r.resumos]],['Critérios',[['Período',resultado.f.dataInicio,resultado.f.dataFim],...r.notas.map(n => [n])]],...(r.comparacao ? [['Comparação diária',[r.comparacao.colunas,...r.comparacao.linhas]]] : [])]){
      const sheet=XLSX.utils.aoa_to_sheet(rows); sheet['!cols']=rows[0].map(() => ({wch:24})); XLSX.utils.book_append_sheet(wb,sheet,nome);
    }
    XLSX.writeFile(wb,`florest-bar-${resultado.tipo}-${resultado.f.dataInicio}-${resultado.f.dataFim}.xlsx`);
  } catch(error){ alert('Não foi possível exportar: '+mensagemBancoAcesso(error)); }
  finally { btn.disabled=false; }
};

// ---------- Histórico de mesas por comanda e por caixa (somente leitura) ----------
async function barHistBuscar(montar){
  const r = await barBuscarTodos(montar, { tamanhoPagina: 800, maximo: 100000 });
  if(r.error) throw new Error(r.error.message || 'Falha ao consultar histórico');
  return r.data || [];
}
async function popularMesasHistoricoBar(){
  const el=$('bar-rel-filtro-mesa-hist'); if(!el) return;
  try {
    const mesas=await barHistBuscar(()=>supabase.from('bar_mesas').select('id,numero').order('numero'));
    el.innerHTML='<option value="">Selecione a mesa</option>'+mesas.map(m=>`<option value="${escapeHtml(m.id)}">Mesa ${Number(m.numero)}</option>`).join('');
  }catch(e){el.innerHTML='<option value="">Erro ao carregar mesas</option>'; $('bar-rel-filtro-msg').textContent=e.message;}
}
async function popularCaixasHistoricoBar(){
  const el=$('bar-rel-filtro-caixa-hist'); if(!el) return;
  try {
    const {data,error}=await supabase.rpc('caixa_listar',{p_tipo:'BAR',p_limite:500});
    if(error) throw error;
    const caixas=(data?.itens||[]).filter(x=>x.caixa?.status==='fechado');
    el.innerHTML='<option value="">Selecione o caixa fechado</option>'+caixas.map(x=>`<option value="${escapeHtml(x.caixa.id)}">Caixa nº ${Number(x.caixa.numero)} — ${escapeHtml(x.caixa.aberto_por_nome||'Operador não identificado')} — ${escapeHtml(cxDataHora(x.caixa.fechado_em))}</option>`).join('');
    if(!caixas.length) $('bar-rel-filtro-msg').textContent='Nenhum caixa fechado disponível na lista de até 500 caixas recentes.';
  }catch(e){el.innerHTML='<option value="">Erro ao carregar caixas</option>'; $('bar-rel-filtro-msg').textContent=e.message;}
}
function barHistDin(v){return brl(Number(v)||0);}
function barHistHora(v){return v?cxDataHora(v):'—';}
function barHistTabela(tit, cols, rows){
  return `<h3 style="margin:20px 0 8px">${escapeHtml(tit)}</h3><table class="rel-doc-tabela"><thead><tr>${cols.map(c=>`<th>${escapeHtml(c)}</th>`).join('')}</tr></thead><tbody>${rows.length?rows.map(row=>`<tr>${row.map(c=>`<td>${escapeHtml(String(c??'—'))}</td>`).join('')}</tr>`).join(''):`<tr><td colspan="${cols.length}">Nenhum registro</td></tr>`}</tbody></table>`;
}
async function relatorioBarHistoricoMesaCaixa(f){
  // Toda consulta usa a sessão Supabase/RLS da empresa; nenhuma mutação é executada.
  const caixas=await barHistBuscar(()=>supabase.from('caixas').select('id,numero,status,aberto_em,fechado_em,aberto_por_nome,fechado_por_nome').eq('tipo_caixa','BAR').order('aberto_em',{ascending:false}));
  const caixaMap=new Map(caixas.map(c=>[c.id,c]));
  const mesas=await barHistBuscar(()=>supabase.from('bar_mesas').select('id,numero').order('numero'));
  const mesaMap=new Map(mesas.map(m=>[m.id,m.numero]));
  let comandas=await barHistBuscar(()=>supabase.from('bar_comandas').select('id,mesa_id,status,aberta_em,fechada_em,criado_por,desconto,acrescimo,taxa_servico,cancelada_em').order('aberta_em',{ascending:true}));
  if(f.mesaId) comandas=comandas.filter(c=>c.mesa_id===f.mesaId);
  const pagamentos=await barHistBuscar(()=>supabase.from('bar_pagamentos').select('id,comanda_id,caixa_id,total,estornado,criado_em').order('criado_em'));
  const pagamentosPorComanda=new Map();
  pagamentos.forEach(p=>{if(!pagamentosPorComanda.has(p.comanda_id)) pagamentosPorComanda.set(p.comanda_id,[]); pagamentosPorComanda.get(p.comanda_id).push(p);});
  // Caixa fechado: identifica comandas com recebimentos nesse caixa OU abertas durante o turno.
  // Movimentos são atribuídos pelo caixa_id do pagamento, não pela data da comanda.
  if(f.caixaId){
    const cx=caixaMap.get(f.caixaId);
    if(!cx || cx.status!=='fechado') throw new Error('O caixa selecionado não está fechado ou não pode ser consultado.');
    comandas=comandas.filter(c=>(pagamentosPorComanda.get(c.id)||[]).some(p=>p.caixa_id===f.caixaId) ||
      (c.aberta_em && c.aberta_em>=cx.aberto_em && (!cx.fechado_em || c.aberta_em<=cx.fechado_em)));
  }
  const ids=new Set(comandas.map(c=>c.id));
  const itens=await barHistBuscar(()=>supabase.from('bar_pedidos_itens').select('id,comanda_id,bar_produto_id,produto_id,quantidade,preco_unitario,estornado,estorno_motivo,criado_em'));
  const itensFiltrados=itens.filter(i=>ids.has(i.comanda_id));
  const formas=await barHistBuscar(()=>supabase.from('bar_pagamentos_formas').select('pagamento_id,forma_pagamento,valor'));
  const formasMap=new Map();formas.forEach(p=>{if(!formasMap.has(p.pagamento_id))formasMap.set(p.pagamento_id,[]);formasMap.get(p.pagamento_id).push(p);});
  const produtos=await barHistBuscar(()=>supabase.from('produtos').select('id,nome'));
  const nomesProduto=new Map(produtos.map(p=>[p.id,p.nome]));
  const barProdutos=await barHistBuscar(()=>supabase.from('bar_produtos').select('id,produto_id'));
  const vinculos=new Map(barProdutos.map(p=>[p.id,p.produto_id]));
  const usuarios=await barHistBuscar(()=>supabase.from('perfis').select('id,nome'));
  const nomesUsuarios=new Map(usuarios.map(u=>[u.id,u.nome]));
  const itensPorComanda=new Map();itensFiltrados.forEach(i=>{if(!itensPorComanda.has(i.comanda_id))itensPorComanda.set(i.comanda_id,[]);itensPorComanda.get(i.comanda_id).push(i);});
  const csvLinhas=[['Mesa','Comanda ID','Aberta em','Fechada em','Status','Caixas','Tipo','Produto/Forma','Quantidade','Valor','Estornado']];
  const resumoMesa=new Map();let detalhe='';let totalRecebido=0, totalConsumo=0, qtdAberturas=0;
  const ordenadas=[...comandas].sort((a,b)=>(mesaMap.get(a.mesa_id)||0)-(mesaMap.get(b.mesa_id)||0) || String(a.aberta_em).localeCompare(String(b.aberta_em)));
  for(const c of ordenadas){
    const numero=mesaMap.get(c.mesa_id)??'?';
    const listaItens=itensPorComanda.get(c.id)||[];
    const pags=pagamentosPorComanda.get(c.id)||[];
    const consumo=listaItens.filter(i=>!i.estornado).reduce((s,i)=>s+Number(i.quantidade)*Number(i.preco_unitario),0);
    const recebTotal=pags.filter(p=>!p.estornado).reduce((s,p)=>s+Number(p.total),0);
    const recebCaixa=pags.filter(p=>!p.estornado&&(!f.caixaId||p.caixa_id===f.caixaId)).reduce((s,p)=>s+Number(p.total),0);
    const abertaNoCaixa=!f.caixaId || (c.aberta_em>=caixaMap.get(f.caixaId).aberto_em && c.aberta_em<=caixaMap.get(f.caixaId).fechado_em);
    const chave=numero;
    if(!resumoMesa.has(chave)) resumoMesa.set(chave,{aberturas:0,consumo:0,recebido:0});
    const rm=resumoMesa.get(chave);
    if(abertaNoCaixa){rm.aberturas++;qtdAberturas++;rm.consumo+=consumo;totalConsumo+=consumo;}
    rm.recebido+=recebCaixa;totalRecebido+=recebCaixa;
    const caixasComanda=[...new Set(pags.map(p=>p.caixa_id).filter(Boolean))].map(id=>caixaMap.get(id)?'nº '+caixaMap.get(id).numero:'Não identificado').join(', ')||'Sem pagamento';
    const itensRows=listaItens.map(i=>[nomesProduto.get(i.produto_id||vinculos.get(i.bar_produto_id))||'Produto não identificado',Number(i.quantidade),barHistDin(i.preco_unitario),barHistDin(Number(i.quantidade)*Number(i.preco_unitario)),i.estornado?'ESTORNADO'+(i.estorno_motivo?' — '+i.estorno_motivo:''):'Válido']);
    listaItens.forEach(i=>csvLinhas.push([numero,c.id,barHistHora(c.aberta_em),barHistHora(c.fechada_em),c.status,caixasComanda,'Produto',nomesProduto.get(i.produto_id||vinculos.get(i.bar_produto_id))||'Não identificado',i.quantidade,Number(i.quantidade)*Number(i.preco_unitario),i.estornado?'Sim':'Não']));
    pags.forEach(p=>csvLinhas.push([numero,c.id,barHistHora(c.aberta_em),barHistHora(c.fechada_em),c.status,caixaMap.get(p.caixa_id)?.numero||'Sem caixa','Pagamento',(formasMap.get(p.id)||[]).map(x=>x.forma_pagamento+' '+barHistDin(x.valor)).join(' + '),1,p.total,p.estornado?'Sim':'Não']));
    const pagamentosRows=pags.map(p=>[barHistHora(p.criado_em),caixaMap.get(p.caixa_id)?'Caixa nº '+caixaMap.get(p.caixa_id).numero:'Sem caixa', (formasMap.get(p.id)||[]).map(x=>x.forma_pagamento+' '+barHistDin(x.valor)).join(' + ')||'Não detalhado',barHistDin(p.total),p.estornado?'ESTORNADO':'Registrado']);
    detalhe+=`<section style="page-break-inside:avoid;border-top:2px solid #cbd5e1;margin-top:22px;padding-top:12px"><h3>Mesa ${escapeHtml(numero)} — Comanda ${escapeHtml(c.id.slice(0,8))}</h3><p>Abertura: ${escapeHtml(barHistHora(c.aberta_em))} · Fechamento: ${escapeHtml(barHistHora(c.fechada_em))} · Status: ${escapeHtml(c.status)} · Aberta por: ${escapeHtml(nomesUsuarios.get(c.criado_por)||'Não identificado')} · Caixas com pagamento: ${escapeHtml(caixasComanda)}</p><p><b>Consumo válido: ${barHistDin(consumo)}</b> · Total recebido na comanda: ${barHistDin(recebTotal)} · Recebido ${f.caixaId?'neste caixa':'em todos os caixas'}: ${barHistDin(recebCaixa)}</p>${barHistTabela('Produtos e cancelamentos',['Produto','Qtd.','Preço','Subtotal','Situação'],itensRows)}${barHistTabela('Pagamentos e estornos',['Data','Caixa','Forma','Valor','Situação'],pagamentosRows)}</section>`;
  }
  const linhas=[...resumoMesa.entries()].sort((a,b)=>Number(a[0])-Number(b[0])).map(([n,v])=>['Mesa '+n,v.aberturas,barHistDin(v.consumo),barHistDin(v.recebido)]);
  const cx=f.caixaId?caixaMap.get(f.caixaId):null;
  return {
    titulo:cx?`Mesas discriminadas — Caixa nº ${cx.numero}`:`Histórico completo — Mesa ${mesaMap.get(f.mesaId)||'?'}`,
    metricas:[{label:'Caixa',valor:cx?`nº ${cx.numero} — ${cx.aberto_por_nome||'Operador não identificado'} — ${barHistHora(cx.aberto_em)} até ${barHistHora(cx.fechado_em)}`:'Todos os caixas'}, {label:'Comandas relacionadas',valor:String(comandas.length)},{label:'Aberturas no período do caixa',valor:String(qtdAberturas)},{label:'Consumo das aberturas',valor:barHistDin(totalConsumo)},{label:'Recebimentos atribuídos',valor:barHistDin(totalRecebido)}],
    colunas:['Mesa','Aberturas','Consumo das aberturas','Recebido'],linhas,
    rodape:['Os recebimentos são atribuídos pelo caixa vinculado ao pagamento. Aberturas são atribuídas pelo horário do caixa. Comandas que atravessam caixas podem aparecer em mais de um fechamento, sem duplicar recebimentos.','O consumo de comandas abertas antes do caixa não entra no total de consumo das aberturas deste caixa.'],
    htmlDetalhe:detalhe, csvLinhas
  };
}

// ---------- Geradores de relatório — Módulo Bar (leitura, sem alterar nada do módulo) ----------
// Reaproveita só tabelas/colunas confirmadas nas Migrations 016/018 (bar_pedidos, bar_pedidos_itens,
// bar_mesas — FK composta bar_pedidos(empresa_id, mesa_id) -> bar_mesas(empresa_id, id), mesmo tipo
// de relacionamento já usado em outros relatórios, ex. notas_entrada -> fornecedores). Não inclui
// relatório de formas de pagamento do Bar: as colunas de bar_pagamentos_formas para esse
// cruzamento específico não foram confirmadas.

async function buscarItensBarPeriodo(filtros, colunas){
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_pedidos_itens')
    .select(colunas)
    .eq('estornado', false)
    .gte('criado_em', inicioISO)
    .lte('criado_em', fimISO));
  if(error) throw error;
  return data || [];
}

async function buscarPedidosBarPeriodo(filtros){
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_pedidos')
    .select('id, criado_em, criado_por, mesa_id, bar_mesas(numero)')
    .gte('criado_em', inicioISO)
    .lte('criado_em', fimISO)
    .order('criado_em', { ascending: true })
    .order('id', { ascending: true }));
  if(error) throw error;
  return data || [];
}

async function buscarItensPorPedidoBar(pedidoIds){
  if(!pedidoIds.length) return [];
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_pedidos_itens')
    .select('pedido_id, quantidade, preco_unitario')
    .eq('estornado', false)
    .in('pedido_id', pedidoIds));
  if(error) throw error;
  return data || [];
}

// Nome de exibição por usuário (Fase 4 — Migration 020): bar_funcionarios_nomes() substitui o uso
// anterior de usuarios_listar() aqui. usuarios_listar() só pode ser chamada por quem é proprietário
// ou já tem o módulo "usuarios" — um garçom comum (ou um gerente só com bar_configurar) nunca
// conseguiria resolver nome nenhum, nem nestes relatórios nem em "Lançado por" no Mini PDV.
// bar_funcionarios_nomes() é liberada para qualquer permissão de leitura do Bar, devolve só
// id+nome (nunca e-mail/permissões) e inclui também garçons já excluídos — pedidos antigos
// precisam continuar mostrando o nome de quem lançou. Se a chamada falhar por qualquer motivo, os
// relatórios/o Mini PDV continuam funcionando — só mostram um identificador curto no lugar do
// nome, nunca quebram a tela.
// Prazo apenas para leituras; não cancela nem repete pagamentos ou pedidos.
async function barLer(request,limite=12000){
 const controller=new AbortController();let timer;
 try{
  const read=typeof request==='function'?request(controller.signal):request;
  const pending=read?.abortSignal?read.abortSignal(controller.signal):read;
  const timeout=new Promise((_,reject)=>{timer=setTimeout(()=>{controller.abort();reject(new Error('A leitura demorou. Confira a conexão e atualize novamente.'))},limite)});
  return await Promise.race([pending,timeout]);
 }finally{clearTimeout(timer)}
}
function barBuscarTodos(montar,opcoes){return buscarTodos(()=>({range:(...args)=>barLer(montar().range(...args))}),opcoes)}

async function resolverNomesFuncionariosBar(){
  const nomesPorId = {};
  try {
    const { data: funcionarios, error } = await barLer(supabase.rpc('bar_funcionarios_nomes'));
    if(!error && funcionarios){
      funcionarios.forEach(u => { nomesPorId[u.id] = u.nome; });
    }
  } catch(err){
    console.warn('Não foi possível resolver os nomes de funcionários para o Bar.', err);
  }
  return nomesPorId;
}

function nomeUsuarioBar(id, nomesPorId){
  if(!id) return 'Não identificado';
  return nomesPorId[id] || ('Usuário ' + id.slice(0, 8));
}

async function relatorioBarProdutosMaisVendidos(filtros){
  const itens = await buscarItensBarPeriodo(filtros, 'quantidade, preco_unitario, produto_id, produtos(nome)');
  const porProduto = {};
  itens.forEach(item => {
    const chave = item.produto_id;
    porProduto[chave] = porProduto[chave] || { nome: item.produtos ? item.produtos.nome : 'Produto removido', quantidade: 0, total: 0 };
    porProduto[chave].quantidade += Number(item.quantidade);
    porProduto[chave].total += Number(item.quantidade) * Number(item.preco_unitario);
  });
  const top = Object.values(porProduto).sort((a, b) => b.quantidade - a.quantidade).slice(0, 10);
  return {
    titulo: 'Produtos mais vendidos',
    colunas: ['Produto', 'Quantidade', 'Valor'],
    linhas: top.map(p => [escapeHtml(p.nome), formatarQuantidade(p.quantidade), formatarReais(p.total)]),
  };
}

async function relatorioBarFaturamentoPeriodo(filtros){
  const itens = await buscarItensBarPeriodo(filtros, 'quantidade, preco_unitario');
  const total = itens.reduce((s, it) => s + Number(it.quantidade) * Number(it.preco_unitario), 0);
  return {
    titulo: 'Faturamento do Bar por período',
    metricas: [
      { label: 'Itens lançados (não estornados)', valor: itens.length.toLocaleString('pt-BR') },
      { label: 'Faturamento do Bar', valor: formatarReais(total) },
    ],
  };
}

async function relatorioBarPedidosPeriodo(filtros){
  const pedidos = await buscarPedidosBarPeriodo(filtros);
  const [itens, nomesPorId] = await Promise.all([
    buscarItensPorPedidoBar(pedidos.map(p => p.id)),
    resolverNomesFuncionariosBar(),
  ]);

  const porPedido = {};
  itens.forEach(it => {
    porPedido[it.pedido_id] = porPedido[it.pedido_id] || { qtd: 0, valor: 0 };
    porPedido[it.pedido_id].qtd += Number(it.quantidade);
    porPedido[it.pedido_id].valor += Number(it.quantidade) * Number(it.preco_unitario);
  });

  let totalQtd = 0, totalValor = 0;
  const linhas = pedidos.map(p => {
    const agr = porPedido[p.id] || { qtd: 0, valor: 0 };
    totalQtd += agr.qtd; totalValor += agr.valor;
    return [
      new Date(p.criado_em).toLocaleString('pt-BR'),
      p.bar_mesas ? ('Mesa ' + p.bar_mesas.numero) : '—',
      escapeHtml(nomeUsuarioBar(p.criado_por, nomesPorId)),
      formatarQuantidade(agr.qtd),
      formatarReais(agr.valor),
    ];
  });

  return {
    titulo: 'Pedidos por período',
    colunas: ['Data/Hora', 'Mesa', 'Usuário', 'Itens', 'Valor'],
    linhas,
    totalizadores: ['', '', 'Total', formatarQuantidade(totalQtd), formatarReais(totalValor)],
  };
}

async function relatorioBarPedidosPorUsuario(filtros){
  const pedidos = await buscarPedidosBarPeriodo(filtros);
  const nomesPorId = await resolverNomesFuncionariosBar();

  const porUsuario = {};
  pedidos.forEach(p => {
    const chave = p.criado_por || 'sem-usuario';
    porUsuario[chave] = (porUsuario[chave] || 0) + 1;
  });

  const linhas = Object.entries(porUsuario).sort((a, b) => b[1] - a[1]);
  return {
    titulo: 'Pedidos lançados por usuário',
    colunas: ['Usuário', 'Pedidos lançados'],
    linhas: linhas.map(([id, qtd]) => [
      escapeHtml(id === 'sem-usuario' ? 'Não identificado' : nomeUsuarioBar(id, nomesPorId)),
      qtd,
    ]),
  };
}

async function relatorioBarVendasPorMesa(filtros){
  const pedidos = await buscarPedidosBarPeriodo(filtros);
  const itens = await buscarItensPorPedidoBar(pedidos.map(p => p.id));

  const porPedido = {};
  itens.forEach(it => {
    porPedido[it.pedido_id] = porPedido[it.pedido_id] || { qtd: 0, valor: 0 };
    porPedido[it.pedido_id].qtd += Number(it.quantidade);
    porPedido[it.pedido_id].valor += Number(it.quantidade) * Number(it.preco_unitario);
  });

  const porMesa = {};
  pedidos.forEach(p => {
    const numero = p.bar_mesas ? p.bar_mesas.numero : null;
    const chave = numero != null ? numero : 'sem-mesa';
    porMesa[chave] = porMesa[chave] || { numero, pedidos: 0, qtd: 0, valor: 0 };
    const agr = porPedido[p.id] || { qtd: 0, valor: 0 };
    porMesa[chave].pedidos += 1;
    porMesa[chave].qtd += agr.qtd;
    porMesa[chave].valor += agr.valor;
  });

  const linhas = Object.values(porMesa).sort((a, b) => (a.numero ?? 0) - (b.numero ?? 0));
  const totalPedidos = linhas.reduce((s, m) => s + m.pedidos, 0);
  const totalQtd = linhas.reduce((s, m) => s + m.qtd, 0);
  const totalValor = linhas.reduce((s, m) => s + m.valor, 0);
  return {
    titulo: 'Vendas por mesa',
    colunas: ['Mesa', 'Pedidos', 'Itens', 'Valor'],
    linhas: linhas.map(m => [
      m.numero != null ? ('Mesa ' + m.numero) : 'Não identificada',
      m.pedidos,
      formatarQuantidade(m.qtd),
      formatarReais(m.valor),
    ]),
    totalizadores: ['Total', totalPedidos, formatarQuantidade(totalQtd), formatarReais(totalValor)],
  };
}

// ---------------------------------------------------------------------
// Relatórios de GARÇOM (Fase 4). Os três reaproveitam exatamente as mesmas consultas de sempre
// (buscarPedidosBarPeriodo/buscarItensPorPedidoBar, bar_pedidos.criado_por) — nenhuma tabela ou
// coluna nova foi necessária: a autoria já existia desde a Migration 016/017.
// ---------------------------------------------------------------------

async function relatorioBarAtendimentoPorGarcom(filtros){
  const pedidos = await buscarPedidosBarPeriodo(filtros);
  const [itens, nomesPorId] = await Promise.all([
    buscarItensPorPedidoBar(pedidos.map(p => p.id)),
    resolverNomesFuncionariosBar(),
  ]);
  const porPedido = {};
  itens.forEach(it => {
    porPedido[it.pedido_id] = porPedido[it.pedido_id] || { qtd: 0, valor: 0 };
    porPedido[it.pedido_id].qtd += Number(it.quantidade);
    porPedido[it.pedido_id].valor += Number(it.quantidade) * Number(it.preco_unitario);
  });
  const porGarcom = {};
  pedidos.forEach(p => {
    const chave = p.criado_por || 'sem-usuario';
    const agr = porPedido[p.id] || { qtd: 0, valor: 0 };
    porGarcom[chave] = porGarcom[chave] || { pedidos: 0, itens: 0, valor: 0 };
    porGarcom[chave].pedidos += 1;
    porGarcom[chave].itens += agr.qtd;
    porGarcom[chave].valor += agr.valor;
  });
  const linhas = Object.entries(porGarcom).sort((a, b) => b[1].valor - a[1].valor);
  let totalPedidos = 0, totalItens = 0, totalValor = 0;
  const linhasFmt = linhas.map(([id, d]) => {
    totalPedidos += d.pedidos; totalItens += d.itens; totalValor += d.valor;
    return [
      escapeHtml(id === 'sem-usuario' ? 'Não identificado' : nomeUsuarioBar(id, nomesPorId)),
      formatarQuantidade(d.pedidos),
      formatarQuantidade(d.itens),
      formatarReais(d.valor),
    ];
  });
  return {
    titulo: 'Atendimento por garçom',
    colunas: ['Garçom', 'Pedidos lançados', 'Itens lançados', 'Valor movimentado'],
    linhas: linhasFmt,
    totalizadores: ['Total', formatarQuantidade(totalPedidos), formatarQuantidade(totalItens), formatarReais(totalValor)],
  };
}

async function buscarPedidosBarDeGarcomPeriodo(filtros){
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_pedidos')
    .select('id, criado_em, mesa_id, bar_mesas(numero)')
    .eq('criado_por', filtros.garcomId)
    .gte('criado_em', inicioISO)
    .lte('criado_em', fimISO)
    .order('criado_em', { ascending: true })
    .order('id', { ascending: true }));
  if(error) throw error;
  return data || [];
}

async function buscarItensDetalhadosPorPedidoBar(pedidoIds){
  if(!pedidoIds.length) return [];
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_pedidos_itens')
    .select('pedido_id, quantidade, preco_unitario, produtos ( nome )')
    .eq('estornado', false)
    .in('pedido_id', pedidoIds));
  if(error) throw error;
  return data || [];
}

async function relatorioBarDetalhamentoGarcom(filtros){
  const [pedidos, nomesPorId] = await Promise.all([
    buscarPedidosBarDeGarcomPeriodo(filtros),
    resolverNomesFuncionariosBar(),
  ]);
  const itens = await buscarItensDetalhadosPorPedidoBar(pedidos.map(p => p.id));
  const porPedido = {};
  pedidos.forEach(p => { porPedido[p.id] = p; });
  let totalQtd = 0, totalValor = 0;
  const linhas = itens.map(it => {
    const p = porPedido[it.pedido_id];
    const valor = Number(it.quantidade) * Number(it.preco_unitario);
    totalQtd += Number(it.quantidade); totalValor += valor;
    return [
      p ? new Date(p.criado_em).toLocaleString('pt-BR') : '—',
      p && p.bar_mesas ? ('Mesa ' + p.bar_mesas.numero) : '—',
      escapeHtml(it.produtos ? it.produtos.nome : '—'),
      formatarQuantidade(it.quantidade),
      formatarReais(valor),
    ];
  });
  return {
    titulo: `Detalhamento do garçom — ${escapeHtml(nomeUsuarioBar(filtros.garcomId, nomesPorId))}`,
    colunas: ['Data/Hora', 'Mesa', 'Item', 'Quantidade', 'Valor'],
    linhas,
    totalizadores: ['', '', 'Total', formatarQuantidade(totalQtd), formatarReais(totalValor)],
  };
}

async function relatorioBarComparativoGarcons(filtros){
  const pedidos = await buscarPedidosBarPeriodo(filtros);
  const [itens, nomesPorId] = await Promise.all([
    buscarItensPorPedidoBar(pedidos.map(p => p.id)),
    resolverNomesFuncionariosBar(),
  ]);
  const porPedido = {};
  itens.forEach(it => {
    porPedido[it.pedido_id] = porPedido[it.pedido_id] || { qtd: 0, valor: 0 };
    porPedido[it.pedido_id].qtd += Number(it.quantidade);
    porPedido[it.pedido_id].valor += Number(it.quantidade) * Number(it.preco_unitario);
  });
  const porGarcom = {};
  let totalGeralValor = 0;
  pedidos.forEach(p => {
    const chave = p.criado_por || 'sem-usuario';
    const agr = porPedido[p.id] || { qtd: 0, valor: 0 };
    porGarcom[chave] = porGarcom[chave] || { pedidos: 0, itens: 0, valor: 0 };
    porGarcom[chave].pedidos += 1;
    porGarcom[chave].itens += agr.qtd;
    porGarcom[chave].valor += agr.valor;
    totalGeralValor += agr.valor;
  });
  const linhas = Object.entries(porGarcom).sort((a, b) => b[1].valor - a[1].valor);
  let totalPedidos = 0, totalItens = 0;
  const linhasFmt = linhas.map(([id, d]) => {
    totalPedidos += d.pedidos; totalItens += d.itens;
    const percentual = totalGeralValor > 0 ? (d.valor / totalGeralValor) * 100 : 0;
    return [
      escapeHtml(id === 'sem-usuario' ? 'Não identificado' : nomeUsuarioBar(id, nomesPorId)),
      formatarQuantidade(d.pedidos),
      formatarQuantidade(d.itens),
      formatarReais(d.valor),
      percentual.toFixed(1).replace('.', ',') + '%',
    ];
  });
  return {
    titulo: 'Comparativo de garçons',
    colunas: ['Garçom', 'Pedidos', 'Itens', 'Valor movimentado', '% do total'],
    linhas: linhasFmt,
    totalizadores: ['Total', formatarQuantidade(totalPedidos), formatarQuantidade(totalItens), formatarReais(totalGeralValor), '100,0%'],
  };
}


// Atualização das Mesas: 60 s, com uma fila única para grade e modal.
// As mutações mantêm suas RPCs/argumentos e solicitam atualização imediata.
const BAR_MESAS_INTERVALO_MS = 60000;
const barAtualizacaoMesas = { promessa: null, pendente: null, contexto: null, mesas: [], resumos: new Map(), antigas: new Set(), falhaLista: false };
function barEstadoMesas(){
  if(barAtualizacaoMesas.contexto !== acesso){
    barAtualizacaoMesas.contexto = acesso;
    barAtualizacaoMesas.mesas = [];
    barAtualizacaoMesas.resumos.clear();
    barAtualizacaoMesas.antigas.clear();
    barAtualizacaoMesas.falhaLista = false;
  }
  return barAtualizacaoMesas;
}
function barMesasVisiveis(){
  return !document.hidden && !$('view-bar').classList.contains('hidden') && barSubViewAtual === 'mesas' && !$('bar-sub-mesas').classList.contains('hidden');
}
function barModalMesaEmEdicao(){
  const modal = $('modal-bar-mesa');
  return !!modal && !modal.classList.contains('hidden') && (barMesaCarrinho.length > 0 || barMesaAjustesTocados || barMesaRecebendo || barCancelandoMesa || $('btn-bar-mesa-lancar').disabled ||
    (modal.contains(document.activeElement) && document.activeElement?.matches('input, textarea, select, [contenteditable="true"]')));
}
function barMostrarAvisoAtualizacao(id, mostrar){
  const el = $(id);
  el.classList.toggle('hidden', !mostrar);
  if(!mostrar){ el.replaceChildren(); return; }
  el.innerHTML = '<span>Valor desatualizado. </span><button type="button" class="btn-secondary" data-bar-atualizar-mesas>Atualizar</button>';
  el.querySelector('button').onclick = async () => {
    const btn = el.querySelector('button'); btn.disabled = true;
    try{ await barSolicitarAtualizacao({ grade: true, modal: !$('modal-bar-mesa').classList.contains('hidden'), silencioso: true }); }
    finally{ if(btn.isConnected) btn.disabled = false; }
  };
}
function barResumoSaldoValido(resp){
  const saldo = resp?.data?.[0]?.subtotal_aberto;
  return !resp?.error && saldo !== null && saldo !== undefined && saldo !== '' && Number.isFinite(Number(saldo));
}
function barMarcarSaldoModalDesatualizado(){
  const estado = barEstadoMesas();
  const conhecido = barComandaAtualId ? estado.resumos.get(barComandaAtualId) : null;
  if(conhecido){ barMesaResumoAtual = { ...conhecido }; renderResumoFinanceiroMesa(); }
  else if(barComandaAtualId){
    barMesaResumoAtual = null;
    ['bar-mesa-total-consumido','bar-mesa-total-pago','bar-mesa-total-aberto'].forEach(id => $(id).textContent = 'Saldo indisponível');
  }
  barMostrarAvisoAtualizacao('bar-mesa-atualizacao', !!barComandaAtualId);
}
function barRenderMesasAtualizacao(){
  const e = barEstadoMesas(), grid = $('bar-mesas-grid');
  $('bar-mesas-vazio').classList.toggle('hidden', e.mesas.length > 0 || e.falhaLista);
  barMostrarAvisoAtualizacao('bar-mesas-atualizacao', e.falhaLista || e.antigas.size > 0);
  const html = e.mesas.map(m => {
    const r = m.comanda_atual_id ? e.resumos.get(m.comanda_atual_id) : null;
    const antigo = e.falhaLista || e.antigas.has(m.id);
    const texto = m.status === 'ocupada' ? (r ? `EM ABERTO — ${formatarReais(Number(r.subtotal_aberto))}` : 'Saldo indisponível') : 'LIVRE';
    return `<div class="bar-mesa-card ${escapeHtml(m.status)}" data-mesa-id="${escapeHtml(m.id)}"><div class="bar-mesa-numero">Mesa ${escapeHtml(m.numero)}</div><div class="bar-mesa-saldo">${texto}</div>${antigo ? '<div class="modal-section-hint" role="status">Valor desatualizado</div>' : ''}</div>`;
  }).join('');
  if(grid.innerHTML === html) return;
  grid.innerHTML = html;
  grid.querySelectorAll('.bar-mesa-card').forEach(card => {
    card.addEventListener('click', () => aoClicarMesaBar(barEstadoMesas().mesas.find(m => m.id === card.dataset.mesaId)));
  });
}
function barSinalizarMudancaMesa(payload, mesa){
  const e = barEstadoMesas(), atual = payload?.new || {}, anterior = payload?.old || {};
  const mesaId = mesa ? (atual.id || anterior.id) : null;
  const comandaId = mesa ? null : (atual.comanda_id || anterior.comanda_id);
  for(const m of e.mesas) if((mesaId && m.id === mesaId) || (comandaId && m.comanda_atual_id === comandaId)) e.antigas.add(m.id);
  if(e.antigas.size && barMesasVisiveis()) barRenderMesasAtualizacao();
  if((mesaId && barMesaAtual?.id === mesaId) || (comandaId && barComandaAtualId === comandaId)) barMostrarAvisoAtualizacao('bar-mesa-atualizacao', true);
}
function barSolicitarAtualizacao({grade = false, modal = false, silencioso = true, automatica = false, forcarModal = false} = {}){
  if(automatica && (!barMesasVisiveis() || barAtualizacaoMesas.promessa)) return barAtualizacaoMesas.promessa || Promise.resolve();
  const p = barAtualizacaoMesas.pendente || { grade: false, modal: false, silencioso: true, forcarModal: false };
  p.grade ||= grade; p.modal ||= modal; p.silencioso &&= silencioso; p.forcarModal ||= forcarModal;
  barAtualizacaoMesas.pendente = p;
  if(barAtualizacaoMesas.promessa) return barAtualizacaoMesas.promessa;
  // Um microtask permite unir chamadas simultâneas antes de iniciar qualquer leitura.
  barAtualizacaoMesas.promessa = Promise.resolve().then(async () => {
    while(barAtualizacaoMesas.pendente){
      const lote = barAtualizacaoMesas.pendente; barAtualizacaoMesas.pendente = null;
      const contexto = acesso;
      if(lote.grade){
        try{ await barConsultarGradeMesas(lote.silencioso); }
        catch(e){
          if(contexto === acesso){ const estado = barEstadoMesas(); estado.falhaLista = true; barRenderMesasAtualizacao(); }
          console.warn('Atualização da grade do Bar:', e);
        }
      }
      if(lote.modal && (lote.forcarModal || !barModalMesaEmEdicao())){
        try{
          if(lote.grade && !barEstadoMesas().falhaLista){
            const mesa = barEstadoMesas().mesas.find(m => m.id === barMesaAtual?.id);
            if(mesa){ barMesaAtual = { ...mesa }; barComandaAtualId = mesa.comanda_atual_id || null; }
          }
          await barConsultarSaldoEItensMesa();
        }
        catch(e){ if(contexto === acesso) barMarcarSaldoModalDesatualizado(); console.warn('Atualização da mesa do Bar:', e); }
      }

    }
  }).finally(() => {
    barAtualizacaoMesas.promessa = null;
    if(barAtualizacaoMesas.pendente) return barSolicitarAtualizacao();
  });
  return barAtualizacaoMesas.promessa;
}
setInterval(() => {
  if(!barMesasVisiveis()) return;
  // Mesmo com um rascunho em edição, a grade atualiza; o formulário é preservado.
  barSolicitarAtualizacao({ grade: true, modal: !$('modal-bar-mesa').classList.contains('hidden'), automatica: true });
}, BAR_MESAS_INTERVALO_MS);
function carregarBarMesas(silencioso = false){
  return barSolicitarAtualizacao({ grade: true, silencioso });
}
async function barConsultarGradeMesas(silencioso){
  const contexto = acesso, estado = barEstadoMesas();
  if(!silencioso) $('bar-mesas-msg').innerHTML = '';
  $('btn-bar-estornar-busca').classList.toggle('hidden', !podeAcessarBar('bar_estornar_pagamento'));
  const { data: mesas, error } = await barLer(supabase.from('bar_mesas').select('*').order('numero'));
  if(contexto !== acesso) return;
  if(error || !Array.isArray(mesas)){
    estado.falhaLista = true; barRenderMesasAtualizacao(); return;
  }
  estado.mesas = mesas.filter(m => m.status !== 'fechada');
  estado.falhaLista = false;
  estado.antigas.clear();
  const ids = [...new Set(estado.mesas.map(m => m.comanda_atual_id).filter(Boolean))];
  const presentes = new Set(ids);
  for(const id of estado.resumos.keys()) if(!presentes.has(id)) estado.resumos.delete(id);
  // Um RPC por lote substitui uma chamada HTTP por comanda ocupada.
  for(let inicio=0;inicio<ids.length;inicio+=200){
    const lote=ids.slice(inicio,inicio+200);
    let resp;try{resp=await barLer(supabase.rpc('bar_comandas_resumos',{p_comanda_ids:lote}))}catch{resp=null}
    if(contexto !== acesso) return;
    const resumos=new Map(!resp?.error&&Array.isArray(resp?.data)?resp.data.map(r=>[r.comanda_id,r]):[]);
    for(const id of lote){
      const resumo=resumos.get(id);
      if(resumo&&barResumoSaldoValido({data:[resumo]}))estado.resumos.set(id,{...resumo});
      else for(const m of estado.mesas)if(m.comanda_atual_id===id)estado.antigas.add(m.id);
    }
  }
  if(contexto !== acesso) return;
  for(const m of estado.mesas) if(m.status === 'ocupada' && !estado.resumos.has(m.comanda_atual_id)) estado.antigas.add(m.id);
  barRenderMesasAtualizacao();
}

function aoClicarMesaBar(mesa){
  if(!mesa || mesa.status === 'fechada') return;
  abrirModalMesa(mesa);
}

// Transferência: só muda a mesa da comanda no banco; NÃO relança pedidos, estoque nem imprime.
let barTransferindoMesa = false;
function atualizarBotaoTransferirMesa(){
  const btn = $('btn-bar-mesa-transferir');
  if(!btn) return;
  btn.classList.toggle('hidden', !(barMesaAtual && barMesaAtual.status === 'ocupada' &&
    barComandaAtualId && (podeAcessarBar('bar_mesas') || podeAcessarBar('bar_caixa'))));
}
$('btn-bar-mesa-transferir').addEventListener('click', async () => {
  if(barTransferindoMesa || !barMesaAtual || !barComandaAtualId) return;
  if(barMesaCarrinho.length){
    $('bar-mesa-msg').innerHTML = '<div class="msg error">Lance ou remova os produtos ainda no carrinho antes de transferir.</div>';
    return;
  }
  const origem = barMesaAtual.numero;
  const operacao = prompt('O QUE DESEJA FAZER COM A MESA '+origem+'?\n\n1 = TRANSFERIR para uma mesa LIVRE\n2 = JUNTAR outra mesa OCUPADA na Mesa '+origem+'\n\nDigite 1 ou 2:', '2');
  if(operacao === null) return;
  if(!['1','2'].includes(operacao.trim())){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Escolha 1 para transferir ou 2 para juntar.</div>'; return; }
  const juntar = operacao.trim() === '2';
  const resposta = prompt(juntar ? `Qual mesa OCUPADA deseja juntar na Mesa ${origem}? A outra mesa ficará livre.` : `Transferir a Mesa ${origem} para qual número de mesa LIVRE?`);
  if(resposta === null) return;
  const destino = Number(resposta.trim());
  if(!Number.isSafeInteger(destino) || destino <= 0 || destino === origem){
    $('bar-mesa-msg').innerHTML = '<div class="msg error">Informe o número de outra mesa válida.</div>';
    return;
  }
  if(!confirm(juntar ? `JUNTAR Mesa ${destino} na Mesa ${origem}? A Mesa ${origem} receberá os itens e pagamentos; a Mesa ${destino} ficará LIVRE.` : `Transferir TODOS os pedidos e pagamentos da Mesa ${origem} para a Mesa ${destino}? A mesa antiga ficará livre.`)) return;
  const btn = $('btn-bar-mesa-transferir');
  barTransferindoMesa = true; btn.disabled = true;
  try {
    let mesaOrigemId = barMesaAtual.id;
    let numeroDestino = destino;
    const { data: mesaSelecionada, error: erroBusca } = await supabase.from('bar_mesas')
      .select('id,status,comanda_atual_id').eq('numero', destino).single();
    if(erroBusca) throw erroBusca;
    if(!mesaSelecionada) throw new Error('Mesa informada não encontrada.');
    if(juntar){
      if(mesaSelecionada.status !== 'ocupada' || !mesaSelecionada.comanda_atual_id)
        throw new Error('Para JUNTAR, a outra mesa precisa estar OCUPADA com uma comanda aberta.');
      mesaOrigemId = mesaSelecionada.id;
      numeroDestino = origem;
    } else if(mesaSelecionada.status !== 'livre' || mesaSelecionada.comanda_atual_id){
      throw new Error('A Mesa '+destino+' está ocupada. Para unir duas mesas ocupadas, escolha a opção 2 — JUNTAR, e não 1 — TRANSFERIR.');
    }
    const { data, error } = await supabase.rpc(juntar ? 'bar_mesas_juntar' : 'bar_mesa_transferir', {
      p_mesa_origem_id: mesaOrigemId, p_mesa_destino_numero: numeroDestino
    });
    if(error) throw error;
    if(!data || data.sucesso !== true) throw new Error('Transferência não confirmada pelo servidor.');
    $('modal-bar-mesa').classList.add('hidden');
    barMesaAtual = null; barComandaAtualId = null;
    await carregarBarMesas();
    $('bar-mesas-msg').innerHTML = juntar ? `<div class="msg success">Mesa ${destino} juntada à Mesa ${origem}. A Mesa ${destino} está livre; produtos e pagamentos incorporados com histórico.</div>` : `<div class="msg success">Mesa ${origem} transferida para Mesa ${destino}. Nenhum pedido foi reimpresso.</div>`;
  } catch(e) {
    $('bar-mesa-msg').innerHTML = `<div class="msg error">${juntar ? 'Junção' : 'Transferência'} não realizada: ${escapeHtml(e.message || String(e))}</div>`;
  } finally { barTransferindoMesa = false; btn.disabled = false; }
});

// ---------- Modal único da mesa (pedido + pagamento) ----------
// Requisito central da Migration 018: clicar numa mesa LIVRE nunca pergunta quantidade de
// pessoas — o modal abre normalmente (sem comanda ainda) e a mesa só passa a existir de verdade
// (bar_mesa_abrir_interna, dentro de bar_pedido_lancar) quando o primeiro pedido é lançado.
async function abrirModalMesa(mesa){
  barMesaAtual = mesa;
  barReaberturaAtual = null;
  barReaberturaPainel();
  barComandaAtualId = mesa.comanda_atual_id || null;
  barMesaResumoAtual = null;
  barMarcarSaldoModalDesatualizado();
  barMesaItemSelecionado = null;
  barMesaCarrinho = [];
  barMesaQtdItensValidos = 0;
  barMesaQtdPagamentos = 0;
  atualizarBotaoCancelarMesa();
  atualizarBotaoRelatorioMesa();
  atualizarBotaoTransferirMesa();
  $('bar-nota-prazo-painel').classList.add('hidden');
  $('bar-mesa-msg').innerHTML = '';
  $('bar-mesa-titulo').textContent = `Mesa ${mesa.numero}`;
  $('bar-mesa-busca-produto').value = '';
  $('bar-mesa-busca-resultados').innerHTML = '';
  $('bar-mesa-busca-resultados').classList.add('hidden');
  $('bar-mesa-item-selecionado').classList.add('hidden');
  $('bar-mesa-item-obs').value = '';
  $('bar-mesa-item-qtd').value = 1;
  $('bar-mesa-escolhas').innerHTML = '';
  renderCarrinhoMesa();
  $('bar-mesa-pagamento-valor').value = '';
  $('bar-mesa-pagamento-dica').textContent = '';
  cxBarAvisoMesaAtualizar();            // Controle de caixa: aviso imediato com o último estado conhecido...
  cxBarChipAtualizar();                 // ...e reconfere no banco (outro terminal pode ter aberto/fechado)
  $('bar-mesa-pagamento-total-linha').innerHTML = '';
  $('bar-mesa-desconto').value = 0;
  $('bar-mesa-acrescimo').value = 0;
  $('bar-mesa-taxa').value = 0;
  barMesaAjustesTocados = false;
  $('bar-mesa-avancado').classList.add('hidden');
  $('btn-bar-mesa-avancado-toggle').textContent = 'Ajustes da conta — desconto, acréscimo, taxa de serviço ▾';
  setBarMesaFormaCardsDisabled(false);

  $('bar-mesa-adicionar-secao').classList.toggle('hidden', !podeAcessarBar('bar_pedidos'));
  const podeReceber = podeAcessarBar('bar_caixa');
  ['bar-mesa-pagamento-valor', 'bar-mesa-forma-cards', 'btn-bar-mesa-avancado-toggle']
    .forEach(id => $(id).classList.toggle('hidden', !podeReceber));

  $('modal-bar-mesa').classList.remove('hidden');
  if(barComandaAtualId){
    $('bar-mesa-historico-wrap').classList.remove('hidden');
    $('bar-mesa-historico-body').innerHTML = '<tr><td colspan="5">Carregando pagamentos da mesa...</td></tr>';
  }
  try{barRestaurarEnvio(mesa);await barRecuperarEnvioPendente(mesa)}catch(e){if(barMesaAtual?.id===mesa.id)$('bar-mesa-msg').textContent='Não foi possível recuperar o envio salvo: '+e.message}
  if(barMesaAtual?.id!==mesa.id)return;
  await Promise.all([carregarCardapioBar(), atualizarSaldoEItensMesa()]);
  if(barMesaAtual?.id!==mesa.id)return;
  mpRecoveryNotice('bar',mesa.id,$('bar-mesa-msg'));
}

// Recarrega saldo (bar_comanda_resumo_financeiro — sempre recalculado no banco a partir dos itens
// reais e dos pagamentos reais, nunca de um valor digitado), itens da comanda e histórico de
// pagamentos. Chamada depois de toda ação (lançar pedido, cancelar item, receber pagamento,
// estornar), pelo ciclo de 60 s e pelo botão Atualizar.
function atualizarSaldoEItensMesa(){
  return barSolicitarAtualizacao({ modal: true, forcarModal: true });
}
async function barConsultarSaldoEItensMesa(){
  const contexto = acesso, comandaConsultada = barComandaAtualId, mesaConsultada = barMesaAtual?.id;
  const aindaAtual = () => contexto === acesso && comandaConsultada === barComandaAtualId && mesaConsultada === barMesaAtual?.id;

  if(!comandaConsultada){
    barMostrarAvisoAtualizacao('bar-mesa-atualizacao', false);
    barReaberturaAtual=null;barReaberturaPainel();
    barMesaResumoAtual = { subtotal_aberto: 0, total_pago: 0, total_consumido: 0, itens_em_aberto: 0, desconto: 0, acrescimo: 0, taxa_servico: 0 };
    renderResumoFinanceiroMesa();
    renderItensComandaMesa([]);
    $('bar-mesa-historico-wrap').classList.add('hidden');
    barMesaQtdItensValidos = 0;
    barMesaQtdPagamentos = 0;
    atualizarBotaoCancelarMesa();
    atualizarBotaoRelatorioMesa();
    return;
  }
  // Fase 4: pedido_id + bar_pedidos(criado_por) entram só para resolver "Lançado por X" — a
  // consulta em si (comanda_id, campos do item) é a mesma de sempre. bar_pedidos_itens não tem
  // (e não precisa de) coluna própria de autoria: cada lançamento já grava UM bar_pedidos com
  // criado_por=auth.uid(), e todos os itens daquele lançamento apontam para o mesmo pedido_id —
  // é o que já faz dois garçons na mesma mesa ficarem naturalmente separados.
  const leituras = await Promise.allSettled([
    barLer(supabase.rpc('bar_comanda_resumo_financeiro', { p_comanda_id: comandaConsultada })),
    barBuscarTodos(() => supabase
      .from('bar_pedidos_itens')
      .select('id, pedido_id, quantidade, preco_unitario, destino_operacional, estornado, pagamento_id, criado_em, produtos ( nome ), bar_pedidos_itens_escolhas ( grupo_nome, produto_nome, destino_operacional ), bar_pedidos ( criado_por, criado_em )')
      .eq('comanda_id', comandaConsultada)
      .order('criado_em')),
    resolverNomesFuncionariosBar(),
    barLer(supabase.rpc('bar_mesa_juncoes_listar', { p_comanda_id: comandaConsultada })),
  ]);
  if(!aindaAtual()) return;
  const rejeitada = leituras.find(r => r.status === 'rejected');
  if(rejeitada) throw rejeitada.reason;
  const [resumoResp, itensResp, nomesPorId, juncoesResp] = leituras.map(r => r.value);
  if(resumoResp.error || itensResp.error || !barResumoSaldoValido(resumoResp)){
    barMarcarSaldoModalDesatualizado();
    $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(resumoResp.error || itensResp.error || { message: 'Saldo indisponível. Tente atualizar.' }))}</div>`;
    await carregarHistoricoPagamentosMesa();
    return;
  }
  barMesaResumoAtual = resumoResp.data[0];
  barEstadoMesas().resumos.set(comandaConsultada, { ...resumoResp.data[0] });
  barEstadoMesas().antigas.delete(mesaConsultada);
  barRenderMesasAtualizacao();
  barMostrarAvisoAtualizacao('bar-mesa-atualizacao', false);
  renderResumoFinanceiroMesa();
  if(juncoesResp.error){ $('bar-mesa-msg').innerHTML = `<div class="msg error">Não foi possível carregar a origem das mesas juntadas: ${escapeHtml(mensagemBancoAcesso(juncoesResp.error))}</div>`; }
  barMesaJuncoes = !juncoesResp.error && Array.isArray(juncoesResp.data) ? juncoesResp.data : [];
  try{await barReaberturaConsultar();barReaberturaPainel();}catch(e){if(aindaAtual()){$('bar-mesa-msg').textContent=barHistoricoErro(e);barMarcarSaldoModalDesatualizado();}return;}
  if(!aindaAtual()) return;
  renderItensComandaMesa(itensResp.data || [], nomesPorId);
  barMesaQtdItensValidos = (itensResp.data || []).filter(it => !it.estornado).length;
  // A conta usa os itens já carregados; sua impressão não depende do histórico de pagamentos.
  atualizarBotaoRelatorioMesa();
  await carregarHistoricoPagamentosMesa();
  if(!aindaAtual()) return;
  atualizarBotaoCancelarMesa();
  atualizarBotaoTransferirMesa();
}

// "TOTAL CONSUMIDO / JÁ PAGO / FALTA PAGAR" — os 3 números do requisito, sempre recalculados no
// banco (private.bar_comanda_saldo_calcular, via bar_comanda_resumo_financeiro). Também pré-
// preenche "Valor a receber agora" com o saldo em aberto (o operador só troca se quiser receber
// menos), os campos de "Ajustes da conta" com o que já estiver salvo na comanda — mas só até o
// operador mexer neles (barMesaAjustesTocados), para nunca sobrescrever o que ele está digitando —
// e o selo de status no cabeçalho (Fase 2: "mini PDV" da mesa).
function renderResumoFinanceiroMesa(){
  const r = barMesaResumoAtual || { subtotal_aberto: 0, total_pago: 0, total_consumido: 0, desconto: 0, acrescimo: 0, taxa_servico: 0 };
  $('bar-mesa-total-consumido').textContent = formatarReais(r.total_consumido);
  $('bar-mesa-total-pago').textContent = formatarReais(r.total_pago);
  $('bar-mesa-total-aberto').textContent = formatarReais(r.subtotal_aberto);

  const saldo = Number(r.subtotal_aberto) || 0;
  const inputValor = $('bar-mesa-pagamento-valor');
  if(document.activeElement !== inputValor){
    inputValor.value = saldo > 0 ? saldo.toFixed(2) : '';
  }
  $('bar-mesa-pagamento-dica').textContent = saldo > 0 ? `Saldo em aberto: ${formatarReais(saldo)}` : 'Esta comanda não tem saldo em aberto.';
  cxBarAvisoMesaAtualizar();

  const badge = $('bar-mesa-status-badge');
  badge.textContent = barComandaAtualId ? 'Em aberto' : 'Sem pedidos ainda';

  if(!barMesaAjustesTocados){
    $('bar-mesa-desconto').value = Number(r.desconto) || 0;
    $('bar-mesa-acrescimo').value = Number(r.acrescimo) || 0;
    $('bar-mesa-taxa').value = Number(r.taxa_servico) || 0;
  }
}

// Traz o cardápio ativo (bar_produtos), com os grupos de escolha do modelo novo
// (bar_produto_grupos/bar_produto_grupo_opcoes) já aninhados, para a busca de produtos da mesa —
// dá para montar os campos de escolha (ex.: "Qual espeto?") sem nenhuma chamada extra quando o
// operador troca o item escolhido. É a MESMA consulta de antes (só sem popular um <select>): a
// busca de "Adicionar produto" agora filtra esta mesma lista, já carregada, no navegador.
async function carregarCardapioBar(){
  const { data, error } = await barBuscarTodos(() => supabase
    .from('bar_produtos')
    .select(`id, tipo, destino_operacional, produtos ( nome, preco_venda, referencia${recursos.produtoAtivo ? ', ativo' : ''} ),
             bar_produto_grupos ( id, nome, quantidade_escolhas, ordem,
               bar_produto_grupo_opcoes ( produto_id, ordem, produtos ( nome${recursos.produtoAtivo ? ', ativo' : ''} ) ) )`)
    .eq('ativo_cardapio', true)
    .order('id'));
  if(error){
    $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  // Produto inativo (Migration 046) nunca é oferecido: nem o item do cardápio, nem como escolha de grupo.
  (data || []).forEach(bp => (bp.bar_produto_grupos || []).forEach(g => {
    g.bar_produto_grupo_opcoes = (g.bar_produto_grupo_opcoes || []).filter(o => !(o.produtos && o.produtos.ativo === false));
  }));
  barCardapioCache = (data || []).filter(bp => !(bp.produtos && bp.produtos.ativo === false)).slice().sort((a, b) => (a.produtos ? a.produtos.nome : '').localeCompare(b.produtos ? b.produtos.nome : ''));
}

// ---------- Busca de produto na mesa (Fase 2 — "mini PDV") ----------
// Cardápio do Bar é uma lista compacta (já carregada inteira em barCardapioCache, ver acima), então
// a busca aqui é só um filtro em memória por nome — sem round-trip ao banco a cada tecla. Mesmo
// comportamento de "digitar para filtrar" já usado no restante do sistema, sem o código de barras
// do PDV (o Bar nunca lê código de barras).
function renderResultadosBuscaItemMesa(lista){
  const cont = $('bar-mesa-busca-resultados');
  if(lista.length === 0){
    cont.innerHTML = '';
    cont.classList.add('hidden');
    return;
  }
  cont.innerHTML = lista.map(bp => `
    <div class="search-result-item" data-bar-produto-id="${bp.id}">
      <span>${escapeHtml(bp.produtos ? bp.produtos.nome : '—')}</span>
      <span class="sr-preco">${formatarReais(bp.produtos ? bp.produtos.preco_venda : 0)}</span>
    </div>
  `).join('');
  // mousedown (não click) para selecionar ANTES do blur do campo de busca fechar a lista.
  cont.querySelectorAll('[data-bar-produto-id]').forEach(el => {
    el.addEventListener('mousedown', (e) => {
      e.preventDefault();
      const bp = barCardapioCache.find(x => x.id === el.dataset.barProdutoId);
      if(bp) selecionarItemCardapioMesa(bp);
    });
  });
  cont.classList.remove('hidden');
}

function filtrarCardapioBusca(termo){
  const t = termo.trim().toLowerCase();
  const lista = t === ''
    ? barCardapioCache
    : barCardapioCache.filter(bp => (bp.produtos ? bp.produtos.nome : '').toLowerCase().includes(t) || (bp.produtos?.referencia || '').includes(t));
  renderResultadosBuscaItemMesa(lista.slice(0, 30));
}

$('bar-mesa-busca-produto').addEventListener('input', (e) => filtrarCardapioBusca(e.target.value));
$('bar-mesa-busca-produto').addEventListener('focus', (e) => filtrarCardapioBusca(e.target.value));
$('bar-mesa-busca-produto').addEventListener('blur', () => {
  setTimeout(() => $('bar-mesa-busca-resultados').classList.add('hidden'), 150);
});
$('bar-mesa-busca-produto').addEventListener('keydown', (e) => {
  if(e.key === 'Escape'){
    $('bar-mesa-busca-resultados').classList.add('hidden');
  } else if(e.key === 'Enter'){
    e.preventDefault();
    const termo = e.target.value.trim().toLowerCase();
    if(!termo) return;
    const encontrados = barCardapioCache.filter(bp => (bp.produtos ? bp.produtos.nome : '').toLowerCase().includes(termo) || (bp.produtos?.referencia || '').includes(termo));
    if(encontrados.length === 1) selecionarItemCardapioMesa(encontrados[0]);
  }
});

function selecionarItemCardapioMesa(bp){
  barMesaItemSelecionado = bp;
  $('bar-mesa-busca-produto').value = '';
  $('bar-mesa-busca-resultados').innerHTML = '';
  $('bar-mesa-busca-resultados').classList.add('hidden');
  $('bar-mesa-item-selecionado-nome').textContent = `${bp.produtos ? bp.produtos.nome : '—'} (${formatarReais(bp.produtos ? bp.produtos.preco_venda : 0)})`;
  $('bar-mesa-item-qtd').value = 1;
  $('bar-mesa-item-obs').value = '';
  renderEscolhasMesa();
  $('bar-mesa-item-selecionado').classList.remove('hidden');
  $('bar-mesa-item-qtd').focus();
}

// Mostra um seletor por escolha exigida (ex.: "Escolha o espeto") quando o item selecionado é um
// composto do modelo novo de grupos. Item simples, ou composto do modelo antigo (sem grupos
// cadastrados — bar_produtos_componentes, Migration 016, continua funcionando por trás sem exigir
// nenhuma escolha aqui), não mostra nada nesta área — igual a antes.
function renderEscolhasMesa(){
  const wrap = $('bar-mesa-escolhas');
  const bp = barMesaItemSelecionado;
  const grupos = (bp && bp.bar_produto_grupos ? bp.bar_produto_grupos.slice() : []).sort((a, b) => (a.ordem || 0) - (b.ordem || 0));
  if(!bp || bp.tipo !== 'composto' || grupos.length === 0){
    wrap.innerHTML = '';
    return;
  }
  wrap.innerHTML = grupos.map(g => {
    const opcoes = (g.bar_produto_grupo_opcoes || []).slice().sort((a, b) => (a.ordem || 0) - (b.ordem || 0));
    const campos = Array.from({ length: g.quantidade_escolhas || 1 }).map((_, i) => `
      <div class="field">
        <label>${escapeHtml(g.nome)}${(g.quantidade_escolhas || 1) > 1 ? ` (escolha ${i + 1} de ${g.quantidade_escolhas})` : ''}</label>
        <select data-escolha-grupo="${g.id}">
          ${opcoes.map(o => `<option value="${o.produto_id}">${escapeHtml(o.produtos ? o.produtos.nome : '—')}</option>`).join('')}
        </select>
      </div>`).join('');
    return `<div class="field-row">${campos}</div>`;
  }).join('');
}

// ---------- "Novo pedido" (carrinho local, Fase 2) ----------
// Junta vários itens no navegador antes de enviar — igual ao cupom do PDV. O envio em si continua
// sendo UMA única chamada a bar_pedido_lancar com todos os itens (a RPC já aceita um array de itens
// desde a Migration 017/bar_pedido_enviar — só não era usada assim pelo frontend); nenhuma lógica
// de estoque nova, nenhuma baixa acontece aqui, só ao clicar em "Lançar pedido".
$('btn-bar-mesa-add-carrinho').addEventListener('click', () => {
  if(!barPodeEditarCarrinho())return;
  const bp = barMesaItemSelecionado;
  if(!bp) return;
  const qtd = parseFloat($('bar-mesa-item-qtd').value);
  if(!qtd || qtd <= 0){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Informe uma quantidade válida.</div>'; return; }

  const grupos = bp.bar_produto_grupos || [];
  let escolhas = null;
  if(bp.tipo === 'composto' && grupos.length > 0){
    escolhas = [];
    const selects = $('bar-mesa-escolhas').querySelectorAll('[data-escolha-grupo]');
    for(const s of selects){
      if(!s.value){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Responda todas as escolhas deste item antes de adicionar.</div>'; return; }
      escolhas.push({ grupo_id: s.dataset.escolhaGrupo, produto_id: s.value });
    }
  }
  const observacao = $('bar-mesa-item-obs').value.trim() || null;
  barMesaCarrinho.push({
    barProdutoId: bp.id,
    nome: bp.produtos ? bp.produtos.nome : '—',
    quantidade: qtd,
    precoUnitario: bp.produtos ? Number(bp.produtos.preco_venda) : 0,
    observacao,
    escolhas,
  });
  $('bar-mesa-msg').innerHTML = '';
  barMesaItemSelecionado = null;
  $('bar-mesa-item-selecionado').classList.add('hidden');
  $('bar-mesa-escolhas').innerHTML = '';
  renderCarrinhoMesa();
  // Após adicionar, mostrar o novo pedido sem reabrir a lista de produtos.
  $('bar-mesa-busca-resultados').classList.add('hidden');
  $('bar-mesa-busca-produto').blur();
  $('bar-mesa-carrinho-wrap').scrollIntoView({block:'nearest', behavior:'smooth'});
});

function renderCarrinhoMesa(){
  const cont = $('bar-mesa-carrinho');
  const wrap = $('bar-mesa-carrinho-wrap');
  wrap.classList.toggle('hidden', barMesaCarrinho.length === 0);
  cont.innerHTML = barMesaCarrinho.map((item, idx) => {
    const subtotal = item.quantidade * item.precoUnitario;
    const escolhasTexto = item.escolhas && item.escolhas.length
      ? `<div class="modal-section-hint" style="margin:2px 0 0;">${item.escolhas.length} escolha(s) selecionada(s)</div>`
      : '';
    const obsTexto = item.observacao ? `<div class="modal-section-hint" style="margin:2px 0 0;">${escapeHtml(item.observacao)}</div>` : '';
    return `
      <div class="bar-carrinho-item">
        <div>
          <strong>${formatarQuantidade(item.quantidade)}x</strong> ${escapeHtml(item.nome)}
          ${escolhasTexto}${obsTexto}
        </div>
        <div style="display:flex; align-items:center; gap:10px;">
          <span>${formatarReais(subtotal)}</span>
          <button type="button" class="link-btn" data-remover-carrinho="${idx}">Remover</button>
        </div>
      </div>`;
  }).join('');
  cont.querySelectorAll('[data-remover-carrinho]').forEach(btn => btn.addEventListener('click', () => {
    if(!barPodeEditarCarrinho())return;
    barMesaCarrinho.splice(Number(btn.dataset.removerCarrinho), 1);
    renderCarrinhoMesa();
  }));
}

// Cada tentativa é guardada antes do envio e recuperada com a mesma chave.
function barEnvioKey(mesa){
 if(!acesso?.userId||!mesa?.empresa_id||!mesa?.id)throw Error('Atualize a mesa antes de lançar.');
 return 'florest-bar-envio:'+acesso.userId+':'+mesa.empresa_id+':'+mesa.id;
}
function barEnvioPendente(mesa){const value=localStorage.getItem(barEnvioKey(mesa));return value?JSON.parse(value):null}
function barLimparEnvio(mesa,chave){const atual=barEnvioPendente(mesa);if(!chave||atual?.chave===chave)localStorage.removeItem(barEnvioKey(mesa))}
function barRestaurarEnvio(mesa){
 const pending=barEnvioPendente(mesa);if(!pending)return;
 barMesaCarrinho=pending.carrinho;renderCarrinhoMesa();
 $('btn-bar-mesa-lancar').disabled=false;
 $('btn-bar-mesa-lancar').textContent='Recuperar envio pendente';
 $('bar-mesa-msg').textContent='Pedido salvo neste aparelho. Conferindo a confirmação do envio...';
}
// A trava da recuperação pertence à mesa/tentativa, não ao botão compartilhado do modal.
const barRecuperacoesEmCurso=new Set();
// Recupera somente a tentativa salva, sem criar uma nova chave ao reabrir a mesa.
async function barRecuperarEnvioPendente(mesa){
 const pending=barEnvioPendente(mesa);if(!pending)return;
 const sessao=acesso,btn=$('btn-bar-mesa-lancar'),trava=barEnvioKey(mesa);
 if(barRecuperacoesEmCurso.has(trava))return;
 barRecuperacoesEmCurso.add(trava);
 btn.disabled=true;btn.textContent='Conferindo pedido...';
 $('bar-mesa-msg').textContent='Conferindo o envio anterior. Aguarde para não repetir o pedido.';
 try{
  const {data,error}=await barEnviarPedidoSeguro(mesa,pending.origem,pending.carrinho,null);
  if(sessao!==acesso||barMesaAtual?.id!==mesa.id)return;
  if(error){$('bar-mesa-msg').textContent=error.message||'Não foi possível confirmar. Toque em Recuperar envio pendente para tentar novamente.';return;}
  const resultado=data?.[0];
  if(!resultado?.pedido_id)return;
  // Só limpa o carrinho que corresponde à tentativa efetivamente confirmada.
  if(barEnvioPendente(mesa)?.chave!==resultado.chave_envio_bar)return;
  barLimparEnvio(mesa,resultado.chave_envio_bar);
  barMesaCarrinho=[];renderCarrinhoMesa();
  barComandaAtualId=resultado.comanda_id;
  await atualizarSaldoEItensMesa();
  if(sessao===acesso&&barMesaAtual?.id===mesa.id)$('bar-mesa-msg').textContent='Pedido confirmado. O consumo da mesa foi atualizado.';
 }finally{
  barRecuperacoesEmCurso.delete(trava);
  if(sessao===acesso&&barMesaAtual?.id===mesa.id){btn.disabled=false;btn.textContent=barEnvioPendente(mesa)?'Recuperar envio pendente':'Lançar pedido';}
 }
}
function barPodeEditarCarrinho(){
 try{if(barMesaAtual&&barEnvioPendente(barMesaAtual)){$('bar-mesa-msg').textContent='Recupere o envio pendente antes de alterar o carrinho.';return false}return true}catch(e){$('bar-mesa-msg').textContent=e.message;return false}
}
// Esperar menos no navegador não presume rollback: a mesma chave permanece guardada.
async function barAguardarEnvio(request){let timer;try{return await Promise.race([request,new Promise((_,reject)=>{timer=setTimeout(()=>reject(Error('Envio sem resposta confirmada. Use Recuperar envio pendente; não faça outro lançamento.')),20000)})])}finally{clearTimeout(timer)}}
async function barEnviarPedidoSeguro(mesa,itens,carrinho,comanda){
 let pending,key,recuperado;const sessao=acesso;
 try{
  key=barEnvioKey(mesa);
  const prepare=()=>{
   pending=barEnvioPendente(mesa);recuperado=!!pending;
   if(pending&&JSON.stringify(pending.origem)!==JSON.stringify(itens))throw Error('O envio pendente tem outro conteúdo. Reabra a mesa para recuperar o carrinho original.');
   if(!pending){pending={chave:crypto.randomUUID(),origem:itens,itens:itens.map((i,n)=>n===0?{...i,_comanda_esperada:comanda||null}:i),carrinho:JSON.parse(JSON.stringify(carrinho))};localStorage.setItem(key,JSON.stringify(pending))}
  };
  if(typeof navigator!=='undefined'&&navigator.locks)await navigator.locks.request(key,{ifAvailable:true},lock=>{
   if(!lock)throw Error('Outra aba está preparando este pedido. Aguarde e toque novamente em Recuperar envio pendente.');
   prepare();
  });else prepare();
  let result=pending.resultado;
  if(!result){
   const {data,error}=await barAguardarEnvio(supabase.rpc('bar_pedido_lancar',{p_mesa_id:mesa.id,p_itens:pending.itens,p_idempotencia:pending.chave}));
   if(error){
    // Estes códigos confirmam rollback; falhas de rede/autorização não descartam a tentativa.
    if(['P0001','22023','40001','23514','22P02'].includes(error.code))barLimparEnvio(mesa,pending.chave);
    return {error};
   }
   result=data?.[0];if(!result?.pedido_id||!result?.comanda_id)throw Error('Resposta não confirmada. Preserve este envio e recupere a mesma tentativa.');
   pending.resultado=result;if(barEnvioPendente(mesa)?.chave===pending.chave)localStorage.setItem(key,JSON.stringify(pending));
  }
  if(sessao!==acesso)throw Error('A sessão mudou. O envio foi preservado para o operador original.');
  return {data:[{...result,recuperado_bar:recuperado,chave_envio_bar:pending.chave}],error:null};
 }catch(error){return {error}}
}

$('btn-bar-mesa-lancar').addEventListener('click', async () => {
  if(barMesaCarrinho.length === 0){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Adicione ao menos um item ao pedido antes de lançar.</div>'; return; }
  const btn = $('btn-bar-mesa-lancar');if(btn.disabled)return;
  if(barEnvioPendente(barMesaAtual)){await barRecuperarEnvioPendente({...barMesaAtual});return;}
  const sessao=acesso,mesaEnvio={...barMesaAtual};
  try{
  btn.disabled = true; btn.textContent = 'Lançando...';

  // bar_pedido_lancar (Migration 018) abre a mesa sozinha (sem perguntar pessoas, pessoas=0) se
  // ela ainda estiver livre, e reaproveita a comanda já aberta caso contrário — nunca duplica
  // comanda (idempotente pela mesma chave de sempre, herdada de bar_pedido_enviar). Envia TODOS os
  // itens do carrinho de uma vez (bar_pedido_enviar já aceita até 200 itens por chamada) — a baixa
  // de estoque continua acontecendo só aqui, por item, exatamente como antes.
  const linhas=barMesaCarrinho.map(item=>({bar_produto_id:item.barProdutoId,quantidade:item.quantidade,observacao:item.observacao,escolhas:item.escolhas}));
  const {data,error}=await barEnviarPedidoSeguro(mesaEnvio,linhas,barMesaCarrinho,barComandaAtualId);
  if(sessao!==acesso||barMesaAtual?.id!==mesaEnvio.id)return;
  if(error){
    $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  const resultado = (data && data[0]) || null;
  if(resultado?.recuperado_bar){barMesaCarrinho=[];renderCarrinhoMesa();barLimparEnvio(mesaEnvio,resultado.chave_envio_bar);$('modal-bar-mesa').classList.add('hidden');await carregarBarMesas();$('bar-mesas-msg').textContent='Envio recuperado sem repetir pedido, estoque ou impressão. Abra a mesa para conferir a situação atual.';return;}
  if(resultado){
    barComandaAtualId = resultado.comanda_id;
    if(resultado.mesa_aberta_agora){
      const { data: mesaAtualizada } = await barLer(supabase.from('bar_mesas').select('*').eq('id', barMesaAtual.id).single());
      if(mesaAtualizada) barMesaAtual = mesaAtualizada;
    atualizarBotaoTransferirMesa();
    }
  }
  barMesaCarrinho = [];
  renderCarrinhoMesa();
  barLimparEnvio(mesaEnvio,resultado?.chave_envio_bar);
  $('bar-mesa-busca-resultados').classList.add('hidden');
  $('bar-mesa-msg').innerHTML = '<div class="msg success">Pedido lançado.</div>';
  await atualizarSaldoEItensMesa();
  if(barSubViewAtual === 'mesas') await carregarBarMesas();
  }catch(e){if(sessao===acesso)$('bar-mesa-msg').textContent=e.message||String(e)}
  finally{if(sessao===acesso){btn.disabled=false;btn.textContent='Lançar pedido';try{if(barEnvioPendente(mesaEnvio))btn.textContent='Recuperar envio pendente'}catch{}}}
});

let barMesaJuncoes = [];
function barOrigemDaJuncao(tipo, id){
  for(const j of barMesaJuncoes){
    const d = j.detalhes || {};
    if((d[tipo] || []).some(x => x.id === id)) return d.origem_numero;
  }
  return null;
}
function renderItensComandaMesa(itens, nomesPorId){
  const corpo = $('bar-mesa-itens-body');
  $('bar-mesa-itens-empty').classList.toggle('hidden', itens.length > 0);
  corpo.innerHTML = itens.map(it => {
    const subtotal = Number(it.quantidade) * Number(it.preco_unitario);
    const podeCancelar = !barReaberturaAtual?.ativa && !it.estornado && !it.pagamento_id && !!modulosComerciais.bar;
    // Requisito #6 (herdado): um composto do modelo novo não tem destino próprio
    // (destino_operacional='sem_destino' na linha comercial) — quem carrega o destino são as
    // escolhas gravadas em bar_pedidos_itens_escolhas. Mostra as escolhas embaixo do nome e o(s)
    // destino(s) reais.
    const escolhas = it.bar_pedidos_itens_escolhas || [];
    // Fase 4: "Lançado por X", discreto, igual às escolhas — não vira coluna nova (o Mini PDV não
    // foi redesenhado, só ganhou esta linha a mais sob o nome do item).
    const autorId = it.bar_pedidos ? it.bar_pedidos.criado_por : null;
    // O horário pertence ao pedido original, não ao momento em que a mesa foi aberta.
    const horarioOriginal = (it.bar_pedidos && it.bar_pedidos.criado_em) || it.criado_em;
    const dataLancamento = horarioOriginal ? new Date(horarioOriginal) : null;
    const horarioLancamento = dataLancamento && !Number.isNaN(dataLancamento.getTime())
      ? dataLancamento.toLocaleTimeString('pt-BR', { hour: '2-digit', minute: '2-digit', second: '2-digit' })
      : 'Horário indisponível';
    const lancadoPorTexto = `Lançado por ${escapeHtml(nomeUsuarioBar(autorId, nomesPorId || {}))} • ${escapeHtml(horarioLancamento)}`;
    const origemJuncao = barOrigemDaJuncao('itens', it.id);
    const nomeLinha = escolhas.length > 0
      ? `${escapeHtml(it.produtos ? it.produtos.nome : '—')}<div class="modal-section-hint" style="margin:2px 0 0;">${escolhas.map(e => escapeHtml(e.produto_nome)).join(', ')}</div><div class="modal-section-hint" style="margin:1px 0 0;">${lancadoPorTexto}</div>`
      : `${escapeHtml(it.produtos ? it.produtos.nome : '—')}<div class="modal-section-hint" style="margin:2px 0 0;">${lancadoPorTexto}</div>`;
    const nomeDestino = d => d === 'bar' ? 'Bar' : d === 'cozinha' ? 'Cozinha' : 'Sem destino';
    const destinoTexto = escolhas.length > 0
      ? Array.from(new Set(escolhas.map(e => e.destino_operacional))).map(nomeDestino).join(' + ')
      : nomeDestino(it.destino_operacional);
    return `<tr data-mp-item="${escapeHtml(it.id)}">
      <td>${nomeLinha}${origemJuncao != null ? `<div class="modal-section-hint" style="font-weight:600;">Incorporado da Mesa ${escapeHtml(String(origemJuncao))}</div>` : ''}</td>
      <td>${it.quantidade}</td>
      <td>${formatarReais(it.preco_unitario)}</td>
      <td>${formatarReais(subtotal)}</td>
      <td>${destinoTexto}</td>
      <td>${barReaberturaAtual?.ativa&&!it.estornado&&barHistoricoPode('bar_venda_editar')?`<button type="button" class="link-btn" data-reeditar-item="${it.id}" data-quantidade="${it.quantidade}">Editar quantidade / cancelar</button>`:podeCancelar ? `<button type="button" class="link-btn" data-cancelar-item="${it.id}">Cancelar item</button>` : ''}</td>
    </tr>`;
  }).join('');
  corpo.querySelectorAll('[data-reeditar-item]').forEach(btn=>btn.addEventListener('click',()=>barReaberturaQuantidade(btn.dataset.reeditarItem,btn.dataset.quantidade)));
  corpo.querySelectorAll('[data-cancelar-item]').forEach(btn => btn.addEventListener('click', () => abrirModalCancelarItem(btn.dataset.cancelarItem)));
  mpBarEnhance(barComandaAtualId,corpo);
}

function abrirModalCancelarItem(itemId){
  barItemParaCancelar = itemId;
  $('bar-cancelar-item-msg').innerHTML = '';
  $('bar-cancelar-item-motivo').value = '';
  $('modal-bar-cancelar-item').classList.remove('hidden');
}
$('btn-bar-cancelar-item-voltar').addEventListener('click', () => $('modal-bar-cancelar-item').classList.add('hidden'));
$('btn-bar-cancelar-item-confirmar').addEventListener('click', async () => {
  const motivo = $('bar-cancelar-item-motivo').value.trim();
  if(motivo.length < 3){ $('bar-cancelar-item-msg').innerHTML = '<div class="msg error">Informe o motivo (mínimo 3 caracteres).</div>'; return; }
  const btn = $('btn-bar-cancelar-item-confirmar');
  btn.disabled = true; btn.textContent = 'Cancelando...';
  const { error } = await florestCancelarComAutorizacao('bar_item_cancelar', barItemParaCancelar, motivo);
  btn.disabled = false; btn.textContent = 'Cancelar item';
  if(error){
    $('bar-cancelar-item-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  $('modal-bar-cancelar-item').classList.add('hidden');
  await atualizarSaldoEItensMesa();
  if(barSubViewAtual === 'mesas') await carregarBarMesas();
});

// ---------- Cancelar mesa (Migration 045) ----------
// O botão vermelho só aparece para quem tem a permissão de cancelamento (bar_cancelar_pedido) e só quando a mesa
// tem uma comanda aberta. A decisão de verdade é do banco (bar_mesa_cancelar): sem pagamento, sem documento
// fiscal e sem item válido. As mensagens daqui só poupam um clique à toa.
function atualizarBotaoCancelarMesa(){
  const btn = $('btn-bar-mesa-cancelar');
  if(!btn) return;
  btn.classList.toggle('hidden', !(barComandaAtualId && barMesaAtual && !!modulosComerciais.bar));
}

// ---------- "Imprimir relatório da mesa" (Migration 047) ----------
// Conta de CONFERÊNCIA da mesa ainda ABERTA, impressa pelo Florest Print Agent na impressora do destino "Caixa" (mesmo fluxo da fila
// de impressão do cupom da cozinha e do recibo). NÃO registra pagamento, NÃO fecha a mesa, NÃO emite nota e NÃO mexe em estoque/caixa:
// o banco só lê a comanda e enfileira o papel (impressao_relatorio_mesa_enfileirar). Itens cancelados ficam de fora.
let barRelatorioMesaOcupado = false;
let barRelatorioAcompanhaSeq = 0;

function atualizarBotaoRelatorioMesa(){
  const btn = $('btn-bar-mesa-relatorio');
  if(!btn) return;
  const podeVer = ['bar_mesas', 'bar_pedidos', 'bar_caixa', 'bar_configurar'].some(p => podeAcessarBar(p));
  const mostrar = !!(barComandaAtualId && barMesaAtual && barMesaQtdItensValidos > 0 && podeVer);
  btn.classList.toggle('hidden', !mostrar);
}

// Acompanha o papel na fila por até ~45 s (somente leitura). Quem não pode ler impressao_jobs (RLS) simplesmente não vê o andamento:
// a mensagem de "enviado" já foi mostrada e nada falha.
async function barRelatorioMesaAcompanhar(jobId, numeroMesa){
  const seq = ++barRelatorioAcompanhaSeq;
  const inicio = Date.now();
  const marcador = `data-rel-mesa="${jobId}"`;
  while(seq === barRelatorioAcompanhaSeq && Date.now() - inicio < 45000){
    await new Promise(r => setTimeout(r, 3000));
    const msg = $('bar-mesa-msg');
    if(seq !== barRelatorioAcompanhaSeq || !msg || msg.innerHTML.indexOf(marcador) < 0) return;   // outra mensagem/outra mesa: para
    let linha = null;
    try {
      const { data } = await supabase.from('impressao_jobs').select('status, erro_mensagem').eq('id', jobId).maybeSingle();
      linha = data || null;
    } catch(e){ linha = null; }
    if(!linha) continue;
    if(linha.status === 'impresso'){
      msg.innerHTML = `<div class="msg success" ${marcador}>Relatório da Mesa ${escapeHtml(String(numeroMesa))} impresso.</div>`;
      return;
    }
    if(linha.status === 'falhou' || linha.status === 'cancelado'){
      msg.innerHTML = `<div class="msg error" ${marcador}>O relatório da Mesa ${escapeHtml(String(numeroMesa))} não foi impresso. ${escapeHtml(linha.erro_mensagem || 'Veja o Florest Print Agent do computador da impressora do Caixa.')}</div>`;
      return;
    }
  }
}

$('btn-bar-mesa-relatorio').addEventListener('click', async () => {
  if(barRelatorioMesaOcupado || !barComandaAtualId || !barMesaAtual) return;
  const btn = $('btn-bar-mesa-relatorio');
  const comanda = barComandaAtualId;
  const numeroMesa = barMesaAtual.numero;
  barRelatorioMesaOcupado = true;
  btn.disabled = true;
  $('bar-mesa-msg').innerHTML = '';
  barRelatorioAcompanhaSeq++;   // interrompe o acompanhamento de um relatório anterior
  // Ajustes da conta (desconto/acréscimo/taxa) digitados na tela e ainda não gravados entram no relatório; sem mexer neles, o banco usa o que já está salvo.
  const args = { p_comanda_id: comanda };
  if(barMesaAjustesTocados && podeAcessarBar('bar_caixa')){
    const valor = (id) => { const v = parseFloat($(id).value); return isFinite(v) && v > 0 ? Math.round(v * 100) / 100 : 0; };
    args.p_desconto = valor('bar-mesa-desconto');
    args.p_acrescimo = valor('bar-mesa-acrescimo');
    args.p_taxa_servico = valor('bar-mesa-taxa');
  }
  try {
    const { data, error } = await supabase.rpc('impressao_relatorio_mesa_enfileirar', args);
    if(error){
      const semMig = error.code === 'PGRST202' || error.code === '42883' || /could not find the function|does not exist/i.test(error.message || '');
      $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(semMig ? 'O relatório da mesa ainda não foi ativado no banco de dados (falta a Migration 047).' : mensagemBancoAcesso(error))}</div>`;
      return;
    }
    if(!data || data.ok !== true){
      const texto = (data && data.mensagem) || 'Não foi possível enviar o relatório da mesa para impressão.';
      $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(texto)}</div>`;
      return;
    }
    const marcador = `data-rel-mesa="${escapeHtml(String(data.job_id))}"`;
    $('bar-mesa-msg').innerHTML = `<div class="msg success" ${marcador}>Relatório da Mesa ${escapeHtml(String(numeroMesa))} enviado para a impressora do Caixa. O Florest Print Agent imprime em alguns segundos. Não é documento fiscal e não registra pagamento.</div>`;
    barRelatorioMesaAcompanhar(data.job_id, numeroMesa);
  } catch(e){
    $('bar-mesa-msg').innerHTML = '<div class="msg error">Não foi possível enviar o relatório da mesa agora. Tente novamente.</div>';
  } finally {
    // pequena trava contra cliques repetidos (o banco também deduplica o mesmo conteúdo em 15 s)
    setTimeout(() => { barRelatorioMesaOcupado = false; btn.disabled = false; }, 2500);
  }
});

$('btn-bar-mesa-cancelar').addEventListener('click', () => {
  if(!barComandaAtualId || !barMesaAtual) return;
  if(barMesaQtdPagamentos > 0){
    $('bar-mesa-msg').innerHTML = '<div class="msg error">Esta mesa já tem pagamento registrado e não pode ser cancelada. Para desfazer um pagamento, use o estorno; se não restar consumo, a mesa fecha normalmente.</div>';
    return;
  }

  $('bar-mesa-msg').innerHTML = '';
  $('bar-cancelar-mesa-titulo').textContent = `Cancelar Mesa ${barMesaAtual.numero}?`;
  $('bar-cancelar-mesa-msg').innerHTML = '';
  $('bar-cancelar-mesa-motivo').value = '';
  $('modal-bar-cancelar-mesa').classList.remove('hidden');
});
$('btn-bar-cancelar-mesa-voltar').addEventListener('click', () => $('modal-bar-cancelar-mesa').classList.add('hidden'));
$('btn-bar-cancelar-mesa-confirmar').addEventListener('click', async () => {
  if(barCancelandoMesa || !barMesaAtual) return;
  const motivo = $('bar-cancelar-mesa-motivo').value.trim();
  if(motivo.length < 3){ $('bar-cancelar-mesa-msg').innerHTML = '<div class="msg error">Informe o motivo (mínimo 3 caracteres).</div>'; return; }
  barCancelandoMesa = true;
  const btn = $('btn-bar-cancelar-mesa-confirmar');
  btn.disabled = true; btn.textContent = 'Cancelando...';
  const mesaId = barMesaAtual.id, numero = barMesaAtual.numero;
  const { error } = await florestCancelarComAutorizacao('bar_mesa_cancelar', mesaId, motivo);
  barCancelandoMesa = false;
  btn.disabled = false; btn.textContent = 'Sim, cancelar mesa';
  if(error){
    $('bar-cancelar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  $('modal-bar-cancelar-mesa').classList.add('hidden');
  $('modal-bar-mesa').classList.add('hidden');
  barComandaAtualId = null;
  barMesaAtual = null;
  await carregarBarMesas();
  $('bar-mesas-msg').innerHTML = `<div class="msg success">Mesa ${numero} cancelada e liberada para outro cliente.</div>`;
});

// ---------- Pagamento (dentro do mesmo modal da mesa) ----------
// Precisa ser EXATAMENTE a mesma lista (mesmas strings, mesma grafia) usada pelos botões de forma
// de pagamento do PDV (ver #pdx-pagto) — senão a mesma forma de pagamento vira dois "baldes"
// diferentes nos relatórios (ex.: "Cartão de Crédito" do PDV x "Cartão de crédito" do Bar).
// Os 4 cards da tela (data-forma em #bar-mesa-forma-cards) usam estas mesmas strings; "Outros" saiu
// só da INTERFACE — pagamentos antigos feitos com essa forma continuam aparecendo no histórico.
const FORMAS_PAGAMENTO_BAR = ['Dinheiro', 'Pix', 'Cartão de Débito', 'Cartão de Crédito'];
let barMesaRecebendo = false; // true enquanto um clique de card está sendo processado (bloqueia duplo clique)
function setBarMesaFormaCardsDisabled(desabilitado){
  $('bar-mesa-forma-cards').querySelectorAll('.bar-forma-card').forEach(b => { b.disabled = desabilitado; });
}

  // Nota a Prazo do Bar: crédito não é dinheiro recebido. Uma única RPC atômica cria a venda,
// o título de Contas a Receber e fecha a comanda. Não usa bar_comanda_pagar_valor.
let barNotaPrazoEmAndamento = false;
$('btn-bar-nota-prazo').addEventListener('click', async () => {
  const painel = $('bar-nota-prazo-painel');
  painel.classList.remove('hidden');
  $('bar-nota-prazo-msg').innerHTML = '';
  if(!podeAcessarBar('bar_caixa')){ $('bar-nota-prazo-msg').textContent='Sem permissão para Nota a Prazo.'; return; }
  $('bar-nota-prazo-busca').value='';
  await carregarClientesNotaPrazo();
  const hoje = new Date();
  const ultimo = new Date(hoje.getFullYear(), hoje.getMonth()+1, 0);
  const ano = ultimo.getFullYear(), mes = String(ultimo.getMonth()+1).padStart(2,'0'), dia = String(ultimo.getDate()).padStart(2,'0');
  $('bar-nota-prazo-vencimento').value = `${ano}-${mes}-${dia}`;
});
$('bar-nota-prazo-voltar').addEventListener('click', () => $('bar-nota-prazo-painel').classList.add('hidden'));
$('bar-nota-prazo-confirmar').addEventListener('click', async () => {
  if(barNotaPrazoEmAndamento || !barComandaAtualId || !barMesaAtual) return;
  const cliente = $('bar-nota-prazo-cliente').value;
  const vencimento = $('bar-nota-prazo-vencimento').value;
  const msg = $('bar-nota-prazo-msg');
  if(!podeAcessarBar('bar_caixa')){ msg.textContent='Sem permissão para Nota a Prazo.'; return; }
  if(!cliente || !vencimento){ msg.innerHTML = '<div class="msg error">Selecione o cliente e o vencimento.</div>'; return; }
  if(barMesaCarrinho.length){ msg.innerHTML = '<div class="msg error">Lance ou remova os itens do carrinho antes de finalizar.</div>'; return; }
  if(barMesaAjustesTocados){ msg.innerHTML = '<div class="msg error">Os ajustes de desconto, acréscimo ou taxa ainda não foram aplicados. Para segurança, finalize esses ajustes antes de usar Nota a Prazo.</div>'; return; }
  const saldo = Number(barMesaResumoAtual && barMesaResumoAtual.subtotal_aberto || 0);
  if(saldo <= 0.01){ msg.innerHTML = '<div class="msg error">Não há saldo em aberto para Nota a Prazo.</div>'; return; }
  if(!confirm(`Registrar ${formatarReais(saldo)} em Contas a Receber para o cliente selecionado e fechar a mesa ${barMesaAtual.numero}?`)) return;
  barNotaPrazoEmAndamento = true;
  const btn = $('bar-nota-prazo-confirmar'); btn.disabled = true; btn.textContent = 'Registrando...';
  const mesaId = barMesaAtual.id; const numero = barMesaAtual.numero;
  try {
    const data = await barHistoricoRpc('bar_comanda_finalizar_nota_prazo', {
      p_comanda_id: barComandaAtualId, p_cliente_id: cliente, p_vencimento: vencimento
    });
    if(!data?.venda_id || !data?.titulo_id){ throw new Error('Resposta de fechamento incompleta. Confira a venda no histórico antes de repetir.'); }
    $('bar-nota-prazo-painel').classList.add('hidden');
    $('modal-bar-mesa').classList.add('hidden');
    barComandaAtualId = null; barMesaAtual = null;
    await carregarBarMesas();
    $('bar-mesas-msg').innerHTML = `<div class="msg success">Mesa ${numero} fechada em Nota a Prazo. Título registrado em Contas a Receber para o cliente selecionado. Valor: ${formatarReais(Number(data && data.valor_a_receber || saldo))}.</div>`;
  } catch(e){ msg.textContent=barHistoricoErro(e)+' A mesma comanda é protegida contra duplicação; confira o histórico ou repita com o mesmo cliente e vencimento.';
  } finally { barNotaPrazoEmAndamento = false; btn.disabled = false; btn.textContent = 'Confirmar Nota a Prazo e fechar mesa'; }
});

function barMesaAvancadoAberto(){
  return !$('bar-mesa-avancado').classList.contains('hidden');
}

$('btn-bar-mesa-avancado-toggle').addEventListener('click', () => {
  const abrir = $('bar-mesa-avancado').classList.contains('hidden');
  $('bar-mesa-avancado').classList.toggle('hidden', !abrir);
  $('btn-bar-mesa-avancado-toggle').textContent = abrir
    ? 'Ajustes da conta — desconto, acréscimo, taxa de serviço ▴'
    : 'Ajustes da conta — desconto, acréscimo, taxa de serviço ▾';
});
// Assim que o operador mexe em qualquer um destes 3 campos, eles passam a ser enviados no próximo
// pagamento (substituindo o que já estava salvo na comanda) — nunca somados a pagamentos futuros.
// Até aí, ficam de fora da chamada (nulo = "mantenha o que já está salvo"), então um segundo ou
// terceiro pagamento parcial jamais reaplica o mesmo desconto/taxa sozinho.
['bar-mesa-desconto', 'bar-mesa-acrescimo', 'bar-mesa-taxa'].forEach(id => $(id).addEventListener('input', () => { barMesaAjustesTocados = true; }));

// Recebimento rápido: o operador informa "Valor a receber agora" e CLICA na forma de pagamento —
// o clique no card É a confirmação e registra na hora (sem botão "Receber pagamento" separado).
// Reaproveita exatamente a mesma RPC, os mesmos parâmetros e o mesmo pós-processamento do fluxo
// anterior (a diferença é só que a lista de formas agora tem uma única linha, com o valor
// informado — a RPC já aceitava isso). Nada de regra nova de pagamento misto: pagamento misto
// continua sendo vários recebimentos parciais (cada um uma forma) até o saldo chegar a zero.
// A mesma tentativa mantém a chave até obter uma resposta definitiva, inclusive após recarregar.
function barPagamentoStorageKey(id){return 'florest-bar-recebimento:'+empresaCache.empresaId+':'+acesso.userId+':'+id}
async function barPagamentoSeguro(args){
  const key=barPagamentoStorageKey(args.p_comanda_id);
  let pending;
  try{pending=JSON.parse(localStorage.getItem(key)||'null')}catch{return {error:{message:'Não foi possível recuperar o recebimento anterior. Confira o armazenamento deste navegador.'}}}
  if(pending){
    // Uma confirmação perdida pode ter sido estornada depois: conferir antes de recuperar.
    const check=await supabase.from('bar_pagamentos').select('id,estornado').eq('comanda_id',args.p_comanda_id).eq('idempotencia_key',pending.p_idempotencia);
    if(check.error)return {error:check.error};
    if(check.data?.some(p=>p.estornado)){
      try{localStorage.removeItem(key)}catch{return {error:{message:'Não foi possível atualizar a recuperação do recebimento.'}}}
      pending=null;
    }
  }
  let request=pending;
  if(!request){
    try{request={...args,p_formas:await prepararTaxasRecebimentoMesa(supabase,args.p_formas)}}catch(error){return {error}}
  }
  try{localStorage.setItem(key,JSON.stringify(request))}catch{return {error:{message:'Não foi possível guardar a identificação do recebimento. Verifique o armazenamento antes de receber.'}}}
  let result;
  try{result=await supabase.rpc('bar_comanda_pagar_valor',request)}catch(error){return {error}}
  if(!result.error||['P0001','CX001','40001','22003','22P02','23503','23514','23502','42501'].includes(result.error.code)){
    try{localStorage.removeItem(key)}catch{}
  }
  // Recuperar uma tentativa nunca executa também um segundo pagamento no mesmo clique.
  if(!result.error&&pending)result.recuperado=true;
  return result;
}
async function receberPagamentoMesaComForma(forma){
  if(barMesaRecebendo) return; // duplo clique / clique em outro card enquanto um está em andamento
  if(!FORMAS_PAGAMENTO_BAR.includes(forma)) return;
  if(!barComandaAtualId){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Esta mesa ainda não tem nenhum pedido lançado.</div>'; return; }
  const valorDigitado = parseFloat($('bar-mesa-pagamento-valor').value);
  if(!valorDigitado || valorDigitado <= 0){ $('bar-mesa-msg').innerHTML = '<div class="msg error">Informe um valor a receber maior que zero.</div>'; return; }
  const valor = Math.round(valorDigitado * 100) / 100;
  // Conferência só de conveniência (mensagem imediata) — quem decide de verdade é o banco, que
  // revalida o valor contra o saldo real recalculado (private.bar_comanda_saldo_calcular).
  const saldoTela = barMesaResumoAtual ? Number(barMesaResumoAtual.subtotal_aberto) : null;
  if(saldoTela !== null && valor > saldoTela + 0.01){
    $('bar-mesa-msg').innerHTML = `<div class="msg error">O valor informado (${formatarReais(valor)}) é maior que o saldo em aberto (${formatarReais(saldoTela)}).</div>`;
    return;
  }
  // Ajustes da conta só são enviados (substituindo o que já está salvo) se o operador de fato abriu
  // e mexeu neles nesta sessão do modal — senão vão nulos, e o banco mantém o que já estava salvo.
  const ajustesTocados = barMesaAjustesTocados;
  const desconto = ajustesTocados ? (parseFloat($('bar-mesa-desconto').value) || 0) : null;
  const acrescimo = ajustesTocados ? (parseFloat($('bar-mesa-acrescimo').value) || 0) : null;
  const taxa = ajustesTocados ? (parseFloat($('bar-mesa-taxa').value) || 0) : null;

  barMesaRecebendo = true;
  setBarMesaFormaCardsDisabled(true);
  const mesaId = barMesaAtual.id;
  const comandaDoPagamento = barComandaAtualId;
  let mesaFoiLiberada = false;
  try {
    // Requisito central da correção do pagamento parcial: o operador só informa VALOR + FORMA —
    // nunca escolhe item nenhum. O banco (bar_comanda_pagar_valor) é quem valida esse valor contra o
    // saldo real (private.bar_comanda_saldo_calcular) e só cria a venda/itens_venda quando o saldo
    // chega a exatamente zero (ver relatório). p_idempotencia protege contra duplo clique/reenvio.
    const barReceberRpc=async args=>{try{const novo=await mpBarReceive(args);if(novo)return{data:novo,error:null,recuperado:!!novo.recuperado}}catch(error){return{data:null,error}}if(!barReaberturaAtual?.ativa)return barPagamentoSeguro(args);const {p_idempotencia,...dados}=args;try{return{data:await barHistoricoMutacao('bar_comanda_pagar_valor',dados),error:null}}catch(error){return{data:null,error}}};
    const { data, error, recuperado } = await barReceberRpc({
      p_comanda_id: comandaDoPagamento,
      p_valor: valor,
      p_formas: [{ forma_pagamento: forma, valor }],
      p_idempotencia: crypto.randomUUID(),
      p_desconto: desconto,
      p_acrescimo: acrescimo,
      p_taxa_servico: taxa,
    });
    if(error){
      $('bar-mesa-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
      if(error.code === 'CX001') cxBarChipAtualizar();     // Controle de caixa: Caixa do Bar fechado — reconfere e mostra o aviso
      return;
    }
    const resultado = (data && data[0]) || null;
    if(resultado?.mesa_liberada===true)await abrirModalBarPagamentoConcluido(comandaDoPagamento,{numero:barMesaAtual.numero},resultado);
    // Recibo não fiscal do Bar: não imprimir automaticamente ao receber pagamento.
    // O registro do pagamento, fechamento da mesa e demais impressões continuam inalterados.
    barMesaAjustesTocados = false;
    $('bar-mesa-msg').innerHTML = recuperado
      ? '<div class="msg success">Recebimento anterior recuperado. O saldo foi atualizado sem registrar outro pagamento.</div>'
      : resultado && Number(resultado.saldo_restante) > 0
      ? `<div class="msg success">Pagamento de ${formatarReais(resultado.valor_recebido)} registrado em ${escapeHtml(forma)}. Saldo restante: ${formatarReais(resultado.saldo_restante)}.</div>`
      : '<div class="msg success">Pagamento registrado. Conta quitada.</div>';

    // A mesa libera SOZINHA quando o saldo real chega a zero (bar_comanda_pagar_valor chama
    // bar_mesa_fechar internamente) — nunca com base no número de pagamentos feitos, e nunca em
    // cima de um pagamento parcial. Só confiamos no status que voltou do banco, nunca calculamos
    // isso no navegador.
    const { data: mesaAtualizada } = await supabase.from('bar_mesas').select('*').eq('id', mesaId).single();
    mesaFoiLiberada = !!mesaAtualizada && mesaAtualizada.status === 'livre';
    if(mesaAtualizada) barMesaAtual = mesaAtualizada;
    atualizarBotaoTransferirMesa();
    if(mesaFoiLiberada){barComandaAtualId=null;mpClearConfirmed('bar',comandaDoPagamento);}

    await atualizarSaldoEItensMesa();
    // "Valor a receber agora" sempre volta preenchido com o NOVO saldo restante (vazio se zerou) —
    // atribuído explicitamente aqui (e não só por renderResumoFinanceiroMesa) para não depender de
    // qual elemento ficou com o foco depois do clique no card.
    const saldoNovo = barMesaResumoAtual ? Number(barMesaResumoAtual.subtotal_aberto) : 0;
    $('bar-mesa-pagamento-valor').value = saldoNovo > 0 ? saldoNovo.toFixed(2) : '';
    if(barSubViewAtual === 'mesas') await carregarBarMesas();
  } finally {
    barMesaRecebendo = false;
    setBarMesaFormaCardsDisabled(false);
  }

}
$('bar-mesa-forma-cards').querySelectorAll('.bar-forma-card').forEach(b => {
  b.addEventListener('click', () => receberPagamentoMesaComForma(b.dataset.forma));
});

$('btn-bar-mesa-fechar-modal').addEventListener('click', () => $('modal-bar-mesa').classList.add('hidden'));

// Pagamentos já registrados nesta comanda (qualquer status) — permite ver o que já foi pago e, se
// autorizado (bar_estornar_pagamento), estornar um pagamento lançado errado. NÃO é uma fonte
// financeira paralela: é só uma leitura de auditoria de public.bar_pagamentos (a fonte oficial de
// faturamento continua sendo public.vendas — ver relatório final).
async function carregarHistoricoPagamentosMesa(){
  const wrap = $('bar-mesa-historico-wrap');
  if(!barComandaAtualId){ wrap.classList.add('hidden'); barMesaQtdPagamentos = 0; return; }
  // Uma consulta pequena e independente: não usar paginação de 1000 registros
  // nem encadear ordenação na RPC. Evita ficar indefinidamente em "Carregando".
  const comandaConsultada = barComandaAtualId;
  let data, error;
  try {
    const resposta = await barLer(supabase.rpc('bar_comanda_pagamentos_listar', { p_comanda_id: comandaConsultada }),10000);
    data = resposta.data;
    error = resposta.error;
  } catch (e) {
    error = e;
  }
  if (comandaConsultada !== barComandaAtualId) return;
  barMesaQtdPagamentos = (!error && data) ? data.length : 0;
  atualizarBotaoTransferirMesa();
  // Nunca ocultar silenciosamente o histórico: informar falhas e ausência de pagamentos.
  wrap.classList.remove('hidden');
  if(error){
    $('bar-mesa-historico-body').innerHTML = `<tr><td colspan="5"><span class="msg error">Não foi possível consultar os pagamentos: ${escapeHtml(mensagemBancoAcesso(error) || error.message || 'Falha na consulta.')}</span> <button type="button" class="btn-secondary" id="bar-mesa-historico-tentar">Tentar novamente</button></td></tr>`;
    $('bar-mesa-historico-tentar').addEventListener('click', carregarHistoricoPagamentosMesa);
    return;
  }
  if(!data || data.length === 0){
    // Sem pagamentos: não exibir tabela ou aviso desnecessário.
    wrap.classList.add('hidden');
    $('bar-mesa-historico-body').innerHTML = '';
    return;
  }
  const podeEstornar = podeAcessarBar('bar_estornar_pagamento');
  $('bar-mesa-historico-body').innerHTML = data.map(p => {
    const formas = (p.bar_pagamentos_formas || []).map(f => escapeHtml(f.forma_pagamento)).join(', ');
    const status = p.estornado
      ? `<span class="status-badge status-neutro">Estornado</span>`
      : `<span class="status-badge status-ok">Confirmado</span>`;
    const acao = (!p.estornado && podeEstornar)
      ? `<button type="button" class="link-btn" data-estornar-pagamento="${p.id}" title="Cancelar pagamento" aria-label="Cancelar pagamento">Cancelar</button>`
      : '';
    const operador = (p.bar_pagamentos_formas || []).find(f => f.operador_nome)?.operador_nome;
    const origemJuncao = barOrigemDaJuncao('pagamentos', p.id);
    return `<tr data-bar-pagamento-id="${escapeHtml(p.id)}">
      <td>${new Date(p.criado_em).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })}${operador ? `<small style="display:block;color:#64748b;line-height:1.15;">${escapeHtml(operador)}</small>` : ''}</td>
      <td>${formatarReais(p.total)}${origemJuncao != null ? `<small style="display:block">Pagamento incorporado da Mesa ${escapeHtml(String(origemJuncao))}</small>` : ''}</td>
      <td>${formas || '—'}</td>
      <td>${status}</td>
      <td style="text-align:center;">${acao}</td>
    </tr>`;
  }).join('');
  mpBarHistory(comandaConsultada,$('bar-mesa-historico-body'));
  $('bar-mesa-historico-body').querySelectorAll('[data-estornar-pagamento]').forEach(btn => btn.addEventListener('click', () => {
    abrirModalEstornarPagamento(btn.dataset.estornarPagamento, async () => {
      await atualizarSaldoEItensMesa();
      const saldo = Number(barMesaResumoAtual?.subtotal_aberto || 0);
      $('bar-mesa-pagamento-valor').value = saldo > 0 ? saldo.toFixed(2) : '';
      $('bar-mesa-msg').innerHTML = '<div class="msg success">Pagamento cancelado. Saldo da mesa atualizado; você pode receber o valor restante.</div>';
      if(barSubViewAtual === 'mesas') await carregarBarMesas();
    });
  }));
}

// Modal de estorno em si (reaproveitado tanto pelo histórico dentro do modal da mesa quanto pela
// busca "Estornar pagamento" para mesas já liberadas, abaixo) — um callback é passado para saber
// qual tela recarregar depois de confirmar.
function abrirModalEstornarPagamento(pagamentoId, callback){
  barEstornoPagamentoId = pagamentoId;
  barEstornoPagamentoCallback = callback || null;
  $('bar-estornar-pagamento-msg').innerHTML = '';
  $('bar-estornar-pagamento-motivo').value = '';
  $('modal-bar-estornar-pagamento').classList.remove('hidden');
}
$('btn-bar-estornar-pagamento-voltar').addEventListener('click', () => $('modal-bar-estornar-pagamento').classList.add('hidden'));
$('btn-bar-estornar-pagamento-confirmar').addEventListener('click', async () => {
  const motivo = $('bar-estornar-pagamento-motivo').value.trim();
  if(motivo.length < 3){
    $('bar-estornar-pagamento-msg').innerHTML = '<div class="msg error">Informe o motivo do estorno (mínimo 3 caracteres).</div>';
    return;
  }
  const btn = $('btn-bar-estornar-pagamento-confirmar');
  btn.disabled = true; btn.textContent = 'Estornando...';
  const { error } = await (barReaberturaAtual?.ativa?barReaberturaEstornar(barEstornoPagamentoId,motivo):supabase.rpc('bar_pagamento_estornar', {
    p_pagamento_id: barEstornoPagamentoId, p_motivo: motivo,
  }));
  btn.disabled = false; btn.textContent = 'Estornar pagamento';
  if(error){
    $('bar-estornar-pagamento-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  $('modal-bar-estornar-pagamento').classList.add('hidden');
  barEstornoPagamentoId = null;
  const callback = barEstornoPagamentoCallback;
  barEstornoPagamentoCallback = null;
  if(callback) await callback();
});

// ---------- Buscar mesa para estornar pagamento (Migration 018) ----------
// Como a Portaria/Caixa deixaram de existir como telas próprias, este é o caminho que sobra para
// achar o histórico de pagamentos de um atendimento já encerrado (mesa já liberada) e, se
// necessário, estornar um pagamento lançado errado. Busca sempre pela COMANDA mais recente da
// mesa (nunca confunde com um atendimento anterior/posterior na mesma mesa).
$('btn-bar-estornar-busca').addEventListener('click', () => {
  $('bar-estornar-busca-msg').innerHTML = '';
  $('bar-estornar-busca-numero').value = '';
  $('bar-estornar-busca-resultado').classList.add('hidden');
  $('bar-estornar-busca-body').innerHTML = '';
  barEstornarBuscaComandaId = null;
  $('modal-bar-estornar-busca').classList.remove('hidden');
});
$('btn-bar-estornar-busca-fechar').addEventListener('click', () => $('modal-bar-estornar-busca').classList.add('hidden'));

$('btn-bar-estornar-busca-ir').addEventListener('click', async () => {
  const numero = parseInt($('bar-estornar-busca-numero').value, 10);
  if(!numero || numero <= 0){ $('bar-estornar-busca-msg').innerHTML = '<div class="msg error">Informe o número da mesa.</div>'; return; }
  $('bar-estornar-busca-msg').innerHTML = '';
  $('bar-estornar-busca-resultado').classList.add('hidden');
  // Correção da auditoria de isolamento multiempresa (item D.1): a mesa é localizada por número,
  // que se repete entre empresas diferentes — por isso o filtro por empresa_id é explícito aqui,
  // além da RLS já existente, para que a busca nunca alcance a mesa de outra empresa.
  const empresaId = await obterEmpresaId();
  const { data: mesa, error: erroMesa } = await supabase.from('bar_mesas').select('id, numero').eq('empresa_id', empresaId).eq('numero', numero).maybeSingle();
  if(erroMesa || !mesa){
    $('bar-estornar-busca-msg').innerHTML = '<div class="msg error">Mesa não encontrada.</div>';
    return;
  }
  const { data: comanda, error: erroComanda } = await supabase
    .from('bar_comandas')
    .select('id')
    .eq('empresa_id', empresaId)
    .eq('mesa_id', mesa.id)
    .neq('status', 'cancelada')     // Migration 045: uma comanda cancelada não tem pagamento e esconderia o atendimento pago anterior
    .order('criado_em', { ascending: false })
    .limit(1)
    .maybeSingle();
  if(erroComanda || !comanda){
    $('bar-estornar-busca-msg').innerHTML = '<div class="msg error">Esta mesa ainda não teve nenhum atendimento.</div>';
    return;
  }
  barEstornarBuscaComandaId = comanda.id;
  const { data: pagamentos, error: erroPagamentos } = await buscarTodos(() => supabase
    .rpc('bar_comanda_pagamentos_listar', { p_comanda_id: comanda.id })
    .order('criado_em', { ascending: false }).order('id'));
  if(erroPagamentos){
    $('bar-estornar-busca-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(erroPagamentos))}</div>`;
    return;
  }
  $('bar-estornar-busca-resultado').classList.remove('hidden');
  if(!pagamentos || pagamentos.length === 0){
    $('bar-estornar-busca-body').innerHTML = '<tr><td colspan="5">Nenhum pagamento registrado neste atendimento.</td></tr>';
    return;
  }
  $('bar-estornar-busca-body').innerHTML = pagamentos.map(p => {
    const formas = (p.bar_pagamentos_formas || []).map(f => `${escapeHtml(f.forma_pagamento)} (${formatarReais(f.valor)})`).join(', ');
    const status = p.estornado
      ? `<span class="status-badge status-neutro">Estornado</span>`
      : `<span class="status-badge status-ok">Confirmado</span>`;
    const acao = !p.estornado
      ? `<button type="button" class="link-btn" data-estornar-pagamento-busca="${p.id}">Estornar</button>`
      : '';
    return `<tr>
      <td>${new Date(p.criado_em).toLocaleString('pt-BR', { day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit' })}</td>
      <td>${formatarReais(p.total)}</td>
      <td>${formas || '—'}</td>
      <td>${status}</td>
      <td style="text-align:right;">${acao}</td>
    </tr>`;
  }).join('');
  $('bar-estornar-busca-body').querySelectorAll('[data-estornar-pagamento-busca]').forEach(btn => btn.addEventListener('click', () => {
    abrirModalEstornarPagamento(btn.dataset.estornarPagamentoBusca, async () => {
      $('modal-bar-estornar-busca').classList.add('hidden');
      if(barSubViewAtual === 'mesas') await carregarBarMesas();
    });
  }));
});

// ---------- Modal "Pagamento concluído" (Bar) — pergunta sobre nota fiscal no fechamento final ----------
// Reaproveita 100% o fluxo fiscal central já existente (fiscal_emitir_nota + Edge Function
// fiscal-emitir-documento via chamarEmissaoRealNFCe/mensagemResultadoFiscal, as mesmas funções já
// usadas pelo PDV em #modal-venda-concluida) — nenhuma lógica fiscal nova é criada aqui.
//
// REVISÃO 3 (arquitetura definitiva: 1 comanda = 1 venda = N pagamentos = no máximo 1 NFC-e):
// diferente de uma revisão provisória anterior, esta comanda tem SEMPRE uma única venda
// (bar_comandas.venda_id — criada em private.bar_comanda_finalizar_venda no instante em que o
// saldo chega a zero, Migration 018 Revisão 2; ver comentário da própria função no SQL), não
// importa quantos pagamentos parciais monetários (ou por itens, estilo antigo) tenha havido — o
// próprio banco reaproveita a mesma venda e faz vendas.total = total final da conta. Por isso
// "Emitir nota" chama o fluxo fiscal UMA ÚNICA VEZ, para essa venda_id — a
// lógica provisória que coletava vários venda_id (um por pagamento), avisava "serão emitidas N
// notas" e percorria várias vendas em loop não existe mais.
async function abrirModalBarPagamentoConcluido(comandaId, mesaInfo, resultado={}){
 perguntarCupomVenda({chave:'bar:'+comandaId,vendaId:resultado.venda_id,numeroVenda:resultado.numero_venda,
  resolverVenda:async()=>{const {data,error}=await supabase.from('bar_comandas').select('venda_id').eq('id',comandaId).maybeSingle();if(error)throw error;return data?.venda_id;}});
}

$('btn-bar-pagamento-emitir-nao').addEventListener('click', () => {
  // Escolher "Não emitir" não desfaz pagamento, estoque, liberação de pessoas nem financeiro — a
  // venda já registrada permanece válida normalmente e pode ser emitida depois pela tela Fiscal.
  $('modal-bar-pagamento-concluido').classList.add('hidden');
  barFiscalComandaAtual = null;
  barFiscalVendaIdAtual = null;
});

$('btn-bar-pagamento-emitir-sim').addEventListener('click', async () => {
  if(!barFiscalVendaIdAtual) return;
  const btn = $('btn-bar-pagamento-emitir-sim');
  btn.disabled = true;
  btn.textContent = 'Emitindo...';

  if(await ctgContingenciaAtiva()){      // Migration 041: o modal fica aberto para o operador acompanhar a impressão/confirmação
    try { await ctgFluxoEmitir(barFiscalVendaIdAtual, $('bar-pagamento-concluido-msg')); }
    finally { btn.disabled = false; btn.textContent = 'Sim, emitir nota'; }
    return;
  }
  let mensagem = '';
  let demoraFecharMs = 1800;
  const { data: docs, error } = await supabase.rpc('fiscal_emitir_nota', { p_venda_id: barFiscalVendaIdAtual });
  if(error){
    mensagem = `<div class="msg error">Erro ao preparar emissão: ${error.message}</div>`;
  } else {
    const docNfce = nfceDocParaEmitir(docs);
    if(docNfce){
      const resultado = await chamarEmissaoRealNFCe(docNfce.id);
      mensagem = mensagemResultadoFiscal(resultado);
      // P1: a orientação de consulta precisa ficar visível (não some em 1,8 s).
      if(resultado && resultado.status === 'situacao_desconhecida') demoraFecharMs = 20000;
      if(ctgFalhaTecnicaDoResultado(resultado)){      // Migration 042: o modal fica aberto se a contingência seguir
        $('bar-pagamento-concluido-msg').innerHTML = mensagem;
        const ctgR = await ctgTentarContingenciaPorFalha(docNfce.id, barFiscalVendaIdAtual, $('bar-pagamento-concluido-msg'));
        if(ctgR.acionada){ btn.disabled = false; btn.textContent = 'Sim, emitir nota'; return; }
        mensagem = $('bar-pagamento-concluido-msg').innerHTML;
      }
    }
  }
  $('bar-pagamento-concluido-msg').innerHTML = mensagem;
  btn.disabled = false;
  btn.textContent = 'Sim, emitir nota';

  setTimeout(() => {
    $('modal-bar-pagamento-concluido').classList.add('hidden');
    barFiscalComandaAtual = null;
    barFiscalVendaIdAtual = null;
  }, demoraFecharMs);
});

// ---------- Destino dos Produtos (Bar/Cozinha em massa — requisito #2) ----------
// Carrega TODOS os produtos do catálogo central automaticamente (bar_produtos é 1:1 com
// public.produtos, auto-provisionado pelo gatilho da Migration 017 para todo produto existente ou
// novo) — nunca precisa abrir cadastro produto a produto.
async function carregarBarDestino(){
  $('bar-destino-msg').innerHTML = '';
  const termo = termoSeguro($('bar-destino-busca').value).toLowerCase();
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_produtos')
    .select(`id, produto_id, tipo, destino_operacional, produtos ( nome${recursos.produtoAtivo ? ', ativo' : ''} )`)
    .order('id'));
  if(error){
    $('bar-destino-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  let itens = (data || []).filter(it => it.produtos && it.produtos.ativo !== false).slice().sort((a, b) => (a.produtos ? a.produtos.nome : '').localeCompare(b.produtos ? b.produtos.nome : ''));
  if(termo) itens = itens.filter(it => (it.produtos ? it.produtos.nome : '').toLowerCase().includes(termo));
  // Não manter seleção de produtos inativos ou ausentes da lista.
  const idsVisiveis = new Set(itens.map(it => String(it.produto_id)));
  for(const id of barDestinoSelecionados) if(!idsVisiveis.has(String(id))) barDestinoSelecionados.delete(id);
  barDestinoCache = itens;
  $('bar-destino-empty').classList.toggle('hidden', itens.length > 0);
  $('bar-destino-marcar-todos').checked = false;
  const badgeDestino = d => d === 'bar'
    ? '<span class="status-badge status-destino-bar">BAR</span>'
    : d === 'cozinha'
      ? '<span class="status-badge status-destino-cozinha">COZINHA</span>'
      : '<span class="status-badge status-neutro">NÃO DEFINIDO</span>';
  $('bar-destino-tabela-body').innerHTML = itens.map(it => `
    <tr>
      <td><input type="checkbox" data-destino-marcar="${it.produto_id}" ${barDestinoSelecionados.has(it.produto_id) ? 'checked' : ''} ${it.tipo === 'composto' ? 'disabled title="Destino de um produto composto é sempre definido pelas escolhas no pedido — não é configurado aqui."' : ''}></td>
      <td>${escapeHtml(it.produtos ? it.produtos.nome : '—')}</td>
      <td>${it.tipo === 'composto' ? 'Composto' : 'Simples'}</td>
      <td>${it.tipo === 'composto' ? '<span class="modal-section-hint">definido pelas escolhas</span>' : badgeDestino(it.destino_operacional)}</td>
    </tr>`).join('');
  document.querySelectorAll('[data-destino-marcar]').forEach(chk => chk.addEventListener('change', () => {
    if(chk.checked) barDestinoSelecionados.add(chk.dataset.destinoMarcar);
    else barDestinoSelecionados.delete(chk.dataset.destinoMarcar);
  }));
}
$('bar-destino-busca').addEventListener('input', debounce(() => carregarBarDestino()));
$('bar-destino-marcar-todos').addEventListener('change', (e) => {
  document.querySelectorAll('[data-destino-marcar]:not(:disabled)').forEach(chk => {
    chk.checked = e.target.checked;
    if(e.target.checked) barDestinoSelecionados.add(chk.dataset.destinoMarcar);
    else barDestinoSelecionados.delete(chk.dataset.destinoMarcar);
  });
});

async function aplicarDestinoEmLote(destino){
  if(barDestinoSelecionados.size === 0){
    $('bar-destino-msg').innerHTML = '<div class="msg error">Marque ao menos um produto.</div>';
    return;
  }
  $('bar-destino-msg').innerHTML = '';
  const { data: qtd, error } = await supabase.rpc('bar_produtos_definir_destino_em_lote', {
    p_produto_ids: Array.from(barDestinoSelecionados), p_destino_operacional: destino,
  });
  if(error){
    $('bar-destino-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  barDestinoSelecionados.clear();
  $('bar-destino-msg').innerHTML = `<div class="msg success">${qtd} produto(s) atualizado(s).</div>`;
  await carregarBarDestino();
}
$('btn-bar-destino-definir-bar').addEventListener('click', () => aplicarDestinoEmLote('bar'));
$('btn-bar-destino-definir-cozinha').addEventListener('click', () => aplicarDestinoEmLote('cozinha'));
$('btn-bar-destino-remover').addEventListener('click', () => aplicarDestinoEmLote('sem_destino'));

// ---------- Produtos Compostos (ex-"Produtos do Bar" — requisito #3/#4/#5) ----------
async function carregarBarProdutos(){
  const req = ++barProdutosListaReq;
  const empresaId = await obterEmpresaId();
  $('bar-produtos-msg').innerHTML = '';
  const buscaCompostos = $('bar-produtos-busca');
  // Evita que URLs de cardápio preenchidas pelo navegador apareçam na busca do Módulo Bar.
  if (/^(?:https?:\/\/|.*\/cardapio\.html(?:[?#]|$))/i.test(buscaCompostos.value.trim())) buscaCompostos.value = '';
  const termo = termoSeguro(buscaCompostos.value).toLowerCase();
  const { data, error } = await buscarTodos(() => supabase
    .from('bar_produtos')
    .select('id, produtos ( nome, preco_venda ), bar_produto_grupos ( id, nome )')
    .eq('empresa_id', empresaId)
    .eq('tipo', 'composto')
    .eq('ativo_cardapio', true)
    .order('id'));
  if(req !== barProdutosListaReq) return;
  if(error){
    $('bar-produtos-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  let itens = data || [];
  if(termo) itens = itens.filter(it => (it.produtos ? it.produtos.nome : '').toLowerCase().includes(termo));
  itens.sort((a, b) => (a.produtos ? a.produtos.nome : '').localeCompare(b.produtos ? b.produtos.nome : ''));
  $('bar-produtos-empty').classList.toggle('hidden', itens.length > 0);
  $('bar-produtos-tabela-body').innerHTML = itens.map(it => {
    const grupos = it.bar_produto_grupos || [];
    return `<tr>
      <td>${escapeHtml(it.produtos ? it.produtos.nome : '—')}</td>
      <td>${formatarReais(it.produtos ? it.produtos.preco_venda : 0)}</td>
      <td>${grupos.length > 0 ? escapeHtml(grupos.map(g => g.nome).join(', ')) : '<span class="modal-section-hint">modelo antigo (componentes fixos)</span>'}</td>
      <td><button type="button" class="link-btn" data-editar-produto-bar="${it.id}">Editar</button> | <button type="button" class="link-btn link-btn-perigo" data-excluir-produto-bar="${it.id}">Excluir</button></td>
    </tr>`;
  }).join('');
  document.querySelectorAll('[data-editar-produto-bar]').forEach(btn => btn.addEventListener('click', () => abrirModalProdutoBar(btn.dataset.editarProdutoBar)));
  document.querySelectorAll('[data-excluir-produto-bar]').forEach(btn => btn.addEventListener('click', () => excluirProdutoCompostoBar(btn.dataset.excluirProdutoBar)));
}
async function excluirProdutoCompostoBar(id){
  if(barProdutoExcluindo || !podeAcessarBar('bar_configurar')) return;
  barProdutoExcluindo = true;
  const msg = $('bar-produtos-msg');
  msg.innerHTML = '';
  try {
    const empresaId = await obterEmpresaId();
    const {data: previa, error: erroPrevia} = await supabase.rpc('bar_produto_composto_excluir', {p_id:id,p_confirmar:false});
    if(erroPrevia) throw erroPrevia;
    const dados = previa;
    if(!dados || dados.empresa_id !== empresaId) throw new Error('Produto composto não encontrado nesta empresa.');
    if(empresaId !== await obterEmpresaId() || !podeAcessarBar('bar_configurar')) throw new Error('A sessão mudou. Abra a tela novamente.');
    const confirmou = confirm(`Excluir "${dados.nome}" dos Produtos Compostos?\n\nO composto será desativado no cardápio. O produto original, os grupos e o histórico serão preservados.\n\nReferências encontradas: ${dados.pedidos_itens} item(ns) de pedido, ${dados.escolhas_historicas} escolha(s) histórica(s) e ${dados.dependencias} dependência(s) em outras composições.`);
    if(!confirmou) return;
    if(empresaId !== await obterEmpresaId() || !podeAcessarBar('bar_configurar')) throw new Error('A sessão mudou. Abra a tela novamente.');
    const {data: resultado, error} = await supabase.rpc('bar_produto_composto_excluir', {p_id:id,p_confirmar:true,p_nome_confirmado:dados.nome});
    if(error) throw error;
    if(!resultado || resultado.ativo_cardapio !== false) throw new Error('Não foi possível confirmar a exclusão. Atualize a lista e confira o produto.');
    barProdutosCatalogoCache = null;
    await carregarBarProdutos();
    msg.innerHTML = '<div class="msg success">Produto composto excluído do cardápio por desativação. Cadastro original e histórico preservados.</div>';
  } catch(error){
    msg.innerHTML = `<div class="msg error">Não foi possível excluir: ${escapeHtml(mensagemBancoAcesso(error))}</div>`;
  } finally { barProdutoExcluindo = false; }
}
$('bar-produtos-busca').addEventListener('input', debounce(() => carregarBarProdutos()));
$('btn-novo-produto-bar').addEventListener('click', () => abrirModalProdutoBar(null));

// Catálogo renovado a cada abertura do composto: inclui cadastros feitos sem recarregar a página.
// A origem é produtos; uma linha simples em bar_produtos nunca exclui o produto-base da seleção.
// CORREÇÃO (revisão de segurança pré-produção): o catálogo agora também traz o tipo já configurado
// de cada produto no cardápio do bar (bar_produtos.tipo), para que a lista de opções de um grupo de
// escolha nunca ofereça um item JÁ composto (a ser tratado como componente físico) — evita aninhar
// um composto dentro de outro. O backend (bar_produto_salvar) também bloqueia isso de forma
// definitiva; este filtro é só para não nem oferecer a opção inválida na interface.
async function garantirCatalogoProdutosBar(){
  const empresaId = await obterEmpresaId();
  const [{ data: produtosData, error: erroProdutos }, { data: barData, error: erroBar }] = await Promise.all([
    buscarTodos(() => supabase.from('produtos').select('id, nome, preco_venda' + (recursos.produtoAtivo ? ', ativo' : '')).eq('empresa_id', empresaId).order('nome').order('id'), { tamanhoPagina: 500, maximo: Infinity }),
    buscarTodos(() => supabase.from('bar_produtos').select('produto_id, tipo').eq('empresa_id', empresaId).order('id'), { tamanhoPagina: 500, maximo: Infinity }),
  ]);
  if(erroProdutos || erroBar) throw erroProdutos || erroBar;
  if(empresaId !== await obterEmpresaId()) throw new Error('A empresa da sessão mudou. Abra o cadastro novamente.');
  const tipoPorProduto = new Map((barData || []).map(bp => [bp.produto_id, bp.tipo]));
  return (produtosData || []).map(p => ({
    id: p.id, nome: p.nome, preco_venda: p.preco_venda, ativo: p.ativo !== false,
    tipoBar: tipoPorProduto.get(p.id) || 'simples',
  }));
}

function renderGruposEdicao(){
  const wrap = $('bar-produto-grupos-lista');
  wrap.innerHTML = '';
  barGruposEdicao.forEach((grupo, idxGrupo) => {
    const card = document.createElement('div');
    card.className = 'table-card';
    card.style.padding = '12px';
    card.style.marginBottom = '10px';

    const linhaTopo = document.createElement('div');
    linhaTopo.className = 'field-row';
    const campoNome = document.createElement('div'); campoNome.className = 'field';
    campoNome.innerHTML = '<label>Nome do grupo (ex.: "Escolha o espeto")</label>';
    const inputNome = document.createElement('input');
    inputNome.type = 'text'; inputNome.value = grupo.nome || '';
    inputNome.addEventListener('input', () => { grupo.nome = inputNome.value; });
    campoNome.appendChild(inputNome);

    const campoQtd = document.createElement('div'); campoQtd.className = 'field';
    campoQtd.innerHTML = '<label>Quantidade de escolhas obrigatórias</label>';
    const inputQtd = document.createElement('input');
    inputQtd.type = 'number'; inputQtd.min = '1'; inputQtd.step = '1'; inputQtd.value = grupo.quantidade_escolhas || 1;
    inputQtd.addEventListener('input', () => { grupo.quantidade_escolhas = parseInt(inputQtd.value, 10) || 1; });
    campoQtd.appendChild(inputQtd);

    const btnRemoverGrupo = document.createElement('button');
    btnRemoverGrupo.type = 'button'; btnRemoverGrupo.className = 'link-btn'; btnRemoverGrupo.textContent = 'Remover grupo';
    btnRemoverGrupo.style.alignSelf = 'flex-end';
    btnRemoverGrupo.addEventListener('click', () => { barGruposEdicao.splice(idxGrupo, 1); renderGruposEdicao(); });

    linhaTopo.appendChild(campoNome); linhaTopo.appendChild(campoQtd); linhaTopo.appendChild(btnRemoverGrupo);
    card.appendChild(linhaTopo);

    const rotuloOpcoes = document.createElement('div');
    rotuloOpcoes.className = 'modal-section-hint';
    rotuloOpcoes.style.marginTop = '0';
    rotuloOpcoes.textContent = 'Opções disponíveis neste grupo (marque as que o cliente pode escolher):';
    card.appendChild(rotuloOpcoes);

    const listaOpcoes = document.createElement('div');
    listaOpcoes.className = 'bar-componente-row';
    listaOpcoes.style.flexWrap = 'wrap';
    (barProdutosCatalogoCache || []).forEach(p => {
      const jaSelecionado = grupo.opcoes.some(o => o.produto_id === p.id);
      // Um produto já composto nunca pode virar opção de escolha de outro composto (evita aninhar
      // combos) — não oferece a opção, exceto se por algum motivo já estiver marcada (deixa visível
      // para o dono poder desmarcar; o backend rejeita de qualquer forma se tentar salvar assim).
      if(p.tipoBar === 'composto' && !jaSelecionado) return;
      // Produto inativo não pode virar opção nova; se já estava marcada, fica visível (marcada) para poder ser desmarcada.
      if(!p.ativo && !jaSelecionado) return;
      const lbl = document.createElement('label'); lbl.className = 'chk';
      const chk = document.createElement('input'); chk.type = 'checkbox';
      chk.checked = jaSelecionado;
      chk.addEventListener('change', () => {
        if(chk.checked){
          if(!grupo.opcoes.some(o => o.produto_id === p.id)) grupo.opcoes.push({ produto_id: p.id, ordem: grupo.opcoes.length });
        } else {
          grupo.opcoes = grupo.opcoes.filter(o => o.produto_id !== p.id);
        }
      });
      lbl.appendChild(chk); lbl.appendChild(document.createTextNode(p.nome + (p.ativo ? '' : ' (INATIVO — desmarque)')));
      listaOpcoes.appendChild(lbl);
    });
    card.appendChild(listaOpcoes);
    wrap.appendChild(card);
  });
}
$('btn-bar-produto-add-grupo').addEventListener('click', () => {
  barGruposEdicao.push({ nome: '', quantidade_escolhas: 1, ordem: barGruposEdicao.length, opcoes: [] });
  renderGruposEdicao();
});
$('btn-cancelar-produto-bar').addEventListener('click', () => { ++barProdutoModalReq; $('modal-bar-produto').classList.add('hidden'); });

async function abrirModalProdutoBar(id){
  const req = ++barProdutoModalReq;
  barProdutoBarEditandoId = id;
  barProdutoBaseEditandoId = null;
  barGruposEdicao = [];
  $('bar-produto-msg').innerHTML = '';
  $('form-bar-produto').reset();
  $('bar-produto-titulo').textContent = id ? 'Editar produto composto' : 'Criar produto composto';

  const sel = $('bar-produto-produto');
  sel.disabled = !!id;
  $('bar-produto-busca').disabled = !!id;
  sel.innerHTML = '';
  sel.onchange = null;
  $('bar-produto-busca').oninput = null;
  barProdutosCatalogoCache = null;
  $('bar-produto-busca').value = '';
  $('bar-produto-grupos-lista').innerHTML = '';
  $('bar-produto-preco-atual').textContent = '';
  $('modal-bar-produto').classList.remove('hidden');
  const btnSalvar = $('btn-salvar-produto-bar');
  btnSalvar.disabled = true;
  let catalogo;
  try {
    catalogo = await garantirCatalogoProdutosBar();
  } catch(error){
    if(req === barProdutoModalReq) $('bar-produto-msg').innerHTML = `<div class="msg error">Não foi possível carregar os produtos: ${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  if(req !== barProdutoModalReq) return;
  barProdutosCatalogoCache = catalogo;
  const atualizarPrecoHint = () => {
    const p = catalogo.find(x => x.id === sel.value);
    $('bar-produto-preco-atual').textContent = p ? `Preço final de venda: ${formatarReais(p.preco_venda)} (para alterar nome ou preço, edite em Produtos).` : '';
  };
  const filtrarProdutos = () => {
    const escolhido = sel.value;
    const termo = $('bar-produto-busca').value.trim().toLocaleLowerCase('pt-BR');
    sel.innerHTML = '';
    const encontrados = catalogo.filter(p => p.ativo && p.nome.toLocaleLowerCase('pt-BR').includes(termo));
    const placeholder = document.createElement('option');
    placeholder.value = ''; placeholder.textContent = encontrados.length ? 'Selecione um produto' : 'Nenhum produto encontrado';
    sel.appendChild(placeholder);
    encontrados.forEach(p => { const o = document.createElement('option'); o.value = p.id; o.textContent = p.nome; sel.appendChild(o); });
    sel.value = encontrados.some(p => p.id === escolhido) ? escolhido : '';
    atualizarPrecoHint();
  };
  $('bar-produto-busca').oninput = filtrarProdutos;
  filtrarProdutos();
  sel.onchange = atualizarPrecoHint;

  if(id){
    const { data: bp, error: errBp } = await supabase
      .from('bar_produtos')
      .select('id, produto_id, bar_produto_grupos ( id, nome, quantidade_escolhas, ordem, bar_produto_grupo_opcoes ( produto_id, ordem ) )')
      .eq('empresa_id', await obterEmpresaId()).eq('id', id).single();
    if(req !== barProdutoModalReq) return;
    if(errBp || !bp){
      $('bar-produto-msg').innerHTML = '<div class="msg error">Produto composto não encontrado.</div>';
      return;
    } else {
      barProdutoBaseEditandoId = bp.produto_id;
      if(![...sel.options].some(o => o.value === bp.produto_id)){   // produto-base já inativo: mantém visível para edição
        const inat = catalogo.find(x => x.id === bp.produto_id);
        if(inat){ const o = document.createElement('option'); o.value = inat.id; o.textContent = inat.nome + ' (INATIVO)'; sel.appendChild(o); }
      }
      sel.value = bp.produto_id;
      barGruposEdicao = (bp.bar_produto_grupos || [])
        .slice().sort((a, b) => (a.ordem || 0) - (b.ordem || 0))
        .map(g => ({
          nome: g.nome, quantidade_escolhas: g.quantidade_escolhas, ordem: g.ordem,
          opcoes: (g.bar_produto_grupo_opcoes || []).slice().sort((a, b) => (a.ordem || 0) - (b.ordem || 0)).map(o => ({ produto_id: o.produto_id, ordem: o.ordem })),
        }));
      if(barGruposEdicao.length === 0){
        $('bar-produto-msg').innerHTML = '<div class="msg error">Este item usa o modelo antigo de componentes fixos (Migration 016). Salvar aqui agora o converte para grupos de escolha — monte ao menos um grupo abaixo antes de salvar.</div>';
      }
    }
  }
  atualizarPrecoHint();
  renderGruposEdicao();
  btnSalvar.disabled = false;
  $('modal-bar-produto').classList.remove('hidden');
}

$('form-bar-produto').addEventListener('submit', async (e) => {
  e.preventDefault();
  if(barProdutoSalvando || $('btn-salvar-produto-bar').disabled || !podeAcessarBar('bar_configurar')) return;
  const produtoId = $('bar-produto-produto').value;
  if(!produtoId){ $('bar-produto-msg').innerHTML = '<div class="msg error">Selecione um produto do catálogo.</div>'; return; }
  if(barGruposEdicao.length === 0){
    $('bar-produto-msg').innerHTML = '<div class="msg error">Adicione ao menos um grupo de escolha (ex.: "Escolha o espeto").</div>';
    return;
  }
  for(const g of barGruposEdicao){
    if(!g.nome || !g.nome.trim()){
      $('bar-produto-msg').innerHTML = '<div class="msg error">Todo grupo precisa de um nome.</div>';
      return;
    }
    if(g.opcoes.length === 0){
      $('bar-produto-msg').innerHTML = `<div class="msg error">O grupo "${escapeHtml(g.nome)}" precisa de ao menos uma opção.</div>`;
      return;
    }
    if((g.quantidade_escolhas || 1) > g.opcoes.length){
      $('bar-produto-msg').innerHTML = `<div class="msg error">O grupo "${escapeHtml(g.nome)}" pede mais escolhas do que opções cadastradas.</div>`;
      return;
    }
  }
  const btn = $('btn-salvar-produto-bar');
  const req = barProdutoModalReq;
  const editandoId = barProdutoBarEditandoId;
  if(editandoId && produtoId !== barProdutoBaseEditandoId){
    $('bar-produto-msg').innerHTML = '<div class="msg error">O produto-base não pode ser trocado durante a edição. Use Criar produto composto para configurar outro produto.</div>';
    return;
  }
  const grupos = barGruposEdicao.map((g, idx) => ({
    nome:g.nome.trim(), quantidade_escolhas:g.quantidade_escolhas || 1, ordem:idx,
    opcoes:g.opcoes.map((o,i) => ({produto_id:o.produto_id,ordem:i})),
  }));
  barProdutoSalvando = true;
  btn.disabled = true; btn.textContent = 'Salvando...';
  try {
    const empresaId = await obterEmpresaId();
    const {data: vinculo, error: erroVinculo} = await supabase.from('bar_produtos')
      .select('id, produto_id, tipo').eq('empresa_id', empresaId).eq('produto_id', produtoId).maybeSingle();
    if(erroVinculo) throw erroVinculo;
    if(req !== barProdutoModalReq) return;
    if(editandoId && vinculo?.id !== editandoId) throw new Error('A configuração do produto mudou. Reabra o cadastro antes de salvar.');
    if(empresaId !== await obterEmpresaId()) throw new Error('A empresa da sessão mudou. Abra o cadastro novamente.');
    const { error } = await supabase.rpc('bar_produto_salvar', {
      p_id: vinculo?.id || null,
      p_produto_id: produtoId,
      p_tipo: 'composto',
      p_destino_operacional: 'sem_destino',
      p_ativo_cardapio: true,
      p_componentes: null,
      p_grupos: grupos,
    });
    if(error) throw error;
    if(req !== barProdutoModalReq) return;
    barProdutosCatalogoCache = null;
    $('modal-bar-produto').classList.add('hidden');
    await carregarBarProdutos();
  } catch(error){
    if(req === barProdutoModalReq) $('bar-produto-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
  } finally {
    barProdutoSalvando = false;
    if(req === barProdutoModalReq){ btn.disabled = false; btn.textContent = 'Salvar'; }
  }
});

// ---------- Garçons (Fase 4 — Migration 020) ----------
// Tela simples (nome + ações) sobre public.perfis: um garçom é um funcionário comum, com o trio
// fixo de permissões bar_visualizar/bar_mesas/bar_pedidos. "Excluir" nunca apaga nada — é
// desativação lógica (bar_garcom_excluir só marca perfis.ativo=false), por isso o garçom some
// desta lista mas o nome continua resolvendo normalmente em "Lançado por" (bar_funcionarios_nomes)
// e nos relatórios do Bar.
let barGarcons = [];
let barGarcomEditandoId = null;

async function carregarBarGarcons(){
  $('bar-garcons-msg').innerHTML = '';
  const { data, error } = await supabase.rpc('bar_garcons_listar');
  if(error){
    $('bar-garcons-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  barGarcons = data || [];
  renderBarGarcons();
}

function renderBarGarcons(){
  $('bar-garcons-empty').classList.toggle('hidden', barGarcons.length > 0);
  $('bar-garcons-tabela-body').innerHTML = barGarcons.map(g => `
    <tr>
      <td>${escapeHtml(g.nome)}</td>
      <td>${g.usuario ? escapeHtml(g.usuario) : '<span style="color:#9AA0AC;">—</span>'}</td>
      <td>
        <button type="button" class="link-btn" data-acao="editar" data-id="${g.id}">Editar</button>
        &nbsp;|&nbsp;
        <button type="button" class="link-btn" data-acao="excluir" data-id="${g.id}">Excluir</button>
      </td>
    </tr>
  `).join('');
}

function abrirModalGarcom(g){
  barGarcomEditandoId = g ? g.id : null;
  $('garcom-id').value = g ? g.id : '';
  $('garcom-msg').innerHTML = '';
  $('modal-garcom-titulo').textContent = g ? 'Editar garçom' : 'Cadastrar garçom';
  $('garcom-nome').value = g ? g.nome : '';
  // Garçom antigo (anterior à Fase 5) pode não ter usuario ainda — campo fica em branco e passa a
  // ser obrigatório preencher para salvar a edição (não mexemos nele sozinhos, sem o proprietário
  // editar e confirmar explicitamente).
  $('garcom-usuario').value = g && g.usuario ? g.usuario : '';
  $('garcom-senha').value = '';
  $('garcom-senha-confirmar').value = '';
  $('garcom-senha-rotulo').textContent = g ? 'Nova senha (opcional)' : 'Senha';
  $('garcom-senha-confirmar-rotulo').textContent = g ? 'Confirmar nova senha' : 'Confirmar senha';
  $('garcom-senha-dica').textContent = g
    ? 'Preencha só se quiser trocar a senha deste garçom.'
    : 'Entregue esta senha ao garçom.';
  $('btn-garcom-salvar').textContent = g ? 'Salvar' : 'Cadastrar';
  $('modal-garcom').classList.remove('hidden');
  setTimeout(() => $('garcom-nome').focus(), 0);
}
function fecharModalGarcom(){ $('modal-garcom').classList.add('hidden'); }

$('btn-novo-garcom').addEventListener('click', () => abrirModalGarcom(null));
$('btn-garcom-cancelar').addEventListener('click', fecharModalGarcom);
$('btn-garcom-gerar-senha').addEventListener('click', () => { $('garcom-senha').value = gerarSenhaAleatoria(); });

$('bar-garcons-tabela-body').addEventListener('click', async (e) => {
  const btn = e.target.closest('button[data-acao]');
  if(!btn) return;
  const id = btn.dataset.id;
  const garcom = barGarcons.find(g => g.id === id);
  if(!garcom) return;
  if(btn.dataset.acao === 'editar'){
    abrirModalGarcom(garcom);
    return;
  }
  // Excluir = desativação lógica (bar_garcom_excluir). O histórico de pedidos dele permanece
  // intacto — só perde o acesso e sai desta lista.
  if(!confirm(`Excluir o garçom "${garcom.nome}"? Ele não conseguirá mais entrar, mas os pedidos já lançados por ele continuam no histórico normalmente.`)) return;
  btn.disabled = true;
  const { error } = await supabase.rpc('bar_garcom_excluir', { p_id: id });
  if(error){
    $('bar-garcons-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    btn.disabled = false;
    return;
  }
  $('bar-garcons-msg').innerHTML = '<div class="msg success">Garçom excluído.</div>';
  await carregarBarGarcons();
});

// Mesmo formato exigido pela constraint perfis_usuario_formato_ck (Migration 021): sem espaços,
// de 2 a 60 caracteres. A checagem de unicidade em si é sempre feita pelo banco (dentro da mesma
// empresa) — aqui é só validação de formato, para dar um erro claro antes de chamar o servidor.
const USUARIO_GARCOM_RE = /^\S{2,60}$/;

$('form-garcom').addEventListener('submit', async (e) => {
  e.preventDefault();
  $('garcom-msg').innerHTML = '';
  const id = $('garcom-id').value;
  const nome = $('garcom-nome').value.trim();
  // Normalizado aqui (trim + minúsculas) do mesmo jeito que o banco normaliza — assim o que
  // aparece na tela depois de salvar já é exatamente o que foi gravado.
  const usuario = $('garcom-usuario').value.trim().toLowerCase();
  const senha = $('garcom-senha').value;
  const senhaConfirmar = $('garcom-senha-confirmar').value;

  if(nome.length < 2){ $('garcom-msg').innerHTML = '<div class="msg error">Informe o nome do garçom.</div>'; return; }
  if(!USUARIO_GARCOM_RE.test(usuario)){
    $('garcom-msg').innerHTML = '<div class="msg error">Informe um usuário sem espaços, de 2 a 60 caracteres.</div>';
    return;
  }
  // Checagem local idêntica à da Edge Function para o garçom (validarSenha: 6 a 18 caracteres) —
  // usa seu próprio limite em vez de senhaValida()/MSG_SENHA (que são de 5 a 18, reaproveitados
  // pela tela geral de Usuários e Acessos e não alterados por esta correção).
  const MSG_SENHA_GARCOM = 'Use uma senha de 6 a 18 caracteres.';
  const senhaValidaGarcom = (s) => typeof s === 'string' && s.length >= 6 && s.length <= 18;
  if(!id){
    if(!senhaValidaGarcom(senha)){ $('garcom-msg').innerHTML = `<div class="msg error">${MSG_SENHA_GARCOM}</div>`; return; }
  } else if(senha && !senhaValidaGarcom(senha)){
    $('garcom-msg').innerHTML = `<div class="msg error">${MSG_SENHA_GARCOM}</div>`; return;
  }
  if(senha && senha !== senhaConfirmar){
    $('garcom-msg').innerHTML = '<div class="msg error">As senhas não coincidem.</div>';
    return;
  }

  const btn = $('btn-garcom-salvar');
  btn.disabled = true; btn.textContent = 'Salvando...';
  try {
    if(!id){
      const { data, error } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'criar_garcom', nome, usuario, senha } });
      if(error || !data || data.ok !== true){ $('garcom-msg').innerHTML = `<div class="msg error">${escapeHtml(await mensagemErroFuncao(error, data))}</div>`; return; }
    } else {
      const { error } = await supabase.rpc('bar_garcom_atualizar', { p_id: id, p_nome: nome, p_usuario: usuario });
      if(error){ $('garcom-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`; return; }
      if(senha){
        const { data, error: errSenha } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'redefinir_senha_garcom', usuario_id: id, senha } });
        if(errSenha || !data || data.ok !== true){
          $('garcom-msg').innerHTML = `<div class="msg error">Os dados foram salvos, mas a senha não foi trocada: ${escapeHtml(await mensagemErroFuncao(errSenha, data))}</div>`;
          await carregarBarGarcons();
          return;
        }
      }
    }
    fecharModalGarcom();
    $('bar-garcons-msg').innerHTML = `<div class="msg success">${id ? 'Garçom atualizado.' : 'Garçom cadastrado. Entregue a senha a ele.'}</div>`;
    await carregarBarGarcons();
  } finally {
    btn.disabled = false; btn.textContent = id ? 'Salvar' : 'Cadastrar';
  }
});

// ---------- Configurar mesas (Migration 018) ----------
// Fase 3: era um modal aberto por um botão dentro de "Mesas"; agora vive dentro de
// Bar → Configurações → Mesas (a mesma sub-aba interna, sem modal). Reaproveita
// bar_configurar_mesas e a tabela bar_configuracoes sem nenhuma alteração: mesma validação de
// sempre (bloqueia redução abaixo da quantidade de mesas ocupadas), nunca uma quantidade
// fixa/hardcoded no frontend. As mesmas bar_mesas usadas pelo Mini PDV e pelo Florest Garçom
// continuam sendo as únicas — nenhum cadastro de mesas paralelo.
//
// As RPCs de relatório da Migration 017 (bar_relatorio_itens_comerciais,
// bar_relatorio_produtos_fisicos_consumidos) continuam intactas no banco — só a tela dedicada a
// elas foi removida daqui, para reaparecerem futuramente num módulo geral de Relatórios do ERP.
async function carregarBarConfigMesas(){
  $('bar-config-mesas-msg').innerHTML = '';
  const { data, error } = await supabase.from('bar_configuracoes').select('*').maybeSingle();
  if(error){
    $('bar-config-mesas-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
  }
  $('bar-config-mesas-quantidade').value = data ? data.quantidade_mesas : 0;
  $('bar-config-mesas-taxa').value = data ? data.taxa_servico_padrao_percentual : 0;
}
$('btn-bar-config-mesas-salvar').addEventListener('click', async () => {
  const quantidade = parseInt($('bar-config-mesas-quantidade').value, 10);
  const taxa = parseFloat($('bar-config-mesas-taxa').value);
  if(isNaN(quantidade) || quantidade < 0){
    $('bar-config-mesas-msg').innerHTML = '<div class="msg error">Informe uma quantidade de mesas válida.</div>';
    return;
  }
  const btn = $('btn-bar-config-mesas-salvar');
  btn.disabled = true; btn.textContent = 'Salvando...';
  const { error } = await supabase.rpc('bar_configurar_mesas', {
    p_quantidade: quantidade,
    p_taxa_servico_padrao_percentual: isNaN(taxa) ? null : taxa,
  });
  btn.disabled = false; btn.textContent = 'Salvar configuração';
  if(error){
    $('bar-config-mesas-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  $('bar-config-mesas-msg').innerHTML = '<div class="msg success">Configuração salva.</div>';
  await carregarBarMesas();
});

// Cancelar pedido inteiro usa a mesma autorização, inclusive tickets de cozinha e bar.
document.addEventListener('click',async e=>{
  const b=e.target.closest('[data-florest-cancelar-pedido]');if(!b)return;
  const d=await florestDialog('Cancelar pedido inteiro','<label>Motivo<textarea name="motivo" minlength="3" maxlength="500" required></textarea></label>','Solicitar autorização');
  if(!d)return;b.disabled=true;
  const r=await florestCancelarComAutorizacao('bar_pedido_cancelar',b.dataset.florestCancelarPedido,d.motivo.trim());b.disabled=false;
  if(r.error){$('bar-mesa-msg').innerHTML=`<div class="msg error">${escapeHtml(r.error.message)}</div>`;return;}
  await atualizarSaldoEItensMesa();await carregarBarMesas();
});

// Histórico do Bar: permissões independentes, sem emissão fiscal automática.
const barHistoricoEstado={offset:0,seq:0,ocupado:false};
function barHistoricoPode(k){return podeAcessarBar(k);}
function barHistoricoErro(e){return mensagemBancoAcesso(e)||e?.message||'Não foi possível concluir. Atualize e tente novamente.';}
async function barHistoricoRpc(nome,args={}){
  const r=await supabase.rpc(nome,args);
  if(r.error)throw r.error;
  return r.data;
}
async function barClientesConsultar(busca=''){
  return await barHistoricoRpc('bar_clientes_nota_prazo',{p_busca:busca,p_offset:0})||[];
}
let barNotaClientesSeq=0;
async function carregarClientesNotaPrazo(){
  const seq=++barNotaClientesSeq,sel=$('bar-nota-prazo-cliente'),msg=$('bar-nota-prazo-msg');
  sel.disabled=true;sel.innerHTML='<option value="">Carregando clientes...</option>';
  $('bar-nota-prazo-confirmar').disabled=true;msg.textContent='';
  try{
    const clientes=await barClientesConsultar($('bar-nota-prazo-busca').value.trim());
    if(seq!==barNotaClientesSeq)return;
    sel.innerHTML='<option value="">'+(clientes.length?'Selecione um cliente':'Nenhum cliente encontrado')+'</option>'+clientes.map(c=>`<option value="${escapeHtml(c.id)}">${escapeHtml(c.nome)}</option>`).join('');
    if(clientes.length===200)msg.textContent='Mostrando os primeiros 200 clientes. Refine a busca pelo nome.';
    sel.disabled=!clientes.length;$('bar-nota-prazo-confirmar').disabled=!clientes.length;
  }catch(e){
    if(seq!==barNotaClientesSeq)return;
    sel.innerHTML='<option value="">Falha ao carregar clientes</option>';
    msg.textContent=barHistoricoErro(e)+' Use “Buscar clientes” para tentar novamente.';
  }
}
$('bar-nota-prazo-buscar').onclick=carregarClientesNotaPrazo;
$('bar-nota-prazo-busca').addEventListener('keydown',e=>{if(e.key==='Enter'){e.preventDefault();carregarClientesNotaPrazo();}});

function barHistoricoFiscalTexto(docs){
  return (docs||[]).filter(d=>d.status!=='nao_emitida').map(d=>`${(d.tipo_documento||'').toUpperCase()} ${d.numero||'—'} · série ${d.serie||'—'} · ${d.status||'—'}`).join(' | ')||'—';
}
async function carregarBarHistorico(){
  if(!barHistoricoPode('bar_historico_consultar')){$('bar-historico-msg').textContent='Sem permissão para consultar o histórico.';return;}
  const seq=++barHistoricoEstado.seq,form=$('bar-historico-filtros'),f=new FormData(form),body=$('bar-historico-body');
  $('bar-historico-msg').textContent='Consultando vendas...';body.replaceChildren();
  try{
    const rows=await barHistoricoRpc('bar_historico_pesquisar',{
      p_numero:f.get('numero')||null,p_mesa:f.get('mesa')||null,p_cliente:f.get('cliente')||'',
      p_inicio:f.get('inicio')||null,p_fim:f.get('fim')||null,p_status:f.get('status')||'',p_offset:barHistoricoEstado.offset
    });
    if(seq!==barHistoricoEstado.seq)return;
    for(const v of rows||[]){
      const tr=document.createElement('tr');
      tr.innerHTML=`<td>${escapeHtml(String(v.numero_venda))}</td><td>${escapeHtml(new Date(v.criado_em).toLocaleString('pt-BR'))}</td><td>${escapeHtml(String(v.mesa_numero??'—'))}</td><td>${escapeHtml(v.cliente_nome||'—')}</td><td>${formatarReais(v.total)}</td><td>${escapeHtml(v.situacao)}</td><td>${escapeHtml(barHistoricoFiscalTexto(v.documentos))}</td><td></td>`;
      if(barHistoricoPode('bar_historico_detalhar')){const b=document.createElement('button');b.type='button';b.className='link-btn';b.textContent='Detalhes';b.onclick=()=>barHistoricoDetalhar(v.id);tr.lastElementChild.append(b);}
      body.append(tr);
    }
    $('bar-historico-msg').textContent=rows?.length?`Vendas ${barHistoricoEstado.offset+1} a ${barHistoricoEstado.offset+rows.length}.`:'Nenhuma venda encontrada.';
    $('bar-historico-anterior').disabled=barHistoricoEstado.offset===0;$('bar-historico-proxima').disabled=(rows?.length||0)<50;
  }catch(e){if(seq===barHistoricoEstado.seq)$('bar-historico-msg').textContent=barHistoricoErro(e);}
}
$('bar-historico-filtros').onsubmit=e=>{e.preventDefault();barHistoricoEstado.offset=0;carregarBarHistorico();};
$('bar-historico-anterior').onclick=()=>{barHistoricoEstado.offset=Math.max(0,barHistoricoEstado.offset-50);carregarBarHistorico();};
$('bar-historico-proxima').onclick=()=>{barHistoricoEstado.offset+=50;carregarBarHistorico();};
const barHistoricoTentativas=new Map();
async function barHistoricoMutacao(nome,args){
  // Persiste a mesma chave por usuário e conteúdo para recuperar resposta perdida após recarga.
  const content=JSON.stringify([acesso.userId,nome,args]),storageKey='florest-bar-operacao:'+content;
  let key=barHistoricoTentativas.get(content);
  try{key=key||sessionStorage.getItem(storageKey);}catch{}
  key=key||novaChaveUuid();barHistoricoTentativas.set(content,key);
  try{sessionStorage.setItem(storageKey,key);}catch{}
  const data=await barHistoricoRpc(nome,{...args,p_idempotencia:key});
  barHistoricoTentativas.delete(content);try{sessionStorage.removeItem(storageKey);}catch{}
  return data;
}
async function barHistoricoDetalhar(id){
  if(!barHistoricoPode('bar_historico_detalhar'))return;
  if(barHistoricoEstado.ocupado)return;barHistoricoEstado.ocupado=true;
  try{
    const d=await barHistoricoRpc('florest_venda_detalhar',{p_venda:id}),v=d.venda,c=d.comanda;
    const bloqueio=!!d.fiscal_bloqueado||(d.documentos||[]).length>0,acoes=['<option value="consulta">Somente consulta</option>'];
    if(!v.cancelada_em&&!bloqueio&&barHistoricoPode('bar_venda_editar'))acoes.push('<option value="editar">Editar e voltar para a mesa</option>');
    if(!v.cancelada_em&&c?.status==='fechada'&&(barHistoricoPode('bar_caixa')||podeAcessar('pdv')||podeAcessar('configuracoes')))acoes.push('<option value="reimprimir">Reimprimir comprovante</option>');
    for(const doc of d.documentos||[])acoes.push(`<option value="doc:${escapeHtml(doc.id)}">Documento ${(doc.tipo_documento||'').toUpperCase()} ${escapeHtml(doc.numero||'—')} · ${escapeHtml(doc.status)}</option>`);
    let html=`<p>Mesa ${escapeHtml(String(c?.mesa_numero??'—'))} · ${escapeHtml(new Date(v.criado_em).toLocaleString('pt-BR'))} · Responsável: ${escapeHtml(d.responsavel_nome||'—')}</p><p>Cliente: ${escapeHtml(d.cliente_nome||'—')} · Pagamento: ${escapeHtml(v.forma_pagamento)} · ${v.cancelada_em?'Cancelada':c?.status==='aberta'?'Em aberto':'Concluída'}</p><p>Total: <strong>${formatarReais(v.total)}</strong> · Desconto: ${formatarReais(c?.desconto||0)} · Acréscimo: ${formatarReais(c?.acrescimo||0)} · Taxa: ${formatarReais(c?.taxa_servico||0)}</p>`;
    html+='<table><thead><tr><th>Produto/serviço</th><th>Quantidade</th><th>Valor</th><th>Subtotal</th></tr></thead><tbody>'+(d.itens||[]).map(i=>`<tr><td>${escapeHtml(i.nome)}</td><td>${escapeHtml(String(i.quantidade))}</td><td>${formatarReais(i.preco_unitario)}</td><td>${formatarReais(i.subtotal)}</td></tr>`).join('')+'</tbody></table>';
    html+='<h4>Pagamentos</h4>'+(d.pagamentos||[]).map(p=>`<p>${escapeHtml(p.forma_pagamento)}: ${formatarReais(p.valor)}${p.estornado?' (estornado)':''}</p>`).join('');
    html+=await mpClosedHistory('bar',c?.id);
    html+='<h4>Contas a receber</h4>'+(d.titulos||[]).map(t=>`<p>${escapeHtml(t.status)} · Original ${formatarReais(t.valor_original)} · Saldo ${formatarReais(t.saldo_aberto)} · Vencimento ${escapeHtml(t.vencimento)}</p>`).join('');
    html+='<h4>Documentos fiscais</h4><p>'+escapeHtml(barHistoricoFiscalTexto(d.documentos))+'</p>';
    if(bloqueio)html+='<p class="msg error">Documento fiscal vinculado: reabertura bloqueada. Utilize somente consulta e o procedimento fiscal próprio.</p>';
    html+='<label>Ação<select name="acao">'+acoes.join('')+'</select></label>';
    if(acoes.some(a=>a.includes('value="editar"')))html+='<label>Motivo para editar e voltar para a mesa<textarea name="motivo" maxlength="200" placeholder="Preencha ao escolher Editar e voltar para a mesa"></textarea></label><p>A reabertura preserva produtos e pagamentos e exige caixa original aberto, mesa original disponível e ausência de impedimento fiscal. O botão Continuar abre a mesa após a confirmação do banco.</p>';
    let reabertura=null;
    const choice=await florestDialog('Venda nº '+v.numero_venda,html,'Continuar',async valores=>{
      if(valores.acao==='editar')await barHistoricoEditar(d,valores.motivo,reabertura,r=>{reabertura=r;});
      if(valores.acao==='reimprimir'){
        const r=await barHistoricoRpc('impressao_recibo_venda_enfileirar',{p_venda_id:v.id,p_reimpressao:true});
        if(!r?.ok)throw Error('Não foi possível solicitar a reimpressão do comprovante.');
        if(r.impressora_configurada===false)throw Error('Comprovante registrado na fila, mas não há impressora configurada para o Caixa. Confira Configurações > Impressoras.');
      }
    });if(!choice||choice.acao==='consulta')return;
    if(choice.acao==='reimprimir'){$('bar-historico-msg').textContent='Comprovante não fiscal enviado à fila da impressora do Caixa. Aguarde a impressão pelo Florest Print Agent.';return;}
    if(choice.acao.startsWith('doc:')){await barHistoricoDocumento(choice.acao.slice(4));return;}
    if(choice.acao==='editar')return;
    await carregarBarHistorico();
  }catch(e){alert(barHistoricoErro(e));}
  finally{barHistoricoEstado.ocupado=false;}
}
// Fluxo exclusivo de reedição do Histórico do Bar. O servidor decide elegibilidade e saldo.
let barReaberturaAtual=null;
async function barReaberturaConsultar(){
 const id=barComandaAtualId;if(!id){barReaberturaAtual=null;return;}
 const {data,error}=await barLer(supabase.rpc('bar_historico_mesa_editar',{p_comanda_id:id,p_acao:'contexto'}));
 if(id!==barComandaAtualId)return;
 if(error){barReaberturaAtual=null;throw error;}
 barReaberturaAtual=data?.ativa?{...data,comanda_id:id}:null;
}
async function barReaberturaOperar(acao,dados,motivo){
 const atual=barReaberturaAtual;if(!atual?.ativa)throw Error('Atualize a mesa antes de continuar.');
 return barHistoricoMutacao('bar_historico_mesa_editar',{p_comanda_id:atual.comanda_id,p_acao:acao,p_dados:{...dados,versao:atual.versao},p_motivo:motivo});
}
function barReaberturaAjustesFechamento(){
 if(!barMesaAjustesTocados)return {};
 const dados={};
 for(const [chave,id] of [['desconto','bar-mesa-desconto'],['acrescimo','bar-mesa-acrescimo'],['taxa_servico','bar-mesa-taxa']]){
  const campo=$(id),valor=Number(campo.value||0);
  if(!campo.checkValidity()||!Number.isFinite(valor)||valor<0||Math.abs(valor*100-Math.round(valor*100))>1e-7)throw Error('Confira os ajustes: informe valores não negativos com até duas casas decimais.');
  dados[chave]=Math.round(valor*100)/100;
 }
 return dados;
}
function barReaberturaPainel(){
 let panel=$('bar-reabertura-painel');if(!panel){panel=document.createElement('div');panel.id='bar-reabertura-painel';$('bar-mesa-titulo').after(panel);}
 panel.replaceChildren();panel.hidden=!barReaberturaAtual?.ativa;if(panel.hidden)return;
 const msg=document.createElement('p');msg.textContent='Venda reaberta: recebimentos anteriores preservados. Ajustes exigem motivo e caixa original aberto.';panel.append(msg);
 const close=document.createElement('button');close.type='button';close.className='btn-secondary';close.textContent='Concluir edição e fechar mesa';
 close.onclick=async()=>{close.disabled=true;try{const d=await florestDialog('Concluir edição','<p>A conta deve estar quitada. O número original da venda será mantido.</p><label>Motivo<textarea name="motivo" minlength="3" maxlength="200" required></textarea></label>','Fechar mesa');if(!d)return;const ajustes=barReaberturaAjustesFechamento();const comanda=barComandaAtualId;const r=await barReaberturaOperar('fechar',ajustes,d.motivo.trim());barMesaAjustesTocados=false;await abrirModalBarPagamentoConcluido(comanda,{numero:barMesaAtual.numero},{venda_id:r.venda_id});$('modal-bar-mesa').classList.add('hidden');barComandaAtualId=null;barReaberturaAtual=null;await carregarBarMesas();}catch(e){$('bar-mesa-msg').textContent=barHistoricoErro(e);}finally{close.disabled=false;}};
 panel.append(close);
}
async function barReaberturaQuantidade(itemId,quantidade){
 try{
 const f=await florestDialog('Editar quantidade / cancelar','<p>Informe zero para cancelar. O estoque será ajustado somente pela diferença comprovada nas baixas deste item. Se houver pagamento excedente, estorne primeiro o recebimento correspondente.</p><label>Nova quantidade<input type="number" name="quantidade" min="0" max="100000" step="0.0001" value="'+escapeHtml(String(quantidade))+'" required></label><label>Motivo<textarea name="motivo" minlength="3" maxlength="200" required></textarea></label>','Salvar alteração');
 if(!f)return;await barReaberturaOperar('quantidade',{item_id:itemId,quantidade:Number(f.quantidade)},f.motivo.trim());
 await atualizarSaldoEItensMesa();if(barSubViewAtual==='mesas')await carregarBarMesas();
 }catch(e){$('bar-mesa-msg').textContent=barHistoricoErro(e);}
}
async function barReaberturaEstornar(pagamentoId,motivo){
 try{
 const {data,error}=await supabase.rpc('bar_comanda_pagamentos_listar',{p_comanda_id:barComandaAtualId});if(error)throw error;
 const p=(data||[]).find(x=>x.id===pagamentoId&&!x.estornado);if(!p)throw Error('Recebimento indisponível. Atualize a mesa.');
 const formas=(p.bar_pagamentos_formas||[]).map(x=>escapeHtml(x.forma_pagamento)+' '+formatarReais(x.valor)).join(' + ');
 const f=await florestDialog('Estornar recebimento integral','<p>Valor: '+formatarReais(p.total)+' · '+formas+'</p><p>Este estorno abrange todas as formas deste recebimento. Os demais recebimentos permanecem válidos. O registro interno não realiza devolução de Pix ou cartão.</p><label>Confirme o valor integral<input name="valor" type="number" min="0.01" step="0.01" required></label>','Confirmar estorno');
 if(!f)return{error:{message:'Estorno não confirmado.'}};
 await barReaberturaOperar('estornar_pagamento',{pagamento_id:pagamentoId,valor_confirmado:Number(f.valor)},motivo);return{error:null};
 }catch(error){return{error};}
}
async function barHistoricoEditar(d,motivo,retorno=null,confirmada=()=>{}){
 const c=d.comanda;if(!c?.id)throw Error('Comanda original não identificada.');
 const empresaId=await obterEmpresaId();
 if(!retorno && (typeof motivo!=='string'||motivo.trim().length<3||motivo.trim().length>200))throw Error('Informe o motivo da reabertura (3 a 200 caracteres).');
 const r=retorno||await barHistoricoMutacao('bar_historico_mesa_editar',{p_comanda_id:c.id,p_acao:'reabrir',p_dados:{},p_motivo:motivo.trim()});
 if(!r?.ok||!r.mesa_id||r.comanda_id!==c.id)throw Error('Resposta de reabertura incompleta. Confira o histórico antes de repetir.');
 confirmada(r); // Se só o carregamento falhar, repetir Continuar recupera a mesa sem outra mutação.
 if(await obterEmpresaId()!==empresaId)throw Error('A empresa da sessão mudou. Atualize os dados.');
 const {data:mesa,error}=await supabase.from('bar_mesas').select('*').eq('empresa_id',empresaId).eq('id',r.mesa_id).single();if(error)throw error;
 if(!mesa||mesa.status!=='ocupada'||mesa.comanda_atual_id!==c.id)throw Error('A reabertura foi registrada, mas o vínculo da mesa não foi confirmado. Atualize os dados antes de continuar.');
 await abrirSubViewBar('mesas');
 if(barSubViewAtual!=='mesas')throw Error('Sem acesso à tela de mesas. A reabertura foi registrada; confira as permissões.');
 await abrirModalMesa(mesa);
 if(barComandaAtualId!==c.id)throw Error('Não foi possível carregar a comanda reaberta. Clique em Continuar para recuperar.');
}

async function barHistoricoDocumento(id){
  const d=await barHistoricoRpc('bar_historico_documento',{p_documento:id});
  let opts='<option value="consulta">Somente consulta</option>';
  if(d.xml_conteudo||d.xml_url)opts+='<option value="xml">Consultar / baixar XML existente</option>';
  if(d.pdf_conteudo||d.pdf_url||(d.tipo_documento==='nfce'&&d.xml_conteudo))opts+='<option value="danfe">Abrir DANFE / PDF existente</option>';
  const f=await florestDialog('Documento fiscal '+(d.numero||'—'),`<p>${escapeHtml(d.tipo_documento)} · Série ${escapeHtml(d.serie||'—')} · ${escapeHtml(d.status)}</p><p>Chave: ${escapeHtml(d.chave_acesso||'—')}</p><p>Protocolo: ${escapeHtml(d.protocolo||'—')}</p><label>Ação<select name="acao">${opts}</select></label>`,'Continuar');if(!f)return;
  if(f.acao==='danfe'){if(!nfceImprimirDocumento(d).ok)alert('DANFE/PDF indisponível para este documento.');}
  if(f.acao==='xml'){
    if(d.xml_conteudo){const xml=nfceDecodificarXml(d.xml_conteudo);if(!xml)throw Error('XML indisponível.');const a=document.createElement('a'),url=URL.createObjectURL(new Blob([xml],{type:'application/xml'}));a.href=url;a.download='documento-'+(d.numero||id)+'.xml';a.click();setTimeout(()=>URL.revokeObjectURL(url),1000);}
    else if(d.xml_url){const url=new URL(d.xml_url);if(!['https:','http:'].includes(url.protocol))throw Error('URL de XML inválida.');window.open(url.href,'_blank','noopener,noreferrer');}
  }
}

async function florestHistorico(){
  if(acesso.papel!=='proprietario'){alert('Histórico administrativo disponível ao proprietário.');return;}
  const r=await supabase.from('florest_auditoria_operacoes').select('operacao,alvo_id,solicitante_id,autorizador_id,motivo,antes,depois,resultado,criado_em').order('criado_em',{ascending:false}).limit(50);
  if(r.error){alert(r.error.message);return;}
  await florestDialog('Histórico administrativo',`<p>Últimos 50 registros desta empresa.</p><pre style="white-space:pre-wrap">${escapeHtml(JSON.stringify(r.data,null,2))}</pre>`,'Fechar');
}
$('bar-historico-auditoria').onclick=florestHistorico;
const florestBtnComanda=document.createElement('button');florestBtnComanda.id='btn-florest-comanda-cancelar';florestBtnComanda.type='button';florestBtnComanda.className='btn-secondary hidden';florestBtnComanda.textContent='Cancelar comanda';
$('btn-bar-mesa-cancelar').after(florestBtnComanda);
const florestAtualizarCancelarMesaOriginal=atualizarBotaoCancelarMesa;
atualizarBotaoCancelarMesa=function(){florestAtualizarCancelarMesaOriginal();florestBtnComanda.classList.toggle('hidden',$('btn-bar-mesa-cancelar').classList.contains('hidden'));};
florestBtnComanda.onclick=async()=>{
  const alvo=barComandaAtualId;if(!alvo)return;
  const d=await florestDialog('Cancelar comanda','<label>Motivo<textarea name="motivo" minlength="3" maxlength="500" required></textarea></label>','Solicitar autorização');if(!d)return;
  florestBtnComanda.disabled=true;const r=await florestCancelarComAutorizacao('bar_comanda_cancelar',alvo,d.motivo.trim());florestBtnComanda.disabled=false;
  if(r.error){$('bar-mesa-msg').innerHTML=`<div class="msg error">${escapeHtml(r.error.message)}</div>`;return;}
  $('modal-bar-mesa').classList.add('hidden');barComandaAtualId=null;barMesaAtual=null;await carregarBarMesas();
};

// Ligações para o núcleo e outros blocos clássicos: const/let deste arquivo não viram globais sozinhos.
for (const [nome, ler, gravar] of [["barSubViewAtual", () => barSubViewAtual, v => { barSubViewAtual = v; }], ["barProdutosCatalogoCache", () => barProdutosCatalogoCache, v => { barProdutosCatalogoCache = v; }], ["barCardapioCache", () => barCardapioCache, v => { barCardapioCache = v; }], ["barMesaAtual", () => barMesaAtual, v => { barMesaAtual = v; }], ["barComandaAtualId", () => barComandaAtualId, v => { barComandaAtualId = v; }]]) {
  if (typeof globalThis[nome] === "undefined") {
    const desc = { configurable: true, get: ler };
    if (gravar) desc.set = gravar;
    Object.defineProperty(globalThis, nome, desc);
  }
}
