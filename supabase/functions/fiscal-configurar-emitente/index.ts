// =====================================================================
// Florest ERP — Edge Function "fiscal-configurar-emitente"
// Projeto: Supabase ERP DISTGESTOR. Configurar: Verify JWT = LIGADO.
// Precisa do arquivo "dadosjah.ts" (idêntico) na mesma pasta.
//
// Etapa 1 (cria o "usuário" da empresa na Dados Jah) executa uma vez só, e não é repetida depois
// (guardada por config.dadosjah_usuario_criado). Etapa 2 (registra/atualiza o emitente) RODA A
// CADA CHAMADA, mesmo que o emitente já esteja registrado — ver nota "Etapa 10 (correção)" mais
// abaixo: os dados de configuracoes_fiscais podem mudar depois do primeiro registro (ex.: IE
// corrigida), e a Dados Jah precisa receber o POST /emit atualizado para a NFC-e não ser
// rejeitada por dado desatualizado (ex.: "IE do emitente não cadastrada").
//   Etapa 1 — cria o "usuário" dessa empresa na Dados Jah (só na primeira vez):
//     1. login da Florest em POST /auth/system/login (credenciais de
//        Sistema, nos Secrets DADOSJAH_SYSTEM_EMAIL/DADOSJAH_SYSTEM_PASSWORD);
//     2. POST /user, autenticado com o token de Sistema;
//        2a. se a Dados Jah responder 409 (usuário já existe — normalmente
//            porque uma execução anterior criou o usuário lá, mas falhou
//            ANTES de gravarmos a credencial aqui), entra a RECUPERAÇÃO:
//            GET /user/list (paginado, por idExternal/CNPJ/e-mail
//            determinístico) para achar o idUser certo, sem nunca escolher
//            "o primeiro da lista"; se achar com segurança, PATCH /user
//            redefine a senha desse usuário existente. Ver
//            recuperarUsuarioExistente() abaixo. Nenhum usuário é alterado
//            se a correspondência não for inequívoca.
//     3. a senha (gerada agora, ou redefinida na recuperação do 409) só é
//        gravada no Supabase Vault DEPOIS da Dados Jah confirmar sucesso;
//        public.fiscal_credenciais recebe o e-mail e o id do segredo.
//   Etapa 2 — registra/reenvia o emitente (SEMPRE que a função é chamada):
//     4. POST /auth/user/login com o e-mail/senha da empresa (senha lida
//        do Vault), token e validade ficam em cache em fiscal_credenciais;
//     5. POST /emit, autenticado com o token da empresa, com os dados ATUAIS
//        de configuracoes_fiscais — a Dados Jah sobrescreve o emitente
//        anterior (confirmado na documentação oficial: dados enviados na
//        requisição têm prioridade, e configurar um novo emitente
//        sobrescreve o anterior).
//
// Nunca usa o token de Sistema para operações da empresa, nem o token da
// empresa para operações administrativas (criar outro usuário).
//
// GET /user/list exige corpo JSON, e o Example Request oficial da Dados Jah
// confirma isso — mas o fetch() do Deno recusa corpo em requisição GET
// ("Request with GET/HEAD method cannot have body": é uma regra do objeto
// Request da spec Fetch, não do HTTP em si). Por isso, SOMENTE essa chamada
// usa npm:undici@6 (request() de baixo nível, não o fetch dele), que não
// passa por essa validação e reproduz fielmente o Example Request oficial.
// Todas as demais chamadas desta função continuam em fetch().
//
// empresa_id é SEMPRE obtido a partir do JWT do usuário autenticado (via
// perfis, lido com o cliente de RLS) — nunca de algo enviado no corpo.
// O corpo desta requisição não é usado (o frontend chama com "{}").
//
// CORS: chamada direto do navegador (JWT do usuário). Usa o mesmo secret
// DISTGESTOR_ALLOWED_ORIGINS (ou FLOREST_ALLOWED_ORIGINS) já configurado
// para as outras funções do projeto — ver dadosjah.ts. Sem a origem na
// lista, o navegador bloqueia a resposta por CORS.
// =====================================================================

import {
  DADOSJAH_BASE_URL,
  criarClienteAdmin,
  criarClienteUsuario,
  criarSegredoVault,
  obterSegredoVault,
  jsonResponse,
  somenteDigitos,
  logFiscal,
  decideCors,
  origensPermitidasEnv,
  limparSegredo,
  sanitizarCorpoDiagnostico,
  gerarSenhaForte,
} from "./dadosjah.ts";
import { motorNfceEhConector, registrarEmitenteConector } from "./conector-emitente.ts";

// Usado EXCLUSIVAMENTE para GET /user/list (ver comentário no topo do arquivo).
// request() é a API de baixo nível do undici: não constrói um objeto Request
// da spec Fetch, então não tem a restrição de "GET/HEAD não pode ter body".
import { request as undiciRequest } from "npm:undici@6";

const CAMPOS_OBRIGATORIOS = ["razao_social", "cnpj", "cep", "endereco", "numero", "bairro", "municipio", "uf", "codigo_ibge"];

// Limites da paginação de GET /user/list na recuperação do 409 (ver
// recuperarUsuarioExistente). PAGE_SIZE é só o tamanho de página que nós
// pedimos; MAX_PAGINAS é uma trava de segurança nossa (não documentada pela
// Dados Jah) para nunca entrar em loop indefinido caso a API devolva um
// totalPages inconsistente.
const DADOSJAH_LISTAGEM_PAGE_SIZE = 100;
const DADOSJAH_LISTAGEM_MAX_PAGINAS = 50;

// ---------------------------------------------------------------------
// Recuperação do 409 em POST /user: localiza, com segurança, o usuário que
// JÁ existe na Dados Jah para esta empresa (idExternal = empresaId), usando
// a rota oficial de listagem confirmada pelo suporte (Patrick). Nunca escolhe
// o primeiro resultado: só devolve ok=true havendo exatamente UMA
// correspondência inequívoca por idExternal, e — quando a listagem também
// trouxer e-mail/CNPJ — eles precisam bater com os nossos valores
// determinísticos. Não altera nenhum usuário; só lê.
// ---------------------------------------------------------------------
type ResultadoRecuperacaoUsuario =
  | { ok: true; idUser: string; usuario: Record<string, unknown> }
  | { ok: false; motivo: string };

async function recuperarUsuarioExistente(
  tokenSistema: string,
  empresaId: string,
  emailEsperado: string,
  cnpjEsperado: string,
): Promise<ResultadoRecuperacaoUsuario> {
  const encontrados: Record<string, unknown>[] = [];
  const urlListagem = `${DADOSJAH_BASE_URL}/user/list`;
  let page = 1;
  let totalPages = 1;

  for (; page <= totalPages && page <= DADOSJAH_LISTAGEM_MAX_PAGINAS; page++) {
    let statusCode: number;
    let corpo: Record<string, unknown> | null;
    try {
      const resp = await undiciRequest(urlListagem, {
        method: "GET",
        headers: {
          "content-type": "application/json",
          accept: "application/json",
          authorization: `Bearer ${tokenSistema}`,
        },
        body: JSON.stringify({ pageSize: DADOSJAH_LISTAGEM_PAGE_SIZE, page }),
      });
      statusCode = resp.statusCode;
      corpo = (await resp.body.json().catch(() => null)) as Record<string, unknown> | null;
    } catch {
      return { ok: false, motivo: "falha_requisicao_listagem" };
    }

    if (statusCode < 200 || statusCode >= 300 || !corpo) {
      return { ok: false, motivo: `listagem_http_${statusCode}` };
    }

    const dados = corpo.data as Record<string, unknown> | undefined;
    const usuarios = dados?.user;
    if (!Array.isArray(usuarios)) {
      return { ok: false, motivo: "listagem_formato_inesperado" };
    }

    for (const u of usuarios) {
      if (u && typeof u === "object" && (u as Record<string, unknown>).idExternal === empresaId) {
        encontrados.push(u as Record<string, unknown>);
      }
    }

    const currentPage = Number(dados?.currentPage ?? page);
    const totalPagesResp = Number(dados?.totalPages ?? page);
    totalPages = Number.isFinite(totalPagesResp) && totalPagesResp >= 1 ? totalPagesResp : page;
    if (currentPage !== page) {
      // Resposta não corresponde à página pedida: mais seguro parar aqui
      // do que arriscar reprocessar ou pular página.
      break;
    }
  }

  if (encontrados.length === 0) {
    return { ok: false, motivo: "nenhum_usuario_com_idExternal_correspondente" };
  }
  if (encontrados.length > 1) {
    // Não deveria acontecer (idExternal = nosso empresa_id, único), mas se
    // acontecer não escolhemos nenhum: é mais seguro parar do que adivinhar.
    return { ok: false, motivo: "mais_de_um_usuario_com_mesmo_idExternal" };
  }

  const usuario = encontrados[0];
  const idUser = typeof usuario.idUser === "string" ? usuario.idUser.trim() : "";
  if (!idUser) {
    return { ok: false, motivo: "usuario_encontrado_sem_idUser" };
  }

  // Confirmação extra (defesa em profundidade): quando a listagem também
  // devolve e-mail/CNPJ, eles precisam bater com os nossos valores
  // determinísticos. Se vier preenchido e DIVERGIR do esperado, é mais
  // seguro interromper do que confiar só no idExternal.
  const emailListagem = typeof usuario.email === "string" ? usuario.email.trim().toLowerCase() : "";
  if (emailListagem && emailListagem !== emailEsperado.toLowerCase()) {
    return { ok: false, motivo: "email_divergente" };
  }
  const cnpjListagem = somenteDigitos(usuario.cnpj);
  if (cnpjListagem && cnpjEsperado && cnpjListagem !== cnpjEsperado) {
    return { ok: false, motivo: "cnpj_divergente" };
  }

  return { ok: true, idUser, usuario };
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
    if (!authHeader) return responder({ error: "Não autenticado." }, 401);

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
      return responder({ error: "Não foi possível ler as Configurações Fiscais. Tente novamente." }, 500);
    }
    if (!config) {
      return responder(
        { error: "Preencha e salve as Configurações Fiscais da empresa antes de continuar." },
        422
      );
    }

    const faltando = CAMPOS_OBRIGATORIOS.filter((c) => !config[c]);
    if (faltando.length > 0) {
      return responder(
        { error: `Preencha os seguintes campos em Configurações Fiscais antes de continuar: ${faltando.join(", ")}.` },
        422
      );
    }

    // ---------------------------------------------------------
    // Controle de acesso: usa a política de UPDATE real de configuracoes_fiscais
    // (rbac_configuracoes_fiscais_update, que exige o módulo "configuracoes"),
    // em vez de reimplementar uma checagem própria. Um "toque" inofensivo no
    // registro só passa se o RLS deixar; se o usuário não tiver o módulo, o
    // UPDATE não afeta nenhuma linha (sem erro) e barramos aqui, antes de
    // qualquer chamada à Dados Jah.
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
      return responder({ error: "Você não tem permissão para configurar a integração fiscal." }, 403);
    }

    const admin = criarClienteAdmin();

    if (motorNfceEhConector()) {
      return registrarEmitenteConector({ admin, empresaId, config, responder });
    }

    // Preenchido pelo diagnóstico GET /emit ao final da Etapa 2 (ver abaixo),
    // só para compor a resposta final quando a consulta de conferência der
    // certo. Continua null se a Etapa 2 não rodar por algum motivo, ou se o
    // GET /emit falhar/vier em formato inesperado.
    let diagnosticoEmitente: {
      CNPJCPF?: unknown;
      IE?: unknown;
      CRT?: unknown;
      xNome?: unknown;
      xFant?: unknown;
    } | null = null;

    // ---------------------------------------------------------
    // Etapa 1: criar o usuário dessa empresa na Dados Jah (se ainda não existe)
    // ---------------------------------------------------------
    if (!config.dadosjah_usuario_criado) {
      const emailDadosJah = `fiscal+${empresaId}@distgestor.florestsistemas.com.br`;
      // A Dados Jah exige maiúscula + minúscula + número + caractere especial
      // (confirmado pelo 400 "A Senha deve conter..."); crypto.randomUUID()
      // sozinho não atende. gerarSenhaForte() já garante os 4 tipos.
      const senhaGerada = gerarSenhaForte();

      // Os Secrets são normalizados (limparSegredo) antes de ir para o corpo da
      // requisição: o Supabase guarda o valor de um Secret exatamente como foi
      // colado no Dashboard, então um espaço ou "Enter" a mais no fim (comum ao
      // copiar de um gerenciador de senhas) muda a credencial enviada sem
      // aparecer em nenhum log — e o Postman, testado à mão, não tem esse problema.
      const sistemaEmail = limparSegredo(Deno.env.get("DADOSJAH_SYSTEM_EMAIL"));
      const sistemaSenha = limparSegredo(Deno.env.get("DADOSJAH_SYSTEM_PASSWORD"));
      if (!sistemaEmail || !sistemaSenha) {
        return responder(
          { error: "Credenciais de Sistema da Dados Jah não configuradas (Secrets DADOSJAH_SYSTEM_EMAIL / DADOSJAH_SYSTEM_PASSWORD)." },
          500
        );
      }

      // Requisição equivalente à que funcionou no Postman: POST + JSON +
      // Content-Type/Accept + { email, password }. URL montada a partir de
      // DADOSJAH_BASE_URL ("https://api-dfe.dadosjah.com.br/v1"), logada abaixo
      // em caso de falha para conferir que não há barra faltando/duplicada.
      const urlLoginSistema = `${DADOSJAH_BASE_URL}/auth/system/login`;
      const loginSistemaResp = await fetch(urlLoginSistema, {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ email: sistemaEmail, password: sistemaSenha }),
      });

      if (!loginSistemaResp.ok) {
        // Diagnóstico temporário: status HTTP + corpo devolvido pela Dados Jah
        // + URL usada. Nunca loga e-mail, senha, accessToken ou qualquer segredo
        // (sanitizarCorpoDiagnostico remove essas strings do corpo antes de logar).
        const corpoErroBruto = await loginSistemaResp.text().catch(() => "");
        logFiscal("falha_login_sistema", {
          url: urlLoginSistema,
          status: loginSistemaResp.status,
          corpo: sanitizarCorpoDiagnostico(corpoErroBruto, [sistemaEmail, sistemaSenha]),
        });
        return responder({ error: "Não foi possível autenticar como Sistema na Dados Jah." }, 502);
      }

      const loginSistemaJson = await loginSistemaResp.json().catch(() => null);
      const tokenSistema = loginSistemaJson?.data?.accessToken;
      if (!tokenSistema) {
        logFiscal("resposta_inesperada_login_sistema", { empresaId, url: urlLoginSistema });
        return responder({ error: "Resposta inesperada da Dados Jah ao autenticar o Sistema." }, 502);
      }

      const cnpjDigitos = somenteDigitos(config.cnpj);
      const urlCriarUsuario = `${DADOSJAH_BASE_URL}/user`;
      const criarUsuarioResp = await fetch(urlCriarUsuario, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          Authorization: `Bearer ${tokenSistema}`,
        },
        body: JSON.stringify({
          name: config.razao_social,
          cnpj: cnpjDigitos,
          email: emailDadosJah,
          idExternal: empresaId,
          password: senhaGerada,
          nfceCSC: config.nfce_csc ?? undefined,
          nfceIdCSC: config.nfce_id_csc ?? undefined,
          nfceVersaoQRCode: config.nfce_versao_qrcode ?? undefined,
          notification: true,
          timezone: "-03:00",
          vTotTribCalculate: true,
        }),
      });

      // senhaParaSalvar só é definida quando a Dados Jah CONFIRMOU (POST 2xx,
      // ou PATCH 2xx na recuperação abaixo) que essa senha vale para o
      // usuário desta empresa. Só depois disso o Vault/fiscal_credenciais são
      // gravados — nunca antes.
      let senhaParaSalvar: string;

      if (criarUsuarioResp.ok) {
        // Fluxo normal: usuário criado agora.
        senhaParaSalvar = senhaGerada;
      } else if (criarUsuarioResp.status === 409) {
        // -----------------------------------------------------------
        // Recuperação do 409: a Dados Jah diz que idExternal/e-mail/CNPJ já
        // existem — normalmente porque uma execução anterior criou o
        // usuário lá, mas falhou antes de gravarmos a credencial aqui.
        // NÃO criamos outro usuário: localizamos o existente (com segurança)
        // e redefinimos a senha dele via PATCH /user.
        // -----------------------------------------------------------
        const recuperacao = await recuperarUsuarioExistente(tokenSistema, empresaId, emailDadosJah, cnpjDigitos);
        if (!recuperacao.ok) {
          logFiscal("recuperacao_409_sem_correspondencia_segura", { empresaId, motivo: recuperacao.motivo });
          return responder(
            {
              error:
                "A empresa já está cadastrada na Dados Jah, mas não foi possível localizar o cadastro com segurança. Contate o suporte.",
            },
            502
          );
        }

        const novaSenha = gerarSenhaForte();
        const urlPatchUsuario = `${DADOSJAH_BASE_URL}/user`;
        const patchUsuarioResp = await fetch(urlPatchUsuario, {
          method: "PATCH",
          headers: {
            "Content-Type": "application/json",
            Accept: "application/json",
            Authorization: `Bearer ${tokenSistema}`,
          },
          // Formato oficial confirmado pelo suporte (array com 1 objeto).
          // Só nome/e-mail/NFC-e são reenviados, e EXATAMENTE como a própria
          // Dados Jah devolveu na listagem — a intenção aqui é só trocar a
          // senha, nunca modificar os demais dados do usuário. Nenhum campo
          // fora do Example Request oficial (ex.: cnpj, idExternal) é enviado.
          body: JSON.stringify([
            {
              idUser: recuperacao.idUser,
              name: recuperacao.usuario.name,
              email: recuperacao.usuario.email,
              password: novaSenha,
              nfceCSC: recuperacao.usuario.nfceCSC,
              nfceIdCSC: recuperacao.usuario.nfceIdCSC,
              nfceVersaoQRCode: recuperacao.usuario.nfceVersaoQRCode,
            },
          ]),
        });

        if (!patchUsuarioResp.ok) {
          // Mesmo diagnóstico seguro de sempre: status + corpo (nunca a nova
          // senha). Como o PATCH falhou, NADA é gravado no Vault nem em
          // fiscal_credenciais, e dadosjah_usuario_criado continua false —
          // a próxima tentativa recomeça do 409 normalmente.
          const corpoErroPatch = await patchUsuarioResp.text().catch(() => "");
          logFiscal("falha_redefinir_senha_usuario_existente", {
            empresaId,
            url: urlPatchUsuario,
            status: patchUsuarioResp.status,
            corpo: sanitizarCorpoDiagnostico(corpoErroPatch, [novaSenha]),
          });
          return responder(
            { error: "A empresa já está cadastrada na Dados Jah, mas não foi possível redefinir o acesso. Tente novamente." },
            502
          );
        }

        senhaParaSalvar = novaSenha;
      } else {
        // Mesmo diagnóstico seguro do login de Sistema: status + corpo devolvido
        // pela Dados Jah (nunca a senha gerada), para descobrir a causa do 400/…
        const corpoErroUsuario = await criarUsuarioResp.text().catch(() => "");
        logFiscal("falha_criar_usuario", {
          empresaId,
          url: urlCriarUsuario,
          status: criarUsuarioResp.status,
          corpo: sanitizarCorpoDiagnostico(corpoErroUsuario, [senhaGerada]),
        });
        return responder(
          { error: "Não foi possível cadastrar a empresa na Dados Jah. Verifique os dados de Configurações Fiscais." },
          502
        );
      }

      // Comum aos dois caminhos acima (criação nova OU recuperação do 409):
      // só chega aqui depois da Dados Jah confirmar que senhaParaSalvar é
      // válida para este usuário. Senha só no Vault — nunca em texto puro em
      // nenhuma tabela nossa.
      const resultadoVault = await criarSegredoVault(admin, `dadosjah_${empresaId}`, senhaParaSalvar);
      if (!resultadoVault.ok) {
        logFiscal("falha_gravar_vault", { empresaId, codigo: resultadoVault.codigo, mensagem: resultadoVault.mensagem });
        return responder({ error: "Erro interno ao proteger as credenciais. Tente novamente." }, 500);
      }
      const secretId = resultadoVault.secretId;

      const { error: credError } = await admin.from("fiscal_credenciais").upsert(
        {
          empresa_id: empresaId,
          dadosjah_email: emailDadosJah,
          dadosjah_password_secret_id: secretId,
          dadosjah_token: null,
          dadosjah_token_expires_at: null,
        },
        { onConflict: "empresa_id" }
      );
      if (credError) {
        logFiscal("falha_salvar_credenciais", { empresaId, codigo: credError.code });
        return responder({ error: "Erro interno ao salvar as credenciais." }, 500);
      }

      // IMPORTANTE: usa o cliente admin (service_role), não supabaseUser. O
      // trigger private.proteger_config_fiscal() (Migration 001) força
      // dadosjah_usuario_criado de volta ao valor antigo sempre que quem
      // grava é o papel "authenticated" — com supabaseUser este UPDATE
      // "funcionaria" (sem erro) mas NÃO gravaria o true, e a próxima
      // chamada tentaria criar o usuário de novo na Dados Jah.
      const { error: flagError1 } = await admin
        .from("configuracoes_fiscais")
        .update({ dadosjah_usuario_criado: true })
        .eq("empresa_id", empresaId);
      if (flagError1) {
        logFiscal("falha_marcar_usuario_criado", { empresaId, codigo: flagError1.code });
        return responder({ error: "Empresa cadastrada na Dados Jah, mas houve erro ao salvar o status. Tente novamente." }, 500);
      }
    }

    // ---------------------------------------------------------
    // Etapa 2: registrar/reenviar o emitente (POST /emit), com o token da
    // empresa. Roda SEMPRE, mesmo com config.emitente_registrado já true —
    // ver nota no topo do arquivo ("Etapa 10 (correção)"): os dados de
    // configuracoes_fiscais podem ter sido corrigidos depois do primeiro
    // registro (ex.: IE), e a Dados Jah só recebe a correção se reenviarmos
    // o POST /emit.
    // ---------------------------------------------------------
    {
      const { data: cred, error: credReadError } = await admin
        .from("fiscal_credenciais")
        .select("dadosjah_email, dadosjah_password_secret_id")
        .eq("empresa_id", empresaId)
        .maybeSingle();

      if (credReadError || !cred?.dadosjah_email || !cred?.dadosjah_password_secret_id) {
        logFiscal("credenciais_ausentes_ao_registrar_emitente", { empresaId });
        return responder({ error: "Usuário desta empresa ainda não foi criado na Dados Jah." }, 500);
      }

      const senha = await obterSegredoVault(admin, cred.dadosjah_password_secret_id);
      if (!senha) {
        logFiscal("falha_ler_vault", { empresaId });
        return responder({ error: "Não foi possível recuperar as credenciais da empresa." }, 500);
      }

      const loginUsuarioResp = await fetch(`${DADOSJAH_BASE_URL}/auth/user/login`, {
        method: "POST",
        headers: { "Content-Type": "application/json", Accept: "application/json" },
        body: JSON.stringify({ email: cred.dadosjah_email, password: senha }),
      });

      if (!loginUsuarioResp.ok) {
        logFiscal("falha_login_usuario", { empresaId, status: loginUsuarioResp.status });
        return responder({ error: "Não foi possível autenticar a empresa na Dados Jah." }, 502);
      }

      const loginUsuarioJson = await loginUsuarioResp.json().catch(() => null);
      const tokenUsuario = loginUsuarioJson?.data?.accessToken;
      const expiresAt = loginUsuarioJson?.data?.expiresAt ?? null;
      if (!tokenUsuario) {
        logFiscal("resposta_inesperada_login_usuario", { empresaId });
        return responder({ error: "Resposta inesperada da Dados Jah ao autenticar a empresa." }, 502);
      }

      await admin
        .from("fiscal_credenciais")
        .update({ dadosjah_token: tokenUsuario, dadosjah_token_expires_at: expiresAt })
        .eq("empresa_id", empresaId);

      const emitResp = await fetch(`${DADOSJAH_BASE_URL}/emit`, {
        method: "POST",
        headers: {
          "Content-Type": "application/json",
          Accept: "application/json",
          Authorization: `Bearer ${tokenUsuario}`,
        },
        body: JSON.stringify({
          emit: {
            CNPJCPF: somenteDigitos(config.cnpj),
            xNome: config.razao_social,
            xFant: config.nome_fantasia || config.razao_social,
            enderEmit: {
              xLgr: config.endereco,
              nro: config.numero,
              xBairro: config.bairro,
              cMun: config.codigo_ibge,
              xMun: config.municipio,
              UF: config.uf,
              CEP: somenteDigitos(config.cep),
              cPais: "1058",
              xPais: "BRASIL",
              fone: somenteDigitos(config.telefone),
            },
            IE: config.inscricao_estadual ?? undefined,
            CRT: config.crt ?? undefined,
            IM: config.inscricao_municipal ?? undefined,
          },
        }),
      });

      if (!emitResp.ok) {
        // Diagnóstico seguro (mesmo padrão das demais falhas acima): status
        // HTTP + corpo devolvido pela Dados Jah, nunca token/senha/segredos.
        const corpoErroEmit = await emitResp.text().catch(() => "");
        logFiscal("falha_registrar_emitente", {
          empresaId,
          status: emitResp.status,
          corpo: sanitizarCorpoDiagnostico(corpoErroEmit, [tokenUsuario]),
        });
        return responder({ error: "Não foi possível registrar o emitente na Dados Jah. Confira os dados fiscais da empresa." }, 502);
      }

      // Mesmo motivo do flagError1 acima: emitente_registrado também é
      // campo protegido pelo trigger para o papel "authenticated" — precisa
      // ser o admin (service_role) quem grava.
      const { error: flagError2 } = await admin
        .from("configuracoes_fiscais")
        .update({ emitente_registrado: true })
        .eq("empresa_id", empresaId);
      if (flagError2) {
        logFiscal("falha_marcar_emitente_registrado", { empresaId, codigo: flagError2.code });
        return responder({ error: "Emitente registrado na Dados Jah, mas houve erro ao salvar o status. Tente novamente." }, 500);
      }

      // ---------------------------------------------------------
      // Diagnóstico temporário: confirma junto à própria Dados Jah quais
      // dados do emitente estão configurados agora, via GET /emit — mesmo
      // tokenUsuario do login acima, sem body (GET). Isso NÃO desfaz o
      // POST /emit já confirmado acima: uma falha aqui é só a consulta de
      // conferência falhando, o registro em si continua valendo e
      // emitente_registrado continua true.
      // ---------------------------------------------------------
      const getEmitResp = await fetch(`${DADOSJAH_BASE_URL}/emit`, {
        method: "GET",
        headers: {
          Accept: "application/json",
          "Content-Type": "application/json",
          Authorization: `Bearer ${tokenUsuario}`,
        },
      });

      if (!getEmitResp.ok) {
        const corpoErroGetEmit = await getEmitResp.text().catch(() => "");
        logFiscal("falha_consultar_emitente_dadosjah", {
          empresaId,
          status: getEmitResp.status,
          corpo: sanitizarCorpoDiagnostico(corpoErroGetEmit, [tokenUsuario]),
        });
        return responder({
          status: "ok",
          mensagem:
            "Empresa configurada com sucesso na Dados Jah, mas a consulta de conferência do emitente (GET /emit) falhou. O registro feito pelo POST /emit não foi desfeito.",
        });
      }

      const getEmitJson = await getEmitResp.json().catch(() => null);
      // Formato oficial esperado: os dados do emitente vêm em data.emit.
      // Mantém um fallback defensivo para data (sem o aninhamento "emit")
      // caso a Dados Jah devolva o corpo de outra forma nesta rota.
      const emitConsultado =
        (getEmitJson?.data?.emit as Record<string, unknown> | undefined) ??
        (getEmitJson?.data as Record<string, unknown> | undefined) ??
        null;

      if (emitConsultado) {
        diagnosticoEmitente = {
          CNPJCPF: emitConsultado.CNPJCPF,
          IE: emitConsultado.IE,
          CRT: emitConsultado.CRT,
          xNome: emitConsultado.xNome,
          xFant: emitConsultado.xFant,
        };
        // Só os 5 campos objetivos pedidos — nunca accessToken/senha/segredos.
        logFiscal("diagnostico_emitente_dadosjah", { empresaId, ...diagnosticoEmitente });
      } else {
        logFiscal("diagnostico_emitente_dadosjah_formato_inesperado", { empresaId });
      }
    }

    return responder(
      diagnosticoEmitente
        ? {
            status: "ok",
            mensagem: "Empresa configurada com sucesso na Dados Jah.",
            diagnostico_emitente: diagnosticoEmitente,
          }
        : { status: "ok", mensagem: "Empresa configurada com sucesso na Dados Jah." }
    );
  } catch (err) {
    logFiscal("excecao", { erro: err instanceof Error ? err.name : "desconhecido" });
    return responder({ error: "Erro interno ao configurar a integração fiscal." }, 500);
  }
});

