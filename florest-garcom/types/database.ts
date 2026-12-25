// Tipos das tabelas do Módulo Bar realmente lidas pelo app do garçom (só SELECT — todo o app lê
// estas tabelas via RLS existente e nunca escreve nelas diretamente; toda escrita acontece via
// RPC, ver services/pedidos.ts). Mantidos deliberadamente próximos das colunas reais das
// migrations 016/017/018 para não inventar nomes.

export type MesaStatus = "livre" | "ocupada" | "fechada";

export interface BarMesa {
  id: string;
  empresa_id: string;
  numero: number;
  status: MesaStatus;
  pessoas_atual: number;
  comanda_atual_id: string | null;
  aberta_em: string | null;
}

export type ComandaStatus = "aberta" | "fechada";

export interface BarComanda {
  id: string;
  empresa_id: string;
  mesa_id: string;
  venda_id: string | null;
  status: ComandaStatus;
  aberta_em: string;
}

export type DestinoOperacional = "bar" | "cozinha" | "sem_destino";
export type BarProdutoTipo = "simples" | "composto";

// bar_produto_grupo_opcoes — opções físicas disponíveis dentro de um grupo, já com nome do produto.
export interface BarProdutoGrupoOpcao {
  id: string;
  grupo_id: string;
  produto_id: string; // produto físico já cadastrado no ERP — o que vai em escolhas[].produto_id
  nome: string; // produtos.nome
  ordem: number;
}

// bar_produto_grupos — grupo de escolha de um composto do modelo novo (ex.: "Escolha o espeto").
export interface BarProdutoGrupo {
  id: string; // o que vai em escolhas[].grupo_id
  bar_produto_id: string;
  nome: string;
  quantidade_escolhas: number; // quantas opções deste grupo são obrigatórias por unidade do item
  ordem: number;
  opcoes: BarProdutoGrupoOpcao[];
}

// bar_produtos (cardápio) + join com produtos (nome/preço) + grupos de escolha já aninhados —
// exatamente como consultado pelo app (ver services/bar.ts -> listarCardapio).
export interface BarProdutoCardapio {
  id: string; // bar_produtos.id — é este id que vai em p_itens[].bar_produto_id
  produto_id: string;
  tipo: BarProdutoTipo;
  destino_operacional: DestinoOperacional;
  ativo_cardapio: boolean;
  nome: string; // produtos.nome
  preco_venda: number; // produtos.preco_venda
  grupos: BarProdutoGrupo[]; // vazio = produto simples, ou composto do modelo antigo (sem escolha)
}

// bar_produtos_componentes — modelo antigo (receita fixa). O app não precisa lê-la: se
// `grupos` vier vazio para um composto, o backend já trata como modelo antigo automaticamente.
export interface BarProdutoComponente {
  id: string;
  bar_produto_id: string;
  componente_produto_id: string;
  quantidade: number;
}

// bar_pedidos_itens (histórico já lançado, exibido na tela da mesa) + escolhas resolvidas
// (bar_pedidos_itens_escolhas), como consultado pelo app (ver services/bar.ts -> listarItensComanda).
export interface BarPedidoItemHistorico {
  id: string;
  bar_produto_id: string;
  produto_nome: string;
  quantidade: number;
  preco_unitario: number;
  observacao: string | null;
  criado_em: string;
  estornado: boolean;
  jaFaturado: boolean; // pagamento_id preenchido — item já incluído em um fechamento de conta
  escolhas: { grupo_nome: string; produto_nome: string; quantidade: number }[];
}
