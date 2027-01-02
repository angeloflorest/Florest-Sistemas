// DANFE auxiliar, gerado exclusivamente a partir do XML autorizado preservado.
import { PDFDocument, rgb, StandardFonts } from "npm:pdf-lib@1.17.1";
import QRCode from "npm:qrcode@1.5.4";
import { lerXml } from "./sefaz.ts";
import { NS } from "./xml.ts";
import { chaveValida } from "./modelo.ts";
const texto = (n: any, tag: string) =>
  String(n?.getElementsByTagNameNS(NS, tag)?.[0]?.textContent ?? "").trim();
const simples = (s: string) => s.replace(/[^\x20-\x7e\xa0-\xff]/g, "?");
const brl = (v: string) =>
  Number(v).toLocaleString("pt-BR", {
    minimumFractionDigits: 2,
    maximumFractionDigits: 2,
  });
export async function gerarDanfe(
  xml: string,
  cancelada = false,
): Promise<Uint8Array> {
  const dom = lerXml(xml),
    inf = dom.getElementsByTagNameNS(NS, "infNFe")[0],
    prot = dom.getElementsByTagNameNS(NS, "infProt")[0];
  const chave = inf?.getAttribute("Id")?.slice(3) ?? "";
  const tpAmb = texto(inf, "tpAmb");
  const homolog = tpAmb === "2";
  const contingencia = texto(inf, "tpEmis") === "9";
  const modelo = chave.slice(20, 22);
  if (
    !chaveValida(chave) || !["1", "2"].includes(tpAmb) ||
    (!contingencia && (
      !["100", "150"].includes(texto(prot, "cStat")) ||
      texto(prot, "chNFe") !== chave
    ))
  ) {
    throw new Error(
      "DANFE disponível para NFC-e autorizada ou emitida em contingência.",
    );
  }
  const doc = await PDFDocument.create();
  doc.setTitle(homolog ? "DANFE NFC-e - HOMOLOGACAO" : "DANFE NFC-e");
  doc.setProducer("Florest Conector TypeScript");
  const fonte = await doc.embedFont(StandardFonts.Helvetica),
    negrito = await doc.embedFont(StandardFonts.HelveticaBold);
  const largura = 226.77, margem = 11, util = largura - 2 * margem;
  let pagina: any, y = 0;
  function novaPagina() {
    pagina = doc.addPage([largura, 800]);
    y = 785;
  }
  novaPagina();
  function linha(s: string, bold = false, tamanho = 8, centro = false) {
    const f = bold ? negrito : fonte, clean = simples(s);
    const palavras = clean.split(/\s+/);
    let atual = "";
    for (const palavra of palavras) {
      const candidato = atual ? atual + " " + palavra : palavra;
      if (f.widthOfTextAtSize(candidato, tamanho) > util && atual) {
        desenhar(atual);
        atual = palavra;
      } else atual = candidato;
    }
    if (atual) desenhar(atual);
    function desenhar(v: string) {
      if (y < 25) novaPagina();
      const x = centro
        ? Math.max(margem, (largura - f.widthOfTextAtSize(v, tamanho)) / 2)
        : margem;
      pagina.drawText(v, {
        x,
        y,
        size: tamanho,
        font: f,
        color: rgb(0, 0, 0),
        maxWidth: util,
      });
      y -= tamanho + 3;
    }
  }
  function separador() {
    if (y < 25) novaPagina();
    y -= 3;
    pagina.drawLine({
      start: { x: margem, y },
      end: { x: largura - margem, y },
      thickness: 0.4,
    });
    y -= 11;
  }
  const emit = inf.getElementsByTagNameNS(NS, "emit")[0],
    end = emit.getElementsByTagNameNS(NS, "enderEmit")[0];
  linha(texto(emit, "xNome"), true, 10, true);
  linha(
    `CNPJ ${texto(emit, "CNPJ")} - IE ${texto(emit, "IE")}`,
    false,
    7,
    true,
  );
  linha(
    `${texto(end, "xLgr")}, ${texto(end, "nro")} ${texto(end, "xCpl")}`,
    false,
    7,
    true,
  );
  linha(
    `${texto(end, "xBairro")} - ${texto(end, "xMun")}/${texto(end, "UF")}`,
    false,
    7,
    true,
  );
  separador();
  linha(modelo === "55" ? "DANFE NF-e - Documento Auxiliar" : "DANFE NFC-e - Documento Auxiliar", true, 8, true);
  linha(modelo === "55" ? "da Nota Fiscal Eletronica" : "da Nota Fiscal de Consumidor Eletronica", false, 7, true);
  if (homolog) linha("HOMOLOGACAO - SEM VALOR FISCAL", true, 9, true);
  if (contingencia && !texto(prot, "nProt")) {
    linha("EMITIDA EM CONTINGENCIA", true, 9, true);
    linha("Pendente de autorizacao", true, 8, true);
  }
  if (cancelada) linha("NFC-e CANCELADA", true, 11, true);
  separador();
  linha("CODIGO / DESCRICAO", true, 7);
  linha("QTD UN x V.UNIT = TOTAL", true, 7);
  for (
    const det of Array.from(inf.getElementsByTagNameNS(NS, "det")) as any[]
  ) {
    const p = det.getElementsByTagNameNS(NS, "prod")[0];
    linha(`${texto(p, "cProd")} - ${texto(p, "xProd")}`, false, 8);
    linha(
      `${texto(p, "qCom")} ${texto(p, "uCom")} x ${brl(texto(p, "vUnCom"))} = ${
        brl(texto(p, "vProd"))
      }`,
      false,
      7,
    );
    if (Number(texto(p, "vDesc"))) {
      linha(
        `Desconto R$ ${brl(texto(p, "vDesc"))}`,
        false,
        7,
      );
    }
    if (Number(texto(p, "vOutro"))) {
      linha(
        `Outros R$ ${brl(texto(p, "vOutro"))}`,
        false,
        7,
      );
    }
  }
  separador();
  const total = inf.getElementsByTagNameNS(NS, "ICMSTot")[0];
  linha(`QTD. TOTAL DE ITENS: ${inf.getElementsByTagNameNS(NS, "det").length}`);
  linha(`VALOR TOTAL R$ ${brl(texto(total, "vNF"))}`, true, 10);
  const meios: Record<string, string> = {
    "01": "Dinheiro",
    "02": "Cheque",
    "03": "Cartao credito",
    "04": "Cartao debito",
    "05": "Credito loja",
    "15": "Boleto",
    "17": "PIX",
    "18": "Transferencia",
    "99": "Outros",
  };
  for (
    const p of Array.from(inf.getElementsByTagNameNS(NS, "detPag")) as any[]
  ) {
    linha(
      `${meios[texto(p, "tPag")] ?? texto(p, "tPag")} R$ ${
        brl(texto(p, "vPag"))
      }`,
    );
  }
  if (texto(inf, "vTroco")) linha(`Troco R$ ${brl(texto(inf, "vTroco"))}`);
  if (texto(total, "vTotTrib")) {
    linha(`Tributos aproximados R$ ${brl(texto(total, "vTotTrib"))}`, false, 7);
  }
  separador();
  const dest = inf.getElementsByTagNameNS(NS, "dest")[0];
  linha(
    dest
      ? `CONSUMIDOR: ${texto(dest, "CPF") || texto(dest, "CNPJ")}`
      : "CONSUMIDOR NAO IDENTIFICADO",
    false,
    7,
    true,
  );
  linha(
    `NFC-e ${texto(inf, "nNF")} - Serie ${texto(inf, "serie")}`,
    true,
    8,
    true,
  );
  linha(`Emissao: ${texto(inf, "dhEmi")}`, false, 7, true);
  if (texto(prot, "nProt")) {
    linha(`Protocolo: ${texto(prot, "nProt")}`, false, 7, true);
    linha(`Autorizacao: ${texto(prot, "dhRecbto")}`, false, 7, true);
  }
  separador();
  linha("Consulte pela chave de acesso em:", false, 7, true);
  linha(texto(dom, "urlChave"), false, 6, true);
  linha(chave.match(/.{1,4}/g)!.join(" "), false, 7, true);
  const qr = QRCode.create(texto(dom, "qrCode"), { errorCorrectionLevel: "M" });
  const lado = 132, quiet = 4, celula = lado / (qr.modules.size + 2 * quiet);
  if (y < lado + 40) novaPagina();
  const x0 = (largura - lado) / 2, y0 = y - lado;
  for (let a = 0; a < qr.modules.size; a++) {
    for (let b = 0; b < qr.modules.size; b++) {
      if (qr.modules.get(a, b)) {
        pagina.drawRectangle({
          x: x0 + (b + quiet) * celula,
          y: y0 + (qr.modules.size - a - 1 + quiet) * celula,
          width: celula + 0.01,
          height: celula + 0.01,
          color: rgb(0, 0, 0),
        });
      }
    }
  }
  y = y0 - 13;
  if (homolog) linha("HOMOLOGACAO - SEM VALOR FISCAL", true, 8, true);
  if (texto(inf, "infCpl")) {
    separador();
    linha(texto(inf, "infCpl"), false, 7);
  }
  return await doc.save();
}
