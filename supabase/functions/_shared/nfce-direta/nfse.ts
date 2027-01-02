import { assinar, conferirMaterial, type Material } from "./certificado.ts";
import { elemento } from "./xml.ts";
import { dataFiscal } from "./modelo.ts";
import { ambienteDaConfig, tpAmbiente, type AmbienteFiscal } from "./ambiente.ts";
import { digitos } from "../../fiscal-emitir-documento/conector-mapa.mjs";

export const NS_NFSE = "http://www.sped.fazenda.gov.br/nfse";

export function idDaDps(municipio: string, cnpj: string, serie: string, numero: number) {
  return `DPS${municipio}2${cnpj.padStart(14, "0")}${String(serie).padStart(5, "0")}${String(numero).padStart(15, "0")}`;
}

export function urlSefin(ambiente: AmbienteFiscal) {
  return ambiente === "producao"
    ? "https://sefin.nfse.gov.br/v2"
    : "https://sefin.producaorestrita.nfse.gov.br/SefinNacional";
}

export function montarDps(dados: {
  ambiente: AmbienteFiscal;
  municipio: string;
  cnpj: string;
  im?: string | null;
  serie: string;
  numero: number;
  emissao: string;
  competencia: string;
  tomador: {
    doc: string;
    nome: string;
    municipio: string;
    cep: string;
    rua: string;
    numero: string;
    bairro: string;
  };
  cTribNac: string;
  cNBS: string;
  descricao: string;
  valor: string;
  simples: boolean;
  cst?: string;
  cClassTrib?: string;
  cIndOp?: string;
}) {
  const id = idDaDps(dados.municipio, dados.cnpj, dados.serie, dados.numero);
  const tomaDoc = dados.tomador.doc;
  const campos: any[] = [
    ["tpAmb", tpAmbiente(dados.ambiente)],
    ["dhEmi", dados.emissao],
    ["verAplic", "Florest-NFSe-1.0"],
    ["serie", dados.serie],
    ["nDPS", dados.numero],
    ["dCompet", dados.competencia],
    ["tpEmit", "1"],
    ["finNFSe", "0"],
    ["cLocEmi", dados.municipio],
    ["prest", [
      ["CNPJ", dados.cnpj],
      ["IM", dados.im || null],
      ["regTrib", [
        ["opSimpNac", dados.simples ? "1" : "3"],
        ["regEspTrib", "0"],
      ]],
    ]],
    ["toma", [
      [tomaDoc.length === 11 ? "CPF" : "CNPJ", tomaDoc],
      ["xNome", dados.tomador.nome],
      ["end", [
        ["endNac", [["cMun", dados.tomador.municipio], ["CEP", dados.tomador.cep]]],
        ["xLgr", dados.tomador.rua],
        ["nro", dados.tomador.numero],
        ["xBairro", dados.tomador.bairro],
      ]],
    ]],
    ["indDest", "0"],
    ["serv", [
      ["locPrest", [["cLocPrestacao", dados.municipio]]],
      ["cServ", [
        ["cTribNac", dados.cTribNac],
        ["cNBS", dados.cNBS || null],
        ["xDescServ", dados.descricao],
      ]],
    ]],
    ["valores", [
      ["vServPrest", [["vServ", dados.valor]]],
      ["trib", [
        ["tribMun", [["tribISSQN", "1"], ["tpRetISSQN", "1"]]],
        ["totTrib", [["indTotTrib", "0"]]],
      ]],
    ]],
  ];
  if (dados.cst && dados.cClassTrib) {
    campos.push(["IBSCBS", [
      ["indFinal", "0"],
      ["cIndOp", dados.cIndOp || null],
      ["valores", [["trib", [["CST", dados.cst], ["cClassTrib", dados.cClassTrib]]]]],
    ]]);
  }
  const xml = elemento("DPS", [["infDPS", campos, { Id: id }]], {
    xmlns: NS_NFSE,
    versao: "1.02",
  });
  return { id, xml };
}

async function gzipB64(texto: string) {
  const stream = new Blob([texto]).stream().pipeThrough(new CompressionStream("gzip"));
  const buf = new Uint8Array(await new Response(stream).arrayBuffer());
  let bin = "";
  for (let i = 0; i < buf.length; i += 8192) bin += String.fromCharCode(...buf.subarray(i, i + 8192));
  return btoa(bin);
}

async function gunzipB64(b64: string) {
  const bin = Uint8Array.from(atob(b64), (c) => c.charCodeAt(0));
  const stream = new Blob([bin]).stream().pipeThrough(new DecompressionStream("gzip"));
  return await new Response(stream).text();
}

export async function enviarDps(xml: string, material: Material, ambiente: AmbienteFiscal) {
  conferirMaterial(material);
  const client = Deno.createHttpClient({
    cert: material.cert + (material.chain ?? ""),
    key: material.key,
  });
  try {
    const r = await fetch(`${urlSefin(ambiente)}/nfse`, {
      method: "POST",
      client,
      redirect: "error",
      headers: { "content-type": "application/json", accept: "application/json" },
      body: JSON.stringify({ dpsXmlGZipB64: await gzipB64(xml) }),
      signal: AbortSignal.timeout(60000),
    });
    const texto = await r.text();
    let json: any = null;
    try {
      json = JSON.parse(texto);
    } catch {
      json = null;
    }
    if (json?.nfseXmlGZipB64) {
      return {
        situacao: "autorizada" as const,
        chave: String(json.chaveAcesso || ""),
        xml: await gunzipB64(json.nfseXmlGZipB64),
        motivo: "NFS-e autorizada.",
      };
    }
    const erros = [].concat(json?.erros ?? [], json?.erro ?? []).filter(Boolean);
    if (erros.length) {
      return {
        situacao: "rejeitada" as const,
        chave: "",
        xml: texto,
        motivo: erros.map((e: any) => e.descricao || e.mensagem || e.codigo || String(e)).join(" ").slice(0, 500),
      };
    }
    return {
      situacao: "desconhecida" as const,
      chave: "",
      xml: texto,
      motivo: "Não houve confirmação completa da NFS-e. Consulte pela DPS; não emita novamente.",
    };
  } finally {
    client.close();
  }
}

export async function consultarDps(id: string, material: Material, ambiente: AmbienteFiscal) {
  conferirMaterial(material);
  const client = Deno.createHttpClient({
    cert: material.cert + (material.chain ?? ""),
    key: material.key,
  });
  try {
    const chave = id.startsWith("DPS") ? id.slice(3) : id;
    const r = await fetch(`${urlSefin(ambiente)}/dps/${chave}`, {
      method: "GET",
      client,
      redirect: "error",
      headers: { accept: "application/json" },
      signal: AbortSignal.timeout(40000),
    });
    if (r.status === 404) {
      return { situacao: "nao_encontrada" as const, chave: "", xml: "" };
    }
    const json = await r.json().catch(() => null);
    if (json?.chaveAcesso) {
      return { situacao: "autorizada" as const, chave: String(json.chaveAcesso), xml: "" };
    }
    return { situacao: "desconhecida" as const, chave: "", xml: "" };
  } finally {
    client.close();
  }
}

export function dadosNfseDaVenda(config: any, venda: any, itens: any[], cliente: any) {
  const ambiente = ambienteDaConfig(config);
  const servicos = itens.filter((i) => i.produtos?.tipo_fiscal === "servico" || i.tipo_fiscal === "servico");
  if (!servicos.length) throw new Error("Esta venda não tem item de serviço para NFS-e.");
  const primeiro = servicos[0].produtos ?? servicos[0];
  const cTrib = String(primeiro.codigo_servico || "").replace(/\D/g, "");
  if (cTrib.length !== 6) throw new Error("Informe o código nacional do serviço (6 dígitos) no produto.");
  const cNBS = String(primeiro.codigo_nbs || primeiro.nbs || "").replace(/\D/g, "");
  const doc = digitos(cliente?.cpf || cliente?.cnpj || venda.cpf_nota);
  if (![11, 14].includes(doc.length)) throw new Error("Informe o CPF ou CNPJ do tomador na venda.");
  const municipio = String(config.codigo_ibge || "").replace(/\D/g, "");
  if (municipio.length !== 7) throw new Error("Informe o código IBGE do município da empresa.");
  if (!String(config.inscricao_municipal || "").trim()) {
    throw new Error("Informe a inscrição municipal da empresa.");
  }
  const valor = servicos.reduce((s, i) => s + Number(i.subtotal || 0), 0).toFixed(2);
  return {
    ambiente,
    municipio,
    cnpj: digitos(config.cnpj),
    im: String(config.inscricao_municipal).trim(),
    serie: String(config.nfse_rps_serie || "1"),
    emissao: dataFiscal(String(config.uf || "MG")),
    competencia: dataFiscal(String(config.uf || "MG")).slice(0, 10),
    tomador: {
      doc,
      nome: String(cliente?.nome || "Tomador").slice(0, 60),
      municipio: String(cliente?.codigo_ibge || municipio),
      cep: digitos(cliente?.cep || config.cep),
      rua: String(cliente?.logradouro || cliente?.endereco || config.endereco || "Nao informado").slice(0, 60),
      numero: String(cliente?.numero || "S/N").slice(0, 10),
      bairro: String(cliente?.bairro || config.bairro || "Centro").slice(0, 60),
    },
    cTribNac: cTrib,
    cNBS,
    descricao: servicos.map((i) => i.produtos?.nome || i.nome).join("; ").slice(0, 1000),
    valor,
    simples: ["1", "2", "4"].includes(String(config.crt || "")),
    cst: primeiro.ibs_cst || undefined,
    cClassTrib: primeiro.ibs_classificacao || undefined,
    cIndOp: primeiro.c_ind_op || undefined,
  };
}

export { assinar };
