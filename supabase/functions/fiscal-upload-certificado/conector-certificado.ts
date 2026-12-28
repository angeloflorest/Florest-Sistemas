// Envio do certificado A1 ao Conector Fiscal. O arquivo e a senha não são gravados no ERP.
import { digitos, empresaParaConector } from "./conector-mapa.mjs";

type Admin = { from: (t: string) => any };
type Responder = (body: unknown, status?: number) => Response;

export function motorNfceEhConector() {
  return (Deno.env.get("FISCAL_MOTOR_NFCE") ?? "").trim().toLowerCase() === "conector";
}

function ambienteConector() {
  return {
    url: (Deno.env.get("CONECTOR_FISCAL_URL") ?? "").replace(/\/+$/, ""),
    chave: Deno.env.get("CONECTOR_FISCAL_CHAVE") ?? "",
  };
}

async function conectorJson(caminho: string, init: RequestInit = {}) {
  const { url, chave } = ambienteConector();
  const r = await fetch(url + caminho, {
    ...init,
    headers: {
      authorization: `Bearer ${chave}`,
      ...(init.body ? { "content-type": "application/json" } : {}),
    },
    signal: AbortSignal.timeout(55000),
  });
  const corpo = await r.json().catch(() => ({ mensagem: "O conector respondeu em formato inesperado." }));
  return { status: r.status, corpo };
}

export async function enviarCertificadoConector(opts: {
  admin: Admin;
  empresaId: string;
  config: Record<string, unknown>;
  arquivo: string;
  senha: string;
  responder: Responder;
}) {
  const { url, chave } = ambienteConector();
  if (!url || !chave) return opts.responder({ error: "Conector fiscal não configurado neste ambiente." }, 503);

  const capacidades = await conectorJson("/v1/capacidades");
  if (capacidades.status !== 200) return opts.responder({ error: "O conector fiscal recusou a chave de acesso." }, 502);
  const ambiente = String(capacidades.corpo?.ambiente ?? "");
  if (ambiente === "simulacao") {
    return opts.responder({ error: "O conector está em simulação e não recebe certificado real. Para falar com a Receita, use homologação." }, 422);
  }
  if (ambiente === "producao") {
    return opts.responder({ error: "O conector está em produção. Neste ambiente de teste o certificado com valor fiscal permanece bloqueado." }, 422);
  }

  const montada = empresaParaConector(opts.config);
  if (montada.faltas) {
    return opts.responder({ error: `Complete o cadastro fiscal da empresa antes de enviar o certificado: ${montada.faltas.join(", ")}.` }, 422);
  }

  const lista = await conectorJson("/v1/empresas");
  if (lista.status !== 200 || !Array.isArray(lista.corpo)) {
    return opts.responder({ error: "Não foi possível consultar a empresa no conector fiscal." }, 502);
  }
  let empresa = lista.corpo.find((e: { cnpj?: string }) => digitos(e.cnpj) === montada.empresa!.cnpj);
  if (!empresa?.id) {
    const criada = await conectorJson("/v1/empresas", { method: "POST", body: JSON.stringify(montada.empresa) });
    if (criada.status >= 400 || !criada.corpo?.id) {
      return opts.responder({ error: criada.corpo?.mensagem || "Registre a empresa no conector antes de enviar o certificado." }, 422);
    }
    empresa = criada.corpo;
  }

  const enviado = await conectorJson(`/v1/empresas/${empresa.id}/certificado`, {
    method: "PUT",
    body: JSON.stringify({ arquivo: opts.arquivo, senha: opts.senha }),
  });
  if (enviado.status >= 400) {
    return opts.responder({ error: enviado.corpo?.mensagem || "Não foi possível validar o certificado no conector fiscal." }, 422);
  }

  const validade = typeof enviado.corpo?.certificado?.validade === "string"
    ? enviado.corpo.certificado.validade.slice(0, 10)
    : null;
  const { data: salvo, error } = await opts.admin.from("configuracoes_fiscais").update({
    certificado_razao_social: enviado.corpo?.certificado?.titular ?? opts.config.razao_social ?? null,
    certificado_cnpj: montada.empresa!.cnpj,
    certificado_validade: validade,
    certificado_certificadora: null,
    certificado_numero_serie: null,
    certificado_status: "ativo",
    emitente_registrado: true,
    atualizado_em: new Date().toISOString(),
  }).eq("empresa_id", opts.empresaId)
    .select("certificado_status, certificado_razao_social, certificado_cnpj, certificado_validade, certificado_certificadora, certificado_numero_serie")
    .maybeSingle();
  if (error || salvo?.certificado_status !== "ativo") {
    return opts.responder({ error: "O certificado foi aceito pelo conector, mas o ERP não confirmou o salvamento. Tente novamente." }, 500);
  }

  return opts.responder({
    status: "ok",
    motor: "conector",
    certificado: {
      razaoSocial: salvo.certificado_razao_social,
      cnpj: salvo.certificado_cnpj,
      validade: salvo.certificado_validade,
      certificadora: salvo.certificado_certificadora,
      numeroSerie: salvo.certificado_numero_serie,
    },
  });
}
