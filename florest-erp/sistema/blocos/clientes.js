// ---------- Pessoas: cadastro único de cliente, fornecedor e garçom ----------
let clientesCache = [];
let pessoaGarcomAcesso = null;
let pessoasFiltroPapel = '';
let pessoasTermoBusca = '';

function formatarDocumento(valor){
  const d = somenteDigitos(valor);
  if(d.length === 14) return d.replace(/^(\d{2})(\d{3})(\d{3})(\d{4})(\d{2})$/, '$1.$2.$3/$4-$5');
  if(d.length === 11) return d.replace(/^(\d{3})(\d{3})(\d{3})(\d{2})$/, '$1.$2.$3-$4');
  return valor || '—';
}

function pessoaPodeGarcom(){
  return acesso && acesso.papel === 'proprietario' && !!modulosComerciais.bar;
}

function pessoaPapeis(p){
  const papeis = [];
  if(p.eh_cliente) papeis.push('Cliente');
  if(p.eh_fornecedor) papeis.push('Fornecedor');
  if(p.eh_garcom) papeis.push('Garçom');
  return papeis.join(', ') || '—';
}

function filtrarPessoas(){
  const termo = pessoasTermoBusca.trim().toLowerCase();
  const digitos = somenteDigitos(termo);
  return clientesCache.filter(c => {
    if(pessoasFiltroPapel === 'cliente' && !c.eh_cliente) return false;
    if(pessoasFiltroPapel === 'fornecedor' && !c.eh_fornecedor) return false;
    if(pessoasFiltroPapel === 'garcom' && !c.eh_garcom) return false;
    if(!termo) return true;
    const campos = [c.nome, c.nome_fantasia, c.documento, c.telefone, c.email].map(v => (v || '').toLowerCase());
    if(campos.some(v => v.includes(termo))) return true;
    return digitos.length >= 3 && somenteDigitos(c.documento || '').includes(digitos);
  });
}

function renderClientes(lista){
  const body = $('tabela-clientes-body');
  const empty = $('clientes-empty');
  body.innerHTML = '';

  if(lista.length === 0){
    empty.textContent = clientesCache.length
      ? 'Nenhuma pessoa encontrada com esses filtros.'
      : 'Nenhuma pessoa cadastrada ainda. Clique em "+ Nova pessoa" para começar.';
    empty.classList.remove('hidden');
    return;
  }
  empty.classList.add('hidden');

  lista.forEach(c => {
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td>
        <div class="cliente-nome">${escapeHtml(c.nome)}</div>
        ${c.documento ? `<div class="cliente-sub">${escapeHtml(c.documento)}</div>` : ''}
      </td>
      <td>${escapeHtml(pessoaPapeis(c))}</td>
      <td>${escapeHtml(c.telefone || '—')}</td>
      <td>${escapeHtml(c.email || '—')}</td>
      <td>${escapeHtml(c.cidade || '—')}</td>
      <td style="text-align:right;"><button class="link-btn" data-id="${c.id}">Editar</button></td>
    `;
    tr.querySelector('.link-btn').addEventListener('click', () => abrirModalPessoa(c.id));
    body.appendChild(tr);
  });
}

async function carregarClientes(){
  const { data, error } = await buscarTodos(() => supabase
    .from('pessoas')
    .select('*')
    .order('nome', { ascending: true })
    .order('id', { ascending: true }));

  if(error){
    console.error(error);
    return;
  }
  clientesCache = data || [];
  renderClientes(filtrarPessoas());
}

$('busca-cliente').addEventListener('input', (e) => {
  pessoasTermoBusca = e.target.value;
  renderClientes(filtrarPessoas());
});
$('filtro-pessoa-papel').addEventListener('change', (e) => {
  pessoasFiltroPapel = e.target.value;
  renderClientes(filtrarPessoas());
});

function pessoaAtualizarCardGarcom(){
  const marcar = $('pessoa-eh-garcom').checked && pessoaPodeGarcom();
  $('pessoa-garcom-card').classList.toggle('hidden', !marcar);
  const temLogin = !!$('pessoa-perfil-id').value && pessoaGarcomAcesso && pessoaGarcomAcesso.ativo;
  $('pessoa-garcom-senha-rotulo').textContent = temLogin ? 'Nova senha (opcional)' : 'Senha';
  $('pessoa-garcom-senha-confirmar-rotulo').textContent = temLogin ? 'Confirmar nova senha' : 'Confirmar senha';
  $('pessoa-garcom-senha-dica').textContent = temLogin
    ? 'Preencha só se quiser trocar a senha deste garçom.'
    : 'Entregue esta senha ao garçom.';
}

function pessoaAtualizarFlagsDisponiveis(){
  $('pessoa-eh-cliente').disabled = !podeAcessar('clientes') && acesso.papel !== 'proprietario';
  $('pessoa-eh-fornecedor').disabled = !podeAcessar('fornecedores') && acesso.papel !== 'proprietario';
  $('pessoa-garcom-opcao').classList.toggle('hidden', !pessoaPodeGarcom());
  $('pessoa-eh-garcom').disabled = !pessoaPodeGarcom();
}

async function abrirModalPessoa(id, padrao){
  $('cliente-msg').innerHTML = '';
  $('form-cliente').reset();
  pessoaGarcomAcesso = null;
  $('cliente-id').value = '';
  $('pessoa-perfil-id').value = '';
  pessoaAtualizarFlagsDisponiveis();

  const papelPadrao = padrao || (podeAcessar('clientes') || acesso.papel === 'proprietario' ? 'cliente' : 'fornecedor');
  $('pessoa-eh-cliente').checked = papelPadrao === 'cliente' && (podeAcessar('clientes') || acesso.papel === 'proprietario');
  $('pessoa-eh-fornecedor').checked = papelPadrao === 'fornecedor' && (podeAcessar('fornecedores') || acesso.papel === 'proprietario');
  $('pessoa-eh-garcom').checked = papelPadrao === 'garcom' && pessoaPodeGarcom();

  if(id){
    const { data: pessoa, error } = await supabase.from('pessoas').select('*').eq('id', id).maybeSingle();
    if(error || !pessoa){
      $('cliente-msg').innerHTML = `<div class="msg error">${escapeHtml((error && error.message) || 'Pessoa não encontrada.')}</div>`;
      $('modal-cliente').classList.remove('hidden');
      return;
    }
    $('modal-cliente-titulo').textContent = 'Editar pessoa';
    $('cliente-id').value = pessoa.id;
    $('pessoa-perfil-id').value = pessoa.perfil_id || '';
    $('cliente-nome').value = pessoa.nome || '';
    $('pessoa-nome-fantasia').value = pessoa.nome_fantasia || '';
    $('cliente-telefone').value = pessoa.telefone || '';
    $('cliente-email').value = pessoa.email || '';
    $('cliente-cpf').value = pessoa.documento || '';
    $('cliente-cep').value = pessoa.cep || '';
    $('cliente-numero').value = pessoa.numero || '';
    $('cliente-logradouro').value = pessoa.logradouro || '';
    $('cliente-bairro').value = pessoa.bairro || '';
    $('cliente-complemento').value = pessoa.complemento || '';
    $('cliente-cidade').value = pessoa.cidade || '';
    $('cliente-uf').value = pessoa.uf || '';
    $('cliente-inscricao-estadual').value = pessoa.inscricao_estadual || '';
    $('cliente-codigo-ibge').value = pessoa.codigo_ibge || '';
    $('pessoa-eh-cliente').checked = !!pessoa.eh_cliente;
    $('pessoa-eh-fornecedor').checked = !!pessoa.eh_fornecedor;
    $('pessoa-eh-garcom').checked = !!pessoa.eh_garcom;
    if(pessoa.perfil_id && pessoaPodeGarcom()){
      const { data: acessoGarcom } = await supabase.rpc('pessoas_garcom_acesso', { p_pessoa_id: pessoa.id });
      pessoaGarcomAcesso = Array.isArray(acessoGarcom) ? acessoGarcom[0] : acessoGarcom;
      if(pessoaGarcomAcesso) $('pessoa-garcom-usuario').value = pessoaGarcomAcesso.usuario || '';
    }
  } else {
    $('modal-cliente-titulo').textContent = 'Nova pessoa';
  }

  pessoaAtualizarCardGarcom();
  $('modal-cliente').classList.remove('hidden');
}

function abrirModalCliente(cliente){
  abrirModalPessoa(cliente && cliente.id ? cliente.id : null, 'cliente');
}

function fecharModalCliente(){
  $('modal-cliente').classList.add('hidden');
}

$('btn-novo-cliente').addEventListener('click', () => abrirModalPessoa(null));
$('btn-cancelar-cliente').addEventListener('click', fecharModalCliente);
$('modal-cliente').addEventListener('click', (e) => {
  if(e.target.id === 'modal-cliente') fecharModalCliente();
});
$('pessoa-eh-garcom').addEventListener('change', pessoaAtualizarCardGarcom);
$('btn-pessoa-garcom-gerar-senha').addEventListener('click', () => {
  $('pessoa-garcom-senha').value = gerarSenhaAleatoria();
  $('pessoa-garcom-senha-confirmar').value = $('pessoa-garcom-senha').value;
});

$('form-cliente').addEventListener('submit', async (e) => {
  e.preventDefault();

  const id = $('cliente-id').value;
  const nome = $('cliente-nome').value.trim();
  const ehCliente = $('pessoa-eh-cliente').checked;
  const ehFornecedor = $('pessoa-eh-fornecedor').checked;
  const ehGarcom = $('pessoa-eh-garcom').checked && pessoaPodeGarcom();
  const documentoBruto = $('cliente-cpf').value.trim();
  const documentoDigitos = somenteDigitos(documentoBruto);
  const ie = $('cliente-inscricao-estadual').value.trim().replace(/\D/g, '');
  const ibge = $('cliente-codigo-ibge').value.trim().replace(/\D/g, '');
  const usuario = $('pessoa-garcom-usuario').value.trim().toLowerCase();
  const senha = $('pessoa-garcom-senha').value;
  const senhaConfirmar = $('pessoa-garcom-senha-confirmar').value;
  const perfilId = $('pessoa-perfil-id').value;
  const loginAtivo = !!(pessoaGarcomAcesso && pessoaGarcomAcesso.ativo);
  const msg = (texto) => { $('cliente-msg').innerHTML = `<div class="msg error">${escapeHtml(texto)}</div>`; };

  if(nome.length < 2){ msg('Informe o nome da pessoa.'); return; }
  if(!ehCliente && !ehFornecedor && !ehGarcom){ msg('Marque se a pessoa é cliente, fornecedor ou garçom.'); return; }
  if(ehFornecedor && documentoDigitos.length !== 11 && documentoDigitos.length !== 14){
    msg('Fornecedor precisa de CNPJ (14 números) ou CPF (11 números).');
    return;
  }
  if((ie && !/^\d{2,14}$/.test(ie)) || (ibge && !/^\d{7}$/.test(ibge))){
    msg('Confira a Inscrição Estadual e o código IBGE (7 dígitos), quando informados.');
    return;
  }
  if(ehGarcom){
    if(!/^\S{2,60}$/.test(usuario)){ msg('Informe um usuário sem espaços, de 2 a 60 caracteres.'); return; }
    const senhaOk = (s) => typeof s === 'string' && s.length >= 6 && s.length <= 18;
    if(!loginAtivo && !senhaOk(senha)){ msg('Use uma senha de 6 a 18 caracteres.'); return; }
    if(senha && !senhaOk(senha)){ msg('Use uma senha de 6 a 18 caracteres.'); return; }
    if(senha && senha !== senhaConfirmar){ msg('As senhas não coincidem.'); return; }
  }

  const payload = {
    nome,
    nome_fantasia: $('pessoa-nome-fantasia').value.trim() || null,
    telefone: $('cliente-telefone').value.trim() || null,
    email: $('cliente-email').value.trim() || null,
    documento: documentoDigitos || documentoBruto || null,
    cep: $('cliente-cep').value.trim() || null,
    numero: $('cliente-numero').value.trim() || null,
    logradouro: $('cliente-logradouro').value.trim() || null,
    bairro: $('cliente-bairro').value.trim() || null,
    complemento: $('cliente-complemento').value.trim() || null,
    cidade: $('cliente-cidade').value.trim() || null,
    uf: $('cliente-uf').value.trim().toUpperCase() || null,
    inscricao_estadual: ie || null,
    codigo_ibge: ibge || null,
    eh_cliente: ehCliente,
    eh_fornecedor: ehFornecedor,
    eh_garcom: ehGarcom,
  };

  const btn = $('btn-salvar-cliente');
  btn.disabled = true;
  btn.textContent = 'Salvando...';

  try {
    let pessoaId = id;
    if(id){
      const { error } = await supabase.from('pessoas').update(payload).eq('id', id);
      if(error) throw error;
    } else {
      const empresaId = await obterEmpresaId();
      const { data, error } = await supabase.from('pessoas').insert({ ...payload, empresa_id: empresaId }).select('id').single();
      if(error) throw error;
      pessoaId = data.id;
    }

    if(ehGarcom){
      let perfilGarcom = perfilId;
      if(!perfilGarcom){
        const { data, error } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'criar_garcom', nome, usuario, senha } });
        if(error || !data || data.ok !== true) throw new Error(await mensagemErroFuncao(error, data));
        perfilGarcom = data.usuario_id;
        const { error: erroVinculo } = await supabase.rpc('pessoas_vincular_garcom', { p_pessoa_id: pessoaId, p_perfil_id: perfilGarcom });
        if(erroVinculo) throw erroVinculo;
      } else if(!loginAtivo){
        const { error: erroReativar } = await supabase.rpc('pessoas_reativar_garcom', { p_pessoa_id: pessoaId, p_usuario: usuario });
        if(erroReativar) throw erroReativar;
        if(senha){
          const { data, error } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'redefinir_senha_garcom', usuario_id: perfilGarcom, senha } });
          if(error || !data || data.ok !== true) throw new Error('A pessoa foi salva, mas a senha não foi definida: ' + await mensagemErroFuncao(error, data));
        }
      } else {
        const { error } = await supabase.rpc('bar_garcom_atualizar', { p_id: perfilGarcom, p_nome: nome, p_usuario: usuario });
        if(error) throw error;
        if(senha){
          const { data, error: errSenha } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'redefinir_senha_garcom', usuario_id: perfilGarcom, senha } });
          if(errSenha || !data || data.ok !== true) throw new Error('Os dados foram salvos, mas a senha não foi trocada: ' + await mensagemErroFuncao(errSenha, data));
        }
      }
    } else if(perfilId && loginAtivo){
      const { error } = await supabase.rpc('bar_garcom_excluir', { p_id: perfilId });
      if(error) throw error;
    }

    fecharModalCliente();
    if(typeof carregarClientes === 'function' && !$('view-clientes').classList.contains('hidden')) await carregarClientes();
    if(typeof carregarBarGarcons === 'function' && $('bar-sub-garcons') && !$('bar-sub-garcons').classList.contains('hidden')) await carregarBarGarcons();
  } catch(err){
    msg('Erro ao salvar: ' + (err.message || err));
  } finally {
    btn.disabled = false;
    btn.textContent = 'Salvar';
  }
});
