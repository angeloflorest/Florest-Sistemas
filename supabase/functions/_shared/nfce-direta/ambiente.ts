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
