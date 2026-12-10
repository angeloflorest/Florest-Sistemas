import React from "react";
import { Redirect } from "expo-router";
import { LoadingView } from "../components/LoadingView";
import { useAuth } from "../context/AuthContext";

/** Ponto de entrada: manda para o login ou para o módulo disponível, dependendo da sessão salva no aparelho. */
export default function Entrada() {
  const { estado } = useAuth();

  if (estado === "carregando") return <LoadingView mensagem="Carregando..." />;
  if (estado === "deslogado" || estado === "logado_sem_acesso") return <Redirect href="/login" />;
  return <Redirect href="/(app)/modulos" />;
}
