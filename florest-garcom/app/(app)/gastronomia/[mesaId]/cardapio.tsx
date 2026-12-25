import React, { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { Alert, FlatList, StyleSheet, Text, TextInput, View } from "react-native";
import { router, useFocusEffect, useLocalSearchParams } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { randomUUID } from "expo-crypto";
import { AdicionarItemModal, type ProdutoParaAdicionar } from "../../../../components/AdicionarItemModal";
import { CarrinhoItemRow } from "../../../../components/CarrinhoItemRow";
import { EmptyState } from "../../../../components/EmptyState";
import { LoadingView } from "../../../../components/LoadingView";
import { ProdutoListItem } from "../../../../components/ProdutoListItem";
import { PrimaryButton } from "../../../../components/PrimaryButton";
import { useCarrinho } from "../../../../context/CarrinhoContext";
import { useKeyboardInset } from "../../../../hooks/useKeyboardInset";
import { useAuth } from "../../../../context/AuthContext";
import { carregarGastronomia, carregarPedidoPendente, confirmarPedidoGastronomia, consultarMesaGastronomia,
  mensagemGastronomia, type ContextoGastronomia, type LancamentoGastronomia } from "../../../../services/gastronomia";
import { colors, spacing, typography } from "../../../../lib/theme";
type Produto = ProdutoParaAdicionar & { codigo?: string; gtin?: string };
type Mesa = Awaited<ReturnType<typeof consultarMesaGastronomia>>;
const semRegras: NonNullable<NonNullable<NonNullable<NonNullable<ContextoGastronomia["configuracao"]>["opcoes"]>["cardapio"]>["regras_grupos"]> = {};

function formatarReais(valor: number): string {
  return valor.toLocaleString("pt-BR", { style: "currency", currency: "BRL" });
}

export default function CardapioGastronomia() {
  const { mesaId } = useLocalSearchParams<{ mesaId: string }>();
  const { obterCarrinho, adicionarItem, removerItem, limparCarrinho, totalCarrinho } = useCarrinho();
  const { perfil } = useAuth();
  const usuario = perfil!.userId;
  const chaveCarrinho = `gastronomia:${usuario}:${mesaId}`;
  const [enviando, setEnviando] = useState(false);
  const [mesa, setMesa] = useState<Mesa>();
  const [pendente, setPendente] = useState<LancamentoGastronomia>();
  const [regras, setRegras] = useState(semRegras);
  const trava = useRef(false);
  const insets = useSafeAreaInsets();
  const { ref: tecladoRef, onLayout: tecladoLayout, inset: tecladoInset } = useKeyboardInset();

  const [cardapio, setCardapio] = useState<Produto[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [erroCarregamento, setErroCarregamento] = useState<string | null>(null);
  const [busca, setBusca] = useState("");
  const [produtoSelecionado, setProdutoSelecionado] = useState<Produto | null>(null);
  const [erroEnvio, setErroEnvio] = useState<string | null>(null);

  const buscaInputRef = useRef<TextInput>(null);

  useEffect(() => {
    let ativa = true;
    Promise.all([carregarGastronomia(), consultarMesaGastronomia(mesaId), carregarPedidoPendente(usuario)])
      .then(([contexto, novaMesa, pedido]) => {
        if (!ativa) return;
        setMesa(novaMesa);
        setPendente(pedido);
        setRegras(contexto.configuracao?.opcoes?.cardapio?.regras_grupos ?? semRegras);
        setCardapio(contexto.catalogo.flatMap((p): Produto[] => p.ativo_cardapio && p.bar_produto_id ? [{
          id: p.bar_produto_id, nome: p.nome, codigo: p.codigo, gtin: p.gtin, preco_venda: Number(p.preco_venda),
          tipo: p.grupos?.length ? "composto" : "simples",
          grupos: (p.grupos ?? []).map((g) => ({
            ...g, opcoes: (g.opcoes ?? []).filter((o) => o.disponivel !== false),
          })),
        }] : []));
      }).catch((falha: unknown) => {
        if (ativa) setErroCarregamento(mensagemGastronomia(falha));
      }).finally(() => {
        if (ativa) setCarregando(false);
      });
    return () => { ativa = false; };
  }, [mesaId, usuario]);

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
    return cardapio.filter((p) => [p.nome, p.codigo, p.gtin].some((campo) => campo?.toLowerCase().includes(termo)));
  }, [cardapio, busca]);

  if (!mesaId) return null;

  const carrinho = obterCarrinho(chaveCarrinho);
  const total = totalCarrinho(chaveCarrinho);

  /** Limpa a busca e devolve o foco ao campo — pronto para procurar o próximo produto, sem precisar
   * tocar ou rolar a tela de novo. */
  const prepararProximaBusca = () => {
    setBusca("");
    setTimeout(() => buscaInputRef.current?.focus(), 50);
  };

  // Todos os produtos passam pelo mesmo modal: quantidade, observação e escolhas.
  // Não juntar linhas iguais: cada observação pertence à sua própria linha.
  const aoTocarResultado = (produto: Produto) => {
    setProdutoSelecionado(produto);
  };

  const aoLancarPedido = async () => {
    if ((!pendente && (!mesa || carrinho.length === 0)) || trava.current) return;
    trava.current = true;
    setEnviando(true);
    setErroEnvio(null);
    const atendimento = mesa?.atendimento;
    const itens = carrinho.map((item) => ({
      bar_produto_id: item.bar_produto_id, quantidade: item.quantidade, observacao: item.observacao ?? "",
      escolhas: (item.escolhas ?? []).map(({ grupo_id, produto_id }) => ({ grupo_id, produto_id })),
    }));
    const pedido: LancamentoGastronomia = pendente ?? {
      chave: randomUUID(),
      acao: atendimento ? "adicionar" : "mesa_lancar",
      dados: atendimento
        ? { id: atendimento.id, versao: atendimento.versao, itens }
        : { mesa_id: mesaId, itens },
    };
    try {
      await confirmarPedidoGastronomia(usuario, pedido);
      setPendente(undefined);
      limparCarrinho(chaveCarrinho);
      Alert.alert("Pedido lançado com sucesso.", undefined, [
        { text: "OK", onPress: () => router.dismissTo("/(app)/gastronomia") },
      ]);
    } catch (falha) {
      setErroEnvio(mensagemGastronomia(falha));
      try {
        const salvo = await carregarPedidoPendente(usuario);
        setPendente(salvo);
        if (!salvo) setMesa(await consultarMesaGastronomia(mesaId));
      } catch {
        setErroEnvio("Volte à lista de mesas e atualize antes de tentar novamente.");
        setMesa(undefined);
      }
    } finally {
      trava.current = false;
      setEnviando(false);
    }
  };

  if (carregando) return <LoadingView mensagem="Carregando cardápio..." />;
  if (pendente) return (
    <View style={[styles.container, styles.rodape]}>
      <Text style={typography.body}>Há um pedido aguardando confirmação.</Text>
      {erroEnvio ? <Text style={styles.textoAvisoErro}>{erroEnvio}</Text> : null}
      <PrimaryButton titulo="Confirmar pedido pendente" onPress={aoLancarPedido} carregando={enviando} />
    </View>
  );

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
            <CarrinhoItemRow item={item} onRemover={() => removerItem(chaveCarrinho, item.chaveLocal)} />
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
        regrasGastronomia={regras}
        visivel={produtoSelecionado != null}
        onFechar={() => setProdutoSelecionado(null)}
        onAdicionar={(item) => {
          adicionarItem(chaveCarrinho, item);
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
          desabilitado={!mesa || carrinho.length === 0}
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
