import React, { createContext, useCallback, useContext, useMemo, useState } from "react";
import type { ItemDraft } from "../types/pedido";

// Carrinho local do pedido que o garçom está montando ANTES de tocar em "Lançar pedido". É estado
// só de memória do app — nunca é uma segunda fonte de verdade de estoque/pedido, e nunca é
// persistido em nenhuma tabela própria: o único efeito real acontece quando `bar_pedido_lancar` é
// chamado (ver services/bar.ts). Um carrinho por mesa (identificado por mesaId), para não misturar
// o que está sendo montado em mesas diferentes.

interface CarrinhoContextValue {
  itensPorMesa: Record<string, ItemDraft[]>;
  obterCarrinho: (mesaId: string) => ItemDraft[];
  adicionarItem: (mesaId: string, item: ItemDraft) => void;
  removerItem: (mesaId: string, chaveLocal: string) => void;
  limparCarrinho: (mesaId: string) => void;
  totalCarrinho: (mesaId: string) => number;
}

const CarrinhoContext = createContext<CarrinhoContextValue | null>(null);

export function CarrinhoProvider({ children }: { children: React.ReactNode }) {
  const [itensPorMesa, setItensPorMesa] = useState<Record<string, ItemDraft[]>>({});

  const obterCarrinho = useCallback(
    (mesaId: string) => itensPorMesa[mesaId] ?? [],
    [itensPorMesa]
  );

  const adicionarItem = useCallback((mesaId: string, item: ItemDraft) => {
    setItensPorMesa((atual) => ({
      ...atual,
      [mesaId]: [...(atual[mesaId] ?? []), item],
    }));
  }, []);

  const removerItem = useCallback((mesaId: string, chaveLocal: string) => {
    setItensPorMesa((atual) => ({
      ...atual,
      [mesaId]: (atual[mesaId] ?? []).filter((i) => i.chaveLocal !== chaveLocal),
    }));
  }, []);

  const limparCarrinho = useCallback((mesaId: string) => {
    setItensPorMesa((atual) => ({ ...atual, [mesaId]: [] }));
  }, []);

  const totalCarrinho = useCallback(
    (mesaId: string) =>
      (itensPorMesa[mesaId] ?? []).reduce((soma, item) => soma + item.preco_unitario * item.quantidade, 0),
    [itensPorMesa]
  );

  const value = useMemo(
    () => ({ itensPorMesa, obterCarrinho, adicionarItem, removerItem, limparCarrinho, totalCarrinho }),
    [itensPorMesa, obterCarrinho, adicionarItem, removerItem, limparCarrinho, totalCarrinho]
  );

  return <CarrinhoContext.Provider value={value}>{children}</CarrinhoContext.Provider>;
}

export function useCarrinho(): CarrinhoContextValue {
  const ctx = useContext(CarrinhoContext);
  if (!ctx) throw new Error("useCarrinho precisa ser usado dentro de <CarrinhoProvider>.");
  return ctx;
}
