// ---------- Relatórios ----------
// Central de Relatórios (Correção 3): um catálogo PLANO por seção (sem categorias em cards) —
// cada seção é só um título visual seguido da lista dos relatórios dela. Cada relatório é uma
// função `gerar(filtros)` pequena que devolve um resultado padronizado
// ({ titulo, metricas?, colunas?, linhas?, totalizadores?, rodape? }); uma única função monta o
// "documento" (cabeçalho Florest ERP + corpo) e ESSE MESMO HTML é usado tanto para mostrar na
// tela quanto para a impressão — não existe mais uma versão "de tela" diferente da "de impressão".
// Todas as consultas abaixo reaproveitam exatamente as mesmas tabelas/colunas que a tela de
// Relatórios já usava (ver relatório de auditoria da Fase 1) — nenhuma tabela, coluna ou RPC nova.
// O Bar NÃO tem catálogo aqui: é um módulo comercial opcional, então os relatórios dele vivem só
// dentro do próprio Módulo Bar (aba "Relatórios") — ver mais abaixo, junto do restante do Bar.
let relRelatorioAtual = null;

const SECOES_RELATORIOS = [
  {
    titulo: 'Vendas',
    relatorios: [
      { id: 'vendas_periodo', titulo: 'Vendas por período', descricao: 'Lista das vendas do período, com cliente, forma de pagamento e valor.', filtros: ['periodo'], gerar: relatorioVendasPeriodo },
      { id: 'vendas_forma_pagamento', titulo: 'Vendas por forma de pagamento', descricao: 'Distribuição do valor vendido por forma de pagamento.', filtros: ['periodo'], gerar: relatorioVendasFormaPagamento },
      { id: 'vendas_origem', titulo: 'Vendas por origem', descricao: 'De onde veio cada venda (PDV, Módulo Bar, Pacotes do Módulo Pet).', filtros: ['periodo'], gerar: relatorioVendasOrigem },
      { id: 'vendas_por_produto', titulo: 'Vendas por produto', descricao: 'Selecione o produto e o período para ver a quantidade vendida e o valor total.', filtros: ['periodo','produto'], gerar: relatorioVendasProduto },
      { id: 'vendas_produtos_mais_vendidos', titulo: 'Produtos mais vendidos', descricao: 'Top 10 produtos por quantidade vendida no período.', filtros: ['periodo'], gerar: relatorioProdutosMaisVendidos },
      { id: 'vendas_clientes_mais_compram', titulo: 'Clientes que mais compram', descricao: 'Top 10 clientes por valor total gasto no período.', filtros: ['periodo'], gerar: relatorioClientesMaisCompraram },
    ],
  },
  {
    titulo: 'Financeiro',
    relatorios: [
      { id: 'fin_receitas', titulo: 'Receitas por período', descricao: 'Total recebido em vendas no período.', filtros: ['periodo'], gerar: relatorioReceitasPeriodo },
      { id: 'fin_despesas', titulo: 'Despesas por período', descricao: 'Lançamentos de despesas, com data e categoria.', filtros: ['periodo'], gerar: relatorioDespesasPeriodo },
      { id: 'fin_movimento', titulo: 'Movimento financeiro', descricao: 'Receitas menos despesas do período (saldo).', filtros: ['periodo'], gerar: relatorioMovimentoFinanceiro },
      { id: 'fin_formas_pagamento', titulo: 'Formas de pagamento', descricao: 'Distribuição das vendas recebidas por forma de pagamento.', filtros: ['periodo'], gerar: relatorioVendasFormaPagamento },
    ],
  },
  {
    titulo: 'Caixa',
    relatorios: [
      { id: 'caixa_controle', titulo: 'Controle de caixa', descricao: 'Caixas abertos e fechados no período (PDV e Bar), com operador, abertura, fechamento e total por forma de pagamento.', filtros: ['periodo', 'tipo_caixa'], gerar: relatorioControleCaixa },
    ],
  },
  {
    titulo: 'Fiscal',
    relatorios: [
      { id: 'fiscal_periodo', titulo: 'Documentos fiscais por período', descricao: 'Lista de documentos fiscais emitidos, com venda, cliente e valor.', filtros: ['periodo'], gerar: relatorioFiscalEmitidos },
      { id: 'fiscal_situacao', titulo: 'Documentos por situação', descricao: 'Quantidade e valor por status (autorizada, rejeitada, cancelada...).', filtros: ['periodo'], gerar: relatorioFiscalPorSituacao },
      { id: 'fiscal_tipo', titulo: 'Documentos por tipo', descricao: 'Quantidade e valor por tipo (NFC-e, NF-e, NFS-e).', filtros: ['periodo'], gerar: relatorioFiscalPorTipo },
    ],
  },
  {
    titulo: 'Estoque / Produtos',
    relatorios: [
      { id: 'estoque_posicao', titulo: 'Posição de estoque', descricao: 'Situação atual de todos os produtos cadastrados.', filtros: [], gerar: relatorioEstoquePosicao },
      { id: 'estoque_baixo', titulo: 'Estoque baixo', descricao: 'Até 30 produtos abaixo do estoque mínimo, dos mais críticos.', filtros: [], gerar: relatorioEstoqueBaixo },
      { id: 'estoque_produtos_mais_vendidos', titulo: 'Produtos mais vendidos', descricao: 'Top 10 produtos por quantidade vendida no período.', filtros: ['periodo'], gerar: relatorioProdutosMaisVendidos },
      { id: 'pdv_movel_produtos_caixa', titulo: 'PDV Móvel — produtos por caixa', descricao: 'Produtos vendidos no celular, com caixa e operador.', filtros: ['periodo'], gerar: relatorioProdutosPdvMovel },
      { id: 'estoque_produtos_cadastrados', titulo: 'Listagem de produtos', descricao: 'Lista de produtos com preço de custo, preço de venda e estoque.', filtros: ['busca'], gerar: relatorioProdutosCadastrados },
    ],
  },
  {
    titulo: 'Clientes',
    relatorios: [
      { id: 'clientes_cadastrados', titulo: 'Listagem de clientes', descricao: 'Lista de clientes com telefone, e-mail e cidade.', filtros: ['busca'], gerar: relatorioClientesCadastrados },
      { id: 'clientes_compras_por_cliente', titulo: 'Compras por cliente', descricao: 'Vendas de um cliente específico (ou de todos), no período.', filtros: ['periodo', 'cliente'], gerar: relatorioComprasPorCliente },
      { id: 'clientes_mais_compram', titulo: 'Clientes que mais compram', descricao: 'Top 10 clientes por valor total gasto no período.', filtros: ['periodo'], gerar: relatorioClientesMaisCompraram },
    ],
  },
  {
    titulo: 'Fornecedores / Notas de Entrada',
    relatorios: [
      { id: 'fornecedores_compras', titulo: 'Compras por fornecedor', descricao: 'Notas de entrada do período, agrupadas por fornecedor.', filtros: ['periodo'], gerar: relatorioComprasPorFornecedor },
      { id: 'notas_entrada_periodo', titulo: 'Notas de entrada por período', descricao: 'Notas de entrada lançadas, pela data de emissão.', filtros: ['periodo'], gerar: relatorioNotasEntradaPeriodo },
      { id: 'notas_por_fornecedor', titulo: 'Notas por fornecedor', descricao: 'Notas de entrada de um fornecedor específico (ou de todos), no período.', filtros: ['periodo', 'fornecedor'], gerar: relatorioNotasPorFornecedor },
      { id: 'notas_entrada_itens', titulo: 'Itens das notas de entrada', descricao: 'Todos os itens lançados nas notas de entrada do período, com totais.', filtros: ['periodo', 'fornecedor'], gerar: relatorioNotasEntradaItens },
      { id: 'fornecedores_cadastrados', titulo: 'Fornecedores cadastrados', descricao: 'Lista de fornecedores com CNPJ, cidade e telefone.', filtros: ['busca'], gerar: relatorioFornecedoresCadastrados },
    ],
  },
];

function prepararCentralRelatorios(){
  renderListaRelatorios();
  mostrarPassoRelatorio('lista');
}

function mostrarPassoRelatorio(passo){
  ['lista', 'filtros', 'documento'].forEach(p => {
    $('rel-passo-' + p).classList.toggle('hidden', p !== passo);
  });
}

function renderListaRelatorios(){
  const cont = $('rel-lista-secoes');
  cont.innerHTML = '';
  SECOES_RELATORIOS.forEach(secao => {
    const tituloSecao = document.createElement('h3');
    tituloSecao.className = 'rel-secao-titulo';
    tituloSecao.textContent = secao.titulo;
    cont.appendChild(tituloSecao);

    const lista = document.createElement('div');
    lista.className = 'rel-lista-relatorios';
    secao.relatorios.forEach(rel => {
      const item = document.createElement('div');
      item.className = 'rel-relatorio-item';
      item.innerHTML = `<div><div class="rel-relatorio-nome">${escapeHtml(rel.titulo)}</div><div class="rel-relatorio-desc">${escapeHtml(rel.descricao)}</div></div><span class="rel-relatorio-seta">&rsaquo;</span>`;
      item.addEventListener('click', () => abrirFiltrosRelatorio(rel));
      lista.appendChild(item);
    });
    cont.appendChild(lista);
  });
}

$('btn-rel-voltar-lista').addEventListener('click', () => mostrarPassoRelatorio('lista'));
$('btn-rel-doc-voltar').addEventListener('click', () => mostrarPassoRelatorio('filtros'));

function abrirFiltrosRelatorio(rel){
  relRelatorioAtual = rel;
  $('rel-filtro-titulo').textContent = rel.titulo;
  $('rel-filtro-descricao').textContent = rel.descricao;
  $('rel-filtro-msg').innerHTML = '';

  const campos = $('rel-filtro-campos');
  campos.innerHTML = '';
  if(rel.filtros.includes('periodo')){
    const hoje = new Date();
    const inicioMes = new Date(hoje.getFullYear(), hoje.getMonth(), 1);
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:none;">
        <label>De</label>
        <input type="date" id="rel-filtro-data-inicio" value="${dataLocalISO(inicioMes)}">
      </div>
      <div class="field" style="margin-bottom:0; flex:none;">
        <label>Até</label>
        <input type="date" id="rel-filtro-data-fim" value="${dataLocalISO(hoje)}">
      </div>
    `;
  }
  if(rel.filtros.includes('busca')){
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:1; min-width:220px;">
        <label for="rel-filtro-busca">Buscar por nome</label>
        <input type="text" id="rel-filtro-busca" placeholder="Opcional">
      </div>
    `;
  }
  if(rel.filtros.includes('fornecedor')){
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:1; min-width:220px;">
        <label>Fornecedor</label>
        <select id="rel-filtro-fornecedor"><option value="">Todos os fornecedores</option></select>
      </div>
    `;
    popularSelectFornecedoresRelatorio();
  }
  if(rel.filtros.includes('cliente')){
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:1; min-width:220px;">
        <label>Cliente</label>
        <select id="rel-filtro-cliente"><option value="">Todos os clientes</option></select>
      </div>
    `;
    popularSelectClientesRelatorio();
  }
  if(rel.filtros.includes('tipo_caixa')){
    campos.innerHTML += `
      <div class="field" style="margin-bottom:0; flex:none; min-width:160px;">
        <label>Caixa</label>
        <select id="rel-filtro-tipo-caixa"><option value="">Todos</option><option value="PDV">PDV</option>${modulosComerciais.bar ? '<option value="BAR">BAR</option>' : ''}${modulosComerciais.gastronomia ? '<option value="GASTRONOMIA">Gastronomia</option>' : ''}${modulosComerciais.express ? '<option value="EXPRESS">Express</option>' : ''}</select>
      </div>
    `;
  }
  if(rel.filtros.includes('produto')){
    campos.insertAdjacentHTML('beforeend',`
      <div class="field" style="margin-bottom:0;flex:1;min-width:220px">
        <label for="rel-produto">Produto</label>
        <select id="rel-produto" disabled><option value="">Carregando produtos…</option></select>
      </div>`);
    popularProdutosRelatorio($('rel-produto'));
  }
  if(rel.filtros.length === 0){
    campos.innerHTML = '<p class="rel-passo-descricao" style="margin:0;">Este relatório não tem filtros — é sempre gerado com os dados atuais.</p>';
  }
  mostrarPassoRelatorio('filtros');
}

// Popula o <select> de fornecedores do filtro — mesma tabela/colunas já usadas em "Fornecedores
// cadastrados". Busca em segundo plano (não trava a tela de filtros); se a tela mudar de relatório
// antes da resposta chegar, o <select> capturado aqui pode já não estar mais visível, mas
// preenchê-lo mesmo assim não causa erro nem efeito colateral.
async function popularSelectFornecedoresRelatorio(){
  const select = $('rel-filtro-fornecedor');
  if(!select) return;
  const { data, error } = await buscarTodos(() => supabase
    .from('fornecedores')
    .select('id, razao_social')
    .order('razao_social', { ascending: true })
    .order('id', { ascending: true }));
  if(error) return;
  (data || []).forEach(f => {
    const opt = document.createElement('option');
    opt.value = f.id;
    opt.textContent = f.razao_social;
    select.appendChild(opt);
  });
}

// Mesma ideia acima, para o novo filtro "Cliente" (relatório "Compras por cliente").
async function popularSelectClientesRelatorio(){
  const select = $('rel-filtro-cliente');
  if(!select) return;
  const { data, error } = await buscarTodos(() => supabase
    .from('clientes')
    .select('id, nome')
    .order('nome', { ascending: true })
    .order('id', { ascending: true }));
  if(error) return;
  (data || []).forEach(c => {
    const opt = document.createElement('option');
    opt.value = c.id;
    opt.textContent = c.nome;
    select.appendChild(opt);
  });
}

$('btn-rel-gerar').addEventListener('click', gerarRelatorioAtual);

async function popularProdutosRelatorio(select){
  try{
    const empresa=await obterEmpresaId();
    if(!empresa) throw Error();
    const opcoes=[new Option('Selecione um produto',''),new Option('Todos os produtos','todos')];
    for(let inicio=0;select.isConnected;){
      const {data,error}=await supabase.from('produtos').select('id,nome,codigo,ativo')
        .eq('empresa_id',empresa).order('nome').order('id').range(inicio,inicio+499);
      if(error) throw error;
      if(!data.length) break;
      for(const p of data){
        const codigo=p.codigo || p.id.slice(0,8);
        opcoes.push(new Option(p.nome+' · '+codigo+(p.ativo?'':' (inativo)'),p.id));
      }
      inicio+=data.length;
    }
    if(!select.isConnected || empresa!==await obterEmpresaId()) return;
    select.replaceChildren(...opcoes);
    select.dataset.empresa=empresa;
    select.disabled=false;
  }catch{
    select.replaceChildren(new Option('Erro ao carregar. Reabra o relatório.',''));
  }
}

async function gerarRelatorioAtual(){
  const rel = relRelatorioAtual;
  if(!rel) return;

  const filtros = {};
  if(rel.filtros.includes('periodo')){
    const dataInicio = $('rel-filtro-data-inicio').value;
    const dataFim = $('rel-filtro-data-fim').value;
    if(!dataInicio || !dataFim){
      $('rel-filtro-msg').innerHTML = '<div class="msg error">Informe as duas datas do período.</div>';
      return;
    }
    if(dataInicio > dataFim){
      $('rel-filtro-msg').innerHTML = '<div class="msg error">A data inicial não pode ser depois da data final.</div>';
      return;
    }
    filtros.dataInicio = dataInicio;
    filtros.dataFim = dataFim;
  }
  if(rel.filtros.includes('produto')){
    const select=$('rel-produto');
    if(!select.value){
      $('rel-filtro-msg').textContent=select.disabled?select.options[0].textContent:'Selecione um produto.';
      select.focus();
      return;
    }
    filtros.empresa=select.dataset.empresa;
    filtros.produtoId=select.value==='todos'?null:select.value;
    filtros.produtoNome=select.selectedOptions[0].textContent;
  }
  if(rel.filtros.includes('busca')){
    filtros.busca = ($('rel-filtro-busca').value || '').trim();
  }
  if(rel.filtros.includes('fornecedor')){
    const selectFornecedor = $('rel-filtro-fornecedor');
    filtros.fornecedorId = selectFornecedor.value || null;
    filtros.fornecedorNome = filtros.fornecedorId ? selectFornecedor.options[selectFornecedor.selectedIndex].textContent : null;
  }
  if(rel.filtros.includes('cliente')){
    const selectCliente = $('rel-filtro-cliente');
    filtros.clienteId = selectCliente.value || null;
    filtros.clienteNome = filtros.clienteId ? selectCliente.options[selectCliente.selectedIndex].textContent : null;
  }
  if(rel.filtros.includes('tipo_caixa')){
    const selectCaixa = $('rel-filtro-tipo-caixa');
    filtros.tipoCaixa = selectCaixa && selectCaixa.value ? selectCaixa.value : null;
  }

  const btn = $('btn-rel-gerar');
  btn.disabled = true;
  $('rel-filtro-msg').innerHTML = '';
  try {
    const resultado = await rel.gerar(filtros);
    const nomeEmpresa = await obterNomeEmpresaImpressaoRelatorio();
    const tituloDocumento = 'RELATÓRIO DE ' + (resultado.titulo || rel.titulo).toUpperCase();
    const descricaoFiltros = descreverFiltrosRelatorio(rel, filtros);
    $('rel-doc-folha').innerHTML = montarHtmlDocumentoRelatorio(tituloDocumento, nomeEmpresa, descricaoFiltros, resultado);
    mostrarPassoRelatorio('documento');
  } catch(err){
    console.error(err);
    $('rel-filtro-msg').innerHTML = `<div class="msg error">Não foi possível gerar o relatório: ${escapeHtml(err.message || err)}</div>`;
  } finally {
    btn.disabled = false;
  }
}

function descreverFiltrosRelatorio(rel, filtros){
  const partes = [];
  if(rel.filtros.includes('periodo')){
    partes.push(`Período: ${formatarDataBR(filtros.dataInicio)} a ${formatarDataBR(filtros.dataFim)}`);
  }
  if(filtros.produtoNome) partes.push(filtros.produtoNome);
  if(rel.filtros.includes('busca') && filtros.busca){
    partes.push(`Busca: "${filtros.busca}"`);
  }
  if(rel.filtros.includes('fornecedor')){
    partes.push(`Fornecedor: ${filtros.fornecedorNome || 'Todos'}`);
  }
  if(rel.filtros.includes('cliente')){
    partes.push(`Cliente: ${filtros.clienteNome || 'Todos'}`);
  }
  if(rel.filtros.includes('tipo_caixa')){
    partes.push(`Caixa: ${filtros.tipoCaixa === 'PDV' ? 'PDV' : (filtros.tipoCaixa === 'BAR' ? 'BAR' : 'Todos')}`);
  }
  return partes.length ? partes.join(' · ') : 'Sem filtros';
}

// ---------- Documento do relatório (usado pela Central geral E pelos Relatórios do Módulo Bar) ----------
// Monta o HTML do "documento" — cabeçalho com marca/empresa/título/filtros/data de geração, corpo
// (resumo e/ou tabela) e rodapé de totais quando houver. É uma função pura (não mexe no DOM):
// quem chama decide se o resultado vai para a tela (rel-doc-folha) ou direto para a impressão.
function montarHtmlDocumentoRelatorio(tituloDocumento, nomeEmpresa, descricaoFiltros, resultado){
  const agora = new Date().toLocaleString('pt-BR');
  let html = `
    <div class="rel-doc-marca">FLOREST ERP</div>
    <div class="rel-doc-subtitulo-sistema">Florest Sistemas</div>
    <div class="rel-doc-empresa">Empresa: ${escapeHtml(nomeEmpresa)}</div>
    <div class="rel-doc-titulo-relatorio">${escapeHtml(tituloDocumento)}</div>
    <div class="rel-doc-meta">${escapeHtml(descricaoFiltros)}</div>
    <div class="rel-doc-meta">Data de geração: ${escapeHtml(agora)}</div>
    <hr class="rel-doc-hr">
  `;

  if(resultado.metricas && resultado.metricas.length){
    html += '<div class="rel-doc-resumo">' + resultado.metricas.map(m =>
      `<p class="rel-doc-resumo-linha"><strong>${escapeHtml(m.label)}:</strong> ${escapeHtml(m.valor)}</p>`
    ).join('') + '</div>';
  }

  if(resultado.colunas && resultado.colunas.length){
    const linhas = resultado.linhas || [];
    if(linhas.length === 0){
      html += '<p class="rel-doc-vazio">Nenhum dado encontrado para os filtros escolhidos.</p>';
    } else {
      html += '<table class="rel-doc-tabela"><thead><tr>' + resultado.colunas.map(c => `<th>${escapeHtml(c)}</th>`).join('') + '</tr></thead><tbody>';
      html += linhas.map(linha => '<tr>' + linha.map(c => `<td>${c}</td>`).join('') + '</tr>').join('');
      html += '</tbody>';
      if(resultado.totalizadores){
        html += '<tfoot><tr>' + resultado.totalizadores.map(c => `<td>${c}</td>`).join('') + '</tr></tfoot>';
      }
      html += '</table>';
    }
  }

  if(resultado.rodape && resultado.rodape.length){
    html += '<div class="rel-doc-rodape">' + resultado.rodape.map(l => `<p class="rel-doc-rodape-linha">${escapeHtml(l)}</p>`).join('') + '</div>';
  }

  return html;
}

// ---------- Nome da empresa para o cabeçalho do documento (Central geral e Módulo Bar) ----------
async function obterNomeEmpresaImpressaoRelatorio(){
  try {
    const empresaId = await obterEmpresaId();
    const { data } = await supabase
      .from('configuracoes_fiscais')
      .select('razao_social, nome_fantasia')
      .eq('empresa_id', empresaId)
      .maybeSingle();
    if(data && (data.nome_fantasia || data.razao_social)) return data.nome_fantasia || data.razao_social;
  } catch(err){
    console.warn('Não foi possível obter o nome da empresa para o cabeçalho do documento.', err);
  }
  return 'Florest ERP';
}

// ---------- Impressão / Salvar PDF ----------
// O botão só copia, sem alterar em nada, o HTML que já está visível em #rel-doc-folha para a área
// de impressão — ou seja, a tela mostra exatamente o que vai para o papel/PDF. window.print() só
// roda quando o usuário clica aqui; gerar o relatório NUNCA imprime sozinho.
$('btn-rel-doc-imprimir').addEventListener('click', imprimirDocumentoRelatorio);

function imprimirDocumentoRelatorio(){
  $('rel-impressao-area').innerHTML = $('rel-doc-folha').innerHTML;
  document.body.classList.add('rel-imprimindo');
  window.print();
}
window.addEventListener('afterprint', () => document.body.classList.remove('rel-imprimindo'));

// ---------- Geradores de relatório (um por item do catálogo acima) ----------

// Aceita um filtros.clienteId opcional (usado por "Compras por cliente") — sem ele, busca todas as
// vendas do período normalmente, exatamente como antes.
async function buscarVendasPeriodoRelatorio(filtros){
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => {
    let q = supabase
      .from('vendas')
      .select('id, numero_venda, total, forma_pagamento, tipo, gastronomia_canal, cliente_id, criado_em, pdv_movel_caixa_id, pdv_movel_caixas(numero, aberto_por_nome), clientes(nome)')
      .gte('criado_em', inicioISO)
      .lte('criado_em', fimISO)
      .is('cancelada_em', null);
    if(filtros.clienteId) q = q.eq('cliente_id', filtros.clienteId);
    return q
      .order('criado_em', { ascending: true })
      .order('id', { ascending: true });
  });
  if(error) throw error;
  return data || [];
}

async function relatorioVendasPeriodo(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);
  const total = vendas.reduce((s, v) => s + Number(v.total), 0);
  return {
    titulo: 'Vendas por período',
    colunas: ['Data', 'Venda', 'Cliente', 'Forma de pagamento', 'Valor'],
    linhas: vendas.map(v => [
      new Date(v.criado_em).toLocaleDateString('pt-BR'),
      v.numero_venda ? ('#' + v.numero_venda)+(v.pdv_movel_caixa_id ? ' · '+escapeHtml(pdvMovelRotuloVenda(v)) : '') : '—',
      escapeHtml(v.clientes ? v.clientes.nome : '—'),
      escapeHtml(v.forma_pagamento || '—'),
      formatarReais(v.total),
    ]),
    rodape: [
      `Quantidade de vendas: ${vendas.length.toLocaleString('pt-BR')}`,
      `Total: ${formatarReais(total)}`,
    ],
  };
}

async function relatorioComprasPorCliente(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);
  const total = vendas.reduce((s, v) => s + Number(v.total), 0);
  return {
    titulo: filtros.clienteNome ? `Compras de ${filtros.clienteNome}` : 'Compras por cliente',
    colunas: ['Data', 'Venda', 'Forma de pagamento', 'Valor'],
    linhas: vendas.map(v => [
      new Date(v.criado_em).toLocaleDateString('pt-BR'),
      v.numero_venda ? ('#' + v.numero_venda)+(v.pdv_movel_caixa_id ? ' · '+escapeHtml(pdvMovelRotuloVenda(v)) : '') : '—',
      escapeHtml(v.forma_pagamento || '—'),
      formatarReais(v.total),
    ]),
    rodape: [
      `Quantidade de compras: ${vendas.length.toLocaleString('pt-BR')}`,
      `Total: ${formatarReais(total)}`,
    ],
  };
}

async function relatorioVendasFormaPagamento(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);

  // "dividido" (fechamento de conta do Bar com mais de uma forma de pagamento) não é uma forma
  // de pagamento de verdade: para não perder a distribuição real, busca o detalhamento em
  // bar_pagamentos_formas e soma cada forma no seu próprio balde — mesma lógica que a tela de
  // Relatórios já usava antes desta reorganização (apenas leitura, nada do Módulo Bar é alterado).
  const porForma = {};
  const vendasDivididasIds = [];
  const movelIds = vendas.filter(v=>v.pdv_movel_caixa_id && v.forma_pagamento!=='Nota a Prazo').map(v=>v.id);
  vendas.forEach(v => {
    if(v.pdv_movel_caixa_id && v.forma_pagamento!=='Nota a Prazo') return;
    if(v.forma_pagamento === 'dividido'){ vendasDivididasIds.push(v.id); return; }
    const chave = v.forma_pagamento || 'Não informada';
    porForma[chave] = porForma[chave] || { qtd: 0, total: 0 };
    porForma[chave].qtd += 1;
    porForma[chave].total += Number(v.total);
  });
  if(vendasDivididasIds.length > 0){
    const { data: formasSplit } = await buscarTodos(() => supabase
      .from('bar_pagamentos_formas')
      .select('forma_pagamento, valor, bar_pagamentos!inner(venda_id)')
      .in('bar_pagamentos.venda_id', vendasDivididasIds));
    (formasSplit || []).forEach(f => {
      const chave = f.forma_pagamento || 'Não informada';
      porForma[chave] = porForma[chave] || { qtd: 0, total: 0 };
      porForma[chave].total += Number(f.valor);
    });
  }
  if(movelIds.length){
    const r=await buscarTodos(()=>supabase.from('vendas_pagamentos').select('venda_id, forma_pagamento, valor').in('venda_id',movelIds).order('id'));
    if(r.error) throw r.error;
    const vistos=new Set();
    for(const p of r.data||[]){const k=p.forma_pagamento;porForma[k]=porForma[k]||{qtd:0,total:0};porForma[k].total+=Number(p.valor);const id=p.venda_id+':'+k;if(!vistos.has(id)){vistos.add(id);porForma[k].qtd++;}}
  }
  const linhas = Object.entries(porForma).sort((a, b) => b[1].total - a[1].total);
  const total = linhas.reduce((s, [, d]) => s + d.total, 0);
  return {
    titulo: 'Vendas por forma de pagamento',
    colunas: ['Forma de pagamento', 'Vendas', 'Total'],
    linhas: linhas.map(([forma, d]) => [escapeHtml(forma), d.qtd, formatarReais(d.total)]),
    totalizadores: ['Total', '', formatarReais(total)],
  };
}

async function relatorioVendasOrigem(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);
  // Origem/canal da venda: reaproveita public.vendas.tipo (mesmo campo que vender_pacote_produto
  // já usa com 'pacote_novo') — nenhuma coluna nova. tipo=null continua sendo PDV.
  const porOrigem = {};
  vendas.forEach(v => {
    const chave = v.pdv_movel_caixa_id ? pdvMovelRotuloVenda(v) : v.tipo === 'express' ? 'Express' : v.tipo === 'rotisseria' ? 'Rotisseria' : v.tipo === 'gastronomia' ? 'Gastronomia — '+({mesa:'Mesas',entrega:'Entregas',retirada:'Retiradas'}[v.gastronomia_canal]||'Operação') : v.tipo === 'bar' ? 'Módulo Bar' : v.tipo === 'pacote_novo' ? 'Pacotes (Módulo Pet)' : 'PDV';
    porOrigem[chave] = porOrigem[chave] || { qtd: 0, total: 0 };
    porOrigem[chave].qtd += 1;
    porOrigem[chave].total += Number(v.total);
  });
  const linhas = Object.entries(porOrigem).sort((a, b) => b[1].total - a[1].total);
  const total = linhas.reduce((s, [, d]) => s + d.total, 0);
  return {
    titulo: 'Vendas por origem',
    colunas: ['Origem', 'Vendas', 'Total'],
    linhas: linhas.map(([origem, d]) => [escapeHtml(origem), d.qtd, formatarReais(d.total)]),
    totalizadores: ['Total', '', formatarReais(total)],
  };
}

async function relatorioVendasProduto(filtros){
  const empresa = await obterEmpresaId();
  if(!empresa || empresa!==filtros.empresa) throw Error('Selecione uma empresa.');
  const inicio = new Date(filtros.dataInicio+'T00:00:00');
  const fim = new Date(filtros.dataFim+'T00:00:00');
  fim.setDate(fim.getDate()+1);
  const itens = [];
  // A ordenação mantém a mesma venda junta mesmo se atravessar uma página.
  for(let offset=0;;){
    const {data,error} = await supabase.from('itens_venda')
      .select('venda_id,produto_id,quantidade,subtotal,produtos(nome,codigo,unidade_comercial),vendas!inner(total,empresa_id,criado_em,cancelada_em)')
      .eq('empresa_id',empresa).eq('vendas.empresa_id',empresa)
      .is('vendas.cancelada_em',null)
      .gte('vendas.criado_em',inicio.toISOString()).lt('vendas.criado_em',fim.toISOString())
      .order('venda_id').order('id').range(offset,offset+499);
    if(error) throw error;
    if(!data?.length) break;
    itens.push(...data);
    offset+=data.length;
  }
  if(empresa!==await obterEmpresaId()) throw Error('A empresa mudou. Gere o relatório novamente.');
  return resumirVendasProduto(itens,filtros.produtoId);
}

function resumirVendasProduto(itens,produtoId){
  const produtos=new Map();
  const cents=v=>Math.round(Number(v)*100);
  const moeda=v=>formatarReais(v/100);
  let ajustado=0;
  for(let i=0;i<itens.length;){
    const venda=itens[i].venda_id, total=cents(itens[i].vendas.total);
    let fim=i, soma=0;
    while(fim<itens.length && itens[fim].venda_id===venda) soma+=cents(itens[fim++].subtotal);
    // Rateio cumulativo em centavos antes do filtro para não alterar o valor ao filtrar.
    let parcial=0, anterior=0;
    for(;i<fim;i++){
      const item=itens[i], valor=cents(item.subtotal);
      parcial+=valor;
      const acumulado=soma ? Math.round(total*parcial/soma) : (i===fim-1?total:0);
      const liquido=acumulado-anterior;
      anterior=acumulado;
      if(produtoId && item.produto_id!==produtoId) continue;
      const {nome,codigo,unidade_comercial:un}=item.produtos||{};
      const p=produtos.get(item.produto_id)||{nome,codigo,un,qtd:0,total:0};
      p.qtd+=Math.round(Number(item.quantidade)*10000);
      p.total+=liquido;
      produtos.set(item.produto_id,p);
      ajustado+=liquido;
    }
  }
  const lista=[...produtos.values()].sort((a,b)=>b.qtd-a.qtd || b.total-a.total);
  const valores=p=>[formatarQuantidade(p.qtd/10000)+' '+escapeHtml(p.un||''),moeda(p.total)];
  const colunas=['Quantidade vendida','Valor total'];
  if(produtoId) return {
    titulo:'Vendas por produto',colunas,
    linhas:[valores(lista[0]||{qtd:0,total:0})]
  };
  return {
    titulo:'Vendas por produto',colunas:['Produto',...colunas],
    linhas:lista.map(p=>[escapeHtml(p.nome||'Produto removido')+(p.codigo?' · '+escapeHtml(p.codigo):''),...valores(p)]),
    totalizadores:['Total','',moeda(ajustado)]
  };
}

async function relatorioProdutosMaisVendidos(filtros){
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => supabase
    .from('itens_venda')
    .select('quantidade, subtotal, produto_id, produtos(nome), vendas!inner(criado_em, cancelada_em)')
    .gte('vendas.criado_em', inicioISO)
    .lte('vendas.criado_em', fimISO)
    .is('vendas.cancelada_em', null)
    .order('id', { ascending: true }));
  if(error) throw error;

  const porProduto = {};
  (data || []).forEach(item => {
    const chave = item.produto_id;
    porProduto[chave] = porProduto[chave] || { nome: item.produtos ? item.produtos.nome : 'Produto removido', quantidade: 0, total: 0 };
    porProduto[chave].quantidade += Number(item.quantidade);
    porProduto[chave].total += Number(item.subtotal);
  });
  const top = Object.values(porProduto).sort((a, b) => b.quantidade - a.quantidade).slice(0, 10);
  return {
    titulo: 'Produtos mais vendidos',
    colunas: ['Produto', 'Quantidade', 'Total vendido'],
    linhas: top.map(p => [escapeHtml(p.nome), formatarQuantidade(p.quantidade), formatarReais(p.total)]),
  };
}

async function relatorioClientesMaisCompraram(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);
  const porCliente = {};
  vendas.forEach(v => {
    const chave = v.cliente_id || 'sem-cliente';
    const nome = v.clientes ? v.clientes.nome : 'Não identificado';
    porCliente[chave] = porCliente[chave] || { nome, total: 0, qtd: 0 };
    porCliente[chave].total += Number(v.total);
    porCliente[chave].qtd += 1;
  });
  const top = Object.values(porCliente).sort((a, b) => b.total - a.total).slice(0, 10);
  return {
    titulo: 'Clientes que mais compram',
    colunas: ['Cliente', 'Nº de compras', 'Total gasto'],
    linhas: top.map(c => [escapeHtml(c.nome), c.qtd, formatarReais(c.total)]),
  };
}

async function relatorioDespesasPeriodo(filtros){
  const { data, error } = await buscarTodos(() => supabase
    .from('despesas')
    .select('id, descricao, categoria, valor, data, taxas_automaticas')
    .gte('data', filtros.dataInicio)
    .lte('data', filtros.dataFim)
    .order('data', { ascending: true })
    .order('id', { ascending: true }));
  if(error) throw error;

  const despesas = agruparDespesasTaxas(data || []);
  const total = despesas.reduce((s, d) => s + Number(d.valor), 0);
  return {
    titulo: 'Despesas por período',
    colunas: ['Data', 'Descrição', 'Categoria', 'Valor'],
    linhas: despesas.map(d => [formatarDataBR(d.data), escapeHtml(d.descricao), escapeHtml(d.categoria || '—'), formatarReais(d.valor)]),
    totalizadores: ['', '', 'Total', formatarReais(total)],
  };
}

async function relatorioReceitasPeriodo(filtros){
  const vendas = await buscarVendasPeriodoRelatorio(filtros);
  const total = vendas.reduce((s, v) => s + Number(v.total), 0);
  return {
    titulo: 'Receitas por período',
    metricas: [
      { label: 'Total recebido', valor: formatarReais(total) },
      { label: 'Vendas realizadas', valor: vendas.length.toLocaleString('pt-BR') },
    ],
  };
}

async function relatorioMovimentoFinanceiro(filtros){
  const [vendas, despesasResp] = await Promise.all([
    buscarVendasPeriodoRelatorio(filtros),
    buscarTodos(() => supabase.from('despesas').select('valor').gte('data', filtros.dataInicio).lte('data', filtros.dataFim)),
  ]);
  if(despesasResp.error) throw despesasResp.error;

  const totalReceitas = vendas.reduce((s, v) => s + Number(v.total), 0);
  const totalDespesas = (despesasResp.data || []).reduce((s, d) => s + Number(d.valor), 0);
  const saldo = totalReceitas - totalDespesas;
  return {
    titulo: 'Movimento financeiro',
    metricas: [
      { label: 'Receitas', valor: formatarReais(totalReceitas) },
      { label: 'Despesas', valor: formatarReais(totalDespesas) },
      { label: 'Saldo', valor: formatarReais(saldo) },
    ],
  };
}

async function buscarDocumentosFiscaisPeriodo(filtros, colunas){
  const empresaId = await obterEmpresaId();
  const inicioISO = new Date(filtros.dataInicio + 'T00:00:00').toISOString();
  const fimISO = new Date(filtros.dataFim + 'T23:59:59.999').toISOString();
  const { data, error } = await buscarTodos(() => supabase
    .from('documentos_fiscais')
    .select(colunas)
    .eq('empresa_id', empresaId)
    .gte('created_at', inicioISO)
    .lte('created_at', fimISO)
    .order('created_at', { ascending: false }));
  if(error) throw error;
  return data || [];
}

async function relatorioFiscalEmitidos(filtros){
  const lista = await buscarDocumentosFiscaisPeriodo(filtros, '*, vendas(numero_venda, clientes(nome))');
  const total = lista.reduce((s, d) => s + Number(d.valor || 0), 0);
  return {
    titulo: 'Documentos fiscais por período',
    colunas: ['Venda', 'Tipo', 'Número', 'Cliente', 'Valor', 'Data', 'Situação'],
    linhas: lista.map(d => [
      d.vendas ? '#' + d.vendas.numero_venda : '—',
      fiscalTipoLabel(d.tipo_documento),
      escapeHtml(d.numero || '—'),
      escapeHtml(d.vendas && d.vendas.clientes ? d.vendas.clientes.nome : '—'),
      formatarReais(d.valor),
      new Date(d.created_at).toLocaleDateString('pt-BR'),
      escapeHtml(fiscalStatusInfo(d.status).texto),
    ]),
    totalizadores: ['', '', '', 'Total', formatarReais(total), '', ''],
  };
}

async function relatorioFiscalPorSituacao(filtros){
  const docs = await buscarDocumentosFiscaisPeriodo(filtros, 'status, valor');
  const porStatus = {};
  docs.forEach(d => {
    porStatus[d.status] = porStatus[d.status] || { qtd: 0, total: 0 };
    porStatus[d.status].qtd += 1;
    porStatus[d.status].total += Number(d.valor || 0);
  });
  const linhas = Object.entries(porStatus).sort((a, b) => b[1].qtd - a[1].qtd);
  return {
    titulo: 'Documentos fiscais por situação',
    colunas: ['Situação', 'Quantidade', 'Valor total'],
    linhas: linhas.map(([status, d]) => [escapeHtml(fiscalStatusInfo(status).texto), d.qtd, formatarReais(d.total)]),
  };
}

async function relatorioFiscalPorTipo(filtros){
  const docs = await buscarDocumentosFiscaisPeriodo(filtros, 'tipo_documento, valor');
  const porTipo = {};
  docs.forEach(d => {
    porTipo[d.tipo_documento] = porTipo[d.tipo_documento] || { qtd: 0, total: 0 };
    porTipo[d.tipo_documento].qtd += 1;
    porTipo[d.tipo_documento].total += Number(d.valor || 0);
  });
  const linhas = Object.entries(porTipo).sort((a, b) => b[1].qtd - a[1].qtd);
  return {
    titulo: 'Documentos fiscais por tipo',
    colunas: ['Tipo', 'Quantidade', 'Valor total'],
    linhas: linhas.map(([tipo, d]) => [escapeHtml(fiscalTipoLabel(tipo)), d.qtd, formatarReais(d.total)]),
  };
}

async function buscarProdutosParaRelatorioEstoque(){
  const colunas = 'id, nome, quantidade_estoque, preco_custo, preco_venda' + (recursos.estoqueMinimo ? ', estoque_minimo' : '') + (recursos.produtoAtivo ? ', ativo' : '');
  const { data, error } = await buscarTodos(() => supabase.from('produtos').select(colunas).order('id', { ascending: true }));
  if(error) throw error;
  return data || [];
}

async function relatorioEstoquePosicao(){
  const produtos = await buscarProdutosParaRelatorioEstoque();
  let custo = 0, venda = 0;
  produtos.forEach(p => {
    const qtd = Math.max(Number(p.quantidade_estoque ?? 0), 0);
    custo += qtd * Number(p.preco_custo ?? 0);
    venda += qtd * Number(p.preco_venda ?? 0);
  });
  const baixos = produtos.filter(p => situacaoEstoque(p) !== 'ok');
  return {
    titulo: 'Posição de estoque',
    metricas: [
      { label: 'Produtos cadastrados', valor: produtos.length.toLocaleString('pt-BR') },
      { label: 'Estoque a preço de custo', valor: formatarReais(custo) },
      { label: 'Estoque a preço de venda', valor: formatarReais(venda) },
      { label: 'Com estoque baixo', valor: baixos.length.toLocaleString('pt-BR') },
    ],
  };
}

async function relatorioEstoqueBaixo(){
  // produto inativo não entra na reposição (o saldo dele continua na "Posição de estoque", que é patrimonial)
  const produtos = (await buscarProdutosParaRelatorioEstoque()).filter(p => p.ativo !== false);
  const baixos = produtos.filter(p => situacaoEstoque(p) !== 'ok')
    .sort((a, b) => Number(a.quantidade_estoque) - Number(b.quantidade_estoque));
  return {
    titulo: 'Estoque baixo',
    colunas: ['Produto', 'Estoque', 'Mínimo'],
    linhas: baixos.slice(0, 30).map(p => [escapeHtml(p.nome), formatarQuantidade(p.quantidade_estoque), recursos.estoqueMinimo && p.estoque_minimo ? formatarQuantidade(p.estoque_minimo) : '—']),
  };
}

async function relatorioProdutosPdvMovel(filtros){
  const {data,error}=await buscarTodos(()=>supabase.from('itens_venda')
    .select('quantidade, subtotal, produto_id, produtos(nome), vendas!inner(criado_em, cancelada_em, pdv_movel_caixa_id, pdv_movel_caixas(numero, aberto_por_nome))')
    .gte('vendas.criado_em',new Date(filtros.dataInicio+'T00:00:00').toISOString())
    .lte('vendas.criado_em',new Date(filtros.dataFim+'T23:59:59.999').toISOString())
    .is('vendas.cancelada_em',null).not('vendas.pdv_movel_caixa_id','is',null).order('id'));
  if(error) throw error;
  const grupos=new Map();
  for(const item of data||[]){const v=item.vendas,c=v.pdv_movel_caixas,key=item.produto_id+':'+v.pdv_movel_caixa_id;
    if(!grupos.has(key))grupos.set(key,{nome:item.produtos?.nome||'Produto',caixa:c?.numero||v.pdv_movel_caixa_id,operador:c?.aberto_por_nome||'Não informado',quantidade:0,total:0});
    const g=grupos.get(key);g.quantidade+=Number(item.quantidade);g.total+=Number(item.subtotal);}
  return {titulo:'PDV Móvel — produtos por caixa',colunas:['Produto','Origem','Caixa','Operador','Quantidade','Total'],
    linhas:[...grupos.values()].map(g=>[escapeHtml(g.nome),'PDV Móvel',escapeHtml(String(g.caixa)),escapeHtml(g.operador),formatarQuantidade(g.quantidade),formatarReais(g.total)])};
}

async function relatorioProdutosCadastrados(filtros){
  const termo = (filtros.busca || '').trim();
  const { data, error } = await buscarTodos(() => {
    let q = supabase.from('produtos').select('id, nome, codigo, preco_custo, preco_venda, quantidade_estoque' + (recursos.produtoAtivo ? ', ativo' : ''));
    if(termo) q = q.ilike('nome', `%${termo}%`);
    return q.order('nome', { ascending: true }).order('id', { ascending: true });
  });
  if(error) throw error;
  const produtos = data || [];
  return {
    titulo: 'Listagem de produtos',
    colunas: ['Produto', 'Código', 'Preço de custo', 'Preço de venda', 'Estoque'],
    linhas: produtos.map(p => [escapeHtml(p.nome) + (p.ativo === false ? ' (inativo)' : ''), escapeHtml(p.codigo || '—'), formatarReais(p.preco_custo || 0), formatarReais(p.preco_venda || 0), formatarQuantidade(p.quantidade_estoque)]),
  };
}

async function relatorioClientesCadastrados(filtros){
  const termo = (filtros.busca || '').trim();
  const { data, error } = await buscarTodos(() => {
    let q = supabase.from('clientes').select('id, nome, cpf, telefone, email, cidade');
    if(termo) q = q.ilike('nome', `%${termo}%`);
    return q.order('nome', { ascending: true }).order('id', { ascending: true });
  });
  if(error) throw error;
  const clientes = data || [];
  return {
    titulo: 'Listagem de clientes',
    colunas: ['Cliente', 'CPF', 'Telefone', 'E-mail', 'Cidade'],
    linhas: clientes.map(c => [escapeHtml(c.nome), escapeHtml(c.cpf || '—'), escapeHtml(c.telefone || '—'), escapeHtml(c.email || '—'), escapeHtml(c.cidade || '—')]),
  };
}

async function relatorioFornecedoresCadastrados(filtros){
  const termo = (filtros.busca || '').trim();
  const { data, error } = await buscarTodos(() => {
    let q = supabase.from('fornecedores').select('id, razao_social, nome_fantasia, cnpj, municipio, uf, telefone');
    if(termo) q = q.ilike('razao_social', `%${termo}%`);
    return q.order('razao_social', { ascending: true }).order('id', { ascending: true });
  });
  if(error) throw error;
  const fornecedores = data || [];
  return {
    titulo: 'Fornecedores cadastrados',
    colunas: ['Fornecedor', 'CNPJ', 'Cidade/UF', 'Telefone'],
    linhas: fornecedores.map(f => [
      escapeHtml(f.nome_fantasia ? `${f.razao_social} (${f.nome_fantasia})` : f.razao_social),
      escapeHtml(formatarDocumento(f.cnpj)),
      escapeHtml([f.municipio, f.uf].filter(Boolean).join(' / ') || '—'),
      escapeHtml(f.telefone || '—'),
    ]),
  };
}

async function relatorioComprasPorFornecedor(filtros){
  const proximoDia = new Date(filtros.dataFim + 'T00:00:00'); proximoDia.setDate(proximoDia.getDate() + 1);
  const { data, error } = await buscarTodos(() => supabase
    .from('notas_entrada')
    .select('id, valor_total, data_emissao, fornecedores(razao_social, cnpj)')
    .gte('data_emissao', filtros.dataInicio)
    .lt('data_emissao', dataLocalISO(proximoDia))
    .order('id', { ascending: true }));
  if(error) throw error;

  const porFornecedor = {};
  (data || []).forEach(n => {
    const chave = n.fornecedores ? (n.fornecedores.cnpj || n.fornecedores.razao_social) : 'sem-fornecedor';
    porFornecedor[chave] = porFornecedor[chave] || { nome: n.fornecedores ? n.fornecedores.razao_social : 'Fornecedor não identificado', qtd: 0, total: 0 };
    porFornecedor[chave].qtd += 1;
    porFornecedor[chave].total += Number(n.valor_total);
  });
  const linhas = Object.values(porFornecedor).sort((a, b) => b.total - a.total);
  const total = linhas.reduce((s, f) => s + f.total, 0);
  return {
    titulo: 'Compras por fornecedor',
    colunas: ['Fornecedor', 'Notas', 'Total comprado'],
    linhas: linhas.map(f => [escapeHtml(f.nome), f.qtd, formatarReais(f.total)]),
    totalizadores: ['Total', '', formatarReais(total)],
  };
}

async function relatorioNotasEntradaPeriodo(filtros){
  const proximoDia = new Date(filtros.dataFim + 'T00:00:00'); proximoDia.setDate(proximoDia.getDate() + 1);
  const { data, error } = await buscarTodos(() => supabase
    .from('notas_entrada')
    .select('id, numero, valor_total, data_emissao, fornecedores(razao_social)')
    .gte('data_emissao', filtros.dataInicio)
    .lt('data_emissao', dataLocalISO(proximoDia))
    .order('data_emissao', { ascending: false })
    .order('id', { ascending: false }));
  if(error) throw error;

  const notas = data || [];
  const total = notas.reduce((s, n) => s + Number(n.valor_total), 0);
  return {
    titulo: 'Notas de entrada por período',
    colunas: ['Número', 'Fornecedor', 'Data de emissão', 'Valor total'],
    linhas: notas.map(n => [escapeHtml(n.numero || '—'), escapeHtml(n.fornecedores ? n.fornecedores.razao_social : '—'), formatarDataBR(n.data_emissao), formatarReais(n.valor_total)]),
    totalizadores: ['', '', 'Total', formatarReais(total)],
  };
}

// Busca as notas de entrada do período, com o embed de fornecedores como INNER JOIN só quando um
// fornecedor específico foi escolhido (é o que permite filtrar por fornecedores.id no PostgREST) —
// sem filtro, usa o mesmo embed "solto" que os outros relatórios de notas já usavam, então uma nota
// sem fornecedor identificado continua aparecendo como "—", em vez de sumir da lista.
async function buscarNotasEntradaComFiltroFornecedor(filtros, colunas){
  const proximoDia = new Date(filtros.dataFim + 'T00:00:00'); proximoDia.setDate(proximoDia.getDate() + 1);
  const selecaoFornecedor = filtros.fornecedorId ? 'fornecedores!inner(razao_social, cnpj)' : 'fornecedores(razao_social, cnpj)';
  const { data, error } = await buscarTodos(() => {
    let q = supabase.from('notas_entrada').select(`${colunas}, ${selecaoFornecedor}`);
    if(filtros.fornecedorId) q = q.eq('fornecedores.id', filtros.fornecedorId);
    return q
      .gte('data_emissao', filtros.dataInicio)
      .lt('data_emissao', dataLocalISO(proximoDia))
      .order('data_emissao', { ascending: false })
      .order('id', { ascending: false });
  });
  if(error) throw error;
  return data || [];
}

async function relatorioNotasPorFornecedor(filtros){
  const notas = await buscarNotasEntradaComFiltroFornecedor(filtros, 'id, numero, valor_total, data_emissao');
  const total = notas.reduce((s, n) => s + Number(n.valor_total), 0);
  return {
    titulo: filtros.fornecedorNome ? `Notas de ${filtros.fornecedorNome}` : 'Notas por fornecedor',
    colunas: ['Número', 'Fornecedor', 'Data de emissão', 'Valor total'],
    linhas: notas.map(n => [escapeHtml(n.numero || '—'), escapeHtml(n.fornecedores ? n.fornecedores.razao_social : '—'), formatarDataBR(n.data_emissao), formatarReais(n.valor_total)]),
    totalizadores: ['', '', 'Total', formatarReais(total)],
  };
}

async function relatorioNotasEntradaItens(filtros){
  const notas = await buscarNotasEntradaComFiltroFornecedor(filtros, 'id, numero, data_emissao');
  const colunas = ['Nota', 'Fornecedor', 'Data', 'Item', 'Quantidade', 'Valor unitário', 'Valor total'];
  if(notas.length === 0){
    return { titulo: 'Itens das notas de entrada', colunas, linhas: [] };
  }

  const notaPorId = {};
  notas.forEach(n => { notaPorId[n.id] = n; });

  const { data: itens, error } = await buscarTodos(() => supabase
    .from('notas_entrada_itens')
    .select('nota_entrada_id, descricao, quantidade, valor_unitario, valor_total')
    .in('nota_entrada_id', notas.map(n => n.id))
    .order('nota_entrada_id', { ascending: true }));
  if(error) throw error;

  const listaItens = itens || [];
  const total = listaItens.reduce((s, it) => s + Number(it.valor_total), 0);
  return {
    titulo: filtros.fornecedorNome ? `Itens das notas de ${filtros.fornecedorNome}` : 'Itens das notas de entrada',
    colunas,
    linhas: listaItens.map(it => {
      const nota = notaPorId[it.nota_entrada_id];
      return [
        escapeHtml(nota ? (nota.numero || '—') : '—'),
        escapeHtml(nota && nota.fornecedores ? nota.fornecedores.razao_social : '—'),
        nota ? formatarDataBR(nota.data_emissao) : '—',
        escapeHtml(it.descricao),
        formatarQuantidade(it.quantidade),
        formatarReais(it.valor_unitario),
        formatarReais(it.valor_total),
      ];
    }),
    totalizadores: ['', '', '', '', '', 'Total', formatarReais(total)],
  };
}

// Os relatórios do Módulo Bar NÃO ficam aqui — são um módulo comercial opcional, então vivem só
// dentro do próprio Módulo Bar (aba "Relatórios"), mais abaixo, junto do restante do código do Bar.
