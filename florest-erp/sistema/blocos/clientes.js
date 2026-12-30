// ---------- Clientes: estado local ----------
let clientesCache = [];

function renderClientes(lista){
  const body = $('tabela-clientes-body');
  const empty = $('clientes-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(c => {
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>
        <div class="cliente-nome">${escapeHtml(c.nome)}</div>
        ${c.cpf ? `<div class="cliente-sub">${escapeHtml(c.cpf)}</div>` : ''}
      </td>
      <td>${escapeHtml(c.telefone || '—')}</td>
      <td>${escapeHtml(c.email || '—')}</td>
      <td>${escapeHtml(c.cidade || '—')}</td>
      <td style="text-align:right;"><button class="link-btn" data-id="${c.id}">Editar</button></td>
    `;
    tr.querySelector('.link-btn').addEventListener('click', () => abrirModalCliente(c));
    body.appendChild(tr);
  });
}

async function carregarClientes(){
  // lê em páginas: o Supabase devolve no máximo 1.000 linhas por consulta
  const { data, error } = await buscarTodos(() => supabase
    .from('clientes')
    .select('*')
    .order('nome', { ascending: true })
    .order('id', { ascending: true }));

  if(error){
    console.error(error);
    return;
  }
  clientesCache = data;
  renderClientes(clientesCache);
}

$('busca-cliente').addEventListener('input', (e) => {
  const termo = e.target.value.trim().toLowerCase();
  const filtrado = clientesCache.filter(c =>
    c.nome.toLowerCase().includes(termo) ||
    (c.cpf || '').toLowerCase().includes(termo) ||
    (c.telefone || '').toLowerCase().includes(termo));
  renderClientes(filtrado);
});

// ---------- Modal de cliente ----------
function abrirModalCliente(cliente){
  $('cliente-msg').innerHTML = '';
  $('form-cliente').reset();

  if(cliente){
    $('modal-cliente-titulo').textContent = 'Editar cliente';
    $('cliente-id').value = cliente.id;
    $('cliente-nome').value = cliente.nome || '';
    $('cliente-telefone').value = cliente.telefone || '';
    $('cliente-email').value = cliente.email || '';
    $('cliente-cpf').value = cliente.cpf || '';
    $('cliente-cep').value = cliente.cep || '';
    $('cliente-numero').value = cliente.numero || '';
    $('cliente-logradouro').value = cliente.logradouro || '';
    $('cliente-bairro').value = cliente.bairro || '';
    $('cliente-complemento').value = cliente.complemento || '';
    $('cliente-cidade').value = cliente.cidade || '';
    $('cliente-uf').value = cliente.uf || '';
    $('cliente-inscricao-estadual').value = cliente.inscricao_estadual || '';
    $('cliente-codigo-ibge').value = cliente.codigo_ibge || '';
  } else {
    $('modal-cliente-titulo').textContent = 'Novo cliente';
    $('cliente-id').value = '';
  }

  $('modal-cliente').classList.remove('hidden');
}

function fecharModalCliente(){
  $('modal-cliente').classList.add('hidden');
}

$('btn-novo-cliente').addEventListener('click', () => abrirModalCliente(null));
$('btn-cancelar-cliente').addEventListener('click', fecharModalCliente);
$('modal-cliente').addEventListener('click', (e) => {
  if(e.target.id === 'modal-cliente') fecharModalCliente();
});

$('form-cliente').addEventListener('submit', async (e) => {
  e.preventDefault();

  const id = $('cliente-id').value;
  const ie = $('cliente-inscricao-estadual').value.trim().replace(/\D/g, '');
  const ibge = $('cliente-codigo-ibge').value.trim().replace(/\D/g, '');
  if((ie && !/^\d{2,14}$/.test(ie)) || (ibge && !/^\d{7}$/.test(ibge))){
    $('cliente-msg').textContent = 'Confira a Inscrição Estadual e o código IBGE (7 dígitos), quando informados.';
    return;
  }
  const payload = {
    nome: $('cliente-nome').value.trim(),
    telefone: $('cliente-telefone').value.trim(),
    email: $('cliente-email').value.trim() || null,
    cpf: $('cliente-cpf').value.trim() || null,
    cep: $('cliente-cep').value.trim() || null,
    numero: $('cliente-numero').value.trim() || null,
    logradouro: $('cliente-logradouro').value.trim() || null,
    bairro: $('cliente-bairro').value.trim() || null,
    complemento: $('cliente-complemento').value.trim() || null,
    cidade: $('cliente-cidade').value.trim() || null,
    uf: $('cliente-uf').value.trim() || null,
    inscricao_estadual: ie || null,
    codigo_ibge: ibge || null,
  };

  const btn = $('btn-salvar-cliente');
  btn.disabled = true;
  btn.textContent = 'Salvando...';

  let error;
  if(id){
    ({ error } = await supabase.from('clientes').update(payload).eq('id', id));
  } else {
    const { data: perfil } = await supabase
      .from('perfis')
      .select('empresa_id')
      .eq('id', (await supabase.auth.getUser()).data.user.id)
      .single();
    ({ error } = await supabase.from('clientes').insert({ ...payload, empresa_id: perfil.empresa_id }));
  }

  btn.disabled = false;
  btn.textContent = 'Salvar';

  if(error){
    $('cliente-msg').innerHTML = `<div class="msg error">Erro ao salvar: ${error.message}</div>`;
    return;
  }

  fecharModalCliente();
  carregarClientes();
});
