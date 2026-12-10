import AsyncStorage from "@react-native-async-storage/async-storage";
import * as SecureStore from "expo-secure-store";
import { Platform } from "react-native";

// ---------------------------------------------------------------------------------------------
// Vínculo do APARELHO com uma empresa do Florest ERP — não é a sessão do Supabase (essa continua
// 100% dentro do supabase-js, via lib/supabase.ts) e não é um cadastro/tabela nova no banco: é só
// uma lembrança local de "qual e-mail de empresa usar" para a tela de login não pedir de novo a
// cada acesso. Mesmo padrão de armazenamento de lib/supabase.ts (SecureStore em Android/iOS,
// AsyncStorage só em web/desenvolvimento).
//
// Nunca contém senha, access_token, refresh_token, service_role nem o e-mail técnico interno do
// Supabase Auth (ex.: <uuid>@garcons.florest.app) — somente o e-mail da empresa que o garçom
// digitou e o nome da empresa devolvido pela Edge Function florest-login, os dois não sensíveis.
// ---------------------------------------------------------------------------------------------

const CHAVE_ESTABELECIMENTO = "florest_garcom_estabelecimento_v1";

export interface EstabelecimentoVinculado {
  empresaEmail: string;
  empresaNome: string | null;
}

async function lerBruto(): Promise<string | null> {
  if (Platform.OS === "web") return AsyncStorage.getItem(CHAVE_ESTABELECIMENTO);
  return SecureStore.getItemAsync(CHAVE_ESTABELECIMENTO);
}

async function gravarBruto(valorJson: string): Promise<void> {
  if (Platform.OS === "web") {
    await AsyncStorage.setItem(CHAVE_ESTABELECIMENTO, valorJson);
    return;
  }
  await SecureStore.setItemAsync(CHAVE_ESTABELECIMENTO, valorJson);
}

/**
 * Lê o vínculo salvo neste aparelho. Devolve `null` quando o app nunca foi vinculado, foi
 * reinstalado, teve o armazenamento apagado, ou o conteúdo salvo está corrompido/ilegível (nesse
 * caso trata como "nunca vinculado" — nunca lança erro — e a tela volta ao primeiro acesso).
 */
export async function carregarEstabelecimento(): Promise<EstabelecimentoVinculado | null> {
  try {
    const bruto = await lerBruto();
    if (!bruto) return null;
    const dado = JSON.parse(bruto) as { empresaEmail?: unknown; empresaNome?: unknown };
    if (typeof dado.empresaEmail !== "string" || dado.empresaEmail.trim().length === 0) return null;
    return {
      empresaEmail: dado.empresaEmail,
      empresaNome: typeof dado.empresaNome === "string" ? dado.empresaNome : null,
    };
  } catch {
    return null;
  }
}

/**
 * Salva o vínculo deste aparelho com a empresa. Só deve ser chamado DEPOIS de confirmar que o
 * login funcionou e que o perfil tem acesso ao App Garçom (ver `entrar` em context/AuthContext.tsx)
 * — nunca antes disso, para não vincular um aparelho por um login que não tinha permissão alguma.
 */
export async function salvarEstabelecimento(vinculo: EstabelecimentoVinculado): Promise<void> {
  await gravarBruto(JSON.stringify(vinculo));
}
