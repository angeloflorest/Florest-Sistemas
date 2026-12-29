import { calcular, dataFiscal } from "./modelo.ts";
import { assinar, conferirMaterial, type Material } from "./certificado.ts";
import { montarCancelamento, montarNota } from "./xml.ts";
import {
  chamarSefaz,
  corpoCancelamento,
  corpoConsulta,
  corpoEmissao,
  type Decisao,
  interpretar,
  interpretarCancelamento,
  type Transporte,
} from "./sefaz.ts";
import { type Cliente, montarVenda } from "./erp.ts";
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
async function material(c: Contexto): Promise<Material> {
  const r = await c.admin.rpc("nfce_direta_certificado", {
    p_empresa: c.empresaId,
  });
  if (r.error || !r.data) {
    throw new Error("Envie o certificado A1 desta empresa em Configurações → Certificado digital A1, com o conector selecionado.");
  }
  conferirMaterial(r.data);
  return r.data;
}
export function resumo(n: any) {
  if (!n) return null;
  const r = n.situacao === "cancelada"
    ? (n.cancelamento_resultado ?? n.resultado)
    : n.resultado;
  return {
    id: n.documento_id,
    motor: "conector_supabase",
    ambiente: "homologacao",
    status: n.situacao === "enviando" || n.situacao === "desconhecida"
      ? "situacao_desconhecida"
      : n.situacao,
    numero: n.numero,
    serie: n.serie,
    chaveAcesso: n.chave,
    protocolo: r?.protocolo ?? null,
    cStat: r?.cStat ?? null,
    xMotivo: r?.motivo ??
      "Consulte a situação desta NFC-e antes de qualquer nova emissão.",
    temXml: !!n.xml_final,
    temPdf: false,
    cancelamentoPendente: n.cancelamento_pendente,
  };
}
async function saida(c: Contexto, n: any) {
  let temPdf = false;
  if (n?.xml_final && ["autorizada", "cancelada"].includes(n.situacao)) {
    try {
      const { gerarDanfe } = await import("./danfe.ts");
      const bytes = await gerarDanfe(n.xml_final, n.situacao === "cancelada");
      let bin = "";
      for (let i = 0; i < bytes.length; i += 8192) {
        bin += String.fromCharCode(...bytes.subarray(i, i + 8192));
      }
      const r = await c.admin.from("documentos_fiscais").update({
        pdf_conteudo: btoa(bin),
      }).eq("id", n.documento_id).eq("empresa_id", c.empresaId).eq(
        "status",
        n.situacao,
      ).select("id").maybeSingle();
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
  if (r.error || !r.data || r.data.tipo_documento !== "nfce") {
    throw new Error("NFC-e não encontrada para esta empresa ou sem permissão.");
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
  const anterior = await rpc(c, "obter", id);
  if (anterior) return resumo(anterior); // Um clique repetido nunca retransmite.
  if (
    c.config.nfce_motor !== "conector_supabase" ||
    c.config.nfce_ambiente !== "homologacao"
  ) throw new Error("Selecione o conector nesta empresa em homologação.");
  const { empresa, nota } = await montarVenda(
    c.admin,
    c.user,
    c.empresaId,
    doc,
    c.config,
  );
  const m = await material(c);
  // Antes de reservar, validar tudo que não depende da identidade fiscal.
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
  try {
    const bytes = crypto.getRandomValues(new Uint32Array(1));
    const cNF = String(bytes[0] % 100000000).padStart(8, "0");
    const reservado = await c.user.rpc("fiscal_reservar_numero_documento", {
      p_documento_fiscal_id: id,
      p_serie: String(nota.serie),
      p_c_nf: cNF,
      p_tp_amb: "2",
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
    const montada = montarNota(
      empresa,
      nota,
      calc,
      Number(res.o_numero),
      res.o_c_nf,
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
    });
    n = inicio.documento;
    if (!inicio.iniciado) return resumo(n);
    iniciada = true;
    let resultado: Decisao;
    try {
      resultado = interpretar(
        await transporte(
          empresa.endereco.uf,
          "autorizacao",
          corpoEmissao(xml, n.numero),
          m,
        ),
        n.chave,
        xml,
      );
    } catch {
      resultado = desconhecida();
    }
    // Se a persistência falhar, a linha permanece enviando e a próxima ação será consulta.
    return saida(
      c,
      await rpc(c, "resultado", id, { lease: n.lease, resultado }),
    );
  } catch (erro) {
    if (!iniciada) {
      const atual = await rpc(c, "obter", id).catch(() => undefined);
      if (atual) return resumo(atual);
      if (atual === null) {
        // Só retorna ao estado rejeitado se o banco comprovar que nenhum envio foi iniciado.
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
  const m = await material(c);
  const trava = await rpc(c, "consultar", id);
  if (trava.ocupado) return { ...resumo(anterior), consultaEmAndamento: true };
  const n = trava.documento;
  let resultado: Decisao;
  try {
    resultado = interpretar(
      await transporte(
        n.emissor.endereco.uf,
        "consulta",
        corpoConsulta(n.chave),
        m,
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
  const m = await material(c);
  const xml = assinar(
    montarCancelamento(
      n.chave,
      n.emissor.cnpj,
      n.resultado.protocolo,
      justificativa,
      dataFiscal(n.emissor.endereco.uf),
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
      ),
      n.chave,
    );
    if (resultado.situacao !== "cancelada") {
      resultado = interpretar(
        await transporte(
          n.emissor.endereco.uf,
          "consulta",
          corpoConsulta(n.chave),
          m,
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
  if (!n?.xml_final) throw new Error("XML autorizado ainda indisponível.");
  return n.xml_final;
}
