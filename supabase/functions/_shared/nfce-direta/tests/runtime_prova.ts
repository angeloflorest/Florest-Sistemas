// Laboratório: certificado sintético público. Nenhuma chamada à SEFAZ ou ao banco.
import fixture from "./fixture.json" with { type: "json" };
import { calcular, EmpresaSchema, NotaSchema } from "../modelo.ts";
import { abrirPfx, assinar } from "../certificado.ts";
import { montarNota, NS } from "../xml.ts";
import { interpretar, lerXml } from "../sefaz.ts";
import { gerarDanfe } from "../danfe.ts";
Deno.serve(async (req) => {
  if (req.method !== "POST") {
    return Response.json({ error: "Use POST." }, { status: 405 });
  }
  const inicio = performance.now();
  try {
    const material = abrirPfx(fixture.pfx, fixture.senha, fixture.empresa.cnpj);
    const pfxMs = performance.now() - inicio;
    const empresa = EmpresaSchema.parse(fixture.empresa),
      nota = NotaSchema.parse(fixture.nota),
      calc = calcular(empresa, nota, new Date("2026-12-28T15:00:00Z"));
    const m = await montarNota(empresa, nota, calc, 1, "12345678"),
      xml = assinar(m.xml, material);
    const assinaturaMs = performance.now() - inicio - pfxMs;
    const digest = lerXml(xml).getElementsByTagNameNS(
      "http://www.w3.org/2000/09/xmldsig#",
      "DigestValue",
    )[0].textContent;
    const prot =
      `<retEnviNFe xmlns="${NS}" versao="4.00"><tpAmb>2</tpAmb><cStat>104</cStat><protNFe versao="4.00"><infProt><tpAmb>2</tpAmb><verAplic>LAB</verAplic><chNFe>${m.chave}</chNFe><dhRecbto>2026-12-28T12:00:01-03:00</dhRecbto><nProt>131260000000001</nProt><digVal>${digest}</digVal><cStat>100</cStat><xMotivo>Autorizacao SINTETICA SEM VALOR</xMotivo></infProt></protNFe></retEnviNFe>`;
    const d = interpretar(prot, m.chave, xml),
      pdf = await gerarDanfe(d.xml_final!);
    return Response.json({
      laboratorio: true,
      nenhuma_emissao_fiscal: true,
      nenhum_acesso_ao_banco: true,
      runtime: Deno.version,
      pfx_ms: Math.round(pfxMs),
      xml_e_assinatura_ms: Math.round(assinaturaMs),
      pdf_bytes: pdf.length,
      total_ms: Math.round(performance.now() - inicio),
      assinatura_verificada: true,
      sucesso: true,
    });
  } catch {
    return Response.json({
      laboratorio: true,
      sucesso: false,
      total_ms: Math.round(performance.now() - inicio),
    }, { status: 500 });
  }
});
