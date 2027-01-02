import { calcular, dataFiscal, NotaSchema } from "./modelo.ts";
import { assinar, conferirMaterial, type Material } from "./certificado.ts";
import { montarNota } from "./xml.ts";
import {
  chamarSefaz,
  corpoConsulta,
  corpoEmissao,
  interpretar,
  type Transporte,
} from "./sefaz.ts";
import { empresaDoErp } from "./erp.ts";
import { ambienteDaConfig, tpAmbiente } from "./ambiente.ts";
import {
  digitos,
  impostosDoProduto,
  meioPagamento,
} from "../../fiscal-emitir-documento/conector-mapa.mjs";

type Cliente = any;

async function material(admin: Cliente, empresaId: string): Promise<Material> {
  const r = await admin.rpc("nfce_direta_certificado", { p_empresa: empresaId });
  if (r.error || !r.data) {
    throw new Error("Envie o certificado A1 desta empresa no conector.");
  }
  conferirMaterial(r.data);
  return r.data;
}

function destNfe(revisao: any) {
  const d = revisao?.dest ?? {};
  const doc = digitos(d.CNPJCPF);
  const end = d.enderDest ?? {};
  if (![11, 14].includes(doc.length) || !d.xNome) {
    throw new Error("Informe o destinatário da NF-e.");
  }
  return {
    ...(doc.length === 11 ? { cpf: doc } : { cnpj: doc }),
    nome: String(d.xNome).slice(0, 60),
    indIEDest: String(d.indIEDest || (doc.length === 11 ? "9" : "1")),
    ie: d.ie ? String(d.ie) : undefined,
    endereco: {
      logradouro: String(end.xLgr || ""),
      numero: String(end.nro || ""),
      bairro: String(end.xBairro || ""),
      municipio: String(end.xMun || ""),
      codigo_municipio: String(end.cMun || ""),
      uf: String(end.UF || "").toUpperCase(),
      cep: digitos(end.CEP),
    },
  };
}

function notaDaConferencia(empresaId: string, snapshot: any, revisao: any, serie: number) {
  const crt = String(snapshot.emitente?.crt ?? "");
  const itens = (snapshot.itens ?? []).map((item: any, i: number) => {
    const p = item.produto ?? {};
    const f = revisao?.itens?.[i] ?? {};
    if (p.tipo_fiscal === "servico") {
      throw new Error("Venda com serviço deve emitir NFS-e, não NF-e.");
    }
    const gtin = f.gtin && f.gtin !== "SEM GTIN" ? String(f.gtin) : undefined;
    return {
      codigo: String(p.codigo || p.id),
      descricao: String(p.nome).slice(0, 120),
      ...(gtin ? { gtin } : {}),
      ncm: String(f.ncm || p.ncm),
      ...(f.cest || p.cest ? { cest: String(f.cest || p.cest) } : {}),
      cfop: String(f.cfop || p.cfop),
      unidade: String(f.unidade || p.unidade_comercial || "UN"),
      quantidade: Number(item.quantidade).toFixed(4),
      valor_unitario: Number(item.preco_unitario).toFixed(10).replace(/0+$/, "").replace(/\.$/, ""),
      impostos: impostosDoProduto({ ...p, ...f, cst_csosn: f.cst_csosn || p.cst_csosn }, crt),
    };
  });
  const pagamentos = (revisao?.pagamentos ?? []).map((p: any) => ({
    ...meioPagamento(p.tPag === "17" ? "pix" : p.tPag === "01" ? "dinheiro" : p.xPag || p.tPag),
    valor: Number(p.vPag).toFixed(2),
  }));
  return NotaSchema.parse({
    empresa_id: empresaId,
    referencia: `nfe55-${snapshot.venda.id}`,
    serie,
    natureza_operacao: String(revisao?.ide?.natOp || "VENDA").slice(0, 60),
    itens,
    pagamentos: pagamentos.length ? pagamentos : [{ meio: "OUTROS", valor: Number(snapshot.venda.total).toFixed(2), descricao: "Venda" }],
    troco: "0.00",
    valor_total: Number(snapshot.venda.total).toFixed(2),
  });
}

export async function emitirNfe55Conector(opcoes: {
  admin: Cliente;
  empresaId: string;
  config: any;
  snapshot: any;
  revisao: any;
  registro: any;
  transporte?: Transporte;
}) {
  const { admin, empresaId, config, snapshot, revisao, registro } = opcoes;
  const transporte = opcoes.transporte ?? chamarSefaz;
  if (config.nfce_motor !== "conector_supabase") {
    throw new Error("Selecione o conector para emitir NF-e por este caminho.");
  }
  const empresa = empresaDoErp(config);
  const m = await material(admin, empresaId);
  const serie = Number(registro.serie);
  const nota = notaDaConferencia(empresaId, snapshot, revisao, serie);
  const calc = calcular(empresa, nota, new Date(), { nfe: true });
  nota.data_emissao = calc.emissao;
  const ambiente = ambienteDaConfig(config);
  const dest = destNfe(revisao);
  if (!dest.endereco.codigo_municipio) {
    dest.endereco.codigo_municipio = empresa.endereco.codigo_municipio;
    dest.endereco.municipio = dest.endereco.municipio || empresa.endereco.municipio;
    dest.endereco.uf = dest.endereco.uf || empresa.endereco.uf;
  }
  const montada = await montarNota(empresa, nota, calc, Number(registro.numero), registro.c_nf, {
    ambiente,
    modelo: "55",
    destNfe: dest,
  });
  const xml = assinar(montada.xml, m);
  await admin.from("fiscal_nfe55_emissoes").update({
    payload: { motor: "conector_supabase", xml_assinado: xml, chave: montada.chave },
    tp_amb: tpAmbiente(ambiente),
    chave_acesso: montada.chave,
    status: "processando",
    atualizado_em: new Date().toISOString(),
  }).eq("id", registro.id).eq("empresa_id", empresaId);
  let resultado;
  try {
    resultado = interpretar(
      await transporte(empresa.endereco.uf, "autorizacao", corpoEmissao(xml, Number(registro.numero)), m, {
        ambiente,
        modelo: "55",
      }),
      montada.chave,
      xml,
    );
  } catch {
    resultado = {
      situacao: "desconhecida",
      cStat: "",
      motivo: "Não houve confirmação completa da SEFAZ. Consulte a NF-e; não retransmita.",
      xml_retorno: "",
    };
  }
  const status = resultado.situacao === "autorizada"
    ? "autorizada"
    : resultado.situacao === "rejeitada"
    ? "rejeitada"
    : "pendente";
  await admin.from("fiscal_nfe55_emissoes").update({
    status,
    c_stat: resultado.cStat || null,
    mensagem: resultado.motivo,
    chave_acesso: montada.chave,
    protocolo: resultado.protocolo ?? null,
    payload: {
      motor: "conector_supabase",
      xml_assinado: xml,
      xml_final: resultado.xml_final ?? null,
      chave: montada.chave,
    },
    atualizado_em: new Date().toISOString(),
  }).eq("id", registro.id).eq("empresa_id", empresaId);
  return {
    id: registro.id,
    numero: registro.numero,
    serie: registro.serie,
    tp_amb: tpAmbiente(ambiente),
    status,
    c_stat: resultado.cStat,
    mensagem: resultado.motivo,
    chave_acesso: montada.chave,
    protocolo: resultado.protocolo ?? null,
  };
}

export async function consultarNfe55Conector(opcoes: {
  admin: Cliente;
  empresaId: string;
  config: any;
  registro: any;
  transporte?: Transporte;
}) {
  const { admin, empresaId, config, registro } = opcoes;
  const transporte = opcoes.transporte ?? chamarSefaz;
  const chave = registro.chave_acesso || registro.payload?.chave;
  const xml = registro.payload?.xml_assinado;
  if (!chave || !xml) throw new Error("NF-e do conector sem chave salva. Consulte o suporte.");
  const m = await material(admin, empresaId);
  const ambiente = registro.tp_amb === "1" ? "producao" : "homologacao";
  const empresa = empresaDoErp(config);
  let resultado;
  try {
    resultado = interpretar(
      await transporte(empresa.endereco.uf, "consulta", corpoConsulta(chave, registro.tp_amb === "1" ? "1" : "2"), m, {
        ambiente,
        modelo: "55",
      }),
      chave,
      xml,
      true,
    );
  } catch {
    resultado = { situacao: "desconhecida", cStat: "", motivo: "Consulta sem confirmação.", xml_retorno: "" };
  }
  const status = resultado.situacao === "autorizada" ? "autorizada" : resultado.situacao === "cancelada" ? "cancelada" : registro.status;
  await admin.from("fiscal_nfe55_emissoes").update({
    status: status === "cancelada" ? "cancelada" : status,
    c_stat: resultado.cStat || registro.c_stat,
    mensagem: resultado.motivo,
    protocolo: resultado.protocolo ?? registro.protocolo,
    payload: { ...(registro.payload || {}), xml_final: resultado.xml_final ?? registro.payload?.xml_final },
    atualizado_em: new Date().toISOString(),
  }).eq("id", registro.id).eq("empresa_id", empresaId);
  return {
    id: registro.id,
    numero: registro.numero,
    serie: registro.serie,
    tp_amb: registro.tp_amb,
    status,
    c_stat: resultado.cStat,
    mensagem: resultado.motivo,
    chave_acesso: chave,
    protocolo: resultado.protocolo ?? registro.protocolo,
  };
}

export function xmlNfe55Conector(registro: any) {
  return registro.payload?.xml_final || registro.payload?.xml_assinado || null;
}
