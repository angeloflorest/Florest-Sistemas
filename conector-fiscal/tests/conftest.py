# ruff: noqa: E402  (a configuração precisa existir antes dos imports)
import os

BANCO = os.getenv("TEST_DATABASE_URL", "postgresql://postgres:postgres@localhost:5432/conector_teste")
os.environ |= {"DATABASE_URL": BANCO, "WORKER_EMBUTIDO": "false", "PERMITIR_WEBHOOK_LOCAL": "true"}

import copy
import uuid

import psycopg
import pytest
from fastapi.testclient import TestClient

from conector import banco, exemplos
from conector.__main__ import criar_integrador
from conector.api import app


@pytest.fixture(scope="session")
def cliente():
    if "teste" not in BANCO.rsplit("/", 1)[-1].split("?")[0]:
        raise RuntimeError("O banco de testes é apagado a cada execução: o nome precisa conter 'teste'.")
    with psycopg.connect(BANCO, autocommit=True) as con:
        con.execute("DROP SCHEMA public CASCADE")
        con.execute("CREATE SCHEMA public")
        con.execute("GRANT USAGE ON SCHEMA public TO public")
    banco.migrar()
    with TestClient(app) as c:
        yield c


def dv(base: str) -> str:
    from conector.fiscal.digitos import _mod11

    d = _mod11(base)
    return base + d + _mod11(base + d)


class Integracao:
    """Um sistema de terceiro falando com o conector."""

    def __init__(self, http: TestClient, **empresa):
        self.http = http
        self.h = {"Authorization": f"Bearer {criar_integrador('teste')}"}
        dados = copy.deepcopy(exemplos.EMPRESA) | {"cnpj": dv(f"{uuid.uuid4().int % 10**8:08d}0001")} | empresa
        r = self.post("/v1/empresas", dados)
        assert r.status_code == 201, r.text
        self.empresa = r.json()

    def post(self, rota, corpo=None, chave=None, **h):
        cab = self.h | {"Idempotency-Key": chave or uuid.uuid4().hex} | {k.replace("_", "-"): v for k, v in h.items()}
        return self.http.post(rota, json=corpo, headers=cab)

    def get(self, rota, **q):
        return self.http.get(rota, headers=self.h, params=q)

    def corpo(self, tipo, **mudancas):
        base = copy.deepcopy(getattr(exemplos, tipo.upper()))
        return base | {"empresa_id": self.empresa["id"], "referencia": uuid.uuid4().hex} | mudancas

    def emitir(self, tipo, chave=None, simular=None, **mudancas):
        h = {"X_Simular": simular} if simular else {}
        return self.post(f"/v1/{tipo}", self.corpo(tipo, **mudancas), chave, **h)


@pytest.fixture
def nova(cliente):
    return lambda **e: Integracao(cliente, **e)


@pytest.fixture
def erp(nova):
    return nova()
