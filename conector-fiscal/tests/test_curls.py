"""Os curls da documentação precisam cobrir todas as rotas e funcionar de verdade."""

import re
import shutil
import socket
import subprocess
import threading
import time
from pathlib import Path

import pytest
import uvicorn

from conector import worker
from conector.__main__ import criar_integrador
from conector.api import app

RAIZ = Path(__file__).resolve().parents[1]
TEXTO = (RAIZ / "docs/CURLS.md").read_text("utf-8")


def test_todas_as_rotas_tem_curl():
    texto = TEXTO.replace("$TIPO", "nfe")
    faltam = []
    for rota, operacoes in app.openapi()["paths"].items():
        for metodo in operacoes:
            generica = re.sub(r"^/v1/(nfce|nfse|cte|mdfe)/validar$", "/v1/nfe/validar", rota)
            padrao = re.sub(r"\\{\w+\\}", r"\\$[A-Z]+", re.escape(generica)) + r'["?]'
            verbo = "" if metodo == "get" else rf"-X {metodo.upper()} "
            if not re.search(rf'{verbo}"\$URL{padrao}', texto):
                faltam.append(f"{metodo.upper()} {rota}")
    assert faltam == []


@pytest.mark.skipif(not (shutil.which("jq") and shutil.which("curl")), reason="precisa de curl e jq")
def test_curls_funcionam(cliente, tmp_path):
    with socket.create_server(("127.0.0.1", 0)) as s:
        porta = s.getsockname()[1]
    servidor = uvicorn.Server(uvicorn.Config(app, host="127.0.0.1", port=porta, log_level="error", lifespan="off"))
    parar = threading.Event()
    fios = [threading.Thread(target=servidor.run), threading.Thread(target=worker.rodar, args=(parar,))]
    for f in fios:
        f.start()
    while not servidor.started:
        time.sleep(0.05)
    shutil.copytree(RAIZ / "exemplos", tmp_path / "exemplos")
    blocos = re.findall(r"^```bash\n(.*?)^```", TEXTO, re.M | re.S)  # o do certificado não roda na simulação
    preparo = "set -eo pipefail\nexport NO_PROXY=127.0.0.1\n"
    ambiente = {
        "PATH": "/usr/local/bin:/usr/bin:/bin",
        "URL": f"http://127.0.0.1:{porta}",
        "CHAVE": criar_integrador("curls"),
        "RETORNO": "http://localhost:9/retorno",
    }
    try:
        r = subprocess.run(
            ["bash", "-c", preparo + "\n".join(blocos)],
            cwd=tmp_path,
            env=ambiente,
            capture_output=True,
            text=True,
            timeout=90,
        )
    finally:
        parar.set()
        servidor.should_exit = True
        for f in fios:
            f.join(10)
    assert r.returncode == 0, r.stdout[-1500:] + r.stderr[-1500:]
    saida = r.stdout + r.stderr
    assert saida.count('"valido":true') == 5 and "TOTAL_DIVERGENTE" in saida and "HTTP 204" in saida
    assert "null\n" not in r.stdout.splitlines()[0] and '"codigo":"NAO_' not in saida
    assert (tmp_path / "nota.pdf").read_bytes().startswith(b"%PDF") and b"nfeProc" in (
        tmp_path / "nota.xml"
    ).read_bytes()
    assert '"status": "REJEITADO"' in saida and '"pendencia": "autorizado, mas a resposta se perdeu"' in saida
    registrados = saida.count('"status": "REGISTRADO"')
    assert registrados == 7, registrados  # 2 cartas, condutor, encerramento, cancelamento, sua listagem e inutilização
    ids = re.findall(r'^\{"id":"([^"]+)","numero":\d+,"status":"AUTORIZADO"\}$', r.stdout, re.M)
    assert len(ids) == 2 and ids[0] == ids[1]
