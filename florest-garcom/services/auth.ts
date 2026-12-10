import { supabase } from "../lib/supabase";
import { traduzirErroBackend } from "./errors";
import { registrarNovoLogin, apagarPrazoLogin } from "./sessao12h";

// Permissão funcional mínima do Módulo Bar exigida por public.bar_pedido_lancar/bar_pedido_enviar
// (private.perm('bar_pedidos')) — confirmada em distgestor_migration_016/017/018_*.sql. O
// proprietário (papel = 'proprietario') sempre tem acesso a tudo, exatamente como o ERP já trata
// em `podeAcessarBar` (index.html).
export const PERMISSAO_BAR_PEDIDOS = "bar_pedidos";
export const PAPEL_PROPRIETARIO = "proprietario";

export interface PerfilAtual {
  userId: string;
  nome: string;
  papel: string | null;
  permissoes: string[];
  ativo: boolean;
  empresaNome: string | null;
  empresaBloqueada: boolean;
  empresaStatusConta: string | null;
  barAtivo: boolean;
  gastronomiaAtiva: boolean;
}

export interface ResultadoLoginFlorest {
  ok: boolean;
  mensagem?: string;
  /** Nome da empresa devolvido pela Edge Function, só quando ok === true. */
  empresaNome?: string | null;
}

// Mesma mensagem para QUALQUER falha de credencial (empresa não existe, usuário não existe, senha
// errada, empresa bloqueada, perfil inativo) — nunca revela qual delas foi. O backend
// (florest-login) já segue essa mesma regra; aqui é só a versão em português de tela do app.
const MENSAGEM_CREDENCIAIS_INVALIDAS = "Empresa, usuário ou senha incorretos.";
const MENSAGEM_ERRO_GENERICO = "Não foi possível entrar. Tente novamente.";

/**
 * Login do Florest Garçom: e-mail da empresa + usuário + senha → Edge Function `florest-login` →
 * sessão REAL do Supabase instalada via `setSession`. Nunca usa `signInWithPassword` diretamente
 * aqui, porque quem resolve "qual e-mail de autenticação corresponde a este usuário desta empresa"
 * (que pode ser um e-mail técnico de garçom) é só o backend, com service_role — o app nunca vê nem
 * guarda esse e-mail técnico. Usa só a EXPO_PUBLIC_SUPABASE_ANON_KEY já usada por lib/supabase.ts;
 * em nenhuma hipótese uma service_role entra neste arquivo.
 */
export async function loginFlorest(
  empresaEmail: string,
  usuario: string,
  senha: string
): Promise<ResultadoLoginFlorest> {
  // 1) validar campos
  const empresa = empresaEmail.trim().toLowerCase();
  const usuarioNormalizado = usuario.trim().toLowerCase();
  if (!empresa || !usuarioNormalizado || !senha) {
    return { ok: false, mensagem: "Informe empresa, usuário e senha." };
  }

  const supabaseUrl = process.env.EXPO_PUBLIC_SUPABASE_URL;
  const anonKey = process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY;
  if (!supabaseUrl || !anonKey) {
    return { ok: false, mensagem: "Aplicativo mal configurado. Fale com o administrador." };
  }

  // 2) chamar a Edge Function (fetch direto — não é uma chamada autenticada do cliente Supabase,
  // porque ainda não existe sessão nenhuma; florest-login está com Verify JWT OFF por isso mesmo).
  let resposta: Response;
  try {
    resposta = await fetch(`${supabaseUrl}/functions/v1/florest-login`, {
      method: "POST",
      headers: {
        "content-type": "application/json",
        apikey: anonKey,
        authorization: `Bearer ${anonKey}`,
      },
      body: JSON.stringify({ empresa, usuario: usuarioNormalizado, senha }),
    });
  } catch (erroFetch) {
    const { mensagem } = traduzirErroBackend(erroFetch, "florest-login (fetch)");
    return { ok: false, mensagem };
  }

  // 3) tratar HTTP e JSON
  let corpo: { ok?: boolean; mensagem?: string; session?: Record<string, unknown>; empresa?: { nome?: unknown } } | null = null;
  try {
    corpo = await resposta.json();
  } catch {
    corpo = null;
  }

  if (!resposta.ok || !corpo?.ok) {
    // 401 é sempre "credenciais inválidas" no florest-login (empresa, usuário ou senha — nunca diz
    // qual). Outros status (400 de formato, 429 de muitas tentativas, 500 interno) já vêm com uma
    // mensagem segura de mostrar — é só repassar, com um genérico só se vier vazia/inesperada.
    if (resposta.status === 401) {
      return { ok: false, mensagem: MENSAGEM_CREDENCIAIS_INVALIDAS };
    }
    const mensagemBackend = typeof corpo?.mensagem === "string" && corpo.mensagem.trim() ? corpo.mensagem : MENSAGEM_ERRO_GENERICO;
    return { ok: false, mensagem: mensagemBackend };
  }

  // 4) validar se existem access_token e refresh_token
  const sessao = corpo.session as { access_token?: unknown; refresh_token?: unknown } | undefined;
  const accessToken = typeof sessao?.access_token === "string" ? sessao.access_token : null;
  const refreshToken = typeof sessao?.refresh_token === "string" ? sessao.refresh_token : null;
  if (!accessToken || !refreshToken) {
    return { ok: false, mensagem: MENSAGEM_ERRO_GENERICO };
  }

  // 5) instalar a sessão no cliente Supabase já existente (nunca um segundo cliente) — a partir
  // daqui, autoRefreshToken/persistSession (lib/supabase.ts) cuidam do resto, como em qualquer
  // outra sessão.
  // Gravar o início antes de publicar a sessão aos observadores do AuthContext.
  try {
    await registrarNovoLogin();
  } catch {
    return { ok: false, mensagem: "Não foi possível registrar a sessão neste aparelho." };
  }
  const { error: erroSessao } = await supabase.auth.setSession({
    access_token: accessToken,
    refresh_token: refreshToken,
  });
  if (erroSessao) {
    await apagarPrazoLogin();
    const { mensagem } = traduzirErroBackend(erroSessao, "auth.setSession");
    return { ok: false, mensagem };
  }

  // 6) retornar sucesso (nunca o token, nunca a senha)
  const empresaNome = typeof corpo.empresa?.nome === "string" ? corpo.empresa.nome : null;
  return { ok: true, empresaNome };
}

export async function sair(): Promise<void> {
  await apagarPrazoLogin();
  await supabase.auth.signOut();
}

/**
 * Carrega o perfil do usuário autenticado (public.perfis) e a empresa vinculada — a MESMA consulta
 * que o Florest ERP faz em `carregarPerfilEMostrarApp` (index.html): `select nome, papel,
 * permissoes, ativo, empresas(nome, bloqueado, vencimento, status_conta) from perfis where id =
 * auth.uid()`. Nunca envia nem recebe `empresa_id` explicitamente — a linha certa vem sozinha
 * porque a RLS de `perfis` só deixa o usuário ver a própria linha.
 */
export async function carregarPerfilAtual(): Promise<PerfilAtual | null> {
  const {
    data: { user },
  } = await supabase.auth.getUser();
  if (!user) return null;

  const { data, error } = await supabase
    .from("perfis")
    .select("nome, papel, permissoes, ativo, empresas(nome, bloqueado, status_conta)")
    .eq("id", user.id)
    .single();

  if (error || !data) {
    traduzirErroBackend(error, "carregarPerfilAtual");
    return null;
  }

  const empresa = Array.isArray(data.empresas) ? data.empresas[0] : data.empresas;

  const permissoes: string[] = Array.isArray(data.permissoes) ? data.permissoes : [];
  const proprietario = data.papel === PAPEL_PROPRIETARIO;
  const podeUsarBar = proprietario || permissoes.includes(PERMISSAO_BAR_PEDIDOS);
  const podeUsarGastronomia = proprietario ||
    ["gastronomia_visualizar", "gastronomia_mesas", "gastronomia_pedidos"].every(
      (permissao) => permissoes.includes(permissao)
    );
  const moduloAtivo = async (modulo: string, temPermissao: boolean) => {
    if (!temPermissao) return false;
    const resultado = await supabase.rpc("empresa_tem_modulo", { p_modulo: modulo });
    return resultado.data === true && !resultado.error;
  };
  const [barAtivo, gastronomiaAtiva] = await Promise.all([
    moduloAtivo("bar", podeUsarBar),
    moduloAtivo("gastronomia", podeUsarGastronomia),
  ]);

  return {
    userId: user.id,
    nome: data.nome,
    papel: data.papel ?? null,
    permissoes,
    barAtivo,
    gastronomiaAtiva,
    ativo: data.ativo !== false,
    empresaNome: empresa?.nome ?? null,
    empresaBloqueada: Boolean(empresa?.bloqueado),
    empresaStatusConta: empresa?.status_conta ?? null,
  };
}

function perfilAtivo(perfil: PerfilAtual | null): perfil is PerfilAtual {
  return !!perfil?.ativo && !perfil.empresaBloqueada &&
    (!perfil.empresaStatusConta || perfil.empresaStatusConta === "aprovado");
}

export function temAcessoAoBar(perfil: PerfilAtual | null): boolean {
  return perfilAtivo(perfil) && perfil.barAtivo;
}

export function temAcessoAGastronomia(perfil: PerfilAtual | null): boolean {
  return perfilAtivo(perfil) && perfil.gastronomiaAtiva;
}

export function temAcessoAoAppGarcom(perfil: PerfilAtual | null): boolean {
  return temAcessoAoBar(perfil) || temAcessoAGastronomia(perfil);
}
