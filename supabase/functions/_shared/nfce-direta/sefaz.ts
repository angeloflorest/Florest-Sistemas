import { DOMParser, XMLSerializer } from "npm:@xmldom/xmldom@0.9.12";
import type { Material } from "./certificado.ts";
import { elemento, NS } from "./xml.ts";
import { chaveValida } from "./modelo.ts";
import { ambienteDoXmlAssinado, tpAmbiente, type AmbienteFiscal, type ModeloFiscal } from "./ambiente.ts";
import { urlsSefaz } from "./enderecos.ts";
type No = any;
export type Decisao = {
  situacao: "autorizada" | "rejeitada" | "desconhecida" | "cancelada";
  cStat: string;
  motivo: string;
  protocolo?: string;
  recebido_em?: string;
  xml_final?: string;
  xml_retorno: string;
};
const rejeicoes = new Set([
  "203",
  "209",
  "213",
  "215",
  "225",
  "228",
  "252",
  "297",
  "391",
  "395",
  "441",
  "442",
  "444",
  "610",
  "753",
  "878",
]);
export function lerXml(s: string): No {
  if (s.length > 3000000 || /<!DOCTYPE|<!ENTITY/i.test(s)) {
    throw new Error("Resposta XML inválida.");
  }
  let falha = false;
  const dom = new DOMParser({
    onError: () => {
      falha = true;
    },
  }).parseFromString(s, "text/xml");
  if (falha || !dom.documentElement) throw new Error("XML ilegível.");
  return dom;
}
const filhos = (n: No, nome: string): No[] =>
  Array.from(n?.childNodes ?? []).filter((x: any) =>
    x.nodeType === 1 && x.localName === nome
  );
const primeiro = (n: No, nome: string): No =>
  n?.getElementsByTagNameNS(NS, nome)?.[0];
const t = (n: No, nome: string): string =>
  String(filhos(n, nome)[0]?.textContent ?? "").trim();
const serializar = (n: No) => new XMLSerializer().serializeToString(n);
const protocoloValido = (p: string) => /^\d{15}(?:\d{2})?$/.test(p);
function tpAmbEsperado(xmlEnviado: string, chave: string): "1" | "2" {
  return tpAmbiente(ambienteDoXmlAssinado(xmlEnviado));
}
export function interpretar(
  xml: string,
  chave: string,
  xmlEnviado: string,
  consulta = false,
): Decisao {
  if (!chaveValida(chave)) throw new Error("Chave inválida.");
  const esperado = tpAmbEsperado(xmlEnviado, chave);
  const raiz = lerXml(xml);
  let retorno = raiz.documentElement;
  if (retorno.localName === "Envelope") {
    if (
      raiz.getElementsByTagNameNS(
        "http://www.w3.org/2003/05/soap-envelope",
        "Fault",
      ).length
    ) throw new Error("SEFAZ devolveu falha SOAP.");
    retorno = primeiro(raiz, consulta ? "retConsSitNFe" : "retEnviNFe");
    if (!retorno) {
      const resultados = Array.from(raiz.getElementsByTagName("*")).filter((
        x: any,
      ) => /Result(Msg)?$/.test(x.localName)) as No[];
      const texto = resultados[0]?.textContent?.trim();
      if (texto?.startsWith("<")) {
        return interpretar(texto, chave, xmlEnviado, consulta);
      }
      throw new Error("Resposta SOAP não reconhecida.");
    }
  }
  if (
    !["retEnviNFe", "retConsSitNFe"].includes(retorno.localName) ||
    t(retorno, "tpAmb") !== esperado || retorno.namespaceURI !== NS
  ) {
    throw new Error(
      "Resposta da SEFAZ sem o ambiente fiscal confirmado.",
    );
  }
  const codigo = t(retorno, "cStat"), motivo = t(retorno, "xMotivo");
  if (consulta && codigo === "101") {
    for (
      const ev of Array.from(
        retorno.getElementsByTagNameNS(NS, "infEvento"),
      ) as No[]
    ) {
      const d = interpretarInfEvento(ev, chave, xml, esperado);
      if (d.situacao === "cancelada") return d;
    }
    return {
      situacao: "desconhecida",
      cStat: codigo,
      motivo: "NFC-e cancelada; falta conciliar o protocolo do evento.",
      xml_retorno: xml,
    };
  }
  const prots = filhos(retorno, "protNFe");
  if (prots.length > 1) throw new Error("Retorno contém múltiplos protocolos.");
  const prot = prots[0], inf = prot ? filhos(prot, "infProt")[0] : null;
  if (inf) {
    const c = t(inf, "cStat");
    if (t(inf, "chNFe") !== chave || t(inf, "tpAmb") !== esperado) {
      throw new Error("Retorno fiscal de outra chave ou ambiente.");
    }
    if (["100", "150"].includes(c)) {
      if (
        t(inf, "chNFe") !== chave || t(inf, "tpAmb") !== esperado ||
        !protocoloValido(t(inf, "nProt")) ||
        !/^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?[+-]\d\d:\d\d$/.test(
          t(inf, "dhRecbto"),
        ) || !Number.isFinite(Date.parse(t(inf, "dhRecbto")))
      ) {
        throw new Error(
          "Protocolo de autorização incompleto ou de outra chave/ambiente.",
        );
      }
      const enviado = lerXml(xmlEnviado);
      const digest = enviado.getElementsByTagNameNS(
        "http://www.w3.org/2000/09/xmldsig#",
        "DigestValue",
      )[0]?.textContent;
      const infNFe = primeiro(enviado, "infNFe");
      if (
        !digest || infNFe?.getAttribute("Id") !== `NFe${chave}` ||
        t(inf, "digVal") && t(inf, "digVal") !== digest
      ) throw new Error("O conteúdo autorizado diverge do XML salvo.");
      return {
        situacao: "autorizada",
        cStat: c,
        motivo: t(inf, "xMotivo"),
        protocolo: t(inf, "nProt"),
        recebido_em: t(inf, "dhRecbto"),
        xml_final: `<nfeProc xmlns="${NS}" versao="4.00">${xmlEnviado}${
          serializar(prot)
        }</nfeProc>`,
        xml_retorno: xml,
      };
    }
    return {
      situacao: !consulta && rejeicoes.has(c) ? "rejeitada" : "desconhecida",
      cStat: c,
      motivo: t(inf, "xMotivo"),
      xml_retorno: xml,
    };
  }
  return {
    situacao: !consulta && rejeicoes.has(codigo) ? "rejeitada" : "desconhecida",
    cStat: codigo,
    motivo,
    xml_retorno: xml,
  };
}
function interpretarInfEvento(inf: No, chave: string, xml: string, esperado = "2"): Decisao {
  const codigo = t(inf, "cStat");
  const ok = ["135", "155"].includes(codigo) && t(inf, "chNFe") === chave &&
    t(inf, "tpAmb") === esperado && t(inf, "tpEvento") === "110111" &&
    t(inf, "nSeqEvento") === "1" && protocoloValido(t(inf, "nProt")) &&
    Number.isFinite(Date.parse(t(inf, "dhRegEvento")));
  return {
    situacao: ok ? "cancelada" : "desconhecida",
    cStat: codigo,
    motivo: t(inf, "xMotivo"),
    ...(ok
      ? { protocolo: t(inf, "nProt"), recebido_em: t(inf, "dhRegEvento") }
      : {}),
    xml_retorno: xml,
  };
}
export function interpretarCancelamento(
  xml: string,
  chave: string,
  esperado: "1" | "2" = "2",
): Decisao {
  const raiz = lerXml(xml);
  const inf = Array.from(raiz.getElementsByTagNameNS(NS, "infEvento")).filter((
    n: any,
  ) => n.parentNode.localName === "retEvento") as No[];
  if (inf.length !== 1) {
    return {
      situacao: "desconhecida",
      cStat: "",
      motivo: "Cancelamento sem confirmação completa. Consulte a NFC-e.",
      xml_retorno: xml,
    };
  }
  return interpretarInfEvento(inf[0], chave, xml, esperado);
}
export function interpretarInutilizacao(xml: string, esperado: "1" | "2", xmlEnviado: string) {
  const raiz = lerXml(xml);
  let retorno = raiz.documentElement;
  if (retorno.localName === "Envelope") {
    retorno = primeiro(raiz, "retInutNFe") ?? retorno;
    const resultados = Array.from(raiz.getElementsByTagName("*")).filter((
      x: any,
    ) => /Result(Msg)?$/.test(x.localName)) as No[];
    const texto = resultados[0]?.textContent?.trim();
    if (texto?.startsWith("<")) return interpretarInutilizacao(texto, esperado, xmlEnviado);
  }
  const inf = primeiro(raiz, "infInut") ?? retorno;
  const cStat = t(inf, "cStat") || t(retorno, "cStat");
  const motivo = t(inf, "xMotivo") || t(retorno, "xMotivo");
  const tpAmb = t(inf, "tpAmb") || t(retorno, "tpAmb");
  if (retorno.localName !== "retInutNFe" || retorno.namespaceURI !== NS || tpAmb !== esperado) {
    throw new Error("Inutilização de outro ambiente fiscal.");
  }
  if (cStat === "102") {
    const original = primeiro(lerXml(xmlEnviado), "infInut");
    if (!original || !protocoloValido(t(inf, "nProt")) || !Number.isFinite(Date.parse(t(inf, "dhRecbto"))) ||
      ["cUF", "ano", "CNPJ", "mod", "serie", "nNFIni", "nNFFin"].some((campo) => !t(original, campo) || t(original, campo) !== t(inf, campo))) {
      throw new Error("Inutilização sem protocolo completo ou de outra faixa/emitente.");
    }
  }
  return {
    situacao: cStat === "102" ? "inutilizada" as const : rejeicoes.has(cStat) ? "rejeitada" as const : "desconhecida" as const,
    cStat,
    motivo,
    protocolo: t(inf, "nProt") || undefined,
    xml_retorno: xml,
  };
}
export type ServicoSefaz =
  | "autorizacao"
  | "consulta"
  | "evento"
  | "situacao"
  | "inutilizacao";
export type Transporte = (
  uf: string,
  servico: ServicoSefaz,
  corpo: string,
  material: Material,
  opcoes?: { ambiente?: AmbienteFiscal; modelo?: ModeloFiscal },
) => Promise<string>;
export const chamarSefaz: Transporte = async (uf, servico, corpo, m, opcoes) => {
  const ambiente = opcoes?.ambiente ?? "homologacao";
  const modelo = opcoes?.modelo ?? "65";
  const urls = urlsSefaz(uf, ambiente, modelo);
  const url = servico === "consulta" ? urls.consulta_soap : urls[servico];
  if (!url?.startsWith("https://")) {
    throw new Error("SEFAZ não configurada para esta UF.");
  }
  const [wsdl, operacao] = ({
    autorizacao: ["NFeAutorizacao4", "nfeAutorizacaoLote"],
    consulta: ["NFeConsultaProtocolo4", "nfeConsultaNF"],
    evento: ["NFeRecepcaoEvento4", "nfeRecepcaoEvento"],
    situacao: ["NFeStatusServico4", "nfeStatusServicoNF"],
    inutilizacao: ["NFeInutilizacao4", "nfeInutilizacaoNF"],
  })[servico];
  const ns = `http://www.portalfiscal.inf.br/nfe/wsdl/${wsdl}`;
  const client = Deno.createHttpClient({
    cert: m.cert + (m.chain ?? ""),
    key: m.key,
  });
  try {
    const r = await fetch(url, {
      method: "POST",
      client,
      redirect: "error",
      headers: {
        "content-type":
          `application/soap+xml; charset=utf-8; action="${ns}/${operacao}"`,
      },
      body:
        `<?xml version="1.0" encoding="UTF-8"?><soap12:Envelope xmlns:soap12="http://www.w3.org/2003/05/soap-envelope"><soap12:Body><nfeDadosMsg xmlns="${ns}">${corpo}</nfeDadosMsg></soap12:Body></soap12:Envelope>`,
      signal: AbortSignal.timeout(40000),
    });
    if (!r.ok) {
      await r.body?.cancel();
      throw new Error("Comunicação com a SEFAZ sem confirmação.");
    }
    const leitor = r.body?.getReader();
    if (!leitor) throw new Error("SEFAZ sem resposta.");
    const partes: Uint8Array[] = [];
    let total = 0;
    while (true) {
      const x = await leitor.read();
      if (x.done) break;
      total += x.value.length;
      if (total > 3000000) {
        await leitor.cancel();
        throw new Error("Resposta da SEFAZ acima do limite.");
      }
      partes.push(x.value);
    }
    const buffer = new Uint8Array(total);
    let pos = 0;
    for (const p of partes) {
      buffer.set(p, pos);
      pos += p.length;
    }
    return new TextDecoder().decode(buffer);
  } finally {
    client.close();
  }
};
export const corpoConsulta = (chave: string, tpAmb: "1" | "2" = "2") =>
  elemento("consSitNFe", [["tpAmb", tpAmb], ["xServ", "CONSULTAR"], [
    "chNFe",
    chave,
  ]], { xmlns: NS, versao: "4.00" });
export const corpoEmissao = (xml: string, numero: number) =>
  `<enviNFe xmlns="${NS}" versao="4.00"><idLote>${numero}</idLote><indSinc>1</indSinc>${xml}</enviNFe>`;
export const corpoCancelamento = (xml: string) =>
  `<envEvento xmlns="${NS}" versao="1.00"><idLote>1</idLote>${xml}</envEvento>`;
