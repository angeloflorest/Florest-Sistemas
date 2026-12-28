// Emissão NFC-e (modelo 65) pelo Conector Fiscal, a partir da venda já gravada.
// O PDV continua chamando fiscal-emitir-documento com documento_fiscal_id.
import {
  digitos,
  dinheiro,
  empresaParaConector,
  impostosDoProduto,
  meioPagamento,
  pendenciasProduto,
  quantidade4,
} from "./conector-mapa.mjs";
import { ratearAjustesBar } from "./bar-financeiro.mjs";

type Admin = {
  from: (t: string) => any;
  rpc: (n: string, a?: Record<string, unknown>) => Promise<{ data: any; error: any }>;
};
type Responder = (body: unknown, status?: number) => Response;

const UUID = /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i;

export function motorNfceEhConector() {
  return (Deno.env.get("FISCAL_MOTOR_NFCE") ?? "").trim().toLowerCase() === "conector";
}

function ambienteConector() {
  return {
    url: (Deno.env.get("CONECTOR_FISCAL_URL") ?? "").replace(/\/+$/, ""),
    chave: Deno.env.get("CONECTOR_FISCAL_CHAVE") ?? "",
  };
}

async function conector(caminho: string, init: RequestInit & { extras?: Record<string, string> } = {}) {
  const { url, chave } = ambienteConector();
  const r = await fetch(url + caminho, {
    ...init,
    headers: {
      authorization: `Bearer ${chave}`,
      ...(init.body ? { "content-type": "application/json" } : {}),
      ...(init.extras ?? {}),
    },
    signal: AbortSignal.timeout(55000),
  });
  return r;
}

async function conectorJson(caminho: string, init: RequestInit & { extras?: Record<string, string> } = {}) {
  const r = await conector(caminho, init);
  const corpo = await r.json().catch(() => ({ mensagem: "O conector respondeu em formato inesperado." }));
  return { status: r.status, corpo };
}

async function documentoPorReferencia(referencia: string) {
  const lista = await conectorJson(`/v1/documentos?referencia=${encodeURIComponent(referencia)}&tipo=NFCE&limite=5`);
  const itens = Array.isArray(lista.corpo?.itens) ? lista.corpo.itens : [];
  const item = itens.find((doc: { referencia?: string; id?: string }) => doc?.referencia === referencia && doc?.id);
  return lista.status === 200 && item ? item : null;
}

async function gravarDocumentoConector(
  admin: Admin,
  documentoFiscalId: string,
  empresaId: string,
  doc: Record<string, any>,
  responder: Responder,
) {
  const xml = doc.status === "AUTORIZADO" ? await baixarXml(doc.id) : null;
  const pdf = doc.status === "AUTORIZADO" ? await baixarPdf(doc.id) : null;
  const gravado = await gravarRetornoConector(admin, documentoFiscalId, empresaId, doc, xml, pdf);
  if (gravado.status === "autorizada" || gravado.status === "rejeitada") return responder(gravado);
  return responder({ ...gravado, mensagem: "Emissão ainda em processamento. Consulte novamente em instantes." });
}

async function reverter(admin: Admin, id: string, empresaId: string, motivo: string, status = "rejeitada") {
  await admin.from("documentos_fiscais").update({
    status,
    mensagem_rejeicao: status === "rejeitada" ? motivo : null,
    atualizado_em: new Date().toISOString(),
  }).eq("id", id).eq("empresa_id", empresaId);
}

function xmlBase64(texto: string) {
  const bytes = new TextEncoder().encode(texto);
  let bin = "";
  for (let i = 0; i < bytes.length; i += 0x8000) bin += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(bin);
}

async function baixarXml(id: string) {
  const r = await conector(`/v1/documentos/${id}/xml`);
  if (r.status !== 200) return null;
  const texto = await r.text();
  return texto.trim().startsWith("<") ? texto : null;
}

async function baixarPdf(id: string) {
  const r = await conector(`/v1/documentos/${id}/pdf`);
  if (r.status !== 200) return null;
  const buf = new Uint8Array(await r.arrayBuffer());
  let bin = "";
  for (let i = 0; i < buf.length; i += 0x8000) bin += String.fromCharCode(...buf.subarray(i, i + 0x8000));
  return btoa(bin);
}

async function empresaNoConector(admin: Admin, empresaId: string, config: Record<string, unknown>) {
  const montada = empresaParaConector(config);
  if (montada.faltas) return { erro: `Complete o cadastro fiscal da empresa antes de emitir: ${montada.faltas.join(", ")}.` };
  const cnpj = montada.empresa!.cnpj;
  const lista = await conectorJson("/v1/empresas");
  if (lista.status !== 200 || !Array.isArray(lista.corpo)) return { erro: "Não foi possível consultar a empresa no conector fiscal." };
  const achada = lista.corpo.find((e: { cnpj?: string }) => digitos(e.cnpj) === cnpj);
  let empresa = achada;
  if (achada?.id) {
    const atualizada = await conectorJson(`/v1/empresas/${achada.id}`, { method: "PUT", body: JSON.stringify(montada.empresa) });
    if (atualizada.status >= 400) return { erro: atualizada.corpo?.mensagem || "Não foi possível atualizar a empresa no conector fiscal." };
    empresa = atualizada.corpo;
  } else {
    const criada = await conectorJson("/v1/empresas", { method: "POST", body: JSON.stringify(montada.empresa) });
    if (criada.status >= 400 || !criada.corpo?.id) {
      return { erro: criada.corpo?.mensagem || "Não foi possível cadastrar a empresa no conector fiscal." };
    }
    empresa = criada.corpo;
  }
  return { id: String(empresa.id), certificado: empresa.certificado ?? null };
}

async function alinharSerie(admin: Admin, empresaId: string, empresaConectorId: string, serie: number, tpAmb: string) {
  const { data } = await admin.from("documentos_fiscais")
    .select("numero")
    .eq("empresa_id", empresaId)
    .eq("tipo_documento", "nfce")
    .eq("serie", String(serie))
    .eq("tp_ambiente", tpAmb)
    .not("numero", "is", null)
    .order("numero", { ascending: false })
    .limit(1);
  const ultimo = Number(data?.[0]?.numero);
  if (!Number.isFinite(ultimo) || ultimo < 1) return null;
  const ajuste = await conectorJson(`/v1/empresas/${empresaConectorId}/series`, {
    method: "PUT",
    body: JSON.stringify({ tipo: "NFCE", serie, proximo_numero: ultimo + 1 }),
  });
  if (ajuste.status === 409) return null;
  if (ajuste.status >= 400) return ajuste.corpo?.mensagem || "Não foi possível alinhar a numeração da NFC-e no conector.";
  return null;
}

function tpAmbiente(ambiente: string | undefined) {
  return ambiente === "producao" ? "1" : "2";
}

export async function gravarRetornoConector(
  admin: Admin,
  documentoFiscalId: string,
  empresaId: string,
  doc: Record<string, any>,
  xml: string | null,
  pdf: string | null,
) {
  const autorizado = doc.status === "AUTORIZADO";
  const rejeitado = doc.status === "REJEITADO";
  const status = autorizado ? "autorizada" : rejeitado ? "rejeitada" : "processando";
  const retorno = {
    motor: "conector",
    documento_id: doc.id,
    ambiente: doc.ambiente ?? null,
    referencia: doc.referencia ?? null,
    status_conector: doc.status ?? null,
    versao: doc.versao ?? null,
  };
  const atualizacao: Record<string, unknown> = {
    status,
    valor: doc.totais?.total != null ? Number(doc.totais.total) : undefined,
    numero: doc.numero != null ? String(doc.numero) : null,
    serie: doc.serie != null ? String(doc.serie) : null,
    chave_acesso: doc.chave ?? null,
    protocolo: doc.protocolo ?? null,
    c_stat: doc.retorno_fisco?.codigo ?? null,
    mensagem_rejeicao: rejeitado ? (doc.retorno_fisco?.motivo || "NFC-e rejeitada.") : null,
    tp_ambiente: tpAmbiente(doc.ambiente),
    ambiente: doc.ambiente ?? null,
    dh_emissao: doc.emitido_em ?? null,
    dh_recebimento: doc.autorizado_em ?? null,
    provedor_id: doc.id ?? null,
    id_dfe: doc.id ?? null,
    referencia_api: doc.referencia ?? null,
    retorno_provedor: retorno,
    atualizado_em: new Date().toISOString(),
  };
  if (xml) atualizacao.xml_conteudo = xmlBase64(xml);
  if (pdf) atualizacao.pdf_conteudo = pdf;
  const { error } = await admin.from("documentos_fiscais").update(atualizacao)
    .eq("id", documentoFiscalId).eq("empresa_id", empresaId);
  if (error) throw error;
  await admin.from("documentos_fiscais_eventos").insert({
    documento_fiscal_id: documentoFiscalId,
    empresa_id: empresaId,
    tipo_evento: "emissao_nfce",
    status,
    c_stat: doc.retorno_fisco?.codigo ?? null,
    mensagem: doc.retorno_fisco?.motivo ?? doc.status ?? null,
  });
  return {
    status,
    cStat: doc.retorno_fisco?.codigo ?? null,
    xMotivo: doc.retorno_fisco?.motivo ?? null,
    numero: doc.numero ?? null,
    chaveAcesso: doc.chave ?? null,
    temXml: !!xml,
    temPdf: !!pdf,
  };
}

export async function emitirNfcePeloConector(opts: {
  admin: Admin;
  supabaseUser: Admin;
  empresaId: string;
  documentoFiscalId: string;
  vendaId: string;
  tipoVenda: string | null;
  ajuste: { desconto: number; outros: number; total: number } | null;
  responder: Responder;
}) {
  const { admin, supabaseUser, empresaId, documentoFiscalId, vendaId, tipoVenda, ajuste, responder } = opts;
  const { url, chave } = ambienteConector();
  if (!url || !chave) return responder({ error: "Conector fiscal não configurado neste ambiente." }, 503);

  const capacidades = await conectorJson("/v1/capacidades");
  if (capacidades.status !== 200) return responder({ error: "O conector fiscal recusou a chave de acesso." }, 502);
  const ambiente = String(capacidades.corpo?.ambiente ?? "");
  if (ambiente === "producao") {
    return responder({ error: "O conector está em produção. Neste ambiente de teste a emissão com valor fiscal permanece bloqueada." }, 422);
  }
  if (ambiente !== "simulacao" && ambiente !== "homologacao") {
    return responder({ error: "O conector precisa estar em simulação ou homologação neste ambiente de teste." }, 422);
  }

  const { data: config } = await admin.from("configuracoes_fiscais").select("*").eq("empresa_id", empresaId).maybeSingle();
  if (!config) return responder({ error: "Configurações fiscais não encontradas para esta empresa." }, 422);
  if (config.nfce_ambiente === "producao") {
    return responder({ error: "A empresa está em produção. A emissão pelo conector neste ambiente de teste só ocorre em homologação ou simulação." }, 422);
  }

  const { data: ctg } = await supabaseUser.rpc("fiscal_contingencia_status");
  if (ctg?.ativa) {
    return responder({
      status: "contingencia_ativa",
      codigo: "contingencia_ativa",
      mensagem: "Há contingência offline de NFC-e ATIVA: a emissão normal está suspensa. Emita em contingência pelo PDV ou peça a um usuário do módulo Fiscal para encerrar a contingência.",
    });
  }

  const { data: travado, error: travaError } = await admin.from("documentos_fiscais")
    .update({ status: "processando", atualizado_em: new Date().toISOString() })
    .eq("id", documentoFiscalId).eq("empresa_id", empresaId)
    .in("status", ["nao_emitida", "rejeitada"]).select().maybeSingle();
  if (travaError) return responder({ error: "Erro interno ao iniciar a emissão." }, 500);
  if (!travado) {
    const { data: atual } = await admin.from("documentos_fiscais")
      .select("status, numero, serie, chave_acesso, protocolo, retorno_provedor, provedor_id")
      .eq("id", documentoFiscalId).eq("empresa_id", empresaId).maybeSingle();
    if (atual?.status === "autorizada") {
      return responder({ status: "autorizada", jaAutorizada: true, numero: atual.numero, chaveAcesso: atual.chave_acesso, protocolo: atual.protocolo });
    }
    if (atual?.status === "processando") {
      const idConector = String(atual.provedor_id || atual.retorno_provedor?.documento_id || "").trim();
      let doc = null;
      if (idConector) {
        const consulta = await conectorJson(`/v1/documentos/${idConector}`);
        if (consulta.status === 200) doc = consulta.corpo;
      }
      if (!doc?.id) {
        const referenciaSalva = String(atual.retorno_provedor?.referencia || "").trim();
        const referenciaPrevista = `erp-${empresaId.slice(0, 8)}-${documentoFiscalId}`;
        doc = await documentoPorReferencia(referenciaSalva || referenciaPrevista);
      }
      if (doc?.id && UUID.test(String(doc.id))) {
        return gravarDocumentoConector(admin, documentoFiscalId, empresaId, doc, responder);
      }
    }
    return responder({ error: "Esta emissão já está em processamento. Aguarde." }, 409);
  }

  let enviado = false;
  let referencia = "";
  try {
    const { data: itens, error: itensError } = await admin.from("itens_venda")
      .select("quantidade, preco_unitario, subtotal, produtos ( nome, codigo, gtin, ncm, cest, cfop, unidade_comercial, origem_mercadoria, cst_csosn, aliquota_icms, reducao_base_icms, cst_pis, cst_cofins, aliquota_pis, aliquota_cofins, ibs_cst, ibs_classificacao, tipo_fiscal )")
      .eq("venda_id", vendaId).eq("empresa_id", empresaId);
    if (itensError) {
      await reverter(admin, documentoFiscalId, empresaId, "Erro ao ler os itens da venda.");
      return responder({ error: "Não foi possível concluir a emissão. Tente novamente." }, 500);
    }
    const itensProduto = (itens ?? []).filter((i: any) => (i.produtos?.tipo_fiscal ?? "produto") === "produto");
    if (!itensProduto.length) {
      await reverter(admin, documentoFiscalId, empresaId, "", "nao_emitida");
      return responder({ error: "Esta venda não possui itens de mercadoria para gerar NFC-e." }, 422);
    }

    const pendentes = itensProduto.map((i: any) => ({ nome: i.produtos?.nome || "(produto sem nome)", campos: pendenciasProduto(i.produtos ?? {}, config.crt) }))
      .filter((p: { campos: string[] }) => p.campos.length);
    if (pendentes.length) {
      const mensagem = ["Não foi possível emitir a NFC-e.", "Existem produtos com dados fiscais pendentes:", ...pendentes.map((p: { nome: string; campos: string[] }) => `${p.nome} — ${p.campos.join(", ")}`)].join("\n");
      await reverter(admin, documentoFiscalId, empresaId, mensagem);
      return responder({ error: mensagem }, 422);
    }

    const { data: venda } = await admin.from("vendas")
      .select("id, numero_venda, cliente_id, forma_pagamento, total, tipo, cpf_nota, clientes ( nome, cpf )")
      .eq("id", vendaId).eq("empresa_id", empresaId).maybeSingle();
    if (!venda) {
      await reverter(admin, documentoFiscalId, empresaId, "Venda associada ao documento fiscal não encontrada.");
      return responder({ error: "Não foi possível concluir a emissão. Tente novamente." }, 500);
    }

    const rateio = ajuste && (Number(ajuste.desconto) > 0 || Number(ajuste.outros) > 0)
      ? ratearAjustesBar(itensProduto, ajuste.desconto || 0, ajuste.outros || 0)
      : null;
    const itensNota = itensProduto.map((item: any, idx: number) => {
      const p = item.produtos;
      const q = quantidade4(item.quantidade);
      const unit = dinheiro(item.preco_unitario);
      const desc = rateio ? dinheiro(rateio[idx].desconto) : "0.00";
      const outros = rateio ? dinheiro(rateio[idx].outros) : "0.00";
      return {
        codigo: String(p.codigo || p.nome || "ITEM").slice(0, 60),
        descricao: String(p.nome || "Item").trim().slice(0, 120),
        ...( /^(\d{8}|\d{12,14})$/.test(digitos(p.gtin)) ? { gtin: digitos(p.gtin) } : {} ),
        ncm: digitos(p.ncm),
        ...(digitos(p.cest).length === 7 ? { cest: digitos(p.cest) } : {}),
        cfop: digitos(p.cfop),
        unidade: String(p.unidade_comercial || "UN").trim().slice(0, 6),
        quantidade: q,
        valor_unitario: unit,
        ...(desc && desc !== "0.00" ? { desconto: desc } : {}),
        ...(outros && outros !== "0.00" ? { outros } : {}),
        impostos: impostosDoProduto(p, config.crt),
      };
    });

    const bruto = itensProduto.reduce((s: number, i: any) => s + Number(i.subtotal), 0);
    const total = ajuste ? Number(ajuste.total) : Number(venda.total || bruto);
    const totalTxt = dinheiro(total);
    if (!totalTxt || Number(totalTxt) <= 0) {
      await reverter(admin, documentoFiscalId, empresaId, "Total da venda inválido para NFC-e.");
      return responder({ error: "Total da venda inválido para NFC-e." }, 422);
    }

    let pagamentosLinhas: Array<{ forma_pagamento: string; valor: number }> = [];
    if (tipoVenda === "bar") {
      const { data: pags } = await admin.from("bar_pagamentos")
        .select("bar_pagamentos_formas ( forma_pagamento, valor )")
        .eq("venda_id", vendaId).eq("empresa_id", empresaId).eq("estornado", false);
      for (const p of pags ?? []) for (const f of p.bar_pagamentos_formas ?? []) pagamentosLinhas.push({ forma_pagamento: f.forma_pagamento, valor: Number(f.valor) });
    } else {
      const { data: pags } = await admin.from("vendas_pagamentos").select("forma_pagamento, valor, ordem").eq("venda_id", vendaId).eq("empresa_id", empresaId).order("ordem");
      pagamentosLinhas = (pags ?? []).map((p: any) => ({ forma_pagamento: p.forma_pagamento, valor: Number(p.valor) }));
      if (!pagamentosLinhas.length && venda.forma_pagamento && venda.forma_pagamento !== "dividido") {
        pagamentosLinhas = [{ forma_pagamento: venda.forma_pagamento, valor: Number(totalTxt) }];
      }
    }
    if (!pagamentosLinhas.length) {
      await reverter(admin, documentoFiscalId, empresaId, "A venda não tem forma de pagamento para a NFC-e.");
      return responder({ error: "A venda não tem forma de pagamento para a NFC-e." }, 422);
    }
    const somaPag = pagamentosLinhas.reduce((s, p) => s + Math.round(p.valor * 100), 0);
    if (somaPag !== Math.round(Number(totalTxt) * 100)) {
      const mensagem = "A soma das formas de pagamento é diferente do valor da NFC-e. Nenhuma nota foi emitida.";
      await reverter(admin, documentoFiscalId, empresaId, mensagem);
      return responder({ error: mensagem }, 422);
    }
    const pagamentos = pagamentosLinhas.map((p) => {
      const m = meioPagamento(p.forma_pagamento);
      return { meio: m.meio, valor: dinheiro(p.valor), ...(m.descricao ? { descricao: m.descricao } : {}) };
    });

    const docConsumidor = digitos(venda.cpf_nota) || digitos(venda.clientes?.cpf);
    let consumidor: Record<string, string> | undefined;
    if (docConsumidor.length === 11) consumidor = { cpf: docConsumidor, ...(venda.clientes?.nome ? { nome: String(venda.clientes.nome).trim().slice(0, 60) } : {}) };
    else if (docConsumidor.length === 14) consumidor = { cnpj: docConsumidor, ...(venda.clientes?.nome ? { nome: String(venda.clientes.nome).trim().slice(0, 60) } : {}) };
    if (!consumidor && Number(totalTxt) >= 10000) {
      const mensagem = "A partir de R$ 10.000,00 informe o CPF ou CNPJ do consumidor.";
      await reverter(admin, documentoFiscalId, empresaId, mensagem);
      return responder({ error: mensagem }, 422);
    }

    const empresa = await empresaNoConector(admin, empresaId, config);
    if (empresa.erro) {
      await reverter(admin, documentoFiscalId, empresaId, empresa.erro);
      return responder({ error: empresa.erro }, 422);
    }
    if (ambiente !== "simulacao" && empresa.certificado?.situacao !== "VALIDO") {
      const mensagem = "Envie o certificado digital A1 da empresa ao conector fiscal antes de emitir na Receita.";
      await reverter(admin, documentoFiscalId, empresaId, mensagem);
      return responder({ error: mensagem }, 422);
    }

    const serie = Number(config.nfce_serie || 1);
    const serieOk = Number.isFinite(serie) && serie >= 1 ? serie : 1;
    const falhaSerie = await alinharSerie(admin, empresaId, empresa.id!, serieOk, ambiente === "producao" ? "1" : "2");
    if (falhaSerie) {
      await reverter(admin, documentoFiscalId, empresaId, falhaSerie);
      return responder({ error: falhaSerie }, 422);
    }
    referencia = `erp-${empresaId.slice(0, 8)}-${documentoFiscalId}`;
    const tentativa = Number(travado.retorno_provedor?.tentativa_conector || 0) + 1;
    const idem = `${documentoFiscalId}-${tentativa}`.slice(0, 100);
    const nota = {
      empresa_id: empresa.id,
      referencia,
      serie: serieOk,
      itens: itensNota,
      pagamentos,
      troco: "0.00",
      valor_total: totalTxt,
      ...(consumidor ? { consumidor } : {}),
    };

    await admin.from("documentos_fiscais").update({
      retorno_provedor: { motor: "conector", referencia, tentativa_conector: tentativa, idempotency_key: idem },
      atualizado_em: new Date().toISOString(),
    }).eq("id", documentoFiscalId).eq("empresa_id", empresaId);

    let emissao;
    try {
      enviado = true;
      emissao = await conectorJson("/v1/nfce", { method: "POST", body: JSON.stringify(nota), extras: { "Idempotency-Key": idem } });
    } catch {
      const recuperado = await documentoPorReferencia(referencia).catch(() => null);
      if (recuperado?.id && UUID.test(String(recuperado.id))) {
        return gravarDocumentoConector(admin, documentoFiscalId, empresaId, recuperado, responder);
      }
      return responder({
        status: "situacao_desconhecida",
        mensagem: "O conector fiscal não respondeu. Não emita outra nota: consulte a situação desta NFC-e.",
      });
    }

    if (emissao.status === 422) {
      const detalhes = Array.isArray(emissao.corpo?.erros) ? emissao.corpo.erros.map((e: any) => e.mensagem).filter(Boolean).join(" ") : "";
      const mensagem = [emissao.corpo?.mensagem || "O conector recusou os dados da NFC-e.", detalhes].filter(Boolean).join(" ");
      await reverter(admin, documentoFiscalId, empresaId, mensagem);
      return responder({ error: mensagem }, 422);
    }
    if (emissao.status === 409 && emissao.corpo?.documento_id) {
      const consulta = await conectorJson(`/v1/documentos/${emissao.corpo.documento_id}`);
      if (consulta.status === 200) emissao = consulta;
    }
    if (emissao.status >= 500 || (emissao.status !== 200 && emissao.status !== 202 && emissao.status !== 409)) {
      const recuperado = await documentoPorReferencia(referencia).catch(() => null);
      if (recuperado?.id && UUID.test(String(recuperado.id))) {
        return gravarDocumentoConector(admin, documentoFiscalId, empresaId, recuperado, responder);
      }
      return responder({
        status: "situacao_desconhecida",
        mensagem: emissao.corpo?.mensagem || "O conector não concluiu a emissão. Consulte a situação antes de qualquer nova tentativa.",
      });
    }

    let doc = emissao.corpo;
    if (!doc?.id || !UUID.test(String(doc.id))) {
      doc = await documentoPorReferencia(referencia);
    }
    if (!doc?.id || !UUID.test(String(doc.id))) {
      return responder({ status: "situacao_desconhecida", mensagem: "O conector não devolveu o documento. Consulte a situação desta NFC-e." });
    }
    return gravarDocumentoConector(admin, documentoFiscalId, empresaId, doc, responder);
  } catch (erro) {
    const detalhe = erro instanceof Error ? erro.message : "falha sem detalhe";
    console.error("emissao_conector_falhou", detalhe);
    if (enviado) {
      const recuperado = referencia ? await documentoPorReferencia(referencia).catch(() => null) : null;
      if (recuperado?.id && UUID.test(String(recuperado.id))) {
        return gravarDocumentoConector(admin, documentoFiscalId, empresaId, recuperado, responder);
      }
      return responder({
        status: "situacao_desconhecida",
        mensagem: "A emissão pode ter chegado ao conector. Não emita outra nota: consulte a situação desta NFC-e.",
      });
    }
    const mensagem = `Falha na emissão pelo conector: ${detalhe}`.slice(0, 300);
    await reverter(admin, documentoFiscalId, empresaId, mensagem);
    return responder({ error: mensagem }, 500);
  }
}
