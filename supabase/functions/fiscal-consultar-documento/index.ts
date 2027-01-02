// =====================================================================
// Florest ERP (DistGestor) — Edge Function "fiscal-consultar-documento"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// Arquivos da pasta (copiar TODOS): index.ts, dadosjah.ts (cópia idêntica à de fiscal-emitir-documento),
// chave.ts (cópia idêntica), consulta.ts, xml_nfe.ts.
// Depende da Migration 37 (e da 36 rev.3). NÃO IMPLANTADA: aguarda autorização.
//
// O QUE FAZ — consulta a situação fiscal de uma NFC-e que ficou bloqueada ("situação desconhecida") ou que foi
// autorizada sem XML, e concilia o resultado SEM emitir outra nota:
//   1. JWT do usuário -> perfil (RLS) -> módulo fiscal (proprietário ativo OU módulo "fiscal"); empresa_id nunca vem do corpo.
//   2. Contrato de integração (secret DADOSJAH_CONSULTA_CONTRATO). SEM contrato válido => 503 "integracao_pendente" e
//      NENHUMA chamada à Dados Jah (os endpoints de consulta ainda não foram confirmados na documentação oficial).
//   3. RPC fiscal_consulta_iniciar (cliente do usuário/RLS): valida empresa ativa, documento, status, limite diário e
//      adquire o lease (uma consulta por vez). Devolve o contexto (nº, série, cNF, ambiente, chaves candidatas...).
//   4. Plano (consulta.ts/planejarConsultas): falha de transporte/HTTP => SEFAZ DIRETA primeiro (uma por chave candidata),
//      depois a Dados Jah por idExternal; resposta 2xx sem prova fiscal => idExternal primeiro. Para ao achar a nota.
//   5. Cada resposta é interpretada de forma CONSERVADORA (interpretarConsulta) e registrada no histórico append-only
//      (fiscal_consulta_registrar — só service_role; o banco revalida as invariantes). Ausência de resultado NÃO é
//      prova de inexistência; "não encontrada" só vale na consulta direta com cStat 217 e é só um dos requisitos para liberar.
//   6. Autorização comprovada + identidade conferida (chave, CNPJ, série, número, cNF, ambiente, XML) =>
//      fiscal_consulta_conciliar atualiza o documento EXISTENTE (chave, protocolo, XML/DANFE quando houver). Nunca reemite.
//      Identidade divergente => NÃO concilia, grava alerta. Sem XML => documento fica "autorizada" com xml_pendente.
//   7. Responde ao front com resultado, mensagem em português claro, histórico e elegibilidade de liberação.
// A liberação para reenvio NÃO acontece aqui: é fiscal_liberar_tentativa (banco), só com evidência registrada.
//
// MIGRATION 44 — MODO SERVIDOR (ciclo automático da contingência): chamada pela Edge fiscal-contingencia com o cabeçalho
//   x-florest-cron-secret (= secret FISCAL_CTG_CRON_SECRET, mín. 24 caracteres, comparação em tempo constante) e empresa_id no corpo.
//   Só aceita documento que tem NFC-e de contingência em "resultado_desconhecido" nessa empresa (conferido no banco). Usa
//   fiscal_consulta_iniciar_srv (mesmas regras de fiscal_consulta_iniciar, sem sessão de usuário), registra a consulta SEM usuário
//   e NÃO avalia a liberação aqui (quem decide é o banco, em fiscal_ctg_auto_pos_consulta). O modo do usuário NÃO muda.
//
// SEGURANÇA: token da Dados Jah é o do USUÁRIO DA EMPRESA (nunca o de Sistema); nada de token/corpo bruto em log;
// só HTTPS e só o host de DADOSJAH_BASE_URL (ou links assinados *.amazonaws.com / *.dadosjah.com.br para baixar XML/PDF).
// =====================================================================
import {
  criarClienteAdmin,
  criarClienteUsuario,
  decideCors,
  DADOSJAH_BASE_URL,
  jsonResponse,
  logFiscal,
  obterSegredoVault,
  origensPermitidasEnv,
  CODIGO_UF,
  somenteDigitos,
  sanitizarCorpoDiagnostico,
} from "./dadosjah.ts";
import { chaveValida } from "./chave.ts";
import {
  interpretarConsulta,
  lerContrato,
  montarRequisicao,
  normalizarResposta,
  planejarConsultas,
  type ClasseConsulta,
  type ContratoConsulta,
  type Interpretacao,
  type OrigemConsulta,
  type RespostaNormalizada,
} from "./consulta.ts";
import { divergenciasDoXml, lerIdentidadeXml } from "./xml_nfe.ts";

async function igualSeguro(a: string, b: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([crypto.subtle.digest("SHA-256", enc.encode(a)), crypto.subtle.digest("SHA-256", enc.encode(b))]);
  const va = new Uint8Array(ha), vb = new Uint8Array(hb);
  let d = 0; for (let i = 0; i < va.length; i++) d |= va[i] ^ vb[i];
  return d === 0;
}

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TIMEOUT_CONSULTA_MS = 30_000;
const TAMANHO_MAXIMO_RESPOSTA = 3_000_000;
const HOSTS_ARQUIVO_PERMITIDOS = [/\.amazonaws\.com$/i, /\.dadosjah\.com\.br$/i, /^dadosjah\.com\.br$/i];

// ---------------------------------------------------------------------
// Token do usuário da empresa (mesmo caminho de fiscal-emitir-documento; nunca o token de Sistema).
// ---------------------------------------------------------------------
async function obterTokenUsuario(admin: ClienteAdmin, empresaId: string): Promise<string | null> {
  const { data: cred, error } = await admin
    .from("fiscal_credenciais")
    .select("dadosjah_email, dadosjah_password_secret_id, dadosjah_token, dadosjah_token_expires_at")
    .eq("empresa_id", empresaId)
    .maybeSingle();
  if (error || !cred?.dadosjah_email || !cred?.dadosjah_password_secret_id) return null;
  const aindaValido = cred.dadosjah_token && cred.dadosjah_token_expires_at &&
    new Date(cred.dadosjah_token_expires_at).getTime() - 60_000 > Date.now();
  if (aindaValido) return cred.dadosjah_token as string;
  const senha = await obterSegredoVault(admin, cred.dadosjah_password_secret_id as string);
  if (!senha) return null;
  const resp = await fetch(`${DADOSJAH_BASE_URL}/auth/user/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify({ email: cred.dadosjah_email, password: senha }),
  });
  if (!resp.ok) return null;
  const json = await resp.json().catch(() => null);
  const token = json?.data?.accessToken;
  if (!token) return null;
  await admin.from("fiscal_credenciais")
    .update({ dadosjah_token: token, dadosjah_token_expires_at: json?.data?.expiresAt ?? null })
    .eq("empresa_id", empresaId);
  return token as string;
}

async function sha256Hex(texto: string): Promise<string> {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(texto));
  return Array.from(new Uint8Array(buf)).map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Chamada HTTP à Dados Jah (uma tentativa; nunca repete). Falha de rede/timeout vira falhaTransporte.
async function chamar(op: { metodo: "GET" | "POST"; url: string; corpo: string | null }, token: string):
  Promise<{ http: number | null; corpo: unknown; falhaTransporte: boolean }> {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_CONSULTA_MS);
  try {
    const resp = await fetch(op.url, {
      method: op.metodo,
      headers: { Accept: "application/json", Authorization: `Bearer ${token}`, ...(op.corpo ? { "Content-Type": "application/json" } : {}) },
      body: op.corpo ?? undefined,
      signal: controller.signal,
    });
    const texto = await resp.text().catch(() => "");
    if (texto.length > TAMANHO_MAXIMO_RESPOSTA) return { http: resp.status, corpo: null, falhaTransporte: false };
    let corpo: unknown = null;
    try { corpo = texto ? JSON.parse(texto) : null; } catch { corpo = null; }
    return { http: resp.status, corpo, falhaTransporte: false };
  } catch {
    return { http: null, corpo: null, falhaTransporte: true };
  } finally {
    clearTimeout(timer);
  }
}

// Baixa XML/PDF de um link assinado (só https e hosts permitidos). Devolve null em qualquer dúvida.
async function baixarTexto(link: string | null): Promise<string | null> {
  if (!link) return null;
  try {
    const u = new URL(link);
    if (u.protocol !== "https:" || !HOSTS_ARQUIVO_PERMITIDOS.some((r) => r.test(u.hostname))) return null;
    const c = new AbortController();
    const t = setTimeout(() => c.abort(), TIMEOUT_CONSULTA_MS);
    try {
      const r = await fetch(u.toString(), { method: "GET", signal: c.signal });
      if (!r.ok) return null;
      const txt = await r.text();
      return txt.length > 0 && txt.length <= TAMANHO_MAXIMO_RESPOSTA ? txt : null;
    } finally { clearTimeout(t); }
  } catch { return null; }
}

// O XML pode vir como texto ou (se a documentação oficial disser) em base64: só aceita se virar um XML com infNFe.
function textoXml(bruto: string | null): string | null {
  if (!bruto) return null;
  const t = bruto.trim();
  if (t.startsWith("<")) return t;
  try {
    const dec = atob(t.replace(/\s/g, ""));
    return dec.trimStart().startsWith("<") ? dec : null;
  } catch { return null; }
}

// ---------------------------------------------------------------------
// Mensagens para o usuário (português claro, sem jargão).
// ---------------------------------------------------------------------
export function mensagemResultado(resultado: string, numero: string | null, serie: string | null): string {
  const nota = numero ? `NFC-e nº ${numero}${serie ? ` (série ${serie})` : ""}` : "NFC-e";
  switch (resultado) {
    case "autorizada_conciliada": return `A ${nota} foi AUTORIZADA pela SEFAZ. O documento foi atualizado com a chave e o protocolo — nenhuma nota nova foi criada. Não emita novamente.`;
    case "autorizada_xml_pendente": return `A ${nota} foi AUTORIZADA pela SEFAZ, mas o XML ainda não pôde ser recuperado. A nota existe: NÃO emita novamente. Tente recuperar o XML mais tarde ou acione o suporte.`;
    case "xml_recuperado": return `O XML da ${nota} (já autorizada) foi recuperado. Nenhuma nota nova foi criada.`;
    case "ja_conciliada": return `A ${nota} já estava autorizada e atualizada no sistema.`;
    case "autorizada_divergente": return `A SEFAZ confirmou uma autorização, mas os dados não conferem com a ${nota} deste sistema. A conciliação automática foi BLOQUEADA — acione o suporte fiscal. Não emita novamente.`;
    case "denegada": return `A ${nota} foi DENEGADA pela SEFAZ (a numeração foi consumida). Não emita novamente por aqui — acione o suporte fiscal.`;
    case "cancelada": return `A ${nota} consta como CANCELADA na SEFAZ. Não emita novamente por aqui — acione o suporte fiscal.`;
    case "nao_encontrada": return `A SEFAZ ainda não localizou a ${nota}. Isso NÃO prova que ela não existe: continue consultando mais tarde. Reenviar só é permitido quando as consultas exigidas forem atendidas.`;
    case "em_processamento": return `A ${nota} ainda está em processamento na SEFAZ. Aguarde e consulte novamente.`;
    case "rejeitada": return `A ${nota} foi rejeitada pela SEFAZ (confirmado pela consulta).`;
    case "integracao_pendente": return "A consulta fiscal ainda não está habilitada neste sistema (integração com a Dados Jah pendente de configuração). O documento continua bloqueado por segurança.";
    case "erro_integracao": return `Não foi possível concluir a consulta da ${nota} agora (falha de comunicação). O documento continua bloqueado — tente novamente em instantes.`;
    default: return `A consulta da ${nota} não foi conclusiva. O documento continua bloqueado por segurança — tente novamente mais tarde ou acione o suporte.`;
  }
}

interface ContextoRpc {
  lock_token: string; empresa_id: string; documento_fiscal_id: string; status: string; numero: string | null; serie: string | null;
  cNF: string | null; tp_amb: string | null; situacao_marcador: string | null; categoria_ultima_falha: string | null;
  chaves_candidatas: string[]; chave_registrada: string | null; id_dfe: string | null; xml_pendente: boolean;
  cnpj_emitente: string; uf: string | null; parametros: { aceitar_rejeicao_dadosjah: boolean; chave_prevista_validada: boolean };
  /** Envios registrados pelo banco (inclui o modo: "contingencia" quando o envio foi da NFC-e emitida em tpEmis=9). */
  envios?: Array<{ chave_prevista?: string | null; modo?: string | null }>;
}

import { encaminharConector } from "../_shared/nfce-direta/encaminhar.ts";
import { consultar as consultarNativo } from "../_shared/nfce-direta/servico.ts";
Deno.serve(async (req: Request) => {
  const cors = decideCors(req, origensPermitidasEnv());
  if (cors.tipo === "negada") return jsonResponse({ error: "Origem não permitida." }, 403);
  const corsHeaders = cors.tipo === "permitida" ? cors.headers : {};
  const responder = (body: unknown, status = 200) => jsonResponse(body, status, corsHeaders);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
  if (req.method !== "POST") return responder({ error: "Método não permitido." }, 405);

  // 0. Modo servidor (ciclo automático da contingência). Só com o segredo do ciclo; qualquer outra coisa => 401.
  const cabecalhoCron = req.headers.get("x-florest-cron-secret");
  const modoServidor = cabecalhoCron !== null;
  let corpoServidor: Record<string, unknown> | null = null;
  let adminServidor: ClienteAdmin | null = null;
  let supabaseUser: ReturnType<typeof criarClienteUsuario> | null = null;
  let usuarioId: string | null = null;
  let empresaId = "";
  if (modoServidor) {
    const segredoCron = Deno.env.get("FISCAL_CTG_CRON_SECRET") ?? "";
    if (segredoCron.length < 24 || !(await igualSeguro(cabecalhoCron ?? "", segredoCron))) return responder({ error: "Não autorizado." }, 401);
    corpoServidor = await req.json().catch(() => null);
    const emp = typeof corpoServidor?.empresa_id === "string" ? corpoServidor.empresa_id.trim() : "";
    const docSrv = typeof corpoServidor?.documento_fiscal_id === "string" ? corpoServidor.documento_fiscal_id.trim() : "";
    if (!UUID_RE.test(emp) || !UUID_RE.test(docSrv)) return responder({ error: "Informe empresa_id e documento_fiscal_id." }, 400);
    adminServidor = criarClienteAdmin();
    // O documento TEM de estar numa contingência com resultado desconhecido, na empresa informada (conferido no banco).
    const { data: ctgSrv, error: ctgSrvErr } = await adminServidor.from("fiscal_contingencia_documentos").select("id")
      .eq("empresa_id", emp).eq("documento_fiscal_id", docSrv).eq("status", "resultado_desconhecido").limit(1);
    if (ctgSrvErr || !Array.isArray(ctgSrv) || ctgSrv.length === 0) return responder({ error: "Documento não está aguardando consulta de contingência." }, 403);
    empresaId = emp;
  } else {
    // 1. Autenticação
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return responder({ error: "Não autenticado." }, 401);
    supabaseUser = criarClienteUsuario(authHeader);
    const { data: userData, error: userError } = await supabaseUser.auth.getUser();
    if (userError || !userData?.user) return responder({ error: "Sessão inválida." }, 401);
    usuarioId = userData.user.id as string;

    // 2. Perfil (RLS) e permissão fiscal — empresa_id nunca vem do corpo.
    const { data: perfil, error: perfilError } = await supabaseUser.from("perfis").select("empresa_id, papel, permissoes, ativo").eq("id", usuarioId).single();
    if (perfilError || !perfil?.empresa_id) return responder({ error: "Usuário sem empresa vinculada." }, 403);
    empresaId = perfil.empresa_id as string;
    const permissoes: string[] = Array.isArray(perfil.permissoes) ? (perfil.permissoes as string[]) : [];
    if (!(perfil.ativo === true && (perfil.papel === "proprietario" || permissoes.includes("fiscal")))) {
      return responder({ error: "Você não tem permissão para consultar documentos fiscais. É necessário o módulo Fiscal." }, 403);
    }
  }

  // 3. Corpo
  const body = corpoServidor ?? await req.json().catch(() => null);
  const documentoFiscalId = typeof body?.documento_fiscal_id === "string" ? body.documento_fiscal_id.trim() : "";
  if (!UUID_RE.test(documentoFiscalId)) return responder({ error: "Informe documento_fiscal_id." }, 400);
  const acao = body?.acao === "recuperar_xml" && !modoServidor ? "recuperar_xml" : "consultar";

  const leitorMotor=modoServidor&&adminServidor?adminServidor:supabaseUser;
  if(leitorMotor){
    const r=await leitorMotor.from("documentos_fiscais").select("retorno_provedor").eq("id",documentoFiscalId).eq("empresa_id",empresaId).maybeSingle();
    if(r.error)return responder({error:"Não foi possível conferir o emissor deste documento."},503);
    if(r.data?.retorno_provedor?.motor==="conector_supabase"){
      if(!modoServidor)return encaminharConector(req,"consultar",{documento_fiscal_id:documentoFiscalId});
      try{const admin=adminServidor??criarClienteAdmin();return responder(await consultarNativo({admin,user:admin,empresaId,config:{}},documentoFiscalId));}
      catch{return responder({status:"situacao_desconhecida",mensagem:"A consulta do conector permanece pendente. Nenhum reenvio foi realizado."},202);}
    }
  }
  // 4. Contrato de integração. Sem contrato confirmado: NÃO chama a Dados Jah.
  const lido = lerContrato(Deno.env.get("DADOSJAH_CONSULTA_CONTRATO"));
  if (!lido.ok) {
    logFiscal("consulta_integracao_pendente", { empresaId, documentoFiscalId, motivo: lido.erro });
    return responder({ status: "integracao_pendente", resultado: "integracao_pendente", mensagem: mensagemResultado("integracao_pendente", null, null), motivo: lido.erro }, 503);
  }
  const contrato: ContratoConsulta = lido.contrato;

  // 5. Início (banco): empresa ativa, documento, status, limite diário, lease. Cliente do usuário (RLS).
  const { data: ctxBruto, error: iniErr } = modoServidor && adminServidor
    ? await adminServidor.rpc("fiscal_consulta_iniciar_srv", { p_empresa_id: empresaId, p_documento_fiscal_id: documentoFiscalId })
    : await supabaseUser!.rpc("fiscal_consulta_iniciar", { p_documento_fiscal_id: documentoFiscalId });
  if (iniErr) {
    const msg = String(iniErr.message ?? "");
    if (msg.includes("não encontrado")) return responder({ error: "Documento fiscal não encontrado para esta empresa." }, 404);
    if (msg.includes("FISCAL_CONSULTA_EM_ANDAMENTO")) return responder({ status: "consulta_em_andamento", mensagem: "Já existe uma consulta em andamento para este documento. Aguarde alguns segundos." }, 409);
    if (msg.includes("FISCAL_CONSULTA_LIMITE")) return responder({ status: "limite_de_consultas", mensagem: "Limite diário de consultas deste documento atingido (cada consulta pode gerar cobrança). Acione o suporte." }, 429);
    if (msg.includes("FISCAL_CONSULTA_DESNECESSARIA")) return responder({ status: "desnecessaria", mensagem: "Este documento não precisa de consulta." }, 409);
    if (iniErr.code === "42501") return responder({ error: "Você não tem permissão para consultar documentos fiscais." }, 403);
    logFiscal("consulta_falha_iniciar", { empresaId, documentoFiscalId, codigo: iniErr.code ?? null });
    return responder({ error: "Não foi possível iniciar a consulta. Tente novamente." }, 500);
  }
  const ctx = ctxBruto as ContextoRpc;
  if (!ctx || ctx.empresa_id !== empresaId) {
    // A empresa devolvida pelo banco TEM de ser a do perfil; qualquer diferença é tratada como erro (falha fechada).
    logFiscal("consulta_empresa_divergente", { empresaId, documentoFiscalId });
    return responder({ error: "Não foi possível iniciar a consulta." }, 500);
  }
  if (acao === "recuperar_xml" && !ctx.xml_pendente) {
    return responder({ status: "desnecessaria", mensagem: "Este documento não está aguardando XML." }, 409);
  }
  const tpAmb = ctx.tp_amb === "1" || ctx.tp_amb === "2" ? ctx.tp_amb : null;
  const cUF = ctx.uf ? CODIGO_UF[ctx.uf.trim().toUpperCase()] : null;
  if (!tpAmb || !cUF || !ctx.numero || !ctx.serie || !ctx.cNF || ctx.cnpj_emitente.length !== 14) {
    logFiscal("consulta_contexto_incompleto", { empresaId, documentoFiscalId });
    return responder({ status: "contexto_incompleto", resultado: "inconclusiva", mensagem: "Faltam dados fiscais deste documento (número, série, cNF, ambiente, UF ou CNPJ). Acione o suporte." }, 422);
  }

  const admin = adminServidor ?? criarClienteAdmin();
  const token = await obterTokenUsuario(admin, empresaId);
  if (!token) return responder({ status: "erro_integracao", resultado: "erro_integracao", mensagem: mensagemResultado("erro_integracao", ctx.numero, ctx.serie) }, 502);

  const esperado = { cUF, cnpj: ctx.cnpj_emitente, serie: ctx.serie, nNF: ctx.numero, cNF: ctx.cNF, tpEmis: "1", tpAmb };
  // Migration 41/42: o envio de uma NFC-e emitida em contingência tem a chave com tpEmis=9. O tpEmis esperado de cada chave
  // vem SOMENTE do registro do banco (modo do envio que a gerou); qualquer chave sem esse registro continua exigindo "1".
  const tpEmisPorChave = new Map<string, string>();
  for (const e of Array.isArray(ctx.envios) ? ctx.envios : []) {
    if (e && typeof e.chave_prevista === "string" && chaveValida(e.chave_prevista)) tpEmisPorChave.set(e.chave_prevista, (e.modo === "contingencia" || e.modo === "teste_contingencia_homologacao") ? "9" : "1");
  }
  const passos = planejarConsultas({
    contrato,
    categoriaUltimaFalha: ctx.categoria_ultima_falha,
    chavesCandidatas: ctx.chaves_candidatas,
    chaveRegistrada: ctx.chave_registrada && chaveValida(ctx.chave_registrada) ? ctx.chave_registrada : null,
  });

  const historico: Array<Record<string, unknown>> = [];
  let ultimaConciliacao: Record<string, unknown> | null = null;
  let achado: { interp: Interpretacao; concil: Record<string, unknown> | null } | null = null;

  for (const passo of passos) {
    const op = passo.origem === "sefaz_direta" ? contrato.sefazDireta : contrato.idExternal;
    if (!op) continue;
    let bruta: { http: number | null; corpo: unknown; falhaTransporte: boolean };
    try {
      const req2 = montarRequisicao(DADOSJAH_BASE_URL, op, { idExternal: documentoFiscalId, chave: passo.chave ?? undefined, tpAmb });
      bruta = await chamar(req2, token);
    } catch (e) {
      logFiscal("consulta_requisicao_invalida", { empresaId, documentoFiscalId, origem: passo.origem, motivo: e instanceof Error ? e.message : "desconhecido" });
      bruta = { http: null, corpo: null, falhaTransporte: true };
    }
    const r: RespostaNormalizada = normalizarResposta(passo.origem as OrigemConsulta, bruta.http, bruta.corpo, contrato.mapa, bruta.falhaTransporte);
    const interp = interpretarConsulta(r, {
      chavesCandidatas: ctx.chaves_candidatas.concat(ctx.chave_registrada && chaveValida(ctx.chave_registrada) ? [ctx.chave_registrada] : []),
      chaveConsultada: passo.chave,
      esperado: { ...esperado, tpEmis: (passo.chave && tpEmisPorChave.get(passo.chave)) || esperado.tpEmis },
      aceitarRejeicaoDadosJah: ctx.parametros.aceitar_rejeicao_dadosjah,
    });

    // XML/PDF: só quando a SEFAZ confirmou a autorização (classe autorizada) e a identidade da CHAVE conferiu.
    let xml: string | null = null;
    let xmlDiverg: string[] = [];
    let pdf: string | null = null;
    if (interp.classe === "autorizada" && interp.identidadeOk) {
      xml = textoXml(r.xml) ?? textoXml(await baixarTexto(r.xmlLink));
      if (!xml) {
        const urlXml = new URL(DADOSJAH_BASE_URL + "/nfce/xml");
        urlXml.searchParams.set("idExternal", documentoFiscalId);
        const respostaXml = await chamar({ metodo: "GET", url: urlXml.toString(), corpo: null }, token);
        if (respostaXml.http !== null && respostaXml.http >= 200 && respostaXml.http < 300 && respostaXml.corpo && typeof respostaXml.corpo === "object") {
          const docs = (respostaXml.corpo as { data?: { NFCe?: unknown } }).data?.NFCe;
          if (Array.isArray(docs)) {
            const candidato = docs.find((d: any) => d && String(d.chDfe ?? "") === interp.chaveEfetiva && String(d.idExternal ?? documentoFiscalId) === documentoFiscalId);
            if (candidato) xml = textoXml(candidato.xml ?? null) ?? textoXml(await baixarTexto(candidato.xmlLink ?? null));
          }
        }
      }
      pdf = r.pdf ?? (await baixarTexto(r.pdfLink));
      if (xml) {
        const id = lerIdentidadeXml(xml);
        xmlDiverg = divergenciasDoXml(id, { chave: interp.chaveEfetiva!, nProt: r.nProt!, numero: ctx.numero, serie: ctx.serie, cNF: ctx.cNF, tpAmb, cnpj: ctx.cnpj_emitente });
        if (xmlDiverg.length > 0) xml = null;       // XML que não é desta nota NUNCA é gravado
      }
    }
    const xmlHash = xml ? await sha256Hex(xml) : null;

    const dados = {
      origem: passo.origem, classe: interp.classe, motivo: interp.motivo, c_stat: r.cStat, x_motivo: r.xMotivo ? r.xMotivo.slice(0, 300) : null,
      http_status: r.httpStatus, chave_consultada: passo.chave, chave_resposta: interp.chaveEfetiva ?? (r.chave && /^[0-9]{44}$/.test(r.chave) ? r.chave : null),
      n_prot: r.nProt && /^[0-9]{10,20}$/.test(r.nProt) ? r.nProt : null, id_dfe: r.idDfe, tp_amb: tpAmb,
      identidade_ok: interp.identidadeOk, divergencias: [...interp.divergencias, ...xmlDiverg], tem_xml: !!xml, xml_sha256: xmlHash,
      fora_de_prazo: interp.foraDePrazo, contrato_confirmado_por: contrato.confirmadoPor,
      resumo: { nNF: r.nNF, serie: r.serie, dhRecbto: r.dhRecbto, tem_xml_na_resposta: !!(r.xml || r.xmlLink), tem_pdf_na_resposta: !!(r.pdf || r.pdfLink) },
    };
    const { data: consultaId, error: regErr } = await admin.rpc("fiscal_consulta_registrar", {
      p_empresa_id: empresaId, p_documento_fiscal_id: documentoFiscalId, p_usuario_id: usuarioId, p_lock_token: ctx.lock_token, p_dados: dados,
    });
    if (regErr || !consultaId) {
      // O banco recusou a combinação (defesa em profundidade) ou falhou: não é evidência de nada. Segue bloqueado.
      logFiscal("consulta_falha_registrar", { empresaId, documentoFiscalId, origem: passo.origem, codigo: regErr?.code ?? null, mensagem: sanitizarCorpoDiagnostico(String(regErr?.message ?? ""), [token]).slice(0, 200) });
      historico.push({ origem: passo.origem, classe: "erro_integracao", motivo: "falha_ao_registrar_consulta" });
      continue;
    }
    historico.push({ origem: passo.origem, classe: interp.classe, motivo: interp.motivo, cStat: r.cStat, chaveConsultada: passo.chave });

    let concil: Record<string, unknown> | null = null;
    if (["autorizada", "denegada", "cancelada", "rejeitada"].includes(interp.classe)) {
      const { data: c, error: cErr } = await admin.rpc("fiscal_consulta_conciliar", {
        p_consulta_id: consultaId, p_xml: xml, p_xml_divergencias: xmlDiverg, p_pdf: pdf, p_xml_url: null, p_pdf_url: null,
        p_dh_recebimento: r.dhRecbto && !Number.isNaN(Date.parse(r.dhRecbto)) ? new Date(r.dhRecbto).toISOString() : null, p_id_dfe: r.idDfe,
      });
      if (cErr) logFiscal("consulta_falha_conciliar", { empresaId, documentoFiscalId, codigo: cErr.code ?? null });
      concil = (c as Record<string, unknown>) ?? null;
      ultimaConciliacao = concil;
      achado = { interp, concil };
      break;      // nota localizada: não gasta mais consultas
    }
  }

  // Resultado agregado
  let resultado: string;
  if (achado) {
    const est = String(achado.concil?.estado ?? "");
    if (achado.interp.classe === "autorizada") {
      resultado = est === "divergente_requer_suporte" ? "autorizada_divergente" : est || "autorizada_conciliada";
    } else resultado = achado.interp.classe;
  } else if (historico.some((h) => h.classe === "em_processamento")) resultado = "em_processamento";
  else if (historico.some((h) => h.classe === "nao_encontrada")) resultado = "nao_encontrada";
  else if (historico.length > 0 && historico.every((h) => h.classe === "erro_integracao")) resultado = "erro_integracao";
  else resultado = "inconclusiva";

  // Elegibilidade para liberar o reenvio (somente leitura; decisão do banco)
  let elegibilidade: unknown = null;
  if (!modoServidor && supabaseUser) {
    const { data: el } = await supabaseUser.rpc("fiscal_liberacao_elegibilidade", { p_documento_fiscal_id: documentoFiscalId });
    if (el) elegibilidade = el;
  }

  logFiscal("consulta_fiscal_concluida", { empresaId, documentoFiscalId, resultado, consultas: historico.length });
  return responder({
    status: "consultado",
    resultado,
    mensagem: mensagemResultado(resultado, ctx.numero, ctx.serie),
    numero: ctx.numero, serie: ctx.serie,
    conciliacao: ultimaConciliacao,
    consultas: historico,
    elegibilidade,
  });
});
