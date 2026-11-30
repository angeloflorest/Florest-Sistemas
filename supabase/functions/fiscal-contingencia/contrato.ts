// =====================================================================
// Florest ERP — CONTRATO de transmissão de NFC-e em contingência (Dados Jah) — CONFIGURÁVEL e INERTE por padrão.
//
// STATUS: NÃO CONFIRMADO. A documentação pública da Dados Jah que foi possível ler NÃO descreve endpoint para transmitir um XML
// já assinado/emitido em contingência (tpEmis=9 + dhCont + xJust), nem confirma que a API preserva a chave/dhEmi/assinatura
// originais. Por isso NENHUM caminho está escrito no código: tudo vem do secret DADOSJAH_CONTINGENCIA_CONTRATO, que só deve ser
// preenchido por quem tem a documentação oficial/confirmação por escrito da Dados Jah. Sem contrato válido: 503
// "integracao_pendente", NENHUMA chamada de rede e NENHUMA alteração no banco.
// =====================================================================
export interface OperacaoTransmissao {
  metodo: "POST";
  caminho: string;                      // relativo a DADOSJAH_BASE_URL; marcadores {idExternal} {chave} {tpAmb}
  query?: Record<string, string>;
  corpo?: Record<string, string | number | boolean>;   // marcadores além dos acima: {xml} {xmlBase64}
}
export interface MapaTransmissao { cStat: string[]; xMotivo: string[]; nProt: string[]; chave: string[]; tpAmb: string[]; xml: string[] }
export interface ContratoContingencia { versao: 1; confirmadoPor: string; transmitir: OperacaoTransmissao; mapa: MapaTransmissao }

const MARC = new Set(["idExternal", "chave", "tpAmb", "xml", "xmlBase64"]);
const CAMPOS: Array<keyof MapaTransmissao> = ["cStat", "xMotivo", "nProt", "chave", "tpAmb", "xml"];
const ok = (t: string) => (t.match(/\{[^}]*\}/g) ?? []).every((m) => MARC.has(m.slice(1, -1)));

export function lerContratoContingencia(texto: string | undefined | null):
  | { ok: true; contrato: ContratoContingencia } | { ok: false; erro: string } {
  if (!texto || !texto.trim()) return { ok: false, erro: "contrato_ausente" };
  let j: unknown;
  try { j = JSON.parse(texto); } catch { return { ok: false, erro: "contrato_json_invalido" }; }
  if (!j || typeof j !== "object") return { ok: false, erro: "contrato_json_invalido" };
  const o = j as Record<string, unknown>;
  if (o.versao !== 1) return { ok: false, erro: "contrato_versao_nao_suportada" };
  if (typeof o.confirmadoPor !== "string" || o.confirmadoPor.trim().length < 10) return { ok: false, erro: "contrato_sem_confirmacao_da_documentacao" };
  const t = o.transmitir as Record<string, unknown> | undefined;
  if (!t || typeof t !== "object" || t.metodo !== "POST") return { ok: false, erro: "transmitir_metodo_invalido" };
  const c = t.caminho;
  if (typeof c !== "string" || !/^\/[A-Za-z0-9_\-/{}.]*$/.test(c) || c.includes("..") || c.includes("//") || !ok(c)) return { ok: false, erro: "transmitir_caminho_invalido" };
  const q = t.query;
  if (q !== undefined) {
    if (typeof q !== "object" || q === null || Array.isArray(q)) return { ok: false, erro: "transmitir_query_invalida" };
    for (const [k, v] of Object.entries(q as Record<string, unknown>)) {
      if (!/^[A-Za-z0-9_.-]{1,40}$/.test(k) || typeof v !== "string" || !ok(v) || v.includes("{xml") || v.length > 100) return { ok: false, erro: "transmitir_query_invalida" };
    }
  }
  const b = t.corpo;
  if (b === undefined || typeof b !== "object" || b === null || Array.isArray(b)) return { ok: false, erro: "transmitir_corpo_invalido" };
  let temXml = false;
  for (const [k, v] of Object.entries(b as Record<string, unknown>)) {
    if (!/^[A-Za-z0-9_.-]{1,40}$/.test(k) || !["string", "number", "boolean"].includes(typeof v)) return { ok: false, erro: "transmitir_corpo_invalido" };
    if (typeof v === "string") { if (!ok(v)) return { ok: false, erro: "transmitir_marcador_desconhecido" }; if (v.includes("{xml}") || v.includes("{xmlBase64}")) temXml = true; }
  }
  if (!temXml) return { ok: false, erro: "transmitir_corpo_sem_xml" };
  const m = (o.mapa ?? {}) as Record<string, unknown>;
  const mapa = {} as MapaTransmissao;
  for (const campo of CAMPOS) {
    const v = m[campo]; const lista = v === undefined ? [] : Array.isArray(v) ? v : [v];
    if (!lista.every((p) => typeof p === "string" && /^[A-Za-z0-9_$-]+(\.[A-Za-z0-9_$-]+)*$/.test(p))) return { ok: false, erro: `contrato_mapa_${campo}_invalido` };
    mapa[campo] = lista as string[];
  }
  if (mapa.cStat.length === 0) return { ok: false, erro: "contrato_mapa_sem_cStat" };
  return { ok: true, contrato: { versao: 1, confirmadoPor: o.confirmadoPor.trim(), transmitir: { metodo: "POST", caminho: c, query: q as Record<string, string> | undefined, corpo: b as OperacaoTransmissao["corpo"] }, mapa } };
}

export interface ValoresTransmissao { idExternal: string; chave: string; tpAmb: string; xml: string }
const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

function sub(texto: string, v: ValoresTransmissao, b64: () => string): string {
  return texto.replace(/\{([^}]*)\}/g, (_m, n: string) => {
    if (n === "idExternal") { if (!UUID.test(v.idExternal)) throw new Error("idExternal_invalido"); return v.idExternal; }
    if (n === "chave") { if (!/^[0-9]{44}$/.test(v.chave)) throw new Error("chave_invalida"); return v.chave; }
    if (n === "tpAmb") { if (v.tpAmb !== "1" && v.tpAmb !== "2") throw new Error("tpAmb_invalido"); return v.tpAmb; }
    if (n === "xml") return v.xml;
    if (n === "xmlBase64") return b64();
    throw new Error("marcador_desconhecido");
  });
}

export function montarRequisicaoTransmissao(baseUrl: string, op: OperacaoTransmissao, v: ValoresTransmissao): { metodo: "POST"; url: string; corpo: string } {
  const b64 = () => btoa(unescape(encodeURIComponent(v.xml)));
  const caminho = sub(op.caminho, v, b64);
  const url = new URL(baseUrl.replace(/\/$/, "") + caminho);
  for (const [k, val] of Object.entries(op.query ?? {})) url.searchParams.set(k, sub(val, v, b64));
  const base = new URL(baseUrl);
  if (url.origin !== base.origin || !url.pathname.startsWith(base.pathname.replace(/\/$/, "") + "/")) throw new Error("url_fora_da_base");
  const o: Record<string, unknown> = {};
  for (const [k, val] of Object.entries(op.corpo ?? {})) o[k] = typeof val === "string" ? sub(val, v, b64) : val;
  return { metodo: "POST", url: url.toString(), corpo: JSON.stringify(o) };
}

// deno-lint-ignore no-explicit-any
function obter(obj: any, caminho: string): unknown {
  let a = obj;
  for (const p of caminho.split(".")) {
    if (a === null || a === undefined) return undefined;
    if (Array.isArray(a)) { if (!/^\d+$/.test(p)) return undefined; a = a[Number(p)]; }
    else if (typeof a === "object") { if (!Object.prototype.hasOwnProperty.call(a, p)) return undefined; a = a[p]; }
    else return undefined;
  }
  return a;
}
function primeiro(obj: unknown, caminhos: string[]): string | null {
  for (const c of caminhos) { const v = obter(obj, c); if (v !== undefined && v !== null && v !== "") return typeof v === "object" ? null : String(v); }
  return null;
}
export function lerRespostaTransmissao(corpo: unknown, mapa: MapaTransmissao) {
  const m = (k: keyof MapaTransmissao) => (corpo === null || corpo === undefined ? null : primeiro(corpo, mapa[k]));
  return { cStat: m("cStat"), xMotivo: m("xMotivo"), nProt: m("nProt"), chave: m("chave"), tpAmb: m("tpAmb"), xml: m("xml") };
}

