import { gerarDanfe } from "../danfe.ts";
import { PDFDocument } from "npm:pdf-lib@1.17.1";
import { calcular, EmpresaSchema, NotaSchema } from "../modelo.ts";
import { montarNota, NS } from "../xml.ts";
import { assinar } from "../certificado.ts";
import { interpretar, lerXml } from "../sefaz.ts";
import fixture from "./fixture.json" with { type: "json" };
const empresa = EmpresaSchema.parse(fixture.empresa), nota = NotaSchema.parse(fixture.nota);
const montada = await montarNota(empresa, nota, calcular(empresa, nota, new Date("2026-12-28T15:00:00Z")), 1, "12345678");
const assinado = assinar(montada.xml, fixture.material);
const digest = lerXml(assinado).getElementsByTagNameNS("http://www.w3.org/2000/09/xmldsig#", "DigestValue")[0].textContent;
const autorizado = interpretar(`<retEnviNFe xmlns="${NS}"><tpAmb>2</tpAmb><cStat>104</cStat><protNFe versao="4.00"><infProt><tpAmb>2</tpAmb><chNFe>${montada.chave}</chNFe><dhRecbto>2026-12-28T12:00:01-03:00</dhRecbto><nProt>131260000000001</nProt><digVal>${digest}</digVal><cStat>100</cStat><xMotivo>Autorizado sintético</xMotivo></infProt></protNFe></retEnviNFe>`, montada.chave, assinado).xml_final!;
Deno.test("DANFE: PDF de 80 mm a partir de XML autorizado", async () => {
  const xml = autorizado;
  const pdf = await gerarDanfe(xml);
  if (new TextDecoder().decode(pdf.slice(0, 5)) !== "%PDF-") {
    throw new Error("PDF inválido.");
  }
  const doc = await PDFDocument.load(pdf);
  if (
    doc.getPageCount() < 1 ||
    Math.abs(doc.getPage(0).getWidth() - 226.77) > 0.01
  ) throw new Error("Largura do cupom incorreta.");
  const cancelado = await gerarDanfe(xml, true);
  if (cancelado.length < 1000) throw new Error("DANFE cancelado inválido.");
});
Deno.test("DANFE: bloqueia XML sem autorização", async () => {
  const xml = assinado;
  let recusou = false;
  try {
    await gerarDanfe(xml);
  } catch {
    recusou = true;
  }
  if (!recusou) throw new Error("DANFE sem autorização.");
});
