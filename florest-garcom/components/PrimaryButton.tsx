import React from "react";
import { ActivityIndicator, Pressable, StyleSheet, Text, ViewStyle } from "react-native";
import { colors, radius, spacing, typography } from "../lib/theme";

interface Props {
  titulo: string;
  onPress: () => void;
  desabilitado?: boolean;
  carregando?: boolean;
  variante?: "primaria" | "secundaria" | "perigo";
  estilo?: ViewStyle;
}

export function PrimaryButton({
  titulo,
  onPress,
  desabilitado,
  carregando,
  variante = "primaria",
  estilo,
}: Props) {
  const bloqueado = desabilitado || carregando;

  const fundo =
    variante === "primaria" ? colors.yellow : variante === "perigo" ? colors.danger : colors.white;
  const corTexto = variante === "perigo" ? colors.white : colors.navy;
  const borda = variante === "secundaria" ? colors.navy : "transparent";

  return (
    <Pressable
      onPress={onPress}
      disabled={bloqueado}
      style={({ pressed }) => [
        styles.base,
        { backgroundColor: fundo, borderColor: borda, borderWidth: variante === "secundaria" ? 2 : 0 },
        bloqueado && styles.desabilitado,
        pressed && !bloqueado && styles.pressionado,
        estilo,
      ]}
    >
      {carregando ? (
        <ActivityIndicator color={corTexto} />
      ) : (
        <Text style={[typography.button, { color: corTexto }]}>{titulo}</Text>
      )}
    </Pressable>
  );
}

const styles = StyleSheet.create({
  base: {
    minHeight: 56,
    borderRadius: radius.lg,
    alignItems: "center",
    justifyContent: "center",
    paddingHorizontal: spacing.lg,
  },
  desabilitado: { opacity: 0.5 },
  pressionado: { opacity: 0.85 },
});
