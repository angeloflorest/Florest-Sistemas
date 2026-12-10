// Estruturas usadas apenas em memória, no rascunho (draft) do pedido que o garçom está montando
// nesta tela — NUNCA persistidas em tabela própria do app e NUNCA uma "segunda lógica de estoque
// ou pedidos". O único efeito real acontece quando o rascunho é enviado via
// services/pedidos.ts -> public.bar_pedido_lancar (RPC do banco).

export interface EscolhaSelecionada {
  grupo_id: string;
  grupo_nome: string;
  produto_id: string;
  produto_nome: string;
}

export interface ItemDraft {
  // chave local (não é id de banco) só para controlar a lista na UI antes do envio
  chaveLocal: string;
  bar_produto_id: string;
  produto_nome: string;
  preco_unitario: number;
  quantidade: number;
  observacao: string | null;
  tipo: "simples" | "composto";
  // presente apenas quando o composto usa o modelo novo de grupos; cada grupo do produto deve
  // aparecer aqui com exatamente `quantidade_escolhas` seleções antes de poder ser adicionado.
  escolhas?: EscolhaSelecionada[];
}

// Formato exato exigido por public.bar_pedido_enviar / public.bar_pedido_lancar
// (jsonb_to_recordset(p_itens) as (bar_produto_id uuid, quantidade numeric, observacao text, escolhas jsonb)).
// Construído a partir do ItemDraft só no momento do envio — nunca guardado assim antes disso.
export interface ItemParaEnvio {
  bar_produto_id: string;
  quantidade: number;
  observacao: string | null;
  escolhas?: { grupo_id: string; produto_id: string }[];
}
