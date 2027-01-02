import { gerarDanfe } from "../danfe.ts";
import { PDFDocument } from "npm:pdf-lib@1.17.1";
Deno.test("DANFE: PDF de 80 mm a partir de XML autorizado", async () => {
  const xml = await Deno.readTextFile(
    new URL("./gerados/autorizada.xml", import.meta.url),
  );
  const pdf = await gerarDanfe(xml);
  if (new TextDecoder().decode(pdf.slice(0, 5)) !== "%PDF-") {
    throw new Error("PDF inválido.");
  }
  const doc = await PDFDocument.load(pdf);
  if (
    doc.getPageCount() < 1 ||
    Math.abs(doc.getPage(0).getWidth() - 226.77) > 0.01
  ) throw new Error("Largura do cupom incorreta.");
  await Deno.writeFile(
    new URL("./gerados/danfe-homologacao.pdf", import.meta.url),
    pdf,
  );
  const cancelado = await gerarDanfe(xml, true);
  if (cancelado.length < 1000) throw new Error("DANFE cancelado inválido.");
});
Deno.test("DANFE: bloqueia XML não autorizado e produção", async () => {
  const xml = await Deno.readTextFile(
    new URL("./gerados/normal-00-rtc.xml", import.meta.url),
  );
  let recusou = false;
  try {
    await gerarDanfe(xml);
  } catch {
    recusou = true;
  }
  if (!recusou) throw new Error("DANFE sem autorização.");
});
