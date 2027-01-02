// =====================================================================
// Florest ERP — Edge Function "fiscal-definir-ambiente"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// NÃO precisa do arquivo "dadosjah.ts": é autocontida (não chama a Dados Jah).
//
// POR QUE ESTA FUNÇÃO EXISTE
//   configuracoes_fiscais.nfce_ambiente é PROTEGIDO no banco: o trigger private.proteger_config_fiscal
//   (Migration 001) restaura o valor antigo em todo UPDATE vindo do navegador (role "authenticated")
//   e força 'homologacao' em todo INSERT vindo do navegador. É proposital — só uma Edge Function
//   (service_role) pode mudar o ambiente fiscal de uma empresa. Esta é essa Edge Function; nenhuma
//   Migration é necessária (o trigger continua exatamente como está e continua protegendo o campo
//   contra o navegador).
//
// O QUE FAZ (e SÓ isto)
//   - acao "verificar": somente leitura. Devolve o ambiente atual, as pendências para a PRODUÇÃO e a
//     numeração atual da série da NFC-e (para o aviso de confirmação do frontend).
//   - acao "definir": grava nfce_ambiente ('homologacao' | 'producao') da empresa do usuário.
//       * empresa_id vem SEMPRE do perfil do usuário autenticado (RLS) — nunca do corpo.
//       * Permissão: o mesmo "toque" de UPDATE por RLS usado em fiscal-configurar-emitente
//         (rbac_configuracoes_fiscais_update exige o módulo "configuracoes").
//       * PRODUÇÃO exige (1) todas as validações fiscais abaixo e (2) confirmacao = "PRODUCAO".
//       * Só a linha da empresa do usuário é alterada (filtro por empresa_id + ambiente anterior).
//       * NÃO mexe em CSC, idCSC, versão do QR Code, série, numeração (contadores_fiscais), certificado,
//         nem na Dados Jah, nem em nenhuma outra empresa.
//
// A mesma lista de validações (validarProducao) existe em fiscal-emitir-documento — a emissão em
// produção é conferida de novo a cada nota. Mantenha as duas cópias idênticas.
// =====================================================================

import { createClient } from "npm:@supabase/supabase-js@2";

type Ambiente = "homologacao" | "producao";

// ---------------------------------------------------------------------
// utilidades (cópia mínima das de dadosjah.ts)
// ---------------------------------------------------------------------
const somenteDigitos = (v: unknown): string => (typeof v === "string" ? v.replace(/\D+/g, "") : "");
const logFiscal = (evento: string, campos: Record<string, unknown> = {}) =>
  console.error(JSON.stringify({ evento, ...campos }));

function jsonResponse(body: unknown, status = 200, extra: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { "content-type": "application/json; charset=utf-8", "cache-control": "no-store", ...extra },
  });
}

function origensPermitidasEnv(): string[] {
  return (Deno.env.get("DISTGESTOR_ALLOWED_ORIGINS") ?? Deno.env.get("FLOREST_ALLOWED_ORIGINS") ?? "")
    .split(",").map((s) => s.trim()).filter((s) => s.length > 0);
}

type CorsDecision = { tipo: "sem_origem" } | { tipo: "permitida"; headers: Record<string, string> } | { tipo: "negada" };
function decideCors(req: Request, permitidas: string[]): CorsDecision {
  const origin = req.headers.get("origin");
  if (origin === null) return { tipo: "sem_origem" };
  if (!permitidas.includes(origin)) return { tipo: "negada" };
  return {
    tipo: "permitida",
    headers: {
      "access-control-allow-origin": origin,
      "access-control-allow-methods": "POST, OPTIONS",
      "access-control-allow-headers": "authorization, apikey, content-type, x-client-info",
      "access-control-max-age": "600",
      "vary": "Origin",
    },
  };
}

function criarClienteAdmin() {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY).");
  return createClient(url, key, { auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false } });
}

function criarClienteUsuario(authHeader: string) {
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !anon) throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_ANON_KEY).");
  return createClient(url, anon, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: authHeader } },
  });
}

// ---------------------------------------------------------------------
// VALIDAÇÃO FISCAL PARA PRODUÇÃO (idêntica à de fiscal-emitir-documento)
// Devolve a lista de pendências em português; lista vazia = pode usar produção.
// ---------------------------------------------------------------------
function hojeSaoPaulo(agora = new Date()): string {
  return new Intl.DateTimeFormat("en-CA", { timeZone: "America/Sao_Paulo", year: "numeric", month: "2-digit", day: "2-digit" }).format(agora);
}

// deno-lint-ignore no-explicit-any
function validarProducao(config: Record<string, any>, respTecOk: boolean, hoje: string, a1Conector?: { validade?: string; cnpj?: string } | null): string[] {
  const p: string[] = [];
  const falta = (nome: string, ok: boolean) => { if (!ok) p.push(nome); };

  const dados: string[] = [];
  const preenchido = (v: unknown) => typeof v === "string" ? v.trim() !== "" : v !== null && v !== undefined;
  if (!preenchido(config.razao_social)) dados.push("razão social");
  if (somenteDigitos(config.cnpj).length !== 14) dados.push("CNPJ (14 dígitos)");
  if (!preenchido(config.inscricao_estadual)) dados.push("inscrição estadual");
  if (!["1", "2", "3"].includes(String(config.crt ?? ""))) dados.push("regime tributário (CRT)");
  if (somenteDigitos(config.cep).length !== 8) dados.push("CEP");
  for (const [campo, rotulo] of [["endereco", "endereço"], ["numero", "número"], ["bairro", "bairro"], ["municipio", "município"]] as const) {
    if (!preenchido(config[campo])) dados.push(rotulo);
  }
  if (!/^[A-Za-z]{2}$/.test(String(config.uf ?? "").trim())) dados.push("UF");
  if (somenteDigitos(config.codigo_ibge).length !== 7) dados.push("código IBGE do município (7 dígitos)");
  if (dados.length > 0) p.push(`Dados da empresa incompletos ou inválidos: ${dados.join(", ")}.`);

  const serie = String(config.nfce_serie ?? "").trim();
  falta("Informe a série da NFC-e.", /^\d+$/.test(serie) && Number(serie) > 0);

  const csc = String(config.nfce_csc ?? "").trim();
  const idCsc = String(config.nfce_id_csc ?? "").trim();
  falta("Informe o CSC de PRODUÇÃO (o CSC de homologação não vale em produção).", csc !== "");
  falta("Informe o idCSC de PRODUÇÃO.", /^\d+$/.test(idCsc));

  if (config.nfce_motor === "conector_supabase") {
    falta("Envie o certificado A1 desta empresa no conector.", !!(a1Conector?.validade));
    if (a1Conector?.validade) {
      const validade = String(a1Conector.validade).slice(0, 10);
      if (!/^\d{4}-\d{2}-\d{2}$/.test(validade)) p.push("Não foi possível confirmar a validade do A1 do conector. Reenvie o certificado.");
      else if (validade < hoje) p.push(`O certificado digital do conector está vencido (validade ${validade.split("-").reverse().join("/")}). Instale um certificado válido.`);
      const cnpjCert = somenteDigitos(a1Conector.cnpj);
      const cnpjEmp = somenteDigitos(config.cnpj);
      if (cnpjCert.length >= 8 && cnpjEmp.length >= 8 && cnpjCert.slice(0, 8) !== cnpjEmp.slice(0, 8)) {
        p.push("O A1 do conector pertence a outro CNPJ (a raiz do CNPJ do certificado é diferente da empresa).");
      }
    }
  } else {
    const certAtivo = config.certificado_status === "ativo";
    falta("Instale o certificado digital A1 da empresa.", certAtivo);
    if (certAtivo) {
      const validade = typeof config.certificado_validade === "string" ? config.certificado_validade.slice(0, 10) : "";
      if (!/^\d{4}-\d{2}-\d{2}$/.test(validade)) p.push("Não foi possível confirmar a validade do certificado digital. Reenvie o certificado.");
      else if (validade < hoje) p.push(`O certificado digital está vencido (validade ${validade.split("-").reverse().join("/")}). Instale um certificado válido.`);
      const cnpjCert = somenteDigitos(config.certificado_cnpj);
      const cnpjEmp = somenteDigitos(config.cnpj);
      if (cnpjCert.length >= 8 && cnpjEmp.length >= 8 && cnpjCert.slice(0, 8) !== cnpjEmp.slice(0, 8)) {
        p.push("O certificado digital pertence a outro CNPJ (a raiz do CNPJ do certificado é diferente da empresa).");
      }
    }
  }

  if (config.nfce_motor !== "conector_supabase") {
    falta("A empresa ainda não foi criada na Dados Jah (use \"Registrar empresa na Dados Jah\").", config.dadosjah_usuario_criado === true);
    falta("O emitente ainda não foi registrado na Dados Jah (use \"Registrar empresa na Dados Jah\").", config.emitente_registrado === true);
  }
  falta("Os dados do responsável técnico não estão configurados no servidor (RESPTEC_*). Contate o suporte.", respTecOk);
  return p;
}

const respTecConfigurado = (): boolean =>
  ["RESPTEC_CNPJ", "RESPTEC_CONTATO", "RESPTEC_EMAIL", "RESPTEC_FONE"].every((k) => !!Deno.env.get(k));

const normalizarConfirmacao = (v: unknown): string =>
  typeof v === "string" ? v.normalize("NFD").replace(/[̀-ͯ]/g, "").trim().toUpperCase() : "";

Deno.serve(async (req: Request) => {
  const cors = decideCors(req, origensPermitidasEnv());
  if (cors.tipo === "negada") return jsonResponse({ error: "Origem não permitida." }, 403);
  const corsHeaders = cors.tipo === "permitida" ? cors.headers : {};
  const responder = (body: unknown, status = 200) => jsonResponse(body, status, corsHeaders);

  if (req.method === "OPTIONS") return new Response(null, { status: 204, headers: corsHeaders });
  if (req.method !== "POST") return responder({ error: "Método não permitido." }, 405);

  try {
    const authHeader = req.headers.get("Authorization");
    if (!authHeader) return responder({ error: "Não autenticado." }, 401);

    const supabaseUser = criarClienteUsuario(authHeader);
    const { data: userData, error: userError } = await supabaseUser.auth.getUser();
    if (userError || !userData?.user) return responder({ error: "Sessão inválida." }, 401);

    // empresa_id: sempre do perfil do usuário autenticado (RLS), nunca do corpo.
    const { data: perfil, error: perfilError } = await supabaseUser.from("perfis").select("empresa_id").single();
    if (perfilError || !perfil?.empresa_id) return responder({ error: "Usuário sem empresa vinculada." }, 403);
    const empresaId = perfil.empresa_id as string;

    // deno-lint-ignore no-explicit-any
    const corpo: any = await req.json().catch(() => null);
    const acao = corpo?.acao === "definir" ? "definir" : corpo?.acao === "verificar" ? "verificar" : null;
    if (!acao) return responder({ error: "Ação inválida." }, 400);

    const { data: config, error: configError } = await supabaseUser
      .from("configuracoes_fiscais").select("*").eq("empresa_id", empresaId).maybeSingle();
    if (configError) {
      logFiscal("ambiente_erro_ler_config", { empresaId, codigo: configError.code });
      return responder({ error: "Não foi possível ler as Configurações Fiscais. Tente novamente." }, 500);
    }
    if (!config) return responder({ error: "Preencha e salve as Configurações Fiscais da empresa antes de alterar o ambiente." }, 422);

    // Permissão: UPDATE real por RLS (módulo "configuracoes"). Sem permissão, nenhuma linha volta.
    const gate = await supabaseUser
      .from("configuracoes_fiscais")
      .update({ atualizado_em: new Date().toISOString() })
      .eq("empresa_id", empresaId)
      .select("empresa_id")
      .maybeSingle();
    if (gate.error) {
      logFiscal("ambiente_erro_checar_permissao", { empresaId, codigo: gate.error.code });
      return responder({ error: "Não foi possível verificar a permissão. Tente novamente." }, 500);
    }
    if (!gate.data) return responder({ error: "Você não tem permissão para alterar a configuração fiscal." }, 403);

    const ambienteAtual: Ambiente = config.nfce_ambiente === "producao" ? "producao" : "homologacao";
    const admin = criarClienteAdmin();
    let a1Conector: { validade?: string; cnpj?: string } | null = null;
    if (config.nfce_motor === "conector_supabase") {
      const cert = await admin.rpc("nfce_direta_certificado", { p_empresa: empresaId });
      if (!cert.error && cert.data) a1Conector = { validade: cert.data.validade, cnpj: cert.data.cnpj };
    }
    const pendencias = validarProducao(config, respTecConfigurado(), hojeSaoPaulo(), a1Conector);

    // numeração atual da série (só leitura, para o aviso de confirmação)
    const serie = String(config.nfce_serie ?? "").trim();
    let ultimoNumero: number | null = null;
    if (serie) {
      const { data: cont } = await admin.from("contadores_fiscais").select("ultimo_numero")
        .eq("empresa_id", empresaId).eq("tipo_documento", "nfce").eq("serie", serie).maybeSingle();
      ultimoNumero = cont?.ultimo_numero !== undefined && cont?.ultimo_numero !== null ? Number(cont.ultimo_numero) : 0;
    }

    if (acao === "verificar") {
      return responder({
        ambiente_atual: ambienteAtual,
        pendencias_producao: pendencias,
        serie: serie || null,
        ultimo_numero: ultimoNumero,
      });
    }

    // ---------------- acao "definir"
    const novo = corpo?.ambiente;
    if (novo !== "homologacao" && novo !== "producao") return responder({ error: "Ambiente inválido." }, 400);

    if (novo === ambienteAtual) {
      return responder({ ok: true, ambiente: ambienteAtual, alterado: false, serie: serie || null, ultimo_numero: ultimoNumero });
    }

    if (novo === "producao") {
      if (pendencias.length > 0) {
        return responder({ error: "Não é possível ativar a PRODUÇÃO: há pendências fiscais.", codigo: "pendencias", pendencias }, 422);
      }
      if (normalizarConfirmacao(corpo?.confirmacao) !== "PRODUCAO") {
        return responder({ error: "Confirmação obrigatória para ativar a PRODUÇÃO.", codigo: "confirmacao_obrigatoria" }, 422);
      }
    }

    // Grava com service_role (o trigger só deixa mudar nfce_ambiente fora do navegador). Filtros:
    // a empresa do usuário E o ambiente anterior (não sobrescreve uma mudança concorrente).
    const { data: gravado, error: updError } = await admin
      .from("configuracoes_fiscais")
      .update({ nfce_ambiente: novo, atualizado_em: new Date().toISOString() })
      .eq("empresa_id", empresaId)
      .eq("nfce_ambiente", ambienteAtual)
      .select("nfce_ambiente")
      .maybeSingle();
    if (updError) {
      logFiscal("ambiente_erro_gravar", { empresaId, codigo: updError.code });
      return responder({ error: "Não foi possível alterar o ambiente. Tente novamente." }, 500);
    }
    if (!gravado || gravado.nfce_ambiente !== novo) {
      return responder({ error: "O ambiente não foi alterado (a configuração mudou durante a operação). Recarregue a tela e tente de novo." }, 409);
    }

    logFiscal("ambiente_fiscal_alterado", { empresaId, usuario: userData.user.id, de: ambienteAtual, para: novo });
    return responder({ ok: true, ambiente: novo, alterado: true, serie: serie || null, ultimo_numero: ultimoNumero });
  } catch (e) {
    logFiscal("ambiente_excecao", { erro: e instanceof Error ? e.name : "desconhecido" });
    return responder({ error: "Erro interno ao alterar o ambiente fiscal." }, 500);
  }
});

