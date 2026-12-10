import React from "react";
import { Stack } from "expo-router";
import { StatusBar } from "expo-status-bar";
import { AuthProvider } from "../context/AuthContext";
import { CarrinhoProvider } from "../context/CarrinhoContext";

// Layout raiz: só provedores de contexto (sessão + carrinho) e a pilha de navegação. Nenhuma
// lógica de autorização aqui — quem decide se mostra Login ou Mesas é o layout de (app)/_layout.tsx,
// a partir do estado real da sessão/perfil.
export default function RootLayout() {
  return (
    <AuthProvider>
      <CarrinhoProvider>
        <StatusBar style="light" />
        <Stack screenOptions={{ headerShown: false }}>
          <Stack.Screen name="login" />
          <Stack.Screen name="(app)" />
        </Stack>
      </CarrinhoProvider>
    </AuthProvider>
  );
}
