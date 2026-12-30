// ---------- Usuários e Acessos ----------
const ROTULO_MODULO = Object.fromEntries(
  MODULOS_ACESSO.map(m => [m.k, m.rotulo]).concat(PERMISSOES_BAR_DETALHE.map(p => [p.k, p.rotulo]), PERMISSOES_GASTRONOMIA.map(p => [p.k,p.rotulo]),PERMISSOES_ROTISSERIA.map(p=>[p.k,p.rotulo]),PERMISSOES_EXPRESS.map(p=>[p.k,p.rotulo]))
);
let usuariosLista = [];

async function carregarUsuarios(){
  $('usuarios-msg').innerHTML = '';
  const { data, error } = await supabase.rpc(acesso.papel === 'proprietario' ? 'florest_usuarios_listar' : 'usuarios_listar');
  if(error){
    usuariosLista = [];
    renderUsuarios();
    $('usuarios-msg').innerHTML = `<div class="msg error">${escapeHtml(mensagemBancoAcesso(error))}</div>`;
    return;
  }
  usuariosLista = data || [];
  renderUsuarios();
}

function renderUsuarios(){
  const body = $('tabela-usuarios-body');
  body.innerHTML = '';
  $('usuarios-empty').classList.toggle('hidden', usuariosLista.length > 0);
  usuariosLista.forEach(u => {
    const dono = u.papel === 'proprietario';
    const eu = u.id === acesso.userId;
    const chips = dono
      ? '<span class="usr-chip">Acesso total</span>'
      : ((u.permissoes || []).length
          ? (u.permissoes || []).map(k => `<span class="usr-chip">${escapeHtml(ROTULO_MODULO[k] || k)}</span>`).join('')
          : '<span class="cliente-sub">Nenhum</span>');
    const tr = document.createElement('tr');
    tr.innerHTML = `
      <td><div class="cliente-nome">${escapeHtml(u.nome)}${eu ? ' <span class="cliente-sub">(você)</span>' : ''}</div></td>
      <td>${escapeHtml(u.usuario || '—')}</td>
      <td>${dono ? 'Proprietário' : 'Funcionário'}</td>
      <td><span class="status-badge ${u.ativo ? 'status-ok' : 'status-neutro'}">${u.ativo ? 'Ativo' : 'Inativo'}</span></td>
      <td><div class="usr-chips">${chips}</div></td>
      <td>${u.ultimo_acesso ? escapeHtml(new Date(u.ultimo_acesso).toLocaleString('pt-BR', { dateStyle: 'short', timeStyle: 'short' })) : '—'}</td>
      <td style="text-align:right;">${dono || eu ? '' : '<button class="link-btn">Editar</button>'}</td>`;
    const btn = tr.querySelector('.link-btn');
    if(btn) btn.addEventListener('click', () => abrirModalUsuario(u));
    body.appendChild(tr);
  });
}

function usuarioMsg(html, tipo = 'error'){
  $('usuario-msg').innerHTML = html ? `<div class="msg ${tipo}">${html}</div>` : '';
}

const DETALHES_PERMISSOES_USUARIO = {
  bar: PERMISSOES_BAR_DETALHE,
  gastronomia: PERMISSOES_GASTRONOMIA,
  express: PERMISSOES_EXPRESS,
  rotisseria: PERMISSOES_ROTISSERIA,
};

function secoesPermissoesUsuario(){
  const secoes = [{ titulo: 'ERP', permissoes: MODULOS_ACESSO.filter(m => !m.moduloComercial) }];
  for(const { chave } of MODULOS_COMERCIAIS){
    if(!modulosComerciais[chave]) continue;
    const entradas = MODULOS_ACESSO.filter(m => m.moduloComercial === chave);
    if(!entradas.length) continue;
    secoes.push({ titulo: entradas[0].rotulo, permissoes: entradas.concat(DETALHES_PERMISSOES_USUARIO[chave] || []) });
  }
  return secoes;
}

function renderPermsUsuario(marcados){
  const box = $('usr-perms');
  const dono = acesso.papel === 'proprietario';
  const navegacao = $('usr-perms-navegacao');
  box.replaceChildren();
  navegacao.replaceChildren();
  for(const { titulo, permissoes } of secoesPermissoesUsuario()){
    const secao = document.createElement('fieldset');
    secao.className = 'usr-perms-secao';
    const legenda = document.createElement('legend');
    legenda.textContent = titulo;
    const grade = document.createElement('div');
    grade.className = 'usr-perms';
    secao.append(legenda, grade);
    for(const { k, rotulo } of permissoes){
      const label = document.createElement('label');
      label.className = 'usr-perm';
      const input = document.createElement('input');
      input.type = 'checkbox';
      input.value = k;
      input.checked = marcados.includes(k);
      input.disabled = !dono && (k === 'usuarios' || !acesso.permissoes.includes(k));
      label.classList.toggle('travado', input.disabled);
      const titulo = document.createElement('span');
      titulo.textContent = k === 'pdv' ? 'PDV Principal' : rotulo;
      const aplicativo = { pdv: 'Florest PDV Móvel', estoque: 'Florest Inventário' }[k];
      if(aplicativo){
        const dica = document.createElement('small');
        dica.textContent = 'Também libera ' + aplicativo;
        titulo.append(dica);
      }
      label.append(input, titulo);
      grade.append(label);
    }
    const botao = document.createElement('button');
    botao.type = 'button';
    botao.className = 'btn btn-secondary';
    botao.textContent = titulo;
    botao.setAttribute('aria-pressed', String(!box.children.length));
    secao.hidden = !!box.children.length;
    botao.onclick = () => {
      for(const painel of box.children) painel.hidden = painel !== secao;
      for(const item of navegacao.children) item.setAttribute('aria-pressed', String(item === botao));
    };
    navegacao.append(botao);
    box.append(secao);
  }
  atualizarMarcacaoPermsUsuario();
  $('usr-perms-dica').textContent = dono ? '' : 'Você só pode liberar permissões que já possui. Apenas o proprietário libera Usuários e Acessos.';
}

function atualizarMarcacaoPermsUsuario(){
  $('usr-perms').querySelectorAll('input').forEach(input => {
    input.closest('.usr-perm').classList.toggle('marcado', input.checked);
  });
}
$('usr-perms').addEventListener('change', atualizarMarcacaoPermsUsuario);

function permsMarcadas(){
  return [...$('usr-perms').querySelectorAll('input:checked')].map(input => input.value);
}

function definirPerms(lista){
  $('usr-perms').querySelectorAll('input:not(:disabled)').forEach(input => {
    input.checked = lista.includes(input.value);
  });
  atualizarMarcacaoPermsUsuario();
}
function abrirModalUsuario(u){
  usuarioMsg('');
  const novo = !u;
  $('modal-usuario-titulo').textContent = novo ? 'Novo funcionário' : 'Editar funcionário';
  $('usr-id').value = novo ? '' : u.id;
  $('usr-nome').value = novo ? '' : u.nome;
  // Usuário (Migration 026): sempre editável — diferente do antigo e-mail de login, que ficava
  // trancado na edição. Obrigatório só para um funcionário NOVO (required controlado aqui, não
  // fixo no HTML); ao editar um funcionário antigo que ainda não tem "usuario" (criado antes desta
  // etapa), o campo nasce em branco e pode continuar em branco — nenhuma migração automática é
  // forçada por esta tela; o proprietário só preenche quando quiser.
  $('usr-usuario').value = novo ? '' : (u.usuario || '');
  $('usr-usuario').required = novo;
  $('usr-senha').value = '';
  $('usr-senha-rotulo').textContent = novo ? 'Senha inicial' : 'Nova senha (opcional)';
  $('usr-senha-dica').textContent = novo
    ? 'Entregue este usuário e esta senha ao funcionário. Ele entra com o e-mail da empresa, este usuário e esta senha, na tela de login.'
    : 'Preencha apenas se quiser trocar a senha deste funcionário.';
  $('usr-status').value = novo || u.ativo ? 'ativo' : 'inativo';
  $('usr-status').disabled = novo;
  renderPermsUsuario(novo ? [] : (u.permissoes || []));
  $('modal-usuario').classList.remove('hidden');
  setTimeout(() => (novo ? $('usr-nome') : $('usr-status')).focus(), 0);
}
function fecharModalUsuario(){ $('modal-usuario').classList.add('hidden'); }

$('btn-novo-usuario').addEventListener('click', () => abrirModalUsuario(null));
$('btn-usr-cancelar').addEventListener('click', fecharModalUsuario);
$('btn-usr-gerar-senha').addEventListener('click', () => { $('usr-senha').value = gerarSenhaAleatoria(); });
$('btn-usr-preset-caixa').addEventListener('click', () => definirPerms(['pdv']));
$('btn-usr-preset-todos').addEventListener('click', () => definirPerms(
  secoesPermissoesUsuario().flatMap(secao => secao.permissoes.map(p => p.k)).filter(k => k && k !== 'usuarios')
));
$('btn-usr-preset-nenhum').addEventListener('click', () => definirPerms([]));

// Fase 5 (Migration 024): os atalhos de papel do Módulo Bar ("Bar — Garçom/Caixa/Portaria") que
// existiam aqui foram removidos — eram herança da arquitetura anterior. Garçom agora é
// administrado exclusivamente em Módulo Bar → Garçons (identificado por perfis.tipo_acesso, nunca
// por um conjunto de permissões); as permissões detalhadas do Bar continuam disponíveis nesta
// tela para o proprietário montar qualquer combinação num funcionário do ERP, uma a uma.

$('form-usuario').addEventListener('submit', async (e) => {
  e.preventDefault();
  usuarioMsg('');
  const id = $('usr-id').value;
  const nome = $('usr-nome').value.trim();
  // Mesma normalização usada no banco (trim + minúsculas) e no cadastro do proprietário
  // (cad-usuario) — conveniência de exibição/comparação; quem garante de verdade é sempre o banco.
  const usuario = $('usr-usuario').value.trim().toLowerCase();
  const senha = $('usr-senha').value;
  const permissoes = permsMarcadas();

  if(nome.length < 2){ usuarioMsg('Informe o nome do funcionário.'); return; }
  // Mesmo formato exigido pela constraint perfis_usuario_formato_ck (Migration 021) e validado de
  // novo no servidor (usuarios_vincular/usuarios_atualizar) — aqui é só conveniência. Obrigatório
  // para um funcionário novo; ao editar, só valida se algo foi digitado (campo pode ficar em
  // branco para um funcionário antigo que ainda não tem "usuario").
  if(!id){
    if(!/^\S{2,60}$/.test(usuario)){ usuarioMsg('Informe um usuário sem espaços, de 2 a 60 caracteres.'); return; }
    if(!senhaValida(senha)){ usuarioMsg(MSG_SENHA); return; }
    if($('usr-papel').value !== 'proprietario' && permissoes.length === 0 && !confirm('Nenhum módulo foi marcado: este funcionário não conseguirá usar nada. Criar mesmo assim?')) return;
  } else {
    if(usuario && !/^\S{2,60}$/.test(usuario)){ usuarioMsg('Informe um usuário sem espaços, de 2 a 60 caracteres, ou deixe em branco.'); return; }
    if(senha && !senhaValida(senha)){ usuarioMsg(MSG_SENHA); return; }
  }

  const btn = $('btn-usr-salvar');
  btn.disabled = true; btn.textContent = 'Salvando...';
  try {
    if(!id){
      const { data, error } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'criar', nome, usuario, senha, permissoes, papel: $('usr-papel').value } });
      if(error || !data || data.ok !== true){ usuarioMsg(escapeHtml(await mensagemErroFuncao(error, data))); return; }
    } else {
      const base = { p_id: id, p_nome: nome, p_ativo: $('usr-status').value === 'ativo', p_permissoes: permissoes, p_papel: $('usr-papel').value, p_usuario: usuario || null };
      // "usuario" só é enviado se o campo foi preenchido — Migration 027 (p_usuario em
      // usuarios_atualizar) ainda pode não estar aplicada neste banco; se a função ainda não
      // aceitar este parâmetro, refazemos a chamada sem ele (mesmo idioma de detecção já usado em
      // mensagemBancoAcesso) para não impedir salvar nome/status/permissões por causa disso.
      let resultado = usuario
        ? await supabase.rpc('florest_usuario_salvar', { ...base, p_usuario: usuario })
        : await supabase.rpc('florest_usuario_salvar', base);
      let usuarioNaoSalvo = false;
      if(resultado.error && usuario){
        const m = (resultado.error.message || '');
        const semSuporte = resultado.error.code === 'PGRST202' || resultado.error.code === '42883' || /could not find the function|does not exist/i.test(m);
        if(semSuporte){
          resultado = await supabase.rpc('florest_usuario_salvar', base);
          usuarioNaoSalvo = !resultado.error;
        }
      }
      if(resultado.error){ usuarioMsg(escapeHtml(mensagemBancoAcesso(resultado.error))); return; }
      if(senha){
        const { data, error: errSenha } = await supabase.functions.invoke('distgestor-usuarios', { body: { acao: 'redefinir_senha', usuario_id: id, senha } });
        if(errSenha || !data || data.ok !== true){
          usuarioMsg('Os dados foram salvos, mas a senha não foi trocada: ' + escapeHtml(await mensagemErroFuncao(errSenha, data)));
          carregarUsuarios();
          return;
        }
      }
      if(usuarioNaoSalvo){
        fecharModalUsuario();
        $('usuarios-msg').innerHTML = '<div class="msg success">Funcionário atualizado. O usuário ainda não pôde ser salvo (recurso pendente de atualização no banco) — os demais dados foram salvos normalmente.</div>';
        const { data, error } = await supabase.rpc(acesso.papel === 'proprietario' ? 'florest_usuarios_listar' : 'usuarios_listar');
        if(!error){ usuariosLista = data || []; renderUsuarios(); }
        return;
      }
    }
    fecharModalUsuario();
    if(id && id === acesso.userId){ location.reload(); return; }
    $('usuarios-msg').innerHTML = `<div class="msg success">${id ? 'Funcionário atualizado.' : 'Funcionário criado. Entregue o usuário e a senha inicial a ele.'}</div>`;
    const { data, error } = await supabase.rpc(acesso.papel === 'proprietario' ? 'florest_usuarios_listar' : 'usuarios_listar');
    if(!error){ usuariosLista = data || []; renderUsuarios(); }
  } finally {
    btn.disabled = false; btn.textContent = 'Salvar';
  }
});

// Lista proprietários, funcionários e garçons; a autorização real é aplicada no banco.
carregarUsuarios=async function(){
  $('usuarios-msg').innerHTML='';
  $('usuarios-situacao').value='ativos';
  const r=await supabase.rpc(acesso.papel==='proprietario'?'florest_usuarios_listar':'usuarios_listar');
  usuariosLista=r.data||[];renderUsuarios();
  if(r.error)$('usuarios-msg').innerHTML=`<div class="msg error">${escapeHtml(r.error.message)}</div>`;
};
CARREGADORES_VIEW.usuarios=carregarUsuarios;
function usuariosFiltrarSituacao(lista,situacao){
  return lista.filter(u=>situacao==='todos'||(situacao==='inativos'?u.ativo===false:u.ativo===true));
}
$('usuarios-situacao').addEventListener('change',()=>renderUsuarios());
renderUsuarios=function(){
  const visiveis=usuariosFiltrarSituacao(usuariosLista,$('usuarios-situacao').value);
  const body=$('tabela-usuarios-body');body.replaceChildren();$('usuarios-empty').classList.toggle('hidden',visiveis.length>0);
  for(const u of visiveis){
    const dono=u.papel==='proprietario',souDono=acesso.papel==='proprietario';
    const tr=document.createElement('tr');
    tr.innerHTML=`<td>${escapeHtml(u.nome)}${u.id===acesso.userId?' (você)':''}</td><td>${escapeHtml(u.usuario||'—')}</td><td>${dono?'Proprietário':u.tipo_acesso==='garcom'?'Garçom':'Funcionário'}</td><td>${u.ativo?'Ativo':'Inativo'}</td><td>${dono?'Todas as permissões dos módulos contratados':escapeHtml((u.permissoes||[]).map(k=>ROTULO_MODULO[k]||k).join(', '))}</td><td>${u.ultimo_acesso?escapeHtml(new Date(u.ultimo_acesso).toLocaleString('pt-BR')):'—'}</td><td></td>`;
    const acoes=tr.lastElementChild;
    Object.assign(acoes.style,{display:'flex',gap:'12px',justifyContent:'flex-end',flexWrap:'wrap'});
    if(souDono||(!dono&&u.id!==acesso.userId&&u.tipo_acesso!=='garcom')){
      const b=document.createElement('button');b.type='button';b.className='link-btn';b.textContent='Editar';b.onclick=()=>abrirModalUsuario(u);acoes.append(b);
    }
    if(souDono){const b=document.createElement('button');b.type='button';b.className='link-btn';b.textContent='Redefinir senha';b.onclick=()=>florestRedefinirSenha(u);acoes.append(b);}
    body.append(tr);
  }
};
async function florestRedefinirSenha(u){
  const d=await florestDialog('Redefinir senha — '+u.nome,`<p>O cadastro, empresa e permissões serão preservados.</p><label>Nova senha<input type="password" name="senha" minlength="6" maxlength="18" autocomplete="new-password" required></label><label>Confirmar nova senha<input type="password" name="confirmacao" minlength="6" maxlength="18" autocomplete="new-password" required></label>`,'Redefinir senha');
  if(!d)return;
  try{
    if(d.senha!==d.confirmacao)throw Error('As senhas não conferem.');
    const r=await supabase.functions.invoke('distgestor-usuarios',{body:{acao:'redefinir_senha',usuario_id:u.id,senha:d.senha}});
    if(r.error||!r.data?.ok)throw Error(await florestMensagemEdge(r.error,r.data));
    $('usuarios-msg').innerHTML='<div class="msg success">Senha redefinida com sucesso.</div>';
  }catch(e){$('usuarios-msg').innerHTML=`<div class="msg error">${escapeHtml(e.message)}</div>`;}
  finally{d.senha='';d.confirmacao='';}
}
const florestAbrirUsuarioOriginal=abrirModalUsuario;
abrirModalUsuario=function(u){
  florestAbrirUsuarioOriginal(u);
  $('modal-usuario-titulo').textContent=u?'Editar usuário':'Novo usuário';
  $('usr-papel').value=u?.papel||'funcionario';$('usr-papel').disabled=acesso.papel!=='proprietario';
  // Troca de senha na edição tem fluxo próprio com confirmação e auditoria.
  $('usr-senha').closest('.field').classList.toggle('hidden',!!u);$('usr-senha').value='';
  $('usr-papel').onchange=florestAtualizarPapel;florestAtualizarPapel();
};
$('btn-novo-usuario').textContent='+ Novo usuário';
function florestAtualizarPapel(){
  const dono=$('usr-papel').value==='proprietario';
  $('usr-perms-editor').classList.toggle('hidden', dono);
  $('usr-perms-dica').textContent=dono?'Proprietário tem todas as permissões dos módulos contratados, sem seleção manual.':'';
}
