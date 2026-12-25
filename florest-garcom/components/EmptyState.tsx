import React from "react";
import { StyleSheet, Text, View } from "react-native";
import { spacing, typography } from "../lib/theme";

export function EmptyState({ titulo, descricao }: { titulo: string; descricao?: string }) {
  return (
    <View style={styles.container}>
      <Text style={typography.h3}>{titulo}</Text>
      {descricao ? <Text style={[typography.muted, styles.descricao]}>{descricao}</Text> : null}
    </View>
  );
}

const styles = StyleSheet.create({
  container: { padding: spacing.xl, alignItems: "center" },
  descricao: { marginTop: spacing.xs, textAlign: "center" },
});
