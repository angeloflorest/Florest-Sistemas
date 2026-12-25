import React from "react";
import { Pressable, StyleSheet, Text, View } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { BarMesa } from "../types/database";

export function MesaCard({ mesa, onPress }: { mesa: Pick<BarMesa, "numero" | "status">; onPress: () => void }) {
  const ocupada = mesa.status === "ocupada";

  return (
    <Pressable
      onPress={onPress}
      style={({ pressed }) => [
        styles.card,
        ocupada ? styles.ocupada : styles.livre,
        pressed && styles.pressionado,
      ]}
    >
      <Text style={styles.numero}>MESA {String(mesa.numero).padStart(2, "0")}</Text>
      <View style={[styles.selo, ocupada ? styles.seloOcupada : styles.seloLivre]}>
        <Text style={[styles.seloTexto, { color: ocupada ? colors.white : colors.navy }]}>
          {ocupada ? "OCUPADA" : "LIVRE"}
        </Text>
      </View>
    </Pressable>
  );
}

const styles = StyleSheet.create({
  card: {
    flex: 1,
    minHeight: 110,
    borderRadius: radius.lg,
    padding: spacing.lg,
    justifyContent: "space-between",
    borderWidth: 2,
  },
  livre: { backgroundColor: colors.white, borderColor: colors.border },
  ocupada: { backgroundColor: colors.blueLight, borderColor: colors.blue },
  pressionado: { opacity: 0.8, transform: [{ scale: 0.98 }] },
  numero: { ...typography.h3, letterSpacing: 0.5 },
  selo: { alignSelf: "flex-start", paddingHorizontal: spacing.sm, paddingVertical: 4, borderRadius: radius.pill },
  seloLivre: { backgroundColor: colors.successSoft },
  seloOcupada: { backgroundColor: colors.blue },
  seloTexto: { fontSize: 12, fontWeight: "700" },
});
