// =============================================================================
// Edge Function: florest-print-agent  (Fase B2 + Fase C — fila de impressão — do Florest Print Agent)
// =============================================================================
//
// PONTE SEGURA entre o Florest Print Agent (Windows) e o banco:
//
//   Florest Print Agent (Windows) --HTTPS--> florest-print-agent --service_role--> RPCs da Migration 030
//
// >>> DEPLOY COM "Verify JWT" = OFF (--no-verify-jwt). <<<
// Isso é INTENCIONAL: o agente Windows não usa o JWT do usuário do ERP. Verify JWT OFF NÃO
// significa endpoint aberto: aqui a autenticação é PRÓPRIA (token do agente, validado no banco).
//
// ROTAS (um único endpoint; roteamento pelo pathname)
//   GET  /health            sem autenticação; resposta mínima
//   POST /pair/verify       confere um código de pareamento (sem consumir)
//   POST /pair/confirm      pareia: gera a credencial, consome o código, devolve o token UMA vez
//   POST /agent/heartbeat   prova de vida + diretivas      (Authorization: Bearer fpa_<agente_id>.<segredo>)
//   POST /agent/sync        envia a lista de impressoras   (idem)
//   POST /agent/renew       rotaciona a credencial         (idem)
//   POST /agent/unlink      desvincula a instalação        (idem)
//   --- Fase C (fila de impressão; Migration 033) ---
//   POST /agent/jobs/claim     reserva (atômico) os jobs da estação do agente; long-poll opcional (espera_segundos)
//   POST /agent/jobs/complete  confirma que o job foi impresso (SÓ depois de o Windows aceitar o documento)
//   POST /agent/jobs/fail      registra a falha (nova tentativa com backoff ou falha definitiva)
//
// PRINCÍPIOS
//   * A Edge Function NÃO decide empresa, estação, permissão nem validade: faz só validação HTTP, hash,
//     rate limit, chamada das RPCs service_role da Migration 030 e resposta HTTP. As RPCs são a autoridade.
//   * NUNCA confia em empresa_id / estacao_id vindos do cliente (nem os lê). A empresa e a estação saem
//     do banco, a partir do código de pareamento ou da credencial do agente.
//   * O segredo da credencial (>= 32 bytes aleatórios, Web Crypto) existe só na memória desta função e na
//     resposta que o devolve UMA vez ao agente. O banco recebe SOMENTE sha256(segredo) em hex minúsculo.
//   * Sem CORS: é uma API para o agente Windows, não para navegador. Nenhum header Access-Control-*.
//   * Nunca loga Authorization, token, segredo, hash de credencial, código de pareamento, service_role
//     nem corpo de requisição.
//
// FORMATO DO TOKEN:  fpa_<agente_id>.<segredo>
//   agente_id = uuid devolvido pela RPC de pareamento; segredo = 32 bytes aleatórios em base64url
//   (43 caracteres). hash enviado ao banco = sha256 (hex) da STRING do segredo codificada em UTF-8.
//
// SECRETS NECESSÁRIOS (somente os nomes): SUPABASE_URL, SUPABASE_SERVICE_ROLE_KEY
//   (no Supabase hospedado, ambos já são injetados automaticamente nas Edge Functions).
// =============================================================================

import { createClient } from "npm:@supabase/supabase-js@2";

// ---------------------------------------------------------------------------
// Constantes
// ---------------------------------------------------------------------------
const SERVICO = "florest-print-agent";

// Limites de corpo (bytes). sync respeita o limite da Migration 030 (256 KB).
const LIMITE_BODY = {
  pair_verify: 2 * 1024,
  pair_confirm: 4 * 1024,
  heartbeat: 4 * 1024,
  sync: 256 * 1024,
  renew: 2 * 1024,
  unlink: 2 * 1024,
  jobs_claim: 2 * 1024,
  jobs_complete: 2 * 1024,
  jobs_fail: 4 * 1024,
} as const;

// Fila de impressão (Fase C)
const JOBS_LIMITE_PADRAO = 3; // jobs por chamada (a Migration 033 ainda limita a 5)
const JOBS_ESPERA_MAX_SEGUNDOS = 20; // long-poll: a função segura a chamada até aparecer job (poucas invocações, baixa latência)
const JOBS_INTERVALO_CONSULTA_MS = 2_000; // intervalo entre consultas ao banco DENTRO de um long-poll
const MAX_ERRO_CODIGO = 40;
const MAX_ERRO_MENSAGEM = 300;

const MAX_HEADER_AUTORIZACAO = 256; // "Bearer " + "fpa_" + uuid(36) + "." + segredo(43) = 91
const MAX_IMPRESSORAS = 100; // = private.impressao_param('impressoras_sync_max') da Migration 030
const TIMEOUT_RPC_MS = 10_000;
const MAX_TEXTO_INFORMATIVO = 256; // nome_computador / sistema_operacional / versao_agente (o banco trunca/normaliza)

// Rate limit (janela fixa, contada no banco por impressao_limite_consumir).
const LIMITES = {
  pair_verify: { max: 10, janela: 60 },
  pair_confirm: { max: 5, janela: 60 },
  auth_fail: { max: 60, janela: 300 }, // tentativas com credencial recusada, por origem
  job_claim: { max: 90, janela: 60 }, // consultas de fila por origem (cada long-poll conta 1)
} as const;

const RE_UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const RE_SEGREDO = /^[A-Za-z0-9_-]{43}$/; // 32 bytes em base64url, sem padding
const RE_TOKEN = /^fpa_([0-9a-fA-F-]{36})\.([A-Za-z0-9_-]{43})$/;
const RE_INSTALACAO = /^[A-Za-z0-9._:{}-]{8,128}$/; // mesmo formato aceito pelo banco
const RE_CODIGO_BRUTO = /^[A-Za-z0-9 -]{1,32}$/; // o banco normaliza e valida o código de verdade
const RE_REQUEST_ID = /^[A-Za-z0-9_-]{8,64}$/;

// Códigos de negócio devolvidos pelas RPCs e como viram HTTP.
const ERROS_CREDENCIAL = new Set([
  "credencial_invalida",
  "agente_revogado",
  "empresa_inativa",
  "estacao_inativa",
  "instalacao_divergente",
]); // -> 401 (o agente deve parar/recomeçar o pareamento)
const ERROS_CODIGO = new Set([
  "codigo_invalido",
  "codigo_expirado",
  "codigo_usado",
  "codigo_cancelado",
  "empresa_inativa",
]); // -> todos colapsam em "codigo_invalido" (sem enumeração)

const MENSAGENS: Record<string, string> = {
  codigo_invalido: "Código de pareamento inválido ou expirado.",
  dados_invalidos: "Dados inválidos.",
  payload_invalido: "Lista de impressoras inválida.",
  limite_excedido: "Limite de tamanho ou quantidade excedido.",
  limite_impressoras_estacao: "Limite de impressoras desta estação excedido.",
  limite_estacoes: "Limite de estações da empresa atingido.",
  instalacao_ja_vinculada: "Esta instalação já está vinculada a outra estação.",
  conflito: "Conflito temporário. Tente novamente.",
  credencial_invalida: "Credencial inválida.",
  agente_revogado: "Este agente foi revogado. Faça um novo pareamento.",
  empresa_inativa: "Empresa inativa.",
  estacao_inativa: "Estação inativa.",
  instalacao_divergente: "Credencial não pertence a esta instalação.",
  job_inexistente: "Impressão não encontrada.",
  job_nao_reservado: "Esta impressão não está reservada para este agente.",
  job_cancelado: "Esta impressão foi cancelada.",
  muitas_tentativas: "Muitas tentativas. Aguarde antes de tentar novamente.",
  payload_grande: "Requisição grande demais.",
  metodo_nao_permitido: "Método não permitido.",
  nao_encontrado: "Rota não encontrada.",
  erro_interno: "Erro interno.",
};

// ---------------------------------------------------------------------------
// Tipos e erros
// ---------------------------------------------------------------------------
type Json = Record<string, unknown>;

class ErroHttp extends Error {
  status: number;
  erro: string;
  extra: Json;
  constructor(status: number, erro: string, extra: Json = {}) {
    super(erro);
    this.status = status;
    this.erro = erro;
    this.extra = extra;
  }
}

// Erro inesperado (RPC ausente, falha de infraestrutura, resposta fora do contrato, config ausente).
// Nunca expõe detalhe ao cliente: vira 500 genérico.
class ErroInterno extends Error {
  motivo: string;
  constructor(motivo: string) {
    super(motivo);
    this.motivo = motivo;
  }
}

interface Contexto {
  req: Request;
  requestId: string;
  ip: string | null; // IP normalizado (só para rate limit/auditoria; nunca autoridade)
  ipChave: string; // IP (ou /64 no IPv6) usado na chave de rate limit
  agenteId: string | null; // preenchido só depois que o banco autenticou o agente
  dbCodigo: string | null; // código do erro de RPC (nunca a mensagem) para log seguro
}

interface Rota {
  nome: string;
  metodo: "GET" | "POST";
  executar: (ctx: Contexto) => Promise<Response>;
}

// ---------------------------------------------------------------------------
// Cliente Supabase (service_role) — só aqui dentro, como Secret do Supabase
// ---------------------------------------------------------------------------
let _db: ReturnType<typeof createClient> | null = null;
let _chaveServico: string | null = null;

function obterDb() {
  if (_db) return _db;
  const url = Deno.env.get("SUPABASE_URL");
  const chave = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !chave) {
    // loga só os NOMES ausentes, nunca valores
    const ausentes = [!url ? "SUPABASE_URL" : null, !chave ? "SUPABASE_SERVICE_ROLE_KEY" : null].filter(Boolean);
    console.error(JSON.stringify({ evento: "config_ausente", variaveis: ausentes }));
    throw new ErroInterno("config_ausente");
  }
  _chaveServico = chave;
  _db = createClient(url, chave, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
  return _db;
}

// Aviso na inicialização (só nomes), para o deploy mal configurado aparecer cedo nos logs.
if (!Deno.env.get("SUPABASE_URL") || !Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")) {
  console.error(JSON.stringify({ evento: "config_ausente_na_inicializacao", servico: SERVICO }));
}

// ---------------------------------------------------------------------------
// Criptografia (Web Crypto) — nunca Math.random
// ---------------------------------------------------------------------------
const enc = new TextEncoder();

function paraHex(buf: ArrayBuffer): string {
  const b = new Uint8Array(buf);
  let s = "";
  for (let i = 0; i < b.length; i++) s += b[i].toString(16).padStart(2, "0");
  return s;
}

async function sha256Hex(texto: string): Promise<string> {
  return paraHex(await crypto.subtle.digest("SHA-256", enc.encode(texto)));
}

function paraBase64Url(bytes: Uint8Array): string {
  let s = "";
  for (let i = 0; i < bytes.length; i++) s += String.fromCharCode(bytes[i]);
  return btoa(s).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "");
}

// 32 bytes (256 bits) do CSPRNG do runtime. O segredo em claro só vive nesta variável local e na
// resposta ao agente; nunca é gravado nem logado.
function gerarSegredo(): string {
  const bytes = new Uint8Array(32);
  crypto.getRandomValues(bytes);
  const segredo = paraBase64Url(bytes);
  bytes.fill(0);
  if (!RE_SEGREDO.test(segredo)) throw new ErroInterno("segredo_formato");
  return segredo;
}

// HMAC-SHA256 do (prefixo + origem), usando a própria SERVICE_ROLE como chave: o IP nunca vai em claro
// para a tabela de rate limit e a chave não é reversível por quem apenas lê o banco. Não é um secret novo.
let _hmacKey: CryptoKey | null = null;
async function hashDeOrigem(texto: string): Promise<string> {
  if (!_hmacKey) {
    obterDb(); // garante _chaveServico
    if (!_chaveServico) throw new ErroInterno("config_ausente");
    _hmacKey = await crypto.subtle.importKey("raw", enc.encode(_chaveServico), { name: "HMAC", hash: "SHA-256" }, false, ["sign"]);
  }
  return paraHex(await crypto.subtle.sign("HMAC", _hmacKey, enc.encode(texto)));
}

// ---------------------------------------------------------------------------
// IP de origem (somente rate limit/auditoria; nunca autoridade de tenant)
// ---------------------------------------------------------------------------
function parseIPv4(s: string): number[] | null {
  const m = /^(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})$/.exec(s);
  if (!m) return null;
  const p = [Number(m[1]), Number(m[2]), Number(m[3]), Number(m[4])];
  return p.every((n) => n >= 0 && n <= 255) ? p : null;
}

// Expande IPv6 para 8 grupos de 16 bits (hex minúsculo, sem zeros à esquerda removidos: 4 dígitos).
function expandirIPv6(s: string): string[] | null {
  if (s.length > 45 || s.includes("%")) return null;
  const dbl = s.indexOf("::");
  if (dbl !== s.lastIndexOf("::")) return null;
  const separar = (t: string) => (t === "" ? [] : t.split(":"));
  let cabeca = separar(dbl >= 0 ? s.slice(0, dbl) : s);
  let cauda = dbl >= 0 ? separar(s.slice(dbl + 2)) : [];
  // sufixo IPv4 embutido (::ffff:1.2.3.4)
  const lista = dbl >= 0 ? cauda : cabeca;
  if (lista.length > 0 && lista[lista.length - 1].includes(".")) {
    const v4 = parseIPv4(lista[lista.length - 1]);
    if (!v4) return null;
    lista.splice(lista.length - 1, 1, ((v4[0] << 8) | v4[1]).toString(16), ((v4[2] << 8) | v4[3]).toString(16));
    if (dbl >= 0) cauda = lista; else cabeca = lista;
  }
  const grupos = dbl >= 0
    ? [...cabeca, ...Array(8 - cabeca.length - cauda.length).fill("0"), ...cauda]
    : cabeca;
  if (dbl >= 0 && cabeca.length + cauda.length > 7) return null;
  if (grupos.length !== 8) return null;
  if (!grupos.every((g) => /^[0-9a-fA-F]{1,4}$/.test(g))) return null;
  return grupos.map((g) => g.toLowerCase().padStart(4, "0"));
}

function obterIp(req: Request): { ip: string | null; chave: string } {
  const bruto = req.headers.get("cf-connecting-ip") ?? req.headers.get("x-real-ip") ?? req.headers.get("x-forwarded-for");
  if (!bruto) return { ip: null, chave: "desconhecido" };
  const primeiro = bruto.slice(0, 200).split(",")[0].trim(); // só o primeiro da lista
  const v4 = parseIPv4(primeiro);
  if (v4) {
    const ip = v4.join(".");
    return { ip, chave: ip };
  }
  const g = expandirIPv6(primeiro);
  if (g) {
    // IPv4 mapeado (::ffff:a.b.c.d) vira IPv4
    if (g.slice(0, 5).every((x) => x === "0000") && g[5] === "ffff") {
      const a = parseInt(g[6], 16), b = parseInt(g[7], 16);
      const ip = `${a >> 8}.${a & 255}.${b >> 8}.${b & 255}`;
      return { ip, chave: ip };
    }
    return { ip: g.join(":"), chave: g.slice(0, 4).join(":") + "::/64" }; // rate limit por /64
  }
  return { ip: null, chave: "desconhecido" };
}

// ---------------------------------------------------------------------------
// Respostas HTTP (sem CORS; nunca cacheável; nunca stack/SQL)
// ---------------------------------------------------------------------------
const CABECALHOS_BASE: Record<string, string> = {
  "Content-Type": "application/json; charset=utf-8",
  "Cache-Control": "no-store",
  "X-Content-Type-Options": "nosniff",
};

function resposta(ctx: Contexto, status: number, corpo: Json, extras: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(corpo), {
    status,
    headers: { ...CABECALHOS_BASE, "X-Request-Id": ctx.requestId, ...extras },
  });
}

function respostaErro(ctx: Contexto, e: ErroHttp): Response {
  const extras: Record<string, string> = {};
  const corpo: Json = { ok: false, erro: e.erro, mensagem: MENSAGENS[e.erro] ?? MENSAGENS.erro_interno, ...e.extra, request_id: ctx.requestId };
  if (e.status === 429 && typeof e.extra.retry_apos_segundos === "number") extras["Retry-After"] = String(e.extra.retry_apos_segundos);
  if (e.status === 405 && typeof e.extra.permitido === "string") extras["Allow"] = e.extra.permitido;
  return resposta(ctx, e.status, corpo, extras);
}

function ok(ctx: Contexto, corpo: Json): Response {
  return resposta(ctx, 200, { ok: true, ...corpo, request_id: ctx.requestId });
}

// ---------------------------------------------------------------------------
// Leitura segura do corpo (limite explícito, mesmo sem Content-Length)
// ---------------------------------------------------------------------------
async function lerJson(req: Request, max: number): Promise<Json> {
  const tipo = req.headers.get("content-type") ?? "";
  if (!/^application\/json\s*(;|$)/i.test(tipo)) throw new ErroHttp(400, "dados_invalidos", { campo: "content-type" });

  const cl = req.headers.get("content-length");
  if (cl !== null) {
    const n = Number(cl);
    if (!Number.isFinite(n) || n < 0) throw new ErroHttp(400, "dados_invalidos");
    if (n > max) throw new ErroHttp(413, "payload_grande"); // antes de ler qualquer byte
  }
  if (!req.body) throw new ErroHttp(400, "dados_invalidos");

  const leitor = req.body.getReader();
  const partes: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await leitor.read();
    if (done) break;
    total += value.byteLength;
    if (total > max) {
      try { await leitor.cancel(); } catch { /* ignora */ }
      throw new ErroHttp(413, "payload_grande");
    }
    partes.push(value);
  }
  const bytes = new Uint8Array(total);
  let pos = 0;
  for (const p of partes) { bytes.set(p, pos); pos += p.byteLength; }

  let texto: string;
  try { texto = new TextDecoder("utf-8", { fatal: true }).decode(bytes); } catch { throw new ErroHttp(400, "dados_invalidos"); }
  let valor: unknown;
  try { valor = JSON.parse(texto); } catch { throw new ErroHttp(400, "dados_invalidos"); }
  if (typeof valor !== "object" || valor === null || Array.isArray(valor)) throw new ErroHttp(400, "dados_invalidos");
  return valor as Json;
}

// ---------------------------------------------------------------------------
// Validação estrutural dos campos (as regras de verdade ficam no banco)
// ---------------------------------------------------------------------------
function validarCodigo(v: unknown): string {
  if (typeof v !== "string" || !RE_CODIGO_BRUTO.test(v)) throw new ErroHttp(400, "codigo_invalido");
  return v;
}

function validarInstalacao(v: unknown): string {
  if (typeof v !== "string") throw new ErroHttp(400, "dados_invalidos", { campo: "identificador_instalacao" });
  const t = v.trim();
  if (!RE_INSTALACAO.test(t)) throw new ErroHttp(400, "dados_invalidos", { campo: "identificador_instalacao" });
  return t;
}

function textoInformativo(v: unknown, campo: string): string | null {
  if (v === undefined || v === null) return null;
  if (typeof v !== "string" || v.length > MAX_TEXTO_INFORMATIVO) throw new ErroHttp(400, "dados_invalidos", { campo });
  return v;
}

// ---------------------------------------------------------------------------
// Token do agente: Authorization: Bearer fpa_<agente_id>.<segredo>
// ---------------------------------------------------------------------------
async function autenticarToken(req: Request): Promise<{ agenteId: string; hash: string }> {
  const h = req.headers.get("authorization");
  if (!h || h.length > MAX_HEADER_AUTORIZACAO) throw new ErroHttp(401, "credencial_invalida");
  const m = /^Bearer[ \t]+(\S+)$/i.exec(h);
  const t = m ? RE_TOKEN.exec(m[1]) : null;
  if (!t || !RE_UUID.test(t[1])) throw new ErroHttp(401, "credencial_invalida");
  // a decisão final (hash confere? revogado? instalação? empresa?) é do banco
  return { agenteId: t[1].toLowerCase(), hash: await sha256Hex(t[2]) };
}

// ---------------------------------------------------------------------------
// RPCs service_role (nomes de parâmetros EXATOS das Migrations 030 e 033)
// ---------------------------------------------------------------------------
async function rpc(ctx: Contexto, nome: string, args: Json): Promise<Json> {
  const db = obterDb();
  const { data, error } = await db.rpc(nome, args).abortSignal(AbortSignal.timeout(TIMEOUT_RPC_MS));
  if (error) {
    ctx.dbCodigo = typeof error.code === "string" ? error.code : "desconhecido"; // nunca a mensagem (pode trazer SQL)
    throw new ErroInterno("rpc_erro");
  }
  if (data === null || typeof data !== "object" || Array.isArray(data)) throw new ErroInterno("rpc_resposta");
  return data as Json;
}

// Consome uma tentativa do rate limit; 429 quando passa do limite. Chave: <prefixo>:<hmac(prefixo:origem)[0..32]>
async function limitar(ctx: Contexto, prefixo: keyof typeof LIMITES): Promise<void> {
  const cfg = LIMITES[prefixo];
  const hash = (await hashDeOrigem(`${prefixo}:${ctx.ipChave}`)).slice(0, 32);
  const r = await rpc(ctx, "impressao_limite_consumir", {
    p_chave: `${prefixo}:${hash}`,
    p_max: cfg.max,
    p_janela_segundos: cfg.janela,
  });
  if (r.ok !== true || typeof r.permitido !== "boolean") throw new ErroInterno("limite_resposta");
  if (!r.permitido) {
    const retry = typeof r.retry_apos_segundos === "number" && r.retry_apos_segundos > 0 ? Math.ceil(r.retry_apos_segundos) : cfg.janela;
    throw new ErroHttp(429, "muitas_tentativas", { retry_apos_segundos: retry });
  }
}

// Chamada autenticada de agente: a RPC é a autoridade. Credencial recusada conta no limite de falhas.
async function chamarComoAgente(
  ctx: Contexto,
  auth: { agenteId: string },
  nome: string,
  args: Json,
  negocioPermitido: ReadonlySet<string>,
): Promise<Json> {
  const r = await rpc(ctx, nome, args);
  if (r.ok === true) {
    ctx.agenteId = auth.agenteId; // autenticado pelo banco: pode aparecer no log
    return r;
  }
  const erro = typeof r.erro === "string" ? r.erro : "";
  if (ERROS_CREDENCIAL.has(erro)) {
    try {
      await limitar(ctx, "auth_fail");
    } catch (e) {
      if (e instanceof ErroHttp && e.status === 429) throw e; // origem insistindo com credencial ruim
      // falha do próprio limitador não troca o 401 por 500
    }
    throw new ErroHttp(401, erro);
  }
  if (negocioPermitido.has(erro)) throw new ErroHttp(400, erro);
  throw new ErroInterno("rpc_erro_desconhecido");
}

const NEGOCIO_HEARTBEAT: ReadonlySet<string> = new Set(["dados_invalidos"]);
const NEGOCIO_SYNC: ReadonlySet<string> = new Set(["dados_invalidos", "payload_invalido", "limite_excedido", "limite_impressoras_estacao"]);
const NEGOCIO_RENEW: ReadonlySet<string> = new Set([]); // o novo hash é gerado aqui: qualquer recusa de formato é bug nosso (500)
const NEGOCIO_UNLINK: ReadonlySet<string> = new Set(["dados_invalidos"]);
const NEGOCIO_JOBS_CLAIM: ReadonlySet<string> = new Set(["dados_invalidos"]);
const NEGOCIO_JOBS_FINALIZAR: ReadonlySet<string> = new Set(["dados_invalidos", "job_inexistente", "job_nao_reservado", "job_cancelado"]);

// ---------------------------------------------------------------------------
// Helpers de saída (whitelist: nada do que a RPC devolver além disto chega ao agente)
// ---------------------------------------------------------------------------
const str = (v: unknown): string | null => (typeof v === "string" ? v : null);
const num = (v: unknown): number | null => (typeof v === "number" && Number.isFinite(v) ? v : null);

function montarToken(agenteId: unknown, segredo: string): string {
  if (typeof agenteId !== "string" || !RE_UUID.test(agenteId)) throw new ErroInterno("agente_id_resposta");
  return `fpa_${agenteId.toLowerCase()}.${segredo}`;
}

// ---------------------------------------------------------------------------
// Rotas
// ---------------------------------------------------------------------------
async function rotaHealth(ctx: Contexto): Promise<Response> {
  return resposta(ctx, 200, { ok: true, servico: SERVICO });
}

// POST /pair/verify  { codigo }
async function rotaPairVerify(ctx: Contexto): Promise<Response> {
  const body = await lerJson(ctx.req, LIMITE_BODY.pair_verify);
  const codigo = validarCodigo(body.codigo);
  await limitar(ctx, "pair_verify"); // antes de qualquer tentativa no banco

  const r = await rpc(ctx, "impressao_agente_pareamento_verificar", { p_codigo: codigo });
  if (r.ok === true) {
    return ok(ctx, {
      empresa_nome: str(r.empresa_nome),
      estacao_nome: str(r.estacao_nome),
      reinstalacao: r.reinstalacao === true,
      expira_em: str(r.expira_em),
    });
  }
  const erro = typeof r.erro === "string" ? r.erro : "";
  if (ERROS_CODIGO.has(erro)) throw new ErroHttp(400, "codigo_invalido"); // sem diferenciar expirado/usado/inexistente
  throw new ErroInterno("rpc_erro_desconhecido");
}

// POST /pair/confirm  { codigo, identificador_instalacao, nome_computador?, sistema_operacional?, versao_agente? }
async function rotaPairConfirm(ctx: Contexto): Promise<Response> {
  const body = await lerJson(ctx.req, LIMITE_BODY.pair_confirm);
  const codigo = validarCodigo(body.codigo);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const nomeComputador = textoInformativo(body.nome_computador, "nome_computador");
  const sistema = textoInformativo(body.sistema_operacional, "sistema_operacional");
  const versao = textoInformativo(body.versao_agente, "versao_agente");
  await limitar(ctx, "pair_confirm");

  // Credencial nova: segredo aleatório (só em memória) + hash (única coisa enviada ao banco)
  const segredo = gerarSegredo();
  const hash = await sha256Hex(segredo);

  const r = await rpc(ctx, "impressao_agente_parear", {
    p_codigo: codigo,
    p_credencial_hash: hash,
    p_instalacao: instalacao,
    p_nome_computador: nomeComputador,
    p_sistema: sistema,
    p_versao: versao,
    p_ip: ctx.ip,
  });

  if (r.ok === true) {
    const token = montarToken(r.agente_id, segredo); // devolvido UMA única vez, só aqui
    ctx.agenteId = String(r.agente_id).toLowerCase();
    const lim = (typeof r.limites === "object" && r.limites !== null ? r.limites : {}) as Json;
    return ok(ctx, {
      token,
      empresa_nome: str(r.empresa_nome),
      estacao_nome: str(r.estacao_nome),
      reinstalacao: r.reinstalacao === true,
      heartbeat_segundos: num(r.heartbeat_segundos),
      sincronizar_agora: r.sincronizar_agora === true,
      limites: {
        impressoras_sync_max: num(lim.impressoras_sync_max),
        payload_max_bytes: num(lim.payload_max_bytes),
      },
    });
  }
  // falha: o segredo gerado é descartado (nunca saiu desta função)
  const erro = typeof r.erro === "string" ? r.erro : "";
  if (ERROS_CODIGO.has(erro)) throw new ErroHttp(400, "codigo_invalido");
  if (erro === "instalacao_ja_vinculada" || erro === "limite_estacoes" || erro === "conflito" || erro === "dados_invalidos") {
    throw new ErroHttp(400, erro);
  }
  throw new ErroInterno("rpc_erro_desconhecido");
}

// POST /agent/heartbeat  { identificador_instalacao, versao_agente? }
// (a RPC de heartbeat da Migration 030 só aceita a versão; nome_computador/sistema_operacional são
//  gravados no pareamento e na sincronização — se vierem aqui, são ignorados)
async function rotaHeartbeat(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.heartbeat);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const versao = textoInformativo(body.versao_agente, "versao_agente");

  const r = await chamarComoAgente(ctx, auth, "impressao_agente_heartbeat", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_versao: versao,
    p_ip: ctx.ip,
  }, NEGOCIO_HEARTBEAT);

  return ok(ctx, {
    estacao_nome: str(r.estacao_nome),
    heartbeat_segundos: num(r.heartbeat_segundos),
    sincronizar_agora: r.sincronizar_agora === true,
    renovar_credencial: r.renovar_credencial === true,
    usou_credencial_anterior: r.usou_credencial_anterior === true,
    hora_servidor: str(r.hora_servidor),
  });
}

// POST /agent/sync  { identificador_instalacao, impressoras: [...], versao_agente?, nome_computador?, sistema_operacional? }
async function rotaSync(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.sync);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const versao = textoInformativo(body.versao_agente, "versao_agente");
  const nomeComputador = textoInformativo(body.nome_computador, "nome_computador");
  const sistema = textoInformativo(body.sistema_operacional, "sistema_operacional");

  const lista = body.impressoras;
  if (!Array.isArray(lista)) throw new ErroHttp(400, "payload_invalido", { campo: "impressoras" });
  if (lista.length > MAX_IMPRESSORAS) throw new ErroHttp(400, "limite_excedido", { campo: "impressoras" });
  for (const item of lista) {
    if (typeof item !== "object" || item === null || Array.isArray(item)) {
      throw new ErroHttp(400, "payload_invalido", { campo: "impressoras" });
    }
  }
  // Lista vazia é válida (varredura completa sem impressoras): segue para o banco. Os itens vão SEM alteração;
  // a normalização/limites de conexao, status, ip, porta, nome e identificador são do banco.

  const r = await chamarComoAgente(ctx, auth, "impressao_agente_sincronizar", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_impressoras: lista,
    p_versao: versao,
    p_nome_computador: nomeComputador,
    p_sistema: sistema,
    p_ip: ctx.ip,
  }, NEGOCIO_SYNC);

  return ok(ctx, {
    recebidas: num(r.recebidas),
    validas: num(r.validas),
    rejeitadas: num(r.rejeitadas),
    novas: num(r.novas),
    alteradas: num(r.alteradas),
    desativadas: num(r.desativadas),
    ativas: num(r.ativas),
  });
}

// POST /agent/renew  { identificador_instalacao }
async function rotaRenew(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.renew);
  const instalacao = validarInstalacao(body.identificador_instalacao);

  const novoSegredo = gerarSegredo();
  const novoHash = await sha256Hex(novoSegredo);

  const r = await chamarComoAgente(ctx, auth, "impressao_agente_renovar", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_nova_credencial_hash: novoHash,
    p_ip: ctx.ip,
  }, NEGOCIO_RENEW);
  // (se a RPC recusou, chamarComoAgente já lançou: o novo segredo nunca sai desta função)

  return ok(ctx, {
    token: `fpa_${auth.agenteId}.${novoSegredo}`, // mesmo agente_id, segredo novo; devolvido uma única vez
    graca_segundos: num(r.graca_segundos),
  });
}

// POST /agent/unlink  { identificador_instalacao }
async function rotaUnlink(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.unlink);
  const instalacao = validarInstalacao(body.identificador_instalacao);

  await chamarComoAgente(ctx, auth, "impressao_agente_desvincular", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_ip: ctx.ip,
  }, NEGOCIO_UNLINK);

  return ok(ctx, {});
}

// ---------------------------------------------------------------------------
// FASE C — FILA DE IMPRESSÃO
// A empresa e a estação NUNCA vêm do corpo: saem da credencial, dentro das RPCs da Migration 033.
// ---------------------------------------------------------------------------
function inteiroEntre(v: unknown, min: number, max: number, padrao: number, campo: string): number {
  if (v === undefined || v === null) return padrao;
  if (typeof v !== "number" || !Number.isInteger(v) || v < min || v > max) throw new ErroHttp(400, "dados_invalidos", { campo });
  return v;
}

function validarJobId(v: unknown): string {
  if (typeof v !== "string" || !RE_UUID.test(v)) throw new ErroHttp(400, "dados_invalidos", { campo: "job_id" });
  return v.toLowerCase();
}

// Whitelist do que o agente recebe de cada job (nada além disto sai desta função). Job fora do contrato é descartado
// (a reserva vence e o banco o devolve à fila).
function montarJobs(bruto: unknown): Json[] {
  if (!Array.isArray(bruto)) return [];
  const saida: Json[] = [];
  for (const j of bruto) {
    if (typeof j !== "object" || j === null || Array.isArray(j)) continue;
    const o = j as Json;
    const imp = o.impressora;
    if (typeof o.id !== "string" || !RE_UUID.test(o.id)) continue;
    if (typeof o.payload !== "object" || o.payload === null || Array.isArray(o.payload)) continue;
    if (typeof imp !== "object" || imp === null || Array.isArray(imp)) continue;
    const i = imp as Json;
    if (str(i.nome) === null && str(i.identificador) === null) continue;
    saida.push({
      id: o.id.toLowerCase(),
      destino: str(o.destino),
      tipo: str(o.tipo),
      titulo: str(o.titulo),
      tentativa: num(o.tentativa),
      max_tentativas: num(o.max_tentativas),
      criado_em: str(o.criado_em),
      reserva_segundos: num(o.reserva_segundos),
      payload: o.payload as Json,
      impressora: {
        id: str(i.id),
        nome: str(i.nome),
        identificador: str(i.identificador),
        conexao: str(i.conexao),
        porta_windows: str(i.porta_windows),
      },
    });
  }
  return saida;
}

const dormir = (ms: number) => new Promise<void>((r) => setTimeout(r, ms));

// POST /agent/jobs/claim  { identificador_instalacao, limite?, espera_segundos? }
async function rotaJobsClaim(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.jobs_claim);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const limite = inteiroEntre(body.limite, 1, 5, JOBS_LIMITE_PADRAO, "limite");
  const espera = inteiroEntre(body.espera_segundos, 0, JOBS_ESPERA_MAX_SEGUNDOS, 0, "espera_segundos");
  await limitar(ctx, "job_claim");

  const fim = Date.now() + espera * 1000;
  for (;;) {
    const r = await chamarComoAgente(ctx, auth, "impressao_agente_jobs_reservar", {
      p_agente_id: auth.agenteId,
      p_credencial_hash: auth.hash,
      p_instalacao: instalacao,
      p_limite: limite,
      p_ip: ctx.ip,
    }, NEGOCIO_JOBS_CLAIM);
    const jobs = montarJobs(r.jobs);
    if (jobs.length > 0 || Date.now() + JOBS_INTERVALO_CONSULTA_MS >= fim) {
      return ok(ctx, { jobs, hora_servidor: str(r.hora_servidor) });
    }
    await dormir(JOBS_INTERVALO_CONSULTA_MS);
  }
}

// POST /agent/jobs/complete  { identificador_instalacao, job_id }
async function rotaJobsComplete(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.jobs_complete);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const jobId = validarJobId(body.job_id);

  const r = await chamarComoAgente(ctx, auth, "impressao_agente_job_concluir", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_job_id: jobId,
    p_ip: ctx.ip,
  }, NEGOCIO_JOBS_FINALIZAR);

  return ok(ctx, { status: str(r.status), ja_confirmado: r.ja_confirmado === true });
}

// POST /agent/jobs/fail  { identificador_instalacao, job_id, erro_codigo, erro_mensagem?, definitivo? }
async function rotaJobsFail(ctx: Contexto): Promise<Response> {
  const auth = await autenticarToken(ctx.req);
  const body = await lerJson(ctx.req, LIMITE_BODY.jobs_fail);
  const instalacao = validarInstalacao(body.identificador_instalacao);
  const jobId = validarJobId(body.job_id);
  const codigo = body.erro_codigo;
  if (typeof codigo !== "string" || codigo.length < 1 || codigo.length > MAX_ERRO_CODIGO) {
    throw new ErroHttp(400, "dados_invalidos", { campo: "erro_codigo" });
  }
  const mensagem = body.erro_mensagem;
  if (mensagem !== undefined && mensagem !== null && (typeof mensagem !== "string" || mensagem.length > MAX_ERRO_MENSAGEM)) {
    throw new ErroHttp(400, "dados_invalidos", { campo: "erro_mensagem" });
  }
  if (body.definitivo !== undefined && typeof body.definitivo !== "boolean") {
    throw new ErroHttp(400, "dados_invalidos", { campo: "definitivo" });
  }

  const r = await chamarComoAgente(ctx, auth, "impressao_agente_job_falhar", {
    p_agente_id: auth.agenteId,
    p_credencial_hash: auth.hash,
    p_instalacao: instalacao,
    p_job_id: jobId,
    p_erro_codigo: codigo,
    p_erro_mensagem: typeof mensagem === "string" ? mensagem : null,
    p_definitivo: body.definitivo === true,
    p_ip: ctx.ip,
  }, NEGOCIO_JOBS_FINALIZAR);

  return ok(ctx, { status: str(r.status), tentativas: num(r.tentativas), max_tentativas: num(r.max_tentativas) });
}

const ROTAS = new Map<string, Rota>([
  ["/health", { nome: "health", metodo: "GET", executar: rotaHealth }],
  ["/pair/verify", { nome: "pair_verify", metodo: "POST", executar: rotaPairVerify }],
  ["/pair/confirm", { nome: "pair_confirm", metodo: "POST", executar: rotaPairConfirm }],
  ["/agent/heartbeat", { nome: "heartbeat", metodo: "POST", executar: rotaHeartbeat }],
  ["/agent/sync", { nome: "sync", metodo: "POST", executar: rotaSync }],
  ["/agent/renew", { nome: "renew", metodo: "POST", executar: rotaRenew }],
  ["/agent/unlink", { nome: "unlink", metodo: "POST", executar: rotaUnlink }],
  ["/agent/jobs/claim", { nome: "jobs_claim", metodo: "POST", executar: rotaJobsClaim }],
  ["/agent/jobs/complete", { nome: "jobs_complete", metodo: "POST", executar: rotaJobsComplete }],
  ["/agent/jobs/fail", { nome: "jobs_fail", metodo: "POST", executar: rotaJobsFail }],
]);

// ---------------------------------------------------------------------------
// Entrada
// ---------------------------------------------------------------------------
// O pathname chega como /florest-print-agent/<rota> (às vezes com /functions/v1 na frente).
function normalizarCaminho(pathname: string): string {
  let p = pathname.replace(/^\/functions\/v1(?=\/|$)/, "").replace(/^\/florest-print-agent(?=\/|$)/, "");
  if (p.length > 1) p = p.replace(/\/+$/, "");
  return p === "" ? "/" : p;
}

function obterRequestId(req: Request): string {
  const recebido = req.headers.get("x-request-id");
  return recebido && RE_REQUEST_ID.test(recebido) ? recebido : crypto.randomUUID();
}

export async function handler(req: Request): Promise<Response> {
  const inicio = performance.now();
  const { ip, chave } = obterIp(req);
  const ctx: Contexto = { req, requestId: obterRequestId(req), ip, ipChave: chave, agenteId: null, dbCodigo: null };
  const caminho = normalizarCaminho(new URL(req.url).pathname);
  const rota = ROTAS.get(caminho);
  let resposta_: Response;
  let resultado = "ok";

  try {
    if (!rota) {
      throw new ErroHttp(404, "nao_encontrado");
    }
    if (req.method !== rota.metodo) {
      throw new ErroHttp(405, "metodo_nao_permitido", { permitido: rota.metodo });
    }
    resposta_ = await rota.executar(ctx);
  } catch (e) {
    if (e instanceof ErroHttp) {
      resultado = e.erro;
      resposta_ = respostaErro(ctx, e);
    } else {
      // inesperado: 500 genérico; log só com tipo/motivo/código de RPC (nunca mensagem, SQL ou stack)
      resultado = "erro_interno";
      console.error(JSON.stringify({
        evento: "erro_interno",
        request_id: ctx.requestId,
        rota: rota?.nome ?? "desconhecida",
        motivo: e instanceof ErroInterno ? e.motivo : "excecao",
        tipo: e instanceof Error ? e.name : "desconhecido",
        db_codigo: ctx.dbCodigo,
      }));
      resposta_ = respostaErro(ctx, new ErroHttp(500, "erro_interno"));
    }
  }

  // log de acesso: rota, status, duração, request_id, agente (só se autenticado pelo banco) e resultado genérico
  console.log(JSON.stringify({
    evento: "req",
    request_id: ctx.requestId,
    rota: rota?.nome ?? "desconhecida",
    metodo: req.method,
    status: resposta_.status,
    ms: Math.round(performance.now() - inicio),
    agente_id: ctx.agenteId,
    resultado,
  }));
  return resposta_;
}

Deno.serve(handler);

