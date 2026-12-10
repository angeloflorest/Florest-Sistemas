import React, { createContext, useContext, useEffect, useMemo, useState, useCallback, useRef } from "react";
import { AppState } from "react-native";
import { loginDentroDoPrazo } from "../services/sessao12h";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "../lib/supabase";
import {
  carregarPerfilAtual,
  loginFlorest,
  sair as sairServico,
  temAcessoAoAppGarcom,
  type PerfilAtual,
} from "../services/auth";
import {
  carregarEstabelecimento,
  salvarEstabelecimento,
  type EstabelecimentoVinculado,
} from "../services/estabelecimento";

type EstadoSessao = "carregando" | "deslogado" | "logado_sem_acesso" | "logado_com_acesso";

interface AuthContextValue {
  estado: EstadoSessao;
  perfil: PerfilAtual | null;
  /** Vínculo deste aparelho com uma empresa (e-mail + nome) — null = primeiro acesso. */
  estabelecimento: EstabelecimentoVinculado | null;
  /** true enquanto o vínculo ainda está sendo lido do armazenamento seguro do aparelho. */
  carregandoEstabelecimento: boolean;
  entrar: (empresaEmail: string, usuario: string, senha: string) => Promise<{ ok: boolean; mensagem?: string }>;
  sair: () => Promise<void>;
  recarregarPerfil: () => Promise<void>;
}

const AuthContext = createContext<AuthContextValue | null>(null);

export function AuthProvider({ children }: { children: React.ReactNode }) {
  const verificandoPrazoRef = useRef(false);
  const inicializadoRef = useRef(false);
  const [session, setSession] = useState<Session | null | undefined>(undefined); // undefined = ainda não sabemos
  const [perfil, setPerfil] = useState<PerfilAtual | null>(null);
  const [carregandoPerfil, setCarregandoPerfil] = useState(false);
  const [estabelecimento, setEstabelecimento] = useState<EstabelecimentoVinculado | null>(null);
  const [carregandoEstabelecimento, setCarregandoEstabelecimento] = useState(true);

  const carregarPerfil = useCallback(async () => {
    setCarregandoPerfil(true);
    try {
      const p = await carregarPerfilAtual();
      setPerfil(p);
    } finally {
      setCarregandoPerfil(false);
    }
  }, []);

  useEffect(() => {
    // Vínculo do APARELHO com a empresa (SecureStore) — independente da sessão do Supabase; só
    // existe para a tela de login saber se deve pedir "e-mail da empresa" ou já mostrar o nome
    // salvo. Nunca decide autorização: quem decide acesso continua sendo perfil/RLS, abaixo.
    carregarEstabelecimento().then((vinculo) => {
      setEstabelecimento(vinculo);
      setCarregandoEstabelecimento(false);
    });
  }, []);

  const verificarPrazo = useCallback(async () => {
    if (verificandoPrazoRef.current) return;
    verificandoPrazoRef.current = true;
    try {
      const valido = await loginDentroDoPrazo();
      if (!valido) {
        // Encerrar também a sessão persistida do Supabase, não só esconder as telas.
        await sairServico();
        setSession(null);
        setPerfil(null);
      }
    } finally {
      verificandoPrazoRef.current = false;
    }
  }, []);

  useEffect(() => {
    let ativo = true;
    // Primeiro validar o prazo salvo; só então disponibilizar a sessão restaurada.
    (async () => {
      try {
        const valido = await loginDentroDoPrazo();
        if (!ativo) return;
        if (!valido) {
          await sairServico();
          if (ativo) { inicializadoRef.current = true; setSession(null); setPerfil(null); }
        } else {
          const { data } = await supabase.auth.getSession();
          if (ativo) { inicializadoRef.current = true; setSession(data.session ?? null); }
        }
      } catch {
        if (ativo) { inicializadoRef.current = true; setSession(null); setPerfil(null); }
      }
    })();

    const { data: assinatura } = supabase.auth.onAuthStateChange((_evento, novaSessao) => {
      // Eventos de refresh não renovam o prazo de 12 horas.
      if (!inicializadoRef.current) return;
      if (ativo && novaSessao) setSession(novaSessao);
      if (ativo && !novaSessao) { setSession(null); setPerfil(null); }
    });
    const intervalo = setInterval(() => { void verificarPrazo(); }, 60_000);
    const appState = AppState.addEventListener("change", (estado) => {
      if (estado === "active") void verificarPrazo();
    });
    return () => {
      ativo = false;
      clearInterval(intervalo);
      appState.remove();
      assinatura.subscription.unsubscribe();
    };
  }, [verificarPrazo]);

  useEffect(() => {
    if (session) {
      carregarPerfil();
    }
  }, [session, carregarPerfil]);

  const estado: EstadoSessao = useMemo(() => {
    if (session === undefined) return "carregando";
    if (!session) return "deslogado";
    if (carregandoPerfil || perfil === null) return "carregando";
    return temAcessoAoAppGarcom(perfil) ? "logado_com_acesso" : "logado_sem_acesso";
  }, [session, perfil, carregandoPerfil]);

  const entrar = useCallback(async (empresaEmail: string, usuario: string, senha: string) => {
    const resultado = await loginFlorest(empresaEmail, usuario, senha);
    if (!resultado.ok) return resultado;

    // A sessão real já foi instalada no cliente Supabase dentro de loginFlorest (setSession) — o
    // efeito acima (onAuthStateChange → carregarPerfil) também vai reagir a ela normalmente. Aqui
    // carregamos o perfil mais uma vez, de forma determinística, só para decidir COM CERTEZA e na
    // hora se este aparelho já pode ser vinculado à empresa — nunca antes de confirmar que o login
    // funcionou E que o perfil tem acesso ao App Garçom.
    const perfilCarregado = await carregarPerfilAtual();
    setPerfil(perfilCarregado);

    if (temAcessoAoAppGarcom(perfilCarregado)) {
      const vinculo: EstabelecimentoVinculado = {
        empresaEmail: empresaEmail.trim().toLowerCase(),
        empresaNome: resultado.empresaNome ?? null,
      };
      // Defensivo: salvar o vínculo local é só uma conveniência de UI (evitar pedir de novo o
      // e-mail da empresa no próximo acesso) — nunca pode derrubar um login que já foi aceito e
      // já tem acesso confirmado ao App Garçom. Se o SecureStore falhar (armazenamento cheio,
      // indisponível etc.), a sessão já instalada continua válida; o aparelho só segue sem vínculo
      // persistente e pode voltar a pedir o e-mail da empresa num próximo login.
      try {
        await salvarEstabelecimento(vinculo);
        setEstabelecimento(vinculo);
      } catch (erroVinculo) {
        // eslint-disable-next-line no-console
        console.error("[florest-garcom] Falha ao salvar o vínculo local do estabelecimento:", erroVinculo);
      }
    }
    // Sem acesso a Bar ou Gastronomia: a sessão já foi aberta (login certo), mas `estado` acima já vira
    // "logado_sem_acesso" sozinho (a partir do `perfil` que acabamos de carregar) e a tela de
    // login já sabe mostrar essa mensagem — não vinculamos este aparelho à empresa por este login.

    return { ok: true };
  }, []);

  const sair = useCallback(async () => {
    await sairServico();
    setPerfil(null);
    // Proposital: o vínculo do estabelecimento (empresaEmail/empresaNome) NÃO é apagado aqui.
    // "Sair" encerra a sessão do usuário (Pedro, João...), nunca desvincula a empresa deste
    // aparelho — assim outro garçom da MESMA empresa consegue entrar em seguida sem redigitar o
    // e-mail da empresa.
  }, []);

  const value: AuthContextValue = {
    estado,
    perfil,
    estabelecimento,
    carregandoEstabelecimento,
    entrar,
    sair,
    recarregarPerfil: carregarPerfil,
  };

  return <AuthContext.Provider value={value}>{children}</AuthContext.Provider>;
}

export function useAuth(): AuthContextValue {
  const ctx = useContext(AuthContext);
  if (!ctx) throw new Error("useAuth precisa ser usado dentro de <AuthProvider>.");
  return ctx;
}
