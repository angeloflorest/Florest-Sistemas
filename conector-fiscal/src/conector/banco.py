from collections.abc import Iterator
from contextlib import contextmanager
from importlib.resources import files
from uuid import UUID

import psycopg
from psycopg.rows import dict_row
from psycopg_pool import ConnectionPool

from .config import config


def _preparar(con: psycopg.Connection) -> None:
    # A aplicação nunca opera como dona das tabelas, senão o isolamento por linha não valeria.
    con.execute("SET ROLE conector_app")
    con.execute("SET TIME ZONE 'America/Sao_Paulo'")
    con.commit()


pool = ConnectionPool(
    config.banco, min_size=1, max_size=40, open=False, configure=_preparar, kwargs={"row_factory": dict_row}
)


@contextmanager
def transacao(integrador: UUID | None = None, sistema: bool = False) -> Iterator[psycopg.Connection]:
    with pool.connection() as con, con.transaction():
        con.execute(
            "SELECT set_config('app.integrador', %s, true), set_config('app.sistema', %s, true)",
            (str(integrador or ""), "on" if sistema else "off"),
        )
        yield con


def migrar() -> list[str]:
    feitas = []
    with psycopg.connect(config.banco) as con:
        con.execute("SELECT pg_advisory_xact_lock(7301)")
        con.execute("CREATE TABLE IF NOT EXISTS migracao (nome text PRIMARY KEY, em timestamptz DEFAULT now())")
        ja = {r[0] for r in con.execute("SELECT nome FROM migracao")}
        for arq in sorted(files("conector").joinpath("migrations").iterdir(), key=lambda a: a.name):
            if arq.name.endswith(".sql") and arq.name not in ja:
                con.execute(arq.read_text("utf-8"))
                con.execute("INSERT INTO migracao (nome) VALUES (%s)", (arq.name,))
                feitas.append(arq.name)
    return feitas


def fixar_ambiente() -> None:
    """Um banco pertence a um só ambiente. Misturar teste e produção estragaria a numeração das notas."""
    with transacao(sistema=True) as con:
        con.execute("INSERT INTO instalacao (ambiente) VALUES (%s) ON CONFLICT DO NOTHING", (config.ambiente,))
        dono = con.execute("SELECT ambiente FROM instalacao").fetchone()["ambiente"]
    if dono != config.ambiente:
        raise RuntimeError(f"Este banco é de {dono}. Use outro banco para {config.ambiente}.")
