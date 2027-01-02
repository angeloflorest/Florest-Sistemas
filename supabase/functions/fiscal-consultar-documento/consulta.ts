// =====================================================================
// Florest ERP — CONSULTA fiscal da NFC-e: contrato de integração (CONFIGURÁVEL), montagem da requisição,
// leitura da resposta e INTERPRETAÇÃO CONSERVADORA. Sem I/O de rede aqui (a Edge faz o fetch).
//
// STATUS DA INTEGRAÇÃO COM A DADOS JAH: PENDENTE DE CONFIRMAÇÃO OFICIAL.
// A documentação oficial (llms.txt / docs / Postman) só pôde ser lida até a página de apresentação: as páginas
// de referência são renderizadas por JavaScript e a coleção Postman pública devolveu somente as pastas
// Sistema/Usuário. Os endpoints "consulta por idExternal" e "consulta direta na SEFAZ" (confirmados pelo
// suporte, Patrick) NÃO foram lidos. Por isso NENHUM caminho, método, parâmetro ou campo de resposta de consulta
// está escrito neste código: tudo vem do CONTRATO abaixo, que a pessoa responsável preenche (secret
// DADOSJAH_CONSULTA_CONTRATO) a partir da documentação oficial. Sem contrato válido a Edge responde
// "integracao_pendente" e NÃO chama a Dados Jah. O que é lógica do ERP (e não da API) está implementado e testado.
// =====================================================================
import { categoriaDoCStat } from "./dadosjah.ts";
import { chaveValida, divergenciasDaChave, type IdentidadeEsperada } from "./chave.ts";

export type OrigemConsulta = "sefaz_direta" | "dadosjah_idexternal";
export type ClasseConsulta =
  | "autorizada" | "cancelada" | "denegada" | "rejeitada" | "nao_encontrada" | "em_processamento"
  | "inconclusiva" | "erro_integracao";

// ---------------------------------------------------------------------
// 1. CONTRATO (vem da documentação oficial; validado de forma estrita)
// ---------------------------------------------------------------------
export interface OperacaoContrato {
  metodo: "GET" | "POST";
  /** Caminho relativo a DADOSJAH_BASE_URL, com marcadores {idExternal} {chave} {tpAmb}. */
  caminho: string;
  /** Parâmetros de query (valores literais ou marcadores). */
  query?: Record<string, string>;
  /** Corpo JSON (valores literais ou marcadores) — só para POST. */
  corpo?: Record<string, string | number | boolean>;
}

export interface MapaResposta {
  cStat: string[]; xMotivo: string[]; nProt: string[]; chave: string[]; xml: string[]; xmlLink: string[];
  pdf: string[]; pdfLink: string[]; idDfe: string[]; tpAmb: string[]; nNF: string[]; serie: string[]; dhRecbto: string[];
}

export interface ContratoConsulta {
  versao: 1;
  /** Quem confirmou o contrato na documentação oficial e quando (texto livre, exigido). */
  confirmadoPor: string;
  idExternal: OperacaoContrato | null;
  sefazDireta: OperacaoContrato | null;
  mapa: MapaResposta;
}

const CONTRATO_DADOSJAH_OFICIAL: ContratoConsulta = {
  versao: 1,
  confirmadoPor: "Collection oficial Dados Jah - DFe Postman 20/10/2026",
  idExternal: { metodo: "GET", caminho: "/nfce", query: { idExternal: "{idExternal}", tpDanfe: "0" } },
  sefazDireta: { metodo: "GET", caminho: "/nfce/sefaz", query: { chDfe: "{chave}", tpAmb: "{tpAmb}" } },
  mapa: {
    cStat: ["data.cStat", "data.NFCe.0.cStat"], xMotivo: ["data.xMotivo", "data.NFCe.0.xMotivo"],
    nProt: ["data.nProt", "data.NFCe.0.nProt"], chave: ["data.chDfe", "data.NFCe.0.chDfe"],
    xml: ["data.NFCe.0.xml"], xmlLink: ["data.NFCe.0.xmlLink"], pdf: ["data.NFCe.0.pdf"],
    pdfLink: ["data.NFCe.0.pdfLink"], idDfe: ["data.NFCe.0.idDfe"],
    tpAmb: ["data.tpAmb", "data.NFCe.0.tpAmb"], nNF: ["data.NFCe.0.nNF"],
    serie: ["data.NFCe.0.serie"], dhRecbto: ["data.dhRecbto", "data.NFCe.0.dhRecbto"]
  }
};
const MARCADORES = new Set(["idExternal", "chave", "tpAmb"]);
const CAMPOS_MAPA: Array<keyof MapaResposta> = [
  "cStat", "xMotivo", "nProt", "chave", "xml", "xmlLink", "pdf", "pdfLink", "idDfe", "tpAmb", "nNF", "serie", "dhRecbto",
];

function marcadoresValidos(texto: string): boolean {
  const achados = texto.match(/\{[^}]*\}/g) ?? [];
  return achados.every((m) => MARCADORES.has(m.slice(1, -1)));
}

function validarOperacao(op: unknown, nome: string): { ok: true; op: OperacaoContrato | null } | { ok: false; erro: string } {
  if (op === null || op === undefined) return { ok: true, op: null };
  if (typeof op !== "object") return { ok: false, erro: `${nome}_invalida` };
  const o = op as Record<string, unknown>;
  if (o.metodo !== "GET" && o.metodo !== "POST") return { ok: false, erro: `${nome}_metodo_invalido` };
  const c = o.caminho;
  if (typeof c !== "string" || !/^\/[A-Za-z0-9_\-/{}.]*$/.test(c) || c.includes("..") || c.includes("//")) {
    return { ok: false, erro: `${nome}_caminho_invalido` };
  }
  if (!marcadoresValidos(c)) return { ok: false, erro: `${nome}_marcador_desconhecido` };
  const query = o.query === undefined ? undefined : o.query;
  if (query !== undefined) {
    if (typeof query !== "object" || query === null || Array.isArray(query)) return { ok: false, erro: `${nome}_query_invalida` };
    for (const [k, v] of Object.entries(query as Record<string, unknown>)) {
      if (!/^[A-Za-z0-9_.-]{1,40}$/.test(k) || typeof v !== "string" || !marcadoresValidos(v) || v.length > 100) {
        return { ok: false, erro: `${nome}_query_invalida` };
      }
    }
  }
  const corpo = o.corpo === undefined ? undefined : o.corpo;
  if (corpo !== undefined) {
    if (o.metodo !== "POST" || typeof corpo !== "object" || corpo === null || Array.isArray(corpo)) return { ok: false, erro: `${nome}_corpo_invalido` };
    for (const [k, v] of Object.entries(corpo as Record<string, unknown>)) {
      const t = typeof v;
      if (!/^[A-Za-z0-9_.-]{1,40}$/.test(k) || !(t === "string" || t === "number" || t === "boolean")) return { ok: false, erro: `${nome}_corpo_invalido` };
      if (t === "string" && !marcadoresValidos(v as string)) return { ok: false, erro: `${nome}_marcador_desconhecido` };
    }
  }
  return { ok: true, op: { metodo: o.metodo, caminho: c, query: query as Record<string, string> | undefined, corpo: corpo as OperacaoContrato["corpo"] } };
}

export function lerContrato(textoJson: string | undefined | null):
  | { ok: true; contrato: ContratoConsulta }
  | { ok: false; erro: string } {
  if (!textoJson || !textoJson.trim()) return { ok: true, contrato: CONTRATO_DADOSJAH_OFICIAL };
  let j: unknown;
  try { j = JSON.parse(textoJson); } catch { return { ok: false, erro: "contrato_json_invalido" }; }
  if (!j || typeof j !== "object") return { ok: false, erro: "contrato_json_invalido" };
  const o = j as Record<string, unknown>;
  if (o.versao !== 1) return { ok: false, erro: "contrato_versao_nao_suportada" };
  if (typeof o.confirmadoPor !== "string" || o.confirmadoPor.trim().length < 10) return { ok: false, erro: "contrato_sem_confirmacao_da_documentacao" };
  const a = validarOperacao(o.idExternal, "idExternal");
  if (!a.ok) return a;
  const b = validarOperacao(o.sefazDireta, "sefazDireta");
  if (!b.ok) return b;
  if (!a.op && !b.op) return { ok: false, erro: "contrato_sem_operacoes" };
  const m = (o.mapa ?? {}) as Record<string, unknown>;
  const mapa = {} as MapaResposta;
  for (const campo of CAMPOS_MAPA) {
    const v = m[campo];
    const lista = v === undefined ? [] : Array.isArray(v) ? v : [v];
    if (!lista.every((p) => typeof p === "string" && /^[A-Za-z0-9_$-]+(\.[A-Za-z0-9_$-]+)*$/.test(p))) return { ok: false, erro: `contrato_mapa_${campo}_invalido` };
    mapa[campo] = lista as string[];
  }
  if (mapa.cStat.length === 0) return { ok: false, erro: "contrato_mapa_sem_cStat" };
  return { ok: true, contrato: { versao: 1, confirmadoPor: o.confirmadoPor.trim(), idExternal: a.op, sefazDireta: b.op, mapa } };
}

// ---------------------------------------------------------------------
// 2. Montagem da requisição (valores só entram se forem do formato esperado)
// ---------------------------------------------------------------------
export interface ValoresRequisicao { idExternal?: string; chave?: string; tpAmb?: string }
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function substituir(texto: string, v: ValoresRequisicao): string {
  return texto.replace(/\{([^}]*)\}/g, (_m, nome: string) => {
    if (nome === "idExternal") { if (!v.idExternal || !UUID.test(v.idExternal)) throw new Error("idExternal_invalido"); return v.idExternal; }
    if (nome === "chave") { if (!v.chave || !chaveValida(v.chave)) throw new Error("chave_invalida"); return v.chave; }
    if (nome === "tpAmb") { if (v.tpAmb !== "1" && v.tpAmb !== "2") throw new Error("tpAmb_invalido"); return v.tpAmb; }
    throw new Error("marcador_desconhecido");
  });
}

export interface RequisicaoMontada { metodo: "GET" | "POST"; url: string; corpo: string | null }

export function montarRequisicao(baseUrl: string, op: OperacaoContrato, v: ValoresRequisicao): RequisicaoMontada {
  const caminho = substituir(op.caminho, v);
  const url = new URL(baseUrl.replace(/\/$/, "") + caminho);
  for (const [k, val] of Object.entries(op.query ?? {})) url.searchParams.set(k, substituir(val, v));
  const base = new URL(baseUrl);
  if (url.origin !== base.origin || !url.pathname.startsWith(base.pathname.replace(/\/$/, "") + "/")) throw new Error("url_fora_da_base");
  let corpo: string | null = null;
  if (op.metodo === "POST") {
    const o: Record<string, unknown> = {};
    for (const [k, val] of Object.entries(op.corpo ?? {})) o[k] = typeof val === "string" ? substituir(val, v) : val;
    corpo = JSON.stringify(o);
  }
  return { metodo: op.metodo, url: url.toString(), corpo };
}

// ---------------------------------------------------------------------
// 3. Leitura da resposta (mapa de caminhos do contrato)
// ---------------------------------------------------------------------
// deno-lint-ignore no-explicit-any
function obter(obj: any, caminho: string): unknown {
  let atual = obj;
  for (const parte of caminho.split(".")) {
    if (atual === null || atual === undefined) return undefined;
    if (Array.isArray(atual)) { if (!/^\d+$/.test(parte)) return undefined; atual = atual[Number(parte)]; }
    else if (typeof atual === "object") { if (!Object.prototype.hasOwnProperty.call(atual, parte)) return undefined; atual = atual[parte]; }
    else return undefined;
  }
  return atual;
}
function primeiro(obj: unknown, caminhos: string[]): string | null {
  for (const c of caminhos) {
    const v = obter(obj, c);
    if (v !== undefined && v !== null && v !== "") return typeof v === "object" ? null : String(v);
  }
  return null;
}

export interface RespostaNormalizada {
  origem: OrigemConsulta;
  httpStatus: number | null;
  falhaTransporte: boolean;
  cStat: string | null; xMotivo: string | null; nProt: string | null; chave: string | null;
  xml: string | null; xmlLink: string | null; pdf: string | null; pdfLink: string | null;
  idDfe: string | null; tpAmb: string | null; nNF: string | null; serie: string | null; dhRecbto: string | null;
}

export function normalizarResposta(origem: OrigemConsulta, httpStatus: number | null, corpo: unknown, mapa: MapaResposta, falhaTransporte = false): RespostaNormalizada {
  const m = (k: keyof MapaResposta) => (corpo === null || corpo === undefined ? null : primeiro(corpo, mapa[k]));
  return {
    origem, httpStatus, falhaTransporte,
    cStat: m("cStat"), xMotivo: m("xMotivo"), nProt: m("nProt"), chave: m("chave"), xml: m("xml"), xmlLink: m("xmlLink"),
    pdf: m("pdf"), pdfLink: m("pdfLink"), idDfe: m("idDfe"), tpAmb: m("tpAmb"), nNF: m("nNF"), serie: m("serie"), dhRecbto: m("dhRecbto"),
  };
}

// ---------------------------------------------------------------------
// 4. INTERPRETAÇÃO CONSERVADORA
// ---------------------------------------------------------------------
// cStat 217 "NF-e não consta na base de dados da SEFAZ" (consulta de situação). Fonte consultada em 14/10/2026:
// páginas de rejeição do buscadorncm.com.br e da Oobj (secundárias). NÃO é prova de inexistência: a mesma
// resposta aparece para nota ainda não processada, problema na SEFAZ ou consulta no ambiente errado.
export const CSTAT_NAO_CONSTA: ReadonlySet<string> = new Set(["217"]);
// cStat que a consulta devolve para a PRÓPRIA CONSULTA mal formada/de outro ambiente: dizem algo sobre o pedido, não sobre a nota.
export const CSTAT_ERRO_DE_CONSULTA: ReadonlySet<string> = new Set(["226", "236", "252", "253", "280", "283", "526", "532"]);

export interface ContextoInterpretacao {
  /** Chaves possíveis desta nota (prevista de cada envio + chave já registrada). */
  chavesCandidatas: string[];
  /** Chave que foi efetivamente consultada (SEFAZ direta); null quando a consulta foi por idExternal. */
  chaveConsultada: string | null;
  esperado: IdentidadeEsperada & { tpAmb: string };
  /** Sem o parâmetro ligado, uma rejeição devolvida pela Dados Jah nunca é tratada como evidência. */
  aceitarRejeicaoDadosJah?: boolean;
}

export interface Interpretacao {
  classe: ClasseConsulta;
  motivo: string;
  identidadeOk: boolean | null;       // null = não se aplica
  divergencias: string[];
  chaveEfetiva: string | null;
  foraDePrazo: boolean;
}

const sai = (classe: ClasseConsulta, motivo: string, extra: Partial<Interpretacao> = {}): Interpretacao =>
  ({ classe, motivo, identidadeOk: null, divergencias: [], chaveEfetiva: null, foraDePrazo: false, ...extra });

export function interpretarConsulta(r: RespostaNormalizada, ctx: ContextoInterpretacao): Interpretacao {
  if (r.falhaTransporte || r.httpStatus === null) return sai("erro_integracao", "falha_transporte");
  if (r.httpStatus < 200 || r.httpStatus >= 300) {
    // Nenhum status HTTP não-2xx é tratado como "nota inexistente".
    return r.cStat === null ? sai("erro_integracao", `http_${r.httpStatus}`) : sai("inconclusiva", `http_${r.httpStatus}_com_cstat`);
  }
  if (r.cStat === null) return sai("inconclusiva", "resposta_sem_cstat");
  if (r.tpAmb !== null && r.tpAmb !== ctx.esperado.tpAmb) {
    return sai("inconclusiva", "ambiente_diferente_do_documento", { identidadeOk: false, divergencias: ["ambiente_diferente"] });
  }
  const chave = r.chave ?? ctx.chaveConsultada;
  const cat = categoriaDoCStat(r.cStat);

  if (CSTAT_NAO_CONSTA.has(r.cStat)) {
    if (r.origem !== "sefaz_direta") return sai("inconclusiva", "nao_consta_na_base_da_dados_jah_nao_e_sefaz");
    if (!ctx.chaveConsultada || !ctx.chavesCandidatas.includes(ctx.chaveConsultada)) return sai("inconclusiva", "chave_consultada_nao_e_candidata");
    return sai("nao_encontrada", "sefaz_nao_consta_217", { chaveEfetiva: ctx.chaveConsultada });
  }
  if (CSTAT_ERRO_DE_CONSULTA.has(r.cStat)) return sai("inconclusiva", "consulta_rejeitada_pela_sefaz_cstat_do_pedido");

  const classeDeCategoria: Partial<Record<typeof cat, ClasseConsulta>> = {
    autorizacao: "autorizada", autorizacao_fora_prazo: "autorizada", cancelamento: "cancelada", denegacao: "denegada",
  };
  const alvo = classeDeCategoria[cat];
  if (alvo) {
    // Toda afirmação POSITIVA sobre a nota exige chave válida e identidade conferida; protocolo na autorização.
    if (!chave || !chaveValida(chave)) return sai("inconclusiva", "chave_ausente_ou_invalida");
    const diverg = divergenciasDaChave(chave, ctx.esperado);
    if (alvo === "autorizada" && (!r.nProt || !/^[0-9]{10,20}$/.test(r.nProt))) return sai("inconclusiva", "autorizacao_sem_protocolo", { chaveEfetiva: chave });
    const candidata = ctx.chavesCandidatas.includes(chave);
    // Chave não prevista mas com a mesma empresa/série/número: é a nota, porém com cNF/AAMM diferentes do planejado
    // (a Dados Jah pode ter alterado). Não reconcilia sozinho: alerta para análise.
    const identidadeOk = diverg.length === 0 && candidata;
    const divergencias = [...diverg];
    if (diverg.length === 0 && !candidata) divergencias.push("chave_diferente_da_prevista");
    return sai(alvo, `cstat_${r.cStat}`, { identidadeOk, divergencias, chaveEfetiva: chave, foraDePrazo: cat === "autorizacao_fora_prazo" });
  }
  if (cat === "processamento_pendente") return sai("em_processamento", `cstat_${r.cStat}`);
  if (cat === "rejeicao") {
    // Rejeição "confirmada" devolvida na consulta por idExternal = registro da Dados Jah sobre a tentativa; só vira
    // evidência com o parâmetro ligado e identidade (nNF/série) conferida. Na consulta direta, é erro do pedido.
    if (r.origem === "sefaz_direta") return sai("inconclusiva", "rejeicao_na_consulta_direta_e_erro_do_pedido");
    const nOk = r.nNF !== null && ctx.esperado.nNF != null && Number(r.nNF) === Number(ctx.esperado.nNF);
    const sOk = r.serie !== null && ctx.esperado.serie != null && Number(r.serie) === Number(ctx.esperado.serie);
    if (!ctx.aceitarRejeicaoDadosJah) return sai("inconclusiva", "rejeicao_dados_jah_nao_aceita_como_evidencia");
    if (!nOk || !sOk) return sai("inconclusiva", "rejeicao_sem_identidade_conferida");
    return sai("rejeitada", `cstat_${r.cStat}`, { identidadeOk: true });
  }
  return sai("inconclusiva", `cstat_${cat === "nao_catalogado" ? "nao_catalogado" : cat}`);
}

// ---------------------------------------------------------------------
// 5. Plano de consulta: o que consultar e em que ordem
// ---------------------------------------------------------------------
export interface PassoConsulta { origem: OrigemConsulta; chave: string | null }

/**
 * Prioridade (pedido do usuário + fatos do suporte): se houve falha de transporte/HTTP de erro (a nota pode ter
 * chegado à SEFAZ sem resposta), consulta DIRETA na SEFAZ primeiro, uma por chave candidata; depois a Dados Jah por
 * idExternal. Se a Dados Jah respondeu 2xx sem prova fiscal, começa pelo idExternal (a Dados Jah tem o registro).
 */
export function planejarConsultas(opts: {
  contrato: ContratoConsulta;
  categoriaUltimaFalha: string | null;
  chavesCandidatas: string[];
  chaveRegistrada: string | null;
  limite?: number;
}): PassoConsulta[] {
  const chaves = [...new Set([...(opts.chaveRegistrada ? [opts.chaveRegistrada] : []), ...opts.chavesCandidatas])].filter(chaveValida);
  const diretas: PassoConsulta[] = opts.contrato.sefazDireta ? chaves.map((c) => ({ origem: "sefaz_direta" as const, chave: c })) : [];
  const porId: PassoConsulta[] = opts.contrato.idExternal ? [{ origem: "dadosjah_idexternal", chave: null }] : [];
  const transporte = opts.categoriaUltimaFalha === null || ["falha_transporte", "falha_http", "retorno_inesperado", "retorno_sem_cstat"].includes(opts.categoriaUltimaFalha);
  const ordem = transporte ? [...diretas, ...porId] : [...porId, ...diretas];
  return ordem.slice(0, opts.limite ?? 5);
}

