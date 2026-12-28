// Cancelamento de NFC-e emitida pelo Conector Fiscal. Notas da Dados Jah seguem o fluxo antigo.
type Admin = { from: (t: string) => any };
type Responder = (body: unknown, status?: number) => Response;

function ambienteConector() {
  return {
    url: (Deno.env.get("CONECTOR_FISCAL_URL") ?? "").replace(/\/+$/, ""),
    chave: Deno.env.get("CONECTOR_FISCAL_CHAVE") ?? "",
  };
}

export function documentoDoConector(doc: { retorno_provedor?: any; provedor_id?: string | null; id_dfe?: string | null }) {
  const motor = doc?.retorno_provedor && typeof doc.retorno_provedor === "object" ? doc.retorno_provedor.motor : null;
  if (motor !== "conector") return null;
  const id = String(doc.retorno_provedor.documento_id || doc.provedor_id || doc.id_dfe || "").trim();
  return id || null;
}

export async function cancelarNfceConector(opts: {
  admin: Admin;
  empresaId: string;
  documentoFiscalId: string;
  documentoConectorId: string;
  justificativa: string;
  responder: Responder;
}) {
  const { url, chave } = ambienteConector();
  if (!url || !chave) return opts.responder({ error: "Conector fiscal não configurado neste ambiente." }, 503);
  let resposta: Response;
  try {
    resposta = await fetch(`${url}/v1/documentos/${opts.documentoConectorId}/cancelamento`, {
      method: "POST",
      headers: { authorization: `Bearer ${chave}`, "content-type": "application/json" },
      body: JSON.stringify({ justificativa: opts.justificativa }),
      signal: AbortSignal.timeout(55000),
    });
  } catch {
    return opts.responder({ error: "O cancelamento não foi confirmado. A nota continua autorizada. Tente novamente." }, 502);
  }
  const corpo = await resposta.json().catch(() => ({}));
  if (resposta.status >= 400) {
    return opts.responder({ error: corpo?.mensagem || "Não foi possível cancelar a NFC-e no conector fiscal.", status: "autorizada" }, resposta.status === 422 ? 422 : 502);
  }
  if (corpo?.status === "PROCESSANDO") {
    return opts.responder({ error: "O cancelamento foi enviado e ainda aguarda a SEFAZ. A nota continua autorizada até a confirmação.", status: "autorizada" }, 409);
  }
  if (corpo?.status !== "REGISTRADO") {
    return opts.responder({
      error: `Cancelamento rejeitado${corpo?.retorno_fisco?.codigo ? ` — cStat ${corpo.retorno_fisco.codigo}` : ""}: ${corpo?.retorno_fisco?.motivo || corpo?.mensagem || "motivo não informado"}. A nota continua AUTORIZADA.`,
      status: "autorizada",
      rejeitado: true,
      cStat: corpo?.retorno_fisco?.codigo ?? null,
      xMotivo: corpo?.retorno_fisco?.motivo ?? null,
    }, 422);
  }
  const { data: atualizado, error } = await opts.admin.from("documentos_fiscais")
    .update({ status: "cancelada", atualizado_em: new Date().toISOString() })
    .eq("id", opts.documentoFiscalId).eq("empresa_id", opts.empresaId).eq("status", "autorizada")
    .select("id").maybeSingle();
  if (error || !atualizado) {
    return opts.responder({ error: "O cancelamento foi confirmado, mas o status local não pôde ser atualizado. Tente cancelar novamente.", canceladoNaSefaz: true }, 500);
  }
  await opts.admin.from("documentos_fiscais_eventos").insert({
    documento_fiscal_id: opts.documentoFiscalId,
    empresa_id: opts.empresaId,
    tipo_evento: "cancelamento_nfce",
    status: "cancelada",
    c_stat: corpo?.retorno_fisco?.codigo ?? null,
    mensagem: corpo?.retorno_fisco?.motivo || "NFC-e cancelada no conector fiscal.",
    x_motivo: corpo?.retorno_fisco?.motivo ?? null,
  });
  return opts.responder({
    status: "cancelada",
    jaCancelada: false,
    cStat: corpo?.retorno_fisco?.codigo ?? null,
    xMotivo: corpo?.retorno_fisco?.motivo ?? null,
    protocoloCancelamento: corpo?.protocolo ?? null,
    mensagem: "NFC-e cancelada com sucesso.",
  });
}
