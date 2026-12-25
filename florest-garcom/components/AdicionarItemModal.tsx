import React, { useMemo, useState } from "react";
import {
  KeyboardAvoidingView,
  Modal,
  Pressable,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from "react-native";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { colors, radius, spacing, typography } from "../lib/theme";
import type { BarProdutoCardapio } from "../types/database";
import type { EscolhaSelecionada, ItemDraft } from "../types/pedido";
import { EscolhaGrupoSeletor } from "./EscolhaGrupoSeletor";
import { PrimaryButton } from "./PrimaryButton";

export type ProdutoParaAdicionar = Pick<BarProdutoCardapio, "id" | "nome" | "preco_venda" | "tipo"> & {
  grupos: {
    id: string;
    nome: string;
    quantidade_escolhas: number;
    opcoes: { produto_id: string; nome: string }[];
  }[];
};

interface Props {
  regrasGastronomia?: Record<string, { minimo: number; maximo: number }>;
  produto: ProdutoParaAdicionar | null;
  visivel: boolean;
  onFechar: () => void;
  onAdicionar: (item: ItemDraft) => void;
}

/**
 * Modal de "adicionar produto ao pedido": quantidade, escolhas obrigatórias (quando o produto é um
 * composto do modelo de grupos) e observação. Nunca valida estoque ou destino aqui — essa é
 * responsabilidade exclusiva do backend no momento de `bar_pedido_lancar`; este modal só garante
 * que o garçom preencheu o que é estruturalmente exigido (uma opção por escolha obrigatória) antes
 * de deixar adicionar ao carrinho, para evitar um retrabalho óbvio, não como regra de segurança.
 */
export function AdicionarItemModal({ produto, visivel, onFechar, onAdicionar, regrasGastronomia }: Props) {
  const [quantidade, setQuantidade] = useState(1);
  const [observacao, setObservacao] = useState("");
  // grupoId -> produtoIds escolhidos
  const [escolhasPorGrupo, setEscolhasPorGrupo] = useState<Record<string, string[]>>({});
  const insets = useSafeAreaInsets();

  const reiniciarEFechar = () => {
    setQuantidade(1);
    setObservacao("");
    setEscolhasPorGrupo({});
    onFechar();
  };

  const alternarOpcao = (grupoId: string, quantidadeEscolhas: number, produtoId: string) => {
    setEscolhasPorGrupo((atual) => {
      const atuais = atual[grupoId] ?? [];
      const jaMarcado = atuais.includes(produtoId);
      let novos: string[];
      if (jaMarcado) {
        novos = atuais.filter((id) => id !== produtoId);
      } else if (atuais.length < quantidadeEscolhas) {
        novos = [...atuais, produtoId];
      } else {
        novos = atuais; // já atingiu o limite deste grupo
      }
      return { ...atual, [grupoId]: novos };
    });
  };

  const todasEscolhasCompletas = useMemo(() => {
    if (!produto || produto.grupos.length === 0) return true;
    return produto.grupos.every((g) => {
      const quantidade = (escolhasPorGrupo[g.id] ?? []).filter(Boolean).length;
      return quantidade >= (regrasGastronomia?.[g.id]?.minimo ?? g.quantidade_escolhas);
    });
  }, [produto, escolhasPorGrupo, regrasGastronomia]);

  if (!produto) return null;

  const confirmar = () => {
    if (!todasEscolhasCompletas) return;

    const escolhas: EscolhaSelecionada[] | undefined =
      produto.grupos.length > 0
        ? produto.grupos.flatMap((grupo) =>
            (escolhasPorGrupo[grupo.id] ?? []).filter(Boolean).map((produtoId) => {
              const opcao = grupo.opcoes.find((o) => o.produto_id === produtoId);
              return {
                grupo_id: grupo.id,
                grupo_nome: grupo.nome,
                produto_id: produtoId,
                produto_nome: opcao?.nome ?? "—",
              };
            })
          )
        : undefined;

    const item: ItemDraft = {
      chaveLocal: `${produto.id}-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`,
      bar_produto_id: produto.id,
      produto_nome: produto.nome,
      preco_unitario: produto.preco_venda,
      quantidade,
      observacao: observacao.trim() || null,
      tipo: produto.tipo,
      escolhas,
    };
    onAdicionar(item);
    reiniciarEFechar();
  };

  return (
    <Modal visible={visivel} animationType="slide" transparent onRequestClose={reiniciarEFechar}>
      {/* Layout apenas: a folha sobe junto com o teclado (campo Observação) e os botões ficam
          acima da barra de navegação do Android. */}
      <KeyboardAvoidingView style={styles.fundo} behavior="padding">
        <View style={styles.folha}>
          <ScrollView
            contentContainerStyle={[styles.conteudo, { paddingBottom: spacing.xxl + insets.bottom }]}
            keyboardShouldPersistTaps="handled"
          >
            <Text style={typography.h2}>{produto.nome}</Text>

            <View style={styles.linhaQuantidade}>
              <Text style={typography.body}>Quantidade</Text>
              <View style={styles.stepper}>
                <Pressable
                  style={styles.stepperBotao}
                  onPress={() => setQuantidade((q) => Math.max(1, q - 1))}
                >
                  <Text style={styles.stepperTexto}>−</Text>
                </Pressable>
                <Text style={styles.stepperValor}>{quantidade}</Text>
                <Pressable style={styles.stepperBotao} onPress={() => setQuantidade((q) => Math.min(999, q + 1))}>
                  <Text style={styles.stepperTexto}>+</Text>
                </Pressable>
              </View>
            </View>

            {produto.grupos.map((grupo) => {
              const escolhidos = escolhasPorGrupo[grupo.id] ?? [];
              if (!regrasGastronomia) return (
                <EscolhaGrupoSeletor key={grupo.id} grupo={grupo} selecionados={escolhidos}
                  onAlternar={(produtoId) => alternarOpcao(grupo.id, grupo.quantidade_escolhas, produtoId)} />
              );

              const limite = regrasGastronomia[grupo.id]?.maximo ?? grupo.quantidade_escolhas;
              return Array.from({ length: limite }, (_, posicao) => (
                <EscolhaGrupoSeletor key={`${grupo.id}-${posicao}`}
                  grupo={{ ...grupo, nome: limite === 1 ? grupo.nome : `${grupo.nome} · Opção ${posicao + 1}`, quantidade_escolhas: 1 }}
                  selecionados={escolhidos[posicao] ? [escolhidos[posicao]] : []}
                  onAlternar={(id) => setEscolhasPorGrupo((atuais) => {
                    const valores = [...(atuais[grupo.id] ?? [])];
                    valores[posicao] = valores[posicao] === id ? "" : id;
                    return { ...atuais, [grupo.id]: valores };
                  })} />
              ));
            })}

            <Text style={[typography.body, styles.rotuloObservacao]}>Observação (opcional)</Text>
            <TextInput
              value={observacao}
              onChangeText={setObservacao}
              placeholder='Ex.: "Sem cebola", "Carne bem passada"'
              placeholderTextColor={colors.muted}
              style={styles.campoObservacao}
              multiline
            />

            <View style={styles.botoes}>
              <PrimaryButton titulo="Cancelar" variante="secundaria" onPress={reiniciarEFechar} />
              <View style={{ height: spacing.sm }} />
              <PrimaryButton
                titulo="Adicionar ao pedido"
                onPress={confirmar}
                desabilitado={!todasEscolhasCompletas}
              />
            </View>
          </ScrollView>
        </View>
      </KeyboardAvoidingView>
    </Modal>
  );
}

const styles = StyleSheet.create({
  fundo: { flex: 1, backgroundColor: "rgba(11,42,77,0.4)", justifyContent: "flex-end" },
  folha: {
    backgroundColor: colors.bg,
    borderTopLeftRadius: radius.xl,
    borderTopRightRadius: radius.xl,
    maxHeight: "88%",
  },
  conteudo: { padding: spacing.lg, paddingBottom: spacing.xxl },
  linhaQuantidade: {
    flexDirection: "row",
    alignItems: "center",
    justifyContent: "space-between",
    marginVertical: spacing.lg,
  },
  stepper: { flexDirection: "row", alignItems: "center" },
  stepperBotao: {
    width: 44,
    height: 44,
    borderRadius: radius.md,
    backgroundColor: colors.white,
    borderWidth: 1,
    borderColor: colors.border,
    alignItems: "center",
    justifyContent: "center",
  },
  stepperTexto: { fontSize: 22, fontWeight: "700", color: colors.navy },
  stepperValor: { minWidth: 40, textAlign: "center", fontSize: 18, fontWeight: "700", color: colors.text },
  rotuloObservacao: { marginTop: spacing.sm, marginBottom: spacing.xs },
  campoObservacao: {
    backgroundColor: colors.white,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.border,
    padding: spacing.md,
    minHeight: 64,
    textAlignVertical: "top",
    color: colors.text,
  },
  botoes: { marginTop: spacing.xl },
});
