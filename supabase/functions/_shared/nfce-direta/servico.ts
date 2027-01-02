import { calcular, dataFiscal } from "./modelo.ts";
import { assinar, assinarTextoSha1, conferirMaterial, type Material } from "./certificado.ts";
import { montarCancelamento, montarInutilizacao, montarNota } from "./xml.ts";
import {
  chamarSefaz,
  corpoCancelamento,
  corpoConsulta,
  corpoEmissao,
  type Decisao,
  interpretar,
  interpretarCancelamento,
  interpretarInutilizacao,
  lerXml,
  type Transporte,
} from "./sefaz.ts";
import { type Cliente, montarVenda } from "./erp.ts";
import {
  ambienteDaConfig,
  ambienteDoXmlAssinado,
  tpAmbiente,
  type AmbienteFiscal,
  type ModeloFiscal,
} from "./ambiente.ts";
export type Contexto = {
  admin: Cliente;
  user: Cliente;
  empresaId: string;
  config: any;
};
async function rpc(c: Contexto, acao: string, id: string, dados: unknown = {}) {
  const r = await c.admin.rpc("nfce_direta_operar", {
    p_acao: acao,
    p_empresa: c.empresaId,
    p_documento: id,
    p_dados: dados,
  });
  if (r.error) {
    throw new Error(
      "O banco fiscal não confirmou a operação. Consulte o documento antes de continuar.",
    );
  }
  return r.data;
}
async function material(c: Contexto, cnpj: string): Promise<Material> {
  const r = await c.admin.rpc("nfce_direta_certificado", {
    p_empresa: c.empresaId,
  });
  if (r.error || !r.data) {
    throw new Error("Envie o certificado A1 desta empresa em Configurações → Certificado digital A1, com o conector selecionado.");
  }
  conferirMaterial(r.data, cnpj);
  return r.data;
}
function ambienteDoDocumento(n: any): AmbienteFiscal {
  return ambienteDoXmlAssinado(n?.xml_assinado);
}
function modeloDaChave(chave: string): ModeloFiscal {
  return chave?.slice(20, 22) === "55" ? "55" : "65";
}
function opcoesQr(c: Contexto, m: Material, tpEmis: "1" | "9") {
  const ambiente = ambienteDaConfig(c.config);
  const versaoQr = String(c.config.nfce_versao_qrcode ?? "").trim() ||
    (ambiente === "homologacao" ? "3" : "");
  if (ambiente === "producao" && !["2", "3"].includes(versaoQr)) {
    throw new Error("Informe a versão 2 ou 3 do QR Code da NFC-e para produção.");
  }
  return {
    ambiente,
    versaoQr,
    csc: c.config.nfce_csc,
    idCsc: c.config.nfce_id_csc,
    ...(tpEmis === "9"
      ? {
        assinarQr: (texto: string) => assinarTextoSha1(texto, m.key),
        digestQr: (xml: string) => {
          const digest = lerXml(assinar(xml, m)).getElementsByTagNameNS("http://www.w3.org/2000/09/xmldsig#", "DigestValue")[0]?.textContent;
          if (!digest) throw new Error("DigestValue da NFC-e ausente.");
          return Array.from(new TextEncoder().encode(digest)).map((b) => b.toString(16).padStart(2, "0")).join("").toUpperCase();
        },
      }
      : {}),
  };
}
export function resumo(n: any) {
  if (!n) return null;
  const r = n.situacao === "cancelada"
    ? (n.cancelamento_resultado?.situacao === "cancelada" ? n.cancelamento_resultado : n.resultado)
    : n.resultado;
  const ambiente = ambienteDoDocumento(n);
  return {
    id: n.documento_id,
    motor: "conector_supabase",
    ambiente,
    status: n.situacao === "enviando" || n.situacao === "desconhecida"
      ? "situacao_desconhecida"
      : n.situacao === "contingencia"
      ? "contingencia"
      : n.situacao,
    numero: n.numero,
    serie: n.serie,
    chaveAcesso: n.chave,
    protocolo: r?.protocolo ?? null,
    cStat: r?.cStat ?? null,
    xMotivo: r?.motivo ??
      (n.situacao === "contingencia"
        ? "NFC-e emitida em contingência. Imprima o DANFE e transmita quando a SEFAZ voltar."
        : "Consulte a situação desta NFC-e antes de qualquer nova emissão."),
    temXml: !!n.xml_final || n.situacao === "contingencia",
    temPdf: false,
    cancelamentoPendente: n.cancelamento_pendente,
  };
}
async function saida(c: Contexto, n: any) {
  let temPdf = false;
  const xmlDanfe = n?.xml_final || (n?.situacao === "contingencia" ? n.xml_assinado : null);
  if (xmlDanfe && ["autorizada", "cancelada", "contingencia"].includes(n.situacao)) {
    try {
      const { gerarDanfe } = await import("./danfe.ts");
      const bytes = await gerarDanfe(xmlDanfe, n.situacao === "cancelada");
      let bin = "";
      for (let i = 0; i < bytes.length; i += 8192) {
        bin += String.fromCharCode(...bytes.subarray(i, i + 8192));
      }
      const r = await c.admin.from("documentos_fiscais").update({
        pdf_conteudo: btoa(bin),
      }).eq("id", n.documento_id).eq("empresa_id", c.empresaId)
        .eq("status", n.situacao === "contingencia" ? "processando" : n.situacao).select("id")
        .maybeSingle();
      temPdf = !r.error && !!r.data;
    } catch {
      /* A autorização não depende da impressão. O PDF pode ser regenerado no painel. */
    }
  }
  return { ...resumo(n), temPdf };
}
export async function documentoPermitido(c: Contexto, id: string) {
  if (!/^[a-f0-9-]{36}$/i.test(id)) {
    throw new Error("Documento fiscal inválido.");
  }
  const r = await c.user.from("documentos_fiscais").select("*").eq("id", id).eq(
    "empresa_id",
    c.empresaId,
  ).maybeSingle();
  if (r.error || !r.data || !["nfce", "nfe"].includes(r.data.tipo_documento)) {
    throw new Error("Documento fiscal não encontrado para esta empresa ou sem permissão.");
  }
  return r.data;
}
const desconhecida = (e?: unknown): Decisao => ({
  situacao: "desconhecida",
  cStat: "",
  motivo:
    "Não houve confirmação completa da SEFAZ. Consulte esta NFC-e; não emita novamente nem troque para a Dados Jah.",
  xml_retorno: "",
});
export async function emitir(
  c: Contexto,
  id: string,
  transporte: Transporte = chamarSefaz,
) {
  const doc = await documentoPermitido(c, id);
  if (doc.tipo_documento !== "nfce") {
    throw new Error("Use a conferência da NF-e modelo 55 para emitir este documento.");
  }
  const anterior = await rpc(c, "obter", id);
  if (anterior) return resumo(anterior);
  if (c.config.nfce_motor !== "conector_supabase") {
    throw new Error("Selecione o conector nesta empresa.");
  }
  if (!["homologacao", "producao"].includes(c.config.nfce_ambiente)) {
    throw new Error("Selecione homologação ou produção no ambiente fiscal.");
  }
  const { empresa, nota, contingencia } = await montarVenda(
    c.admin,
    c.user,
    c.empresaId,
    doc,
    c.config,
  );
  const m = await material(c, empresa.cnpj);
  const calc = calcular(empresa, nota);
  nota.data_emissao = calc.emissao;
  const trava = await c.admin.from("documentos_fiscais").update({
    status: "processando",
    atualizado_em: new Date().toISOString(),
  }).eq("id", id).eq("empresa_id", c.empresaId).in("status", [
    "nao_emitida",
    "rejeitada",
  ]).select("id").maybeSingle();
  if (trava.error || !trava.data) {
    throw new Error("Documento já em processamento. Consulte sua situação.");
  }
  let iniciada = false;
  let n: any;
  const ambiente = ambienteDaConfig(c.config);
  const tpAmb = tpAmbiente(ambiente);
  const emContingencia = !!contingencia;
  const tpEmis = emContingencia ? "9" : "1";
  try {
    const bytes = crypto.getRandomValues(new Uint32Array(1));
    const cNF = String(bytes[0] % 100000000).padStart(8, "0");
    const reservado = await c.user.rpc("fiscal_reservar_numero_documento", {
      p_documento_fiscal_id: id,
      p_serie: String(nota.serie),
      p_c_nf: cNF,
      p_tp_amb: tpAmb,
    });
    if (reservado.error) {
      throw new Error(
        "Não foi possível reservar a numeração fiscal. Consulte a tentativa anterior.",
      );
    }
    const res = Array.isArray(reservado.data)
      ? reservado.data[0]
      : reservado.data;
    if (!res?.o_numero || !res.o_c_nf) {
      throw new Error("Numeração não confirmada pelo ERP.");
    }
    nota.serie = Number(res.o_serie);
    const ctg = contingencia?.contingencia;
    const montada = await montarNota(
      empresa,
      nota,
      calc,
      Number(res.o_numero),
      res.o_c_nf,
      {
        ...opcoesQr(c, m, tpEmis),
        tpEmis,
        ...(emContingencia
          ? {
            dhCont: ctg?.dh_inicio || calc.emissao,
            xJust: String(ctg?.justificativa || "SEFAZ indisponivel para autorizacao da NFC-e").slice(0, 256),
          }
          : {}),
      },
    );
    const xml = assinar(montada.xml, m);
    const inicio = await rpc(c, "iniciar", id, {
      numero: Number(res.o_numero),
      serie: nota.serie,
      cNF: res.o_c_nf,
      chave: montada.chave,
      emissor: empresa,
      entrada: nota,
      xml_assinado: xml,
      tpAmb,
      ambiente,
      modelo: "65",
      contingencia: emContingencia,
    });
    n = inicio.documento;
    if (!inicio.iniciado) return resumo(n);
    iniciada = true;
    if (emContingencia) {
      return saida(c, await rpc(c, "contingencia", id, { lease: n.lease }));
    }
    let resultado: Decisao;
    try {
      resultado = interpretar(
        await transporte(
          empresa.endereco.uf,
          "autorizacao",
          corpoEmissao(xml, n.numero),
          m,
          { ambiente, modelo: "65" },
        ),
        n.chave,
        xml,
      );
    } catch {
      resultado = desconhecida();
    }
    return saida(
      c,
      await rpc(c, "resultado", id, { lease: n.lease, resultado }),
    );
  } catch (erro) {
    if (!iniciada) {
      const atual = await rpc(c, "obter", id).catch(() => undefined);
      if (atual) return resumo(atual);
      if (atual === null) {
        const r = await c.admin.from("documentos_fiscais").select(
          "retorno_provedor",
        ).eq("id", id).eq("empresa_id", c.empresaId).single();
        const marcador = r.data?.retorno_provedor?.emissao_tentativa;
        if (
          !r.error &&
          !["enviando", "desconhecida", "denegada"].includes(marcador?.situacao)
        ) {
          await c.admin.from("documentos_fiscais").update({
            status: "rejeitada",
            mensagem_rejeicao:
              "Validação local não concluída; nenhum envio iniciado.",
          }).eq("id", id).eq("empresa_id", c.empresaId).eq(
            "status",
            "processando",
          );
        }
      }
    }
    if (iniciada) {
      return {
        status: "situacao_desconhecida",
        motor: "conector_supabase",
        mensagem:
          "A SEFAZ pode ter recebido a NFC-e. Consulte o documento antes de qualquer nova emissão.",
      };
    }
    throw erro;
  }
}
export async function consultar(
  c: Contexto,
  id: string,
  transporte: Transporte = chamarSefaz,
) {
  await documentoPermitido(c, id);
  const anterior = await rpc(c, "obter", id);
  if (!anterior) {
    throw new Error("Esta NFC-e não pertence ao conector Supabase.");
  }
  if (anterior.situacao === "cancelada") return resumo(anterior);
  const m = await material(c, anterior.emissor.cnpj);
  const trava = await rpc(c, "consultar", id);
  if (trava.ocupado) return { ...resumo(anterior), consultaEmAndamento: true };
  const n = trava.documento;
  const ambiente = ambienteDoDocumento(n);
  const modelo = modeloDaChave(n.chave);
  let resultado: Decisao;
  try {
    resultado = interpretar(
      await transporte(
        n.emissor.endereco.uf,
        "consulta",
        corpoConsulta(n.chave, tpAmbiente(ambiente)),
        m,
        { ambiente, modelo },
      ),
      n.chave,
      n.xml_assinado,
      true,
    );
  } catch {
    resultado = desconhecida();
  }
  return saida(c, await rpc(c, "resultado", id, { lease: n.lease, resultado }));
}
export async function transmitirContingencia(
  c: Contexto,
  id: string,
  transporte: Transporte = chamarSefaz,
) {
  await documentoPermitido(c, id);
  const anterior = await rpc(c, "obter", id);
  if (!anterior) throw new Error("NFC-e não encontrada no conector.");
  if (anterior.situacao === "autorizada" || anterior.situacao === "cancelada") {
    return resumo(anterior);
  }
  if (anterior.situacao !== "contingencia") {
    throw new Error("Somente NFC-e em contingência pendente pode ser transmitida.");
  }
  const m = await material(c, anterior.emissor.cnpj);
  const trava = await rpc(c, "transmitir_contingencia", id);
  if (trava.ocupado) return { ...resumo(anterior), consultaEmAndamento: true };
  const n = trava.documento;
  const ambiente = ambienteDoDocumento(n);
  let resultado: Decisao;
  try {
    resultado = interpretar(
      await transporte(
        n.emissor.endereco.uf,
        "autorizacao",
        corpoEmissao(n.xml_assinado, n.numero),
        m,
        { ambiente, modelo: "65" },
      ),
      n.chave,
      n.xml_assinado,
    );
  } catch {
    resultado = desconhecida();
  }
  return saida(c, await rpc(c, "resultado", id, { lease: n.lease, resultado }));
}
export async function cancelar(
  c: Contexto,
  id: string,
  justificativa: string,
  transporte: Transporte = chamarSefaz,
) {
  await documentoPermitido(c, id);
  const n = await rpc(c, "obter", id);
  if (!n) throw new Error("NFC-e não encontrada no conector.");
  if (n.situacao === "cancelada") return resumo(n);
  if (n.situacao !== "autorizada" || n.cancelamento_pendente) {
    throw new Error("Consulte a NFC-e antes de enviar o cancelamento.");
  }
  const m = await material(c, n.emissor.cnpj);
  const ambiente = ambienteDoDocumento(n);
  const modelo = modeloDaChave(n.chave);
  const xml = assinar(
    montarCancelamento(
      n.chave,
      n.emissor.cnpj,
      n.resultado.protocolo,
      justificativa,
      dataFiscal(n.emissor.endereco.uf),
      ambiente,
    ),
    m,
    "infEvento",
  );
  const trava = await rpc(c, "cancelar", id, { xml });
  if (trava.ocupado) return { ...resumo(n), consultaEmAndamento: true };
  let resultado: Decisao;
  try {
    resultado = interpretarCancelamento(
      await transporte(
        n.emissor.endereco.uf,
        "evento",
        corpoCancelamento(xml),
        m,
        { ambiente, modelo },
      ),
      n.chave,
      tpAmbiente(ambiente),
    );
    if (resultado.situacao !== "cancelada") {
      resultado = interpretar(
        await transporte(
          n.emissor.endereco.uf,
          "consulta",
          corpoConsulta(n.chave, tpAmbiente(ambiente)),
          m,
          { ambiente, modelo },
        ),
        n.chave,
        n.xml_assinado,
        true,
      );
    }
  } catch {
    resultado = desconhecida();
  }
  return saida(
    c,
    await rpc(c, "resultado_cancelamento", id, {
      lease: trava.documento.lease,
      resultado,
    }),
  );
}
export async function obterXml(c: Contexto, id: string) {
  await documentoPermitido(c, id);
  const n = await rpc(c, "obter", id);
  if (n?.xml_final) return n.xml_final;
  if (n?.situacao === "contingencia" && n.xml_assinado) return n.xml_assinado;
  throw new Error("XML autorizado ainda indisponível.");
}
export async function inutilizar(
  c: Contexto,
  dados: {
    modelo: ModeloFiscal;
    serie: number;
    inicio: number;
    fim: number;
    justificativa: string;
  },
  transporte: Transporte = chamarSefaz,
) {
  if (c.config.nfce_motor !== "conector_supabase") {
    throw new Error("Selecione o conector nesta empresa para inutilizar numeração.");
  }
  const empresa = (await import("./erp.ts")).empresaDoErp(c.config);
  const ambiente = ambienteDaConfig(c.config);
  const m = await material(c, empresa.cnpj);
  const xml = assinar(
    montarInutilizacao({
      uf: empresa.endereco.uf,
      cnpj: empresa.cnpj,
      modelo: dados.modelo,
      serie: dados.serie,
      inicio: dados.inicio,
      fim: dados.fim,
      justificativa: dados.justificativa,
      ambiente,
      ano: dataFiscal(empresa.endereco.uf).slice(2, 4),
    }),
    m,
    "infInut",
  );
  const iniciar = await c.admin.rpc("nfce_direta_inutilizar", {
    p_empresa: c.empresaId, p_id: null, p_acao: "iniciar", p_dados: {
      modelo: dados.modelo, serie: dados.serie, inicio: dados.inicio, fim: dados.fim,
      justificativa: dados.justificativa.trim(), ambiente, tp_amb: tpAmbiente(ambiente),
      ano: dataFiscal(empresa.endereco.uf).slice(2, 4), xml,
    },
  });
  if (iniciar.error || !iniciar.data) throw new Error("Não foi possível registrar a inutilização antes do envio. Nenhum envio foi realizado.");
  if (!iniciar.data.iniciado) return { ...iniciar.data.documento, nenhum_reenvio: true };
  const id = iniciar.data.documento.id;
  let retorno;
  try {
    retorno = interpretarInutilizacao(await transporte(
      empresa.endereco.uf,
      "inutilizacao",
      xml,
      m,
      { ambiente, modelo: dados.modelo },
    ),
    tpAmbiente(ambiente), xml);
  } catch {
    retorno = { situacao: "desconhecida", cStat: "", motivo: "Inutilização sem confirmação completa. Consulte a SEFAZ antes de tentar novamente.", xml_retorno: "" };
  }
  const gravar = await c.admin.rpc("nfce_direta_inutilizar", {
    p_empresa: c.empresaId, p_id: id, p_acao: "resultado", p_dados: retorno,
  });
  if (gravar.error) {
    throw new Error("A SEFAZ respondeu, mas o ERP não gravou a inutilização. Consulte o protocolo.");
  }
  return { ...retorno, id, ambiente };
}
