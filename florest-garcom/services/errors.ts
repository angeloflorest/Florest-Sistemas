// Tradução de erros comuns do backend (Postgres/PostgREST/Supabase Auth) para mensagens que um
// garçom entende, sem esconder o erro técnico: o detalhe original sempre vai para o console.
// Nunca inventa uma mensagem genérica que esconda o motivo real quando não reconhecido — nesse
// caso devolve a mensagem crua do backend, para o desenvolvedor conseguir diagnosticar.

export interface ErroTraduzido {
  mensagem: string;
  tecnico: string;
}

function contemAlgumaDas(texto: string, termos: string[]): boolean {
  const t = texto.toLowerCase();
  return termos.some((termo) => t.includes(termo));
}

/**
 * Traduz um erro vindo de `supabase.rpc(...)`, `supabase.from(...)` ou `supabase.auth.*` para uma
 * mensagem amigável. `origem` é só para aparecer no log do console (ex.: "bar_pedido_lancar").
 */
export function traduzirErroBackend(error: unknown, origem: string): ErroTraduzido {
  const mensagemOriginal =
    (error as { message?: string } | null)?.message ?? String(error ?? "Erro desconhecido.");

  // Sempre loga o erro técnico completo — nunca escondido, nem em produção.
  // eslint-disable-next-line no-console
  console.error(`[florest-garcom] Erro em ${origem}:`, error);

  const texto = mensagemOriginal || "";

  if (contemAlgumaDas(texto, ["failed to fetch", "network request failed", "networkerror", "fetch failed"])) {
    return { mensagem: "Sem conexão com o servidor. Verifique sua internet e tente novamente.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["jwt expired", "invalid jwt", "session", "refresh_token_not_found", "invalid refresh token"])) {
    return { mensagem: "Sua sessão expirou. Faça login novamente.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["invalid login credentials"])) {
    return { mensagem: "E-mail ou senha incorretos.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["email not confirmed"])) {
    return { mensagem: "Este e-mail ainda não foi confirmado. Fale com o administrador.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["permission denied", "42501", "você não tem permissão"])) {
    return { mensagem: "Você não tem permissão para fazer isso.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["estoque insuficiente"])) {
    return { mensagem: texto, tecnico: mensagemOriginal }; // já vem com o nome do produto — repassa direto
  }
  if (contemAlgumaDas(texto, ["destino", "não definido"])) {
    return { mensagem: texto, tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["escolhas obrigatórias", "quantidade correta de escolhas", "escolha inválida", "responda todas as escolhas"])) {
    return { mensagem: texto, tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["mesa não encontrada", "esta mesa está fora de serviço", "esta mesa já está ocupada"])) {
    return { mensagem: texto, tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["comanda não encontrada", "esta comanda não está aberta"])) {
    return { mensagem: texto, tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["este recurso exige o módulo bar ativo"])) {
    return { mensagem: "O módulo Bar não está ativo para esta empresa. Fale com o administrador.", tecnico: mensagemOriginal };
  }
  if (contemAlgumaDas(texto, ["pgrst202", "42883", "could not find the function", "does not exist"])) {
    return { mensagem: "Este recurso ainda não está disponível no servidor. Fale com o administrador.", tecnico: mensagemOriginal };
  }

  // Não reconhecido: mostra a mensagem real do backend em vez de uma genérica que esconderia o motivo.
  return { mensagem: texto || "Ocorreu um erro inesperado.", tecnico: mensagemOriginal };
}
