import React, { useState } from "react";
import {
  Image,
  KeyboardAvoidingView,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  View,
} from "react-native";
import { Redirect } from "expo-router";
import { useSafeAreaInsets } from "react-native-safe-area-context";
import { LoadingView } from "../components/LoadingView";
import { PrimaryButton } from "../components/PrimaryButton";
import { useAuth } from "../context/AuthContext";
import { colors, radius, spacing, typography } from "../lib/theme";

export default function Login() {
  const { estado, entrar, sair, perfil, estabelecimento, carregandoEstabelecimento } = useAuth();
  const [empresaEmail, setEmpresaEmail] = useState("");
  const [usuario, setUsuario] = useState("");
  const [senha, setSenha] = useState("");
  const [enviando, setEnviando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);
  const insets = useSafeAreaInsets();

  // Mesmo espaçamento de antes (spacing.lg) somado à área reservada do sistema (barra de status
  // em cima, barra de navegação do Android embaixo), para nada interativo ficar atrás delas.
  const areaSegura = {
    paddingTop: spacing.lg + insets.top,
    paddingBottom: spacing.lg + insets.bottom,
  };

  if (estado === "logado_com_acesso") return <Redirect href="/(app)/modulos" />;

  // Autenticado, mas sem a permissão bar_pedidos (nem proprietário) — regra explícita do app:
  // nunca deixar entrar nas telas internas, e mostrar exatamente esta mensagem. "Sair" aqui
  // encerra só a sessão deste usuário; o vínculo da empresa com o aparelho continua intacto.
  if (estado === "logado_sem_acesso") {
    return (
      <View style={[styles.container, areaSegura]}>
        <View style={styles.card}>
          <Text style={typography.h2}>Acesso não liberado</Text>
          <Text style={[typography.body, styles.mensagemBloqueio]}>
            Seu usuário não possui permissão para acessar o App Garçom.
          </Text>
          {perfil?.empresaNome ? (
            <Text style={typography.muted}>Empresa: {perfil.empresaNome}</Text>
          ) : null}
          <View style={{ height: spacing.lg }} />
          <PrimaryButton titulo="Sair" variante="secundaria" onPress={sair} />
        </View>
      </View>
    );
  }

  // Ainda lendo o vínculo deste aparelho (SecureStore) — evita mostrar por um instante o
  // formulário errado (pedindo e-mail da empresa de novo num aparelho que já está vinculado).
  if (carregandoEstabelecimento) {
    return <LoadingView mensagem="Carregando..." />;
  }

  const vinculado = estabelecimento !== null;

  const aoTocarEntrar = async () => {
    setErro(null);
    const empresaParaEnviar = vinculado ? estabelecimento!.empresaEmail : empresaEmail;
    if (!vinculado && !empresaEmail.trim()) {
      setErro("Informe o e-mail da empresa.");
      return;
    }
    if (!usuario.trim() || !senha) {
      setErro("Informe usuário e senha.");
      return;
    }
    setEnviando(true);
    const resultado = await entrar(empresaParaEnviar, usuario, senha);
    setEnviando(false);
    if (!resultado.ok) {
      setErro(resultado.mensagem ?? "Não foi possível entrar.");
    }
    // Sucesso: o próprio `estado` (AuthContext) muda sozinho para "logado_com_acesso" ou
    // "logado_sem_acesso" assim que o perfil é carregado — nenhum redirecionamento manual aqui.
  };

  return (
    // "padding" também no Android: com o app desenhado de ponta a ponta, o sistema não encolhe a
    // janela sozinho quando o teclado abre. O ScrollView permite rolar até o campo ativo e o botão
    // ENTRAR; tocar fora dos campos fecha o teclado (keyboardShouldPersistTaps="handled").
    <KeyboardAvoidingView style={styles.tela} behavior="padding">
      <ScrollView
        style={styles.tela}
        contentContainerStyle={[styles.rolagem, areaSegura]}
        keyboardShouldPersistTaps="handled"
        showsVerticalScrollIndicator={false}
      >
      <View style={styles.card}>
        <Image
          source={require("../assets/logo-florest.png")}
          style={styles.logo}
          resizeMode="contain"
        />
        <Text style={styles.titulo}>Florest Garçom</Text>
        <Text style={typography.muted}>
          {vinculado ? "Entre com seu usuário do Florest ERP" : "Entre com a conta da sua empresa no Florest ERP"}
        </Text>

        <View style={{ height: spacing.xl }} />

        {vinculado ? (
          <>
            <Text style={styles.rotulo}>Empresa</Text>
            <TextInput
              value={estabelecimento!.empresaNome ?? estabelecimento!.empresaEmail}
              editable={false}
              style={[styles.campo, styles.campoSomenteLeitura]}
            />
          </>
        ) : (
          <>
            <Text style={styles.rotulo}>E-mail da empresa</Text>
            <TextInput
              value={empresaEmail}
              onChangeText={setEmpresaEmail}
              autoCapitalize="none"
              autoComplete="email"
              keyboardType="email-address"
              placeholder="empresa@exemplo.com"
              placeholderTextColor={colors.muted}
              style={styles.campo}
            />
          </>
        )}

        <Text style={styles.rotulo}>Usuário</Text>
        <TextInput
          value={usuario}
          onChangeText={setUsuario}
          autoCapitalize="none"
          autoComplete="username"
          placeholder="seu usuário"
          placeholderTextColor={colors.muted}
          style={styles.campo}
        />

        <Text style={styles.rotulo}>Senha</Text>
        <TextInput
          value={senha}
          onChangeText={setSenha}
          secureTextEntry
          autoCapitalize="none"
          placeholder="••••••••"
          placeholderTextColor={colors.muted}
          style={styles.campo}
        />

        {erro ? <Text style={styles.erro}>{erro}</Text> : null}

        <View style={{ height: spacing.lg }} />
        <PrimaryButton titulo="ENTRAR" onPress={aoTocarEntrar} carregando={enviando} />
      </View>
      </ScrollView>
    </KeyboardAvoidingView>
  );
}

const styles = StyleSheet.create({
  tela: { flex: 1, backgroundColor: colors.navy },
  rolagem: { flexGrow: 1, alignItems: "center", justifyContent: "center", padding: spacing.lg },
  container: { flex: 1, backgroundColor: colors.navy, alignItems: "center", justifyContent: "center", padding: spacing.lg },
  card: {
    width: "100%",
    maxWidth: 420,
    backgroundColor: colors.white,
    borderRadius: radius.xl,
    padding: spacing.xl,
  },
  logo: { width: "100%", height: 64, marginBottom: spacing.md },
  titulo: { ...typography.h1, textAlign: "center" },
  rotulo: { ...typography.body, fontWeight: "600", marginBottom: spacing.xs, marginTop: spacing.md },
  campo: {
    backgroundColor: colors.bg,
    borderRadius: radius.md,
    borderWidth: 1,
    borderColor: colors.border,
    paddingHorizontal: spacing.md,
    paddingVertical: spacing.md,
    fontSize: 16,
    color: colors.text,
  },
  campoSomenteLeitura: { backgroundColor: colors.border, color: colors.muted },
  erro: { color: colors.danger, marginTop: spacing.md, textAlign: "center" },
  mensagemBloqueio: { marginTop: spacing.md, textAlign: "center" },
});
