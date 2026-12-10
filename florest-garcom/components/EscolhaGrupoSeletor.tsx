import React from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { BarProdutoGrupo } from "../types/database";

interface Props {
  grupo: Pick<BarProdutoGrupo, "nome" | "quantidade_escolhas"> & { opcoes: { produto_id: string; nome: string }[] };
  selecionados: string[]; // produto_id escolhidos deste grupo, até quantidade_escolhas
  onAlternar: (produtoId: string) => void;
}

/**
 * Um grupo de escolha (ex.: "Escolha o espeto"). Respeita `quantidade_escolhas`: só permite marcar
 * até esse número de opções (a validação real de negócio continua sendo feita pelo backend em
 * `bar_pedido_enviar` — isto aqui é só para guiar o garçom, nunca uma segunda fonte de verdade).
 */
export function EscolhaGrupoSeletor({ grupo, selecionados, onAlternar }: Props) {
  const completo = selecionados.length >= grupo.quantidade_escolhas;

  return (
    <View style={styles.container}>
      <Text style={typography.h3}>
        {grupo.nome}{" "}
        <Text style={typography.muted}>
          ({selecionados.length}/{grupo.quantidade_escolhas})
        </Text>
      </Text>
      <View style={styles.opcoes}>
        {grupo.opcoes.map((opcao) => {
          const marcado = selecionados.includes(opcao.produto_id);
          const bloqueadoPorLimite = !marcado && completo;
          return (
            <Pressable
              key={opcao.produto_id}
              disabled={bloqueadoPorLimite}
              onPress={() => onAlternar(opcao.produto_id)}
              style={[
                styles.opcao,
                marcado && styles.opcaoMarcada,
                bloqueadoPorLimite && styles.opcaoBloqueada,
              ]}
            >
              <Text style={[styles.opcaoTexto, marcado && styles.opcaoTextoMarcado]}>{opcao.nome}</Text>
            </Pressable>
          );
        })}
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { marginBottom: spacing.lg },
  opcoes: { flexDirection: "row", flexWrap: "wrap", gap: spacing.sm, marginTop: spacing.sm },
  opcao: {
    paddingVertical: spacing.sm,
    paddingHorizontal: spacing.md,
    borderRadius: radius.pill,
    borderWidth: 1.5,
    borderColor: colors.border,
    backgroundColor: colors.white,
  },
  opcaoMarcada: { backgroundColor: colors.navy, borderColor: colors.navy },
  opcaoBloqueada: { opacity: 0.4 },
  opcaoTexto: { color: colors.text, fontWeight: "600" },
  opcaoTextoMarcado: { color: colors.white },
});
