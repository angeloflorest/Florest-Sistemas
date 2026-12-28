"""Percorre a integração como faria um sistema de terceiro. Só precisa de Python 3.

Uso: python cliente_exemplo.py CHAVE        (CONECTOR_URL muda o endereço, padrão http://localhost:8000)
"""

import json
import os
import random
import sys
import time
import urllib.error
import urllib.request
import uuid
from pathlib import Path

URL = os.getenv("CONECTOR_URL", "http://localhost:8000").rstrip("/")
AQUI = Path(__file__).resolve().parent
SAIDA = AQUI.parent / "saida"


def chamar(metodo, rota, corpo=None, **cabecalhos):
    pedido = urllib.request.Request(URL + rota, method=metodo, data=json.dumps(corpo).encode() if corpo else None)
    pedido.add_header("Authorization", f"Bearer {sys.argv[1]}")
    pedido.add_header("Content-Type", "application/json")
    for nome, valor in cabecalhos.items():
        pedido.add_header(nome.replace("_", "-"), valor)
    try:
        with urllib.request.urlopen(pedido, timeout=30) as r:
            dados, situacao, tipo = r.read(), r.status, r.headers.get("Content-Type", "")
    except urllib.error.HTTPError as e:
        dados, situacao, tipo = e.read(), e.code, e.headers.get("Content-Type", "")
    return situacao, json.loads(dados) if "json" in tipo else dados


def conferir(condicao, mensagem, detalhe=""):
    print(("ok     " if condicao else "FALHOU ") + mensagem)
    if not condicao:
        sys.exit(f"Resposta recebida: {detalhe}")


def ler(nome):
    return json.loads((AQUI / f"{nome}.json").read_text("utf-8"))


def cnpj_ficticio():
    base = f"{random.randrange(10**8):08d}0001"
    for _ in range(2):
        resto = sum(int(c) * (2 + i % 8) for i, c in enumerate(reversed(base))) % 11
        base += "0" if resto < 2 else str(11 - resto)
    return base


def main():
    SAIDA.mkdir(exist_ok=True)
    s, empresa = chamar("POST", "/v1/empresas", ler("empresa") | {"cnpj": cnpj_ficticio()})
    conferir(s == 201, "empresa cadastrada", empresa)

    for tipo in ("nfe", "nfce", "nfse", "cte", "mdfe"):
        venda = ler(tipo) | {"empresa_id": empresa["id"], "referencia": f"exemplo-{uuid.uuid4().hex[:12]}"}
        s, v = chamar("POST", f"/v1/{tipo}/validar", venda)
        conferir(s == 200 and v["valido"], f"{tipo}: dados validados, total {v.get('totais', {}).get('total')}", v)
        chave = uuid.uuid4().hex
        s, d = chamar("POST", f"/v1/{tipo}", venda, Idempotency_Key=chave)
        conferir(d.get("status") == "AUTORIZADO", f"{tipo}: autorizada, número {d.get('numero')}", d)
        _, repetida = chamar("POST", f"/v1/{tipo}", venda, Idempotency_Key=chave)
        conferir(repetida["id"] == d["id"], f"{tipo}: repetir o envio não duplicou")
        for formato in ("xml", "pdf"):
            s, dados = chamar("GET", d["links"][formato])
            conferir(s == 200, f"{tipo}: {formato} baixado", dados)
            (SAIDA / f"{tipo}.{formato}").write_bytes(dados)
        if tipo == "mdfe":
            fim = {"codigo_municipio": "3550308"}
            s, e = chamar("POST", f"/v1/documentos/{d['id']}/encerramento", fim)
            conferir(e.get("status") == "REGISTRADO", "mdfe: viagem encerrada", e)

    s, erro = chamar(
        "POST",
        "/v1/nfe",
        ler("nfe") | {"empresa_id": empresa["id"], "valor_total": "1"},
        Idempotency_Key=uuid.uuid4().hex,
    )
    conferir(s == 422, f"dado errado recusado: {erro['erros'][0]['mensagem']}", erro)

    venda = ler("nfce") | {"empresa_id": empresa["id"], "referencia": f"exemplo-{uuid.uuid4().hex[:12]}"}
    s, d = chamar("POST", "/v1/nfce", venda, Idempotency_Key=uuid.uuid4().hex, X_Simular="timeout")
    conferir(s == 202, "resposta do fisco perdida: documento ficou PROCESSANDO", d)
    for _ in range(20):
        time.sleep(1)
        _, d = chamar("GET", d["links"]["consulta"])
        if d["status"] != "PROCESSANDO":
            break
    conferir(d["status"] == "AUTORIZADO", "recuperado sem emitir outra nota", d)

    s, e = chamar(
        "POST", f"/v1/documentos/{d['id']}/cancelamento", {"justificativa": "Teste de cancelamento do exemplo"}
    )
    conferir(e.get("status") == "REGISTRADO", "cancelamento registrado", e)
    print(f"\nTUDO CERTO. Arquivos em {SAIDA}")


if __name__ == "__main__":
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    main()
