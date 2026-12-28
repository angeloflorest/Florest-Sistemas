"""Comandos:
migrar                               aplica as migrações do banco
gerar-chave                          cria um valor para CHAVE_COFRE
criar-integrador NOME                cria a chave de acesso de um sistema
liberar-producao CNPJ RESPONSAVEL    autoriza a empresa a emitir com valor fiscal
api | worker                         sobe o serviço
"""

import base64
import hashlib
import logging
import re
import secrets
import sys
import threading

import psycopg

from . import banco, worker
from .config import config


def criar_integrador(nome: str) -> str:
    chave = ("cf_prod_" if config.ambiente == "producao" else "cf_teste_") + secrets.token_urlsafe(32)
    with psycopg.connect(config.banco) as con:
        con.execute(
            "INSERT INTO integrador (nome, chave_hash) VALUES (%s, %s)",
            (nome, hashlib.sha256(chave.encode()).hexdigest()),
        )
    return chave


def _so_cnpj(cnpj: str) -> str:
    return re.sub(r"[^0-9A-Za-z]", "", cnpj).upper()


def liberar_producao(cnpj: str, integrador: str, responsavel: str) -> str:
    """O integrador é exigido porque o cadastro da empresa é feito por ele, sem prova de que a representa."""
    if config.ambiente != "producao":
        raise SystemExit("Este comando só vale com AMBIENTE=producao.")
    with psycopg.connect(config.banco) as con:
        con.execute("SET app.sistema = 'on'")
        r = con.execute(
            """UPDATE empresa e SET producao_liberada_por = %s, producao_liberada_em = now() FROM integrador i
               WHERE i.id = e.integrador_id AND e.cnpj = %s AND i.nome = %s AND e.certificado_cifrado IS NOT NULL
               RETURNING e.dados, e.certificado_titular""",
            (responsavel, _so_cnpj(cnpj), integrador),
        ).fetchall()
    if len(r) != 1:
        raise SystemExit("Nada foi liberado. Confira o CNPJ, o nome do integrador e se o certificado já foi enviado.")
    return f"{r[0][0]['razao_social']}, certificado de {r[0][1]}"


def remover_empresa(cnpj: str) -> None:
    """Desfaz um cadastro indevido. Empresa que já emitiu não pode ser removida."""
    with psycopg.connect(config.banco) as con:
        con.execute("SET app.sistema = 'on'")
        r = con.execute("SELECT id FROM empresa WHERE cnpj = %s FOR UPDATE", (_so_cnpj(cnpj),)).fetchone()
        if not r:
            raise SystemExit("Empresa não encontrada.")
        usada = con.execute(
            "SELECT EXISTS (SELECT 1 FROM documento WHERE empresa_id = %s) "
            "OR EXISTS (SELECT 1 FROM inutilizacao WHERE empresa_id = %s)",
            (r[0], r[0]),
        ).fetchone()[0]
        if usada:
            raise SystemExit("Esta empresa já tem documentos e não pode ser removida.")
        con.execute("DELETE FROM serie WHERE empresa_id = %s", (r[0],))
        con.execute("DELETE FROM empresa WHERE id = %s", (r[0],))


def main(args: list[str]) -> int:
    logging.basicConfig(level=logging.INFO, format="%(asctime)s %(levelname)s %(message)s")
    match args:
        case ["migrar"]:
            print("Migrações aplicadas:", ", ".join(banco.migrar()) or "nenhuma pendente")
        case ["criar-integrador", nome]:
            print(f"Chave de acesso de {nome} (guarde agora, ela não será mostrada de novo):\n{criar_integrador(nome)}")
        case ["gerar-chave"]:
            print(base64.b64encode(secrets.token_bytes(32)).decode())
        case ["remover-empresa", cnpj]:
            remover_empresa(cnpj)
            print("Cadastro removido.")
        case ["liberar-producao", cnpj, integrador, responsavel]:
            print(f"{liberar_producao(cnpj, integrador, responsavel)}: liberada para emitir com valor fiscal.")
        case ["worker"]:
            config.conferir()
            banco.pool.open()
            banco.fixar_ambiente()
            worker.rodar(threading.Event())
        case ["api"]:
            import uvicorn

            uvicorn.run("conector.api:app", host="0.0.0.0", port=8000)
        case _:
            print(__doc__)
            return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
