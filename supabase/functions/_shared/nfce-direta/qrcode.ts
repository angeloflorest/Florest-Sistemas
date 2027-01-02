import { tpAmbiente, type AmbienteFiscal } from "./ambiente.ts";

async function sha1Hex(texto: string): Promise<string> {
  const hash = await crypto.subtle.digest("SHA-1", new TextEncoder().encode(texto));
  return Array.from(new Uint8Array(hash)).map((b) => b.toString(16).padStart(2, "0")).join("").toUpperCase();
}

export function idCscSemZeros(idCsc: string): string {
  const n = String(idCsc ?? "").replace(/\D/g, "").replace(/^0+/, "");
  return n || "0";
}

export async function montarQrCode(opcoes: {
  urlBase: string;
  chave: string;
  ambiente: AmbienteFiscal;
  versao: string;
  csc?: string | null;
  idCsc?: string | null;
  offline?: boolean;
  dia?: string;
  valor?: string;
  destTipo?: string;
  destId?: string;
  assinaturaOffline?: string;
}): Promise<string> {
  const versao = String(opcoes.versao || "3").trim();
  const tpAmb = tpAmbiente(opcoes.ambiente);
  const base = opcoes.urlBase.includes("?p=") || opcoes.urlBase.endsWith("?p=")
    ? opcoes.urlBase
    : `${opcoes.urlBase}${opcoes.urlBase.includes("?") ? "&" : "?"}p=`;
  if (versao === "2") {
    const id = idCscSemZeros(String(opcoes.idCsc ?? ""));
    const csc = String(opcoes.csc ?? "").trim();
    if (!csc || !/^\d+$/.test(String(opcoes.idCsc ?? "").trim())) {
      throw new Error("Informe CSC e idCSC do ambiente atual para o QR Code versão 2.");
    }
    if (opcoes.offline) {
      if (!/^[0-9A-Fa-f]{56}$/.test(opcoes.assinaturaOffline ?? "")) throw new Error("DigestValue hexadecimal do QR Code versão 2 inválido.");
      const params = `${opcoes.chave}|2|${tpAmb}|${opcoes.dia}|${opcoes.valor}|${opcoes.assinaturaOffline}|${id}`;
      return `${base}${params}|${await sha1Hex(params + csc)}`;
    }
    const params = `${opcoes.chave}|2|${tpAmb}|${id}`;
    return `${base}${params}|${await sha1Hex(params + csc)}`;
  }
  if (versao !== "3") throw new Error("Informe a versão 2 ou 3 do QR Code da NFC-e.");
  if (opcoes.offline) {
    if (!opcoes.assinaturaOffline) throw new Error("Assinatura do QR Code offline ausente.");
    return `${base}${opcoes.chave}|3|${tpAmb}|${opcoes.dia}|${opcoes.valor}|${opcoes.destTipo ?? ""}|${opcoes.destId ?? ""}|${opcoes.assinaturaOffline}`;
  }
  return `${base}${opcoes.chave}|3|${tpAmb}`;
}
