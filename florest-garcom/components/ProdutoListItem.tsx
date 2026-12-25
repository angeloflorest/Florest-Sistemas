import React from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { BarProdutoCardapio } from "../types/database";

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export function ProdutoListItem({
  produto,
  onPress,
}: {
  produto: Pick<BarProdutoCardapio, "nome" | "preco_venda" | "tipo"> & { grupos: readonly unknown[] };
  onPress: () => void;
}) {
  const temEscolhas = produto.tipo === "composto" && produto.grupos.length > 0;

  return (
    <Pressable onPress={onPress} style={({ pressed }) => [styles.card, pressed && styles.pressionado]}>
      <View style={styles.info}>
        <Text style={typography.h3} numberOfLines={2}>
          {produto.nome}
        </Text>
        {temEscolhas ? <Text style={typography.muted}>Composto — escolha os itens</Text> : null}
      </View>
      <Text style={styles.preco}>{formatarReais(produto.preco_venda)}</Text>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    backgroundColor: colors.white,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.border,
    padding: spacing.md,
    marginBottom: spacing.sm,
  },
  pressionado: { backgroundColor: colors.blueLight },
  info: { flex: 1, paddingRight: spacing.md },
  preco: { ...typography.h3, color: colors.blue },
});
