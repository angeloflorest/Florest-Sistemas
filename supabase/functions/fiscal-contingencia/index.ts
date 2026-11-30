// =====================================================================
// Florest ERP (DistGestor) — Edge Function "fiscal-contingencia"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// Arquivos da pasta (copiar TODOS): index.ts, nucleo.ts, contrato.ts, dadosjah.ts (cópia idêntica à das outras Edges fiscais),
// chave.ts (cópia idêntica), xml_nfe.ts (cópia idêntica à de fiscal-consultar-documento).
// Depende da Migration 41 (e 36 rev.3, 37). NÃO IMPLANTADA: aguarda autorização.
//
// IMPORTANTE — O QUE ESTA FUNÇÃO FAZ E NÃO FAZ (arquitetura 100% web: React + Supabase + Dados Jah; SEM motor local, SEM Windows, SEM certificado no PC):
//   Ela NÃO gera XML, NÃO assina e NÃO monta QR Code por conta própria. A geração/assinatura de NFC-e tpEmis=9 depende de um serviço em
//   NUVEM (Dados Jah, se confirmar a capacidade por escrito, ou serviço próprio com o certificado protegido no servidor) que ainda NÃO está confirmado.
//   acao "preparar": pedido de preparo (gerar+assinar tpEmis=9) ao serviço em nuvem. INERTE: responde 503 "integracao_pendente" sem chamada externa
//       e sem alterar nada, até existir contrato técnico confirmado (Fase B).
//   acao "registrar_preparo": caminho legado de XML vindo do navegador. DESLIGADO por padrão (só com FISCAL_CTG_PREPARO_NAVEGADOR=sim, para
//       homologação/diagnóstico); nunca use em produção sem decisão explícita.
//   acao "transmitir": envia à Dados Jah o XML já emitido (impresso), SOMENTE se o secret DADOSJAH_CONTINGENCIA_CONTRATO existir
//       (contrato inerte por padrão) e o banco confirmar que o motor tem as capacidades. Classifica o retorno de forma conservadora.
//   Sem contrato/capacidade => 503 "integracao_pendente"/"capacidade_nao_confirmada", NENHUMA chamada externa, NENHUMA alteração.
//   Nunca marca NFC-e como autorizada: isso só ocorre pelo retorno da SEFAZ (cStat 100/150 com protocolo) aplicado pelo banco.
//   Ativar/encerrar contingência, iniciar documento, DANFE, regenerar, descartar e reconciliação são RPCs chamadas direto pelo front.
//   A emissão normal (fiscal-emitir-documento) NÃO é alterada por esta função.
//
// MIGRATION 44 — CONTINGÊNCIA AUTOMÁTICA (modo "re-POST tpEmis=9", capacidade emissao_post_tpemis9 confirmada pelo Fiscal):
//   acao "preparar" / "transmitir" (documento SEM XML assinado): refaz o POST /nfce da requisição ORIGINAL preservada, com tpEmis=9, dhCont,
//       xJust e a MESMA identidade congelada (número, série, cNF, dhEmi, chave). Autoriza SOMENTE com cStat 100 + protocolo + chave igual à
//       congelada. Se a SEFAZ responder "serviço indisponível" (cStat 108/109 configurado) a nota fica PENDENTE (não autorizada) e é tentada de novo.
//       Não gera XML nem DANFE antes da autorização: a Dados Jah transmite e assina no mesmo POST (limitação registrada nas instruções).
//   acao "ciclo" (cron, cabeçalho x-florest-cron-secret = secret FISCAL_CTG_CRON_SECRET): processa o que venceu o backoff — retransmite
//       (mesma nota), CONSULTA antes de qualquer reenvio quando o resultado é incerto (fiscal-consultar-documento em modo servidor) e
//       só reenvia após a liberação com evidência no banco. Rejeição/denegação nunca é reenviada sozinha.
//
// SEGURANÇA: empresa_id nunca vem do corpo; token da Dados Jah é o do USUÁRIO DA EMPRESA; nada de token/XML/corpo bruto em log;
// só HTTPS e só o host de DADOSJAH_BASE_URL.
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
} from "./dadosjah.ts";
import { lerContratoContingencia, lerRespostaTransmissao, montarRequisicaoTransmissao } from "./contrato.ts";
import { classificarRespostaPost, igualSeguro, montarRequisicaoContingencia, RequisicaoDivergente, type IdentidadeCtgAuto } from "./auto.ts";
import {
  classificarTransmissao, divergenciasXmlContingencia, MENSAGEM_CAUSA, xmlAutorizadoConfere,
  type IdentidadeContingencia,
} from "./nucleo.ts";

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;
const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;
const TIMEOUT_MS = 30_000;
const TAMANHO_MAXIMO_RESPOSTA = 3_000_000;
const TAMANHO_MAXIMO_XML = 600_000;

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
  try {
    const resp = await fetch(`${DADOSJAH_BASE_URL}/auth/user/login`, {
      method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json" },
      body: JSON.stringify({ email: cred.dadosjah_email, password: senha }),
    });
    if (!resp.ok) return null;
    const json = await resp.json().catch(() => null);
    const token = json?.data?.accessToken;
    if (!token) return null;
    await admin.from("fiscal_credenciais").update({ dadosjah_token: token, dadosjah_token_expires_at: json?.data?.expiresAt ?? null }).eq("empresa_id", empresaId);
    return token as string;
  } catch { return null; }
}

const MENSAGENS: Record<string, string> = {
  preparo_pendente: "O preparo da NFC-e em contingência (gerar e assinar) ainda NÃO está habilitado: o serviço em nuvem não foi confirmado nem homologado. Nada foi gerado, enviado ou alterado, e a emissão normal segue como está.",
  preparo_desabilitado: "O preparo por XML enviado pelo navegador está desligado neste sistema. Nada foi gravado.",
  integracao_pendente: "A transmissão de NFC-e em contingência ainda NÃO está habilitada neste sistema: o contrato de integração com a Dados Jah não foi confirmado. Nada foi enviado e o documento continua guardado, pendente de autorização.",
  capacidade_nao_confirmada: "O motor de contingência não está confirmado para esta operação. Nada foi enviado.",
  autorizado: "A NFC-e em contingência foi AUTORIZADA pela SEFAZ (protocolo e chave conferidos).",
  rejeitado: "A SEFAZ REJEITOU a NFC-e emitida em contingência. Corrija a causa e use \"Regenerar\": o número, a série, a data e os valores NÃO podem mudar (art. 43). Depois de autorizada, reimprima o DANFE.",
  denegado: "A NFC-e foi DENEGADA pela SEFAZ (numeração consumida). Acione o suporte fiscal.",
  resultado_desconhecido: "O resultado do envio é DESCONHECIDO (a nota pode ter chegado à SEFAZ). NÃO reenvie: consulte a situação pela chave de acesso primeiro.",
  nao_enviado: "Nada foi enviado (falha antes do envio). O documento continua pendente de transmissão.",
  sefaz_indisponivel: "A SEFAZ ainda está indisponível. A NFC-e continua PENDENTE (NÃO autorizada, NÃO emitida), com o mesmo número, e será retransmitida automaticamente.",
  pendente_post: "NFC-e PENDENTE de autorização (NÃO autorizada). Nenhum DANFE fiscal pode ser impresso antes da autorização: a Dados Jah assina e transmite no mesmo envio. Ela será retransmitida automaticamente, com o mesmo número.",
  sem_requisicao: "A requisição original desta NFC-e não foi preservada (emitida antes da Migration 44): não é possível retransmitir automaticamente. Acione o suporte fiscal.",
};

function mapearErroRpc(msg: string): { status: number; codigo: string; mensagem: string } | null {
  const regras: Array<[string, number, string]> = [
    ["FISCAL_CTG_MOTOR_NAO_CONFIRMADO", 503, "capacidade_nao_confirmada"], ["FISCAL_CTG_EM_ANDAMENTO", 409, "em_andamento"],
    ["FISCAL_CTG_CONCILIACAO_PENDENTE", 409, "conciliacao_pendente"], ["FISCAL_CTG_ESTADO", 409, "estado_invalido"],
    ["FISCAL_CTG_XML_INVALIDO", 422, "xml_invalido"], ["FISCAL_CTG_QRCODE_INVALIDO", 422, "qrcode_invalido"],
    ["FISCAL_CTG_IDENTIDADE", 422, "identidade_alterada"], ["não encontrado", 404, "nao_encontrado"],
  ];
  for (const [trecho, status, codigo] of regras) if (msg.includes(trecho)) return { status, codigo, mensagem: msg.replace(/^.*?(FISCAL_[A-Z_]+):\s*/, "").slice(0, 300) };
  return null;
}


// ---------------------------------------------------------------------
// Transmissão do XML JÁ ASSINADO/IMPRESSO (contrato inerte por padrão). Extraída de "transmitir" sem alterar a lógica (Migration 44: o ciclo
// automático também a usa). Devolve { http, body }.
// ---------------------------------------------------------------------
type Resp = { http: number; body: Record<string, unknown> };
async function transmitirXmlAssinado(admin: ClienteAdmin, empresaId: string, ctgId: string, doc: { motor: string; documento_fiscal_id: string }): Promise<Resp> {
  const responder = (body: unknown, status = 200): Resp => ({ http: status, body: body as Record<string, unknown> });
  const lido = lerContratoContingencia(Deno.env.get("DADOSJAH_CONTINGENCIA_CONTRATO"));
  if (!lido.ok) {
    logFiscal("ctg_integracao_pendente", { empresaId, ctgId, motivo: lido.erro });
    return responder({ status: "integracao_pendente", mensagem: MENSAGENS.integracao_pendente, motivo: lido.erro }, 503);
  }
  const contrato = lido.contrato;
  const token = await obterTokenUsuario(admin, empresaId);
  if (!token) {
    // Falha ANTES de qualquer envio: nada saiu (o lease ainda não foi tomado).
    return responder({ status: "nao_enviado", mensagem: MENSAGENS.nao_enviado + " (credenciais da Dados Jah indisponíveis)." }, 502);
  }

  const { data: inicio, error: iniErr } = await admin.rpc("fiscal_contingencia_transmissao_iniciar", { p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_motor: doc.motor });
  if (iniErr) {
    const m = mapearErroRpc(String(iniErr.message ?? ""));
    if (m) return responder({ status: m.codigo, mensagem: m.mensagem }, m.status);
    logFiscal("ctg_falha_iniciar_transmissao", { empresaId, ctgId, codigo: iniErr.code ?? null });
    return responder({ error: "Não foi possível iniciar a transmissão." }, 500);
  }
  const ini = inicio as Record<string, unknown>;
  if (ini.bloqueado === true) return responder({ status: "resultado_desconhecido", mensagem: String(ini.mensagem ?? MENSAGENS.resultado_desconhecido) }, 409);
  const lease = String(ini.lease_token ?? "");
  const xml = String(ini.xml_assinado ?? "");
  const chave = String(ini.chave_acesso ?? "");
  const tpAmb = String(ini.tpAmb ?? "");

  const aplicar = async (resultado: Record<string, unknown>) => {
    const { data, error } = await admin.rpc("fiscal_contingencia_aplicar_resultado", {
      p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_lease_token: lease, p_origem: "transmissao", p_resultado: resultado,
    });
    if (error) { logFiscal("ctg_falha_aplicar_resultado", { empresaId, ctgId, codigo: error.code ?? null }); return null; }
    return data as Record<string, unknown>;
  };

  // montagem da requisição (nada saiu ainda): erro local => "não enviado" com causa comprovada
  let requisicao: { metodo: "POST"; url: string; corpo: string };
  try {
    requisicao = montarRequisicaoTransmissao(DADOSJAH_BASE_URL, contrato.transmitir, { idExternal: doc.documento_fiscal_id, chave, tpAmb, xml });
  } catch (e) {
    await aplicar({ classe: "nao_enviado", causa_nao_enviado: "validacao_local", detalhe: { motivo: e instanceof Error ? e.message : "desconhecido" } });
    return responder({ status: "nao_enviado", mensagem: MENSAGENS.nao_enviado }, 422);
  }

  // envio: UMA tentativa, nunca repete. Qualquer falha depois daqui => resultado DESCONHECIDO.
  let http: number | null = null; let corpo: unknown = null; let falha = false;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_MS);
  try {
    const resp = await fetch(requisicao.url, {
      method: "POST", headers: { Accept: "application/json", "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: requisicao.corpo, signal: controller.signal,
    });
    http = resp.status;
    const texto = await resp.text().catch(() => "");
    if (texto.length <= TAMANHO_MAXIMO_RESPOSTA) { try { corpo = texto ? JSON.parse(texto) : null; } catch { corpo = null; } }
  } catch { falha = true; } finally { clearTimeout(timer); }

  const lida = lerRespostaTransmissao(corpo, contrato.mapa);
  const cls = classificarTransmissao({ http, falhaTransporte: falha, ...lida }, { chave, tpAmb });
  const resultado: Record<string, unknown> = {
    classe: cls.classe, http_status: http, c_stat: lida.cStat && /^[0-9]{1,4}$/.test(lida.cStat) ? lida.cStat : null,
    x_motivo: lida.xMotivo ? lida.xMotivo.slice(0, 300) : null, n_prot: lida.nProt && /^[0-9]{10,20}$/.test(lida.nProt) ? lida.nProt : null,
    chave_resposta: lida.chave && /^[0-9]{44}$/.test(lida.chave) ? lida.chave : null, categoria: cls.motivo,
    detalhe: { motivo: cls.motivo, causa: cls.causa, contrato_confirmado_por: contrato.confirmadoPor },
  };
  if (cls.classe === "autorizada") {
    const conf = lida.xml && xmlAutorizadoConfere(lida.xml, {
      chave, nProt: lida.nProt!, numero: String(ini.nNF), serie: String(ini.serie), cNF: String(ini.cNF), tpAmb,
      cnpj: chave.slice(6, 20), valor: Number(ini.vNF),
    });
    resultado.xml_autorizado = conf ? lida.xml : null;       // XML que não é desta nota NUNCA é gravado
    resultado.dh_recebimento = new Date().toISOString();
  }
  const aplicado = await aplicar(resultado);
  if (!aplicado) {
    return responder({ status: "resultado_desconhecido", mensagem: "A resposta foi recebida mas NÃO pôde ser gravada. NÃO reenvie: consulte a situação pela chave." }, 502);
  }
  const status = String(aplicado.status ?? cls.classe);
  const chaveMsg = status === "autorizado" ? "autorizado" : status === "rejeitado" ? "rejeitado" : status === "denegado" ? "denegado" : "resultado_desconhecido";
  logFiscal("ctg_transmissao_concluida", { empresaId, ctgId, classe: cls.classe, motivo: cls.motivo });
  return responder({
    status, mensagem: MENSAGENS[chaveMsg], causa: MENSAGEM_CAUSA[cls.causa], cStat: resultado.c_stat, xMotivo: resultado.x_motivo,
    autorizada: aplicado.autorizada === true, fora_de_prazo: aplicado.fora_de_prazo === true,
  });
}


// ---------------------------------------------------------------------
// Migration 44 — envio por re-POST da requisição ORIGINAL com tpEmis=9 (modo "emissao_post_tpemis9")
// ---------------------------------------------------------------------
const TIMEOUT_POST_MS = 60_000;

/** Uma tentativa de envio (UMA só, nunca repete). origem "usuario" = botão do PDV/Fiscal; "cron" = ciclo automático. */
async function enviarPost(
  admin: ClienteAdmin, empresaId: string, ctgId: string, origem: "usuario" | "cron",
): Promise<Resp & { inerte?: boolean; fallbackXml?: boolean }> {
  // 1. credenciais ANTES de tomar o lease: sem token nada sai e nada muda.
  const token = await obterTokenUsuario(admin, empresaId);
  if (!token) return { http: 502, body: { status: "nao_enviado", mensagem: MENSAGENS.nao_enviado + " (credenciais da Dados Jah indisponíveis)." } };

  // 2. início no banco: motor/capacidade, estado, marcador, requisição preservada, lease. Recusa antes de qualquer envio.
  const { data, error } = await admin.rpc("fiscal_ctg_auto_iniciar", { p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_origem: origem });
  if (error) {
    const msg = String(error.message ?? "");
    if (error.code === "42883" || error.code === "PGRST202" || /could not find the function|does not exist/i.test(msg) || msg.includes("FISCAL_CTG_MOTOR_NAO_CONFIRMADO")) {
      return { http: 503, inerte: true, body: { status: "integracao_pendente", mensagem: MENSAGENS.preparo_pendente } };
    }
    if (msg.includes("FISCAL_CTG_ESTADO") && msg.includes("XML assinado")) return { http: 409, fallbackXml: true, body: { status: "estado_invalido", mensagem: "O documento já tem XML assinado: use a transmissão do XML." } };
    if (msg.includes("FISCAL_CTG_SEM_REQUISICAO")) return { http: 422, body: { status: "sem_requisicao", mensagem: MENSAGENS.sem_requisicao } };
    if (msg.includes("FISCAL_CTG_LIMITE_TENTATIVAS")) return { http: 429, body: { status: "limite_de_tentativas", mensagem: "O limite de tentativas automáticas foi atingido: a retransmissão passa a ser manual (Fiscal › Notas em contingência)." } };
    if (msg.includes("FISCAL_CTG_AUTOMATICA_DESLIGADA")) return { http: 409, body: { status: "automatica_desligada", mensagem: "A retransmissão automática está desligada." } };
    const m = mapearErroRpc(msg);
    if (m) return { http: m.status, body: { status: m.codigo, mensagem: m.mensagem } };
    logFiscal("ctg_auto_falha_iniciar", { empresaId, ctgId, codigo: error.code ?? null });
    return { http: 500, body: { error: "Não foi possível iniciar a tentativa." } };
  }
  // Resposta vazia do banco = a tentativa NÃO foi iniciada (nada saiu): trata como modo inerte.
  if (!data || typeof data !== "object") return { http: 503, inerte: true, body: { status: "integracao_pendente", mensagem: MENSAGENS.preparo_pendente } };
  const ini = data as Record<string, unknown>;
  if (ini.bloqueado === true) return { http: 409, body: { status: "resultado_desconhecido", mensagem: String(ini.mensagem ?? MENSAGENS.resultado_desconhecido) } };
  const lease = String(ini.lease_token ?? "");
  const id: IdentidadeCtgAuto = {
    ctg_documento_id: ctgId, documento_fiscal_id: String(ini.documento_fiscal_id ?? ""), tpAmb: String(ini.tpAmb ?? ""), serie: String(ini.serie ?? ""),
    nNF: String(ini.nNF ?? ""), cNF: String(ini.cNF ?? ""), chave_acesso: String(ini.chave_acesso ?? ""), dhEmi: String(ini.dhEmi ?? ""),
    dhCont: String(ini.dhCont ?? ""), xJust: String(ini.xJust ?? ""), vNF: String(ini.vNF ?? ""),
  };
  const cstats = Array.isArray(ini.cstat_indisponibilidade) ? (ini.cstat_indisponibilidade as unknown[]).map(String) : ["108", "109"];

  const aplicar = async (resultado: Record<string, unknown>) => {
    const { data: r, error: e } = await admin.rpc("fiscal_ctg_auto_aplicar_resultado", {
      p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_lease_token: lease, p_resultado: resultado,
    });
    if (e) { logFiscal("ctg_auto_falha_aplicar_resultado", { empresaId, ctgId, codigo: e.code ?? null }); return null; }
    return r as Record<string, unknown>;
  };

  // 3. montagem (nada saiu ainda): divergência com a identidade congelada => "não enviado" (validação local) e NENHUM envio.
  let montada: { corpo: string };
  try {
    montada = montarRequisicaoContingencia(ini.requisicao, id);
  } catch (e) {
    const motivo = e instanceof RequisicaoDivergente ? e.motivo : "erro_montagem";
    await aplicar({ classe: "nao_enviado", causa_nao_enviado: "validacao_local", detalhe: { motivo } });
    logFiscal("ctg_auto_requisicao_divergente", { empresaId, ctgId, motivo });
    return { http: 422, body: { status: "nao_enviado", mensagem: MENSAGENS.nao_enviado + " (a requisição preservada não confere com a identidade congelada da nota).", motivo } };
  }

  // 4. envio: UMA tentativa. Qualquer falha depois daqui => resultado DESCONHECIDO (consulta antes de reenviar).
  let http: number | null = null; let corpoTexto = ""; let falha = false; let erroTransporte: unknown;
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), TIMEOUT_POST_MS);
  try {
    const resp = await fetch(`${DADOSJAH_BASE_URL}/nfce?tpDanfe=Cupom`, {
      method: "POST", headers: { Accept: "application/json", "Content-Type": "application/json", Authorization: `Bearer ${token}` },
      body: montada.corpo, signal: controller.signal,
    });
    http = resp.status;
    const texto = await resp.text().catch(() => "");
    corpoTexto = texto.length <= TAMANHO_MAXIMO_RESPOSTA ? texto : "";
  } catch (e) { falha = true; erroTransporte = e; } finally { clearTimeout(timer); }

  const resultado = classificarRespostaPost({ http, corpoTexto, falhaTransporte: falha, erroTransporte }, id, cstats, [token]);
  const aplicado = await aplicar(resultado);
  if (!aplicado) {
    return { http: 502, body: { status: "resultado_desconhecido", mensagem: "A resposta foi recebida mas NÃO pôde ser gravada. NÃO reenvie: o ciclo consultará a situação pela chave." } };
  }
  const status = String(aplicado.status ?? "");
  logFiscal("ctg_auto_envio_concluido", { empresaId, ctgId, origem, classe: resultado.classe, categoria: resultado.categoria ?? null, status });
  const comum = { cStat: resultado.c_stat ?? null, xMotivo: resultado.x_motivo ?? null };
  if (status === "autorizado") return { http: 200, body: { status, mensagem: MENSAGENS.autorizado, ...comum, autorizada: true, fora_de_prazo: aplicado.fora_de_prazo === true } };
  if (status === "rejeitado") return { http: 200, body: { status, mensagem: MENSAGENS.rejeitado, ...comum, autorizada: false } };
  if (status === "denegado") return { http: 200, body: { status, mensagem: MENSAGENS.denegado, ...comum, autorizada: false } };
  if (status === "resultado_desconhecido") return { http: 200, body: { status, mensagem: MENSAGENS.resultado_desconhecido, ...comum, autorizada: false, pendente: true } };
  // "preparando": nada foi processado — SEFAZ indisponível (cStat 108/109) ou falha local antes do envio
  const sefazFora = resultado.causa_nao_enviado === "sefaz_servico_indisponivel";
  return { http: 200, body: { status: sefazFora ? "sefaz_indisponivel" : "nao_enviado", mensagem: sefazFora ? MENSAGENS.sefaz_indisponivel : MENSAGENS.nao_enviado, ...comum, autorizada: false, pendente: true } };
}

/** Consulta em modo servidor (cron): chama fiscal-consultar-documento com o segredo do ciclo. Devolve o "resultado" da consulta ou null. */
async function consultarServidor(empresaId: string, documentoFiscalId: string): Promise<string | null> {
  const url = Deno.env.get("SUPABASE_URL"); const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY"); const segredo = Deno.env.get("FISCAL_CTG_CRON_SECRET");
  if (!url || !key || !segredo) return null;
  try {
    const resp = await fetch(`${url}/functions/v1/fiscal-consultar-documento`, {
      method: "POST", signal: AbortSignal.timeout(100_000),
      headers: { "Content-Type": "application/json", Authorization: `Bearer ${key}`, apikey: key, "x-florest-cron-secret": segredo },
      body: JSON.stringify({ documento_fiscal_id: documentoFiscalId, empresa_id: empresaId }),
    });
    const j = await resp.json().catch(() => null) as Record<string, unknown> | null;
    if (typeof j?.resultado === "string") return j.resultado;
    return typeof j?.status === "string" ? j.status : "inconclusiva";
  } catch { return null; }
}

/** Ciclo automático (cron). Cada documento é independente; falha em um nunca interrompe os demais. Rejeição/denegação nunca é reenviada. */
async function executarCiclo(admin: ClienteAdmin): Promise<Record<string, unknown>> {
  const inicio = Date.now();
  const { data, error } = await admin.rpc("fiscal_ctg_auto_pendentes", { p_limite: 10 });
  if (error) {
    const ausente = error.code === "42883" || error.code === "PGRST202";
    if (!ausente) logFiscal("ctg_ciclo_falha_listar", { codigo: error.code ?? null });
    return { status: ausente ? "inativo" : "erro", processados: 0 };
  }
  const lista = data as { ativo?: boolean; itens?: Array<Record<string, unknown>> } | null;
  if (!lista?.ativo) return { status: "inativo", processados: 0 };
  const contratoXml = lerContratoContingencia(Deno.env.get("DADOSJAH_CONTINGENCIA_CONTRATO")).ok;
  const resumo: Array<Record<string, unknown>> = [];
  for (const it of lista.itens ?? []) {
    if (Date.now() - inicio > 100_000) break;                               // orçamento de tempo da função
    const empresaId = String(it.empresa_id ?? ""); const ctgId = String(it.ctg_documento_id ?? ""); const acao = String(it.acao ?? "");
    if (!UUID_RE.test(empresaId) || !UUID_RE.test(ctgId)) continue;
    try {
      if (acao === "transmitir_post") {
        const r = await enviarPost(admin, empresaId, ctgId, "cron");
        resumo.push({ ctgId, acao, status: r.body.status ?? null });
      } else if (acao === "consultar") {
        const resultado = await consultarServidor(empresaId, String(it.documento_fiscal_id ?? ""));
        const { error: e2 } = await admin.rpc("fiscal_ctg_auto_pos_consulta", { p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_resultado: resultado ?? "erro_integracao" });
        if (e2) logFiscal("ctg_ciclo_falha_pos_consulta", { empresaId, ctgId, codigo: e2.code ?? null });
        resumo.push({ ctgId, acao, resultado: resultado ?? "erro_integracao" });
      } else if (acao === "transmitir_xml" && contratoXml) {
        const { data: d, error: e3 } = await admin.from("fiscal_contingencia_documentos").select("motor, documento_fiscal_id").eq("id", ctgId).eq("empresa_id", empresaId).maybeSingle();
        if (e3 || !d) continue;
        const r = await transmitirXmlAssinado(admin, empresaId, ctgId, d as { motor: string; documento_fiscal_id: string });
        resumo.push({ ctgId, acao, status: r.body.status ?? null });
      }
    } catch (e) {
      logFiscal("ctg_ciclo_excecao", { empresaId, ctgId, acao, erro: e instanceof Error ? e.name : "desconhecido" });
    }
  }
  return { status: "ok", processados: resumo.length, resumo };
}

Deno.serve(async (req: Request) => {
  const cors = decideCors(req, origensPermitidasEnv());
  if (cors.tipo === "negada") return jsonResponse({ error: "Origem não permitida." }, 403);
  const corsHeaders = cors.tipo === "permitida" ? cors.headers : {};
  const responder = (body: unknown, status = 200) => jsonResponse(body, status, corsHeaders);
  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
  if (req.method !== "POST") return responder({ error: "Método não permitido." }, 405);

  // 0. Ciclo automático (cron): autenticado SOMENTE pelo segredo FISCAL_CTG_CRON_SECRET (comparação em tempo constante). Sem segredo => 401.
  const cabecalhoCron = req.headers.get("x-florest-cron-secret");
  if (cabecalhoCron !== null) {
    const segredoCron = Deno.env.get("FISCAL_CTG_CRON_SECRET") ?? "";
    if (segredoCron.length < 24 || !(await igualSeguro(cabecalhoCron, segredoCron))) return responder({ error: "Não autorizado." }, 401);
    const corpoCron = await req.json().catch(() => null);
    if (corpoCron?.acao !== "ciclo") return responder({ error: "Ação inválida." }, 400);
    return responder(await executarCiclo(criarClienteAdmin()));
  }

  // 1. Autenticação / perfil (RLS) — empresa_id nunca vem do corpo.
  const authHeader = req.headers.get("Authorization");
  if (!authHeader) return responder({ error: "Não autenticado." }, 401);
  const supabaseUser = criarClienteUsuario(authHeader);
  const { data: userData, error: userError } = await supabaseUser.auth.getUser();
  if (userError || !userData?.user) return responder({ error: "Sessão inválida." }, 401);
  const { data: perfil, error: perfilError } = await supabaseUser.from("perfis").select("empresa_id, papel, permissoes, ativo").eq("id", userData.user.id).single();
  if (perfilError || !perfil?.empresa_id || perfil.ativo !== true) return responder({ error: "Usuário sem empresa vinculada." }, 403);
  const empresaId = perfil.empresa_id as string;
  const permissoes: string[] = Array.isArray(perfil.permissoes) ? (perfil.permissoes as string[]) : [];
  const dono = perfil.papel === "proprietario";
  const temFiscal = dono || permissoes.includes("fiscal");
  const temPdv = dono || permissoes.includes("pdv");

  const body = await req.json().catch(() => null);
  const acao = typeof body?.acao === "string" ? body.acao : "";
  const ctgId = typeof body?.ctg_documento_id === "string" ? body.ctg_documento_id.trim() : "";
  if (!UUID_RE.test(ctgId)) return responder({ error: "Informe ctg_documento_id." }, 400);
  if (acao !== "registrar_preparo" && acao !== "transmitir" && acao !== "preparar") return responder({ error: "Ação inválida." }, 400);
  if (acao === "transmitir" && !temFiscal) return responder({ error: "Você não tem permissão para transmitir documentos fiscais. É necessário o módulo Fiscal." }, 403);
  if ((acao === "registrar_preparo" || acao === "preparar") && !(temFiscal || temPdv)) return responder({ error: "Você não tem permissão para emitir documentos fiscais." }, 403);

  // 2. Documento (cliente do usuário/RLS): empresa conferida pelo banco.
  const { data: docBruto, error: docErr } = await supabaseUser.rpc("fiscal_contingencia_obter", { p_ctg_documento_id: ctgId });
  if (docErr || !docBruto) {
    if (String(docErr?.message ?? "").includes("não encontrado")) return responder({ error: "Documento de contingência não encontrado para esta empresa." }, 404);
    if (docErr?.code === "42501") return responder({ error: "Você não tem permissão para consultar a contingência fiscal." }, 403);
    logFiscal("ctg_falha_obter", { empresaId, ctgId, codigo: docErr?.code ?? null });
    return responder({ error: "Não foi possível ler o documento de contingência." }, 500);
  }
  const doc = docBruto as IdentidadeContingencia & { status: string; documento_fiscal_id: string; motor: string; contingencia_id: string };

  const admin = criarClienteAdmin();


  // ===================================================================
  // preparar: Migration 44 — modo re-POST tpEmis=9 (requisição original preservada). Se o banco ainda não tem a Migration 44 ou o modo não
  // está confirmado (capacidade emissao_post_tpemis9), segue INERTE como antes: 503 sem chamada externa e sem alterar nada.
  // ===================================================================
  if (acao === "preparar") {
    if (doc.status !== "preparando") return responder({ error: `O documento está "${doc.status}" e não aceita novo preparo.` }, 409);
    const r = await enviarPost(admin, empresaId, ctgId, "usuario");
    if (r.inerte) {
      logFiscal("ctg_preparar_integracao_pendente", { empresaId, ctgId });
      return responder({ status: "integracao_pendente", mensagem: MENSAGENS.preparo_pendente }, 503);
    }
    return responder(r.body, r.http);
  }

  // ===================================================================
  // registrar_preparo (caminho legado, XML do navegador): conferência estrutural e gravação via service_role (o banco revalida).
  // DESLIGADO por padrão.
  // ===================================================================
  if (acao === "registrar_preparo") {
    if (Deno.env.get("FISCAL_CTG_PREPARO_NAVEGADOR") !== "sim") return responder({ status: "preparo_desabilitado", mensagem: MENSAGENS.preparo_desabilitado }, 503);
    if (doc.motor !== "local") return responder({ status: "capacidade_nao_confirmada", mensagem: "Este documento usa o motor da Dados Jah: o XML não pode ser enviado pelo navegador." }, 409);
    if (doc.status !== "preparando") return responder({ error: `O documento está "${doc.status}" e não aceita novo preparo.` }, 409);
    const xml = typeof body?.xml === "string" ? body.xml : "";
    const qrUrl = typeof body?.qr_url === "string" ? body.qr_url : "";
    const cnpjEmit = String(body?.identidade?.cnpj_emit ?? "").replace(/\D/g, "");
    const destDoc = String(body?.identidade?.dest_doc ?? "").replace(/\D/g, "");
    if (!xml || xml.length > TAMANHO_MAXIMO_XML) return responder({ error: "XML ausente ou grande demais." }, 400);
    const diverg = divergenciasXmlContingencia(xml, doc, { cnpj_emit: cnpjEmit, dest_doc: destDoc });
    if (!qrUrl.includes(doc.chave_acesso)) diverg.push("qrcode_sem_chave");
    if (diverg.length > 0) {
      logFiscal("ctg_preparo_recusado", { empresaId, ctgId, divergencias: diverg.slice(0, 10) });
      return responder({ status: "recusado", mensagem: "O XML recebido não confere com a identidade fiscal congelada do documento. Nada foi gravado.", divergencias: diverg }, 422);
    }
    const { data, error } = await admin.rpc("fiscal_contingencia_registrar_preparo", {
      p_empresa_id: empresaId, p_ctg_documento_id: ctgId, p_xml: xml, p_identidade: { cnpj_emit: cnpjEmit, dest_doc: destDoc }, p_qr_url: qrUrl, p_motor: "local",
    });
    if (error) {
      const m = mapearErroRpc(String(error.message ?? ""));
      if (m) return responder({ status: m.codigo, mensagem: m.mensagem }, m.status);
      logFiscal("ctg_falha_registrar_preparo", { empresaId, ctgId, codigo: error.code ?? null });
      return responder({ error: "Não foi possível gravar o preparo." }, 500);
    }
    return responder({ status: "preparado", mensagem: "Documento preparado. A NFC-e AINDA NÃO está emitida (só após imprimir o DANFE) e NÃO está autorizada.", ...(data as object) });
  }


  // ===================================================================
  // transmitir. Documento SEM XML assinado (preparando/resultado_desconhecido): re-POST da requisição original (Migration 44). O banco recusa
  // (sem alterar nada) se o modo não estiver confirmado, se houver resultado incerto sem liberação ou se faltar a requisição.
  // Documento com XML assinado: caminho do XML (contrato inerte por padrão), como antes.
  // ===================================================================
  if (doc.status === "preparando" || doc.status === "resultado_desconhecido") {
    const r = await enviarPost(admin, empresaId, ctgId, "usuario");
    if (!r.inerte && !r.fallbackXml) return responder(r.body, r.http);
  }
  const rx = await transmitirXmlAssinado(admin, empresaId, ctgId, doc);
  return responder(rx.body, rx.http);
});

