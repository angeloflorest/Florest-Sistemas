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
import enderecos from "./enderecos.json" with { type: "json" };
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
export function montarNota(
  e: Empresa,
  n: Nota,
  c: Calculo,
  numero: number,
  cNF: string,
): { xml: string; chave: string } {
  if (
    !Number.isSafeInteger(numero) || numero < 1 || numero > 999999999 ||
    !/^\d{8}$/.test(cNF)
  ) throw new Error("Identidade fiscal inválida.");
  const base = UF[e.endereco.uf] + c.emissao.slice(2, 4) +
    c.emissao.slice(5, 7) + e.cnpj + "65" + String(n.serie).padStart(3, "0") +
    String(numero).padStart(9, "0") + "1" + cNF;
  const chave = base + dvChave(base);
  if (!chaveValida(chave)) throw new Error("Chave inválida.");
  const end = e.endereco;
  const dest = n.consumidor;
  const ide: Par[] = [
    ["cUF", UF[end.uf]],
    ["cNF", cNF],
    ["natOp", n.natureza_operacao],
    ["mod", "65"],
    ["serie", n.serie],
    ["nNF", numero],
    ["dhEmi", c.emissao],
    ["tpNF", "1"],
    ["idDest", "1"],
    ["cMunFG", end.codigo_municipio],
    ["tpImp", "4"],
    ["tpEmis", "1"],
    ["cDV", chave.at(-1)],
    ["tpAmb", "2"],
    ["finNFe", "1"],
    ["indFinal", "1"],
    ["indPres", "1"],
    ["procEmi", "0"],
    ["verProc", "Florest-TS-1.0"],
  ];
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
  const inf: Par[] = [["ide", ide], ["emit", emit], [
    "dest",
    dest
      ? [["CNPJ", dest.cnpj], ["CPF", dest.cpf], [
        "xNome",
        dest.nome ? aviso : null,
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
        k === 0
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
  const urls = (enderecos as Record<string, any>)[end.uf];
  if (!urls?.qrcode || !urls?.consulta) {
    throw new Error("UF sem endereço homologado cadastrado.");
  }
  return {
    chave,
    xml: elemento("NFe", [["infNFe", inf, {
      versao: "4.00",
      Id: `NFe${chave}`,
    }], ["infNFeSupl", [["qrCode", `${urls.qrcode}${chave}|3|2`], [
      "urlChave",
      urls.consulta,
    ]]]], { xmlns: NS }),
  };
}
export function montarCancelamento(
  chave: string,
  cnpj: string,
  protocolo: string,
  texto: string,
  quando: string,
): string {
  if (
    !chaveValida(chave) || !/^\d{15}(?:\d{2})?$/.test(protocolo) ||
    texto.trim().length < 15 || texto.length > 255
  ) throw new Error("Dados do cancelamento inválidos.");
  return elemento("evento", [["infEvento", [
    ["cOrgao", chave.slice(0, 2)],
    ["tpAmb", "2"],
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
