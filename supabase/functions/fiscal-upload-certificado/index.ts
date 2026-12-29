// =====================================================================
// Florest ERP — Edge Function "fiscal-upload-certificado"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// Precisa do arquivo "dadosjah.ts" (idêntico) na mesma pasta.
//
// Recebe do frontend { file_base64, password, extension }, autentica a
// empresa na Dados Jah e envia para POST /certificate:
//   { file: file_base64, password: password, extension: ".pfx" }
// (a extensão é normalizada aqui — o frontend manda "pfx"/"p12" sem ponto).
//
// Confirmado pelo suporte oficial da Dados Jah: depois que o certificado é
// validado, ELE FICA GUARDADO NOS SERVIDORES DA DADOS JAH. Por isso esta
// função NUNCA grava o Base64 do certificado nem a senha dele em nenhuma
// tabela do Florest ERP — nem antes, nem depois da chamada. Só os metadados
// seguros da resposta (razão social, CNPJ, validade, certificadora, número
// de série) são gravados em configuracoes_fiscais.
//
// empresa_id vem sempre do perfil do usuário autenticado (via RLS) — nunca
// do corpo da requisição.
//
// CORS: chamada direto do navegador (JWT do usuário). Usa o mesmo secret
// DISTGESTOR_ALLOWED_ORIGINS (ou FLOREST_ALLOWED_ORIGINS) já configurado
// para as outras funções do projeto — ver dadosjah.ts. Sem a origem na
// lista, o navegador bloqueia a resposta por CORS.
//
// CORREÇÃO (Etapa 8 — diagnóstico do bug "certificado validado com sucesso,
// mas certificado_status continua nao_configurado"): o UPDATE final em
// configuracoes_fiscais respondia "sucesso" ao frontend só checando
// updateError (erro do Postgres). Isso nunca detecta um UPDATE que roda sem
// erro mas não persiste o valor esperado — seja porque 0 linhas foram
// afetadas, seja por qualquer outro motivo silencioso. A partir de agora, o
// UPDATE pede de volta a própria linha alterada (.select().maybeSingle()) e
// só responde "ok" depois de confirmar que certificado_status realmente
// ficou "ativo". Nenhuma outra parte da função foi alterada.
// =====================================================================

import {
  DADOSJAH_BASE_URL,
  criarClienteAdmin,
  criarClienteUsuario,
  obterSegredoVault,
  jsonResponse,
  normalizarExtensaoCertificado,
  logFiscal,
  decideCors,
  origensPermitidasEnv,
} from "./dadosjah.ts";
import { enviarCertificadoConector, motorNfceEhConector } from "./conector-certificado.ts";
import { encaminharConector } from "../_shared/nfce-direta/encaminhar.ts";

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;

// Obtém (ou renova) o token da empresa na Dados Jah, usando public.fiscal_credenciais
// (e-mail + referência da senha no Vault) — nunca as tabelas dadosjah_credenciais/
// dadosjah_obter_credenciais do PetGestor, que não existem neste banco.
async function obterTokenUsuario(admin: ClienteAdmin, empresaId: string): Promise<string | null> {
  const { data: cred, error } = await admin
    .from("fiscal_credenciais")
    .select("dadosjah_email, dadosjah_password_secret_id, dadosjah_token, dadosjah_token_expires_at")
    .eq("empresa_id", empresaId)
    .maybeSingle();

  if (error || !cred?.dadosjah_email || !cred?.dadosjah_password_secret_id) return null;

  const margemSegundos = 60;
  const aindaValido =
    cred.dadosjah_token &&
    cred.dadosjah_token_expires_at &&
    new Date(cred.dadosjah_token_expires_at).getTime() - margemSegundos * 1000 > Date.now();

  if (aindaValido) return cred.dadosjah_token as string;

  const senha = await obterSegredoVault(admin, cred.dadosjah_password_secret_id as string);
  if (!senha) return null;

  const resp = await fetch(`${DADOSJAH_BASE_URL}/auth/user/login`, {
    method: "POST",
    headers: { "Content-Type": "application/json", Accept: "application/json" },
    body: JSON.stringify({ email: cred.dadosjah_email, password: senha }),
  });

  if (!resp.ok) return null;

  const json = await resp.json().catch(() => null);
  const token = json?.data?.accessToken;
  const expiresAt = json?.data?.expiresAt ?? null;
  if (!token) return null;

  await admin
    .from("fiscal_credenciais")
    .update({ dadosjah_token: token, dadosjah_token_expires_at: expiresAt })
    .eq("empresa_id", empresaId);

  return token as string;
}

Deno.serve(async (req: Request) => {
  // CORS: esta função é chamada direto do navegador (JWT do usuário).
  const cors = decideCors(req, origensPermitidasEnv());
  if (cors.tipo === "negada") {
    return jsonResponse({ error: "Origem não permitida." }, 403);
  }
  const corsHeaders = cors.tipo === "permitida" ? cors.headers : {};
  const responder = (body: unknown, status = 200) => jsonResponse(body, status, corsHeaders);

  if (req.method === "OPTIONS") {
    return new Response(null, { status: 204, headers: corsHeaders });
  }

  try {
    if (req.method !== "POST") {
      return responder({ error: "Método não permitido." }, 405);
    }

    const authHeader = req.headers.get("Authorization");
    if (!authHeader) {
      return responder({ error: "Não autenticado." }, 401);
    }

    const supabaseUser = criarClienteUsuario(authHeader);
    const { data: userData, error: userError } = await supabaseUser.auth.getUser();
    if (userError || !userData?.user) {
      return responder({ error: "Sessão inválida." }, 401);
    }

    // ---------------------------------------------------------
    // empresa_id: sempre do perfil do usuário autenticado (RLS), nunca do corpo.
    // ---------------------------------------------------------
    const { data: perfil, error: perfilError } = await supabaseUser
      .from("perfis")
      .select("empresa_id")
      .single();
    if (perfilError || !perfil?.empresa_id) {
      return responder({ error: "Usuário sem empresa vinculada." }, 403);
    }
    const empresaId = perfil.empresa_id as string;

    const { data: config, error: configError } = await supabaseUser
      .from("configuracoes_fiscais")
      .select("*")
      .eq("empresa_id", empresaId)
      .maybeSingle();
    if (configError) {
      logFiscal("erro_ler_config", { empresaId, codigo: configError.code });
      return responder({ error: "Não foi possível verificar a configuração fiscal. Tente novamente." }, 500);
    }
    if (!config) {
      return responder({ error: "Preencha e salve as Configurações Fiscais da empresa antes de enviar o certificado." }, 422);
    }
    if (config.nfce_motor !== "conector_supabase" && !motorNfceEhConector() && !config.dadosjah_usuario_criado) {
      return responder(
        { error: "Cadastre a empresa na Dados Jah antes de enviar o certificado." },
        422
      );
    }

    // Corpo recebido só nesta requisição — nunca logado, nunca persistido.
    const body = await req.json().catch(() => null);

    const fileBase64: string | undefined = typeof body?.file_base64 === "string" ? body.file_base64 : undefined;
    const senhaCertificado: string | undefined = typeof body?.password === "string" ? body.password : undefined;
    const extensaoBruta: string | undefined = typeof body?.extension === "string" ? body.extension : undefined;

    if (!fileBase64 || !senhaCertificado || !extensaoBruta) {
      return responder(
        { error: "Arquivo, senha e extensão do certificado são obrigatórios." },
        400
      );
    }

    // A Dados Jah espera ".pfx"/".p12" (com ponto); o frontend manda sem ponto.
    const extensao = normalizarExtensaoCertificado(extensaoBruta);
    if (!extensao) {
      return responder(
        { error: "Extensão do certificado inválida. Envie um arquivo .pfx ou .p12." },
        400
      );
    }

    // ---------------------------------------------------------
    // Controle de acesso: mesmo princípio do fiscal-configurar-emitente —
    // reaproveita a política de UPDATE real de configuracoes_fiscais (exige
    // o módulo "configuracoes") em vez de reimplementar uma checagem própria.
    // ---------------------------------------------------------
    const gate = await supabaseUser
      .from("configuracoes_fiscais")
      .update({ atualizado_em: new Date().toISOString() })
      .eq("empresa_id", empresaId)
      .select("empresa_id")
      .maybeSingle();
    if (gate.error) {
      logFiscal("erro_checar_permissao", { empresaId, codigo: gate.error.code });
      return responder({ error: "Não foi possível verificar a permissão. Tente novamente." }, 500);
    }
    if (!gate.data) {
      return responder({ error: "Você não tem permissão para enviar o certificado digital." }, 403);
    }

    const admin = criarClienteAdmin();
    if(config.nfce_motor==="conector_supabase")return encaminharConector(req,"certificado",{arquivo:fileBase64,senha:senhaCertificado});
    if (!config.nfce_motor && motorNfceEhConector()) {
      return enviarCertificadoConector({
        admin, empresaId, config, arquivo: fileBase64, senha: senhaCertificado, responder,
      });
    }
    const tokenUsuario = await obterTokenUsuario(admin, empresaId);

    if (!tokenUsuario) {
      return responder(
        { error: "Não foi possível autenticar a empresa na Dados Jah." },
        502
      );
    }

    const respCertificado = await fetch(`${DADOSJAH_BASE_URL}/certificate`, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Accept: "application/json",
        Authorization: `Bearer ${tokenUsuario}`,
      },
      body: JSON.stringify({
        file: fileBase64,
        password: senhaCertificado,
        extension: extensao,
      }),
    });

    // A partir daqui, o arquivo e a senha do certificado já saíram desta
    // função (não são gravados em nenhum lugar, nem em log). A Dados Jah
    // confirma que passa a guardar o certificado do lado dela.

    if (!respCertificado.ok) {
      logFiscal("falha_enviar_certificado", { empresaId, status: respCertificado.status });
      return responder(
        { error: "Não foi possível validar o certificado. Confira o arquivo e a senha." },
        502
      );
    }

    const respostaJson = await respCertificado.json().catch(() => null);
    const dados = respostaJson?.data ?? {};

    // IMPORTANTE: usa o cliente admin (service_role), não supabaseUser.
    // Todos estes campos (certificado_*) são protegidos pelo trigger
    // private.proteger_config_fiscal() (Migration 001): ele força os valores
    // de volta ao antigo sempre que quem grava é o papel "authenticated".
    // Com supabaseUser este UPDATE "funcionaria" (sem erro), mas
    // certificado_status nunca viraria "ativo" de verdade — o certificado
    // seria validado na Dados Jah e mesmo assim o Florest ERP continuaria
    // achando que não há certificado configurado.
    //
    // CORREÇÃO (Etapa 8): .select().maybeSingle() na mesma chamada, para
    // confirmar com o próprio banco que o valor foi mesmo persistido — não
    // basta a ausência de updateError (isso não detecta 0 linhas afetadas
    // nem qualquer outra causa silenciosa de a gravação não "pegar").
    const { data: certificadoSalvo, error: updateError } = await admin
      .from("configuracoes_fiscais")
      .update({
        certificado_numero_serie: dados.numeroSerie ?? null,
        certificado_razao_social: dados.razaoSocial ?? null,
        certificado_cnpj: dados.cnpj ?? null,
        certificado_validade: dados.validade ?? null,
        certificado_certificadora: dados.certificadora ?? null,
        certificado_status: "ativo",
      })
      .eq("empresa_id", empresaId)
      .select("certificado_status, certificado_razao_social, certificado_cnpj, certificado_validade, certificado_certificadora, certificado_numero_serie")
      .maybeSingle();

    if (updateError) {
      logFiscal("falha_salvar_metadados_certificado", { empresaId, codigo: updateError.code });
      return responder(
        { error: "Certificado validado, mas houve erro ao salvar o status. Tente novamente." },
        500
      );
    }

    // NUNCA responder "sucesso" sem confirmar, com o próprio retorno do UPDATE,
    // que a gravação realmente aconteceu. Sem isto, um UPDATE que roda sem erro
    // mas não persiste o valor esperado (0 linhas afetadas, ou qualquer outra
    // causa silenciosa) seria reportado ao frontend como sucesso — foi
    // exatamente isso que aconteceu na TRIANGULO CAMPING E PESCA LTDA.
    if (!certificadoSalvo || certificadoSalvo.certificado_status !== "ativo") {
      logFiscal("certificado_nao_persistido", {
        empresaId,
        linhaRetornada: !!certificadoSalvo,
        statusRetornado: certificadoSalvo?.certificado_status ?? null,
      });
      return responder(
        {
          error:
            "O certificado foi validado na Dados Jah, mas não foi possível confirmar o salvamento no Florest ERP. Tente novamente ou contate o suporte.",
        },
        500
      );
    }

    return responder({
      status: "ok",
      certificado: {
        razaoSocial: certificadoSalvo.certificado_razao_social,
        cnpj: certificadoSalvo.certificado_cnpj,
        validade: certificadoSalvo.certificado_validade,
        certificadora: certificadoSalvo.certificado_certificadora,
        numeroSerie: certificadoSalvo.certificado_numero_serie,
      },
    });
  } catch (err) {
    logFiscal("excecao", { erro: err instanceof Error ? err.name : "desconhecido" });
    return responder(
      { error: "Erro interno ao enviar o certificado." },
      500
    );
  }
});
