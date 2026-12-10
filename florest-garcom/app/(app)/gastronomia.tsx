import AsyncStorage from "@react-native-async-storage/async-storage";
import { randomUUID } from "expo-crypto";
import { useCallback, useEffect, useRef, useState } from "react";
import { BackHandler, Pressable, ScrollView, StyleSheet, Text, TextInput, View } from "react-native";
import { PrimaryButton } from "../../components/PrimaryButton";
import { useAuth } from "../../context/AuthContext";
import { colors, radius, spacing, typography } from "../../lib/theme";
import {
  carregarGastronomia, consultarMesaGastronomia, ErroGastronomia, lancarGastronomia,
  type ContextoGastronomia, type LancamentoGastronomia, type ProdutoGastronomia,
} from "../../services/gastronomia";

const moeda = new Intl.NumberFormat("pt-BR", { style: "currency", currency: "BRL" });
const mensagem = (erro: unknown) => erro instanceof Error ? erro.message : "Não foi possível concluir a operação.";
type Mesa = Awaited<ReturnType<typeof consultarMesaGastronomia>>;
type Item = LancamentoGastronomia["dados"]["itens"][number] & { nome: string };

export default function Gastronomia() {
  const { perfil, sair } = useAuth();
  const armazenamento = `gastronomia:pendente:${perfil?.userId}`;
  const [contexto, setContexto] = useState<ContextoGastronomia>();
  const [mesa, setMesa] = useState<Mesa>();
  const [pendente, setPendente] = useState<LancamentoGastronomia>();
  const [carrinho, setCarrinho] = useState<Item[]>([]);
  const [busca, setBusca] = useState("");
  const [produto, setProduto] = useState<ProdutoGastronomia>();
  const [quantidade, setQuantidade] = useState("1");
  const [observacao, setObservacao] = useState("");
  const [opcoes, setOpcoes] = useState<Record<string, (string | null)[]>>({});
  const [ocupado, setOcupado] = useState(true);
  const [erro, setErro] = useState("");
  const [aviso, setAviso] = useState("");
  const trava = useRef(false);

  const executar = useCallback(async (operacao: () => Promise<void>) => {
    if (trava.current) return;
    trava.current = true;
    setOcupado(true);
    setErro("");
    try { await operacao(); } catch (falha) { setErro(mensagem(falha)); }
    finally { trava.current = false; setOcupado(false); }
  }, []);

  const carregar = useCallback(() => executar(async () => {
    const salvo = await AsyncStorage.getItem(armazenamento);
    setPendente(salvo ? JSON.parse(salvo) as LancamentoGastronomia : undefined);
    setContexto(await carregarGastronomia());
  }), [armazenamento, executar]);

  useEffect(() => {
    let ativa = true;
    AsyncStorage.getItem(armazenamento).then(async (salvo) => {
      if (!ativa) return;
      setPendente(salvo ? JSON.parse(salvo) as LancamentoGastronomia : undefined);
      const novo = await carregarGastronomia();
      if (ativa) setContexto(novo);
    }).catch((falha: unknown) => {
      if (ativa) setErro(mensagem(falha));
    }).finally(() => {
      if (ativa) setOcupado(false);
    });
    return () => { ativa = false; };
  }, [armazenamento]);

  const voltarMesa = useCallback(() => {
    if (!mesa || ocupado || pendente || carrinho.length || produto) return false;
    setMesa(undefined);
    setBusca("");
    setErro("");
    setAviso("");
    void carregar();
    return true;
  }, [mesa, ocupado, pendente, carrinho.length, produto, carregar]);

  useEffect(() => {
    const retorno = BackHandler.addEventListener("hardwareBackPress", voltarMesa);
    return () => retorno.remove();
  }, [voltarMesa]);

  const enviar = (pedido: LancamentoGastronomia) => executar(async () => {
    setAviso("");
    await AsyncStorage.setItem(armazenamento, JSON.stringify(pedido));
    setPendente(pedido);
    try {
      await lancarGastronomia(pedido);
    } catch (falha) {
      if (falha instanceof ErroGastronomia && falha.confirmado) {
        await AsyncStorage.removeItem(armazenamento);
        setPendente(undefined);
        if (mesa) {
          try { setMesa(await consultarMesaGastronomia(mesa.mesa.id)); }
          catch { setMesa(undefined); setCarrinho([]); }
        }
      }
      throw falha;
    }
    await AsyncStorage.removeItem(armazenamento);
    setPendente(undefined);
    setCarrinho([]);
    setAviso("Pedido lançado.");
    if (mesa) {
      try { setMesa(await consultarMesaGastronomia(mesa.mesa.id)); }
      catch (falha) { setMesa(undefined); throw falha; }
    } else {
      setContexto(await carregarGastronomia());
    }
  });

  const regras = contexto?.configuracao?.opcoes?.cardapio?.regras_grupos;
  const grupos = produto?.grupos ?? [];
  const quantidadeNumerica = Number(quantidade.replace(",", "."));
  const itemValido = Number.isFinite(quantidadeNumerica) && quantidadeNumerica > 0 &&
    grupos.every((grupo) => (opcoes[grupo.id] ?? []).filter(Boolean).length >=
      (regras?.[grupo.id]?.minimo ?? grupo.quantidade_escolhas));
  const termo = busca.trim().toLocaleLowerCase("pt-BR");
  const produtos = (contexto?.catalogo ?? []).filter((p) => p.ativo_cardapio && p.bar_produto_id &&
    [p.nome, p.codigo, p.gtin].some((v) => v?.toLocaleLowerCase("pt-BR").includes(termo)));

  return (
    <ScrollView contentContainerStyle={estilos.conteudo} keyboardShouldPersistTaps="handled">
      {!!erro && <Text accessibilityRole="alert" style={estilos.erro}>{erro}</Text>}
      {!!aviso && <Text accessibilityRole="alert" style={typography.body}>{aviso}</Text>}
      {pendente ? (
        <>
          <Text style={typography.body}>Há um lançamento aguardando confirmação. Reenvie para consultar o mesmo pedido sem duplicá-lo.</Text>
          <PrimaryButton titulo="Confirmar pedido pendente" carregando={ocupado} onPress={() => void enviar(pendente)} />
        </>
      ) : !mesa ? (
        <>
          <PrimaryButton titulo="Atualizar mesas" variante="secundaria" carregando={ocupado} onPress={() => void carregar()} />
          {contexto?.mesas.map((m) => (
            <PrimaryButton key={m.id} variante="secundaria" desabilitado={ocupado}
              titulo={`Mesa ${m.numero} · ${contexto.atendimentos.some((a) =>
                a.tipo === "mesa" && a.mesa_id === m.id && a.estado === "aberto") ? "Em atendimento" : "Livre"}`}
              onPress={() => void executar(async () => {
                setAviso("");
                setMesa(await consultarMesaGastronomia(m.id));
              })} />
          ))}
          {contexto && !contexto.mesas.length && <Text style={typography.body}>Nenhuma mesa configurada na Gastronomia.</Text>}
          <PrimaryButton titulo="Sair" variante="secundaria" desabilitado={ocupado} onPress={() => void sair()} />
        </>
      ) : (
        <>
          <Text style={typography.h1}>Mesa {mesa.mesa.numero}</Text>
          <PrimaryButton titulo="Voltar às mesas" variante="secundaria" onPress={voltarMesa}
            desabilitado={ocupado || !!produto || carrinho.length > 0} />
          <Text style={typography.h2}>Consumo da mesa</Text>
          {mesa.atendimento?.itens.map((item) => (
            <Text key={item.id} style={typography.body}>
              {item.quantidade} × {item.snapshot.produto_nome}{item.cancelado ? " · Cancelado" : ""}
            </Text>
          ))}
          <Text style={typography.body}>Total {moeda.format(mesa.atendimento?.total ?? 0)}</Text>
          <Text style={typography.h2}>Lançar produtos</Text>
          {!produto ? (
            <>
              <TextInput accessibilityLabel="Buscar produto" placeholder="Buscar produto" value={busca}
                editable={!ocupado} onChangeText={setBusca} style={estilos.campo} />
              {produtos.slice(0, 30).map((p) => (
                <PrimaryButton key={p.id} variante="secundaria" desabilitado={ocupado}
                  titulo={`${p.nome} · ${moeda.format(p.preco_venda)}`} onPress={() => {
                    setProduto(p); setQuantidade("1"); setObservacao(""); setOpcoes({});
                  }} />
              ))}
              {produtos.length > 30 && <Text style={typography.muted}>Use a busca para ver mais produtos.</Text>}
              {produtos.length === 0 && <Text style={typography.body}>Nenhum produto encontrado.</Text>}
            </>
          ) : (
            <>
              <Text style={typography.h3}>{produto.nome}</Text>
              <TextInput accessibilityLabel="Quantidade" keyboardType="decimal-pad" value={quantidade}
                onChangeText={setQuantidade} style={estilos.campo} />
              <TextInput accessibilityLabel="Observação" placeholder="Observação" value={observacao}
                onChangeText={setObservacao} style={estilos.campo} />
              {grupos.map((g) => (
                <View key={g.id} style={estilos.grupo}>
                  <Text style={typography.h3}>{g.nome} · {regras?.[g.id]?.minimo ?? g.quantidade_escolhas} a {regras?.[g.id]?.maximo ?? g.quantidade_escolhas}</Text>
                  {Array.from({ length: regras?.[g.id]?.maximo ?? g.quantidade_escolhas }, (_, indice) => (
                    <View key={indice} style={estilos.grupo}>
                      <Text style={typography.muted}>Opção {indice + 1}</Text>
                      {(g.opcoes ?? []).filter((o) => o.disponivel !== false).map((o) => {
                        const marcado = opcoes[g.id]?.[indice] === o.produto_id;
                        return <Pressable key={o.produto_id} accessibilityRole="radio" accessibilityState={{ checked: marcado }}
                          style={[estilos.opcao, marcado && estilos.marcado]} onPress={() => setOpcoes((atuais) => {
                            const valores = [...(atuais[g.id] ?? [])];
                            valores[indice] = marcado ? null : o.produto_id;
                            return { ...atuais, [g.id]: valores };
                          })}><Text style={typography.body}>{o.nome}</Text></Pressable>;
                      })}
                    </View>
                  ))}
                </View>
              ))}
              <PrimaryButton titulo="Adicionar ao pedido" desabilitado={!itemValido} onPress={() => {
                if (!produto.bar_produto_id) return;
                const item = {
                  nome: produto.nome, bar_produto_id: produto.bar_produto_id, quantidade: quantidadeNumerica,
                  observacao: observacao.trim(),
                  escolhas: grupos.flatMap((g) => (opcoes[g.id] ?? []).flatMap((id) =>
                    id ? [{ grupo_id: g.id, produto_id: id }] : [])),
                };
                setCarrinho((atual) => [...atual, item]);
                setProduto(undefined);
              }} />
              <PrimaryButton titulo="Cancelar seleção" variante="secundaria" onPress={() => setProduto(undefined)} />
            </>
          )}
          {carrinho.length > 0 && (
            <>
              <Text style={typography.h2}>Pedido para enviar</Text>
              {carrinho.map((item, i) => (
                <PrimaryButton key={i} variante="secundaria" desabilitado={ocupado}
                  titulo={`Remover ${item.quantidade} × ${item.nome}`}
                  onPress={() => setCarrinho((atual) => atual.filter((_, indice) => indice !== i))} />
              ))}
              <PrimaryButton titulo="Enviar pedido" carregando={ocupado} desabilitado={!!produto} onPress={() => {
                const itens = carrinho.map(({ bar_produto_id, quantidade, observacao, escolhas }) =>
                  ({ bar_produto_id, quantidade, observacao, escolhas }));
                const a = mesa.atendimento;
                void enviar({
                  chave: randomUUID(), acao: a ? "adicionar" : "mesa_lancar",
                  dados: a ? { id: a.id, versao: a.versao, itens } : { mesa_id: mesa.mesa.id, itens },
                });
              }} />
            </>
          )}
        </>
      )}
    </ScrollView>
  );
}

const estilos = StyleSheet.create({
  conteudo: { padding: spacing.lg, gap: spacing.md, backgroundColor: colors.bg, flexGrow: 1 },
  campo: { borderColor: colors.border, borderWidth: 1, borderRadius: radius.md,
    backgroundColor: colors.white, color: colors.text, padding: spacing.md, minHeight: 48 },
  erro: { color: colors.danger, fontWeight: "600" },
  grupo: { gap: spacing.sm },
  opcao: { borderColor: colors.border, borderWidth: 1, borderRadius: radius.sm, padding: spacing.sm },
  marcado: { backgroundColor: colors.blueLight, borderColor: colors.blue },
});
