import React, { useCallback, useState } from "react";
import { FlatList, RefreshControl, StyleSheet, Text, View } from "react-native";
import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { EmptyState } from "../../../../components/EmptyState";
import { ItemComandaRow } from "../../../../components/ItemComandaRow";
import { LoadingView } from "../../../../components/LoadingView";
import { PrimaryButton } from "../../../../components/PrimaryButton";
import { consultarMesaGastronomia, mensagemGastronomia } from "../../../../services/gastronomia";
import { colors, spacing, typography } from "../../../../lib/theme";
type Mesa = Awaited<ReturnType<typeof consultarMesaGastronomia>>;

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export default function ComandaDaMesa() {
  const { mesaId } = useLocalSearchParams<{ mesaId: string }>();
  const [mesa, setMesa] = useState<Mesa>();
  const [carregando, setCarregando] = useState(true);
  const [atualizando, setAtualizando] = useState(false);
  const [erro, setErro] = useState("");
  const insets = useSafeAreaInsets();

  const carregar = useCallback(async (recarregar = false) => {
    if (recarregar) setAtualizando(true);
    setErro("");
    try {
      setMesa(await consultarMesaGastronomia(mesaId));
    } catch (falha) {
      setMesa(undefined);
      setErro(mensagemGastronomia(falha));
    } finally {
      setCarregando(false);
      setAtualizando(false);
    }
  }, [mesaId]);

  // Recarrega sempre que a tela volta a ficar em foco (ex.: voltando do Cardápio depois de lançar
  // um pedido) — garante que a lista de itens e o total nunca ficam desatualizados.
  useFocusEffect(
    useCallback(() => {
      carregar();
    }, [carregar])
  );

  if (carregando) return <LoadingView mensagem="Carregando mesa..." />;

  return (
    <View style={styles.container}>
      <View style={styles.cabecalho}>
        <Text style={typography.h2}>Mesa {mesa ? String(mesa.mesa.numero).padStart(2, "0") : "—"}</Text>
        <Text style={typography.muted}>
          {mesa?.atendimento ? `Total consumido: ${formatarReais(Number(mesa.atendimento.total))}` : mesa ? "Mesa livre" : ""}
        </Text>
      </View>

      {erro ? (
        <View style={styles.avisoErro}>
          <Text style={styles.textoAvisoErro}>{erro}</Text>
        </View>
      ) : null}

      <FlatList
        data={mesa?.atendimento?.itens ?? []}
        keyExtractor={(item) => item.id}
        contentContainerStyle={styles.lista}
        refreshControl={<RefreshControl refreshing={atualizando} onRefresh={() => carregar(true)} colors={[colors.navy]} />}
        renderItem={({ item }) => <ItemComandaRow preco={Number(item.preco_unitario)} item={{
          quantidade: item.quantidade,
          produto_nome: item.snapshot.produto_nome,
          estornado: item.cancelado,
          jaFaturado: false,
          observacao: item.snapshot.observacao ?? null,
          escolhas: item.snapshot.escolhas_resolvidas ?? [],
        }} />}
        ListEmptyComponent={
          <EmptyState
            titulo="Nenhum item lançado ainda"
            descricao="Toque em “Adicionar produto” para começar o pedido desta mesa."
          />
        }
      />

      {/* Mantém os botões acima da barra de navegação do Android. */}
      <View style={[styles.rodape, { paddingBottom: spacing.lg + insets.bottom }]}>
        <PrimaryButton
          titulo="+ ADICIONAR PRODUTO"
          desabilitado={!mesa}
          onPress={() => router.push(`/(app)/gastronomia/${mesaId}/cardapio`)}
        />
        <View style={{ height: spacing.sm }} />
        <PrimaryButton titulo="VOLTAR PARA MESAS" variante="secundaria" onPress={() => router.back()} />
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: colors.bg },
  cabecalho: { padding: spacing.lg, paddingBottom: spacing.sm },
  lista: { paddingHorizontal: spacing.lg, flexGrow: 1 },
  avisoErro: { backgroundColor: colors.dangerSoft, marginHorizontal: spacing.lg, borderRadius: 12, padding: spacing.md, marginBottom: spacing.sm },
  textoAvisoErro: { color: colors.danger },
  rodape: { padding: spacing.lg, backgroundColor: colors.bg, borderTopWidth: 1, borderTopColor: colors.border },
});
