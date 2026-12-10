import React from "react";
import { Redirect, Stack, usePathname } from "expo-router";
import { LoadingView } from "../../components/LoadingView";
import { useAuth } from "../../context/AuthContext";
import { temAcessoAoBar, temAcessoAGastronomia } from "../../services/auth";
import { colors } from "../../lib/theme";

export default function AppLayout() {
  const { estado, perfil } = useAuth();
  const rota = usePathname().split("/")[1];

  if (estado === "carregando") return <LoadingView mensagem="Carregando..." />;
  if (estado !== "logado_com_acesso") return <Redirect href="/login" />;

  if ((rota === "mesas" && !temAcessoAoBar(perfil)) ||
      (rota === "gastronomia" && !temAcessoAGastronomia(perfil))) {
    return <Redirect href="/(app)/modulos" />;
  }

  return (
    <Stack
      screenOptions={{
        headerStyle: { backgroundColor: colors.navy },
        headerTintColor: colors.white,
        headerTitleStyle: { fontWeight: "700" },
      }}
    >
      <Stack.Screen name="modulos" options={{ title: "Florest Garçom", headerBackVisible: false }} />
      <Stack.Screen name="gastronomia/index" options={{ title: "Mesas" }} />
      <Stack.Screen name="gastronomia/[mesaId]/index" options={{ title: "Mesa" }} />
      <Stack.Screen name="gastronomia/[mesaId]/cardapio" options={{ title: "Adicionar produto" }} />
      <Stack.Screen name="mesas/index" options={{ title: "Mesas" }} />
      <Stack.Screen name="mesas/[mesaId]/index" options={{ title: "Mesa" }} />
      <Stack.Screen name="mesas/[mesaId]/cardapio" options={{ title: "Adicionar produto" }} />
    </Stack>
  );
}
