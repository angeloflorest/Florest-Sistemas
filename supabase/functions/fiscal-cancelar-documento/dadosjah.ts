// =====================================================================
// Florest ERP (DistGestor) — helper "dadosjah.ts" da Edge Function fiscal-emitir-documento
//
// IMPORTANTE (deploy): o Supabase não compartilha arquivos entre pastas de Edge Functions
// diferentes — este arquivo precisa existir, IDÊNTICO, dentro desta pasta (junto do index.ts).
// Ele é uma pasta própria, separada do dadosjah.ts usado por fiscal-configurar-emitente e
// fiscal-upload-certificado (que NÃO foi alterado por esta entrega).
//
// PROVENIÊNCIA (para revisão sua antes do deploy):
//   - As seções 1 e 2 abaixo (clientes Supabase, Vault, utilidades de CORS/log/formatação) são
//     CÓPIA das mesmas funções já corretas e implantadas em
//     florest_erp_senha/dadosjah.ts (usado por fiscal-configurar-emitente e
//     fiscal-upload-certificado) — nada foi inventado nelas, só trazidas as que esta função
//     realmente usa (sem gerarSenhaForte/limparSegredo/normalizarExtensaoCertificado/
//     criarSegredoVault, que só fazem sentido nas outras duas funções).
//   - A seção 3 (CODIGO_UF, agoraISOComOffsetBrasilia, codigoFormaPagamento,
//     formatarValorMonetario, interpretarRetornoFiscal) é CÓDIGO NOVO, escrito para esta
//     entrega. A referência do PetGestor (fiscal_emitir_documento_dashboard/index.ts) IMPORTA
//     estas mesmas funções de um "./dadosjah.ts" que documentamos na Etapa 7 como INEXISTENTE em
//     todo o workspace — só o index.ts que depende dele foi encontrado. Não havia, portanto,
//     nenhuma implementação real para copiar; cada uma é comentada abaixo com a fonte usada
//     (tabela padrão SEFAZ para UF, regras conhecidas de tPag, e a única evidência real que
//     tínhamos: os nomes de campo que o index.ts do PetGestor lê da resposta da Dados Jah).
//     REVISE estas quatro/cinco antes do primeiro teste real — em especial codigoFormaPagamento
//     (não sabemos os valores exatos que o PDV grava em vendas.forma_pagamento) e
//     interpretarRetornoFiscal (a lógica de "o que conta como autorizada" é nossa reconstrução
//     conservadora, não algo confirmado com a Dados Jah).
//   - exigeGrupoCard/montarGrupoCard (correção da Rejeição 391, regra YA04-10 do leiaute 4.00):
//     ver nota de proveniência na própria função, logo abaixo de codigoFormaPagamento.
// =====================================================================
import { createClient } from "npm:@supabase/supabase-js@2";

export const DADOSJAH_BASE_URL = "https://api-dfe.dadosjah.com.br/v1";

// ---------------------------------------------------------------------
// 1. Clientes Supabase (cópia de florest_erp_senha/dadosjah.ts)
// ---------------------------------------------------------------------

// Cliente com a service_role: só para o que REALMENTE precisa ignorar RLS (ler
// fiscal_credenciais/documentos_fiscais/vendas/itens_venda/produtos com filtro explícito de
// empresa_id, e gravar o resultado da emissão). Nunca usar este cliente para decidir permissão.
export function criarClienteAdmin() {
  const url = Deno.env.get("SUPABASE_URL");
  const key = Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
  if (!url || !key) {
    throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY).");
  }
  return createClient(url, key, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
  });
}

// Cliente com a chave anônima + o JWT do usuário logado: usado SOMENTE para autenticar o usuário,
// obter empresa_id via perfis, e confirmar (via RLS real) que o documento fiscal pedido pertence
// à empresa dele e que ele tem o módulo fiscal/pdv — nunca para decidir isso "na mão".
export function criarClienteUsuario(authHeader: string) {
  const url = Deno.env.get("SUPABASE_URL");
  const anon = Deno.env.get("SUPABASE_ANON_KEY");
  if (!url || !anon) {
    throw new Error("Configuração do Supabase ausente (SUPABASE_URL / SUPABASE_ANON_KEY).");
  }
  return createClient(url, anon, {
    auth: { persistSession: false, autoRefreshToken: false, detectSessionInUrl: false },
    global: { headers: { Authorization: authHeader } },
  });
}

type ClienteAdmin = ReturnType<typeof criarClienteAdmin>;

// Lê de volta, em texto puro, a senha da empresa na Dados Jah guardada no Vault — pelo id
// referenciado em fiscal_credenciais.dadosjah_password_secret_id. Mesma função
// public.dadosjah_vault_obter_segredo (Migration 007), só EXECUTE para service_role.
export async function obterSegredoVault(admin: ClienteAdmin, secretId: string): Promise<string | null> {
  const { data, error } = await admin.rpc("dadosjah_vault_obter_segredo", { p_secret_id: secretId });
  if (error || !data) return null;
  return data as string;
}

// ---------------------------------------------------------------------
// 2. Utilidades (cópia de florest_erp_senha/dadosjah.ts)
// ---------------------------------------------------------------------

export function jsonResponse(body: unknown, status = 200, extraHeaders: Record<string, string> = {}): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      ...extraHeaders,
    },
  });
}

export type CorsDecision =
  | { tipo: "sem_origem" }
  | { tipo: "permitida"; headers: Record<string, string> }
  | { tipo: "negada" };

// Mesma convenção das demais funções fiscais: DISTGESTOR_ALLOWED_ORIGINS, com fallback para
// FLOREST_ALLOWED_ORIGINS (já configurada para florest-notificar/florest-admin-usuarios).
export function origensPermitidasEnv(): string[] {
  return (Deno.env.get("DISTGESTOR_ALLOWED_ORIGINS") ?? Deno.env.get("FLOREST_ALLOWED_ORIGINS") ?? "")
    .split(",")
    .map((s) => s.trim())
    .filter((s) => s.length > 0);
}

export function decideCors(req: Request, permitidas: string[]): CorsDecision {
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

// Diagnóstico seguro do corpo de erro devolvido pela Dados Jah: qualquer segredo passado em
// `segredos` é removido do texto antes de logar (nunca token, senha, payload completo).
export function sanitizarCorpoDiagnostico(texto: string, segredos: Array<string | undefined>): string {
  let limpo = texto;
  for (const s of segredos) {
    if (s && s.length > 0) limpo = limpo.split(s).join("[removido]");
  }
  return limpo.length > 500 ? limpo.slice(0, 500) + "…" : limpo;
}

export function somenteDigitos(v: unknown): string {
  return typeof v === "string" ? v.replace(/\D+/g, "") : "";
}

// Log seguro: nunca token, senha, XML/PDF ou o corpo completo da resposta da Dados Jah.
export function logFiscal(evento: string, campos: Record<string, unknown> = {}) {
  console.error(JSON.stringify({ evento, ...campos }));
}

// ---------------------------------------------------------------------
// 3. Código NOVO desta entrega — ver nota de proveniência no topo do arquivo.
// ---------------------------------------------------------------------

// Tabela padrão do IBGE/SEFAZ de código de UF (campo cUF do NFe/NFC-e, layout 4.00). Dado
// técnico público e fixo (não muda por empresa/ambiente) — não depende de nenhuma fonte do
// workspace, é a tabela oficial usada em qualquer integração fiscal brasileira.
export const CODIGO_UF: Record<string, string> = {
  RO: "11", AC: "12", AM: "13", RR: "14", PA: "15", AP: "16", TO: "17",
  MA: "21", PI: "22", CE: "23", RN: "24", PB: "25", PE: "26", AL: "27", SE: "28", BA: "29",
  MG: "31", ES: "32", RJ: "33", SP: "35",
  PR: "41", SC: "42", RS: "43",
  MS: "50", MT: "51", GO: "52", DF: "53",
};

// dhEmi (e demais campos de data/hora) do NFe/NFC-e exige ISO 8601 COM offset (não "Z") — layout
// 4.00, campo TDateTimeUTC. O Brasil não usa mais horário de verão desde 2019, então o horário de
// Brasília é sempre UTC-03:00; não há necessidade de calcular DST.
export function agoraISOComOffsetBrasilia(): string {
  const agora = new Date();
  const local = new Date(agora.getTime() - 3 * 60 * 60 * 1000);
  const pad = (n: number) => String(n).padStart(2, "0");
  return (
    `${local.getUTCFullYear()}-${pad(local.getUTCMonth() + 1)}-${pad(local.getUTCDate())}` +
    `T${pad(local.getUTCHours())}:${pad(local.getUTCMinutes())}:${pad(local.getUTCSeconds())}-03:00`
  );
}

// Mapeia public.vendas.forma_pagamento (texto livre digitado/selecionado no PDV — não é um enum
// no banco) para o código tPag exigido em pag.detPag do NFC-e (tabela padrão SEFAZ, layout 4.00).
// ATENÇÃO: como forma_pagamento é texto livre, esta função só reconhece os termos mais comuns em
// português (normalizados: minúsculo, sem acento). Precisa ser CONFERIDA contra os valores reais
// que o PDV grava (tela de fechamento de venda) antes do primeiro teste — qualquer valor não
// reconhecido cai em "99" (Outros), que é aceito pela SEFAZ mas não deveria ser o caminho comum.
const TPAG_MAPA: Record<string, string> = {
  dinheiro: "01",
  cheque: "02",
  "cartao de credito": "03",
  "cartao credito": "03",
  credito: "03",
  "cartao de debito": "04",
  "cartao debito": "04",
  debito: "04",
  "credito loja": "05",
  "vale alimentacao": "10",
  "vale refeicao": "11",
  "vale presente": "12",
  "vale combustivel": "13",
  boleto: "15",
  "deposito bancario": "16",
  pix: "17",
  "transferencia bancaria": "18",
  transferencia: "18",
  "sem pagamento": "90",
};

function normalizarTexto(v: string): string {
  return v
    .normalize("NFD")
    .replace(/[̀-ͯ]/g, "") // remove acentos
    .trim()
    .toLowerCase();
}

export function codigoFormaPagamento(formaPagamento: string): string {
  const chave = normalizarTexto(formaPagamento || "");
  return TPAG_MAPA[chave] ?? "99"; // "99" = Outros (SEFAZ) — usado quando não reconhecemos o texto
}

// ---------------------------------------------------------------------
// CORREÇÃO (Rejeição 391 — regra YA04-10 do leiaute 4.00 da NFe/NFC-e): quando tPag é 03 (Cartão
// de Crédito), 04 (Cartão de Débito) ou 17 (PIX), o grupo "card" dentro de cada detPag é exigido
// pela SEFAZ. Os nomes "card"/"tpIntegra" são os nomes REAIS do grupo/campo do leiaute 4.00 (Nota
// Técnica que estendeu a exigência também a PIX) — não inventados; seguem a mesma convenção já
// usada em 100% dos outros campos deste payload (nome do campo JSON = nome da tag/atributo XML).
//
// tpIntegra = "2" ("Pagamento NÃO integrado com o sistema de automação da empresa") é o único
// valor correto aqui: o Florest ERP não tem integração TEF/POS com maquininha nem captura
// automática de PIX — o operador só marca manualmente a forma de pagamento (ver
// public.vendas.forma_pagamento / bar_pagamentos_formas, ambos texto livre escolhido na tela,
// nunca um retorno de equipamento). tpIntegra = "1" ("Pagamento integrado") exigiria um TEF/POS
// real informando os dados da transação — não é o caso.
//
// Os demais campos do grupo card no leiaute (CNPJ da credenciadora, bandeira/tBand, código de
// autorização/cAut, CNPJ do recebedor/CNPJReceb, terminal/idTermPag) só existem para descrever
// UMA transação de TEF/POS real (tpIntegra=1) — não fazem sentido e não são exigidos quando
// tpIntegra=2, e o Florest ERP não tem nenhum desses dados para preencher de verdade. Por isso
// NENHUM deles é enviado aqui: incluir um CNPJ/cAut/bandeira fictício seria pior do que omiti-los
// (dado fiscal fabricado), e o leiaute não exige isso para pagamento não integrado.
const TPAG_EXIGE_GRUPO_CARD = new Set(["03", "04", "17"]);

export interface GrupoCard {
  tpIntegra: string;
}

// Decide (por tPag) se este detPag precisa do grupo card, e já devolve o grupo pronto — ou
// undefined quando não se aplica (ex.: dinheiro, "01"). Reaproveitada tanto pelo payload de
// PDV/Pet quanto pelo do Módulo Bar (ver index.ts), para não duplicar esta regra em dois lugares.
export function montarGrupoCard(tPag: string): GrupoCard | undefined {
  return TPAG_EXIGE_GRUPO_CARD.has(tPag) ? { tpIntegra: "2" } : undefined;
}

// NFe/NFC-e layout 4.00 exige valores monetários como string com 2 casas decimais (ex.: "10.50").
export function formatarValorMonetario(valor: number): string {
  const seguro = Number.isFinite(valor) ? valor : 0;
  return seguro.toFixed(2);
}

// ---------------------------------------------------------------------
// Interpretação do retorno da Dados Jah (POST /nfce). Os NOMES de campo abaixo (cStat, xMotivo,
// nProt, chDfe, situation, situationDfe) são os mesmos lidos pela referência do PetGestor — essa
// parte é evidência real, não inventada. A LÓGICA de quando considerar "autorizada" é a nossa
// reconstrução conservadora (cStat "100" é o código padrão SEFAZ para "Autorizado o uso da
// NF-e/NFC-e"; exigimos também protocolo + chave de acesso antes de declarar sucesso — nunca
// concluímos autorizada só por ausência de erro). REVISE contra a documentação/Postman real da
// Dados Jah antes do primeiro teste; se ela usar outro campo/valor para sucesso, ajuste aqui.
// ---------------------------------------------------------------------
export interface ResultadoInterpretacaoFiscal {
  status: "autorizada" | "rejeitada";
  cStat: string | null;
  xMotivo: string | null;
}

export function interpretarRetornoFiscal(item: Record<string, unknown>): ResultadoInterpretacaoFiscal {
  const cStat = item?.cStat !== undefined && item?.cStat !== null ? String(item.cStat) : null;
  const xMotivo = typeof item?.xMotivo === "string" ? item.xMotivo : null;
  const nProt = typeof item?.nProt === "string" && item.nProt.length > 0 ? item.nProt : null;
  const chDfe = typeof item?.chDfe === "string" && item.chDfe.length > 0 ? item.chDfe : null;
  const situation = typeof item?.situation === "string" ? normalizarTexto(item.situation) : null;
  const situationDfe = typeof item?.situationDfe === "string" ? normalizarTexto(item.situationDfe) : null;

  const cStatIndicaAutorizada = cStat === "100";
  const situacaoIndicaAutorizada =
    situation === "autorizada" || situation === "autorizado" ||
    situationDfe === "autorizada" || situationDfe === "autorizado";

  // Só "autorizada" com evidência completa: (cStat 100 OU texto de situação equivalente) E
  // protocolo E chave de acesso presentes. Qualquer coisa fora disso é tratada como rejeitada.
  if ((cStatIndicaAutorizada || situacaoIndicaAutorizada) && nProt && chDfe) {
    return { status: "autorizada", cStat, xMotivo };
  }

  return {
    status: "rejeitada",
    cStat,
    xMotivo: xMotivo ?? "Retorno da Dados Jah não confirma autorização (sem cStat 100/situação equivalente e/ou sem protocolo ou chave de acesso).",
  };
}

