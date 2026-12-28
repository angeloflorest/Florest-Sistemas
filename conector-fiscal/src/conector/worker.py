"""Retoma documentos sem decisão e entrega notificações. Pode rodar em várias cópias."""

import logging
import threading
from collections.abc import Callable
from concurrent.futures import ThreadPoolExecutor
from functools import partial

from . import notificacoes, servico
from .banco import transacao

log = logging.getLogger("conector")


_FILAS = {
    "documento": ("criado_em", servico.processar),
    "evento": ("registrado_em", servico.processar_evento),
    "inutilizacao": ("registrada_em", servico.processar_inutilizacao),
}


def _com_calma(processar: Callable, ident) -> bool:
    try:
        return bool(processar(ident))
    except Exception:  # um registro com problema não pode parar a fila
        log.exception("falha ao processar %s", ident)
        return False


def fila(tabela: str) -> int:
    criado, processar = _FILAS[tabela]
    empresa = (
        "t.empresa_id" if tabela != "evento" else "(SELECT empresa_id FROM documento d WHERE d.id = t.documento_id)"
    )
    with transacao(sistema=True) as con:
        # No máximo 4 por estado a cada rodada: um órgão lento não segura os outros.
        pendentes = con.execute(
            f"""SELECT id FROM (
                  SELECT t.id, t.proxima_em, row_number() OVER (
                    PARTITION BY e.dados->'endereco'->>'uf' ORDER BY t.proxima_em) AS vez
                  FROM {tabela} t JOIN empresa e ON e.id = {empresa}
                  WHERE t.status = 'PROCESSANDO' AND t.proxima_em <= now()
                    {"AND NOT t.revisao_necessaria" if tabela == "documento" else ""}
                    AND (t.trava_ate IS NULL OR t.trava_ate < now())
                    -- Dá tempo para a própria requisição que criou o registro terminar.
                    AND (t.tentativas > 0 OR t.{criado} < now() - interval '5 seconds')) x
                WHERE vez <= 4 ORDER BY proxima_em LIMIT 108"""
        ).fetchall()
    if not pendentes:
        return 0
    with ThreadPoolExecutor(min(len(pendentes), 16)) as ex:
        return sum(ex.map(lambda d: _com_calma(processar, d["id"]), pendentes))


def entregas() -> int:
    feitas = 0
    while feitas < 500 and notificacoes.entregar_proxima():
        feitas += 1
    return feitas


def rodada() -> int:
    """Passa uma vez por todas as filas."""
    return sum(fila(t) for t in _FILAS) + entregas()


def _repetir(parar: threading.Event, tarefa: Callable[[], int]) -> None:
    while not parar.is_set():
        try:
            if not tarefa():
                parar.wait(1)
        except Exception:
            log.exception("falha no worker")
            parar.wait(5)


def rodar(parar: threading.Event) -> None:
    """Cada fila tem a sua linha de execução: entregar avisos nunca atrasa uma nota."""
    tarefas = [partial(fila, t) for t in _FILAS] + [entregas] * 4
    fios = [threading.Thread(target=_repetir, args=(parar, t), daemon=True) for t in tarefas]
    for f in fios:
        f.start()
    for f in fios:
        f.join()
