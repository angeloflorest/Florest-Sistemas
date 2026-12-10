import { supabase } from "../lib/supabase";
import type {
  BarMesa,
  BarPedidoItemHistorico,
  BarProdutoCardapio,
} from "../types/database";
import type { ItemParaEnvio } from "../types/pedido";
import { traduzirErroBackend } from "./errors";

// ---------------------------------------------------------------------------------------------
// Todas as consultas abaixo reproduzem exatamente o padrão já usado pelo Florest ERP
// (index.html: carregarBarMesas, carregarCardapioBarSelect, atualizarSaldoEItensMesa,
// bar_pedido_lancar). Nenhuma delas informa `empresa_id` — a RLS de cada tabela isola
// automaticamente pela empresa do usuário autenticado (private.empresa_id_ativa()).
// ---------------------------------------------------------------------------------------------

export interface ResultadoConsulta<T> {
  dados: T | null;
  erro: string | null;
}

/** Grade de mesas (mesmo `.from('bar_mesas').select('*').order('numero')` do ERP). */
export async function listarMesas(): Promise<ResultadoConsulta<BarMesa[]>> {
  const { data, error } = await supabase.from("bar_mesas").select("*").order("numero");
  if (error) {
    const { mensagem } = traduzirErroBackend(error, "listarMesas");
    return { dados: null, erro: mensagem };
  }
  // Mesas 'fechada' são administrativas (fora de serviço) — o ERP também as esconde da grade.
  const visiveis = (data ?? []).filter((m) => m.status !== "fechada");
  return { dados: visiveis, erro: null };
}

/** Uma mesa específica, por id (usada pela tela "Comanda da mesa" ao abrir/recarregar). */
export async function obterMesa(mesaId: string): Promise<ResultadoConsulta<BarMesa>> {
  const { data, error } = await supabase.from("bar_mesas").select("*").eq("id", mesaId).single();
  if (error) {
    const { mensagem } = traduzirErroBackend(error, "obterMesa");
    return { dados: null, erro: mensagem };
  }
  return { dados: data, erro: null };
}

/** Saldo em aberto de uma comanda — só leitura, nunca usado para calcular pagamento no app. */
export async function obterSaldoComanda(
  comandaId: string
): Promise<ResultadoConsulta<{ subtotalAberto: number; totalConsumido: number }>> {
  const { data, error } = await supabase.rpc("bar_comanda_resumo_financeiro", {
    p_comanda_id: comandaId,
  });
  if (error) {
    const { mensagem } = traduzirErroBackend(error, "bar_comanda_resumo_financeiro");
    return { dados: null, erro: mensagem };
  }
  const linha = Array.isArray(data) ? data[0] : null;
  return {
    dados: {
      subtotalAberto: Number(linha?.subtotal_aberto ?? 0),
      totalConsumido: Number(linha?.total_consumido ?? 0),
    },
    erro: null,
  };
}

/**
 * Itens já lançados de uma comanda, com o produto e as escolhas resolvidas (quando o item é um
 * composto do modelo novo de grupos) — mesma consulta de `atualizarSaldoEItensMesa` no ERP.
 */
export async function listarItensComanda(
  comandaId: string
): Promise<ResultadoConsulta<BarPedidoItemHistorico[]>> {
  const { data, error } = await supabase
    .from("bar_pedidos_itens")
    .select(
      "id, bar_produto_id, quantidade, preco_unitario, destino_operacional, observacao, estornado, pagamento_id, criado_em, produtos ( nome ), bar_pedidos_itens_escolhas ( grupo_nome, produto_nome, quantidade )"
    )
    .eq("comanda_id", comandaId)
    .order("criado_em");

  if (error) {
    const { mensagem } = traduzirErroBackend(error, "listarItensComanda");
    return { dados: null, erro: mensagem };
  }

  const itens: BarPedidoItemHistorico[] = (data ?? []).map((it: any) => ({
    id: it.id,
    bar_produto_id: it.bar_produto_id,
    produto_nome: it.produtos?.nome ?? "—",
    quantidade: Number(it.quantidade),
    preco_unitario: Number(it.preco_unitario),
    observacao: it.observacao ?? null,
    criado_em: it.criado_em,
    estornado: Boolean(it.estornado),
    jaFaturado: it.pagamento_id != null,
    escolhas: (it.bar_pedidos_itens_escolhas ?? []).map((e: any) => ({
      grupo_nome: e.grupo_nome,
      produto_nome: e.produto_nome,
      quantidade: Number(e.quantidade),
    })),
  }));

  return { dados: itens, erro: null };
}

/**
 * Cardápio ativo, já com os grupos de escolha (modelo novo) aninhados — mesma consulta de
 * `carregarCardapioBarSelect` no ERP: `bar_produtos` + `produtos` (nome/preço) + `bar_produto_grupos`
 * + `bar_produto_grupo_opcoes` (+ `produtos` de cada opção, para exibir o nome).
 */
export async function listarCardapio(): Promise<ResultadoConsulta<BarProdutoCardapio[]>> {
  const { data, error } = await supabase
    .from("bar_produtos")
    .select(
      `id, produto_id, tipo, destino_operacional, ativo_cardapio,
       produtos ( nome, preco_venda ),
       bar_produto_grupos ( id, nome, quantidade_escolhas, ordem,
         bar_produto_grupo_opcoes ( id, produto_id, ordem, produtos ( nome ) ) )`
    )
    .eq("ativo_cardapio", true);

  if (error) {
    const { mensagem } = traduzirErroBackend(error, "listarCardapio");
    return { dados: null, erro: mensagem };
  }

  const cardapio: BarProdutoCardapio[] = (data ?? [])
    .map((bp: any) => ({
      id: bp.id,
      produto_id: bp.produto_id,
      tipo: bp.tipo,
      destino_operacional: bp.destino_operacional,
      ativo_cardapio: bp.ativo_cardapio,
      nome: bp.produtos?.nome ?? "—",
      preco_venda: Number(bp.produtos?.preco_venda ?? 0),
      grupos: (bp.bar_produto_grupos ?? [])
        .slice()
        .sort((a: any, b: any) => (a.ordem ?? 0) - (b.ordem ?? 0))
        .map((g: any) => ({
          id: g.id,
          bar_produto_id: bp.id,
          nome: g.nome,
          quantidade_escolhas: g.quantidade_escolhas,
          ordem: g.ordem,
          opcoes: (g.bar_produto_grupo_opcoes ?? [])
            .slice()
            .sort((a: any, b: any) => (a.ordem ?? 0) - (b.ordem ?? 0))
            .map((o: any) => ({
              id: o.id,
              grupo_id: g.id,
              produto_id: o.produto_id,
              nome: o.produtos?.nome ?? "—",
              ordem: o.ordem,
            })),
        })),
    }))
    .sort((a, b) => a.nome.localeCompare(b.nome, "pt-BR"));

  return { dados: cardapio, erro: null };
}

export interface ResultadoLancarPedido {
  ok: boolean;
  mensagem?: string;
  comandaId?: string;
  mesaAbertaAgora?: boolean;
}

/**
 * Único ponto de entrada para lançar um pedido — chama exclusivamente `public.bar_pedido_lancar`,
 * exatamente como `index.html` faz: `{ p_mesa_id, p_itens, p_idempotencia }`, onde cada item de
 * `p_itens` é `{ bar_produto_id, quantidade, observacao, escolhas }` (escolhas = null quando o
 * item não é um composto do modelo de grupos, ou `[{ grupo_id, produto_id }, ...]` quando é).
 *
 * `idempotencia` deve ser gerado UMA VEZ pelo chamador (ver hooks/useLancarPedido.ts) e reenviado
 * sem mudar em qualquer nova tentativa da MESMA ação — nunca gerado de novo aqui dentro — para que
 * um retry depois de falha de rede nunca duplique o pedido (a chave é única por empresa no banco).
 */
export async function lancarPedido(
  mesaId: string,
  itens: ItemParaEnvio[],
  idempotencia: string
): Promise<ResultadoLancarPedido> {
  const { data, error } = await supabase.rpc("bar_pedido_lancar", {
    p_mesa_id: mesaId,
    p_itens: itens.map((item) => ({
      bar_produto_id: item.bar_produto_id,
      quantidade: item.quantidade,
      observacao: item.observacao,
      escolhas: item.escolhas ?? null,
    })),
    p_idempotencia: idempotencia,
  });

  if (error) {
    const { mensagem } = traduzirErroBackend(error, "bar_pedido_lancar");
    return { ok: false, mensagem };
  }

  const resultado = Array.isArray(data) ? data[0] : null;
  return {
    ok: true,
    comandaId: resultado?.comanda_id,
    mesaAbertaAgora: Boolean(resultado?.mesa_aberta_agora),
  };
}
