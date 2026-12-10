import React from "react";
import { StyleSheet, Text, View } from "react-native";
import { Link } from "expo-router";
import { colors, spacing, typography } from "../lib/theme";

export default function NaoEncontrado() {
  return (
    <View style={styles.container}>
      <Text style={typography.h2}>Tela não encontrada</Text>
      <Link href="/" style={styles.link}>
        <Text style={typography.body}>Voltar ao início</Text>
      </Link>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, alignItems: "center", justifyContent: "center", backgroundColor: colors.bg, padding: spacing.lg },
  link: { marginTop: spacing.md },
});
