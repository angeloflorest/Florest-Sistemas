import { DOMParser } from "npm:@xmldom/xmldom@0.9.12";

export type AmbienteFiscal = "homologacao" | "producao";
export type ModeloFiscal = "55" | "65";

export function ambienteDaConfig(config: { nfce_ambiente?: string | null }): AmbienteFiscal {
  return config?.nfce_ambiente === "producao" ? "producao" : "homologacao";
}

export function tpAmbiente(ambiente: AmbienteFiscal): "1" | "2" {
  return ambiente === "producao" ? "1" : "2";
}

export function ambienteDoTpAmb(tpAmb: string | null | undefined): AmbienteFiscal {
  return tpAmb === "1" ? "producao" : "homologacao";
}

export function ambienteDoXml(tpAmb: string | null | undefined, chave?: string | null): AmbienteFiscal {
  if (tpAmb === "1" || tpAmb === "2") return ambienteDoTpAmb(tpAmb);
  return "homologacao";
}

// A chave de acesso não contém o ambiente. Documentos existentes usam o XML salvo.
export function ambienteDoXmlAssinado(xml: string): AmbienteFiscal {
  if (!xml || xml.length > 3000000 || /<!DOCTYPE|<!ENTITY/i.test(xml)) {
    throw new Error("XML fiscal salvo ausente ou inválido. Consulte o suporte.");
  }
  let falha = false;
  const dom = new DOMParser({ onError: () => { falha = true; } }).parseFromString(xml, "text/xml");
  const ide = dom.getElementsByTagNameNS("http://www.portalfiscal.inf.br/nfe", "ide");
  const campos = ide.length === 1
    ? Array.from(ide[0].childNodes).filter((n: any) => n.nodeType === 1 && n.localName === "tpAmb" && n.namespaceURI === "http://www.portalfiscal.inf.br/nfe")
    : [];
  const tp = campos[0]?.textContent?.trim();
  if (falha || campos.length !== 1 || !["1", "2"].includes(tp ?? "")) {
    throw new Error("O XML salvo não confirma o ambiente da nota. Nenhum envio foi realizado.");
  }
  return ambienteDoTpAmb(tp);
}
