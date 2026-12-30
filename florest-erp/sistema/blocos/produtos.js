// ---------- Produtos ----------
const PRODUTOS_POR_PAGINA = 50;
let produtosPagina = 1;
let produtosTermo = '';
let produtosReq = 0;
let produtosSituacao = 'ativos';   // ativos | inativos | todos  (padrão: só ativos)

function renderProdutos(lista){
  const body = $('tabela-produtos-body');
  const empty = $('produtos-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.textContent = produtosTermo.trim()
      ? 'Nenhum produto encontrado para esta busca e filtro.'
      : (recursos.produtoAtivo && produtosSituacao === 'inativos'
          ? 'Nenhum produto inativo.'
          : 'Nenhum produto encontrado. Clique em "+ Novo produto" ou "Importar produtos" para começar.');
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(p => {
    const tr = document.createElement('tr');
    const inativo = recursos.produtoAtivo && p.ativo === false;
    if(inativo) tr.className = 'produto-inativo';
    tr.innerHTML = `
      <td>${escapeHtml(p.codigo || '—')}</td>
      <td><div class="cliente-nome">${escapeHtml(p.nome)}${inativo ? ' <span class="status-badge status-neutro">Inativo</span>' : ''}</div></td>
      <td>${escapeHtml(p.gtin || '—')}</td>
      <td>${escapeHtml(p.unidade_comercial || '—')}</td>
      <td>${formatarReais(p.preco_venda)}</td>
      <td>${formatarReais(p.preco_custo)}</td>
      <td>${formatarQuantidade(p.quantidade_estoque)}</td>
      <td style="text-align:right; white-space:nowrap;"><button class="link-btn" data-id="${p.id}">Editar</button>${podeGerenciarSituacaoProduto() ? ` <button type="button" class="link-btn ${inativo ? '' : 'link-btn-perigo'}" data-situacao="${inativo ? 'reativar' : 'inativar'}">${inativo ? 'Reativar' : 'Inativar'}</button>` : ''}</td>
    `;
    tr.querySelector('.link-btn').addEventListener('click', () => abrirModalProduto(p));
    const btnSituacao = tr.querySelector('[data-situacao]');
    if(btnSituacao) btnSituacao.addEventListener('click', () => abrirModalSituacaoProduto(p, btnSituacao.dataset.situacao));
    body.appendChild(tr);
  });
}

// A lista é paginada e pesquisada no servidor: funciona com milhares de produtos.
async function carregarProdutos(pagina = 1){
  const req = ++produtosReq;
  produtosPagina = pagina;
  const ini = (pagina - 1) * PRODUTOS_POR_PAGINA;
  const t = termoSeguro(produtosTermo);

  $('filtro-produto-situacao').classList.toggle('hidden', !recursos.produtoAtivo);
  let q = aplicarFiltroSituacao(supabase.from('produtos').select('*', { count: 'exact' }), produtosSituacao);
  if(t) q = q.or(`nome.ilike.%${t}%,codigo.ilike.%${t}%,gtin.ilike.%${t}%,referencia.ilike.%${t}%`);
  const { data, error, count } = await q
    .order('nome', { ascending: true })
    .order('id', { ascending: true })
    .range(ini, ini + PRODUTOS_POR_PAGINA - 1);

  if(req !== produtosReq) return; // chegou uma resposta mais nova
  if(error){
    console.error(error);
    return;
  }
  renderProdutos(data || []);
  renderPaginacao('produtos-paginacao', { pagina, total: count || 0, porPagina: PRODUTOS_POR_PAGINA, aoMudar: carregarProdutos });
}

$('busca-produto').addEventListener('input', debounce((e) => {
  produtosTermo = e.target.value;
  carregarProdutos(1);
}, 250));

// Define o valor de um campo; se for uma lista (select) sem essa opção, cria a opção para não perder o dado.
function definirValorCampo(el, valor){
  const v = valor === null || valor === undefined ? '' : String(valor);
  if(el.tagName === 'SELECT' && v && ![...el.options].some(o => o.value === v)){
    const opt = document.createElement('option');
    opt.value = v; opt.textContent = v;
    el.appendChild(opt);
  }
  el.value = v;
}

function abrirModalProduto(produto){
  $('produto-msg').innerHTML = '';
  $('form-produto').reset();

  if(produto){
    $('modal-produto-titulo').textContent = 'Editar produto';
    $('produto-id').value = produto.id;
    $('produto-codigo').value = produto.codigo || '';
    $('produto-nome').value = produto.nome || '';
    $('produto-referencia').value = produto.referencia || '';
    $('produto-preco-venda').value = produto.preco_venda ?? '';
    $('produto-preco-custo').value = produto.preco_custo ?? '';

    $('produto-tipo-fiscal').value = produto.tipo_fiscal || 'produto';
    $('produto-gtin').value = produto.gtin || '';
    $('produto-ncm').value = produto.ncm || '';
    $('produto-cest').value = produto.cest || '';
    // Edição: preserva exatamente o CFOP já salvo. Nunca sobrescrever com 5102 aqui.
    $('produto-cfop').value = produto.cfop || '';
    definirValorCampo($('produto-origem'), produto.origem_mercadoria);
    definirValorCampo($('produto-unidade'), produto.unidade_comercial);
    definirValorCampo($('produto-cst'), produto.cst_csosn);
    $('produto-aliquota').value = produto.aliquota_icms ?? '';
    definirValorCampo($('produto-cst-pis'), produto.cst_pis);
    definirValorCampo($('produto-cst-cofins'), produto.cst_cofins);
    $('produto-codigo-servico').value = produto.codigo_servico || '';
    $('produto-cod-trib-municipal').value = produto.codigo_tributacao_municipal || '';
    $('produto-municipio-incidencia').value = produto.municipio_incidencia || '';
    $('produto-iss').value = produto.iss ?? '';
  } else {
    $('modal-produto-titulo').textContent = 'Novo produto';
    $('produto-id').value = '';
    $('produto-tipo-fiscal').value = 'produto';
    // Produto novo: CFOP mais comum do fluxo de venda de balcão, já vem sugerido, mas
    // continua editável para quem precisar de um CFOP diferente nesta operação.
    $('produto-cfop').value = '5102';
  }

  $('produto-venda-granel').checked = !!(produto && produto.venda_granel);
  alternarSecaoFiscal();
  atualizarSituacaoNoModalProduto(produto);
  $('modal-produto').classList.remove('hidden');
}

// Botão "Inativar produto" / "Reativar produto" e histórico de situação (quem e quando) no cadastro.
let produtoModalAtual = null;
async function atualizarSituacaoNoModalProduto(produto){
  produtoModalAtual = produto || null;
  const btn = $('btn-produto-situacao');
  const info = $('produto-situacao-info');
  info.classList.add('hidden');
  info.innerHTML = '';
  const mostrar = !!produto && podeGerenciarSituacaoProduto();
  btn.classList.toggle('hidden', !mostrar);
  if(!mostrar) return;
  const inativo = produto.ativo === false;
  btn.textContent = inativo ? 'Reativar produto' : 'Inativar produto';
  btn.className = inativo ? 'btn-secondary' : 'btn-perigo';
  btn.style.cssText = 'width:auto; margin-right:auto;';
  if(!(produto.inativado_em || produto.reativado_em)) return;
  const { data } = await supabase.from('produtos_situacao_historico')
    .select('acao, usuario_nome, motivo, criado_em')
    .eq('produto_id', produto.id).order('criado_em', { ascending: false }).limit(5);
  if(produtoModalAtual !== produto || !data || !data.length) return;
  info.innerHTML = '<strong>Histórico de situação</strong><br>' + data.map(h =>
    `${h.acao === 'inativado' ? 'Inativado' : 'Reativado'} em ${escapeHtml(new Date(h.criado_em).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' }))} por ${escapeHtml(h.usuario_nome || 'usuário')}${h.motivo ? ' — ' + escapeHtml(h.motivo) : ''}`
  ).join('<br>');
  info.classList.remove('hidden');
}

function alternarSecaoFiscal(){
  const ehServico = $('produto-tipo-fiscal').value === 'servico';
  $('produto-fiscal-produto').classList.toggle('hidden', ehServico);
  $('produto-fiscal-servico').classList.toggle('hidden', !ehServico);
  $('produto-granel-wrap').classList.toggle('hidden', ehServico || !recursos.vendaGranel);
}
$('produto-tipo-fiscal').addEventListener('change', alternarSecaoFiscal);

function fecharModalProduto(){
  $('modal-produto').classList.add('hidden');
}

$('btn-novo-produto').addEventListener('click', () => abrirModalProduto(null));
$('btn-produto-situacao').addEventListener('click', () => {
  if(!produtoModalAtual) return;
  abrirModalSituacaoProduto(produtoModalAtual, produtoModalAtual.ativo === false ? 'reativar' : 'inativar');
});
$('filtro-produto-situacao').addEventListener('change', (e) => {
  produtosSituacao = e.target.value;
  carregarProdutos(1);
});
$('btn-cancelar-produto').addEventListener('click', fecharModalProduto);
$('modal-produto').addEventListener('click', (e) => {
  if(e.target.id === 'modal-produto') fecharModalProduto();
});

// Evita cadastrar manualmente um produto repetido (mesmo código de barras ou código interno).
async function verificarDuplicidadeProduto(payload, idAtual){
  const testes = [];
  if(payload.gtin){
    const variantes = variantesGtin(payload.gtin);
    testes.push({ rotulo: 'código de barras', consulta: () => supabase.from('produtos').select('id, nome').in('gtin', variantes.length ? variantes : [payload.gtin]) });
  }
  if(payload.codigo){
    testes.push({ rotulo: 'código interno', consulta: () => supabase.from('produtos').select('id, nome').eq('codigo', payload.codigo) });
  }
  for(const t of testes){
    let q = t.consulta();
    if(idAtual) q = q.neq('id', idAtual);
    const { data, error } = await q.limit(1);
    if(error) throw error;
    if(data && data.length) return `Já existe um produto com este ${t.rotulo}: “${data[0].nome}”.`;
  }
  return null;
}

$('form-produto').addEventListener('submit', async (e) => {
  e.preventDefault();

  const id = $('produto-id').value;
  const tipoFiscal = $('produto-tipo-fiscal').value;

  const referencia = $('produto-referencia').value.trim();
  if(referencia && !/^[0-9]+$/.test(referencia)){
    $('produto-msg').textContent = 'A referência deve conter somente números.';
    return;
  }

  // Estoque (quantidade_estoque/estoque_minimo) não faz parte deste formulário: fica de fora
  // do payload tanto no insert (o banco grava quantidade_estoque = 0 por padrão) quanto no
  // update (não altera o que já está salvo). Ajuste de estoque é feito só pela tela de Estoque,
  // por Nota Fiscal de Entrada ou pelas vendas.
  const payload = {
    nome: $('produto-nome').value.trim(),
    referencia: $('produto-referencia').value.trim() || null,
    preco_venda: parseFloat($('produto-preco-venda').value),
    preco_custo: $('produto-preco-custo').value ? parseFloat($('produto-preco-custo').value) : null,
    tipo_fiscal: tipoFiscal,
    gtin: $('produto-gtin').value.trim() || null,
    ncm: $('produto-ncm').value.trim() || null,
    cest: $('produto-cest').value.trim() || null,
    cfop: $('produto-cfop').value.trim() || null,
    origem_mercadoria: $('produto-origem').value.trim() || null,
    unidade_comercial: $('produto-unidade').value.trim() || null,
    cst_csosn: $('produto-cst').value.trim() || null,
    aliquota_icms: $('produto-aliquota').value ? parseFloat($('produto-aliquota').value) : null,
    cst_pis: $('produto-cst-pis').value.trim() || null,
    cst_cofins: $('produto-cst-cofins').value.trim() || null,
    codigo_servico: $('produto-codigo-servico').value.trim() || null,
    codigo_tributacao_municipal: $('produto-cod-trib-municipal').value.trim() || null,
    municipio_incidencia: $('produto-municipio-incidencia').value.trim() || null,
    iss: $('produto-iss').value ? parseFloat($('produto-iss').value) : null,
  };

  // "Vender a granel" (Migration 035): só é enviado quando o banco já tem a coluna; serviço nunca é granel.
  if(recursos.vendaGranel){
    payload.venda_granel = tipoFiscal !== 'servico' && $('produto-venda-granel').checked;
    if(payload.venda_granel && !payload.unidade_comercial){
      $('produto-msg').innerHTML = '<div class="msg error">Para vender a granel, selecione a Unidade comercial do produto (ex.: KG) em “Outros dados fiscais”.</div>';
      return;
    }
  }

  const btn = $('btn-salvar-produto');
  btn.disabled = true;
  btn.textContent = 'Salvando...';
  $('produto-msg').innerHTML = '';

  try {
    const duplicado = await verificarDuplicidadeProduto(payload, id);
    if(duplicado){
      $('produto-msg').innerHTML = `<div class="msg error">${escapeHtml(duplicado)}</div>`;
      return;
    }

    let error;
    if(id){
      ({ error } = await supabase.from('produtos').update(payload).eq('id', id));
    } else {
      const empresaId = await obterEmpresaId();
      ({ error } = await supabase.from('produtos').insert({ ...payload, empresa_id: empresaId }));
    }
    if(error) throw error;

    fecharModalProduto();
    carregarProdutos(produtosPagina);
  } catch(err){
    $('produto-msg').innerHTML = `<div class="msg error">Erro ao salvar: ${escapeHtml(err.message || err)}</div>`;
  } finally {
    btn.disabled = false;
    btn.textContent = 'Salvar';
  }
});

// ---------- Importar produtos (Excel/CSV) ----------
// A leitura, o mapeamento de colunas, a prévia e a validação ficam no importador.js (genérico).
// Aqui ficam só as regras do DistGestor: quais campos existem, como consultar o que já está
// cadastrado (no servidor, em lotes — nunca baixando o cadastro todo) e como gravar.
function dividirEmLotes(lista, tamanho){
  const lotes = [];
  for(let i = 0; i < lista.length; i += tamanho) lotes.push(lista.slice(i, i + tamanho));
  return lotes;
}

async function consultarProdutosExistentes(chaves, { aoProgredir } = {}){
  // chaves.gtin vem sem zeros à esquerda; consultamos as formas equivalentes (EAN-13, GTIN-14...).
  const gtins = new Set();
  (chaves.gtin || []).forEach(k => variantesGtin(k).forEach(v => gtins.add(v)));
  const tarefas = [
    ...dividirEmLotes([...gtins], 200).map(valores => ({ campo: 'gtin', valores })),
    ...dividirEmLotes(chaves.codigo || [], 100).map(valores => ({ campo: 'codigo', valores })),
  ];
  const achados = new Map();
  let feitas = 0, proxima = 0;

  // A RLS do banco garante que só produtos da própria empresa são retornados.
  // (Evolução futura: trocar por uma função RPC no servidor que receba as chaves de uma vez.)
  const trabalhador = async () => {
    while(proxima < tarefas.length){
      const t = tarefas[proxima++];
      const { data, error } = await supabase.from('produtos').select('id, nome, codigo, gtin').in(t.campo, t.valores);
      if(error) throw error;
      (data || []).forEach(p => achados.set(p.id, p));
      feitas++;
      if(aoProgredir) aoProgredir(feitas, tarefas.length);
    }
  };
  await Promise.all([trabalhador(), trabalhador(), trabalhador(), trabalhador()]);
  return [...achados.values()];
}

function montarProdutoParaGravar(d){
  const produto = {
    codigo: d.codigo ?? null,
    nome: d.nome,
    gtin: d.gtin ?? null,
    unidade_comercial: d.unidade_comercial ?? null,
    preco_venda: d.preco_venda ?? 0,   // a coluna é NOT NULL: sem preço na planilha grava 0,00 (a prévia mostra o aviso)
    preco_custo: d.preco_custo ?? null,
    quantidade_estoque: d.quantidade_estoque ?? 0,
    tipo_fiscal: 'produto',
    // Dados fiscais: só entram se vieram no arquivo. Nada é inventado ou "completado".
    ncm: d.ncm ?? null,
    cest: d.cest ?? null,
    cfop: d.cfop ?? null,
    origem_mercadoria: d.origem_mercadoria ?? null,
    cst_csosn: d.cst_csosn ?? null,
    aliquota_icms: d.aliquota_icms ?? null,
    cst_pis: d.cst_pis ?? null,
    cst_cofins: d.cst_cofins ?? null,
  };
  if(recursos.estoqueMinimo) produto.estoque_minimo = d.estoque_minimo ?? null;
  if(recursos.categoria) produto.categoria = d.categoria ?? null;
  return produto;
}

function traduzirErroGravacaoProduto(err){
  if(err && (err.code === '23505' || /duplicate key/i.test(err.message || ''))) return 'Já existe um produto com o mesmo código de barras ou código interno.';
  return (err && err.message) || 'Erro ao gravar.';
}

async function gravarLoteProdutos(linhas){
  // empresa_id vem SEMPRE da sessão do usuário (nunca do arquivo).
  const empresaId = await obterEmpresaId();
  const registros = linhas.map(l => ({ ...montarProdutoParaGravar(l.dados), empresa_id: empresaId }));

  const { error } = await supabase.from('produtos').insert(registros);
  if(!error) return { criados: registros.length, falhas: [] };

  // Se o lote falhou, grava um a um para descobrir exatamente qual linha tem problema.
  let criados = 0;
  const falhas = [];
  for(let i = 0; i < registros.length; i++){
    const { error: erroLinha } = await supabase.from('produtos').insert(registros[i]);
    if(erroLinha) falhas.push({ indice: linhas[i].indice, mensagem: traduzirErroGravacaoProduto(erroLinha) });
    else criados++;
  }
  return { criados, falhas };
}

function configImportacaoProdutos(){
  const unidadesValidas = [...document.querySelectorAll('#produto-unidade option')].map(o => o.value).filter(Boolean);
  const campos = [
    { chave: 'nome', rotulo: 'Nome do produto', tipo: 'texto', max: 200, obrigatorio: true, grupo: 'Dados do produto',
      apelidos: ['descricao', 'descrição', 'produto', 'nome', 'descricao do produto', 'nome do produto', 'descricao produto', 'desc produto', 'descr produto', 'mercadoria', 'item'] },
    { chave: 'codigo', rotulo: 'Código interno', tipo: 'texto', max: 60, grupo: 'Dados do produto',
      apelidos: ['codigo', 'código', 'cod', 'cod interno', 'codigo interno', 'sku', 'referencia', 'ref', 'codigo produto', 'cod produto', 'codigo do produto'] },
    { chave: 'gtin', rotulo: 'Código de barras / GTIN', tipo: 'gtin', grupo: 'Dados do produto',
      apelidos: ['ean', 'gtin', 'ean13', 'ean 13', 'codigo de barras', 'cod barras', 'cod de barras', 'cod barra', 'codbarras', 'codigo barras', 'barras', 'gtin ean', 'ean gtin', 'cod ean', 'codigo ean'] },
    { chave: 'unidade_comercial', rotulo: 'Unidade', tipo: 'unidade', max: 6, validas: unidadesValidas, grupo: 'Dados do produto',
      apelidos: ['un', 'und', 'unid', 'unidade', 'unidade de medida', 'medida', 'um', 'unidade comercial'] },
    { chave: 'preco_venda', rotulo: 'Preço de venda', tipo: 'moeda', casas: 2, grupo: 'Dados do produto',
      dica: 'Opcional. Sem preço, o produto é gravado com R$ 0,00 (o banco exige um valor) e aparece com aviso.',
      apelidos: ['vl venda', 'vlr venda', 'vl unitario', 'vlr unitario', 'preco venda', 'preço venda', 'preco de venda', 'valor venda', 'valor de venda', 'venda', 'pv', 'preco', 'preço', 'preco unitario', 'valor unitario', 'preco varejo'] },
    { chave: 'preco_custo', rotulo: 'Preço de custo', tipo: 'moeda', casas: 4, grupo: 'Dados do produto',
      apelidos: ['vl custo', 'vlr custo', 'custo', 'preco custo', 'preço custo', 'preco de custo', 'valor custo', 'valor de custo', 'preco compra', 'preco de compra', 'custo unitario', 'custo medio', 'custo reposicao'] },
    { chave: 'quantidade_estoque', rotulo: 'Estoque (saldo)', tipo: 'quantidade', casas: 4, grupo: 'Dados do produto',
      apelidos: ['saldo', 'estoque', 'qtd', 'qtde', 'quantidade', 'saldo estoque', 'estoque atual', 'saldo atual', 'qtd estoque', 'quantidade em estoque'],
      dica: 'Vira o estoque inicial do produto.' },
  ];
  if(recursos.estoqueMinimo){
    campos.push({ chave: 'estoque_minimo', rotulo: 'Estoque mínimo', tipo: 'quantidade', casas: 4, grupo: 'Dados do produto',
      apelidos: ['estoque minimo', 'minimo', 'est minimo', 'estq minimo', 'qtd minima', 'estoque min'] });
  }
  if(recursos.categoria){
    campos.push({ chave: 'categoria', rotulo: 'Categoria', tipo: 'texto', max: 80, grupo: 'Dados do produto',
      apelidos: ['categoria', 'grupo', 'departamento', 'familia', 'secao', 'linha', 'grupo produto'] });
  }
  campos.push(
    { chave: 'ncm', rotulo: 'NCM', tipo: 'digitos', tam: 8, zerosDeNumero: true, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['ncm', 'ncm sh', 'classificacao fiscal'] },
    { chave: 'cest', rotulo: 'CEST', tipo: 'digitos', tam: 7, zerosDeNumero: true, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['cest'] },
    { chave: 'cfop', rotulo: 'CFOP', tipo: 'digitos', tam: 4, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['cfop'] },
    { chave: 'origem_mercadoria', rotulo: 'Origem da mercadoria', tipo: 'digitos', tam: 1, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['origem', 'origem mercadoria', 'origem da mercadoria'] },
    { chave: 'cst_csosn', rotulo: 'CST / CSOSN (ICMS)', tipo: 'digitos', tam: [2, 3], preencherZeros: true, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['cst', 'csosn', 'cst icms', 'cst csosn', 'cst/csosn'] },
    { chave: 'aliquota_icms', rotulo: 'Alíquota de ICMS (%)', tipo: 'percentual', grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['aliquota icms', 'icms', 'aliq icms', 'aliquota', 'alíquota icms'] },
    { chave: 'cst_pis', rotulo: 'CST PIS', tipo: 'digitos', tam: 2, preencherZeros: true, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['cst pis', 'pis cst'] },
    { chave: 'cst_cofins', rotulo: 'CST COFINS', tipo: 'digitos', tam: 2, preencherZeros: true, grupo: 'Dados fiscais (opcionais — ficam vazios se não forem mapeados)', apelidos: ['cst cofins', 'cofins cst'] },
  );

  return {
    titulo: 'Importar produtos',
    nomeModelo: 'modelo-importacao-produtos.csv',
    campos,
    chavesDuplicidade: [
      { campo: 'gtin', rotulo: 'código de barras', normalizar: chaveGtin },
      { campo: 'codigo', rotulo: 'código interno', normalizar: v => String(v).trim() },
    ],
    consultarExistentes: consultarProdutosExistentes,
    gravarLote: gravarLoteProdutos,
    validarLinha: (d) => {
      const avisos = [];
      if(d.preco_venda === null || d.preco_venda === undefined) avisos.push('Preço de venda não informado — será gravado como R$ 0,00');
      else if(d.preco_venda === 0) avisos.push('Preço de venda igual a zero');
      if(d.preco_custo && d.preco_venda && d.preco_custo > d.preco_venda) avisos.push('Preço de custo maior que o preço de venda');
      return { avisos };
    },
    aoConcluir: () => {
      if(!$('view-produtos').classList.contains('hidden')) carregarProdutos(1);
    },
  };
}

$('btn-importar-produtos').addEventListener('click', () => abrirImportador(configImportacaoProdutos()));

// ---------- Inativar / Reativar produto (Migration 046) ----------
// Nunca exclui: o produto sai de circulação (PDV, Bar, compostos, Otimizador fiscal e demais seleções de venda/lançamento),
// mas histórico, estoque, vendas e documentos fiscais continuam intactos. A regra é aplicada no BANCO; a tela só reflete.
let produtoSituacaoAlvo = null;
let produtoSituacaoAcao = null;
let produtoSituacaoOcupado = false;

async function abrirModalSituacaoProduto(produto, acao){
  produtoSituacaoAlvo = produto;
  produtoSituacaoAcao = acao;
  produtoSituacaoOcupado = false;
  const inativar = acao === 'inativar';
  $('produto-situacao-msg').innerHTML = '';
  $('produto-situacao-impactos').innerHTML = '';
  $('produto-situacao-motivo').value = '';
  $('produto-situacao-motivo-campo').classList.toggle('hidden', !inativar);
  $('produto-situacao-titulo').textContent = inativar ? 'Inativar produto?' : 'Reativar produto?';
  $('produto-situacao-texto').innerHTML = inativar
    ? `<strong>${escapeHtml(produto.nome)}</strong> deixará de aparecer no PDV, no Bar/Restaurante, nos produtos compostos, no Otimizador fiscal e nas demais telas de venda e lançamento, e não poderá ser vendido nem lançado. O produto <strong>não é excluído</strong>: vendas antigas, notas fiscais, movimentações e o saldo de estoque (${escapeHtml(formatarQuantidade(produto.quantidade_estoque))}) continuam exatamente como estão. Você pode reativá-lo quando quiser.`
    : `<strong>${escapeHtml(produto.nome)}</strong> voltará a aparecer nas buscas e poderá ser vendido e lançado normalmente. O saldo de estoque não é alterado.`;
  const btn = $('btn-produto-situacao-confirmar');
  btn.disabled = false;
  btn.textContent = inativar ? 'Sim, inativar produto' : 'Sim, reativar produto';
  btn.className = inativar ? 'btn-perigo' : 'btn-primary';
  btn.style.width = 'auto';
  $('modal-produto-situacao').classList.remove('hidden');

  if(inativar){
    // Aviso de impacto (somente leitura): comandas abertas, compostos que usam o produto e atalhos do PDV.
    const { data, error } = await supabase.rpc('produto_inativacao_verificar', { p_produto_id: produto.id });
    if(error || produtoSituacaoAlvo !== produto) return;
    const itens = [];
    if(Number(data.comandas_pdv_abertas) > 0) itens.push(`${data.comandas_pdv_abertas} comanda(s) aberta(s) do PDV com este produto — continuam podendo ser fechadas ou canceladas normalmente.`);
    if(Number(data.comandas_bar_abertas) > 0) itens.push(`${data.comandas_bar_abertas} mesa(s)/comanda(s) aberta(s) do Bar com este produto — continuam podendo ser fechadas ou canceladas normalmente.`);
    if(Array.isArray(data.compostos_que_usam) && data.compostos_que_usam.length) itens.push(`Usado em produto(s) composto(s) do Bar: ${data.compostos_que_usam.map(escapeHtml).join(', ')}. Esses compostos não poderão ser vendidos até você trocar este produto na receita/escolhas.`);
    if(Number(data.atalhos_pdv) > 0) itens.push(`Está em ${data.atalhos_pdv} atalho(s) do PDV — o botão deixa de aparecer enquanto o produto estiver inativo.`);
    if(itens.length) $('produto-situacao-impactos').innerHTML = '<strong>Atenção:</strong><ul>' + itens.map(t => `<li>${t}</li>`).join('') + '</ul>';
  }
}

function fecharModalSituacaoProduto(){
  $('modal-produto-situacao').classList.add('hidden');
  produtoSituacaoAlvo = null;
}
$('btn-produto-situacao-voltar').addEventListener('click', fecharModalSituacaoProduto);
$('modal-produto-situacao').addEventListener('click', (e) => { if(e.target.id === 'modal-produto-situacao') fecharModalSituacaoProduto(); });

$('btn-produto-situacao-confirmar').addEventListener('click', async () => {
  const p = produtoSituacaoAlvo;
  if(!p || produtoSituacaoOcupado) return;
  produtoSituacaoOcupado = true;   // trava duplo clique
  const btn = $('btn-produto-situacao-confirmar');
  btn.disabled = true;
  const inativar = produtoSituacaoAcao === 'inativar';
  $('produto-situacao-msg').innerHTML = '';
  const { error } = inativar
    ? await supabase.rpc('produto_inativar', { p_produto_id: p.id, p_motivo: $('produto-situacao-motivo').value.trim() || null })
    : await supabase.rpc('produto_reativar', { p_produto_id: p.id });
  if(error){
    produtoSituacaoOcupado = false;
    btn.disabled = false;
    $('produto-situacao-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  fecharModalSituacaoProduto();
  fecharModalProduto();
  // caches que poderiam ainda mostrar o produto: busca do PDV e catálogo de compostos do Bar
  pdvCache.clear();
  barProdutosCatalogoCache = null;
  barCardapioCache = [];
  $('produtos-msg').innerHTML = `<div class="msg success">Produto "${escapeHtml(p.nome)}" ${inativar ? 'inativado. Ele não aparece mais para novas vendas e lançamentos; o histórico e o estoque foram mantidos.' : 'reativado. Ele já pode ser vendido e lançado novamente.'}</div>`;
  carregarProdutos(produtosPagina);
  if(!$('view-estoque').classList.contains('hidden')) carregarEstoque(estoquePagina);
});
