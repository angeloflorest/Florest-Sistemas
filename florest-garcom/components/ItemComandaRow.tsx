import React from "react";
import { StyleSheet, Text, View } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { BarPedidoItemHistorico } from "../types/database";

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

/** Item já lançado no backend (bar_pedidos_itens) — só leitura, nunca editável pelo app. */
export function ItemComandaRow({ item, preco }: { item: Pick<BarPedidoItemHistorico, "estornado" | "jaFaturado" | "quantidade" | "produto_nome" | "observacao"> & { escolhas: { produto_nome: string }[] }; preco: number }) {
  const status = item.estornado ? "Cancelado" : item.jaFaturado ? "Pago" : "Em aberto";
  const corStatus = item.estornado ? colors.danger : item.jaFaturado ? colors.success : colors.muted;

  return (
    <View style={[styles.card, item.estornado && styles.cardCancelado]}>
      <View style={styles.info}>
        <Text style={typography.h3}>
          {item.quantidade}x {item.produto_nome}
        </Text>
        {item.escolhas.length > 0 ? (
          <Text style={typography.muted}>{item.escolhas.map((e) => e.produto_nome).join(", ")}</Text>
        ) : null}
        {item.observacao ? <Text style={styles.observacao}>&quot;{item.observacao}&quot;</Text> : null}
      </View>
      <View style={styles.direita}>
        <Text style={typography.body}>{formatarReais(preco * item.quantidade)}</Text>
        <Text style={[styles.status, { color: corStatus }]}>{status}</Text>
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  card: {
    flexDirection: "row",
    justifyContent: "space-between",
    backgroundColor: colors.white,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.border,
    padding: spacing.md,
    marginBottom: spacing.sm,
  },
  cardCancelado: { opacity: 0.55 },
  info: { flex: 1, paddingRight: spacing.md, gap: 2 },
  observacao: { fontStyle: "italic", color: colors.muted },
  direita: { alignItems: "flex-end" },
  status: { fontSize: 12, fontWeight: "700", marginTop: 2 },
});
