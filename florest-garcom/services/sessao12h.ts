import * as SecureStore from "expo-secure-store";
import AsyncStorage from "@react-native-async-storage/async-storage";
import { Platform } from "react-native";

// Limite do login do garçom, independente do refresh automático do JWT do Supabase.
export const DURACAO_LOGIN_MS = 12 * 60 * 60 * 1000;
const CHAVE = "florest-garcom-login-12h-v1";

async function ler(): Promise<string | null> {
  return Platform.OS === "web" ? AsyncStorage.getItem(CHAVE) : SecureStore.getItemAsync(CHAVE);
}
async function gravar(valor: string): Promise<void> {
  if (Platform.OS === "web") await AsyncStorage.setItem(CHAVE, valor);
  else await SecureStore.setItemAsync(CHAVE, valor);
}
export async function registrarNovoLogin(): Promise<void> {
  await gravar(String(Date.now()));
}
export async function apagarPrazoLogin(): Promise<void> {
  if (Platform.OS === "web") await AsyncStorage.removeItem(CHAVE);
  else await SecureStore.deleteItemAsync(CHAVE);
}
export async function loginDentroDoPrazo(): Promise<boolean> {
  try {
    const bruto = await ler();
    if (!bruto) return false;
    const inicio = Number(bruto);
    const decorrido = Date.now() - inicio;
    return Number.isFinite(inicio) && inicio > 0 && decorrido >= 0 && decorrido < DURACAO_LOGIN_MS;
  } catch {
    return false; // Falha de leitura não deve permitir uma sessão sem prazo.
  }
}
