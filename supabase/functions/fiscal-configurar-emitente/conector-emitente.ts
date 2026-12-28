// Cadastro do emitente no Conector Fiscal. Não cria usuário na Dados Jah.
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

export async function registrarEmitenteConector(opts: {
  admin: Admin;
  empresaId: string;
  config: Record<string, unknown>;
  responder: Responder;
}) {
  const { url, chave } = ambienteConector();
  if (!url || !chave) return opts.responder({ error: "Conector fiscal não configurado neste ambiente." }, 503);

  const montada = empresaParaConector(opts.config);
  if (montada.faltas) {
    return opts.responder({ error: `Complete o cadastro fiscal da empresa antes de continuar: ${montada.faltas.join(", ")}.` }, 422);
  }

  const capacidades = await conectorJson("/v1/capacidades");
  if (capacidades.status !== 200) return opts.responder({ error: "O conector fiscal recusou a chave de acesso." }, 502);
  if (String(capacidades.corpo?.ambiente ?? "") === "producao") {
    return opts.responder({ error: "O conector está em produção. Neste ambiente de teste o cadastro com valor fiscal permanece bloqueado." }, 422);
  }

  const lista = await conectorJson("/v1/empresas");
  if (lista.status !== 200 || !Array.isArray(lista.corpo)) {
    return opts.responder({ error: "Não foi possível consultar a empresa no conector fiscal." }, 502);
  }
  const achada = lista.corpo.find((e: { cnpj?: string }) => digitos(e.cnpj) === montada.empresa!.cnpj);
  const gravada = achada?.id
    ? await conectorJson(`/v1/empresas/${achada.id}`, { method: "PUT", body: JSON.stringify(montada.empresa) })
    : await conectorJson("/v1/empresas", { method: "POST", body: JSON.stringify(montada.empresa) });
  if (gravada.status >= 400 || !gravada.corpo?.id) {
    return opts.responder({ error: gravada.corpo?.mensagem || "Não foi possível registrar a empresa no conector fiscal." }, 422);
  }

  const { data: salvo, error } = await opts.admin.from("configuracoes_fiscais")
    .update({ emitente_registrado: true, atualizado_em: new Date().toISOString() })
    .eq("empresa_id", opts.empresaId)
    .select("emitente_registrado")
    .maybeSingle();
  if (error || !salvo?.emitente_registrado) {
    return opts.responder({ error: "A empresa foi registrada no conector, mas o ERP não confirmou o cadastro. Tente novamente." }, 500);
  }

  return opts.responder({
    status: "ok",
    motor: "conector",
    mensagem: "Empresa registrada no conector fiscal. Envie o certificado A1 para emitir na Receita.",
    certificado: gravada.corpo.certificado ?? null,
  });
}
