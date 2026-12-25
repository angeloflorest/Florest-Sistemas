import { useCallback, useRef, useState } from "react";
import * as Crypto from "expo-crypto";
import { lancarPedido } from "../services/bar";
import type { ItemDraft } from "../types/pedido";
import type { ItemParaEnvio } from "../types/pedido";

function paraEnvio(item: ItemDraft): ItemParaEnvio {
  return {
    bar_produto_id: item.bar_produto_id,
    quantidade: item.quantidade,
    observacao: item.observacao,
    escolhas: item.escolhas?.map((e) => ({ grupo_id: e.grupo_id, produto_id: e.produto_id })),
  };
}

/**
 * Envolve `bar_pedido_lancar` cuidando da chave de idempotência: o MESMO UUID é reaproveitado
 * enquanto o carrinho enviado não mudar — inclusive se o garçom tocar de novo em "Lançar pedido"
 * depois de uma falha de rede (a tentativa é a mesma). Um UUID novo só é gerado quando o conteúdo
 * do carrinho muda (novo pedido, de fato) ou depois de um lançamento concluído com sucesso.
 */
export function useLancarPedido() {
  const [enviando, setEnviando] = useState(false);
  const idempotenciaRef = useRef<string | null>(null);
  const assinaturaCarrinhoRef = useRef<string | null>(null);

  const enviar = useCallback(async (mesaId: string, itens: ItemDraft[]) => {
    const assinaturaAtual = JSON.stringify(itens.map(paraEnvio));

    // Só gera um UUID novo se esta for uma tentativa realmente nova (carrinho mudou desde a
    // última tentativa, ou é a primeira tentativa) — nunca a cada toque do mesmo carrinho.
    if (idempotenciaRef.current === null || assinaturaCarrinhoRef.current !== assinaturaAtual) {
      idempotenciaRef.current = Crypto.randomUUID();
      assinaturaCarrinhoRef.current = assinaturaAtual;
    }

    setEnviando(true);
    try {
      const resultado = await lancarPedido(mesaId, itens.map(paraEnvio), idempotenciaRef.current);
      if (resultado.ok) {
        // Sucesso: a próxima chamada (próximo pedido) precisa de uma chave nova.
        idempotenciaRef.current = null;
        assinaturaCarrinhoRef.current = null;
      }
      return resultado;
    } finally {
      setEnviando(false);
    }
  }, []);

  /** Chamar quando o garçom alterar o carrinho manualmente antes de reenviar (nova tentativa real). */
  const reiniciarTentativa = useCallback(() => {
    idempotenciaRef.current = null;
    assinaturaCarrinhoRef.current = null;
  }, []);

  return { enviar, enviando, reiniciarTentativa };
}
