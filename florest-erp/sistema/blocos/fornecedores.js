// ---------- Fornecedores ----------
// Usa a MESMA tabela `fornecedores` das Notas de Entrada (a nota localiza o fornecedor pelo CNPJ).
// Por isso o CNPJ/CPF é gravado só com números, igual ao que vem no XML — assim o cadastro manual
// e o automático nunca geram o mesmo fornecedor duas vezes.
const FORNECEDORES_POR_PAGINA = 50;
let fornecedoresTermo = '';
let fornecedoresReq = 0;
let fornecedoresPagina = 1;

function formatarDocumento(valor){
  const d = somenteDigitos(valor);
  if(d.length === 14) return d.replace(/^(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})$/, '$1.$2.$3/$4-$5');
  if(d.length === 11) return d.replace(/^(\d{3})(\d{3})(\d{3})(\d{2})$/, '$1.$2.$3-$4');
  return valor || '—';
}

function renderFornecedores(lista){
  const body = $('tabela-fornecedores-body');
  const empty = $('fornecedores-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(f => {
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>
        <div class="cliente-nome">${escapeHtml(f.razao_social)}</div>
        ${f.nome_fantasia ? `<div class="cliente-sub">${escapeHtml(f.nome_fantasia)}</div>` : ''}
      </td>
      <td>${escapeHtml(formatarDocumento(f.cnpj))}</td>
      <td>${escapeHtml([f.municipio, f.uf].filter(Boolean).join(' / ') || '—')}</td>
      <td>${escapeHtml(f.telefone || '—')}</td>
      <td style="text-align:right;"><button class="link-btn" data-id="${f.id}">Editar</button></td>
    `;
    tr.querySelector('.link-btn').addEventListener('click', () => abrirModalFornecedor(f));
    body.appendChild(tr);
  });
}

async function carregarFornecedores(pagina = 1){
  const req = ++fornecedoresReq;
  fornecedoresPagina = pagina;
  const ini = (pagina - 1) * FORNECEDORES_POR_PAGINA;
  const t = termoSeguro(fornecedoresTermo);
  const digitos = somenteDigitos(t);

  let q = supabase.from('fornecedores').select('*', { count: 'exact' });
  if(t){
    const filtros = [`razao_social.ilike.%${t}%`, `nome_fantasia.ilike.%${t}%`];
    if(digitos.length >= 3) filtros.push(`cnpj.ilike.%${digitos}%`);
    q = q.or(filtros.join(','));
  }
  const { data, error, count } = await q
    .order('razao_social', { ascending: true })
    .order('id', { ascending: true })
    .range(ini, ini + FORNECEDORES_POR_PAGINA - 1);

  if(req !== fornecedoresReq) return;
  if(error){ console.error(error); return; }
  renderFornecedores(data || []);
  renderPaginacao('fornecedores-paginacao', { pagina, total: count || 0, porPagina: FORNECEDORES_POR_PAGINA, aoMudar: carregarFornecedores });
}

$('busca-fornecedor').addEventListener('input', debounce((e) => {
  fornecedoresTermo = e.target.value;
  carregarFornecedores(1);
}, 250));

function abrirModalFornecedor(f){
  $('fornecedor-msg').innerHTML = '';
  $('form-fornecedor').reset();
  $('modal-fornecedor-titulo').textContent = f ? 'Editar fornecedor' : 'Novo fornecedor';
  $('forn-id').value = f ? f.id : '';
  if(f){
    $('forn-cnpj').value = formatarDocumento(f.cnpj) === '—' ? '' : formatarDocumento(f.cnpj);
    $('forn-razao').value = f.razao_social || '';
    $('forn-fantasia').value = f.nome_fantasia || '';
    $('forn-ie').value = f.inscricao_estadual || '';
    $('forn-telefone').value = f.telefone || '';
    $('forn-cep').value = f.cep || '';
    $('forn-endereco').value = f.endereco || '';
    $('forn-numero').value = f.numero || '';
    $('forn-complemento').value = f.complemento || '';
    $('forn-bairro').value = f.bairro || '';
    $('forn-municipio').value = f.municipio || '';
    $('forn-uf').value = f.uf || '';
  }
  $('modal-fornecedor').classList.remove('hidden');
}

function fecharModalFornecedor(){
  $('modal-fornecedor').classList.add('hidden');
}

$('btn-novo-fornecedor').addEventListener('click', () => abrirModalFornecedor(null));
$('btn-cancelar-fornecedor').addEventListener('click', fecharModalFornecedor);
$('modal-fornecedor').addEventListener('click', (e) => {
  if(e.target.id === 'modal-fornecedor') fecharModalFornecedor();
});

$('form-fornecedor').addEventListener('submit', async (e) => {
  e.preventDefault();

  const id = $('forn-id').value;
  const documento = somenteDigitos($('forn-cnpj').value);
  const msg = (texto) => { $('fornecedor-msg').innerHTML = `<div class="msg error">${escapeHtml(texto)}</div>`; };

  if(documento.length !== 11 && documento.length !== 14){
    msg('Informe um CNPJ (14 números) ou CPF (11 números) válido.');
    return;
  }

  const payload = {
    cnpj: documento,
    razao_social: $('forn-razao').value.trim(),
    nome_fantasia: $('forn-fantasia').value.trim() || null,
    inscricao_estadual: $('forn-ie').value.trim() || null,
    telefone: $('forn-telefone').value.trim() || null,
    cep: $('forn-cep').value.trim() || null,
    endereco: $('forn-endereco').value.trim() || null,
    numero: $('forn-numero').value.trim() || null,
    complemento: $('forn-complemento').value.trim() || null,
    bairro: $('forn-bairro').value.trim() || null,
    municipio: $('forn-municipio').value.trim() || null,
    uf: $('forn-uf').value.trim().toUpperCase() || null,
  };

  const btn = $('btn-salvar-fornecedor');
  btn.disabled = true;
  btn.textContent = 'Salvando...';
  $('fornecedor-msg').innerHTML = '';

  try {
    // não duplica: já existe fornecedor com este CNPJ/CPF?
    let consulta = supabase.from('fornecedores').select('id, razao_social').eq('cnpj', documento);
    if(id) consulta = consulta.neq('id', id);
    const { data: existente, error: erroBusca } = await consulta.limit(1);
    if(erroBusca) throw erroBusca;
    if(existente && existente.length){
      msg(`Já existe um fornecedor com este CNPJ/CPF: “${existente[0].razao_social}”.`);
      return;
    }

    let error;
    if(id){
      ({ error } = await supabase.from('fornecedores').update(payload).eq('id', id));
    } else {
      const empresaId = await obterEmpresaId();
      ({ error } = await supabase.from('fornecedores').insert({ ...payload, empresa_id: empresaId }));
    }
    if(error) throw error;

    fecharModalFornecedor();
    carregarFornecedores(fornecedoresPagina);
  } catch(err){
    msg('Erro ao salvar: ' + (err.message || err));
  } finally {
    btn.disabled = false;
    btn.textContent = 'Salvar';
  }
});
