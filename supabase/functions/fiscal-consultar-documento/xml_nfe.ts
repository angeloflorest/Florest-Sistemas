// =====================================================================
// Florest ERP — leitura MÍNIMA e defensiva do XML de uma NFC-e (nfeProc / NFe) para conferir IDENTIDADE.
// Não valida assinatura digital nem schema (isso é da SEFAZ); só extrai os campos que o ERP compara com o
// documento que ele mesmo emitiu. Sem dependências. Nunca devolve XML inventado: se algo faltar, o campo vem null.
// Rejeita DOCTYPE/ENTITY (XXE/expansão) e XML maior que o limite.
// =====================================================================
import { decomporChave } from "./chave.ts";

export const XML_TAMANHO_MAXIMO = 2_000_000;

export interface IdentidadeXml {
  ok: boolean;
  erro: string | null;
  chave: string | null;        // do atributo Id de infNFe (NFe + 44 dígitos)
  chaveProtocolo: string | null; // <chNFe> dentro de protNFe/infProt, quando houver
  nProt: string | null;
  cStatProtocolo: string | null;
  cUF: string | null;
  mod: string | null;
  serie: string | null;
  nNF: string | null;
  cNF: string | null;
  tpAmb: string | null;
  tpEmis: string | null;
  dhEmi: string | null;
  cnpjEmitente: string | null;
  vNF: string | null;
  temProtocolo: boolean;
}

const VAZIA: IdentidadeXml = {
  ok: false, erro: null, chave: null, chaveProtocolo: null, nProt: null, cStatProtocolo: null, cUF: null, mod: null,
  serie: null, nNF: null, cNF: null, tpAmb: null, tpEmis: null, dhEmi: null, cnpjEmitente: null, vNF: null, temProtocolo: false,
};

function bloco(xml: string, tag: string): string | null {
  const m = new RegExp(`<${tag}(?:\\s[^>]*)?>([\\s\\S]*?)</${tag}>`).exec(xml);
  return m ? m[1] : null;
}
function valor(xml: string | null, tag: string): string | null {
  if (xml === null) return null;
  const m = new RegExp(`<${tag}(?:\\s[^>]*)?>\\s*([^<]*?)\\s*</${tag}>`).exec(xml);
  return m ? m[1] : null;
}

export function lerIdentidadeXml(xmlEntrada: unknown): IdentidadeXml {
  if (typeof xmlEntrada !== "string" || xmlEntrada.trim() === "") return { ...VAZIA, erro: "xml_vazio" };
  if (xmlEntrada.length > XML_TAMANHO_MAXIMO) return { ...VAZIA, erro: "xml_grande_demais" };
  const xml = xmlEntrada.replace(/^﻿/, "").trim();
  if (!xml.startsWith("<")) return { ...VAZIA, erro: "xml_formato_invalido" };
  if (/<!DOCTYPE|<!ENTITY/i.test(xml)) return { ...VAZIA, erro: "xml_com_dtd_recusado" };
  const infNFeAbre = /<infNFe\s[^>]*\bId="NFe(\d{44})"/.exec(xml);
  const infNFe = bloco(xml, "infNFe");
  if (!infNFeAbre || infNFe === null) return { ...VAZIA, erro: "xml_sem_infNFe" };
  const ide = bloco(infNFe, "ide");
  const emit = bloco(infNFe, "emit");
  const icmsTot = bloco(infNFe, "ICMSTot");
  const infProt = bloco(xml, "infProt");
  if (ide === null || emit === null) return { ...VAZIA, erro: "xml_sem_ide_ou_emit" };
  return {
    ok: true,
    erro: null,
    chave: infNFeAbre[1],
    chaveProtocolo: valor(infProt, "chNFe"),
    nProt: valor(infProt, "nProt"),
    cStatProtocolo: valor(infProt, "cStat"),
    cUF: valor(ide, "cUF"),
    mod: valor(ide, "mod"),
    serie: valor(ide, "serie"),
    nNF: valor(ide, "nNF"),
    cNF: valor(ide, "cNF"),
    tpAmb: valor(ide, "tpAmb"),
    tpEmis: valor(ide, "tpEmis"),
    dhEmi: valor(ide, "dhEmi"),
    cnpjEmitente: valor(emit, "CNPJ"),
    vNF: valor(icmsTot, "vNF"),
    temProtocolo: infProt !== null,
  };
}

export interface EsperadoXml {
  chave: string;            // chave que a SEFAZ confirmou
  nProt: string;
  numero: string; serie: string; cNF: string; tpAmb: string; cnpj: string;
  valor?: number | null;
}

/** Compara o XML recebido com a identidade esperada. Lista vazia = o XML é desta nota. */
export function divergenciasDoXml(id: IdentidadeXml, e: EsperadoXml): string[] {
  if (!id.ok) return [id.erro ?? "xml_ilegivel"];
  const d: string[] = [];
  if (id.chave !== e.chave) d.push("xml_chave_diferente");
  if (id.chaveProtocolo !== null && id.chaveProtocolo !== e.chave) d.push("xml_chave_protocolo_diferente");
  if (id.nProt !== null && id.nProt !== e.nProt) d.push("xml_protocolo_diferente");
  if (id.mod !== "65") d.push("xml_modelo_diferente_de_65");
  if (id.nNF === null || Number(id.nNF) !== Number(e.numero)) d.push("xml_numero_diferente");
  if (id.serie === null || Number(id.serie) !== Number(e.serie)) d.push("xml_serie_diferente");
  if (id.cNF !== e.cNF) d.push("xml_cNF_diferente");
  if (id.tpAmb !== e.tpAmb) d.push("xml_ambiente_diferente");
  if ((id.cnpjEmitente ?? "").replace(/\D/g, "") !== e.cnpj.replace(/\D/g, "")) d.push("xml_emitente_diferente");
  if (e.valor != null && id.vNF !== null && Math.abs(Number(id.vNF) - e.valor) > 0.005) d.push("xml_valor_diferente");
  return d;
}

