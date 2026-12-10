import { supabase } from "../lib/supabase";

export interface MesaGastronomia { id: string; numero: number }

export interface AtendimentoGastronomia {
  id: string;
  versao: number;
  mesa_id: string;
  tipo: string;
  estado: string;
  total: number;
  itens: {
    id: string;
    quantidade: number;
    cancelado: boolean;
    snapshot: { produto_nome: string; observacao?: string };
  }[];
}

export interface ProdutoGastronomia {
  id: string;
  nome: string;
  codigo?: string;
  gtin?: string;
  preco_venda: number;
  bar_produto_id: string | null;
  ativo_cardapio: boolean;
  grupos: {
    id: string;
    nome: string;
    quantidade_escolhas: number;
    opcoes: { produto_id: string; nome: string; disponivel?: boolean }[] | null;
  }[];
}

export interface ContextoGastronomia {
  mesas: MesaGastronomia[];
  atendimentos: AtendimentoGastronomia[];
  catalogo: ProdutoGastronomia[];
  configuracao?: { opcoes?: { cardapio?: { regras_grupos?: Record<string, { minimo: number; maximo: number }> } } };
}

export interface LancamentoGastronomia {
  chave: string;
  acao: "mesa_lancar" | "adicionar";
  dados: {
    id?: string;
    versao?: number;
    mesa_id?: string;
    itens: {
      bar_produto_id: string;
      quantidade: number;
      observacao: string;
      escolhas: { grupo_id: string; produto_id: string }[];
    }[];
  };
}

export class ErroGastronomia extends Error {
  constructor(message: string, readonly confirmado: boolean) { super(message); }
}

async function chamar<T>(acao: string, dados: object = {}, chave?: string): Promise<T> {
  const resultado = await supabase.rpc("gastronomia_rpc", {
    p_acao: acao, p_dados: dados, p_chave: chave ?? null,
  });
  if (resultado.error) {
    const codigo = resultado.error.code;
    const recusado = [400, 409].includes(resultado.status) &&
      /^[0-9A-Z]{5}$/.test(codigo);
    throw new ErroGastronomia(
      recusado ? resultado.error.message : "Não foi possível confirmar a comunicação com a Gastronomia.",
      recusado,
    );
  }
  return resultado.data as T;
}

export const carregarGastronomia = () => chamar<ContextoGastronomia>("contexto");
export const consultarMesaGastronomia = (id: string) =>
  chamar<{ mesa: MesaGastronomia; atendimento: AtendimentoGastronomia | null }>("mesa_consultar", { mesa_id: id });
export const lancarGastronomia = (pedido: LancamentoGastronomia) =>
  chamar<unknown>(pedido.acao, pedido.dados, pedido.chave);
