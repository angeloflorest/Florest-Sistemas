import React from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { ItemDraft } from "../types/pedido";

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export function CarrinhoItemRow({ item, onRemover }: { item: ItemDraft; onRemover: () => void }) {
  return (
    <View style={styles.card}>
      <View style={styles.info}>
        <Text style={typography.h3}>
          {item.quantidade}x {item.produto_nome}
        </Text>
        {item.escolhas && item.escolhas.length > 0 ? (
          <Text style={typography.muted}>
            {item.escolhas.map((e) => e.produto_nome).join(", ")}
          </Text>
        ) : null}
        {item.observacao ? <Text style={styles.observacao}>&quot;{item.observacao}&quot;</Text> : null}
        <Text style={typography.muted}>{formatarReais(item.preco_unitario * item.quantidade)}</Text>
      </View>
      <Pressable onPress={onRemover} style={styles.botaoRemover} hitSlop={12}>
        <Text style={styles.textoRemover}>Remover</Text>
      </Pressable>
    </View>
  );
}

const styles = StyleSheet.create({
  card: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "flex-start",
    backgroundColor: colors.white,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.border,
    padding: spacing.md,
    marginBottom: spacing.sm,
  },
  info: { flex: 1, paddingRight: spacing.md, gap: 2 },
  observacao: { fontStyle: "italic", color: colors.muted },
  botaoRemover: { paddingVertical: spacing.xs, paddingHorizontal: spacing.sm },
  textoRemover: { color: colors.danger, fontWeight: "700" },
});
