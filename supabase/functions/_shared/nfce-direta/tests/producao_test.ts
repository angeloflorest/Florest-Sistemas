import { montarNota } from "../xml.ts";
import { calcular, EmpresaSchema, NotaSchema } from "../modelo.ts";
import { urlsSefaz } from "../enderecos.ts";
import { montarInutilizacao } from "../xml.ts";
import fixture from "./fixture.json" with { type: "json" };

const e = EmpresaSchema.parse(fixture.empresa);
const n = NotaSchema.parse(fixture.nota);
const agora = new Date("2026-12-28T15:00:00Z");

Deno.test("produção: XML usa tpAmb 1 e QR com ambiente 1", async () => {
  const c = calcular(e, n, agora);
  const m = await montarNota(e, n, c, 1, "12345678", { ambiente: "producao", versaoQr: "3" });
  if (!m.xml.includes("<tpAmb>1</tpAmb>")) throw new Error("tpAmb de produção ausente.");
  if (m.xml.includes("HOMOLOGACAO")) throw new Error("Texto de homologação em produção.");
  if (!m.xml.includes("|3|1")) throw new Error("QR Code de produção ausente.");
  if (m.chave.slice(20, 22) !== "65") throw new Error("Modelo da chave incorreto.");
});

Deno.test("produção: URLs de MG apontam para SEFAZ de produção", () => {
  const nfce = urlsSefaz("MG", "producao", "65");
  const nfe = urlsSefaz("MG", "producao", "55");
  if (!nfce.autorizacao.includes("nfce.fazenda.mg.gov.br") || nfce.autorizacao.includes("hnfce")) {
    throw new Error("URL NFC-e de produção de MG incorreta.");
  }
  if (!nfe.autorizacao.includes("nfe.fazenda.mg.gov.br") || nfe.autorizacao.includes("hnfe")) {
    throw new Error("URL NF-e de produção de MG incorreta.");
  }
  if (!nfce.inutilizacao.startsWith("https://")) throw new Error("Inutilização NFC-e sem URL.");
});

Deno.test("inutilização: XML de produção traz tpAmb 1", () => {
  const xml = montarInutilizacao({
    uf: "MG",
    cnpj: e.cnpj,
    modelo: "65",
    serie: 1,
    inicio: 10,
    fim: 12,
    justificativa: "Numeracao nao utilizada nesta serie",
    ambiente: "producao",
    ano: "27",
  });
  if (!xml.includes("<tpAmb>1</tpAmb>") || !xml.includes("<nNFIni>10</nNFIni>")) {
    throw new Error("XML de inutilização incompleto.");
  }
});
