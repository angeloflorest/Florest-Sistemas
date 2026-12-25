import React from "react";
import { FlatList, RefreshControl, StyleSheet, Text, View } from "react-native";
import { router } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { MesaCard } from "../../../components/MesaCard";
import { EmptyState } from "../../../components/EmptyState";
import { LoadingView } from "../../../components/LoadingView";
import { PrimaryButton } from "../../../components/PrimaryButton";
import { useAuth } from "../../../context/AuthContext";
import { useMesasRealtime } from "../../../hooks/useMesasRealtime";
import { colors, spacing, typography } from "../../../lib/theme";
import type { BarMesa } from "../../../types/database";

const COLUNAS = 2;

export default function Mesas() {
  const { mesas, carregando, atualizando, erro, recarregar } = useMesasRealtime();
  const { perfil, sair } = useAuth();
  const insets = useSafeAreaInsets();

  if (carregando) return <LoadingView mensagem="Carregando mesas..." />;

  return (
    <View style={styles.container}>
      <View style={styles.cabecalho}>
        <View>
          <Text style={typography.h2}>Mesas</Text>
          {perfil?.nome ? <Text style={typography.muted}>{perfil.nome}</Text> : null}
        </View>
        <PrimaryButton titulo="Sair" variante="secundaria" onPress={sair} estilo={styles.botaoSair} />
      </View>

      {erro ? (
        <View style={styles.avisoErro}>
          <Text style={styles.textoAvisoErro}>{erro}</Text>
        </View>
      ) : null}

      <FlatList
        data={mesas}
        keyExtractor={(item) => item.id}
        numColumns={COLUNAS}
        columnWrapperStyle={styles.linha}
        // Última fileira de mesas sempre acima da barra de navegação do Android.
        contentContainerStyle={[styles.lista, { paddingBottom: spacing.lg + insets.bottom }]}
        refreshControl={<RefreshControl refreshing={atualizando} onRefresh={recarregar} colors={[colors.navy]} />}
        renderItem={({ item }: { item: BarMesa }) => (
          <MesaCard mesa={item} onPress={() => router.push(`/(app)/mesas/${item.id}`)} />
        )}
        ListEmptyComponent={
          <EmptyState
            titulo="Nenhuma mesa configurada"
            descricao="Peça para o administrador configurar as mesas no Florest ERP."
          />
        }
      />
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: colors.bg },
  cabecalho: {
    flexDirection: "row",
    justifyContent: "space-between",
    alignItems: "center",
    padding: spacing.lg,
    paddingBottom: spacing.sm,
  },
  botaoSair: { minHeight: 40, paddingHorizontal: spacing.md },
  lista: { padding: spacing.lg, paddingTop: spacing.sm, flexGrow: 1 },
  linha: { gap: spacing.md, marginBottom: spacing.md },
  avisoErro: { backgroundColor: colors.dangerSoft, marginHorizontal: spacing.lg, borderRadius: 12, padding: spacing.md },
  textoAvisoErro: { color: colors.danger },
});
