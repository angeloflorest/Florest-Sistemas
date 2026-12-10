import { useCallback, useEffect, useRef, useState } from "react";
import { Keyboard, Platform, View } from "react-native";

/**
 * Mede quanto o teclado virtual cobre a parte de baixo de uma tela e devolve esse valor para ser
 * usado como `paddingBottom` do container — assim o rodapé e os controles sobem para cima do
 * teclado. A medição é feita em coordenadas da janela (não do componente pai), então funciona
 * também em telas com cabeçalho de navegação e não duplica o espaço caso o próprio Android já
 * redimensione a janela. Só trata de layout: não altera nenhum dado ou regra do app.
 *
 * Uso: `const { ref, onLayout, inset } = useKeyboardInset();` e, no container raiz da tela,
 * `<View ref={ref} onLayout={onLayout} style={[..., { paddingBottom: inset }]}>`.
 */
export function useKeyboardInset() {
  const ref = useRef<View>(null);
  const tecladoY = useRef<number | null>(null);
  const [inset, setInset] = useState(0);

  const medir = useCallback(() => {
    const y = tecladoY.current;
    const no = ref.current;
    if (y == null || !no) {
      setInset(0);
      return;
    }
    no.measureInWindow((_x, topo, _largura, altura) => {
      // O teclado pode ter fechado enquanto a medição estava em andamento.
      if (tecladoY.current == null) return;
      setInset(Math.max(0, Math.round(topo + altura - y)));
    });
  }, []);

  useEffect(() => {
    const eventoAbrir = Platform.OS === "ios" ? "keyboardWillShow" : "keyboardDidShow";
    const eventoFechar = Platform.OS === "ios" ? "keyboardWillHide" : "keyboardDidHide";

    const aoAbrir = Keyboard.addListener(eventoAbrir, (evento) => {
      tecladoY.current = evento.endCoordinates.screenY;
      medir();
    });
    const aoFechar = Keyboard.addListener(eventoFechar, () => {
      tecladoY.current = null;
      setInset(0);
    });

    // Tela montada com o teclado já aberto (ex.: vindo de outra tela com um campo em foco).
    const metricas = Keyboard.isVisible() ? Keyboard.metrics() : undefined;
    if (metricas) {
      tecladoY.current = metricas.screenY;
      medir();
    }

    return () => {
      aoAbrir.remove();
      aoFechar.remove();
    };
  }, [medir]);

  // Se o tamanho do container mudar com o teclado aberto, mede de novo para manter o valor certo.
  const onLayout = useCallback(() => {
    if (tecladoY.current != null) medir();
  }, [medir]);

  return { ref, onLayout, inset };
}
