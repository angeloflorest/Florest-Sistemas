import React, { useCallback, useRef, useState } from "react";
import { FlatList, RefreshControl, StyleSheet, Text, View } from "react-native";
import { router, useFocusEffect } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { MesaCard } from "../../../components/MesaCard";
import { EmptyState } from "../../../components/EmptyState";
import { LoadingView } from "../../../components/LoadingView";
import { PrimaryButton } from "../../../components/PrimaryButton";
import { useAuth } from "../../../context/AuthContext";
import { carregarGastronomia, carregarPedidoPendente, confirmarPedidoGastronomia, mensagemGastronomia,
  type ContextoGastronomia, type LancamentoGastronomia } from "../../../services/gastronomia";
import { colors, spacing, typography } from "../../../lib/theme";

const COLUNAS = 2;

export default function MesasGastronomia() {
  const { perfil, sair } = useAuth();
  const usuario = perfil!.userId;
  const insets = useSafeAreaInsets();
  const [contexto, setContexto] = useState<ContextoGastronomia>();
  const [pendente, setPendente] = useState<LancamentoGastronomia>();
  const [atualizando, setAtualizando] = useState(true);
  const [carregando, setCarregando] = useState(true);
  const [erro, setErro] = useState("");
  const trava = useRef(false);

  const recarregar = useCallback(async () => {
    setAtualizando(true);
    setErro("");
    try {
      setPendente(await carregarPedidoPendente(usuario));
      setContexto(await carregarGastronomia(true));
    } catch (falha) {
      setErro(mensagemGastronomia(falha));
    } finally {
      setCarregando(false);
      setAtualizando(false);
    }
  }, [usuario]);

  useFocusEffect(useCallback(() => { void recarregar(); }, [recarregar]));
  const mesas = contexto?.mesas ?? [];
  const ocupadas = new Set(contexto?.atendimentos.filter((a) =>
    a.tipo === "mesa" && a.estado === "aberto").map((a) => a.mesa_id));

  const confirmarPendente = async () => {
    if (!pendente || trava.current) return;
    trava.current = true;
    setAtualizando(true);
    try {
      await confirmarPedidoGastronomia(usuario, pendente);
      await recarregar();
    } catch (falha) {
      setPendente(await carregarPedidoPendente(usuario));
      setErro(mensagemGastronomia(falha));
      setAtualizando(false);
    } finally {
      trava.current = false;
    }
  };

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

      {pendente ? (
        <View style={styles.avisoErro}>
          <Text style={typography.body}>Há um pedido aguardando confirmação.</Text>
          <PrimaryButton titulo="Confirmar pedido pendente" carregando={atualizando}
            onPress={() => void confirmarPendente()} />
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
        renderItem={({ item }) => (
          <MesaCard mesa={{ numero: item.numero, status: ocupadas.has(item.id) ? "ocupada" : "livre" }}
            onPress={() => {
              if (!pendente) router.push(`/(app)/gastronomia/${item.id}`);
            }} />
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
