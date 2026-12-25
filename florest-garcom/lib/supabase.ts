import "react-native-url-polyfill/auto";
import AsyncStorage from "@react-native-async-storage/async-storage";
import * as SecureStore from "expo-secure-store";
import { createClient } from "@supabase/supabase-js";
import { Platform } from "react-native";

// ---------------------------------------------------------------------------------------------
// Conexão com o MESMO projeto Supabase do Florest ERP (index.html). Não existe um segundo
// Supabase para o app do garçom — as variáveis abaixo devem apontar para o projeto de produção
// (ou de testes) já usado pelo ERP.
//
// Segurança: a chave aqui é a "anon public" — ela é pública por natureza (o navegador do ERP
// também a expõe). A segurança real do sistema vem do RLS de cada tabela e das funções
// SECURITY DEFINER do banco (ex.: private.exigir_empresa_ativa(), private.perm()), nunca do
// sigilo desta chave. Em nenhuma hipótese a SUPABASE_SERVICE_ROLE_KEY deve ser usada aqui.
// ---------------------------------------------------------------------------------------------

const supabaseUrl = process.env.EXPO_PUBLIC_SUPABASE_URL;
const supabaseAnonKey = process.env.EXPO_PUBLIC_SUPABASE_ANON_KEY;

if (!supabaseUrl || !supabaseAnonKey) {
  // Falha alto e cedo: melhor um erro claro no console do Metro do que um app que "funciona"
  // silenciosamente sem conseguir falar com o banco.
  console.warn(
    "[florest-garcom] EXPO_PUBLIC_SUPABASE_URL / EXPO_PUBLIC_SUPABASE_ANON_KEY não configuradas. " +
      "Copie .env.example para .env e preencha com os mesmos valores usados pelo Florest ERP."
  );
}

// expo-secure-store não tem uma API 100% compatível com o "Storage" que o supabase-js espera
// (getItem/setItem/removeItem síncronos-ou-assíncronos, mas com uma interface específica). Este
// adaptador faz a ponte, guardando o token de sessão no Keychain (iOS) / Keystore (Android) —
// nunca em texto puro. Em plataformas sem SecureStore (ex.: web, usado só em desenvolvimento),
// cai para AsyncStorage.
const ExpoSecureStoreAdapter = {
  getItem: (key: string) => {
    if (Platform.OS === "web") return AsyncStorage.getItem(key);
    return SecureStore.getItemAsync(key);
  },
  setItem: (key: string, value: string) => {
    if (Platform.OS === "web") return AsyncStorage.setItem(key, value);
    return SecureStore.setItemAsync(key, value);
  },
  removeItem: (key: string) => {
    if (Platform.OS === "web") return AsyncStorage.removeItem(key);
    return SecureStore.deleteItemAsync(key);
  },
};

export const supabase = createClient(supabaseUrl ?? "", supabaseAnonKey ?? "", {
  auth: {
    storage: ExpoSecureStoreAdapter as any,
    autoRefreshToken: true,
    persistSession: true,
    detectSessionInUrl: false,
  },
});
