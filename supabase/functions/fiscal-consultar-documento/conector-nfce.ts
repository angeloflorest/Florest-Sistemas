// Consulta de NFC-e emitida pelo Conector Fiscal. Não reemite e não cria documento novo.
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

function xmlBase64(texto: string) {
  const bytes = new TextEncoder().encode(texto);
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

export async function consultarNfceConector(opts: {
  admin: Admin;
  empresaId: string;
  documentoFiscalId: string;
  documentoConectorId: string;
  acao: string;
  responder: Responder;
}) {
  const { url, chave } = ambienteConector();
  if (!url || !chave) {
    return opts.responder({ status: "erro_integracao", resultado: "erro_integracao", mensagem: "Conector fiscal não configurado neste ambiente." }, 503);
  }
  let consulta: Response;
  try {
    consulta = await fetch(`${url}/v1/documentos/${opts.documentoConectorId}`, {
      headers: { authorization: `Bearer ${chave}` },
      signal: AbortSignal.timeout(55000),
    });
  } catch {
    return opts.responder({ status: "consultado", resultado: "erro_integracao", mensagem: "Não foi possível consultar o conector fiscal agora. O documento continua bloqueado." });
  }
  const doc = await consulta.json().catch(() => null);
  if (consulta.status !== 200 || !doc) {
    return opts.responder({ status: "consultado", resultado: "erro_integracao", mensagem: "O conector não devolveu a situação desta NFC-e. O documento continua bloqueado." });
  }
  if (doc.status === "PROCESSANDO") {
    return opts.responder({ status: "consultado", resultado: "em_processamento", mensagem: "A NFC-e ainda está em processamento. Aguarde e consulte novamente.", numero: doc.numero ?? null, serie: doc.serie ?? null });
  }
  if (doc.status === "REJEITADO") {
    await opts.admin.from("documentos_fiscais").update({
      status: "rejeitada",
      c_stat: doc.retorno_fisco?.codigo ?? null,
      mensagem_rejeicao: doc.retorno_fisco?.motivo ?? "NFC-e rejeitada.",
      atualizado_em: new Date().toISOString(),
    }).eq("id", opts.documentoFiscalId).eq("empresa_id", opts.empresaId);
    return opts.responder({ status: "consultado", resultado: "rejeitada", mensagem: `A NFC-e foi rejeitada: ${doc.retorno_fisco?.motivo || "motivo não informado"}.`, numero: doc.numero ?? null, serie: doc.serie ?? null });
  }
  if (doc.status === "CANCELADO" || doc.status === "CANCELADA") {
    await opts.admin.from("documentos_fiscais").update({ status: "cancelada", atualizado_em: new Date().toISOString() })
      .eq("id", opts.documentoFiscalId).eq("empresa_id", opts.empresaId).eq("status", "autorizada");
    return opts.responder({ status: "consultado", resultado: "cancelada", mensagem: "A NFC-e consta como cancelada.", numero: doc.numero ?? null, serie: doc.serie ?? null });
  }
  if (doc.status !== "AUTORIZADO") {
    return opts.responder({ status: "consultado", resultado: "inconclusiva", mensagem: `Situação do documento: ${doc.status}. O documento continua bloqueado.`, numero: doc.numero ?? null, serie: doc.serie ?? null });
  }

  let xml: string | null = null;
  try {
    const rx = await fetch(`${url}/v1/documentos/${opts.documentoConectorId}/xml`, {
      headers: { authorization: `Bearer ${chave}` },
      signal: AbortSignal.timeout(55000),
    });
    if (rx.status === 200) {
      const texto = await rx.text();
      if (texto.trim().startsWith("<")) xml = texto;
    }
  } catch { /* XML fica pendente; a autorização não é desfeita */ }

  const atualizacao: Record<string, unknown> = {
    status: "autorizada",
    numero: doc.numero != null ? String(doc.numero) : null,
    serie: doc.serie != null ? String(doc.serie) : null,
    chave_acesso: doc.chave ?? null,
    protocolo: doc.protocolo ?? null,
    c_stat: doc.retorno_fisco?.codigo ?? null,
    provedor_id: doc.id,
    id_dfe: doc.id,
    retorno_provedor: { motor: "conector", documento_id: doc.id, ambiente: doc.ambiente ?? null, referencia: doc.referencia ?? null, status_conector: doc.status },
    atualizado_em: new Date().toISOString(),
  };
  if (xml) atualizacao.xml_conteudo = xmlBase64(xml);
  await opts.admin.from("documentos_fiscais").update(atualizacao)
    .eq("id", opts.documentoFiscalId).eq("empresa_id", opts.empresaId);

  const resultado = xml ? (opts.acao === "recuperar_xml" ? "xml_recuperado" : "autorizada_conciliada") : "autorizada_xml_pendente";
  const nota = doc.numero ? `NFC-e nº ${doc.numero}` : "NFC-e";
  return opts.responder({
    status: "consultado",
    resultado,
    mensagem: xml
      ? `A ${nota} foi autorizada. O documento foi atualizado com a chave e o protocolo — nenhuma nota nova foi criada.`
      : `A ${nota} foi autorizada, mas o XML ainda não pôde ser recuperado. Não emita novamente.`,
    numero: doc.numero ?? null,
    serie: doc.serie ?? null,
  });
}
