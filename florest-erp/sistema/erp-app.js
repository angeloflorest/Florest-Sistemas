import { createClient } from 'https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2/+esm';
import { criarRotisseria } from './rotisseria.js?v=20261212-reconexao';
import { criarPedidosBar } from './bar-pedidos.js';
import { criarPerguntaCupom } from './cupom-pos-venda.js';
import { instalarTaxasPagamento, agruparDespesasTaxas, prepararTaxasRecebimentoMesa } from './taxas-pagamento.js';
let nfe55Painel = null, nfe55Carregamento = null;
let nfe55ConfigPainel = null, nfe55ConfigCarregamento = null;
// O importador vai embutido neste mesmo arquivo (bloco <script id="importador-src"> abaixo), para o index.html
// abrir com duplo clique (file://) e em qualquer hospedagem, sem depender de importador.js ao lado.
const { abrirImportador, somenteDigitos, chaveGtin, variantesGtin } = await import(
  URL.createObjectURL(new Blob([document.getElementById('importador-src').textContent], { type: 'text/javascript' }))
);

// =====================================================================
// CONFIGURAÇÃO DO BANCO (SUPABASE) DO DISTGESTOR
// ---------------------------------------------------------------------
// O DistGestor usa um projeto Supabase PRÓPRIO e SEPARADO do PetGestor.
// Enquanto os dois valores abaixo não forem preenchidos, a tela de login
// avisa que o sistema ainda não está conectado a um banco.
//   SUPABASE_URL      -> "Project URL" do novo projeto
//   SUPABASE_ANON_KEY -> chave pública "anon" do novo projeto
// (NUNCA coloque aqui a chave "service_role" nem qualquer segredo.)
// =====================================================================
// Em localhost o ERP usa o projeto de testes (florest-erp-testes), nunca a produção.
const AMBIENTE_TESTES = /^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname);
const SUPABASE_URL = AMBIENTE_TESTES ? 'https://rvgglfsotqpkehekoksn.supabase.co' : 'https://etulhyboogqhyyevpnlo.supabase.co';
const SUPABASE_ANON_KEY = AMBIENTE_TESTES ? 'sb_publishable_75sa1pUdHJYM7c_lGRMphg_2wYd0z9F' : 'sb_publishable_UCNen-tR3sZvlMvNBCzh3w_6Wer5Pin';
if (AMBIENTE_TESTES) document.title = '[TESTES] ' + document.title;

const SUPABASE_CONFIGURADO =
  /^https:\/\/\S+$/.test(SUPABASE_URL) && !SUPABASE_URL.includes('COLE_AQUI') &&
  SUPABASE_ANON_KEY.length > 40 && !SUPABASE_ANON_KEY.includes('COLE_AQUI');

const supabase = SUPABASE_CONFIGURADO ? createClient(SUPABASE_URL, SUPABASE_ANON_KEY) : null;
instalarTaxasPagamento(supabase);

const $ = (id) => document.getElementById(id);

const loading = $('loading');
const authScreen = $('auth-screen');
const appScreen = $('app-screen');

// ---------- Utilitários compartilhados ----------
// Recursos opcionais do banco, detectados no login (ver detectarRecursos).
const recursos = { estoqueMinimo: false, categoria: false, vendaGranel: false, produtoAtivo: false };
// ---------- Acesso por módulo (funcionários) ----------
// A tela só ESCONDE o que o usuário não pode usar; quem realmente barra é o banco (RLS + RPCs, Migration 004).
// Enquanto a Migration 004 não estiver aplicada, tudo continua como antes (todo usuário é tratado como proprietário).
// Núcleo do ERP (sempre presente para toda empresa) + módulos comerciais opcionais (ex.: Módulo
// Pet — agenda/pets/pacotes), marcados com `moduloComercial`. Um item com `moduloComercial` só
// fica de fato acessível se, ALÉM da permissão funcional do usuário (papel/permissoes, abaixo),
// a EMPRESA também tiver aquele módulo comercial contratado (ver `modulosComerciais`/
// `podeAcessar`) — a mesma checagem em duas camadas que o próprio banco já aplica via RLS
// (private.perm_alguma + private.empresa_tem_modulo, Migrations 006/007).
const MODULOS_ACESSO = [
 { k:'express_visualizar',view:'express',rotulo:'Express',moduloComercial:'express' },
 { k:'rotisseria_visualizar', view:'rotisseria', rotulo:'Módulo Rotisseria', moduloComercial:'rotisseria' },
 { k: 'gastronomia_visualizar', view: 'gastronomia', rotulo: 'Módulo Gastronomia', moduloComercial: 'gastronomia' },
  { k: 'clientes',      view: 'clientes',      rotulo: 'Pessoas' },
  { k: 'produtos',      view: 'produtos',      rotulo: 'Produtos' },
  { k: 'estoque',       view: 'estoque',       rotulo: 'Estoque' },
  { k: 'pdv',           view: 'pdv',           rotulo: 'PDV' },
  { k: 'notas_entrada', view: 'notas-entrada', rotulo: 'Notas de Entrada' },
  { k: 'financeiro',    view: 'financeiro',    rotulo: 'Financeiro' },
  { k: 'fiscal',        view: 'fiscal',        rotulo: 'Fiscal' },
  { k: 'relatorios',    view: 'relatorios',    rotulo: 'Relatórios' },
  { k: 'configuracoes', view: 'configuracoes', rotulo: 'Configurações' },
  { k: 'usuarios',      view: 'usuarios',      rotulo: 'Usuários e Acessos' },
  { k: 'maria_acessar', view: 'maria',         rotulo: 'MARIA — Acessar assistente' },
  // ---- Módulo comercial: PET (opcional, por empresa — ver MODULOS_COMERCIAIS) ----
  { k: 'agenda',        view: 'agenda',        rotulo: 'Agenda',  moduloComercial: 'pet' },
  { k: 'pets',          view: 'pets',          rotulo: 'Pets',    moduloComercial: 'pet' },
  { k: 'pacotes',       view: 'pacotes',       rotulo: 'Pacotes', moduloComercial: 'pet' },
  // ---- Módulo comercial: BAR (opcional, por empresa — ver MODULOS_COMERCIAIS) ----
  // A chave usada aqui é 'bar_visualizar' (não 'bar'): é a MESMA permissão granular que os RPCs do
  // Bar já exigem como base (ver distgestor_migration_016_modulo_bar.sql). Isso é o que faz esta
  // linha ser, ao mesmo tempo, (1) o item de menu "Módulo Bar" e (2) uma permissão de verdade,
  // atribuível na tela de Usuários e Acessos — diferente de uma chave solta 'bar' (que nunca
  // existiu em perfis_permissoes_ck e por isso nenhum funcionário conseguia receber acesso ao
  // módulo). As demais permissões granulares do Bar (mesas/pedidos/caixa/portaria/configurar/
  // cancelar pedido/corrigir pessoas/estornar pagamento) não abrem view própria — são atribuídas
  // à parte, ver PERMISSOES_BAR_DETALHE.
  { k: 'bar_visualizar', view: 'bar',          rotulo: 'Módulo Bar', moduloComercial: 'bar' },
];

// A permissão de fornecedores não abre mais um menu próprio: o cadastro ficou em Pessoas.
// Continua na tela de Usuários para liberar quem pode marcar e editar o papel de fornecedor.
const PERMISSOES_ERP_DETALHE = [
  { k: 'fornecedores', rotulo: 'Fornecedores' },
];

// Permissões granulares do Módulo Bar que NÃO abrem uma view própria (por isso não entram em
// MODULOS_ACESSO) mas precisam, do mesmo jeito, aparecer na tela de Usuários e Acessos para
// poderem ser atribuídas a um funcionário — ver renderPermsUsuario(). Os valores (k) são
// EXATAMENTE as permissões que private.perm()/private.perm_alguma() já checam no banco
// (distgestor_migration_016_modulo_bar.sql) — nunca inventar uma chave nova aqui sem também
// adicioná-la a perfis_permissoes_ck/private.usuarios_modulos() no banco.
const PERMISSOES_EXPRESS=[{k:'express_lancar',rotulo:'Express — abrir, lançar e entregar'},{k:'express_caixa',rotulo:'Express — receber, caixa e histórico'},{k:'express_configurar',rotulo:'Express — configurar produtos e mesas'},{k:'express_cancelar',rotulo:'Express — cancelar e estornar'}];
const PERMISSOES_ROTISSERIA=[{k:'rotisseria_lancar',rotulo:'Rotisseria — abrir comandas e lançar produtos'},{k:'rotisseria_caixa',rotulo:'Rotisseria — caixa e histórico de vendas'},{k:'rotisseria_configurar',rotulo:'Rotisseria — configurações'}];
const PERMISSOES_GASTRONOMIA = [{"k":"gastronomia_mesas","rotulo":"Gastronomia — mesas"},{"k":"gastronomia_pedidos","rotulo":"Gastronomia — pedidos"},{"k":"gastronomia_producao","rotulo":"Gastronomia — producao"},{"k":"gastronomia_expedicao","rotulo":"Gastronomia — expedicao"},{"k":"gastronomia_caixa","rotulo":"Gastronomia — caixa"},{"k":"gastronomia_configurar","rotulo":"Gastronomia — configurar"},{"k":"gastronomia_cancelar","rotulo":"Gastronomia — cancelar"},{"k":"gastronomia_estornar","rotulo":"Gastronomia — estornar"}];
const PERMISSOES_BAR_DETALHE = [
  { k: 'bar_mesas',              rotulo: 'Bar — Mesas (abrir mesa, adicionar pessoas)' },
  { k: 'bar_pedidos',            rotulo: 'Bar — Lançar pedidos (comanda)' },
  { k: 'bar_caixa',              rotulo: 'Bar — Caixa (receber pagamento)' },
  { k: 'bar_portaria',           rotulo: 'Bar — Portaria' },
  { k: 'bar_configurar',         rotulo: 'Bar — Configurações e cardápio' },
  { k: 'bar_cancelar_pedido',    rotulo: 'Bar — Cancelar item de pedido' },
  { k: 'bar_corrigir_pessoas',   rotulo: 'Bar — Corrigir pessoas (para menos)' },
  { k: 'bar_estornar_pagamento', rotulo: 'Bar — Estornar pagamento' },
  { k: 'bar_historico_consultar', rotulo: 'Bar — Consultar histórico de vendas' },
  { k: 'bar_historico_detalhar', rotulo: 'Bar — Visualizar detalhes de venda e documentos' },
  { k: 'bar_venda_editar', rotulo: 'Bar — Editar venda e cliente' },
  { k: 'bar_venda_cancelar', rotulo: 'Bar — Cancelar venda' },
  { k: 'bar_venda_refazer', rotulo: 'Bar — Refazer venda' },

];

// Módulos comerciais opcionais, contratados por empresa (independente da permissão do usuário).
// Genérico de propósito: adicionar um módulo comercial futuro (ex.: 'bar') não deve exigir
// alterar nenhuma outra função deste arquivo além desta lista + as entradas correspondentes em
// MODULOS_ACESSO com `moduloComercial: 'bar'` + a seção/HTML do menu daquele módulo.
//   chave     -> nome do módulo em private.empresa_tem_modulo('<chave>') (banco)
//   secaoId   -> id do <div> do menu lateral que agrupa o rótulo + os itens daquele módulo
const MODULOS_COMERCIAIS = [
 { chave:'express',secaoId:'secao-modulo-express' },
 { chave:'rotisseria',secaoId:'secao-modulo-rotisseria' },
 { chave: 'gastronomia', secaoId: 'secao-modulo-gastronomia' },
  { chave: 'pet', secaoId: 'secao-modulo-pet' },
  { chave: 'bar', secaoId: 'secao-modulo-bar' },
];
// Preenchido a cada login em carregarModulosComerciais() — nunca de localStorage. Ex.: { pet: true }
let modulosComerciais = {};

let acesso = { userId: null, papel: 'proprietario', permissoes: [], ativo: true };
function podeVerLancamentos(){
  if(acesso.papel === 'proprietario') return true;
  return ['notas_entrada','pdv','financeiro','fiscal','relatorios','bar_historico_consultar','gastronomia_caixa','rotisseria_caixa','express_caixa','pacotes'].some(k => acesso.permissoes.includes(k));
}
function podeAcessar(modulo){
  const temPermissaoFuncional = acesso.papel === 'proprietario' || acesso.permissoes.includes(modulo);
  if(!temPermissaoFuncional) return false;
  // Autorização 2 (comercial): se este módulo pertence a um módulo comercial opcional, a empresa
  // também precisa tê-lo contratado — vale até para o proprietário (é uma trava de empresa, não
  // de cargo). O núcleo do ERP (sem `moduloComercial`) não passa por esta checagem extra.
  const cfg = MODULOS_ACESSO.find(m => m.k === modulo);
  if(cfg && cfg.moduloComercial) return !!modulosComerciais[cfg.moduloComercial];
  return true;
}

// Autorização 1 (comercial): pergunta ao banco se a empresa ativa tem `chave` contratado e
// ativo (private.empresa_tem_modulo, Migration 006 — SECURITY DEFINER, schema private). Nunca
// lê a tabela empresa_modulos direto (RLS dela não libera nenhuma política para o navegador,
// de propósito) e nunca usa localStorage como fonte de verdade. Falha de qualquer tipo (função
// ainda não exposta ao PostgREST, rede, etc.) é tratada como módulo OFF (fail-closed): uma
// empresa sem o módulo continua usando o ERP normalmente, e uma falha de leitura nunca libera
// por engano uma tela que não deveria aparecer.
async function empresaTemModulo(chave){
  try{
    const { data, error } = await supabase.rpc('empresa_tem_modulo', { p_modulo: chave });
    if(error){
      console.warn(`Não foi possível verificar o módulo comercial "${chave}" (tratando como não contratado):`, error.message || error);
      return false;
    }
    return !!data;
  } catch(e){
    console.warn(`Não foi possível verificar o módulo comercial "${chave}" (tratando como não contratado):`, e);
    return false;
  }
}

async function carregarModulosComerciais(){
  const resultado = {};
  for(const m of MODULOS_COMERCIAIS){
    resultado[m.chave] = await empresaTemModulo(m.chave);
  }
  modulosComerciais = resultado;
  const exOrigem=document.querySelector('#cp-origem option[value="EXPRESS"]');if(exOrigem){exOrigem.hidden=exOrigem.disabled=!resultado.express;}
  const gsOrigem=document.querySelector('#cp-origem option[value="GASTRONOMIA"]');if(gsOrigem){gsOrigem.hidden=gsOrigem.disabled=!resultado.gastronomia;}
}

let pdvPermitirSemEstoque = false;   // configuração da EMPRESA (Configurações > Vendas); o banco é quem realmente decide


async function detectarRecursos(){
  // A coluna produtos.estoque_minimo é criada no banco do DistGestor por SQL separado.
  // Enquanto ela não existir, o sistema usa o comportamento antigo (alerta em 5 unidades).
  const { error } = await supabase.from('produtos').select('estoque_minimo').limit(1);
  recursos.estoqueMinimo = !error;
  // produtos.categoria (Migration 004): habilita o campo Categoria na importação
  const cat = await supabase.from('produtos').select('categoria').limit(1);
  recursos.categoria = !cat.error;
  // produtos.venda_granel (Migration 035): habilita o campo "Vender a granel" no cadastro e o fluxo de peso no PDV
  const gr = await supabase.from('produtos').select('venda_granel').limit(1);
  recursos.vendaGranel = !gr.error;
  // produtos.ativo (Migration 046): habilita Inativar/Reativar produto e os filtros Ativos | Inativos | Todos
  const pa = await supabase.from('produtos').select('ativo').limit(1);
  recursos.produtoAtivo = !pa.error;
}

// empresa_id do usuário logado (usado nos inserts, como já era feito antes).
// A garantia de que ninguém grava/lê dados de outra empresa continua sendo a RLS do banco.
let empresaCache = { userId: null, empresaId: null };
async function obterEmpresaId(){
  const { data: { session } } = await supabase.auth.getSession();
  const user = session && session.user;
  if(!user) throw new Error('Sessão expirada. Faça login novamente.');
  if(empresaCache.userId === user.id && empresaCache.empresaId) return empresaCache.empresaId;
  const { data: perfil, error } = await supabase.from('perfis').select('empresa_id').eq('id', user.id).single();
  if(error || !perfil) throw new Error('Não foi possível identificar a empresa do usuário.');
  empresaCache = { userId: user.id, empresaId: perfil.empresa_id };
  return perfil.empresa_id;
}

// O Supabase devolve no máximo 1.000 linhas por consulta. Esta função lê em páginas
// (montarConsulta deve devolver uma consulta NOVA a cada chamada e ter ordem estável).
async function buscarTodos(montarConsulta, { tamanhoPagina = 1000, maximo = 100000 } = {}){
  const todos = [];
  for(let ini = 0; ini < maximo; ini += tamanhoPagina){
    const { data, error } = await montarConsulta().range(ini, ini + tamanhoPagina - 1);
    if(error) return { data: null, error };
    todos.push(...(data || []));
    if(!data || data.length < tamanhoPagina) break;
  }
  return { data: todos, error: null };
}

// Texto de busca seguro para usar dentro de filtros .or(...)
function termoSeguro(t){ return String(t || '').replace(/[,()"'\\%*]/g, ' ').replace(/\s+/g, ' ').trim(); }

// Valor entre aspas quando necessário (filtros .or com vírgula/parênteses)
function valorFiltro(v){
  const s = String(v);
  return /[,()"\\]/.test(s) ? '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"' : s;
}

function debounce(fn, ms = 250){
  let t;
  return (...args) => { clearTimeout(t); t = setTimeout(() => fn(...args), ms); };
}

function dataLocalISO(d){
  return d.getFullYear() + '-' + String(d.getMonth() + 1).padStart(2, '0') + '-' + String(d.getDate()).padStart(2, '0');
}

function renderPaginacao(elId, { pagina, total, porPagina, aoMudar }){
  const el = $(elId);
  if(total <= porPagina){ el.classList.add('hidden'); el.innerHTML = ''; return; }
  const totalPaginas = Math.ceil(total / porPagina);
  const ini = (pagina - 1) * porPagina + 1;
  const fim = Math.min(pagina * porPagina, total);
  el.innerHTML = `
    <span>${ini}–${fim} de ${total.toLocaleString('pt-BR')}</span>
    <div class="paginacao-botoes">
      <button type="button" data-a="ant" ${pagina <= 1 ? 'disabled' : ''}>Anterior</button>
      <button type="button" data-a="prox" ${pagina >= totalPaginas ? 'disabled' : ''}>Próxima</button>
    </div>`;
  el.classList.remove('hidden');
  el.querySelector('[data-a="ant"]').addEventListener('click', () => aoMudar(pagina - 1));
  el.querySelector('[data-a="prox"]').addEventListener('click', () => aoMudar(pagina + 1));
}

const MSG_NAO_CONFIGURADO = 'O Florest ERP ainda não está conectado a um banco de dados. Preencha SUPABASE_URL e SUPABASE_ANON_KEY no início do script do index.html com os dados do projeto Supabase do Florest ERP.';

function showMsg(text, type){
  const box = $('auth-msg');
  box.innerHTML = `<div class="msg ${type}">${text}</div>`;
}
function clearMsg(){ $('auth-msg').innerHTML = ''; }

// Regra única de senha (cadastro, funcionário e redefinição): de 5 a 18 caracteres, sem exigir maiúscula, minúscula, número ou símbolo.
const SENHA_MIN = 5, SENHA_MAX = 18;
const MSG_SENHA = 'Use uma senha de 5 a 18 caracteres.';
const senhaValida = (s) => typeof s === 'string' && s.length >= SENHA_MIN && s.length <= SENHA_MAX;

function traduzErro(msg){
  if(!msg) return 'Ocorreu um erro. Tente novamente.';
  if(msg.includes('Invalid login credentials')) return 'E-mail ou senha inválidos.';
  if(msg.includes('User already registered')) return 'Já existe uma conta com esse e-mail.';
  if(msg.includes('Password should be at least') || msg.includes('Password should contain') || msg.includes('weak_password')) return MSG_SENHA;
  if(msg.includes('Unable to validate email')) return 'Informe um e-mail válido.';
  return msg;
}

// ---------- Alternar abas ----------
$('tab-login').addEventListener('click', () => {
  $('tab-login').classList.add('active');
  $('tab-cadastro').classList.remove('active');
  $('form-login').classList.remove('hidden');
  $('form-cadastro').classList.add('hidden');
  // Sempre volta para o login novo (ERP) como padrão ao retornar da aba de cadastro.
  $('form-login-erp').classList.remove('hidden');
  $('form-login-legado').classList.add('hidden');
  $('auth-card-titulo').textContent = 'Bem-vindo ao Florest ERP';
  $('auth-card-subtitulo').textContent = 'Acesse sua conta para continuar';
  clearMsg();
});
$('tab-cadastro').addEventListener('click', () => {
  $('tab-cadastro').classList.add('active');
  $('tab-login').classList.remove('active');
  $('form-cadastro').classList.remove('hidden');
  $('form-login').classList.add('hidden');
  $('auth-card-titulo').textContent = 'Criar conta no Florest ERP';
  $('auth-card-subtitulo').textContent = 'Leva menos de um minuto.';
  clearMsg();
});

// ---------- Mostrar/ocultar senha (apenas visual, não afeta o login) ----------
document.querySelectorAll('.auth-toggle-senha').forEach(btn => {
  btn.addEventListener('click', () => {
    const input = $(btn.dataset.target);
    input.type = input.type === 'password' ? 'text' : 'password';
  });
});

// ---------- Alternar entre o login novo (ERP) e o login antigo (compatibilidade) ----------
$('btn-acesso-antigo').addEventListener('click', () => {
  $('form-login-erp').classList.add('hidden');
  $('form-login-legado').classList.remove('hidden');
  clearMsg();
});
$('btn-acesso-novo').addEventListener('click', () => {
  $('form-login-legado').classList.add('hidden');
  $('form-login-erp').classList.remove('hidden');
  clearMsg();
});

// ---------- Florest Sync: aviso ao Admin central (não bloqueia o cadastro/login) ----------
// Chama a Edge Function 'florest-notificar' com o JWT do usuário logado (body vazio: a empresa é descoberta no servidor).
// Uma única tentativa, sem loop. Qualquer falha é ignorada: o evento continua pendente e é reenviado no próximo login.
async function notificarFlorest(){
  try{
    const tentativa = supabase.functions.invoke('florest-notificar', { body: {} });
    const limite = new Promise((resolve) => setTimeout(() => resolve({ error: { timeout: true } }), 15000));
    const { error } = await Promise.race([tentativa, limite]);
    if(error) console.warn('Notificação de cadastro não concluída; será tentada novamente depois.');
  }catch(_e){
    console.warn('Notificação de cadastro não concluída; será tentada novamente depois.');
  }
}

// ---------- Cadastro ----------
$('form-cadastro').addEventListener('submit', async (e) => {
  e.preventDefault();
  clearMsg();
  if(!SUPABASE_CONFIGURADO){ showMsg(MSG_NAO_CONFIGURADO, 'error'); return; }

  const nomeEmpresa = $('cad-empresa').value.trim();
  const nomeResponsavel = $('cad-nome').value.trim();
  const email = $('cad-email').value.trim();
  const usuario = $('cad-usuario').value.trim();
  const senha = $('cad-senha').value;
  const senha2 = $('cad-senha2').value;

  // Mesmo formato exigido pela constraint perfis_usuario_formato_ck (Migration 021) e validado
  // de novo no servidor por registrar_empresa (Migration 026) — a checagem aqui é só uma
  // conveniência para o usuário, nunca a garantia real.
  if(!/^\S{2,60}$/.test(usuario)){
    showMsg('Informe um usuário sem espaços, de 2 a 60 caracteres.', 'error');
    return;
  }
  if(!senhaValida(senha)){
    showMsg(MSG_SENHA, 'error');
    return;
  }
  if(senha !== senha2){
    showMsg('As senhas não coincidem.', 'error');
    return;
  }

  const btn = $('btn-cadastro');
  btn.disabled = true;
  btn.textContent = 'Criando conta...';

  // Guarda o cadastro pendente dentro do próprio auth.users (raw_user_meta_data/user_metadata),
  // sem precisar de tabela nova: se este signUp não devolver sessão agora (confirmação de e-mail
  // pendente, ou qualquer outro motivo), esses dados são lidos de volta em
  // carregarPerfilEMostrarApp() na primeira vez que este usuário tiver uma sessão válida, e só
  // então empresa/perfil são criados — nunca sem auth.uid() resolvido (ver recuperação abaixo).
  const { data: signUpData, error: signUpError } = await supabase.auth.signUp({
    email, password: senha,
    options: {
      data: {
        registro_pendente: {
          nome_empresa: nomeEmpresa,
          nome_responsavel: nomeResponsavel,
          email_empresa: email,
          usuario_proprietario: usuario
        }
      }
    }
  });

  if(signUpError){
    showMsg(traduzErro(signUpError.message), 'error');
    btn.disabled = false;
    btn.textContent = 'Criar conta grátis';
    return;
  }

  if(!signUpData.session){
    showMsg('Conta criada! Verifique seu e-mail para confirmar antes de entrar.', 'success');
    btn.disabled = false;
    btn.textContent = 'Criar conta grátis';
    return;
  }

  const userId = signUpData.user.id;

  const { error: rpcError } = await supabase.rpc('registrar_empresa', {
    nome_empresa: nomeEmpresa,
    nome_responsavel: nomeResponsavel,
    email_empresa: email,
    usuario_proprietario: usuario
  });

  if(rpcError){
    showMsg('Conta criada, mas houve um erro ao registrar a empresa: ' + rpcError.message, 'error');
    btn.disabled = false;
    btn.textContent = 'Criar conta grátis';
    return;
  }

  await notificarFlorest();   // antes do signOut (usa o JWT do usuário); falha não impede o cadastro
  await supabase.auth.signOut();
  btn.disabled = false;
  btn.textContent = 'Criar conta grátis';
  $('form-cadastro').reset();
  $('tab-login').classList.add('active');
  $('tab-cadastro').classList.remove('active');
  $('form-login').classList.remove('hidden');
  $('form-cadastro').classList.add('hidden');
  $('auth-card-titulo').textContent = 'Bem-vindo ao Florest ERP';
  $('auth-card-subtitulo').textContent = 'Acesse sua conta para continuar';
  showMsg('Cadastro recebido! Sua conta está em análise — assim que for aprovada, você poderá entrar normalmente com o e-mail e senha que acabou de criar.', 'success');
});

// ---------- Login (novo, padrão): e-mail da empresa + usuário + senha, via Edge Function florest-login ----------
$('form-login-erp').addEventListener('submit', async (e) => {
  e.preventDefault();
  e.stopPropagation();
  clearMsg();
  if(!SUPABASE_CONFIGURADO){ showMsg(MSG_NAO_CONFIGURADO, 'error'); return; }

  const empresaEmail = $('login-erp-empresa').value.trim();
  const usuario = $('login-erp-usuario').value.trim();
  const senha = $('login-erp-senha').value;

  const btn = $('btn-login-erp');
  btn.disabled = true;
  btn.textContent = 'Entrando...';

  let resposta;
  try {
    const resp = await fetch(`${SUPABASE_URL}/functions/v1/florest-login`, {
      method: 'POST',
      headers: {
        'content-type': 'application/json',
        'apikey': SUPABASE_ANON_KEY,
        'authorization': `Bearer ${SUPABASE_ANON_KEY}`,
      },
      body: JSON.stringify({ empresa: empresaEmail, usuario, senha, superficie: 'erp' }),
    });
    resposta = await resp.json().catch(() => null);
  } catch(_e) {
    showMsg('Não foi possível conectar. Verifique sua internet e tente novamente.', 'error');
    btn.disabled = false;
    btn.textContent = 'ENTRAR NO SISTEMA';
    return;
  }

  if(!resposta || !resposta.ok){
    showMsg((resposta && resposta.mensagem) || 'Empresa, usuário ou senha inválidos.', 'error');
    btn.disabled = false;
    btn.textContent = 'ENTRAR NO SISTEMA';
    return;
  }

  const { error: sessaoError } = await supabase.auth.setSession({
    access_token: resposta.session.access_token,
    refresh_token: resposta.session.refresh_token,
  });
  if(sessaoError){
    showMsg('Não foi possível concluir o login. Tente novamente.', 'error');
    btn.disabled = false;
    btn.textContent = 'ENTRAR NO SISTEMA';
    return;
  }

  await carregarPerfilEMostrarApp(resposta.perfil.id, empresaEmail);
  btn.disabled = false;
  btn.textContent = 'ENTRAR NO SISTEMA';
});

// ---------- Login (antigo, compatibilidade): e-mail pessoal + senha, via supabase.auth.signInWithPassword ----------
$('form-login-legado').addEventListener('submit', async (e) => {
  e.preventDefault();
  clearMsg();
  if(!SUPABASE_CONFIGURADO){ showMsg(MSG_NAO_CONFIGURADO, 'error'); return; }

  const email = $('login-email').value.trim();
  const senha = $('login-senha').value;

  const btn = $('btn-login');
  btn.disabled = true;
  btn.textContent = 'Entrando...';

  const { data, error } = await supabase.auth.signInWithPassword({ email, password: senha });

  if(error){
    showMsg(traduzErro(error.message), 'error');
    btn.disabled = false;
    btn.textContent = 'Entrar';
    return;
  }

  await carregarPerfilEMostrarApp(data.user.id, email);
  btn.disabled = false;
  btn.textContent = 'Entrar';
});

// ---------- Logout ----------
$('btn-logout').addEventListener('click', async () => {
  rotisseriaApp?.stop();
  expressApp?.stop();
  barPedidosApp?.stop();
  await supabase.auth.signOut();
  $('view-inicio').replaceChildren();
  acesso = { userId: null, papel: 'proprietario', permissoes: [], ativo: true };
  pdvCarrinho = [];           // o cupom em andamento não pode passar para o próximo usuário
  pdvPermitirSemEstoque = false;
  renderCarrinho();
  cmdReset();                 // comandas e contas a receber não passam para o próximo usuário
  crReset();
  cpReset();
  viewAtual = null;           // MARIA: esconde o atalho flutuante e apaga a conversa
  atualizarMariaFlutuante();
  mariaReiniciar();
  appScreen.classList.add('hidden');
  authScreen.classList.remove('hidden');
  $('form-login-erp').reset();
  $('form-login-legado').reset();
  $('form-cadastro').reset();
});

// ---------- Helpers de tela ----------
function mostrarApp({ nomeEmpresa, nomeResponsavel, email }){
  window.__pdxOperador = nomeResponsavel || email || '';   // exibido no cabeçalho do PDV
  $('topbar-empresa').textContent = nomeEmpresa;
  $('topbar-email').textContent = email;
  $('topbar-empresa-mini').textContent = nomeEmpresa;
  const inicial = (nomeEmpresa || '?').trim().charAt(0).toUpperCase() || '?';
  $('sidebar-avatar-inicial').textContent = inicial;
  $('topbar-avatar-inicial').textContent = inicial;
  mariaReiniciar();   // conversa nova a cada login
  authScreen.classList.add('hidden');
  appScreen.classList.remove('hidden');
}

async function carregarPerfilEMostrarApp(userId, email){
  // Com a Migration 004 o perfil traz papel/permissões/ativo. Sem ela (banco antigo), cai no select antigo e
  // o usuário é tratado como proprietário — nada muda para quem ainda não migrou.
  let { data: perfil, error } = await supabase
    .from('perfis')
    .select('nome, papel, permissoes, ativo, empresas(nome, bloqueado, vencimento, status_conta)')
    .eq('id', userId)
    .single();
  if(error){
    ({ data: perfil, error } = await supabase
      .from('perfis')
      .select('nome, empresas(nome, bloqueado, vencimento, status_conta)')
      .eq('id', userId)
      .single());
  }

  if(error || !perfil){
    // ---- Recuperação de cadastro pendente (signUp sem sessão — ver handler de Cadastro) ----
    // Só tenta se uma consulta DEDICADA confirmar que realmente não existe perfis para este
    // usuário (nunca a partir do erro das consultas acima, que também disparam por qualquer
    // outra falha/instabilidade; nesses casos cai direto no aviso de sempre, sem tentar nada).
    const { data: perfilExiste, error: erroExiste } = await supabase
      .from('perfis')
      .select('id')
      .eq('id', userId)
      .maybeSingle();

    if(!erroExiste && !perfilExiste){
      const { data: userData } = await supabase.auth.getUser();
      const pendente = userData && userData.user && userData.user.user_metadata
        ? userData.user.user_metadata.registro_pendente
        : null;

      // Exige TODOS os campos esperados, sem exceção — qualquer um ausente/vazio e a recuperação
      // nem é tentada (nunca cria empresa/perfil parcial a partir de um cadastro incompleto).
      const pendenteCompleto = !!pendente &&
        typeof pendente.nome_empresa === 'string' && pendente.nome_empresa.trim() &&
        typeof pendente.nome_responsavel === 'string' && pendente.nome_responsavel.trim() &&
        typeof pendente.email_empresa === 'string' && pendente.email_empresa.trim() &&
        typeof pendente.usuario_proprietario === 'string' && pendente.usuario_proprietario.trim();

      if(pendenteCompleto){
        // Uma única tentativa, sem loop. registrar_empresa recusa sozinha criar uma segunda
        // empresa/perfil se, por alguma corrida, este usuário já tiver um — nunca sobrescreve
        // nem atualiza nada existente.
        const { error: recuperaError } = await supabase.rpc('registrar_empresa', {
          nome_empresa: pendente.nome_empresa,
          nome_responsavel: pendente.nome_responsavel,
          email_empresa: pendente.email_empresa,
          usuario_proprietario: pendente.usuario_proprietario
        });
        if(!recuperaError){
          // Busca de novo (mesma consulta do início da função) — nunca chama registrar_empresa
          // uma segunda vez, dê ela certo ou errado.
          ({ data: perfil, error } = await supabase
            .from('perfis')
            .select('nome, papel, permissoes, ativo, empresas(nome, bloqueado, vencimento, status_conta)')
            .eq('id', userId)
            .single());
        }
      }
    }
  }

  if(error || !perfil){
    // Sessão salva no navegador não corresponde mais a uma conta válida (ex: usuário apagado no
    // Supabase) OU havia um cadastro pendente que não foi possível concluir agora (ver acima).
    await supabase.auth.signOut();
    appScreen.classList.add('hidden');
    loading.classList.add('hidden');
    authScreen.classList.remove('hidden');
    showMsg('Não foi possível concluir seu acesso. Faça login novamente ou, se o problema continuar, fale com o suporte.', 'error');
    return;
  }

  const empresa = perfil.empresas;

  if(empresa && empresa.status_conta === 'pendente'){
    await notificarFlorest();   // uma tentativa: reenvia evento pendente, se houver; antes do signOut
    await supabase.auth.signOut();
    appScreen.classList.add('hidden');
    loading.classList.add('hidden');
    authScreen.classList.remove('hidden');
    showMsg('Sua conta ainda está em análise. Assim que for aprovada, você poderá entrar normalmente.', 'success');
    return;
  }

  if(empresa && empresa.bloqueado){
    await supabase.auth.signOut();
    appScreen.classList.add('hidden');
    loading.classList.add('hidden');
    authScreen.classList.remove('hidden');
    showMsg('Seu acesso está bloqueado. Entre em contato com seu revendedor.', 'error');
    return;
  }

  if(perfil.ativo === false){
    await supabase.auth.signOut();
    appScreen.classList.add('hidden');
    loading.classList.add('hidden');
    authScreen.classList.remove('hidden');
    showMsg('Seu usuário está desativado. Fale com o administrador da sua empresa.', 'error');
    return;
  }

  acesso = {
    userId,
    papel: perfil.papel === 'funcionario' ? 'funcionario' : 'proprietario',
    permissoes: Array.isArray(perfil.permissoes) ? perfil.permissoes : [],
    ativo: true,
  };

  mostrarApp({
    nomeEmpresa: empresa ? empresa.nome : '',
    nomeResponsavel: perfil.nome,
    email
  });

  if(empresa && empresa.vencimento){
    const hoje = new Date();
    hoje.setHours(0,0,0,0);
    const vencimento = new Date(empresa.vencimento + 'T00:00:00');
    const diasRestantes = Math.round((vencimento - hoje) / (1000*60*60*24));

    const banner = $('banner-vencimento');
    if(diasRestantes <= 5){
      banner.classList.remove('hidden');
      banner.textContent = diasRestantes >= 0
        ? `Faltam ${diasRestantes} dia(s) para vencer sua licença. Entre em contato com seu revendedor.`
        : `Sua licença está vencida há ${Math.abs(diasRestantes)} dia(s). Regularize para evitar o bloqueio do acesso.`;
    } else {
      banner.classList.add('hidden');
    }
  }

  await detectarRecursos();
  await carregarModulosComerciais();   // empresa_modulos (ex.: Módulo Pet) — sempre lido do banco, nunca de cache local
  aplicarAcessoNaTela();
  irParaTelaInicial();   // abre sempre o primeiro módulo liberado ao usuário (Dashboard removido — não é mais tela de entrada; só PDV = direto no caixa)
}

// ---------- Aplicar o acesso na tela ----------
function aplicarAcessoNaTela(){
  $('nav-meu-site').classList.toggle('hidden', acesso.papel!=='proprietario');
  $('nav-inicio').classList.toggle('hidden',!podeAcessar('relatorios'));
  MODULOS_ACESSO.forEach(m => $('nav-' + m.view).classList.toggle('hidden', !podeAcessar(m.k)));
  $('nav-clientes').classList.toggle('hidden', !(podeAcessar('clientes') || podeAcessar('fornecedores')));
  $('nav-lancamentos').classList.toggle('hidden', !podeVerLancamentos());
  // Seção inteira de cada módulo comercial (rótulo "MÓDULO PET" + itens): some junto quando a
  // empresa não tem o módulo contratado, nunca deixando um título "órfão" sem nenhum item visível
  // (os itens dentro dela já são individualmente controlados pela permissão do usuário, acima).
  MODULOS_COMERCIAIS.forEach(m => {
    const secao = $(m.secaoId);
    if(secao) secao.classList.toggle('hidden', !modulosComerciais[m.chave]);
  });
}

function primeiroModuloPermitido(exceto){
  const ordem = ['pdv', 'clientes', 'fornecedores', 'produtos', 'estoque', 'notas_entrada', 'financeiro', 'fiscal', 'relatorios', 'configuracoes', 'usuarios', 'maria_acessar', 'rotisseria_visualizar', 'express_visualizar'];
  const k = ordem.find(m => m !== exceto && podeAcessar(m));
  if(!k) return null;
  if(k === 'clientes' || k === 'fornecedores') return 'clientes';
  return MODULOS_ACESSO.find(m => m.k === k).view;
}

// Depois do login: abre o primeiro módulo permitido (quem só tem PDV cai direto na tela do caixa).
function irParaTelaInicial(){
  const view = podeAcessar('relatorios') ? 'inicio' : primeiroModuloPermitido();
  const aviso = $('aviso-sem-acesso');
  if(!view){
    Object.keys(CARREGADORES_VIEW).forEach(v => $('view-' + v).classList.add('hidden'));
    aviso.classList.remove('hidden');
    viewAtual = null;
    atualizarMariaFlutuante();
    return;
  }
  aviso.classList.add('hidden');
  abrirView(view);
}

/* [[bloco:usuarios-inicio]] */

function mensagemBancoAcesso(error){
  const m = (error && error.message) || '';
  if(error && (error.code === 'PGRST202' || error.code === '42883' || /could not find the function|does not exist/i.test(m))){
    return 'Este recurso ainda não foi ativado no banco de dados (falta executar a Migration 004).';
  }
  return m || 'Erro inesperado.';
}

/* [[bloco:usuarios-lista]] */

function gerarSenhaAleatoria(){
  const alfabeto = 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789';
  const bytes = new Uint8Array(12);
  crypto.getRandomValues(bytes);
  return [...bytes].map(b => alfabeto[b % alfabeto.length]).join('');
}

// Erro de Edge Function: a mensagem amigável vem no corpo JSON ({ mensagem }).
async function mensagemErroFuncao(error, data){
  if(data && data.mensagem) return data.mensagem;
  try {
    if(error && error.context && typeof error.context.json === 'function'){
      const j = await error.context.json();
      if(j && j.mensagem) return j.mensagem;
    }
  } catch(e){ /* cai na mensagem genérica */ }
  if(error && /failed to send|fetch|not found|404/i.test(error.message || '')){
    return 'A função de criação de usuários ainda não foi publicada (distgestor-usuarios).';
  }
  return 'Não foi possível concluir. Tente novamente.';
}

/* [[bloco:usuarios-acoes]] */

/* [[bloco:configuracoes]] */

/* [[bloco:pet]] */

function formatarDataBR(iso){
  if(!iso) return '—';
  return new Date(iso + 'T12:00:00').toLocaleDateString('pt-BR');
}


/* [[bloco:maria]] */

let viewAtual = null;       // view aberta no momento (null = nenhuma / fora do ERP)


// ---------- Navegação entre módulos ----------
let expressApp;
async function iniciarExpress(){
 const {criarExpress}=await import('./express.js?v=20261223-istambul-vias-massa');
 expressApp ||= criarExpress({supabase,acessoAtual:()=>acesso,perguntarCupom:perguntarCupomVenda,prepararTaxas:formas=>prepararTaxasRecebimentoMesa(supabase,formas),abrirProdutos:()=>abrirView('produtos'),abrirFiscal:()=>abrirView('fiscal'),abrirFinanceiro:()=>abrirView('financeiro'),abrirImpressoras:()=>abrirView('configuracoes')});
 return expressApp.start();
}
let rotisseriaApp;
function iniciarRotisseria(){
 rotisseriaApp ||= criarRotisseria({supabase,perguntarCupom:perguntarCupomVenda,acessoAtual:()=>acesso,emitirNFCe:chamarEmissaoRealNFCe,mensagemFiscal:mensagemResultadoFiscal,fiscalPermitido:fiscalEmissaoCaixaPermitida,abrirImpressoras:()=>{if(!podeAcessar('configuracoes'))throw Error('O cadastro de impressoras exige acesso às Configurações do ERP. Solicite ao proprietário.');abrirView('configuracoes');},prepararTaxas:formas=>prepararTaxasRecebimentoMesa(supabase,formas),
 contingenciaFiscal:async(venda,feedback)=>{if(await ctgContingenciaAtiva()){await ctgFluxoEmitir(venda,feedback);return true;}return false;},
 imprimirFiscal:async id=>{const {data,error}=await supabase.from('documentos_fiscais').select(NFCE_COLUNAS_IMPRESSAO).eq('id',id).maybeSingle();if(error)throw error;if(!data||data.status!=='autorizada')throw Error('NFC-e ainda não autorizada. Consulte a tela Fiscal.');if(!nfceImprimirDocumento(data).ok)throw Error('Não foi possível abrir a impressão. Consulte a tela Fiscal.');}});
 return rotisseriaApp.start();
}
async function abrirPainelFlorest(){
  const root=$('view-inicio');
  const hoje=new Date();
  const dias=Array.from({length:7},(_,i)=>new Date(hoje.getFullYear(),hoje.getMonth(),hoje.getDate()-6+i));
  const dia=dataLocalISO(hoje);
  const periodo={dataInicio:dia,dataFim:dia};
  root.innerHTML=`<div class="pv-title"><div><h2>Visão geral</h2><p>${hoje.toLocaleDateString('pt-BR',{dateStyle:'full'})}</p></div>
    <div><button class="fl-btn" data-ir="inicio">Atualizar</button> ${podeAcessar('pdv')?'<button class="fl-btn primary" data-ir="pdv">+ Nova venda</button>':''}</div></div>
    <div class="pv-stats"></div><div class="pv-grid"><section class="fl-card"><h3>Vendas da semana</h3><p>Últimos 7 dias</p><div data-graf>Carregando…</div></section>
    <section class="fl-card"><h3>Mais vendidos hoje</h3><div data-top>Carregando…</div><button class="fl-btn" data-ir="relatorios">Ver relatórios →</button></section></div>
    ${podeAcessar('estoque')?'<section class="fl-card pv-title"><strong data-baixo>Consultando estoque…</strong><button class="fl-btn" data-ir="estoque">Conferir estoque →</button></section>':''}`;
  root.querySelectorAll('[data-ir]').forEach(b=>b.onclick=()=>abrirView(b.dataset.ir));
  const graf=root.querySelector('[data-graf]'),top=root.querySelector('[data-top]'),baixo=root.querySelector('[data-baixo]');
  const card=t=>{
    const el=document.createElement('section');
    el.className='fl-card';
    el.innerHTML='<b>'+t+'</b><strong>…</strong><small></small>';
    root.querySelector('.pv-stats').append(el);
    return (valor,nota='')=>{el.children[1].textContent=valor;el.children[2].textContent=nota};
  };
  const vendas=card('Vendas de hoje'),ticket=card('Ticket médio'),saldo= podeAcessar('financeiro')?card('Saldo do dia'):null;
  if(baixo) buscarProdutosParaRelatorioEstoque().then(lista=>{
    const n=lista.filter(p=>p.ativo!==false && situacaoEstoque(p)!=='ok').length;
    baixo.textContent=n===1?'1 produto com estoque baixo':n+' produtos com estoque baixo';
  }).catch(()=>baixo.textContent='Estoque indisponível');
  relatorioProdutosMaisVendidos(periodo).then(({linhas})=>{
    top.innerHTML=linhas.slice(0,5).map(([nome,qtd])=>`<div class="pv-rank"><span>${nome}</span><b>${qtd}</b></div>`).join('')||'<p>Sem itens vendidos hoje.</p>';
  }).catch(()=>top.textContent='Produtos indisponíveis');
  try{
    const lista=await buscarVendasPeriodoRelatorio({...periodo,dataInicio:dataLocalISO(dias[0])});
    const totals=dias.map(()=>0);
    let n=0;
    const datas=dias.map(dataLocalISO);
    for(const v of lista){
      const i=datas.indexOf(dataLocalISO(new Date(v.criado_em)));
      if(i>=0) totals[i]+=Number(v.total);
      if(i===6)n++;
    }
    vendas(formatarReais(totals[6]),n===1?'1 venda':n+' vendas');
    ticket(n?formatarReais(totals[6]/n):'—','Valor médio por venda');
    const max=Math.max(1,...totals);
    graf.innerHTML='<div class="pv-bars">'+totals.map((t,i)=>`<div tabindex="0" aria-label="${datas[i]} · ${formatarReais(t)}" style="height:${Math.max(1,t/max*92)}%"><span>${dias[i].toLocaleDateString('pt-BR',{weekday:'short'})}</span></div>`).join('')+'</div>Total da semana · '+formatarReais(totals.reduce((a,b)=>a+b,0));
    if(saldo && root.contains(graf) && viewAtual==='inicio' && podeAcessar('financeiro')){
      try{
        const {data,error}=await buscarTodos(()=>supabase.from('despesas').select('id,valor').eq('data',dia).order('id'));
        if(error)throw error;
        const gastos=data.reduce((s,d)=>s+Number(d.valor),0);
        saldo(formatarReais(totals[6]-gastos),'Despesas de '+formatarReais(gastos));
      }catch{saldo('Indisponível')}
    }
  }catch{vendas('—');ticket('—');saldo?.('—');graf.textContent='Vendas indisponíveis. Tente atualizar.'}
}


const CARREGADORES_VIEW = {
  inicio: abrirPainelFlorest,
 'express':()=>iniciarExpress(),
 'rotisseria':()=>iniciarRotisseria(),
  'clientes': () => carregarClientes(),
  'meu-site': async () => {
    const root=$('view-meu-site');
    root.textContent='Carregando site…';
    try { const site=await import('./meu-site.js'); await site.abrir(root,supabase); }
    catch(e){ root.textContent=e.message||'Não foi possível abrir Meu Site.'; }
  },
  'produtos': () => carregarProdutos(1),
  'estoque': () => carregarEstoque(1),
  'pdv': () => { cmdFecharTudo(); prepararPdv(); ctgCarregarStatus(true); ctgRegularizarAutomatico('abertura'); },
  'notas-entrada': () => carregarNotasEntrada(),
  'lancamentos': async () => { const tela = await import('./lancamentos.js?v=20261230-bolinha'); await tela.abrirLancamentos(); },
  'financeiro': () => finAbrir(),
  'fiscal': (filaNfe55) => { fpqResetar(); if(typeof FCP !== 'undefined' && FCP.aba === 'nfce') fcpTrocarAba('nfce'); if(filaNfe55){ fcpTrocarAba('nfe55',filaNfe55); return; } ctgCarregarStatus(true); ctgRegularizarAutomatico('abertura'); if(typeof FCP !== 'undefined' && FCP.aba === 'corrigir') fcpAbrir(); else if(typeof FCP !== 'undefined' && FCP.aba === 'contingencia') ctgAbrirAba(); else if(typeof FCP !== 'undefined' && FCP.aba === 'xml-contador') xmlcAbrir(); else if(typeof FCP !== 'undefined' && FCP.aba === 'nfe55') nfe55Abrir(); },
  'relatorios': () => prepararCentralRelatorios(),
  'configuracoes': () => { carregarConfiguracoesFiscais(); carregarOpcoesOperacionais(); carregarImpressoras(); paCarregar(); },
  'usuarios': () => carregarUsuarios(),
  // ---- MARIA (permissão específica maria_acessar) ----
  'maria': () => mariaAbrir(),
  // ---- Módulo comercial: PET ----
  'agenda': () => carregarAgendaView(),
  'pets': () => carregarPetsView(),
  'pacotes': () => carregarPacotesView(),
  // ---- Módulo comercial: BAR ----
  'gastronomia': () => iniciarGastronomia(),
  'bar': () => carregarBarView(),
};

function abrirView(view, filaNfe55 = null){
  // Use a chave de permissão definida em MODULOS_ACESSO, não o nome da view.
  // Ex.: view 'bar' exige 'bar_visualizar' e também módulo comercial 'bar' ativo.
  const cfgAcessoView = view==='inicio' ? {k:'relatorios'} : view==='lancamentos' ? {k:'lancamentos'} : MODULOS_ACESSO.find(m => m.view === view);
  if(view==='meu-site' ? acesso.papel!=='proprietario' : view==='clientes' ? !(podeAcessar('clientes') || podeAcessar('fornecedores')) : view==='lancamentos' ? !podeVerLancamentos() : (!cfgAcessoView || !podeAcessar(cfgAcessoView.k))) return;
  if(view !== 'rotisseria') rotisseriaApp?.stop();
  if(view !== 'express') expressApp?.stop();
  if(view !== 'bar') barPedidosApp?.stop();
  viewAtual = view;                                   // MARIA flutuante: decide se aparece nesta tela
  atualizarMariaFlutuante();
  if(view !== 'configuracoes') paEncerrarTudo();      // Print Agent: encerra modal do código, intervalo e busca em andamento
  $('aviso-sem-acesso').classList.add('hidden');
  document.querySelectorAll('.nav-item.enabled').forEach(i => i.classList.toggle('active', i.dataset.view === view));
  Object.keys(CARREGADORES_VIEW).forEach(v => $('view-' + v).classList.toggle('hidden', v !== view));
  CARREGADORES_VIEW[view](filaNfe55);
  fecharMenuMobile();
}

document.querySelectorAll('.nav-item.enabled').forEach(item => {
  item.addEventListener('click', () => abrirView(item.dataset.view));
});

/* [[bloco:gastronomia]] */
// ---------- Menu mobile (hambúrguer) ----------
function abrirMenuMobile(){
  document.querySelector('.sidebar').classList.add('aberta');
  $('sidebar-overlay').classList.remove('hidden');
}
function fecharMenuMobile(){
  document.querySelector('.sidebar').classList.remove('aberta');
  $('sidebar-overlay').classList.add('hidden');
}
$('btn-menu-mobile').addEventListener('click', abrirMenuMobile);
$('sidebar-overlay').addEventListener('click', fecharMenuMobile);

/* [[bloco:clientes-lista]] */

// ===================================================================================
// FISCAL › CORRIGIR PRODUTOS (Migration 038)
// Planilha de correção: lista SOMENTE produtos com pendência fiscal (a regra é calculada no banco,
// a cada abertura — não existe "flag" manual). Só mexe em NCM, CFOP, CST/CSOSN, origem e unidade.
// Toda leitura/gravação passa por 3 RPCs (listar / sugestoes / salvar); o banco valida de novo,
// isola por empresa, exige permissões Fiscal + Produtos para salvar e grava histórico.
// Não toca em preço, estoque, GTIN, código interno, emissão fiscal, Dados Jah nem importação de XML.
// ===================================================================================
const FCP_CAMPOS = ['ncm', 'cfop', 'cst_csosn', 'origem', 'unidade'];
const FCP_ROTULO = { ncm: 'NCM', cfop: 'CFOP', cst_csosn: 'CST/CSOSN', origem: 'Origem', unidade: 'Unidade' };
const FCP_CSOSN = ['101','102','103','201','202','203','300','400','500','900'];
const FCP_CST = ['00','10','20','30','40','41','50','51','60','70','90'];
const FCP = {
  aba: 'nfce', empresa: null, regime: null, bloqueado: false,
  limite: 100, offset: 0, busca: '', totalPend: null, filtrado: 0, itens: [],
  edits: new Map(),        // id -> { id, codigo, nome, estoque, sensivel, orig:{campo:valor}, novo:{campo:valor} }
  erros: new Map(),        // id -> [{campo, mensagem}]
  avisos: [],              // [{nome, codigo, mensagem}]
  seq: 0, salvando: false, carregando: false,
  sug: new Map(),          // "campo|busca" -> opções
  lista: { input: null, opcoes: [], idx: -1, seq: 0 },
};

function fcpPodeSalvar(){ return podeAcessar('fiscal') && podeAcessar('produtos'); }

function fcpNorm(campo, v){
  v = String(v == null ? '' : v).trim();
  if(campo === 'ncm' || campo === 'cfop' || campo === 'cst_csosn') return v.replace(/[^0-9]/g, '');
  if(campo === 'origem') return /^[0-8]/.test(v) ? v.charAt(0) : v;
  return v.toUpperCase();                                   // unidade
}

// Só FORMATO/domínio do código (o banco confere de novo). Se a classificação tributária está correta
// para aquele produto é decisão do contador — por isso "valor já usado" nunca é tratado como correto.
function fcpCampoOk(campo, v){
  v = String(v == null ? '' : v).trim();
  if(campo === 'ncm'){ const c = v.substr(0, 2); return /^[0-9]{8}$/.test(v) && v !== '00000000' && c >= '01' && c <= '97' && c !== '77'; }
  if(campo === 'cfop') return /^5[1-9][0-9]{2}$/.test(v);
  if(campo === 'cst_csosn') return (FCP.regime === 'csosn' ? FCP_CSOSN : FCP.regime === 'cst' ? FCP_CST : FCP.regime === 'qualquer' ? FCP_CSOSN.concat(FCP_CST) : []).includes(v);
  if(campo === 'origem') return /^[0-8]$/.test(v);
  return /^\S{1,6}$/.test(v);                               // unidade
}
function fcpMsgCampo(campo, v){
  if(String(v || '').trim() === '') return 'Preencha este campo.';
  if(campo === 'ncm') return 'NCM deve ter 8 dígitos válidos.';
  if(campo === 'cfop') return 'Use um CFOP de venda 5.xxx (4 dígitos).';
  if(campo === 'cst_csosn') return FCP.regime === 'csosn' ? 'Use um CSOSN de 3 dígitos (ex.: 102, 500).' : FCP.regime === 'qualquer' ? 'Use um CSOSN (3 dígitos, ex.: 102, 500) ou um CST (2 dígitos, ex.: 00, 60).' : 'Use um CST de 2 dígitos (ex.: 00, 60).';
  if(campo === 'origem') return 'Origem é um dígito de 0 a 8.';
  return 'Informe a unidade (até 6 caracteres, sem espaços).';
}

function fcpValor(it, campo){
  const e = FCP.edits.get(it.id);
  if(e && Object.prototype.hasOwnProperty.call(e.novo, campo)) return e.novo[campo];
  return String(it[campo] == null ? '' : it[campo]).trim();
}
function fcpErroCampo(id, campo){
  const l = FCP.erros.get(id);
  if(!l) return null;
  const x = l.find(z => z.campo === campo || (campo === 'unidade' && z.campo === 'unidade_comercial') || (campo === 'origem' && z.campo === 'origem_mercadoria'));
  return x ? x.mensagem : null;
}

// ---------- abas ----------
function fcpTrocarAba(aba, filaNfe55 = null){
  if(aba === 'docs'){ abrirView('lancamentos'); return; }
  FCP.aba = aba;
  $('fiscal-aba-nfce').classList.toggle('hidden', aba !== 'nfce');
  $('fiscal-aba-btn-nfce').classList.toggle('active', aba === 'nfce');
  $('fiscal-aba-btn-nfce').setAttribute('aria-selected', String(aba === 'nfce'));
  $('fiscal-aba-docs').classList.toggle('hidden', aba !== 'docs');
  $('fiscal-aba-corrigir').classList.toggle('hidden', aba !== 'corrigir');
  $('fiscal-aba-contingencia').classList.toggle('hidden', aba !== 'contingencia');
  $('fiscal-aba-xml-contador').classList.toggle('hidden', aba !== 'xml-contador');
  $('fiscal-aba-nfe55').classList.toggle('hidden', aba !== 'nfe55');
  $('fiscal-aba-btn-docs').classList.toggle('active', aba === 'docs');
  $('fiscal-aba-btn-corrigir').classList.toggle('active', aba === 'corrigir');
  $('fiscal-aba-btn-contingencia').classList.toggle('active', aba === 'contingencia');
  $('fiscal-aba-btn-xml-contador').classList.toggle('active', aba === 'xml-contador');
  $('fiscal-aba-btn-nfe55').classList.toggle('active', aba === 'nfe55');
  $('fiscal-aba-btn-nfe55').setAttribute('aria-selected', String(aba === 'nfe55'));
  if(aba === 'corrigir') fcpAbrir();
  if(aba === 'contingencia') ctgAbrirAba();
  if(aba === 'xml-contador') xmlcAbrir();
  if(aba === 'nfe55') nfe55Abrir(filaNfe55);
  else nfe55Painel?.limpar();
}
async function fcpAbrir(){
  let emp = null;
  try { emp = await obterEmpresaId(); } catch(_){ /* segue sem checar */ }
  if(emp && FCP.empresa && FCP.empresa !== emp){        // trocou de empresa/usuário: nada de edição pendente de outra empresa
    FCP.edits.clear(); FCP.erros.clear(); FCP.avisos = []; FCP.sug.clear(); FCP.offset = 0; FCP.busca = ''; $('fcp-busca').value = '';
  }
  FCP.empresa = emp || FCP.empresa;
  await fcpCarregar();
}

// ---------- carregar a página atual ----------
async function fcpCarregar(){
  const seq = ++FCP.seq;
  FCP.carregando = true;
  $('fcp-pag-info').textContent = 'Carregando...';
  const { data, error } = await supabase.rpc('fiscal_corrigir_produtos_listar',
    { p_busca: FCP.busca || null, p_limite: FCP.limite, p_offset: FCP.offset });
  if(seq !== FCP.seq) return;                               // resposta velha: ignora
  FCP.carregando = false;
  if(error){
    $('fcp-msg').innerHTML = `<div class="msg error">${escapeHtml(traduzErro(error.message))}</div>`;
    $('fcp-pag-info').textContent = '—';
    return;
  }
  $('fcp-msg').innerHTML = '';
  FCP.bloqueado = !!data.bloqueado;
  FCP.regime = data.regime || null;
  FCP.totalPend = data.total_pendentes;
  FCP.filtrado = data.total_filtrado || 0;
  FCP.itens = data.itens || [];

  if(FCP.bloqueado){
    const irCfg = podeAcessar('configuracoes') ? ' <a href="#" class="link-btn" id="fcp-ir-cfg">Abrir Configurações</a>' : '';
    $('fcp-bloqueio').innerHTML = `<div class="msg error">${escapeHtml(data.mensagem || 'Corrigir Produtos indisponível para esta empresa.')}${irCfg}</div>`;
    $('fcp-corpo').classList.add('hidden');
    const a = $('fcp-ir-cfg'); if(a) a.addEventListener('click', ev => { ev.preventDefault(); abrirView('configuracoes'); });
    fcpAtualizarCabecalho();
    return;
  }
  // Migration 040: empresa sem regime tributário utilizável não é mais bloqueada; vale CSOSN ou CST, com aviso.
  let avisoRegime = '';
  if(FCP.regime === 'qualquer'){
    const irCfg2 = podeAcessar('configuracoes') ? ' <a href="#" class="link-btn" id="fcp-ir-cfg2">Abrir Configurações</a>' : '';
    avisoRegime = `<div class="msg fcp-aviso">O regime tributário desta empresa não está definido em Fiscal › Configurações. Por isso a ferramenta aceita qualquer CSOSN (3 dígitos) ou CST (2 dígitos) válido. Confirme o código correto com o contador antes de salvar.${irCfg2}</div>`;
  }
  $('fcp-bloqueio').innerHTML = avisoRegime + (fcpPodeSalvar() ? '' :
    '<div class="msg error">Você pode consultar as pendências, mas para salvar correções precisa das permissões Fiscal e Produtos.</div>');
  const a2 = $('fcp-ir-cfg2'); if(a2) a2.addEventListener('click', ev => { ev.preventDefault(); abrirView('configuracoes'); });
  $('fcp-corpo').classList.remove('hidden');

  // página vazia depois de salvar na última página: volta para a última página que existe
  if(FCP.itens.length === 0 && FCP.offset > 0 && FCP.filtrado > 0){
    FCP.offset = Math.floor((FCP.filtrado - 1) / FCP.limite) * FCP.limite;
    return fcpCarregar();
  }
  $('fcp-th-cst').textContent = FCP.regime === 'cst' ? 'CST' : FCP.regime === 'qualquer' ? 'CST/CSOSN' : 'CSOSN';
  fcpRenderLinhas();
  fcpAtualizarCabecalho();
}

// ---------- desenho ----------
function fcpCelula(it, campo, cls){
  const v = fcpValor(it, campo);
  const e = FCP.edits.get(it.id);
  const alterado = !!(e && Object.prototype.hasOwnProperty.call(e.novo, campo));
  const erroMsg = fcpErroCampo(it.id, campo);
  const invalido = !fcpCampoOk(campo, v);
  const readonly = fcpPodeSalvar() ? '' : ' readonly';
  const sens = campo === 'unidade' && it.unidade_sensivel;
  return `<td class="${invalido ? 'fcp-cel-pend' : (alterado ? 'fcp-cel-alt' : '')}">`
    + `<input class="fcp-in ${cls}${erroMsg ? ' fcp-erro' : ''}${sens ? ' fcp-sens' : ''}" data-id="${escapeHtml(it.id)}" data-campo="${campo}"`
    + ` value="${escapeHtml(v)}" autocomplete="off" spellcheck="false" maxlength="12"${readonly}`
    + ` title="${escapeHtml(erroMsg || (sens ? 'Produto em pacote, venda a granel ou receita do Bar: trocar a unidade exige confirmação.' : ''))}"></td>`;
}
function fcpSituacao(it){
  const erros = FCP.erros.get(it.id);
  if(erros && erros.length) return `<span class="fcp-sit fcp-sit-erro" title="${escapeHtml(erros.map(x => x.mensagem).join(' | '))}">${escapeHtml(erros[0].mensagem)}</span>`;
  if(FCP.edits.has(it.id)) return '<span class="fcp-sit fcp-sit-alt">Alterado — não salvo</span>';
  const falta = (it.pendencias || []).map(c => FCP_ROTULO[c] || c);
  return `<span class="fcp-sit fcp-sit-pend">Falta: ${escapeHtml(falta.join(', ') || '—')}</span>`;
}
function fcpLinhaHtml(it){
  return `<tr data-id="${escapeHtml(it.id)}">`
    + `<td class="fcp-ro fcp-cod">${escapeHtml(it.codigo || '')}</td>`
    + `<td class="fcp-ro fcp-nome" title="${escapeHtml(it.nome || '')}">${escapeHtml(it.nome || '')}</td>`
    + fcpCelula(it, 'ncm', '') + fcpCelula(it, 'cfop', '') + fcpCelula(it, 'cst_csosn', '')
    + fcpCelula(it, 'origem', '') + fcpCelula(it, 'unidade', '')
    + `<td class="fcp-ro">${fcpSituacao(it)}</td></tr>`;
}
function fcpRenderLinhas(){
  const body = $('fcp-body');
  fcpFecharLista();
  body.innerHTML = FCP.itens.map(fcpLinhaHtml).join('');
  const vazio = $('fcp-vazio');
  if(FCP.itens.length === 0){
    vazio.textContent = FCP.busca ? 'Nenhum produto pendente encontrado para esta busca.' : 'Nenhum produto com pendência fiscal. Tudo em dia.';
    vazio.classList.remove('hidden');
  } else vazio.classList.add('hidden');
}
function fcpAtualizarLinha(id){
  const tr = $('fcp-body').querySelector(`tr[data-id="${CSS.escape(id)}"]`);
  const it = FCP.itens.find(x => x.id === id);
  if(!tr || !it) return;
  const foco = document.activeElement && document.activeElement.dataset ? document.activeElement : null;
  tr.querySelectorAll('input.fcp-in').forEach(inp => {
    const campo = inp.dataset.campo, v = fcpValor(it, campo);
    const e = FCP.edits.get(id), alterado = !!(e && Object.prototype.hasOwnProperty.call(e.novo, campo));
    const erroMsg = fcpErroCampo(id, campo);
    inp.parentElement.className = !fcpCampoOk(campo, v) ? 'fcp-cel-pend' : (alterado ? 'fcp-cel-alt' : '');
    inp.classList.toggle('fcp-erro', !!erroMsg);
    if(erroMsg) inp.title = erroMsg;
    if(inp !== foco) inp.value = v;
  });
  tr.lastElementChild.innerHTML = fcpSituacao(it);
}
function fcpAtualizarCabecalho(){
  const n = FCP.edits.size;
  const pend = FCP.totalPend;
  $('fcp-pill-pend').textContent = FCP.bloqueado ? 'Indisponível' : (pend == null ? '—' : (pend === 1 ? '1 produto com pendência' : pend.toLocaleString('pt-BR') + ' produtos com pendência'));
  const alt = $('fcp-pill-alt');
  alt.classList.toggle('hidden', n === 0);
  alt.textContent = n === 1 ? '1 alteração não salva' : n + ' alterações não salvas';
  const badge = $('fcp-tab-badge');
  if(pend) { badge.textContent = pend > 999 ? '999+' : pend; badge.classList.remove('hidden'); } else badge.classList.add('hidden');
  $('fcp-rod-alt').textContent = n === 0 ? 'Nenhum produto alterado' : (n === 1 ? '1 produto alterado' : n + ' produtos alterados');
  const total = FCP.filtrado, ini = total === 0 ? 0 : FCP.offset + 1, fim = Math.min(FCP.offset + FCP.limite, total);
  $('fcp-pag-info').textContent = total === 0 ? '0 produtos' : `${ini}–${fim} de ${total.toLocaleString('pt-BR')}`;
  $('fcp-ant').disabled = FCP.offset <= 0 || FCP.carregando;
  $('fcp-prox').disabled = FCP.offset + FCP.limite >= total || FCP.carregando;
  $('fcp-salvar').disabled = n === 0 || FCP.salvando || !fcpPodeSalvar();
  $('fcp-descartar').disabled = n === 0 || FCP.salvando;
  $('fcp-salvar').textContent = FCP.salvando ? 'Salvando...' : 'Salvar alterações';
  $('fcp-avisos').innerHTML = FCP.avisos.length
    ? `<div class="fcp-avisos"><strong>Confira com o contador (não impede o salvamento):</strong><ul>${FCP.avisos.slice(0, 30).map(a => `<li>${escapeHtml(a.nome)}${a.codigo ? ' (' + escapeHtml(a.codigo) + ')' : ''}: ${escapeHtml(a.mensagem)}</li>`).join('')}</ul>`
      + `<a href="#" class="link-btn" id="fcp-fechar-avisos">Fechar avisos</a></div>` : '';
  const fa = $('fcp-fechar-avisos'); if(fa) fa.addEventListener('click', ev => { ev.preventDefault(); FCP.avisos = []; fcpAtualizarCabecalho(); });
}

// ---------- registrar uma edição ----------
function fcpAplicar(inp, mostrar){
  const id = inp.dataset.id, campo = inp.dataset.campo;
  const it = FCP.itens.find(x => x.id === id);
  if(!it) return;
  const v = fcpNorm(campo, inp.value);
  if(mostrar) inp.value = v;                                // confirmou (Enter/setas/Tab): mostra o valor já normalizado
  const orig = String(it[campo] == null ? '' : it[campo]).trim();
  let e = FCP.edits.get(id);
  if(v === orig){
    if(e){ delete e.novo[campo]; if(!Object.keys(e.novo).length) FCP.edits.delete(id); }
  } else {
    if(!e){
      e = { id, codigo: it.codigo, nome: it.nome, estoque: it.estoque, sensivel: !!it.unidade_sensivel,
            orig: { ncm: it.ncm, cfop: it.cfop, cst_csosn: it.cst_csosn, origem: it.origem, unidade: it.unidade }, novo: {} };
      FCP.edits.set(id, e);
    }
    e.novo[campo] = v;
  }
  const l = FCP.erros.get(id);                              // editou de novo: o erro antigo deste campo deixa de valer
  if(l){ const r = l.filter(x => x.campo !== campo); if(r.length) FCP.erros.set(id, r); else FCP.erros.delete(id); }
  fcpAtualizarLinha(id);
  fcpAtualizarCabecalho();
}

// ---------- sugestões (lista suspensa) ----------
const FCP_FALLBACK = {
  origem: [['0','0 - Nacional'],['1','1 - Estrangeira, importação direta'],['2','2 - Estrangeira, mercado interno']],
};
async function fcpBuscarSugestoes(campo, busca){
  const chave = campo + '|' + busca;
  if(FCP.sug.has(chave)) return FCP.sug.get(chave);
  const { data, error } = await supabase.rpc('fiscal_corrigir_produtos_sugestoes', { p_campo: campo, p_busca: busca || null, p_limite: 30 });
  if(error || !data) return [];
  const itens = data.itens || [];
  FCP.sug.set(chave, itens);
  return itens;
}
function fcpFecharLista(){
  const el = $('fcp-lista');
  if(el) el.remove();
  FCP.lista.input = null; FCP.lista.opcoes = []; FCP.lista.idx = -1;
}
function fcpDesenharLista(){
  const inp = FCP.lista.input;
  if(!inp) return;
  let el = $('fcp-lista');
  if(!el){ el = document.createElement('div'); el.id = 'fcp-lista'; el.className = 'fcp-lista'; document.body.appendChild(el); }
  const r = inp.getBoundingClientRect();
  el.style.left = Math.max(8, Math.min(r.left, window.innerWidth - 300)) + 'px';
  const abaixo = window.innerHeight - r.bottom > 220;
  el.style.top = abaixo ? (r.bottom + 2) + 'px' : 'auto';
  el.style.bottom = abaixo ? 'auto' : (window.innerHeight - r.top + 2) + 'px';
  el.innerHTML = (FCP.lista.opcoes.length ? FCP.lista.opcoes.map((o, i) =>
      `<div class="fcp-opc${i === FCP.lista.idx ? ' ativa' : ''}" data-i="${i}"><span>${escapeHtml(o.descricao || o.valor)}</span>`
      + `<small>${o.fonte === 'usado_em_produtos' ? 'usado em ' + o.qtd + (o.qtd === 1 ? ' produto' : ' produtos') : 'padrão'}</small></div>`).join('')
    : '<div class="fcp-opc" style="cursor:default;color:var(--ink-soft)">Nenhuma sugestão. Digite o valor.</div>')
    + '<div class="fcp-lista-nota">“Usado” só mostra que outro produto seu já tem esse código — não garante que está certo para este produto. Na dúvida, confirme com o contador.</div>';
  const ativa = el.querySelector('.fcp-opc.ativa'); if(ativa) ativa.scrollIntoView({ block: 'nearest' });
}
async function fcpAbrirLista(inp){
  if(inp.readOnly) return;
  const campo = inp.dataset.campo;
  const mySeq = ++FCP.lista.seq;
  FCP.lista.input = inp; FCP.lista.idx = -1;
  const consulta = fcpNorm(campo, inp.value);
  const base = await fcpBuscarSugestoes(campo, '');
  if(mySeq !== FCP.lista.seq || FCP.lista.input !== inp) return;
  const q = consulta.toLowerCase();
  FCP.lista.opcoes = q ? base.filter(o => String(o.valor).toLowerCase().includes(q) || String(o.descricao || '').toLowerCase().includes(q)) : base;
  fcpDesenharLista();
  if(q){                                                    // lista local pode estar incompleta: consulta o banco com o que foi digitado
    const rem = await fcpBuscarSugestoes(campo, consulta);
    if(mySeq !== FCP.lista.seq || FCP.lista.input !== inp) return;
    FCP.lista.opcoes = rem; FCP.lista.idx = -1;
    fcpDesenharLista();
  }
}
const fcpAbrirListaDeb = debounce(inp => { if(document.activeElement === inp) fcpAbrirLista(inp); }, 180);
function fcpEscolher(i){
  const o = FCP.lista.opcoes[i], inp = FCP.lista.input;
  if(!o || !inp) return false;
  inp.value = o.valor;
  fcpFecharLista();
  fcpAplicar(inp);
  return true;
}

// ---------- teclado / navegação ----------
function fcpMover(inp, dRow){
  const tr = inp.closest('tr'), alvo = dRow > 0 ? tr.nextElementSibling : tr.previousElementSibling;
  if(!alvo) return false;
  const n = alvo.querySelector(`input[data-campo="${inp.dataset.campo}"]`);
  if(n){ n.focus(); n.select(); return true; }
  return false;
}
function fcpTecla(ev){
  const inp = ev.target;
  if(!(inp instanceof HTMLInputElement) || !inp.classList.contains('fcp-in')) return;
  const aberta = !!$('fcp-lista') && FCP.lista.input === inp;
  if(ev.key === 'ArrowDown' || ev.key === 'ArrowUp'){
    ev.preventDefault();
    const d = ev.key === 'ArrowDown' ? 1 : -1;
    if(aberta && FCP.lista.opcoes.length){
      FCP.lista.idx = Math.max(0, Math.min(FCP.lista.opcoes.length - 1, FCP.lista.idx + d));
      fcpDesenharLista();
    } else { fcpAplicar(inp, true); fcpMover(inp, d); }
  } else if(ev.key === 'Enter'){
    ev.preventDefault();
    if(aberta && FCP.lista.idx >= 0) fcpEscolher(FCP.lista.idx); else { fcpAplicar(inp, true); fcpFecharLista(); }
    fcpMover(inp, 1);
  } else if(ev.key === 'Escape'){
    if(aberta){ ev.preventDefault(); fcpFecharLista(); }
  } else if((ev.ctrlKey || ev.metaKey) && (ev.key === 'd' || ev.key === 'D')){   // repete o valor da linha de cima
    ev.preventDefault();
    const acima = inp.closest('tr').previousElementSibling;
    const o = acima && acima.querySelector(`input[data-campo="${inp.dataset.campo}"]`);
    if(o && !inp.readOnly){ inp.value = o.value; fcpAplicar(inp); fcpFecharLista(); }
  }
}

// ---------- salvar ----------
function fcpMontarLote(){
  const envio = [], invalidos = [];
  FCP.edits.forEach(e => {
    const campos = Object.keys(e.novo);
    const ruins = campos.filter(c => !fcpCampoOk(c, e.novo[c]));
    if(ruins.length){
      FCP.erros.set(e.id, ruins.map(c => ({ campo: c, mensagem: fcpMsgCampo(c, e.novo[c]) })));
      invalidos.push(e.id);
      return;
    }
    const antes = {};
    campos.forEach(c => { antes[c] = (e.orig[c] == null || String(e.orig[c]).trim() === '') ? null : String(e.orig[c]).trim(); });
    const item = { id: e.id, antes, novo: Object.assign({}, e.novo) };
    if(e.novo.unidade !== undefined && (e.sensivel || antes.unidade !== null)) item._confirmar = true;   // marca local, vira confirmar_unidade depois da confirmação
    envio.push(item);
  });
  return { envio, invalidos };
}
function fcpConfirmarUnidades(itens){
  return new Promise(resolve => {
    const lista = $('fcp-conf-lista');
    lista.innerHTML = itens.map(i => {
      const e = FCP.edits.get(i.id);
      return `<li><strong>${escapeHtml(e.nome)}</strong> ${e.codigo ? '(' + escapeHtml(e.codigo) + ')' : ''}<br>`
        + `Unidade: <b>${escapeHtml(i.antes.unidade || 'vazia')}</b> → <b>${escapeHtml(i.novo.unidade)}</b> · Estoque atual: ${escapeHtml(String(e.estoque == null ? '—' : e.estoque))}`
        + `${e.sensivel ? '<br><span style="color:var(--danger)">Participa de pacote, venda a granel ou receita do Bar.</span>' : ''}</li>`;
    }).join('');
    const m = $('modal-fcp-unidade');
    const fim = ok => { m.classList.add('hidden'); $('btn-fcp-conf-ok').onclick = null; $('btn-fcp-conf-voltar').onclick = null; resolve(ok); };
    $('btn-fcp-conf-ok').onclick = () => fim(true);
    $('btn-fcp-conf-voltar').onclick = () => fim(false);
    m.classList.remove('hidden');
  });
}
async function fcpSalvar(){
  if(FCP.salvando || !fcpPodeSalvar() || FCP.edits.size === 0) return;
  if(document.activeElement && document.activeElement.classList && document.activeElement.classList.contains('fcp-in')) fcpAplicar(document.activeElement);
  fcpFecharLista();
  const { envio, invalidos } = fcpMontarLote();
  if(invalidos.length){
    invalidos.forEach(id => fcpAtualizarLinha(id));
    $('fcp-msg').innerHTML = `<div class="msg error">${invalidos.length === 1 ? '1 produto tem' : invalidos.length + ' produtos têm'} valores inválidos e não foi enviado. Corrija os campos em vermelho.</div>`;
  }
  if(!envio.length){ fcpAtualizarCabecalho(); return; }
  const precisaConf = envio.filter(i => i._confirmar);
  if(precisaConf.length && !(await fcpConfirmarUnidades(precisaConf))) return;

  FCP.salvando = true; fcpAtualizarCabecalho();
  let salvos = 0, completos = 0, comErro = 0, falhaGeral = null;
  const avisos = [];
  try {
    for(let i = 0; i < envio.length; i += 200){
      const fatia = envio.slice(i, i + 200).map(it => {
        const o = { id: it.id, antes: it.antes, novo: it.novo };
        if(it._confirmar) o.confirmar_unidade = true;
        return o;
      });
      const { data, error } = await supabase.rpc('fiscal_corrigir_produtos_salvar', { p_alteracoes: fatia });
      if(error){ falhaGeral = traduzErro(error.message); break; }
      (data.resultados || []).forEach(r => {
        const e = FCP.edits.get(r.id);
        if(r.ok){
          salvos++; if(r.completo) completos++;
          FCP.edits.delete(r.id); FCP.erros.delete(r.id);
          (r.avisos || []).forEach(a => avisos.push({ nome: e ? e.nome : '', codigo: e ? e.codigo : '', mensagem: a.mensagem }));
        } else {
          comErro++;
          const erros = r.erros || [];
          if(erros.some(x => /alterado por outra pessoa/i.test(x.mensagem))){
            FCP.edits.delete(r.id);                         // valores da tela ficaram velhos: descarta e recarrega o produto
            FCP.erros.set(r.id, [{ campo: 'produto', mensagem: 'Alterado por outra pessoa. Valores atualizados — confira e corrija de novo.' }]);
          } else FCP.erros.set(r.id, erros);
        }
      });
    }
  } catch(err){
    falhaGeral = (err && err.message) ? err.message : 'Falha de conexão ao salvar.';
  }
  FCP.salvando = false;
  if(avisos.length) FCP.avisos = avisos.concat(FCP.avisos).slice(0, 50);
  let txt = '';
  if(salvos) txt += `${salvos} ${salvos === 1 ? 'produto salvo' : 'produtos salvos'}` + (completos ? ` (${completos} ${completos === 1 ? 'ficou completo' : 'ficaram completos'})` : '') + '. ';
  if(comErro) txt += `${comErro} ${comErro === 1 ? 'produto com erro' : 'produtos com erro'} — veja a coluna Situação. `;
  if(falhaGeral) txt += `Não foi possível concluir: ${falhaGeral} As alterações não salvas continuam na planilha.`;
  $('fcp-msg').innerHTML = txt ? `<div class="msg ${(comErro || falhaGeral) ? 'error' : 'success'}">${escapeHtml(txt.trim())}</div>` : '';
  FCP.sug.clear();                                          // "usado em N produtos" mudou
  await fcpCarregar();                                      // quem ficou completo some da lista; quem ainda tem pendência continua
}

// ---------- eventos ----------
$('fiscal-aba-btn-nfce').addEventListener('click', () => fcpTrocarAba('nfce'));
$('fiscal-aba-btn-docs').addEventListener('click', () => fcpTrocarAba('docs'));
$('fiscal-aba-btn-corrigir').addEventListener('click', () => fcpTrocarAba('corrigir'));
$('fcp-busca').addEventListener('input', debounce(() => { FCP.busca = $('fcp-busca').value.trim(); FCP.offset = 0; fcpCarregar(); }, 350));
$('fcp-ant').addEventListener('click', () => { FCP.offset = Math.max(0, FCP.offset - FCP.limite); fcpCarregar(); });
$('fcp-prox').addEventListener('click', () => { FCP.offset += FCP.limite; fcpCarregar(); });
$('fcp-salvar').addEventListener('click', fcpSalvar);
let fcpDescarteTimer = null;
$('fcp-descartar').addEventListener('click', () => {
  const b = $('fcp-descartar');
  if(b.dataset.armado !== '1'){
    b.dataset.armado = '1'; b.textContent = 'Confirmar descarte?';
    fcpDescarteTimer = setTimeout(() => { b.dataset.armado = ''; b.textContent = 'Descartar alterações'; }, 4000);
    return;
  }
  clearTimeout(fcpDescarteTimer); b.dataset.armado = ''; b.textContent = 'Descartar alterações';
  FCP.edits.clear(); FCP.erros.clear();
  $('fcp-msg').innerHTML = '';
  fcpRenderLinhas(); fcpAtualizarCabecalho();
});
const fcpBody = $('fcp-body');
fcpBody.addEventListener('input', ev => {
  const inp = ev.target;
  if(!(inp instanceof HTMLInputElement) || !inp.classList.contains('fcp-in')) return;
  fcpAplicar(inp);
  fcpAbrirListaDeb(inp);
});
fcpBody.addEventListener('focusin', ev => {
  const inp = ev.target;
  if(inp instanceof HTMLInputElement && inp.classList.contains('fcp-in')){ inp.select(); fcpAbrirLista(inp); }
});
fcpBody.addEventListener('focusout', ev => {
  const inp = ev.target;
  if(!(inp instanceof HTMLInputElement) || !inp.classList.contains('fcp-in')) return;
  fcpAplicar(inp);
  const it = FCP.itens.find(x => x.id === inp.dataset.id);
  if(it) inp.value = fcpValor(it, inp.dataset.campo);       // mostra o valor já normalizado (ex.: 2202.10.00 → 22021000)
  setTimeout(() => { if(!document.activeElement || document.activeElement.id !== 'fcp-lista') { if(FCP.lista.input === inp) fcpFecharLista(); } }, 0);
});
fcpBody.addEventListener('keydown', fcpTecla);
document.addEventListener('mousedown', ev => {
  const op = ev.target.closest && ev.target.closest('.fcp-opc[data-i]');
  if(op){ ev.preventDefault(); fcpEscolher(Number(op.dataset.i)); }
  else if($('fcp-lista') && !(ev.target.closest && ev.target.closest('.fcp-lista'))) { if(!(ev.target instanceof HTMLInputElement)) fcpFecharLista(); }
});
$('fcp-scroll').addEventListener('scroll', fcpFecharLista);
window.addEventListener('resize', fcpFecharLista);
window.addEventListener('beforeunload', ev => { if(FCP.edits.size > 0){ ev.preventDefault(); ev.returnValue = ''; } });

function escapeHtml(str){
  if(str === null || str === undefined) return '';
  return String(str).replace(/[&<>"']/g, m => ({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[m]));
}

/* [[bloco:clientes-resto]] */

/* [[bloco:produtos]] */

// Filtro de situação do produto (Migration 046). Sem a coluna no banco, não filtra (comportamento anterior).
function aplicarFiltroSituacao(q, valor){
  if(!recursos.produtoAtivo) return q;
  if(valor === 'ativos') return q.eq('ativo', true);
  if(valor === 'inativos') return q.eq('ativo', false);
  return q;
}
function podeGerenciarSituacaoProduto(){ return recursos.produtoAtivo && podeAcessar('produtos'); }

function formatarReais(valor){
  if(valor === null || valor === undefined || valor === '') return '—';
  return Number(valor).toLocaleString('pt-BR', { style: 'currency', currency: 'BRL' });
}



// ---------- Estoque ----------
// Estoque baixo = quantidade <= estoque mínimo do produto (definido em Produtos/Estoque).
// Produto sem estoque mínimo só é sinalizado quando está zerado.
// Enquanto a coluna estoque_minimo não existir no banco, vale o alerta antigo (5 unidades).
const LIMITE_ESTOQUE_BAIXO_LEGADO = 5;
/* [[bloco:estoque]] */

function situacaoEstoque(p){
  const qtd = Number(p.quantidade_estoque ?? 0);
  if(!recursos.estoqueMinimo){
    if(qtd <= 0) return 'zerado';
    return qtd <= LIMITE_ESTOQUE_BAIXO_LEGADO ? 'baixo' : 'ok';
  }
  const minimo = Number(p.estoque_minimo ?? 0);
  if(qtd <= 0) return 'zerado';
  if(minimo > 0 && qtd <= minimo) return 'baixo';
  return 'ok';
}



/* [[bloco:produtos-inativar]] */

/* [[bloco:estoque-modal]] */

/* [[bloco:pdv]] */
let pdvCarrinho = []; // { produto_id, nome, codigo, gtin, preco_unitario, quantidade, estoque_disponivel }

const pdvCache = new Map();   // leituras recentes: evita nova consulta ao bipar o mesmo produto em sequência


// ---------- Modal pós-venda: emitir nota fiscal? ----------
let vendaConcluidaAtualId = null;
let vendaEmissaoEmAndamento = false;                 // trava contra duplo clique / dupla emissão
let pedidoImpressao = { vendaId: null, enviados: 0, ocupado: false };

// Consulta nova a cada fechamento: não compartilha preferência entre empresas ou sessões.
async function fiscalEmissaoCaixaPermitida(){
  const empresaId = await obterEmpresaId();
  const { data, error } = await supabase.rpc('fiscal_emissao_caixa_obter');
  if(error) throw error;
  if(!data || data.empresa_id !== empresaId || typeof data.emite_nota_fiscal !== 'boolean' || await obterEmpresaId() !== empresaId){
    throw new Error('Não foi possível confirmar a configuração fiscal da empresa.');
  }
  return data.emite_nota_fiscal;
}

// A pergunta é comum aos quatro módulos e não depende de recarregar mesas/listagens.
let cupomPosVenda;
function perguntarCupomVenda(opcoes){
 cupomPosVenda ||= criarPerguntaCupom({
  escopo:()=>[acesso.userId,empresaCache.empresaId],permitido:fiscalEmissaoCaixaPermitida,
  preparar:async vendaId=>{const {data,error}=await supabase.rpc('fiscal_emitir_nota',{p_venda_id:vendaId});if(error)throw error;return data;},
  selecionar:nfceDocParaEmitir,emitir:chamarEmissaoRealNFCe,mensagem:mensagemResultadoFiscal,
  imprimir:async id=>{const {data,error}=await supabase.from('documentos_fiscais').select(NFCE_COLUNAS_IMPRESSAO).eq('id',id).maybeSingle();if(error)throw error;if(!data||data.status!=='autorizada')throw Error('NFC-e ainda não autorizada. Consulte a tela Fiscal.');if(!nfceImprimirDocumento(data).ok)throw Error('Não foi possível abrir a impressão. Use Imprimir cupom fiscal ou consulte a tela Fiscal.');},
  contingencia:async(venda,feedback,suspender)=>{if(await ctgContingenciaAtiva()){await suspender(()=>ctgFluxoEmitir(venda,feedback));return true;}return false;},
  falhaTecnica:ctgFalhaTecnicaDoResultado,tentarContingencia:ctgTentarContingenciaPorFalha
 });
 cupomPosVenda(opcoes);
}
async function abrirModalVendaConcluida(vendaId, numeroVenda){
 let enviados=0;
 perguntarCupomVenda({vendaId,numeroVenda,aoFechar:focarCampoPdv,imprimirComprovante:async()=>{const args={p_venda_id:vendaId};if(enviados)args.p_reimpressao=true;const {data,error}=await supabase.rpc('impressao_recibo_venda_enfileirar',args);if(error)throw error;enviados++;if(data?.impressora_configurada===false)throw Error('Pedido registrado na fila, mas sem impressora configurada para o Caixa. Confira Configurações > Impressoras.');}});
}
function perguntarCupomGastronomia(resultado){
 if(resultado?.estado!=='finalizado')return;
 perguntarCupomVenda({chave:'gastronomia:'+resultado.id,vendaId:resultado.venda_id,numeroVenda:resultado.numero_venda,
  resolverVenda:async()=>{const detalhe=await gsRPC('atendimento_detalhe',{id:resultado.id});const atendimento=detalhe.atendimentos?.[0];if(atendimento?.estado!=='finalizado')throw Error('O atendimento ainda não foi finalizado.');return atendimento.venda_id;}});
}

function pdvFecharModalVendaConcluida(){
  $('modal-venda-concluida').classList.add('hidden');
  vendaConcluidaAtualId = null;
  focarCampoPdv();
}

// "Imprimir pedido": enfileira o RECIBO NÃO FISCAL (o mesmo cupom de sempre, impresso pelo Florest Print Agent na
// impressora do Caixa). Não fecha o modal e não impede a emissão da NFC-e. A 1ª vez cria o recibo; as seguintes
// pedem uma nova via (p_reimpressao), porque a fila é idempotente por venda.
$('btn-venda-imprimir-pedido').addEventListener('click', async () => {
  const vendaId = vendaConcluidaAtualId;
  if(!vendaId || pedidoImpressao.ocupado) return;
  pedidoImpressao.ocupado = true;
  const btn = $('btn-venda-imprimir-pedido');
  btn.disabled = true;
  btn.textContent = 'Enviando...';
  let html;
  try {
    const args = { p_venda_id: vendaId };
    if(pedidoImpressao.enviados > 0) args.p_reimpressao = true;
    const { data, error } = await supabase.rpc('impressao_recibo_venda_enfileirar', args);
    if(error) throw error;
    pedidoImpressao.enviados++;
    html = data && data.impressora_configurada === false
      ? '<div class="msg error">Pedido registrado na fila, mas não há impressora configurada para o Caixa (Configurações → Impressoras).</div>'
      : '<div class="msg success">Pedido enviado para a impressora do Caixa.</div>';
  } catch(err){
    console.error('Falha ao enviar o pedido para impressão', err);
    html = '<div class="msg error">Não foi possível enviar o pedido para impressão. A venda continua registrada.</div>';
  }
  if(vendaConcluidaAtualId === vendaId){
    $('modal-venda-pedido-msg').innerHTML = html;
    btn.disabled = false;
    btn.textContent = pedidoImpressao.enviados > 0 ? 'Imprimir pedido novamente' : 'Imprimir pedido';
  }
  pedidoImpressao.ocupado = false;
});

// Depois de AUTORIZADA, o PDV continua pronto para a próxima venda: a mensagem fica no PDV e a tela Fiscal só abre
// se o operador quiser. estado: 'imprimindo' | 'impresso' | 'falha' (o botão serve só para reimprimir).
function pdvMostrarNfceAutorizada(documentoId, resultado, estado){
  const num = resultado && resultado.numero ? ' Número: ' + escapeHtml(String(resultado.numero)) + '.' : '';
  const link = (rot) => ` <button type="button" class="link-btn" id="btn-pdv-imprimir-nfce">${rot}</button>`;
  const texto = estado === 'imprimindo' ? ' Abrindo impressão...'
              : estado === 'impresso' ? ' Impressão enviada.' + link('Imprimir novamente')
              : ' Não foi possível abrir a impressão automaticamente.' + link('Imprimir NFC-e');
  pdvMensagem(`NFC-e autorizada com sucesso.${num}${texto}`, 'success');
  const b = $('btn-pdv-imprimir-nfce');
  if(b) b.addEventListener('click', async () => {
    if(await pdvImprimirNfce(documentoId) === 'falha') pdvMensagem('Não foi possível abrir a impressão desta NFC-e. Reimprima pela tela Fiscal.');
  });
}

// Mesmo documento e mesma impressão da tela Fiscal (nfceImprimirDocumento). SÓ imprime nota com status
// 'autorizada' lido do banco — nunca por suposição do navegador. Devolve 'ok' | 'indisponivel' | 'falha'.
async function pdvImprimirNfce(documentoId){
  const { data, error } = await supabase.from('documentos_fiscais').select(NFCE_COLUNAS_IMPRESSAO).eq('id', documentoId).maybeSingle();
  if(error || !data || data.status !== 'autorizada'){
    pdvMensagem('O documento desta NFC-e ainda não está disponível para impressão. Consulte pela tela Fiscal.');
    return 'indisponivel';
  }
  return nfceImprimirDocumento(data).ok ? 'ok' : 'falha';
}

$('btn-venda-emitir-nao').addEventListener('click', () => {
  if(vendaEmissaoEmAndamento) return;                // não fecha no meio de uma emissão
  pdvFecharModalVendaConcluida();
});

$('btn-venda-emitir-sim').addEventListener('click', async () => {
  if(!vendaConcluidaAtualId || vendaEmissaoEmAndamento) return;   // duplo clique = 1 só emissão
  vendaEmissaoEmAndamento = true;

  const btn = $('btn-venda-emitir-sim');
  const btnFim = $('btn-venda-emitir-nao');
  btn.disabled = true;
  btnFim.disabled = true;
  btn.textContent = 'Preparando...';
  $('modal-venda-concluida-msg').innerHTML = '';

  // Migration 041: com contingência ATIVA a emissão normal está suspensa; o fluxo vira "emitir em contingência" (pendente de autorização).
  if(await ctgContingenciaAtiva()){
    try { await ctgFluxoEmitir(vendaConcluidaAtualId, $('modal-venda-concluida-msg')); }
    finally { vendaEmissaoEmAndamento = false; btn.disabled = false; btn.textContent = 'Emitir NFC-e'; btnFim.disabled = false; }
    return;
  }
  let autorizadaId = null, resultadoAutorizado = null;
  try {
    const { data: docs, error } = await supabase.rpc('fiscal_emitir_nota', { p_venda_id: vendaConcluidaAtualId });
    if(error){
      $('modal-venda-concluida-msg').innerHTML = `<div class="msg error">Erro ao preparar emissão: ${error.message}</div>`;
      return;
    }
    const docNfce = nfceDocParaEmitir(docs);
    let resultado = null;
    if(docNfce){
      btn.textContent = 'Emitindo NFC-e...';
      $('modal-venda-concluida-msg').innerHTML = '<div class="msg success">Emitindo NFC-e...</div>';
      resultado = await chamarEmissaoRealNFCe(docNfce.id);
    }
    if(docNfce && resultado && resultado.status === 'autorizada'){
      autorizadaId = docNfce.id;
      resultadoAutorizado = resultado;
      $('modal-venda-concluida-msg').innerHTML = '<div class="msg success">NFC-e autorizada com sucesso.<br>Abrindo impressão...</div>';
    } else {
      // Rejeitada, erro, ainda em processamento ou venda sem item de NFC-e: NUNCA imprime; o motivo fica visível e o
      // operador escolhe (tentar de novo ou finalizar; a nota pode ser emitida depois pela tela Fiscal).
      $('modal-venda-concluida-msg').innerHTML = docNfce
        ? mensagemResultadoFiscal(resultado)
        : '<div class="msg error">Esta venda não tem item de mercadoria para gerar NFC-e.</div>';
      // Migration 042: falha TÉCNICA de comunicação => o servidor decide se pode seguir em contingência (nunca por rejeição).
      if(docNfce && ctgFalhaTecnicaDoResultado(resultado)) await ctgTentarContingenciaPorFalha(docNfce.id, vendaConcluidaAtualId, $('modal-venda-concluida-msg'));
    }
  } finally {
    if(!autorizadaId){
      vendaEmissaoEmAndamento = false;
      btn.disabled = false;
      btn.textContent = 'Emitir NFC-e';
      btnFim.disabled = false;
    }
  }

  // AUTORIZADA (status confirmado pelo backend): mostra a mensagem, fecha o modal, volta ao PDV pronto para a próxima
  // venda e abre a impressão do DANFE UMA vez (nenhum outro ouvinte imprime).
  if(autorizadaId){
    await new Promise(r => setTimeout(r, 700));
    pdvFecharModalVendaConcluida();
    vendaEmissaoEmAndamento = false;
    pdvMostrarNfceAutorizada(autorizadaId, resultadoAutorizado, 'imprimindo');
    const impressao = await pdvImprimirNfce(autorizadaId);
    if(impressao === 'ok') pdvMostrarNfceAutorizada(autorizadaId, resultadoAutorizado, 'impresso');
    else if(impressao === 'falha') pdvMostrarNfceAutorizada(autorizadaId, resultadoAutorizado, 'falha');
    setTimeout(focarCampoPdv, 400);
  }
});

function pdvMovelRotuloVenda(v){
  if(!v.pdv_movel_caixa_id) return 'PDV Principal';
  const c=v.pdv_movel_caixas;
  return 'PDV Móvel · Caixa '+(c?.numero ?? v.pdv_movel_caixa_id)+(c?.aberto_por_nome ? ' · '+c.aberto_por_nome : '');
}

/* [[bloco:financeiro]] */

/* [[bloco:caixa-comandas]] */

/* [[bloco:relatorios]] */

/* [[bloco:fiscal]] */

/* [[bloco:notas-entrada]] */

// Formata quantidade decimal sem arredondar (mantém até 4 casas, removendo zeros à direita desnecessários)
function formatarQuantidade(qtd){
  const n = Number(qtd) || 0;
  return n.toLocaleString('pt-BR', { minimumFractionDigits: 0, maximumFractionDigits: 4 });
}



// =====================================================================
// MÓDULO BAR — Mesas / Pedidos / Pagamento (Migration 018: simplificação operacional)
// Construído sobre as convenções já usadas no restante do arquivo:
// obterEmpresaId/buscarTodos/escapeHtml/formatarReais/mensagemBancoAcesso, modais/CSS existentes.
// TODA escrita passa por RPC (bar_*) — nenhuma tabela bar_* aceita INSERT/UPDATE direto do
// navegador (ver Migrations 016/017/018). Este módulo nunca lê/escreve em Produtos, PDV, Fiscal,
// Estoque, Financeiro, Fornecedores, Notas de Entrada, nem em nenhuma tabela do Módulo Pet.
//
// SIMPLIFICAÇÃO OPERACIONAL (Migration 018): o fluxo do operador virou
// MESA -> PEDIDO -> PAGAMENTO -> MESA LIBERADA AUTOMATICAMENTE, tudo dentro de um único modal por
// mesa (modal-bar-mesa). Não existem mais telas próprias de Caixa, Portaria nem Bar/Cozinha (KDS):
// os dados e as RPCs por trás continuam intactos no banco (bar_movimentos_pessoas,
// bar_configuracoes, as RPCs de relatório da Migration 017) — só a interface dedicada a eles foi
// removida daqui. Abrir uma mesa livre nunca mais pergunta quantidade de pessoas: a mesa abre
// sozinha (pessoas=0) no instante em que o primeiro pedido é lançado, através da nova RPC
// bar_pedido_lancar (Migration 018). Quando o saldo real da comanda chega a zero, o próprio banco
// libera a mesa automaticamente (bar_comanda_pagar_valor chama bar_mesa_fechar internamente) — não
// existe mais botão "Fechar mesa" manual.
let barPedidosApp;
/* [[bloco:bar]] */
// Ponte para blocos clássicos carregados depois deste módulo.
for (const [nome, ler, gravar] of [["$", () => $], ["supabase", () => supabase], ["buscarTodos", () => buscarTodos], ["escapeHtml", () => escapeHtml], ["somenteDigitos", () => somenteDigitos], ["termoSeguro", () => termoSeguro], ["debounce", () => debounce], ["renderPaginacao", () => renderPaginacao], ["obterEmpresaId", () => obterEmpresaId], ["recursos", () => recursos], ["podeAcessar", () => podeAcessar], ["formatarReais", () => formatarReais], ["formatarQuantidade", () => formatarQuantidade], ["situacaoEstoque", () => situacaoEstoque], ["aplicarFiltroSituacao", () => aplicarFiltroSituacao], ["podeGerenciarSituacaoProduto", () => podeGerenciarSituacaoProduto], ["abrirImportador", () => abrirImportador], ["chaveGtin", () => chaveGtin], ["variantesGtin", () => variantesGtin], ["mensagemBancoAcesso", () => mensagemBancoAcesso], ["pdvCache", () => pdvCache], ["pdvCarrinho", () => pdvCarrinho, v => { pdvCarrinho = v; }], ["loading", () => loading], ["valorFiltro", () => valorFiltro], ["primeiroModuloPermitido", () => primeiroModuloPermitido], ["abrirModalVendaConcluida", () => abrirModalVendaConcluida], ["acesso", () => acesso], ["modulosComerciais", () => modulosComerciais], ["MODULOS_ACESSO", () => MODULOS_ACESSO], ["MODULOS_COMERCIAIS", () => MODULOS_COMERCIAIS], ["PERMISSOES_ERP_DETALHE", () => PERMISSOES_ERP_DETALHE], ["PERMISSOES_BAR_DETALHE", () => PERMISSOES_BAR_DETALHE], ["PERMISSOES_GASTRONOMIA", () => PERMISSOES_GASTRONOMIA], ["PERMISSOES_ROTISSERIA", () => PERMISSOES_ROTISSERIA], ["PERMISSOES_EXPRESS", () => PERMISSOES_EXPRESS], ["senhaValida", () => senhaValida], ["MSG_SENHA", () => MSG_SENHA], ["gerarSenhaAleatoria", () => gerarSenhaAleatoria], ["mensagemErroFuncao", () => mensagemErroFuncao], ["CARREGADORES_VIEW", () => CARREGADORES_VIEW], ["florestDialog", () => florestDialog], ["florestMensagemEdge", () => florestMensagemEdge], ["pdvPermitirSemEstoque", () => pdvPermitirSemEstoque, v => { pdvPermitirSemEstoque = v; }], ["dataLocalISO", () => dataLocalISO], ["formatarDataBR", () => formatarDataBR], ["pdvMovelRotuloVenda", () => pdvMovelRotuloVenda], ["FCP", () => FCP], ["fcpTrocarAba", () => fcpTrocarAba], ["nfe55ConfiguracaoAbrir", () => nfe55ConfiguracaoAbrir], ["agruparDespesasTaxas", () => agruparDespesasTaxas], ["viewAtual", () => viewAtual], ["abrirView", () => abrirView], ["perguntarCupomGastronomia", () => perguntarCupomGastronomia], ["prepararTaxasRecebimentoMesa", () => prepararTaxasRecebimentoMesa], ["criarPedidosBar", () => criarPedidosBar], ["perguntarCupomVenda", () => perguntarCupomVenda], ["empresaCache", () => empresaCache], ["barPedidosApp", () => barPedidosApp, v => { barPedidosApp = v; }], ["florestCancelarComAutorizacao", () => florestCancelarComAutorizacao]]) {
  if (typeof globalThis[nome] === 'undefined') {
    const desc = { configurable: true, get: ler };
    if (gravar) desc.set = gravar;
    Object.defineProperty(globalThis, nome, desc);
  }
}
// [[carregar-bloco:clientes]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/clientes.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de clientes.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:produtos]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/produtos.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de produtos.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:estoque]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/estoque.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de estoque.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:usuarios]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/usuarios.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de usuários.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:configuracoes]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/configuracoes.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de configurações.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:caixa-comandas]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/caixa-comandas.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de caixa e comandas.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:fiscal]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/fiscal.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco fiscal.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:notas-entrada]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/notas-entrada.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de notas de entrada.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:relatorios]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/relatorios.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de relatórios.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:financeiro]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/financeiro.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco de financeiro.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:maria]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/maria.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco da MARIA.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:pet]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/pet.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco Pet.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:pdv]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/pdv.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco do PDV.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:gastronomia]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/gastronomia.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco da Gastronomia.'));
  document.body.appendChild(s);
});
// [[carregar-bloco:bar]]
await new Promise((resolve, reject) => {
  const s = document.createElement('script');
  s.src = './blocos/bar.js?v=20261229-blocos';
  s.onload = resolve;
  s.onerror = () => reject(new Error('Não foi possível carregar o bloco do Bar.'));
  document.body.appendChild(s);
});

globalThis.florestApp = {
  get supabase(){ return supabase; },
  obterEmpresaId,
  podeAcessar,
  formatarReais,
  escapeHtml,
  abrirView,
  abrirDetalheNotaEntrada,
  pdvhAbrir,
  barHistoricoDetalhar,
  barHistoricoPode,
  abrirModalCancelarNfce,
  docPodeCancelarNfce,
  buscarVendaFiscal,
  fcpTrocarAba,
};
globalThis.lancamentosRecarregar = globalThis.lancamentosRecarregar || (() => {});

// ---------- Verifica sessão ao carregar ----------
(async () => {
  if(!SUPABASE_CONFIGURADO){
    loading.classList.add('hidden');
    authScreen.classList.remove('hidden');
    showMsg(MSG_NAO_CONFIGURADO, 'error');
    return;
  }
  try {
    const { data: { session } } = await supabase.auth.getSession();
    loading.classList.add('hidden');

    if(session){
      await carregarPerfilEMostrarApp(session.user.id, session.user.email);
    } else {
      authScreen.classList.remove('hidden');
    }
  } catch (err) {
    console.error(err);
    loading.classList.add('hidden');
    appScreen.classList.add('hidden');
    authScreen.classList.remove('hidden');
  }
})();

// Melhorias locais Florest — usa a mesma instância Supabase e a mesma sessão do ERP.
function florestDialog(titulo,conteudo,confirmar='Confirmar',aoConfirmar=null){
  return new Promise(resolve=>{
    const overlay=document.createElement('div');overlay.className='modal-overlay';overlay.style.zIndex='10050';
    overlay.innerHTML=`<div class="modal-card" style="max-width:900px;max-height:90vh;overflow:auto"><h3>${escapeHtml(titulo)}</h3><form><div class="florest-dialog-msg" role="alert"></div>${conteudo}<div class="modal-actions"><button type="button" class="btn-secondary" data-voltar>Voltar</button><button type="submit" class="btn-accent">${escapeHtml(confirmar)}</button></div></form></div>`;
    document.body.appendChild(overlay);
    const form=overlay.querySelector('form');let enviando=false;
    const terminar=v=>{overlay.querySelectorAll('input[type=password]').forEach(i=>i.value='');overlay.remove();resolve(v);};
    overlay.querySelector('[data-voltar]').onclick=()=>{if(!enviando)terminar(null);};
    form.onsubmit=async e=>{
      e.preventDefault();
      const valores=Object.fromEntries(new FormData(form));
      if(!aoConfirmar){terminar(valores);return;}
      const btn=form.querySelector('button[type=submit]');if(btn.disabled)return;
      enviando=true;btn.disabled=true;overlay.querySelector('[data-voltar]').disabled=true;const texto=btn.textContent;btn.textContent='Aguarde...';
      const msg=form.querySelector('.florest-dialog-msg');msg.textContent='';
      try{await aoConfirmar(valores);terminar(valores);}
      catch(erro){msg.textContent=erro.message||String(erro);msg.className='florest-dialog-msg msg error';msg.scrollIntoView({block:'nearest'});}
      finally{enviando=false;btn.disabled=false;overlay.querySelector('[data-voltar]').disabled=false;btn.textContent=texto;}
    };
    overlay.addEventListener('keydown',e=>{if(e.key==='Escape'&&!enviando)terminar(null);});
    setTimeout(()=>overlay.querySelector('input,textarea,select')?.focus(),0);
  });
}
async function florestMensagemEdge(error,data){
  if(data?.mensagem||data?.error)return data.mensagem||data.error;
  try{const j=await error?.context?.json();if(j?.mensagem||j?.error)return j.mensagem||j.error;}catch{}
  return 'Não foi possível concluir a operação.';
}
async function florestAutorizar(operacao,alvo,parametros){
  const dados=await florestDialog('Autorização do proprietário',`
    <p>A autorização vale somente para esta operação. Sua conta continuará conectada.</p>
    <label>Usuário ou e-mail individual do proprietário<input name="identificacao" autocomplete="off" maxlength="254" required></label>
    <label>Senha do proprietário<input name="senha" type="password" autocomplete="off" maxlength="128" required></label>`,'Autorizar');
  if(!dados)return null;
  try{
    const r=await supabase.functions.invoke('florest-autorizar-operacao',{body:{operacao,alvo_id:alvo,parametros,...dados}});
    if(r.error||!r.data?.ok)throw Error(await florestMensagemEdge(r.error,r.data));
    return r.data.token;
  }finally{dados.senha='';}
}
const florestCancelamentos=new Map();
async function florestCancelarComAutorizacao(operacao,alvo,motivo){
  const chave=JSON.stringify([acesso.userId,operacao,alvo,motivo]);
  try{
    let token=florestCancelamentos.get(chave);
    if(!token){token=await florestAutorizar(operacao,alvo,{motivo});if(!token)return {error:{message:'Operação não autorizada.'}};florestCancelamentos.set(chave,token);}
    const r=await supabase.rpc('florest_bar_cancelar',{p_token:token,p_operacao:operacao,p_alvo:alvo,p_motivo:motivo});
    if(r.error){if(/expirada|já utilizada|não corresponde/i.test(r.error.message||''))florestCancelamentos.delete(chave);return r;} // mantém token para recuperar resultado se a resposta se perdeu.
    if(!r.data?.ok){florestCancelamentos.delete(chave);return {error:{message:r.data?.mensagem||'Cancelamento recusado.'}};}
    florestCancelamentos.delete(chave);return r;
  }catch(e){return {error:{message:e.message||'Falha ao autorizar.'}};}
}

/* [[bloco:usuarios-atualizacao]] */



// ===== Fiscal > XMLs para Contadores — integração com backend fiscal-xml-contador =====
const XMLC = {empresa:null,seq:0,contador:null,ocupado:false};
function xmlcAviso(id,texto,erro=false){const el=$(id);el.textContent=texto||'';el.style.color=erro?'var(--danger)':'var(--ink-soft)';}
function xmlcTexto(valor){return String(valor??'');}
function xmlcCelula(tr,valor){const td=document.createElement('td');td.textContent=xmlcTexto(valor);tr.appendChild(td);}
async function xmlcAbrir(){
  const seq=++XMLC.seq;
  try{
    const empresa=await obterEmpresaId();
    if(seq!==XMLC.seq)return;
    if(XMLC.empresa!==empresa){XMLC.empresa=empresa;XMLC.contador=null;$('xmlc-nome').value='';$('xmlc-email').value='';$('xmlc-resumo-dados').classList.add('hidden');}
    if(!$('xmlc-mes').value){const d=new Date();d.setDate(1);d.setMonth(d.getMonth()-1);$('xmlc-mes').value=d.getFullYear()+'-'+String(d.getMonth()+1).padStart(2,'0');}
    const [c,h]=await Promise.all([
      supabase.from('fiscal_contadores').select('nome,email').eq('empresa_id',empresa).maybeSingle(),
      supabase.from('fiscal_pacotes_xml').select('criado_em,competencia,qtd_xml,qtd_pendentes,status,destinatario').eq('empresa_id',empresa).order('criado_em',{ascending:false}).limit(30)
    ]);
    if(seq!==XMLC.seq||XMLC.empresa!==empresa)return;
    if(c.error)throw c.error;
    XMLC.contador=c.data||null;
    $('xmlc-nome').value=c.data?.nome||'';$('xmlc-email').value=c.data?.email||'';
    xmlcAviso('xmlc-cadastro-msg','');
    if(h.error)throw h.error;
    const corpo=$('xmlc-historico');corpo.replaceChildren();
    if(!h.data?.length){const tr=document.createElement('tr');const td=document.createElement('td');td.colSpan=6;td.textContent='Nenhum pacote preparado ainda.';tr.appendChild(td);corpo.appendChild(tr);}
    for(const item of h.data||[]){const tr=document.createElement('tr');const data=item.criado_em?new Date(item.criado_em).toLocaleString('pt-BR'):'—';xmlcCelula(tr,data);xmlcCelula(tr,String(item.competencia||'').slice(0,7));xmlcCelula(tr,item.qtd_xml);xmlcCelula(tr,item.qtd_pendentes);xmlcCelula(tr,item.status);xmlcCelula(tr,item.destinatario||'—');corpo.appendChild(tr);}
  }catch(e){if(seq!==XMLC.seq)return;xmlcAviso('xmlc-cadastro-msg','Não foi possível carregar: '+(e.message||e),true);}
}
async function xmlcSalvar(){
 if(XMLC.ocupado)return;
 const nome=$('xmlc-nome').value.trim(),email=$('xmlc-email').value.trim();
 if(!nome||!email||!$('xmlc-email').checkValidity()){xmlcAviso('xmlc-cadastro-msg','Preencha o nome e um e-mail válido.',true);return;}
 const btn=$('xmlc-salvar');XMLC.ocupado=true;btn.disabled=true;
 try{const empresa=await obterEmpresaId();if(empresa!==XMLC.empresa)throw Error('Empresa alterada. Reabra a aba.');const {error}=await supabase.from('fiscal_contadores').upsert({empresa_id:empresa,nome,email},{onConflict:'empresa_id'});if(error)throw error;XMLC.contador={nome,email};xmlcAviso('xmlc-cadastro-msg','Cadastro do contador salvo.');}
 catch(e){xmlcAviso('xmlc-cadastro-msg','Falha ao salvar: '+(e.message||e),true);}finally{XMLC.ocupado=false;btn.disabled=false;}
}
async function xmlcSolicitar(acao){
 if(XMLC.ocupado)return;
 const competencia=$('xmlc-mes').value;
 if(!/^\d{4}-(0[1-9]|1[0-2])$/.test(competencia)){xmlcAviso('xmlc-pacote-msg','Selecione uma competência válida.',true);return;}
 const envio=acao==='enviar';
 const btn=$('xmlc-'+(acao==='resumo'?'resumo':envio?'enviar':'baixar'));
 let confirmarReenvio=false;
 if(envio){
   const email=$('xmlc-email').value.trim();
   if(email!==XMLC.contador?.email||$('xmlc-nome').value.trim()!==XMLC.contador?.nome){xmlcAviso('xmlc-pacote-msg','Salve o cadastro do contador antes de enviar.',true);return;}
   if(!email||!$('xmlc-email').checkValidity()){xmlcAviso('xmlc-pacote-msg','Cadastre e salve um e-mail válido para o contador antes de enviar.',true);return;}
   if(!confirm('Enviar o ZIP de XMLs da competência '+competencia+' para '+email+'?\n\nConfira previamente os XMLs e o destinatário.'))return;
 }
 XMLC.ocupado=true;
 btn.disabled=true;
 xmlcAviso('xmlc-pacote-msg',acao==='resumo'?'Conferindo XMLs...':envio?'Enviando XMLs ao contador...':'Gerando ZIP...');
 try{
   if(await obterEmpresaId()!==XMLC.empresa)throw Error('Empresa alterada. Reabra a aba.');
   const {data:{session},error:authError}=await supabase.auth.getSession();if(authError||!session?.access_token)throw Error('Sessão expirada. Entre novamente.');
   let resposta=await fetch(SUPABASE_URL+'/functions/v1/fiscal-xml-contador',{
     method:'POST',headers:{'Authorization':'Bearer '+session.access_token,'apikey':SUPABASE_ANON_KEY,'Content-Type':'application/json'},
     body:JSON.stringify({competencia,acao})
   });
   if(envio&&resposta.status===409){
     const conflito=await resposta.json().catch(()=>({}));
     if(!conflito.reenvio||!confirm('Este pacote já consta como enviado. Deseja reenviar para o mesmo contador?'))return;
     confirmarReenvio=true;
     resposta=await fetch(SUPABASE_URL+'/functions/v1/fiscal-xml-contador',{
       method:'POST',headers:{'Authorization':'Bearer '+session.access_token,'apikey':SUPABASE_ANON_KEY,'Content-Type':'application/json'},
       body:JSON.stringify({competencia,acao,confirmarReenvio})
     });
   }
   if(!resposta.ok){const erro=await resposta.json().catch(()=>({}));throw Error(erro.erro||'Erro HTTP '+resposta.status);}
   if(acao==='resumo'){
     const dados=await resposta.json();const area=$('xmlc-resumo-dados');area.replaceChildren();area.classList.remove('hidden');area.classList.add('xmlc-resumo');
     const titulo=document.createElement('strong');titulo.textContent='XMLs encontrados: '+(dados.quantidade??0)+' | XMLs pendentes: '+(dados.pendentes?.length??0);area.appendChild(titulo);
     const p=document.createElement('p');p.textContent='A conferência não substitui a verificação de cancelamentos e documentos externos.';area.appendChild(p);
     if(dados.pendentes?.length){const ul=document.createElement('ul');for(const pend of dados.pendentes){const li=document.createElement('li');li.textContent=(pend.tipo||'Documento')+' nº '+(pend.numero||'—')+' — XML ausente';ul.appendChild(li);}area.appendChild(ul);}
     xmlcAviso('xmlc-pacote-msg','Conferência concluída. Confira os pendentes antes da entrega.');
   }else if(envio){
     const dados=await resposta.json();
     xmlcAviso('xmlc-pacote-msg','Envio aceito pelo Resend para '+(dados.destinatario||'o contador')+' ('+(dados.quantidade??0)+' XMLs). '+(dados.historico_registrado===false?'Atenção: histórico não registrado.':'A entrega final ainda depende do servidor de e-mail.'));
   }else{
     const blob=await resposta.blob();if(!blob.size)throw Error('ZIP vazio recebido.');
     const url=URL.createObjectURL(blob);const a=document.createElement('a');a.href=url;a.download='xml-contador-'+competencia+'.zip';document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),60000);
     xmlcAviso('xmlc-pacote-msg','ZIP gerado. Confira o manifesto.json e os XMLs antes de entregar ao contador.');
   }
   await xmlcAbrir();
 }catch(e){xmlcAviso('xmlc-pacote-msg','Falha: '+(e.message||e),true);}finally{XMLC.ocupado=false;btn.disabled=false;}
}
$('fiscal-aba-btn-xml-contador').addEventListener('click',()=>fcpTrocarAba('xml-contador'));
$('xmlc-salvar').addEventListener('click',xmlcSalvar);
$('xmlc-resumo').addEventListener('click',()=>xmlcSolicitar('resumo'));
$('xmlc-baixar').addEventListener('click',()=>xmlcSolicitar('baixar'));
$('xmlc-enviar').addEventListener('click',()=>xmlcSolicitar('enviar'));
$('xmlc-atualizar').addEventListener('click',xmlcAbrir);

// A configuração da NF-e carrega separadamente para preservar as configurações existentes.
async function nfe55ConfiguracaoAbrir(){
  try {
    if(!nfe55ConfigPainel){
      if(!nfe55ConfigCarregamento) nfe55ConfigCarregamento=import('./configuracao-nfe55.js').then(({instalarConfiguracaoNfe55})=>{
        nfe55ConfigPainel=instalarConfiguracaoNfe55({document,supabase,obterEmpresaId,podeAcessar});return nfe55ConfigPainel;
      }).catch(error=>{nfe55ConfigCarregamento=null;throw error;});
      await nfe55ConfigCarregamento;
    }
    await nfe55ConfigPainel.abrir();
  }catch(error){$('cf-nfe-msg').textContent='Não foi possível abrir a configuração NF-e. As configurações existentes continuam disponíveis.';}
}

// Código carregado só ao abrir a nova aba; uma falha não impede o ERP de iniciar.
async function nfe55Abrir(filaNfe55 = null){
  if(FCP.aba !== 'nfe55' || !podeAcessar('fiscal')) return;
  try {
    if(!nfe55Painel){
      if(!nfe55Carregamento) nfe55Carregamento = import('./fiscal-nfe55.js?v=20261126-fila-financeiro').then(({ instalarAbaNfe55 }) => {
        nfe55Painel = instalarAbaNfe55({ document, supabase, obterEmpresaId, podeAcessar, formatarReais });
        return nfe55Painel;
      }).catch(error => { nfe55Carregamento = null; throw error; });
      await nfe55Carregamento;
    }
    if(FCP.aba === 'nfe55' && podeAcessar('fiscal')) await nfe55Painel.abrir(filaNfe55);
  } catch(error){
    if(FCP.aba === 'nfe55') $('nfe55-msg').textContent = 'Não foi possível abrir a conferência de NF-e. As outras funções do ERP continuam disponíveis.';
  }
}
$('fiscal-aba-btn-nfe55').addEventListener('click',()=>fcpTrocarAba('nfe55'));


