// ---------- Estoque ----------
// Estoque baixo = quantidade <= estoque mínimo do produto (definido em Produtos/Estoque).
// Produto sem estoque mínimo só é sinalizado quando está zerado.
// Enquanto a coluna estoque_minimo não existir no banco, vale o alerta antigo (5 unidades).
const ESTOQUE_POR_PAGINA = 50;
let estoquePagina = 1;
let estoqueTermo = '';
let estoqueReq = 0;

function renderEstoque(lista){
  const body = $('tabela-estoque-body');
  const empty = $('estoque-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(p => {
    const situacao = situacaoEstoque(p);
    const rotulo = situacao === 'zerado' ? 'Sem estoque' : (situacao === 'baixo' ? 'Estoque baixo' : 'OK');
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>
        <div class="cliente-nome">${escapeHtml(p.nome)}${recursos.produtoAtivo && p.ativo === false ? ' <span class="status-badge status-neutro">Inativo</span>' : ''}</div>
        <div class="cliente-sub">${[p.codigo, p.gtin].filter(Boolean).map(escapeHtml).join(' · ')}</div>
      </td>
      <td>${formatarQuantidade(p.quantidade_estoque)}</td>
      <td>${recursos.estoqueMinimo && p.estoque_minimo ? formatarQuantidade(p.estoque_minimo) : '—'}</td>
      <td><span class="status-badge ${situacao === 'ok' ? 'status-ok' : 'status-baixo'}">${rotulo}</span></td>
      <td style="text-align:right;"><button class="link-btn" data-id="${p.id}">Ajustar</button></td>
    `;
    tr.querySelector('.link-btn').addEventListener('click', () => abrirModalEstoque(p));
    body.appendChild(tr);
  });
}

function colunasEstoque(){
  return 'id, nome, codigo, gtin, quantidade_estoque' + (recursos.estoqueMinimo ? ', estoque_minimo' : '') + (recursos.produtoAtivo ? ', ativo' : '');
}

async function carregarEstoque(pagina = 1){
  const req = ++estoqueReq;
  estoquePagina = pagina;
  const t = termoSeguro(estoqueTermo);
  $('filtro-estoque-situacao').classList.toggle('hidden', !recursos.produtoAtivo);
  const situacaoEstoqueFiltro = $('filtro-estoque-situacao').value;
  const comBusca = (q) => aplicarFiltroSituacao(t ? q.or(`nome.ilike.%${t}%,codigo.ilike.%${t}%,gtin.ilike.%${t}%`) : q, situacaoEstoqueFiltro);

  if($('estoque-so-baixo').checked){
    // Comparar duas colunas (quantidade x mínimo) não é possível no filtro do servidor:
    // lê só as colunas necessárias, em páginas, e filtra aqui.
    const { data, error } = await buscarTodos(() =>
      comBusca(supabase.from('produtos').select(colunasEstoque())).order('nome', { ascending: true }).order('id', { ascending: true }));
    if(req !== estoqueReq) return;
    if(error){ console.error(error); return; }
    const baixos = data.filter(p => situacaoEstoque(p) !== 'ok');
    const ini = (pagina - 1) * ESTOQUE_POR_PAGINA;
    renderEstoque(baixos.slice(ini, ini + ESTOQUE_POR_PAGINA));
    renderPaginacao('estoque-paginacao', { pagina, total: baixos.length, porPagina: ESTOQUE_POR_PAGINA, aoMudar: carregarEstoque });
    return;
  }

  const ini = (pagina - 1) * ESTOQUE_POR_PAGINA;
  const { data, error, count } = await comBusca(supabase.from('produtos').select(colunasEstoque(), { count: 'exact' }))
    .order('nome', { ascending: true })
    .order('id', { ascending: true })
    .range(ini, ini + ESTOQUE_POR_PAGINA - 1);
  if(req !== estoqueReq) return;
  if(error){ console.error(error); return; }
  renderEstoque(data || []);
  renderPaginacao('estoque-paginacao', { pagina, total: count || 0, porPagina: ESTOQUE_POR_PAGINA, aoMudar: carregarEstoque });
}

$('busca-estoque').addEventListener('input', debounce((e) => {
  estoqueTermo = e.target.value;
  carregarEstoque(1);
}, 250));
$('estoque-so-baixo').addEventListener('change', () => carregarEstoque(1));

$('filtro-estoque-situacao').addEventListener('change', () => carregarEstoque(1));


function abrirModalEstoque(produto){
  $('estoque-msg').innerHTML = '';
  $('estoque-produto-id').value = produto.id;
  $('estoque-quantidade').value = produto.quantidade_estoque ?? 0;
  $('estoque-minimo').value = produto.estoque_minimo ?? '';
  $('estoque-minimo-campo').classList.toggle('hidden', !recursos.estoqueMinimo);
  $('modal-estoque-titulo').textContent = 'Ajustar estoque — ' + produto.nome;
  $('modal-estoque').classList.remove('hidden');
}

function fecharModalEstoque(){
  $('modal-estoque').classList.add('hidden');
}

$('btn-cancelar-estoque').addEventListener('click', fecharModalEstoque);
$('modal-estoque').addEventListener('click', (e) => {
  if(e.target.id === 'modal-estoque') fecharModalEstoque();
});

$('form-estoque').addEventListener('submit', async (e) => {
  e.preventDefault();

  const id = $('estoque-produto-id').value;
  const novaQuantidade = parseFloat($('estoque-quantidade').value);
  const atualizacao = { quantidade_estoque: novaQuantidade };
  if(recursos.estoqueMinimo){
    atualizacao.estoque_minimo = $('estoque-minimo').value !== '' ? parseFloat($('estoque-minimo').value) : null;
  }

  const btn = $('btn-salvar-estoque');
  btn.disabled = true;
  btn.textContent = 'Salvando...';

  const { error } = await supabase
    .from('produtos')
    .update(atualizacao)
    .eq('id', id);

  btn.disabled = false;
  btn.textContent = 'Salvar';

  if(error){
    $('estoque-msg').innerHTML = `<div class="msg error">Erro ao salvar: ${escapeHtml(error.message)}</div>`;
    return;
  }

  fecharModalEstoque();
  carregarEstoque(estoquePagina);
});
