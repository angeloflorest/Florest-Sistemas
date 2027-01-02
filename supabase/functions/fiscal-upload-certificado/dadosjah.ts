// =====================================================================
// Florest ERP — helper compartilhado "dadosjah.ts"
// Usado por fiscal-configurar-emitente e fiscal-upload-certificado.
//
// IMPORTANTE (deploy): o Supabase não compartilha arquivos entre pastas de
// Edge Functions diferentes. Este arquivo precisa existir, IDÊNTICO, dentro
// da pasta de CADA uma das duas funções (junto do respectivo index.ts).
//
// O que este arquivo contém é só mecânica (cliente Supabase, formatação,
// Vault) — nenhum dado da Dados Jah (endpoint, payload, credencial) é
// inventado aqui. A URL base abaixo foi confirmada pelo suporte oficial da
// Dados Jah em 2026-09-23: mesma URL para homologação e produção; o
// ambiente (tpAmb 1 = produção / 2 = homologação) vai DENTRO do payload de
// cada requisição, não na URL.
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2";

export const DADOSJAH_BASE_URL = "https://api-dfe.dadosjah.com.br/v1";

// ---------------------------------------------------------------------
// Clientes Supabase
// ---------------------------------------------------------------------

// Cliente com a service_role: só para o que REALMENTE precisa ignorar RLS
// (ler/gravar public.fiscal_credenciais, que é só de servidor, e o schema
// vault). Nunca usar este cliente para decidir permissão do usuário.
export function criarClienteAdmin() {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) {
    throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY).");
  }
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}

// Cliente com a chave anônima + o JWT do usuário logado: toda leitura/escrita
// feita com este cliente passa pelas políticas de RLS reais do Florest ERP
// (private.perm / private.perm_alguma). É assim que a empresa do usuário e
// a permissão dele são confirmadas — nunca a partir de dado enviado pelo
// navegador no corpo da requisição.
export function criarClienteUsuario(authHeader: string) {
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !anon) {
    throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_ANON_KEY).");
  }
  return createClient(url, anon, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: authHeader } },
  });
}

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;

// ---------------------------------------------------------------------
// Supabase Vault: a senha do usuário da empresa na Dados Jah nunca fica em
// texto puro em nenhuma tabela nossa — só o id do segredo no Vault
// (public.fiscal_credenciais.dadosjah_password_secret_id).
// ---------------------------------------------------------------------

// Cria o segredo no Vault e devolve o id (uuid) dele.
//
// IMPORTANTE: o Supabase não expõe o schema "vault" via PostgREST (por isso
// admin.schema("vault").rpc(...) falha em produção com PGRST106 "Invalid
// schema: vault" — não é um problema de permissão, o schema simplesmente não
// está na lista de schemas expostos da API). A forma correta e documentada
// pela própria Supabase é chamar uma função SECURITY DEFINER no schema
// "public" (que É exposto) que por dentro acessa o Vault. Essa função —
// public.dadosjah_vault_criar_segredo — é criada pela Migration 007 e só
// tem EXECUTE liberado para service_role. Devolve o motivo do erro
// (código/mensagem do Postgres, nunca o segredo em si) para diagnóstico —
// quem chama decide se loga.
export type ResultadoVault = { ok: true; secretId: string } | { ok: false; codigo?: string; mensagem?: string };
export async function criarSegredoVault(admin: ClienteAdmin, nome: string, valor: string): Promise<ResultadoVault> {
  const { data, error } = await admin.rpc("dadosjah_vault_criar_segredo", { p_nome: nome, p_valor: valor });
  if (error) return { ok: false, codigo: error.code, mensagem: error.message };
  if (!data) return { ok: false, mensagem: "dadosjah_vault_criar_segredo não devolveu id." };
  return { ok: true, secretId: data as unknown as string };
}

// Lê de volta o valor em texto puro de um segredo do Vault, pelo id, via a
// função SECURITY DEFINER public.dadosjah_vault_obter_segredo (Migration
// 007) — mesma razão do comentário acima (vault não é exposto ao PostgREST).
// Só o cliente admin (service_role) tem EXECUTE nessa função.
export async function obterSegredoVault(admin: ClienteAdmin, secretId: string): Promise<string | null> {
  const { data, error } = await admin.rpc("dadosjah_vault_obter_segredo", { p_secret_id: secretId });
  if (error || !data) return null;
  return data as string;
}

// ---------------------------------------------------------------------
// Utilidades
// ---------------------------------------------------------------------

export function jsonResponse(body: unknown, status = 200, extraHeaders: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...extraHeaders,
    },
  });
}

// ---------------------------------------------------------------------
// CORS: estas duas funções são chamadas pelo navegador (com o JWT do
// usuário), diferente de florest-admin-usuarios-remoto (servidor -> servidor,
// que recusa qualquer Origin). Mesmo padrão de florest-admin-usuarios.ts:
// allowlist de origem via env var, preflight OPTIONS, headers em toda resposta.
// ---------------------------------------------------------------------
export type CorsDecision =
  | { tipo: "sem_origem" }
  | { tipo: "permitida"; headers: Record<string, string> }
  | { tipo: "negada" };

// Mesma convenção já usada por outras funções do projeto ERP DISTGESTOR
// (ex.: distgestor-usuarios): a origem própria do DistGestor fica em
// DISTGESTOR_ALLOWED_ORIGINS; se não existir, cai para FLOREST_ALLOWED_ORIGINS
// (a mesma já configurada para florest-notificar/florest-admin-usuarios).
export function origensPermitidasEnv(): string[] {
  return (Deno.env.get("DISTGESTOR_ALLOWED_ORIGINS") ?? Deno.env.get("FLOREST_ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

export function decideCors(req: Request, permitidas: string[]): CorsDecision {
  const origin = req.headers.get("origin");
  if (origin === null) return { tipo: "sem_origem" };
  if (!permitidas.includes(origin)) return { tipo: "negada" };
  return {
    tipo: "permitida",
    headers: {
      "access-control-allow-origin": origin,
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
      "access-control-max-age": "600",
      "vary": "Origin",
    },
  };
}

// Remove espaço, tab, quebra de linha (\r\n incluído) e alguns invisíveis
// comuns de copiar/colar (NBSP, zero-width space, BOM) do início/fim de um
// Secret. O Supabase guarda o valor de um Secret EXATAMENTE como foi colado
// no Dashboard — um "Enter" ou espaço a mais no fim muda a credencial
// enviada sem aparecer em nenhum log nem no próprio Dashboard. Não mexe em
// espaços NO MEIO do valor (não altera a senha em si, só as pontas).
export function limparSegredo(valor: string | undefined | null): string | undefined {
  if (typeof valor !== "string") return undefined;
  const limpo = valor.replace(/^[\s\u00A0\u200B\uFEFF]+|[\s\u00A0\u200B\uFEFF]+$/g, "");
  return limpo.length > 0 ? limpo : undefined;
}

// Diagnóstico seguro do corpo de erro devolvido pela Dados Jah: qualquer
// segredo passado em `segredos` é removido do texto antes de logar (nunca
// e-mail, senha, token), e o texto é cortado para não estourar o log.
export function sanitizarCorpoDiagnostico(texto: string, segredos: Array<string | undefined>): string {
  let limpo = texto;
  for (const s of segredos) {
    if (s && s.length > 0) limpo = limpo.split(s).join("[removido]");
  }
  return limpo.length > 500 ? limpo.slice(0, 500) + "…" : limpo;
}

// Gera a senha do usuário que a Florest cria para a empresa na Dados Jah
// (POST /user). Exigência confirmada pela própria API (400 "Bad Request" ->
// "A Senha deve conter pelo menos 3 caracteres, uma letra maiúscula, uma
// letra minúscula, um número e um caractere especial."): crypto.randomUUID()
// sozinho não serve (só minúscula/número/hífen, sem maiúscula nem símbolo
// reconhecido). Esta senha nunca é exposta: vai direto para o Vault
// (fiscal_credenciais.dadosjah_password_secret_id) e nunca em texto puro em
// nenhuma tabela ou log do Florest ERP.
const SENHA_MAIUSCULAS = "ABCDEFGHJKLMNPQRSTUVWXYZ";
const SENHA_MINUSCULAS = "abcdefghijkmnpqrstuvwxyz";
const SENHA_NUMEROS = "23456789";
const SENHA_ESPECIAIS = "!@#$%^&*-_=+";
const SENHA_TODOS = SENHA_MAIUSCULAS + SENHA_MINUSCULAS + SENHA_NUMEROS + SENHA_ESPECIAIS;

function senhaCaractereAleatorio(conjunto: string): string {
  const indice = crypto.getRandomValues(new Uint32Array(1))[0] % conjunto.length;
  return conjunto[indice];
}

export function gerarSenhaForte(tamanho = 20): string {
  const caracteres = [
    senhaCaractereAleatorio(SENHA_MAIUSCULAS),
    senhaCaractereAleatorio(SENHA_MINUSCULAS),
    senhaCaractereAleatorio(SENHA_NUMEROS),
    senhaCaractereAleatorio(SENHA_ESPECIAIS),
  ];
  for (let i = caracteres.length; i < tamanho; i++) {
    caracteres.push(senhaCaractereAleatorio(SENHA_TODOS));
  }
  // Embaralha (Fisher-Yates) para os 4 caracteres obrigatórios não ficarem
  // sempre nas primeiras posições.
  for (let i = caracteres.length - 1; i > 0; i--) {
    const j = crypto.getRandomValues(new Uint32Array(1))[0] % (i + 1);
    [caracteres[i], caracteres[j]] = [caracteres[j], caracteres[i]];
  }
  return caracteres.join("");
}

export function somenteDigitos(v: unknown): string {
  return typeof v === "string" ? v.replace(/\D+/g, "") : "";
}

// A Dados Jah espera a extensão do certificado com ponto na frente (".pfx"),
// conforme o exemplo oficial. O frontend do Florest ERP manda sem ponto
// (ex.: "pfx", tirado do nome do arquivo). Esta função normaliza os dois
// formatos e rejeita qualquer coisa que não seja .pfx/.p12 (retorna null).
const EXTENSOES_CERTIFICADO_VALIDAS = new Set(["pfx", "p12"]);
export function normalizarExtensaoCertificado(ext: unknown): string | null {
  if (typeof ext !== "string") return null;
  const limpa = ext.trim().toLowerCase().replace(/^\.+/, "");
  if (!EXTENSOES_CERTIFICADO_VALIDAS.has(limpa)) return null;
  return "." + limpa;
}

// Log seguro: nunca inclui token, senha, Base64 de certificado ou o corpo
// de resposta da Dados Jah — só o que ajuda a diagnosticar (empresa, status
// HTTP, nome do passo). Usar SEMPRE isto em vez de console.error direto
// com dados vindos da Dados Jah.
export function logFiscal(evento: string, campos: Record<string, unknown> = {}) {
  console.error(JSON.stringify({ evento, ...campos }));
}

