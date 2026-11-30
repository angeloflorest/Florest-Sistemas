// =====================================================================
// Florest ERP — contingência NFC-e AUTOMÁTICA (Migration 44). Funções PURAS (sem rede, sem banco), usadas por index.ts.
//
//  - montarRequisicaoContingencia: reconstrói o POST /nfce com tpEmis=9 a partir da REQUISIÇÃO ORIGINAL preservada, mudando SOMENTE
//    o necessário (ide.tpEmis/dhCont/xJust, dhEmi e cNF congelados). Número, série, ambiente e chave NÃO mudam; qualquer divergência
//    aborta ANTES de enviar.
//  - classificarRespostaPost: classifica a resposta da Dados Jah reaproveitando o classificador da emissão (dadosjah.ts):
//    só cStat 100 + protocolo + chave IGUAL à congelada autoriza; "serviço indisponível" (cStat configurado) é "não enviado";
//    todo o resto incerto é DESCONHECIDO (consulta antes de reenviar).
// =====================================================================
import {
  classificarFalhaHttp, classificarFalhaTransporte, classificarRetornoDadosJah, sanitizarCorpoDiagnostico, type DesfechoEmissao,
} from "./dadosjah.ts";
import { montarChave } from "./chave.ts";
import { xmlAutorizadoConfere } from "./nucleo.ts";

export interface IdentidadeCtgAuto {
  ctg_documento_id: string; documento_fiscal_id: string; tpAmb: string; serie: string; nNF: number | string; cNF: string;
  chave_acesso: string; dhEmi: string; dhCont: string; xJust: string; vNF: number | string;
}

type Obj = Record<string, unknown>;
const eObj = (v: unknown): v is Obj => typeof v === "object" && v !== null && !Array.isArray(v);

export class RequisicaoDivergente extends Error {
  constructor(public readonly motivo: string) { super(motivo); this.name = "RequisicaoDivergente"; }
}

/** Reconstrói a requisição de contingência. Lança RequisicaoDivergente (NADA é enviado) se a original não casa com a identidade congelada. */
export function montarRequisicaoContingencia(original: unknown, id: IdentidadeCtgAuto): { corpo: string; payload: Obj } {
  if (!eObj(original)) throw new RequisicaoDivergente("requisicao_invalida");
  const copia = JSON.parse(JSON.stringify(original)) as Obj;
  const item = Array.isArray(copia.NFCe) && eObj(copia.NFCe[0]) ? (copia.NFCe[0] as Obj) : null;
  const infNF = item && eObj(item.infNF) ? (item.infNF as Obj) : null;
  const ide = infNF && eObj(infNF.ide) ? (infNF.ide as Obj) : null;
  if (!item || !infNF || !ide) throw new RequisicaoDivergente("requisicao_sem_infNF_ide");
  if (String(item.idExternal ?? "") !== id.documento_fiscal_id) throw new RequisicaoDivergente("idExternal_diverge");
  if (String(ide.nNF ?? "") !== String(id.nNF)) throw new RequisicaoDivergente("nNF_diverge");
  if (String(ide.serie ?? "") !== String(id.serie)) throw new RequisicaoDivergente("serie_diverge");
  if (String(ide.tpAmb ?? "") !== String(id.tpAmb)) throw new RequisicaoDivergente("tpAmb_diverge");
  const vNF = (infNF.total as Obj | undefined)?.ICMSTot as Obj | undefined;
  if (!vNF || Math.abs(Number(vNF.vNF) - Number(id.vNF)) > 0.005) throw new RequisicaoDivergente("vNF_diverge");
  // identidade congelada de contingência
  ide.tpEmis = "9";
  ide.dhEmi = id.dhEmi;
  ide.cNF = id.cNF;
  ide.dhCont = id.dhCont;
  ide.xJust = id.xJust;
  // a chave que o ERP prevê para ESTA requisição tem de ser exatamente a congelada (cUF, mês, CNPJ, série, nNF, tpEmis 9, cNF, DV)
  let prevista: string;
  try {
    prevista = montarChave({ cUF: String(ide.cUF ?? id.chave_acesso.slice(0, 2)), dhEmi: id.dhEmi, cnpj: id.chave_acesso.slice(6, 20), mod: "65", serie: String(id.serie), nNF: String(id.nNF), tpEmis: "9", cNF: id.cNF });
  } catch (e) { throw new RequisicaoDivergente(`chave_nao_calculada_${e instanceof Error ? e.message : "erro"}`); }
  if (prevista !== id.chave_acesso) throw new RequisicaoDivergente("chave_prevista_diverge_da_congelada");
  if (!/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[-+]\d{2}:\d{2}$/.test(id.dhEmi) || !/^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}[-+]\d{2}:\d{2}$/.test(id.dhCont)) {
    throw new RequisicaoDivergente("data_hora_invalida");
  }
  if (Date.parse(id.dhCont) > Date.parse(id.dhEmi)) throw new RequisicaoDivergente("dhCont_posterior_ao_dhEmi");
  return { corpo: JSON.stringify(copia), payload: copia };
}

export interface RespostaPost { http: number | null; corpoTexto: string; falhaTransporte: boolean; erroTransporte?: unknown }

/** Resultado no formato de public.fiscal_ctg_auto_aplicar_resultado. NUNCA devolve "autorizada" sem cStat 100 + protocolo + chave igual à congelada. */
export function classificarRespostaPost(r: RespostaPost, id: IdentidadeCtgAuto, cstatIndisponibilidade: readonly string[], segredos: Array<string | undefined> = []): Obj {
  let desfecho: DesfechoEmissao;
  let item: Obj | null = null;
  if (r.falhaTransporte || r.http === null) {
    desfecho = classificarFalhaTransporte(r.erroTransporte);
  } else if (r.http < 200 || r.http >= 300) {
    desfecho = classificarFalhaHttp(r.http, r.corpoTexto, segredos);
    if (desfecho.cStat !== null) { try { const j = JSON.parse(r.corpoTexto); item = (j?.data?.NFCe?.[0] ?? j?.NFCe?.[0] ?? null) as Obj | null; } catch { item = null; } }
  } else {
    let j: unknown = null;
    try { j = r.corpoTexto ? JSON.parse(r.corpoTexto) : null; } catch { j = null; }
    // deno-lint-ignore no-explicit-any
    item = ((j as any)?.data?.NFCe?.[0] ?? null) as Obj | null;
    desfecho = classificarRetornoDadosJah(item);
  }
  // HTTP de erro (fora de 2xx) NUNCA autoriza, mesmo que o corpo traga cStat 100: trata como resultado incerto (consulta antes de qualquer decisão).
  if (desfecho.classe === "autorizada" && (r.http === null || r.http < 200 || r.http >= 300)) {
    desfecho = { ...desfecho, classe: "desconhecida", categoria: "retorno_contraditorio", codigo: "autorizacao_em_http_de_erro" };
  }
  const base: Obj = {
    http_status: r.http, c_stat: desfecho.cStat && /^\d{1,4}$/.test(desfecho.cStat) ? desfecho.cStat : null,
    x_motivo: desfecho.xMotivo ? desfecho.xMotivo.slice(0, 300) : null, categoria: desfecho.categoria,
    detalhe: { codigo: desfecho.codigo, indicio: desfecho.indicio, texto: desfecho.detalhe ? sanitizarCorpoDiagnostico(desfecho.detalhe, segredos).slice(0, 300) : null, via: "post_tpemis9" },
  };
  const desc = (categoria: string, extra: Obj = {}): Obj => ({ ...base, classe: "desconhecida", categoria, ...extra, detalhe: { ...(base.detalhe as Obj), ...(extra.detalhe as Obj | undefined) } });

  if (desfecho.classe === "autorizada") {
    const nProt = typeof item?.nProt === "string" ? item.nProt : "";
    const chDfe = typeof item?.chDfe === "string" ? item.chDfe : "";
    if (String(item?.cStat ?? "") !== "100") return desc("autorizacao_sem_cstat_100");
    if (!/^[0-9]{10,20}$/.test(nProt)) return desc("autorizacao_sem_protocolo");
    if (chDfe !== id.chave_acesso) return desc("autorizacao_com_chave_diferente_da_congelada", { detalhe: { chave_devolvida_prefixo: chDfe.slice(0, 6) } });
    const xml = typeof item?.xml === "string" ? item.xml : null;
    const confere = !!xml && xmlAutorizadoConfere(xml, { chave: id.chave_acesso, nProt, numero: String(id.nNF), serie: String(id.serie), cNF: id.cNF, tpAmb: id.tpAmb, cnpj: id.chave_acesso.slice(6, 20), valor: Number(id.vNF) });
    const dh = typeof item?.dhRecbto === "string" && !Number.isNaN(Date.parse(item.dhRecbto)) ? new Date(item.dhRecbto).toISOString() : new Date().toISOString();
    return {
      ...base, classe: "autorizada", c_stat: "100", n_prot: nProt, chave_resposta: chDfe, dh_recebimento: dh,
      xml_autorizado: confere ? xml : null,                               // XML que não é desta nota NUNCA é gravado
      id_dfe: typeof item?.idDfe === "string" ? item.idDfe.slice(0, 80) : null,
      xml_url: typeof item?.xmlLink === "string" ? item.xmlLink.slice(0, 2000) : null, pdf_url: typeof item?.pdfLink === "string" ? item.pdfLink.slice(0, 2000) : null,
    };
  }
  if (desfecho.classe === "rejeitada") return { ...base, classe: "rejeitada" };
  if (desfecho.classe === "denegada") return { ...base, classe: "denegada" };
  // A PRÓPRIA SEFAZ informou serviço indisponível/paralisado (cStat configurado, sem protocolo): a nota não foi processada.
  if (desfecho.categoria === "servico" && desfecho.cStat !== null && cstatIndisponibilidade.includes(desfecho.cStat) && !(typeof item?.nProt === "string" && item.nProt)) {
    return { ...base, classe: "nao_enviado", causa_nao_enviado: "sefaz_servico_indisponivel" };
  }
  return desc(String(desfecho.categoria));
}

/** Comparação em tempo (quase) constante de segredos, por hash SHA-256. */
export async function igualSeguro(a: string, b: string): Promise<boolean> {
  const enc = new TextEncoder();
  const [ha, hb] = await Promise.all([crypto.subtle.digest("SHA-256", enc.encode(a)), crypto.subtle.digest("SHA-256", enc.encode(b))]);
  const x = new Uint8Array(ha), y = new Uint8Array(hb);
  let d = 0; for (let i = 0; i < x.length; i++) d |= x[i] ^ y[i];
  return d === 0 && a.length > 0 && b.length > 0;
}

