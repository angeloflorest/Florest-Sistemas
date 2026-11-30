// =====================================================================
// Florest ERP — NÚCLEO PURO da contingência offline de NFC-e (modelo 65, tpEmis=9). Sem I/O, sem Deno, sem rede.
// Este arquivo é a ÚNICA fonte das regras em TypeScript; a Edge fiscal-contingencia e o serviço local (Cenário B)
// usam a mesma lógica (o serviço local carrega uma cópia idêntica — conferida pelo teste de contrato).
//
// REGRAS (RICMS-MG Anexo V arts. 38–44; Ajuste SINIEF 19/2016; MOC/Anexo IV):
//   - contingência só por problema TÉCNICO; rejeição fiscal (inclusive cStat 999) NÃO autoriza entrar em contingência;
//   - XML com tpEmis=9, dhCont e xJust (15–256 caracteres); a chave carrega tpEmis=9 (posição 35);
//   - HTTP 201 / "processed" NÃO é autorização: só cStat 100/150 + protocolo + chave igual à congelada;
//   - falha de transporte NUNCA é "não enviado": é resultado DESCONHECIDO (a nota pode ter chegado à SEFAZ).
// Nada aqui valida assinatura criptográfica nem schema XSD (isso é do motor e da SEFAZ).
// =====================================================================
import { calcularDV, chaveValida, decomporChave, montarChave } from "./chave.ts";
import { categoriaDoCStat } from "./dadosjah.ts";
import { divergenciasDoXml, lerIdentidadeXml } from "./xml_nfe.ts";

// ---------------------------------------------------------------------
// 1. Taxonomia de erros (cada causa é tratada separadamente)
// ---------------------------------------------------------------------
export type CausaErro =
  | "erro_internet" | "erro_provedor" | "sefaz_indisponivel" | "timeout" | "rejeicao_fiscal" | "certificado"
  | "assinatura" | "qrcode" | "impressao" | "armazenamento_local" | "conflito_numeracao" | "resultado_desconhecido"
  | "erro_sincronizacao" | "capacidade_nao_confirmada" | "bloqueado_regra";

export const MENSAGEM_CAUSA: Readonly<Record<CausaErro, string>> = {
  erro_internet: "Sem conexão com a internet no estabelecimento.",
  erro_provedor: "Falha de comunicação com o provedor fiscal (Dados Jah).",
  sefaz_indisponivel: "A SEFAZ está indisponível (problema técnico comprovado).",
  timeout: "O envio demorou além do limite. A nota PODE ter chegado à SEFAZ: o resultado é desconhecido.",
  rejeicao_fiscal: "A SEFAZ rejeitou o documento. Rejeição fiscal NÃO é motivo para contingência: corrija os dados.",
  certificado: "Certificado digital ausente, inválido ou vencido.",
  assinatura: "Erro ao assinar o XML.",
  qrcode: "Erro ao montar o QR Code.",
  impressao: "Falha na impressão do DANFE. A NFC-e NÃO foi considerada emitida.",
  armazenamento_local: "Falha ao gravar o documento no armazenamento local durável.",
  conflito_numeracao: "Conflito de numeração: número já usado ou reservado.",
  resultado_desconhecido: "Resultado desconhecido: consulte a SEFAZ pela chave antes de qualquer reenvio.",
  erro_sincronizacao: "Falha ao sincronizar com a nuvem. O documento continua guardado localmente.",
  capacidade_nao_confirmada: "Recurso de contingência ainda não confirmado/habilitado neste ambiente.",
  bloqueado_regra: "Operação bloqueada por regra fiscal.",
};

/** Classifica o motivo de ENTRAR em contingência. Rejeição fiscal e cStat 999 nunca autorizam a contingência. */
export function avaliarEntradaEmContingencia(e: { causa: string; ultimoCStat?: string | null }): { permitido: boolean; motivo: string } {
  const causasTecnicas = new Set(["indisponibilidade_sefaz", "falha_internet", "falha_comunicacao_provedor", "falha_tecnica_emissor", "outro_tecnico"]);
  if (e.ultimoCStat) {
    const cat = categoriaDoCStat(e.ultimoCStat);
    if (cat === "rejeicao" || cat === "denegacao") return { permitido: false, motivo: "rejeicao_ou_denegacao_nao_e_problema_tecnico" };
    if (String(e.ultimoCStat).trim() === "999") return { permitido: false, motivo: "cstat_999_nao_e_causa_de_contingencia" };
  }
  if (!causasTecnicas.has(e.causa)) return { permitido: false, motivo: "causa_nao_tecnica" };
  return { permitido: true, motivo: "problema_tecnico" };
}

// ---------------------------------------------------------------------
// 2. xJust / datas / chave
// ---------------------------------------------------------------------
/** null = válida; senão, o código do problema. Espelha private.fiscal_ctg_xjust_valida (SQL). */
export function problemaNaJustificativa(x: unknown): string | null {
  if (typeof x !== "string") return "xjust_ausente";
  if (x.length < 15) return "xjust_curta";
  if (x.length > 256) return "xjust_longa";
  if (x !== x.trim()) return "xjust_espacos_nas_pontas";
  if (/\s{2,}/.test(x)) return "xjust_espaco_duplo";
  if (/[^ -~ -ÿ]/.test(x)) return "xjust_caractere_fora_do_latin1";
  if (/[<>&"']/.test(x)) return "xjust_simbolo_xml";
  return null;
}

/** AAAA-MM-DDThh:mm:ss-03:00 (Brasília; MG não adota horário de verão desde 2019). */
export function dhTextoBrasilia(d: Date): string {
  const ms = d.getTime() - 3 * 3600_000;
  const iso = new Date(ms).toISOString().slice(0, 19);
  return `${iso}-03:00`;
}

export function montarChaveContingencia(e: { cUF: string; dhEmi: string; cnpj: string; serie: string | number; nNF: string | number; cNF: string }): string {
  return montarChave({ ...e, tpEmis: "9" });
}

export function chaveDeContingenciaValida(chave: unknown): boolean {
  const p = decomporChave(chave);
  return !!p && p.tpEmis === "9" && p.mod === "65" && chaveValida(chave);
}

/** Prazo máximo de transmissão. Espelha private.fiscal_ctg_prazo (SQL): 23:59:59 (-03:00) do 1º dia útil APÓS a emissão. */
export function prazoTransmissao(dhEmi: Date, opts: { modo?: "proximo_dia_util" | "24_horas"; naoUteis?: ReadonlySet<string> } = {}): Date {
  if (opts.modo === "24_horas") return new Date(dhEmi.getTime() + 24 * 3600_000);
  const local = new Date(dhEmi.getTime() - 3 * 3600_000);
  let d = Date.UTC(local.getUTCFullYear(), local.getUTCMonth(), local.getUTCDate());
  for (let i = 0; i < 20; i++) {
    d += 86_400_000;
    const dt = new Date(d);
    const dow = dt.getUTCDay();
    const iso = dt.toISOString().slice(0, 10);
    if (dow !== 0 && dow !== 6 && !(opts.naoUteis?.has(iso))) break;
  }
  return new Date(d + 86_400_000 - 1000 + 3 * 3600_000);
}

// ---------------------------------------------------------------------
// 3. Invariantes do XML de contingência (espelham as verificações ESTRUTURAIS do banco)
// ---------------------------------------------------------------------
export interface IdentidadeContingencia {
  tpEmis: string; tpAmb: string; mod: string; serie: string; nNF: number | string; cNF: string; chave_acesso: string;
  dhEmi: string; dhCont: string; xJust: string; vNF: number | string;
}
export interface ExtrasIdentidade { cnpj_emit: string; dest_doc: string }

function bloco(xml: string, tag: string): string | null {
  const m = new RegExp(`<${tag}(?:\\s[^>]*)?>([\\s\\S]*?)</${tag}>`).exec(xml);
  return m ? m[1] : null;
}
function valor(xml: string | null, tag: string): string | null {
  if (xml === null) return null;
  const m = new RegExp(`<${tag}(?:\\s[^>]*)?>\\s*([^<]*?)\\s*</${tag}>`).exec(xml);
  return m ? m[1] : null;
}

/** Lista de divergências (vazia = o XML atende às invariantes estruturais da contingência offline). */
export function divergenciasXmlContingencia(xml: unknown, id: IdentidadeContingencia, extras: ExtrasIdentidade): string[] {
  const base = lerIdentidadeXml(xml);
  if (!base.ok) return [base.erro ?? "xml_ilegivel"];
  const x = String(xml);
  const d: string[] = [];
  if (base.chave !== id.chave_acesso) d.push("xml_chave_diferente");
  if (base.tpEmis !== "9") d.push("xml_tpEmis_nao_e_9");
  if (base.mod !== "65") d.push("xml_modelo_diferente_de_65");
  if (base.tpAmb !== id.tpAmb) d.push("xml_ambiente_diferente");
  if (base.nNF === null || Number(base.nNF) !== Number(id.nNF)) d.push("xml_numero_diferente");
  if (base.serie === null || Number(base.serie) !== Number(id.serie)) d.push("xml_serie_diferente");
  if (base.cNF !== id.cNF) d.push("xml_cNF_diferente");
  if (base.dhEmi !== id.dhEmi) d.push("xml_dhEmi_diferente_do_congelado");
  const ide = bloco(x, "ide");
  if (valor(ide, "dhCont") !== id.dhCont) d.push("xml_dhCont_ausente_ou_diferente");
  if (valor(ide, "xJust") !== id.xJust) d.push("xml_xJust_ausente_ou_diferente");
  if (valor(ide, "cDV") !== id.chave_acesso.slice(43)) d.push("xml_cDV_diferente");
  if ((base.cnpjEmitente ?? "") !== extras.cnpj_emit || id.chave_acesso.slice(6, 20) !== extras.cnpj_emit) d.push("xml_emitente_diferente");
  if (base.vNF === null || Math.abs(Number(base.vNF) - Number(id.vNF)) > 0.005) d.push("xml_valor_diferente");
  const dest = valor(bloco(x, "dest"), "CPF") ?? valor(bloco(x, "dest"), "CNPJ") ?? "";
  if (dest !== extras.dest_doc) d.push("xml_destinatario_diferente");
  if (!new RegExp(`<Signature[^>]*xmldsig[^>]*>[\\s\\S]*<Reference[^>]*URI="#NFe${id.chave_acesso}"`).test(x)) d.push("xml_assinatura_ausente_ou_com_outro_id");
  if (!/<qrCode>[\s\S]+<\/qrCode>/.test(x)) d.push("xml_sem_qrcode");
  return d;
}

// ---------------------------------------------------------------------
// 4. Classificação do retorno de uma transmissão
// ---------------------------------------------------------------------
export interface RetornoTransmissao {
  http: number | null; falhaTransporte: boolean;
  cStat: string | null; xMotivo: string | null; nProt: string | null; chave: string | null; tpAmb: string | null;
}
export interface ResultadoClassificado {
  classe: "autorizada" | "rejeitada" | "denegada" | "desconhecida";
  motivo: string;
  causa: CausaErro;
}

export function classificarTransmissao(r: RetornoTransmissao, esperado: { chave: string; tpAmb: string }): ResultadoClassificado {
  const des = (motivo: string, causa: CausaErro = "resultado_desconhecido"): ResultadoClassificado => ({ classe: "desconhecida", motivo, causa });
  if (r.falhaTransporte || r.http === null) return des("falha_transporte", "timeout");
  if (r.cStat === null) return des(r.http >= 200 && r.http < 300 ? "resposta_2xx_sem_cstat_nao_e_autorizacao" : `http_${r.http}_sem_cstat`, r.http >= 500 ? "erro_provedor" : "resultado_desconhecido");
  if (r.tpAmb !== null && r.tpAmb !== esperado.tpAmb) return des("ambiente_diferente_do_documento");
  const cat = categoriaDoCStat(r.cStat);
  if (cat === "autorizacao" || cat === "autorizacao_fora_prazo") {
    if (r.http < 200 || r.http >= 300) return des("autorizacao_em_http_nao_2xx");
    if (!r.nProt || !/^[0-9]{10,20}$/.test(r.nProt)) return des("autorizacao_sem_protocolo");
    if (r.chave !== esperado.chave || !chaveDeContingenciaValida(r.chave)) return des("autorizacao_com_chave_diferente_da_congelada");
    return { classe: "autorizada", motivo: `cstat_${r.cStat}`, causa: "resultado_desconhecido" };
  }
  if (cat === "rejeicao") return { classe: "rejeitada", motivo: `cstat_${r.cStat}`, causa: "rejeicao_fiscal" };
  if (cat === "denegacao") return { classe: "denegada", motivo: `cstat_${r.cStat}`, causa: "rejeicao_fiscal" };
  // duplicidade (204/539), processamento pendente, cancelamento, inutilização, evento, serviço, não catalogado (inclusive 999)
  return des(`cstat_${cat === "nao_catalogado" ? "nao_catalogado" : cat}`);
}

/** XML autorizado só é aceito se for DESTA nota (chave, protocolo, nNF, série, cNF, ambiente, emitente, valor). */
export function xmlAutorizadoConfere(xml: string | null, esperado: { chave: string; nProt: string; numero: string; serie: string; cNF: string; tpAmb: string; cnpj: string; valor: number }): boolean {
  if (!xml) return false;
  const id = lerIdentidadeXml(xml);
  return divergenciasDoXml(id, { chave: esperado.chave, nProt: esperado.nProt, numero: esperado.numero, serie: esperado.serie, cNF: esperado.cNF, tpAmb: esperado.tpAmb, cnpj: esperado.cnpj, valor: esperado.valor }).length === 0;
}

export { calcularDV };

