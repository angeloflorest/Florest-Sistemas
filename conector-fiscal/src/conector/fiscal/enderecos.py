"""Endereços dos órgãos por documento, estado e ambiente.

NF-e, CT-e e MDF-e vêm da nfelib. NFC-e e a divisão de estados por autorizador vêm de `enderecos.json`.
"""

import json
from functools import lru_cache
from importlib.resources import files
from runpy import run_path


def _nfelib(caminho: str) -> tuple:
    """Lê só a tabela de endereços. Importar o pacote inteiro exigiria o cliente SOAP dele, que não é usado."""
    m = run_path(str(files("nfelib").joinpath(caminho)))
    return m["Endpoint"], m["servers"]


NFe, nfe = _nfelib("nfe/client/v4_0/servers.py")
CTe, cte = _nfelib("cte/client/v4_0/servers.py")
MDFe, mdfe = _nfelib("mdfe/client/v3_0/servers.py")

_SERVICOS = {
    "NFE": {
        "autorizacao": NFe.NFEAUTORIZACAO,
        "consulta": NFe.NFECONSULTAPROTOCOLO,
        "evento": NFe.RECEPCAOEVENTO,
        "inutilizacao": NFe.NFEINUTILIZACAO,
        "situacao": NFe.NFESTATUSSERVICO,
    },
    "CTE": {
        "autorizacao": CTe.CTERECEPCAOSINCV4,
        "consulta": CTe.CTECONSULTAV4,
        "evento": CTe.CTERECEPCAOEVENTOV4,
        "situacao": CTe.CTESTATUSSERVICOV4,
        "qrcode": CTe.QRCODE,
    },
    "MDFE": {
        "autorizacao": MDFe.MDFERECEPCAOSINC,
        "consulta": MDFe.MDFECONSULTA,
        "evento": MDFe.MDFERECEPCAOEVENTO,
        "situacao": MDFe.MDFESTATUSSERVICO,
        "qrcode": MDFe.QRCODE,
    },
}
# Leiaute 1.02. Os endereços sem /v2 em produção ficaram para a versão antiga.
SEFIN = {"1": "https://sefin.nfse.gov.br/v2", "2": "https://sefin.producaorestrita.nfse.gov.br/SefinNacional"}


@lru_cache
def _tabela() -> dict:
    return json.loads(files("conector").joinpath("fiscal/enderecos.json").read_text("utf-8"))


def autorizador_de(tipo: str, uf: str) -> str:
    return "SVRS" if tipo == "MDFE" else _tabela()["autorizador"][tipo][uf]


def endereco(tipo: str, servico: str, uf: str, tp_amb: str) -> str:
    quem = autorizador_de(tipo, uf)
    if tipo == "NFCE":
        url = _tabela()["nfce"][quem][tp_amb][servico]
    else:
        tabela = {"NFE": nfe, "CTE": cte, "MDFE": mdfe}[tipo]
        url = tabela[quem]["prod_endpoints" if tp_amb == "1" else "dev_endpoints"][_SERVICOS[tipo][servico]]
    return url.removesuffix("?wsdl").removesuffix("?WSDL")
