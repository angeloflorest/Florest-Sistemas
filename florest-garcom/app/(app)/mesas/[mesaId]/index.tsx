import React, { useCallback, useState } from "react";
import { FlatList, RefreshControl, StyleSheet, Text, View } from "react-native";
import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { EmptyState } from "../../../../components/EmptyState";
import { ItemComandaRow } from "../../../../components/ItemComandaRow";
import { LoadingView } from "../../../../components/LoadingView";
import { PrimaryButton } from "../../../../components/PrimaryButton";
import { listarItensComanda, obterMesa, obterSaldoComanda } from "../../../../services/bar";
import { colors, spacing, typography } from "../../../../lib/theme";
import type { BarMesa, BarPedidoItemHistorico } from "../../../../types/database";

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export default function ComandaDaMesa() {
  const { mesaId } = useLocalSearchParams<{ mesaId: string }>();
  const [mesa, setMesa] = useState<BarMesa | null>(null);
  const [itens, setItens] = useState<BarPedidoItemHistorico[]>([]);
  const [totalConsumido, setTotalConsumido] = useState(0);
  const [carregando, setCarregando] = useState(true);
  const [atualizando, setAtualizando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const insets = useSafeAreaInsets();

  const carregar = useCallback(
    async (comIndicador = false) => {
      if (!mesaId) return;
      if (comIndicador) setAtualizando(true);
      setErro(null);

      const respostaMesa = await obterMesa(mesaId);
      if (respostaMesa.erro || !respostaMesa.dados) {
        setErro(respostaMesa.erro ?? "Mesa não encontrada.");
        setCarregando(false);
        setAtualizando(false);
        return;
      }
      setMesa(respostaMesa.dados);

      // Mesa livre: nunca tenta ler itens/saldo de uma comanda que ainda não existe.
      if (!respostaMesa.dados.comanda_atual_id) {
        setItens([]);
        setTotalConsumido(0);
        setCarregando(false);
        setAtualizando(false);
        return;
      }

      const [respostaItens, respostaSaldo] = await Promise.all([
        listarItensComanda(respostaMesa.dados.comanda_atual_id),
        obterSaldoComanda(respostaMesa.dados.comanda_atual_id),
      ]);

      if (respostaItens.erro) setErro(respostaItens.erro);
      setItens(respostaItens.dados ?? []);
      setTotalConsumido(respostaSaldo.dados?.totalConsumido ?? 0);
      setCarregando(false);
      setAtualizando(false);
    },
    [mesaId]
  );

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
        <Text style={typography.h2}>Mesa {mesa ? String(mesa.numero).padStart(2, "0") : "—"}</Text>
        <Text style={typography.muted}>
          {mesa?.status === "ocupada" ? `Total consumido: ${formatarReais(totalConsumido)}` : "Mesa livre"}
        </Text>
      </View>

      {erro ? (
        <View style={styles.avisoErro}>
          <Text style={styles.textoAvisoErro}>{erro}</Text>
        </View>
      ) : null}

      <FlatList
        data={itens}
        keyExtractor={(item) => item.id}
        contentContainerStyle={styles.lista}
        refreshControl={<RefreshControl refreshing={atualizando} onRefresh={() => carregar(true)} colors={[colors.navy]} />}
        renderItem={({ item }) => <ItemComandaRow item={item} preco={item.preco_unitario} />}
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
          onPress={() => router.push(`/(app)/mesas/${mesaId}/cardapio`)}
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
