import {
  type Calculo,
  chaveValida,
  CRT,
  dinheiro as d2,
  dvChave,
  type Empresa,
  escalar,
  type ItemCalculado,
  type Nota,
  PAGAMENTO,
  UF,
} from "./modelo.ts";
import { tpAmbiente, type AmbienteFiscal } from "./ambiente.ts";
import { urlsSefaz } from "./enderecos.ts";
import { montarQrCode } from "./qrcode.ts";
export const NS = "http://www.portalfiscal.inf.br/nfe";
type Valor = string | number | null | undefined | Par[];
type Par = [string, Valor, Record<string, string>?];
export const escapar = (v: unknown) =>
  String(v).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;")
    .replace(/"/g, "&quot;").replace(/'/g, "&apos;");
export function elemento(
  nome: string,
  valor: Valor,
  atributos: Record<string, string> = {},
): string {
  if (valor == null) return "";
  const a = Object.entries(atributos).map(([k, v]) => ` ${k}="${escapar(v)}"`)
    .join("");
  return `<${nome}${a}>${
    Array.isArray(valor)
      ? valor.map(([k, v, a]) => elemento(k, v, a)).join("")
      : escapar(valor)
  }</${nome}>`;
}
const soma = (c: Calculo, k: keyof ItemCalculado) =>
  c.itens.reduce((s, i) => s + i[k], 0n);
const zero = "0.00";
const aviso = "NF-E EMITIDA EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL";
export type OpcoesNota = {
  ambiente?: AmbienteFiscal;
  modelo?: "55" | "65";
  tpEmis?: "1" | "9";
  dhCont?: string;
  xJust?: string;
  versaoQr?: string;
  csc?: string | null;
  idCsc?: string | null;
  assinaturaOffline?: string;
  assinarQr?: (texto: string) => string;
  digestQr?: (xml: string) => string;
  destNfe?: {
    cpf?: string;
    cnpj?: string;
    nome: string;
    indIEDest: string;
    ie?: string;
    endereco: {
      logradouro: string;
      numero: string;
      bairro: string;
      municipio: string;
      codigo_municipio?: string;
      uf: string;
      cep: string;
    };
  };
};
export async function montarNota(
  e: Empresa,
  n: Nota,
  c: Calculo,
  numero: number,
  cNF: string,
  opcoes: OpcoesNota = {},
): Promise<{ xml: string; chave: string }> {
  if (
    !Number.isSafeInteger(numero) || numero < 1 || numero > 999999999 ||
    !/^\d{8}$/.test(cNF)
  ) throw new Error("Identidade fiscal inválida.");
  const ambiente = opcoes.ambiente ?? "homologacao";
  const modelo = opcoes.modelo ?? "65";
  const tpEmis = opcoes.tpEmis ?? "1";
  const tpAmb = tpAmbiente(ambiente);
  const base = UF[e.endereco.uf] + c.emissao.slice(2, 4) +
    c.emissao.slice(5, 7) + e.cnpj + modelo + String(n.serie).padStart(3, "0") +
    String(numero).padStart(9, "0") + tpEmis + cNF;
  const chave = base + dvChave(base);
  if (!chaveValida(chave, modelo)) throw new Error("Chave inválida.");
  const end = e.endereco;
  const dest = n.consumidor;
  const ide: Par[] = [
    ["cUF", UF[end.uf]],
    ["cNF", cNF],
    ["natOp", n.natureza_operacao],
    ["mod", modelo],
    ["serie", n.serie],
    ["nNF", numero],
    ["dhEmi", c.emissao],
    ["tpNF", "1"],
    ["idDest", modelo === "55" && opcoes.destNfe && opcoes.destNfe.endereco.uf !== end.uf ? "2" : "1"],
    ["cMunFG", end.codigo_municipio],
    ["tpImp", modelo === "55" ? "1" : "4"],
    ["tpEmis", tpEmis],
    ["cDV", chave.at(-1)],
    ["tpAmb", tpAmb],
    ["finNFe", "1"],
    ["indFinal", modelo === "55" ? "0" : "1"],
    ["indPres", "1"],
    ["procEmi", "0"],
    ["verProc", modelo === "55" ? "Florest-NFe55-2.0" : "Florest-TS-1.0"],
  ];
  if (tpEmis === "9") {
    if (!opcoes.dhCont || !opcoes.xJust) throw new Error("Contingência sem data ou justificativa.");
    ide.push(["dhCont", opcoes.dhCont], ["xJust", opcoes.xJust]);
  }
  const emit: Par[] = [
    ["CNPJ", e.cnpj],
    ["xNome", e.razao_social],
    ["xFant", e.nome_fantasia],
    ["enderEmit", [
      ["xLgr", end.logradouro],
      ["nro", end.numero],
      ["xCpl", end.complemento],
      ["xBairro", end.bairro],
      ["cMun", end.codigo_municipio],
      ["xMun", end.municipio],
      ["UF", end.uf],
      ["CEP", end.cep],
      ["cPais", "1058"],
      ["xPais", "BRASIL"],
    ]],
    ["IE", e.inscricao_estadual],
    ["CRT", CRT[e.regime_tributario]],
  ];
  const destNfe = opcoes.destNfe;
  const inf: Par[] = [["ide", ide], ["emit", emit], [
    "dest",
    modelo === "55" && destNfe
      ? [
        ["CNPJ", destNfe.cnpj],
        ["CPF", destNfe.cpf],
        ["xNome", ambiente === "homologacao" ? aviso : destNfe.nome],
        ["enderDest", [
          ["xLgr", destNfe.endereco.logradouro],
          ["nro", destNfe.endereco.numero],
          ["xBairro", destNfe.endereco.bairro],
          ["cMun", destNfe.endereco.codigo_municipio],
          ["xMun", destNfe.endereco.municipio],
          ["UF", destNfe.endereco.uf],
          ["CEP", destNfe.endereco.cep],
          ["cPais", "1058"],
          ["xPais", "BRASIL"],
        ]],
        ["indIEDest", destNfe.indIEDest],
        ["IE", destNfe.ie],
      ]
      : dest
      ? [["CNPJ", dest.cnpj], ["CPF", dest.cpf], [
        "xNome",
        dest.nome ? (ambiente === "homologacao" ? aviso : dest.nome) : null,
      ], ["indIEDest", "9"]]
      : null,
  ]];
  n.itens.forEach((i, k) => {
    const x = c.itens[k], t = i.impostos.icms;
    const ret = t.st_retido;
    const retidos: Par[] = ret
      ? [
        ["vBCSTRet", ret.base],
        ["pST", ret.aliquota],
        ["vICMSSubstituto", ret.icms_substituto],
        ["vICMSSTRet", ret.icms_retido],
        ...(ret.fcp
          ? [["vBCFCPSTRet", ret.fcp.base], ["pFCPSTRet", ret.fcp.aliquota], [
            "vFCPSTRet",
            ret.fcp.valor,
          ]] as Par[]
          : []),
      ]
      : [];
    let campos: Par[];
    let grupo: string;
    if (t.csosn) {
      grupo = t.csosn === "500" ? "ICMSSN500" : "ICMSSN102";
      campos = [["orig", t.origem], ["CSOSN", t.csosn], ...retidos];
    } else if (["40", "41", "50", "60"].includes(t.cst!)) {
      grupo = t.cst === "60" ? "ICMS60" : "ICMS40";
      campos = [["orig", t.origem], ["CST", t.cst], ...retidos];
    } else {
      grupo = `ICMS${t.cst}`;
      campos = [
        ["orig", t.origem],
        ["CST", t.cst],
        ["modBC", "3"],
        ["pRedBC", t.cst === "20" ? d2(escalar(t.reducao_base!)) : null],
        ["vBC", d2(x.base_icms)],
        ["pICMS", d2(escalar(t.aliquota!))],
        ["vICMS", d2(x.icms)],
        ...(t.aliquota_fcp != null
          ? [...(t.cst === "20" ? [["vBCFCP", d2(x.base_fcp)]] as Par[] : []), [
            "pFCP",
            d2(escalar(t.aliquota_fcp)),
          ], ["vFCP", d2(x.fcp)]] as Par[]
          : []),
      ];
    }
    const imposto: Par[] = [[
      "vTotTrib",
      i.tributos_aproximados != null
        ? d2(escalar(i.tributos_aproximados))
        : null,
    ], ["ICMS", [[grupo, campos]]]];
    for (const [nome, tag] of [["pis", "PIS"], ["cofins", "COFINS"]] as const) {
      const p = i.impostos[nome];
      const trib = ["01", "02"].includes(p.cst),
        outros = ["49", "99"].includes(p.cst);
      imposto.push([tag, [[tag + (trib ? "Aliq" : outros ? "Outr" : "NT"), [
        ["CST", p.cst],
        ...(trib || outros
          ? [["vBC", trib ? d2(x[`base_${nome}`]) : zero], [
            `p${tag}`,
            trib ? d2(escalar(p.aliquota!)) : zero,
          ], [`v${tag}`, trib ? d2(x[nome]) : zero]] as Par[]
          : []),
      ]]]]);
    }
    const r = i.impostos.ibs_cbs;
    if (r) {
      const rtc: Par[] = [["CST", r.cst], ["cClassTrib", r.classificacao]];
      if (r.cst === "000") {
        rtc.push(["gIBSCBS", [
          ["vBC", d2(x.base_rtc)],
          ["gIBSUF", [["pIBSUF", c.regra.ibs_uf], ["vIBSUF", d2(x.ibs_uf)]]],
          ["gIBSMun", [["pIBSMun", c.regra.ibs_mun], [
            "vIBSMun",
            d2(x.ibs_mun),
          ]]],
          ["vIBS", d2(x.ibs_uf + x.ibs_mun)],
          ["gCBS", [["pCBS", c.regra.cbs], ["vCBS", d2(x.cbs)]]],
        ]]);
      }
      imposto.push(["IBSCBS", rtc]);
    }
    const qtd = String(escalar(i.quantidade, 4));
    const q4 = `${qtd.length > 4 ? qtd.slice(0, -4) : "0"}.${
      qtd.slice(-4).padStart(4, "0")
    }`;
    const produto: Par[] = [
      ["cProd", i.codigo],
      ["cEAN", i.gtin ?? "SEM GTIN"],
      [
        "xProd",
        k === 0 && ambiente === "homologacao"
          ? "NOTA FISCAL EMITIDA EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL"
          : i.descricao,
      ],
      ["NCM", i.ncm],
      ["CEST", i.cest],
      ["cBenef", i.beneficio_fiscal],
      ["CFOP", i.cfop],
      ["uCom", i.unidade],
      ["qCom", q4],
      ["vUnCom", i.valor_unitario],
      ["vProd", d2(x.bruto)],
      ["cEANTrib", i.gtin ?? "SEM GTIN"],
      ["uTrib", i.unidade],
      ["qTrib", q4],
      ["vUnTrib", i.valor_unitario],
      ["vDesc", escalar(i.desconto) ? d2(escalar(i.desconto)) : null],
      ["vOutro", escalar(i.outros) ? d2(escalar(i.outros)) : null],
      ["indTot", "1"],
    ];
    inf.push(["det", [["prod", produto], ["imposto", imposto]], {
      nItem: String(k + 1),
    }]);
  });
  const icmst: Par[] = [
    ["vBC", d2(soma(c, "base_icms"))],
    ["vICMS", d2(soma(c, "icms"))],
    ["vICMSDeson", zero],
    ["vFCP", d2(soma(c, "fcp"))],
    ["vBCST", zero],
    ["vST", zero],
    ["vFCPST", zero],
    [
      "vFCPSTRet",
      d2(
        n.itens.reduce(
          (s, i) => s + escalar(i.impostos.icms.st_retido?.fcp?.valor ?? "0"),
          0n,
        ),
      ),
    ],
    ["vProd", d2(soma(c, "bruto"))],
    ["vFrete", zero],
    ["vSeg", zero],
    ["vDesc", d2(n.itens.reduce((s, i) => s + escalar(i.desconto), 0n))],
    ["vII", zero],
    ["vIPI", zero],
    ["vIPIDevol", zero],
    ["vPIS", d2(soma(c, "pis"))],
    ["vCOFINS", d2(soma(c, "cofins"))],
    ["vOutro", d2(n.itens.reduce((s, i) => s + escalar(i.outros), 0n))],
    ["vNF", d2(c.total)],
  ];
  if (n.itens[0].tributos_aproximados != null) {
    icmst.push([
      "vTotTrib",
      d2(n.itens.reduce((s, i) => s + escalar(i.tributos_aproximados!), 0n)),
    ]);
  }
  const total: Par[] = [["ICMSTot", icmst]];
  if (n.itens.some((i) => i.impostos.ibs_cbs)) {
    const zeros: Par[] = [["vDif", zero], ["vDevTrib", zero]],
      creditos: Par[] = [["vCredPres", zero], ["vCredPresCondSus", zero]];
    total.push(["IBSCBSTot", [["vBCIBSCBS", d2(soma(c, "base_rtc"))], ["gIBS", [
      ["gIBSUF", [...zeros, ["vIBSUF", d2(soma(c, "ibs_uf"))]]],
      ["gIBSMun", [...zeros, ["vIBSMun", d2(soma(c, "ibs_mun"))]]],
      ["vIBS", d2(soma(c, "ibs_uf") + soma(c, "ibs_mun"))],
      ...creditos,
    ]], ["gCBS", [...zeros, ["vCBS", d2(soma(c, "cbs"))], ...creditos]]]]);
  }
  const pag: Par[] = n.pagamentos.map(
    (p) => ["detPag", [
      ["tPag", PAGAMENTO[p.meio]],
      ["xPag", p.meio === "OUTROS" ? p.descricao : null],
      ["vPag", d2(escalar(p.valor))],
      [
        "card",
        ["CARTAO_CREDITO", "CARTAO_DEBITO", "PIX"].includes(p.meio)
          ? [["tpIntegra", "2"]]
          : null,
      ],
    ]],
  );
  if (escalar(n.troco)) pag.push(["vTroco", d2(escalar(n.troco))]);
  inf.push(["total", total], ["transp", [["modFrete", "9"]]], ["pag", pag], [
    "infAdic",
    n.informacoes_complementares
      ? [["infCpl", n.informacoes_complementares]]
      : null,
  ]);
  const rt = e.responsavel_tecnico;
  if (rt) {
    inf.push(["infRespTec", [["CNPJ", rt.cnpj], ["xContato", rt.contato], [
      "email",
      rt.email,
    ], ["fone", rt.telefone]]]);
  }
  const urls = urlsSefaz(end.uf, ambiente, modelo);
  if (modelo === "65" && (!urls.qrcode || !urls.consulta)) {
    throw new Error("UF sem endereço de QR Code cadastrado.");
  }
  let assinaturaOffline = opcoes.assinaturaOffline;
  if (modelo === "65" && tpEmis === "9" && !assinaturaOffline) {
    const versaoQr = opcoes.versaoQr || "3";
    const dia = c.emissao.slice(8, 10);
    const valor = d2(c.total);
    const destTipo = dest?.cpf ? "2" : dest?.cnpj ? "1" : "";
    const destId = dest?.cpf || dest?.cnpj || "";
    const params = versaoQr === "2"
      ? `${chave}|2|${tpAmb}|${dia}|${valor}`
      : `${chave}|3|${tpAmb}|${dia}|${valor}|${destTipo}|${destId}`;
    if (versaoQr === "2") {
      if (!opcoes.digestQr) throw new Error("DigestValue do QR Code offline ausente.");
      assinaturaOffline = opcoes.digestQr(elemento("NFe", [["infNFe", inf, { versao: "4.00", Id: `NFe${chave}` }]], { xmlns: NS }));
    } else {
      if (!opcoes.assinarQr) throw new Error("Assinatura do QR Code offline ausente.");
      assinaturaOffline = opcoes.assinarQr(params);
    }
  }
  const supl = modelo === "65"
    ? ["infNFeSupl", [[
      "qrCode",
      await montarQrCode({
        urlBase: urls.qrcode!,
        chave,
        ambiente,
        versao: opcoes.versaoQr || "3",
        csc: opcoes.csc,
        idCsc: opcoes.idCsc,
        offline: tpEmis === "9",
        dia: c.emissao.slice(8, 10),
        valor: d2(c.total),
        destTipo: dest?.cpf ? "2" : dest?.cnpj ? "1" : "",
        destId: dest?.cpf || dest?.cnpj || "",
        assinaturaOffline,
      }),
    ], ["urlChave", urls.consulta]]] as Par
    : null;
  return {
    chave,
    xml: elemento("NFe", [["infNFe", inf, {
      versao: "4.00",
      Id: `NFe${chave}`,
    }], ...(supl ? [supl] : [])], { xmlns: NS }),
  };
}
export function montarCancelamento(
  chave: string,
  cnpj: string,
  protocolo: string,
  texto: string,
  quando: string,
  ambiente: AmbienteFiscal = "homologacao",
): string {
  if (
    !chaveValida(chave) || !/^\d{15}(?:\d{2})?$/.test(protocolo) ||
    texto.trim().length < 15 || texto.length > 255
  ) throw new Error("Dados do cancelamento inválidos.");
  return elemento("evento", [["infEvento", [
    ["cOrgao", chave.slice(0, 2)],
    ["tpAmb", tpAmbiente(ambiente)],
    ["CNPJ", cnpj],
    ["chNFe", chave],
    ["dhEvento", quando],
    ["tpEvento", "110111"],
    ["nSeqEvento", "1"],
    ["verEvento", "1.00"],
    ["detEvento", [["descEvento", "Cancelamento"], ["nProt", protocolo], [
      "xJust",
      texto.trim(),
    ]], { versao: "1.00" }],
  ], { Id: `ID110111${chave}01` }]], { xmlns: NS, versao: "1.00" });
}
export function montarInutilizacao(dados: {
  uf: string;
  cnpj: string;
  modelo: "55" | "65";
  serie: number;
  inicio: number;
  fim: number;
  justificativa: string;
  ambiente: AmbienteFiscal;
  ano: string;
}): string {
  const just = dados.justificativa.trim();
  if (
    !UF[dados.uf] || !/^\d{14}$/.test(dados.cnpj) ||
    !Number.isInteger(dados.serie) || dados.serie < 1 ||
    !Number.isInteger(dados.inicio) || !Number.isInteger(dados.fim) ||
    dados.inicio < 1 || dados.fim < dados.inicio || dados.fim > 999999999 ||
    just.length < 15 || just.length > 255 || !/^\d{2}$/.test(dados.ano)
  ) throw new Error("Dados da inutilização inválidos.");
  const id = `ID${UF[dados.uf]}${dados.ano}${dados.cnpj}${dados.modelo}${
    String(dados.serie).padStart(3, "0")
  }${String(dados.inicio).padStart(9, "0")}${String(dados.fim).padStart(9, "0")}`;
  return elemento("inutNFe", [["infInut", [
    ["tpAmb", tpAmbiente(dados.ambiente)],
    ["xServ", "INUTILIZAR"],
    ["cUF", UF[dados.uf]],
    ["ano", dados.ano],
    ["CNPJ", dados.cnpj],
    ["mod", dados.modelo],
    ["serie", dados.serie],
    ["nNFIni", dados.inicio],
    ["nNFFin", dados.fim],
    ["xJust", just],
  ], { Id: id }]], { xmlns: NS, versao: "4.00" });
}
