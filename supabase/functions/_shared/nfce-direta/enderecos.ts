import catalogo from "./enderecos.json" with { type: "json" };
import { type AmbienteFiscal, type ModeloFiscal } from "./ambiente.ts";

export type UrlsSefaz = {
  autorizacao: string;
  consulta?: string;
  evento: string;
  situacao: string;
  qrcode?: string;
  consulta_soap: string;
  inutilizacao: string;
};

export function urlsSefaz(
  uf: string,
  ambiente: AmbienteFiscal,
  modelo: ModeloFiscal,
): UrlsSefaz {
  const bloco = (catalogo as any)?.[ambiente]?.[modelo === "55" ? "nfe" : "nfce"]?.[uf];
  if (!bloco?.autorizacao?.startsWith("https://")) {
    throw new Error("SEFAZ não configurada para esta UF e ambiente.");
  }
  return bloco;
}
