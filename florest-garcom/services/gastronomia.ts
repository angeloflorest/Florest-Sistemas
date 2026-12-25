import AsyncStorage from "@react-native-async-storage/async-storage";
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
    preco_unitario: number;
    cancelado: boolean;
    snapshot: { produto_nome: string; observacao?: string; escolhas_resolvidas?: { produto_nome: string }[] };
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

export const carregarGastronomia = (semCatalogo = false) =>
  chamar<ContextoGastronomia>("contexto", { sem_catalogo: semCatalogo });
export const consultarMesaGastronomia = (id: string) =>
  chamar<{ mesa: MesaGastronomia; atendimento: AtendimentoGastronomia | null }>("mesa_consultar", { mesa_id: id });
export const lancarGastronomia = (pedido: LancamentoGastronomia) =>
  chamar<unknown>(pedido.acao, pedido.dados, pedido.chave);


const chavePendente = (usuario: string) => `gastronomia:pendente:${usuario}`;

export async function carregarPedidoPendente(usuario: string) {
  const registrado = await AsyncStorage.getItem(chavePendente(usuario));
  return registrado ? JSON.parse(registrado) as LancamentoGastronomia : undefined;
}

export async function confirmarPedidoGastronomia(usuario: string, pedido: LancamentoGastronomia) {
  const chave = chavePendente(usuario);
  const anterior = await carregarPedidoPendente(usuario);
  if (anterior && anterior.chave !== pedido.chave) {
    throw new Error("Confirme o pedido pendente antes de lançar outro.");
  }
  await AsyncStorage.setItem(chave, JSON.stringify(pedido));
  try {
    await lancarGastronomia(pedido);
  } catch (falha) {
    if (falha instanceof ErroGastronomia && falha.confirmado) await AsyncStorage.removeItem(chave);
    throw falha;
  }
  await AsyncStorage.removeItem(chave);
}

export const mensagemGastronomia = (erro: unknown) =>
  erro instanceof Error ? erro.message : "Não foi possível concluir a operação.";
