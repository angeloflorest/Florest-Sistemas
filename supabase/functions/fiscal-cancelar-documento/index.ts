// =====================================================================
// Florest ERP (DistGestor) — Edge Function "fiscal-cancelar-documento"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// Precisa do arquivo "dadosjah.ts" (idêntico ao de fiscal-emitir-documento) na mesma pasta — o
// Supabase não compartilha arquivos entre pastas de funções diferentes. Nesta entrega o arquivo
// pronto se chama fiscal-cancelar-documento_dadosjah.ts (cópia byte a byte); ao implantar, salve-o
// como "dadosjah.ts" dentro da pasta fiscal-cancelar-documento.
//
// NÃO IMPLANTADA AINDA. Nenhuma migration/SQL/RLS/RPC: usa só o que já existe no banco real
// (documentos_fiscais.status já aceita 'cancelada'; documentos_fiscais_eventos já tem
// documento_fiscal_id, tipo_evento, status, mensagem, payload jsonb, c_stat, x_motivo, created_at).
// NÃO altera fiscal-emitir-documento, venda, estoque, Bar, estorno, RLS nem autenticação.
//
// O QUE FAZ — cancela uma NFC-e JÁ AUTORIZADA pela Dados Jah (cancelamento SÍNCRONO):
//   POST https://api-dfe.dadosjah.com.br/v1/nfce/cancel   (confirmado oficialmente pela Dados Jah)
//   { "async": false, "tpAmb": "2",
//     "events": [ { "cUF": "31", "idDfe": "...", "dhEvento": "...", "nProt": "...", "xJust": "..." } ] }
//   Resposta oficial: data.events[0] com idCan, idDfe, chDfe, cStat, tpAmb, xJust, xMotivo, dhEnv,
//   dhRegEvento, nProtCan, situation, xml, pdf, xmlLink, pdfLink.
//
// FLUXO (cada passo só avança se o anterior passou):
//   1. Autenticação: JWT do usuário (Authorization) -> auth.getUser().
//   2. Perfil do próprio usuário (RLS) -> empresa_id, papel, permissoes, ativo. empresa_id NUNCA vem
//      do corpo da requisição.
//   3. PERMISSÃO: só proprietário ATIVO ou usuário ATIVO com o módulo "fiscal". Ter só "pdv" NÃO
//      autoriza cancelar (a emissão aceita fiscal OU pdv; o cancelamento é mais restrito de
//      propósito). Mesma regra de private.perm('fiscal') do banco, aplicada aqui com os dados do
//      próprio perfil do usuário — falha fechada (qualquer dúvida = 403).
//   4. Corpo: documento_fiscal_id (uuid) + justificativa (mínimo 15 caracteres após normalizar).
//   5. Leitura do documento por RLS (cliente do usuário): tenant + módulo fiscal/pdv já validados
//      pelo banco; documento de outra empresa/inexistente = 404 genérico.
//   6. Só NFC-e com status "autorizada" inicia cancelamento. "cancelada" -> responde "já
//      cancelada" SEM chamar a Dados Jah. Qualquer outro status -> recusa com mensagem clara.
//   7. Monta o payload SÓ com dados já gravados: idDfe = id_dfe; nProt = protocolo; cUF = 2
//      primeiros dígitos da chave de acesso; tpAmb = tp_ambiente do documento (fallback: ambiente
//      das configurações fiscais; fallback final homologação "2" — nunca produção por omissão);
//      dhEvento = mesmo formato ISO 8601 com offset -03:00 já usado em dhEmi na emissão.
//   8. Chamada à Dados Jah com token de USUÁRIO da empresa (nunca o de Sistema), timeout 60 s.
//   9. Interpretação ESTRITA do cStat (ver interpretarEventoCancelamento): 101/151/155/135/573 =
//      concluído (573 = duplicidade de evento = já cancelada, sincroniza o estado local). Qualquer
//      outro cStat = rejeição (nota continua autorizada, devolve cStat + xMotivo). Sem cStat
//      reconhecível, HTTP de erro, timeout ou resposta inesperada = INDETERMINADO: nunca cancela.
//  10. Só depois da confirmação: UPDATE condicional de documentos_fiscais (status 'autorizada' ->
//      'cancelada', com empresa_id explícito) e evento 'cancelamento_nfce' em
//      documentos_fiscais_eventos. XML/PDF/protocolo/c_stat ORIGINAIS da autorização NÃO são
//      tocados. Venda e estoque NÃO são tocados.
//
// RECUPERAÇÃO: se a Dados Jah confirmar mas a gravação local falhar, a nota fica "autorizada"
// localmente por engano; tentar cancelar de novo faz a SEFAZ responder 573 (duplicidade), que é
// tratado como "já cancelada" e corrige o estado local. Por isso o 573 é aceito como sucesso.
//
// Status gravados em documentos_fiscais_eventos (tipo_evento = 'cancelamento_nfce'):
//   'cancelada' = cancelamento confirmado (inclui 573, com payload.duplicidade = true)
//   'rejeitada' = a SEFAZ/Dados Jah rejeitou o cancelamento (cStat fora da lista de sucesso)
//   'erro'      = falha técnica / resposta indeterminada (nada foi alterado na nota)
//
// CORS: chamada direto do navegador (JWT do usuário) — mesmo secret DISTGESTOR_ALLOWED_ORIGINS
// (ou FLOREST_ALLOWED_ORIGINS) já configurado para as demais funções fiscais.
// =====================================================================

import {
  DADOSJAH_BASE_URL,
  CODIGO_UF,
  criarClienteAdmin,
  criarClienteUsuario,
  obterSegredoVault,
  jsonResponse,
  decideCors,
  origensPermitidasEnv,
  sanitizarCorpoDiagnostico,
  somenteDigitos,
  logFiscal,
  agoraISOComOffsetBrasilia,
} from "./dadosjah.ts";

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;

const TIPO_EVENTO = "cancelamento_nfce";
const TP_AMB_PADRAO = "2"; // HOMOLOGAÇÃO — só é usado se o documento e as configurações não informarem o ambiente.
const JUSTIFICATIVA_MIN = 15;
const JUSTIFICATIVA_MAX = 255;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

// cStat que a Dados Jah (suporte oficial) manda considerar como cancelamento concluído.
const CSTAT_CANCELAMENTO_CONFIRMADO = new Set(["101", "151", "155", "135", "573"]);
const CSTAT_DUPLICIDADE = "573";

// Cópia fiel de obterTokenUsuario de fiscal-emitir-documento (que por sua vez é idêntica à de
// fiscal-upload-certificado): usa public.fiscal_credenciais e o token de USUÁRIO da empresa
// (nunca o de Sistema).
async function obterTokenUsuario(admin: ClienteAdmin, empresaId: string): Promise<string | null> {
  const { data: cred, error } = await admin
    .from("fiscal_credenciais")
    .select("dadosjah_email, dadosjah_password_secret_id, dadosjah_token, dadosjah_token_expires_at")
    .eq("empresa_id", empresaId)
    .maybeSingle();

  if (error || !cred?.dadosjah_email || !cred?.dadosjah_password_secret_id) return null;

  const margemSegundos = 60;
  const aindaValido =
    cred.dadosjah_token &&
    cred.dadosjah_token_expires_at &&
    new Date(cred.dadosjah_token_expires_at).getTime() - margemSegundos * 1000 > Date.now();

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
  const expiresAt = json?.data?.expiresAt ?? null;
  if (!token) return null;

  await admin
    .from("fiscal_credenciais")
    .update({ dadosjah_token: token, dadosjah_token_expires_at: expiresAt })
    .eq("empresa_id", empresaId);

  return token as string;
}

// Justificativa: o <textarea> pode trazer quebras de linha, espaços nas pontas e espaços
// repetidos — o leiaute do evento (xJust) não admite espaço no início/fim nem consecutivos.
// Normaliza ANTES de contar, para os 15 caracteres mínimos valerem sobre o texto realmente enviado.
function normalizarJustificativa(v: unknown): string {
  return typeof v === "string" ? v.replace(/\s+/g, " ").trim() : "";
}

// Registra o evento de auditoria. Nunca lança: uma falha aqui é logada (com o essencial para
// reconstituir o evento) mas NÃO desfaz um cancelamento já confirmado e gravado em
// documentos_fiscais.
async function registrarEvento(
  admin: ClienteAdmin,
  empresaId: string,
  documentoFiscalId: string,
  campos: {
    status: "cancelada" | "rejeitada" | "erro";
    mensagem: string;
    cStat: string | null;
    xMotivo: string | null;
    payload: Record<string, unknown>;
  },
): Promise<void> {
  try {
    const { error } = await admin.from("documentos_fiscais_eventos").insert({
      documento_fiscal_id: documentoFiscalId,
      empresa_id: empresaId,
      tipo_evento: TIPO_EVENTO,
      status: campos.status,
      mensagem: campos.mensagem,
      c_stat: campos.cStat,
      x_motivo: campos.xMotivo,
      payload: campos.payload,
    });
    if (error) {
      logFiscal("falha_registrar_evento_cancelamento", {
        empresaId, documentoFiscalId, codigo: error.code, status: campos.status, cStat: campos.cStat,
      });
    }
  } catch (e) {
    logFiscal("excecao_registrar_evento_cancelamento", {
      empresaId, documentoFiscalId, erro: e instanceof Error ? e.name : "desconhecido",
    });
  }
}

// Evento da resposta SEM o PDF em base64 (pesado e desnecessário: o DANFE original já está em
// documentos_fiscais). O XML do evento de cancelamento é MANTIDO — é o documento fiscal do evento.
function eventoParaAuditoria(evento: Record<string, unknown>): Record<string, unknown> {
  const { pdf, xml, ...resto } = evento;
  const saida: Record<string, unknown> = { ...resto };
  if (pdf) saida.pdf = "[omitido]";
  if (typeof xml === "string") {
    saida.xml = xml.length > 500_000 ? "[omitido: muito grande — use xmlLink]" : xml;
  }
  return saida;
}

type ResultadoCancelamento =
  | { tipo: "confirmado"; cStat: string; xMotivo: string | null; duplicidade: boolean; nProtCan: string | null }
  | { tipo: "rejeitado"; cStat: string; xMotivo: string | null }
  | { tipo: "indeterminado"; motivo: string };

// Interpretação ESTRITA e defensiva de data.events[0]:
//  - sem objeto de evento ou sem cStat de 3 dígitos reconhecível -> INDETERMINADO (nunca cancela);
//  - cStat na lista de sucesso (101/151/155/135/573) -> confirmado, MAS se a resposta trouxer
//    idDfe/chDfe e eles não baterem com os do documento que estamos cancelando, é tratado como
//    indeterminado (nunca marca uma nota como cancelada com base na resposta de outra);
//  - qualquer outro cStat -> rejeitado (a nota continua autorizada; cStat + xMotivo vão para a tela).
function interpretarEventoCancelamento(
  evento: Record<string, unknown> | null,
  doc: { id_dfe: string; chave_acesso: string },
): ResultadoCancelamento {
  if (!evento || typeof evento !== "object") {
    return { tipo: "indeterminado", motivo: "Resposta da Dados Jah sem o evento de cancelamento (data.events[0])." };
  }
  const cStat = evento.cStat !== undefined && evento.cStat !== null ? String(evento.cStat).trim() : "";
  if (!/^\d{3}$/.test(cStat)) {
    return { tipo: "indeterminado", motivo: "Resposta da Dados Jah sem cStat reconhecível." };
  }
  const xMotivo = typeof evento.xMotivo === "string" && evento.xMotivo.trim() ? evento.xMotivo.trim() : null;

  if (!CSTAT_CANCELAMENTO_CONFIRMADO.has(cStat)) {
    return { tipo: "rejeitado", cStat, xMotivo };
  }

  const idDfeResp = evento.idDfe !== undefined && evento.idDfe !== null ? String(evento.idDfe).trim() : "";
  if (idDfeResp && idDfeResp !== String(doc.id_dfe).trim()) {
    return { tipo: "indeterminado", motivo: "O idDfe da resposta não confere com o documento cancelado." };
  }
  const chaveResp = typeof evento.chDfe === "string" ? somenteDigitos(evento.chDfe) : "";
  if (chaveResp && chaveResp !== doc.chave_acesso) {
    return { tipo: "indeterminado", motivo: "A chave da resposta não confere com o documento cancelado." };
  }

  const nProtCan = evento.nProtCan !== undefined && evento.nProtCan !== null && String(evento.nProtCan).trim()
    ? String(evento.nProtCan).trim()
    : null;
  return { tipo: "confirmado", cStat, xMotivo, duplicidade: cStat === CSTAT_DUPLICIDADE, nProtCan };
}

import { encaminharConector } from "../_shared/nfce-direta/encaminhar.ts";
Deno.serve(async (req: Request) => {
  const cors = decideCors(req, origensPermitidasEnv());
  if (cors.tipo === "negada") {
    return jsonResponse({ error: "Origem não permitida." }, 403);
  }
  const corsHeaders = cors.tipo === "permitida" ? cors.headers : {};
  const responder = (body: unknown, status = 200) => jsonResponse(body, status, corsHeaders);

  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }
  if (req.method !== "POST") {
    return responder({ error: "Método não permitido." }, 405);
  }

  // ---------------------------------------------------------
  // 1. Autenticação
  // ---------------------------------------------------------
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return responder({ error: "Não autenticado." }, 401);

  const supabaseUser = criarClienteUsuario(authHeader);
  const { data: userData, error: userError } = await supabaseUser.auth.getUser();
  if (userError || !userData?.user) {
    return responder({ error: "Sessão inválida." }, 401);
  }
  const usuarioId = userData.user.id;

  // ---------------------------------------------------------
  // 2. Perfil do próprio usuário (RLS: perfis_select_proprio) — empresa_id, papel, permissões.
  //    empresa_id sempre daqui, nunca do corpo da requisição.
  // ---------------------------------------------------------
  const { data: perfil, error: perfilError } = await supabaseUser
    .from("perfis")
    .select("empresa_id, papel, permissoes, ativo")
    .eq("id", usuarioId)
    .single();
  if (perfilError || !perfil?.empresa_id) {
    return responder({ error: "Usuário sem empresa vinculada." }, 403);
  }
  const empresaId = perfil.empresa_id as string;

  // ---------------------------------------------------------
  // 3. Permissão: proprietário ativo OU usuário ativo com o módulo "fiscal". Somente "pdv" NÃO
  //    basta. Espelha private.perm('fiscal') (ativo and (papel='proprietario' or 'fiscal' =
  //    any(permissoes))), falhando fechado.
  // ---------------------------------------------------------
  const permissoes: string[] = Array.isArray(perfil.permissoes) ? (perfil.permissoes as string[]) : [];
  const podeCancelar = perfil.ativo === true && (perfil.papel === "proprietario" || permissoes.includes("fiscal"));
  if (!podeCancelar) {
    return responder({ error: "Você não tem permissão para cancelar documentos fiscais. É necessário o módulo Fiscal." }, 403);
  }

  // ---------------------------------------------------------
  // 4. Corpo
  // ---------------------------------------------------------
  const body = await req.json().catch(() => null);
  const documentoFiscalId: string | undefined =
    typeof body?.documento_fiscal_id === "string" ? body.documento_fiscal_id.trim() : undefined;
  if (!documentoFiscalId || !UUID_RE.test(documentoFiscalId)) {
    return responder({ error: "Informe documento_fiscal_id." }, 400);
  }
  const justificativa = normalizarJustificativa(body?.justificativa);
  if (justificativa.length < JUSTIFICATIVA_MIN) {
    return responder({ error: `A justificativa do cancelamento precisa ter no mínimo ${JUSTIFICATIVA_MIN} caracteres.` }, 400);
  }
  if (justificativa.length > JUSTIFICATIVA_MAX) {
    return responder({ error: `A justificativa do cancelamento pode ter no máximo ${JUSTIFICATIVA_MAX} caracteres.` }, 400);
  }

  // ---------------------------------------------------------
  // 5. Documento lido por RLS (cliente do usuário): tenant + módulo fiscal/pdv validados pelo
  //    banco. Inexistente / de outra empresa / sem acesso = a mesma resposta genérica 404.
  // ---------------------------------------------------------
  const { data: doc, error: docError } = await supabaseUser
    .from("documentos_fiscais")
    .select("id, venda_id, tipo_documento, status, numero, serie, id_dfe, protocolo, chave_acesso, tp_ambiente, retorno_provedor")
    .eq("id", documentoFiscalId)
    .maybeSingle();
  if (docError) {
    logFiscal("erro_ler_documento_cancelamento", { empresaId, documentoFiscalId, codigo: docError.code });
    return responder({ error: "Não foi possível verificar o documento fiscal. Tente novamente." }, 500);
  }
  if (!doc) {
    return responder({ error: "Documento fiscal não encontrado para esta empresa." }, 404);
  }
  if (doc.tipo_documento !== "nfce") {
    return responder({ error: "Esta função cancela apenas NFC-e." }, 400);
  }

  // ---------------------------------------------------------
  // 6. Estado: só "autorizada" inicia cancelamento. "cancelada" nunca chama a Dados Jah de novo.
  // ---------------------------------------------------------
  if (doc.status === "cancelada") {
    return responder({ status: "cancelada", jaCancelada: true, mensagem: "Esta NFC-e já está cancelada." });
  }
  if (doc.status === "processando") {
    return responder({ error: "Esta NFC-e ainda está em processamento. Aguarde a conclusão antes de cancelar." }, 409);
  }
  if (doc.status !== "autorizada") {
    return responder({ error: "Somente uma NFC-e autorizada pode ser cancelada." }, 422);
  }

  if(doc.retorno_provedor?.motor==="conector_supabase")return encaminharConector(req,"cancelar",{documento_fiscal_id:documentoFiscalId,justificativa});
  const idDfe = typeof doc.id_dfe === "string" ? doc.id_dfe.trim() : doc.id_dfe != null ? String(doc.id_dfe).trim() : "";
  const protocolo = typeof doc.protocolo === "string" ? doc.protocolo.trim() : doc.protocolo != null ? String(doc.protocolo).trim() : "";
  const chave = somenteDigitos(doc.chave_acesso);
  if (!idDfe || !protocolo || !chave) {
    return responder({ error: "Esta NFC-e não tem idDfe, protocolo ou chave de acesso gravados — não é possível cancelar por aqui." }, 422);
  }
  // Chave de acesso NFC-e: 44 dígitos; posições 1-2 = cUF; posições 21-22 = modelo (65 = NFC-e).
  if (chave.length !== 44 || chave.slice(20, 22) !== "65") {
    return responder({ error: "A chave de acesso gravada não é de uma NFC-e (modelo 65)." }, 422);
  }
  const cUF = chave.slice(0, 2);
  if (!Object.values(CODIGO_UF).includes(cUF)) {
    return responder({ error: "Não foi possível identificar a UF a partir da chave de acesso." }, 422);
  }

  const admin = criarClienteAdmin();

  // ---------------------------------------------------------
  // tpAmb: do próprio documento; se ausente/inválido, do ambiente das Configurações Fiscais
  // (homologacao -> "2", producao -> "1"); se nem isso, homologação. Nunca fixo em produção.
  // ---------------------------------------------------------
  let tpAmb: string | null = doc.tp_ambiente === "1" || doc.tp_ambiente === "2" ? doc.tp_ambiente : null;
  if (!tpAmb) {
    const { data: cfg } = await admin
      .from("configuracoes_fiscais")
      .select("nfce_ambiente")
      .eq("empresa_id", empresaId)
      .maybeSingle();
    tpAmb = cfg?.nfce_ambiente === "producao" ? "1" : cfg?.nfce_ambiente === "homologacao" ? "2" : TP_AMB_PADRAO;
  }

  // ---------------------------------------------------------
  // Token de USUÁRIO da empresa (nunca o de Sistema)
  // ---------------------------------------------------------
  const tokenUsuario = await obterTokenUsuario(admin, empresaId);
  if (!tokenUsuario) {
    logFiscal("cancelamento_sem_token", { empresaId, documentoFiscalId });
    return responder({ error: "Não foi possível autenticar a empresa na Dados Jah." }, 502);
  }

  const evento = {
    cUF,
    idDfe,
    dhEvento: agoraISOComOffsetBrasilia(),
    nProt: protocolo,
    xJust: justificativa,
  };
  const requisicao = { async: false, tpAmb, events: [evento] };

  // Parte comum do payload de auditoria (nada secreto: sem token, sem senha).
  const payloadBase = {
    justificativa,
    usuario_id: usuarioId,
    nProt: protocolo,
    idDfe,
    chDfe: chave,
    dhEvento: evento.dhEvento,
    requisicao,
  };

  // ---------------------------------------------------------
  // 8. Transmissão (timeout de 60 s) — SÍNCRONA (async: false).
  // ---------------------------------------------------------
  const controller = new AbortController();
  const timeoutId = setTimeout(() => controller.abort(), 60_000);

  let respostaFetch: Response;
  try {
    respostaFetch = await fetch(`${DADOSJAH_BASE_URL}/nfce/cancel`, {
      method: "POST",
      headers: { "Content-Type": "application/json", Accept: "application/json", Authorization: `Bearer ${tokenUsuario}` },
      body: JSON.stringify(requisicao),
      signal: controller.signal,
    });
  } catch (fetchErr) {
    clearTimeout(timeoutId);
    const timeout = (fetchErr as Error)?.name === "AbortError";
    const motivo = timeout ? "Tempo esgotado aguardando a SEFAZ." : "Falha de comunicação com a Dados Jah.";
    await registrarEvento(admin, empresaId, documentoFiscalId, {
      status: "erro",
      mensagem: `${motivo} O cancelamento não foi confirmado; a nota continua autorizada.`,
      cStat: null,
      xMotivo: null,
      payload: { ...payloadBase, indeterminado: true, motivo },
    });
    return responder({
      error: `${motivo} Não foi possível confirmar o cancelamento — a nota continua AUTORIZADA. Tente novamente: se a SEFAZ já tiver registrado o cancelamento, ele será reconhecido.`,
      status: "autorizada",
      indeterminado: true,
    }, 504);
  }
  clearTimeout(timeoutId);

  const respostaJson = await respostaFetch.json().catch(() => null);
  const eventoResposta: Record<string, unknown> | null =
    respostaJson?.data?.events?.[0] && typeof respostaJson.data.events[0] === "object"
      ? respostaJson.data.events[0]
      : null;

  // Diagnóstico seguro (sem xml/pdf e sem token): permite confirmar o formato real na primeira
  // nota cancelada em homologação.
  logFiscal("diagnostico_resposta_cancelamento", {
    empresaId,
    documentoFiscalId,
    statusHttp: respostaFetch.status,
    temEvento: !!eventoResposta,
    cStat: eventoResposta?.cStat ?? null,
    xMotivo: eventoResposta?.xMotivo ?? null,
    situation: eventoResposta?.situation ?? null,
    idDfe: eventoResposta?.idDfe ?? null,
    chDfe: eventoResposta?.chDfe ?? null,
    nProtCan: eventoResposta?.nProtCan ?? null,
    erroCorpo: respostaFetch.ok ? undefined : sanitizarCorpoDiagnostico(JSON.stringify(respostaJson ?? ""), [tokenUsuario]),
  });

  // Falha HTTP nunca cancela. Se o corpo trouxer cStat/xMotivo, eles são mostrados ao usuário e
  // gravados no evento, mas o resultado é sempre "indeterminado".
  if (!respostaFetch.ok) {
    const cStatHttp = eventoResposta?.cStat != null ? String(eventoResposta.cStat).trim() : null;
    const xMotivoHttp = typeof eventoResposta?.xMotivo === "string" ? eventoResposta.xMotivo : null;
    await registrarEvento(admin, empresaId, documentoFiscalId, {
      status: "erro",
      mensagem: `Erro HTTP ${respostaFetch.status} da Dados Jah. O cancelamento não foi confirmado; a nota continua autorizada.`,
      cStat: cStatHttp,
      xMotivo: xMotivoHttp,
      payload: {
        ...payloadBase,
        indeterminado: true,
        statusHttp: respostaFetch.status,
        resposta: eventoResposta ? eventoParaAuditoria(eventoResposta) : null,
      },
    });
    const detalhe = cStatHttp ? ` (cStat ${cStatHttp}${xMotivoHttp ? ` — ${xMotivoHttp}` : ""})` : "";
    return responder({
      error: `A Dados Jah respondeu com erro HTTP ${respostaFetch.status}${detalhe}. Não foi possível confirmar o cancelamento — a nota continua AUTORIZADA.`,
      status: "autorizada",
      indeterminado: true,
      cStat: cStatHttp,
      xMotivo: xMotivoHttp,
    }, 502);
  }

  const resultado = interpretarEventoCancelamento(eventoResposta, { id_dfe: idDfe, chave_acesso: chave });

  // ---------------------------------------------------------
  // INDETERMINADO: nada é alterado na nota.
  // ---------------------------------------------------------
  if (resultado.tipo === "indeterminado") {
    await registrarEvento(admin, empresaId, documentoFiscalId, {
      status: "erro",
      mensagem: `${resultado.motivo} O cancelamento não foi confirmado; a nota continua autorizada.`,
      cStat: eventoResposta?.cStat != null ? String(eventoResposta.cStat).trim() : null,
      xMotivo: typeof eventoResposta?.xMotivo === "string" ? eventoResposta.xMotivo : null,
      payload: {
        ...payloadBase,
        indeterminado: true,
        motivo: resultado.motivo,
        resposta: eventoResposta ? eventoParaAuditoria(eventoResposta) : null,
      },
    });
    return responder({
      error: `${resultado.motivo} Não foi possível confirmar o cancelamento — a nota continua AUTORIZADA. Tente novamente.`,
      status: "autorizada",
      indeterminado: true,
    }, 502);
  }

  // ---------------------------------------------------------
  // REJEITADO (cStat fora da lista de sucesso): nota continua autorizada; mostra cStat + xMotivo.
  // Nenhuma regra própria de prazo — é a resposta da SEFAZ que decide.
  // ---------------------------------------------------------
  if (resultado.tipo === "rejeitado") {
    await registrarEvento(admin, empresaId, documentoFiscalId, {
      status: "rejeitada",
      mensagem: `Cancelamento rejeitado (cStat ${resultado.cStat}): ${resultado.xMotivo ?? "motivo não informado"}`,
      cStat: resultado.cStat,
      xMotivo: resultado.xMotivo,
      payload: { ...payloadBase, resposta: eventoParaAuditoria(eventoResposta as Record<string, unknown>) },
    });
    return responder({
      error: `Cancelamento rejeitado — cStat ${resultado.cStat}: ${resultado.xMotivo ?? "motivo não informado"}. A nota continua AUTORIZADA.`,
      status: "autorizada",
      rejeitado: true,
      cStat: resultado.cStat,
      xMotivo: resultado.xMotivo,
    }, 422);
  }

  // ---------------------------------------------------------
  // CONFIRMADO (101/151/155/135/573): só agora o estado local muda. UPDATE condicional — só
  // transforma 'autorizada' em 'cancelada' (empresa_id explícito), nunca sobrescreve outro estado.
  // Não toca XML/PDF/protocolo/c_stat/situation da autorização original.
  // ---------------------------------------------------------
  const { data: atualizado, error: updateError } = await admin
    .from("documentos_fiscais")
    .update({ status: "cancelada", atualizado_em: new Date().toISOString() })
    .eq("id", documentoFiscalId)
    .eq("empresa_id", empresaId)
    .eq("status", "autorizada")
    .select("id")
    .maybeSingle();

  let sincronizado = !!atualizado;
  if (!sincronizado && !updateError) {
    // Nenhuma linha atualizada: pode ter sido cancelada por outra requisição simultânea — confere.
    const { data: atual } = await admin
      .from("documentos_fiscais")
      .select("status")
      .eq("id", documentoFiscalId)
      .eq("empresa_id", empresaId)
      .maybeSingle();
    sincronizado = atual?.status === "cancelada";
  }

  const mensagemEvento = resultado.duplicidade
    ? `Cancelamento já registrado anteriormente na SEFAZ (cStat 573 — duplicidade de evento). Estado local sincronizado para cancelada.`
    : `Cancelamento confirmado (cStat ${resultado.cStat})${resultado.xMotivo ? `: ${resultado.xMotivo}` : ""}`;

  await registrarEvento(admin, empresaId, documentoFiscalId, {
    status: "cancelada",
    mensagem: mensagemEvento,
    cStat: resultado.cStat,
    xMotivo: resultado.xMotivo,
    payload: {
      ...payloadBase,
      nProtCan: resultado.nProtCan,
      duplicidade: resultado.duplicidade,
      estadoLocalSincronizado: sincronizado,
      resposta: eventoParaAuditoria(eventoResposta as Record<string, unknown>),
    },
  });

  if (!sincronizado) {
    logFiscal("falha_salvar_cancelamento", { empresaId, documentoFiscalId, codigo: updateError?.code ?? null, cStat: resultado.cStat });
    return responder({
      error: "O cancelamento foi confirmado na SEFAZ, mas houve erro ao atualizar o status local. Tente cancelar novamente para sincronizar — a SEFAZ responderá que o cancelamento já foi registrado.",
      canceladoNaSefaz: true,
      cStat: resultado.cStat,
    }, 500);
  }

  return responder({
    status: "cancelada",
    jaCancelada: resultado.duplicidade,
    cStat: resultado.cStat,
    xMotivo: resultado.xMotivo,
    protocoloCancelamento: resultado.nProtCan,
    mensagem: resultado.duplicidade
      ? "Esta NFC-e já estava cancelada na SEFAZ. O status foi sincronizado."
      : "NFC-e cancelada com sucesso.",
  });
});
