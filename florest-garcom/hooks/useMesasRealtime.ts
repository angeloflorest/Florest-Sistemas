import { useCallback, useEffect, useState } from "react";
import { supabase } from "../lib/supabase";
import { listarMesas } from "../services/bar";
import type { BarMesa } from "../types/database";

/**
 * Grade de mesas com atualização automática. `public.bar_mesas` já está na publicação
 * `supabase_realtime` desde a Migration 016 (confirmado no SQL: `alter publication
 * supabase_realtime add table public.bar_mesas`), então basta assinar mudanças na tabela — o
 * Realtime do Supabase já respeita a mesma RLS da consulta normal (o app só recebe eventos de
 * linhas que já poderia ler). Também expõe `recarregar` para pull-to-refresh manual, e nunca falha
 * silenciosamente: se o Realtime não conectar por algum motivo, o polling de pull-to-refresh
 * continua funcionando normalmente.
 *
 * Ciclo de vida do canal — importante para nunca repetir o erro "Cannot add 'postgres_changes'
 * callbacks ... after 'subscribe()'": o supabase-js reaproveita, em `supabase.channel(nome)`, um
 * canal já existente (mesmo nome) na lista interna do cliente — inclusive um que já tenha chamado
 * `.subscribe()` antes. Em React/Expo isso é fácil de disparar mesmo sem nenhum erro de lógica no
 * app: Strict Mode do React (monta → desmonta → monta de novo, só em dev), Fast Refresh, ou o
 * próprio fluxo real do app (voltar do Cardápio para Mesas logo depois de lançar um pedido pode
 * remontar esta tela antes de `supabase.removeChannel` do canal anterior terminar, já que a
 * remoção depende de uma confirmação assíncrona do servidor Realtime). Quando a tela remonta e
 * chama `supabase.channel("florest-garcom-bar-mesas")` de novo com o MESMO nome enquanto o canal
 * antigo ainda não foi removido, o `.on(...)` seguinte cai num canal que já está inscrito — e é
 * isso que lança o erro.
 *
 * A correção: cada execução do efeito usa um nome de canal ÚNICO, gerado na hora (nunca
 * reaproveitado entre montagens) — assim nunca existe colisão de tópico com um canal anterior
 * ainda em processo de remoção, não importa a ordem/tempo entre desmontar e montar de novo. A
 * limpeza sempre remove exatamente o canal criado por aquela execução, e a flag `cancelado`
 * garante que nenhum callback (mudança na tabela, status da inscrição) age depois que o efeito já
 * foi desmontado — não há como existir mais de uma inscrição ativa ao mesmo tempo.
 */
export function useMesasRealtime() {
  const [mesas, setMesas] = useState<BarMesa[]>([]);
  const [carregando, setCarregando] = useState(true);
  const [atualizando, setAtualizando] = useState(false);
  const [erro, setErro] = useState<string | null>(null);

  const carregar = useCallback(async (comIndicadorDeAtualizando = false) => {
    if (comIndicadorDeAtualizando) setAtualizando(true);
    const { dados, erro: mensagemErro } = await listarMesas();
    if (mensagemErro) {
      setErro(mensagemErro);
    } else {
      setErro(null);
      setMesas(dados ?? []);
    }
    setCarregando(false);
    setAtualizando(false);
  }, []);

  useEffect(() => {
    let cancelado = false;

    carregar();

    // Nome único a cada execução do efeito — nunca reaproveita (nem colide com) um canal de uma
    // execução anterior que ainda esteja em processo de remoção. Ver explicação do cabeçalho.
    const nomeCanal = `florest-garcom-bar-mesas-${Date.now()}-${Math.random().toString(36).slice(2, 10)}`;

    const canal = supabase
      .channel(nomeCanal)
      .on(
        "postgres_changes",
        { event: "*", schema: "public", table: "bar_mesas" },
        () => {
          // Qualquer INSERT/UPDATE/DELETE em bar_mesas (abertura, fechamento, mudança de status por
          // um pagamento feito no Caixa etc.) recarrega a grade inteira — mais simples e seguro do
          // que tentar reconciliar a linha isolada no cliente.
          if (!cancelado) carregar();
        }
      )
      .subscribe((status) => {
        if (!cancelado && (status === "CHANNEL_ERROR" || status === "TIMED_OUT")) {
          // Nunca esconde o erro técnico: se o Realtime não conseguir conectar, a grade continua
          // funcionando normalmente via puxar-para-atualizar (pull-to-refresh).
          console.warn(
            `[florest-garcom] Realtime de bar_mesas ficou com status "${status}" — atualização automática indisponível; use puxar-para-atualizar.`
          );
        }
      });

    return () => {
      cancelado = true;
      supabase.removeChannel(canal);
    };
  }, [carregar]);

  return {
    mesas,
    carregando,
    atualizando,
    erro,
    recarregar: () => carregar(true),
  };
}
