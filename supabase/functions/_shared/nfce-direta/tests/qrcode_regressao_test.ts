import { calcular, EmpresaSchema, NotaSchema } from "../modelo.ts";
import { montarNota, NS } from "../xml.ts";
import { assinar, assinarTextoSha1 } from "../certificado.ts";
import { lerXml } from "../sefaz.ts";
import fixture from "./fixture.json" with { type: "json" };
const e = EmpresaSchema.parse(fixture.empresa), n = NotaSchema.parse(fixture.nota);
const hex = (s: string) => Array.from(new TextEncoder().encode(s)).map(b=>b.toString(16).padStart(2,"0")).join("").toUpperCase();
const digest = (xml: string) => lerXml(xml).getElementsByTagNameNS("http://www.w3.org/2000/09/xmldsig#", "DigestValue")[0].textContent!;
for (const [tipo, consumidor] of [["2", { cpf: "52998224725" }], ["1", { cnpj: "11222333000181" }]] as const) {
  Deno.test(`QR v3 contingência: destinatário tipo ${tipo} conforme manual NFC-e`, async () => {
    const nota = NotaSchema.parse({ ...n, consumidor });
    const calc = calcular(e, nota, new Date("2026-12-28T15:00:00Z"));
    const m = await montarNota(e, nota, calc, 1, "12345678", { tpEmis: "9", dhCont: calc.emissao, xJust: "SEFAZ indisponivel no teste simulado", versaoQr: "3", assinarQr: s => assinarTextoSha1(s, fixture.material.key) });
    const qr = lerXml(m.xml).getElementsByTagNameNS(NS, "qrCode")[0].textContent!;
    if (qr.split("|")[5] !== tipo) throw Error("Tipo de destinatário incorreto no QR Code");
  });
}
Deno.test("QR v2 contingência: DigestValue hexadecimal corresponde ao XML final assinado", async () => {
  const calc = calcular(e, n, new Date("2026-12-28T15:00:00Z"));
  const m = await montarNota(e, n, calc, 1, "12345678", { tpEmis: "9", dhCont: calc.emissao, xJust: "SEFAZ indisponivel no teste simulado", versaoQr: "2", csc: "CSC-SINTETICO", idCsc: "000001", digestQr: xml => hex(digest(assinar(xml, fixture.material))) });
  const final = assinar(m.xml, fixture.material);
  const qr = lerXml(final).getElementsByTagNameNS(NS, "qrCode")[0].textContent!;
  if (qr.split("|")[5] !== hex(digest(final))) throw Error("DigestValue do QR diverge do XML assinado");
});
