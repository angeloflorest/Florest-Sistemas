import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Alert, FlatList, StyleSheet, Text, TextInput, View } from "react-native";
import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { AdicionarItemModal } from "../../../../components/AdicionarItemModal";
import { CarrinhoItemRow } from "../../../../components/CarrinhoItemRow";
import { EmptyState } from "../../../../components/EmptyState";
import { LoadingView } from "../../../../components/LoadingView";
import { ProdutoListItem } from "../../../../components/ProdutoListItem";
import { PrimaryButton } from "../../../../components/PrimaryButton";
import { useCarrinho } from "../../../../context/CarrinhoContext";
import { useKeyboardInset } from "../../../../hooks/useKeyboardInset";
import { useLancarPedido } from "../../../../hooks/useLancarPedido";
import { listarCardapio } from "../../../../services/bar";
import { colors, spacing, typography } from "../../../../lib/theme";
import type { BarProdutoCardapio } from "../../../../types/database";

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export default function Cardapio() {
  const { mesaId } = useLocalSearchParams<{ mesaId: string }>();
  const { obterCarrinho, adicionarItem, removerItem, limparCarrinho, totalCarrinho } = useCarrinho();
  const { enviar, enviando } = useLancarPedido();
  const insets = useSafeAreaInsets();
  const { ref: tecladoRef, onLayout: tecladoLayout, inset: tecladoInset } = useKeyboardInset();

  const [cardapio, setCardapio] = useState<BarProdutoCardapio[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [erroCarregamento, setErroCarregamento] = useState<string | null>(null);
  const [busca, setBusca] = useState("");
  const [produtoSelecionado, setProdutoSelecionado] = useState<BarProdutoCardapio | null>(null);
  const [erroEnvio, setErroEnvio] = useState<string | null>(null);

  const buscaInputRef = useRef<TextInput>(null);

  useEffect(() => {
    (async () => {
      const { dados, erro } = await listarCardapio();
      if (erro) setErroCarregamento(erro);
      setCardapio(dados ?? []);
      setCarregando(false);
    })();
  }, []);

  // Foco automático no campo de busca sempre que esta tela ganha foco — o garçom já pode digitar
  // sem precisar tocar no campo primeiro. O pequeno atraso evita que o pedido de foco se perca na
  // animação de transição de entrada da tela (comum no Android logo após a navegação).
  useFocusEffect(
    useCallback(() => {
      const temporizador = setTimeout(() => buscaInputRef.current?.focus(), 250);
      return () => clearTimeout(temporizador);
    }, [])
  );

  // Só pesquisa com o campo preenchido — o cardápio inteiro nunca é listado de uma vez (pedido
  // explícito: mais rápido para o garçom achar o produto certo numa lista grande). Comparação
  // parcial e sem diferenciar maiúsculas/minúsculas, exatamente como a busca já funcionava.
  const resultados = useMemo(() => {
    const termo = busca.trim().toLowerCase();
    if (!termo) return [];
    return cardapio.filter((p) => p.nome.toLowerCase().includes(termo));
  }, [cardapio, busca]);

  if (!mesaId) return null;

  const carrinho = obterCarrinho(mesaId);
  const total = totalCarrinho(mesaId);

  /** Limpa a busca e devolve o foco ao campo — pronto para procurar o próximo produto, sem precisar
   * tocar ou rolar a tela de novo. */
  const prepararProximaBusca = () => {
    setBusca("");
    setTimeout(() => buscaInputRef.current?.focus(), 50);
  };

  // Todos os produtos passam pelo mesmo modal: quantidade, observação e escolhas.
  // Não juntar linhas iguais: cada observação pertence à sua própria linha.
  const aoTocarResultado = (produto: BarProdutoCardapio) => {
    setProdutoSelecionado(produto);
  };

  const aoLancarPedido = async () => {
    if (carrinho.length === 0) return;
    setErroEnvio(null);
    const resultado = await enviar(mesaId, carrinho);
    if (!resultado.ok) {
      setErroEnvio(resultado.mensagem ?? "Não foi possível lançar o pedido.");
      return;
    }
    limparCarrinho(mesaId);
    Alert.alert("Pedido lançado com sucesso.", undefined, [
      { text: "OK", onPress: () => router.replace("/(app)/mesas") },
    ]);
  };

  if (carregando) return <LoadingView mensagem="Carregando cardápio..." />;

  // Layout apenas: com o teclado aberto, o container ganha um espaço embaixo do tamanho da parte
  // coberta, e o rodapé (total + LANÇAR PEDIDO) sobe para cima do teclado. Com o teclado fechado,
  // o rodapé respeita a barra de navegação do Android (insets.bottom).
  const tecladoAberto = tecladoInset > 0;

  return (
    <View
      ref={tecladoRef}
      onLayout={tecladoLayout}
      style={[styles.container, { paddingBottom: tecladoInset }]}
    >
      <View style={styles.buscaContainer}>
        <TextInput
          ref={buscaInputRef}
          value={busca}
          onChangeText={setBusca}
          autoFocus
          placeholder="Buscar produto..."
          placeholderTextColor={colors.muted}
          style={styles.campoBusca}
          returnKeyType="search"
        />
      </View>

      {erroCarregamento ? (
        <View style={styles.avisoErro}>
          <Text style={styles.textoAvisoErro}>{erroCarregamento}</Text>
        </View>
      ) : null}

      {busca.trim().length > 0 ? (
        <View style={styles.resultadosContainer}>
          <FlatList
            data={resultados}
            keyExtractor={(item) => item.id}
            keyboardShouldPersistTaps="handled"
            contentContainerStyle={styles.resultadosConteudo}
            renderItem={({ item }) => (
              <ProdutoListItem produto={item} onPress={() => aoTocarResultado(item)} />
            )}
            ListEmptyComponent={
              <EmptyState titulo="Nenhum produto encontrado" descricao="Tente buscar por outro nome." />
            }
          />
        </View>
      ) : (
        <Text style={styles.dicaBusca}>Digite para buscar um produto.</Text>
      )}

      <View style={styles.carrinhoContainer}>
        <Text style={[typography.h3, styles.tituloCarrinho]}>Pedido atual</Text>
        <FlatList
          data={carrinho}
          keyExtractor={(item) => item.chaveLocal}
          keyboardShouldPersistTaps="handled"
          contentContainerStyle={styles.carrinhoConteudo}
          renderItem={({ item }) => (
            <CarrinhoItemRow item={item} onRemover={() => removerItem(mesaId, item.chaveLocal)} />
          )}
          ListEmptyComponent={
            <EmptyState
              titulo="Nenhum item ainda"
              descricao="Busque um produto acima para adicionar ao pedido."
            />
          }
        />
      </View>

      <AdicionarItemModal
        produto={produtoSelecionado}
        visivel={produtoSelecionado != null}
        onFechar={() => setProdutoSelecionado(null)}
        onAdicionar={(item) => {
          adicionarItem(mesaId, item);
          prepararProximaBusca();
        }}
      />

      <View
        style={[styles.rodape, { paddingBottom: spacing.lg + (tecladoAberto ? 0 : insets.bottom) }]}
      >
        {erroEnvio ? <Text style={styles.textoAvisoErro}>{erroEnvio}</Text> : null}
        {carrinho.length > 0 ? (
          <Text style={styles.totalRodape}>Total do pedido: {formatarReais(total)}</Text>
        ) : null}
        <PrimaryButton
          titulo="LANÇAR PEDIDO"
          onPress={aoLancarPedido}
          desabilitado={carrinho.length === 0}
          carregando={enviando}
        />
      </View>
    </View>
  );
}

const styles = StyleSheet.create({
  container: { flex: 1, backgroundColor: colors.bg },
  buscaContainer: { padding: spacing.lg, paddingBottom: spacing.sm },
  campoBusca: {
    backgroundColor: colors.white,
    borderRadius: 12,
    borderWidth: 1,
    borderColor: colors.border,
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.md,
    fontSize: 16,
    color: colors.text,
  },
  dicaBusca: {
    ...typography.muted,
    paddingHorizontal: spacing.lg,
    paddingBottom: spacing.sm,
  },
  avisoErro: { backgroundColor: colors.dangerSoft, marginHorizontal: spacing.lg, borderRadius: 12, padding: spacing.md, marginBottom: spacing.sm },
  textoAvisoErro: { color: colors.danger, marginBottom: spacing.sm },
  // Seletor de resultados compacto: altura limitada e com rolagem própria, para nunca tomar a tela
  // inteira — fica sempre logo abaixo da busca, e o "Pedido atual" continua visível junto dele.
  resultadosContainer: {
    maxHeight: 260,
    marginHorizontal: spacing.lg,
    marginBottom: spacing.sm,
    backgroundColor: colors.white,
    borderRadius: 12,
    borderWidth: 1,
    borderColor: colors.border,
  },
  resultadosConteudo: { padding: spacing.sm },
  carrinhoContainer: { flex: 1, paddingTop: spacing.sm },
  tituloCarrinho: { paddingHorizontal: spacing.lg, marginBottom: spacing.sm },
  carrinhoConteudo: { paddingHorizontal: spacing.lg, flexGrow: 1 },
  rodape: { padding: spacing.lg, backgroundColor: colors.bg, borderTopWidth: 1, borderTopColor: colors.border },
  totalRodape: { ...typography.h3, textAlign: "center", marginBottom: spacing.sm },
});
