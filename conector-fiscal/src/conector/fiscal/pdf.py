"""Representação impressa: DANFE, cupom, DANFSe, DACTE e DAMDFE."""

from brazilfiscalreport.dacte import Dacte, DacteConfig
from brazilfiscalreport.damdfe import Damdfe, DamdfeConfig
from brazilfiscalreport.danfce import Danfce, DanfceConfig
from brazilfiscalreport.danfe import Danfe, DanfeConfig
from brazilfiscalreport.danfse import Danfse, DanfseConfig

_CLASSES = {
    "NFE": (Danfe, DanfeConfig),
    "NFCE": (Danfce, DanfceConfig),
    "NFSE": (Danfse, DanfseConfig),
    "CTE": (Dacte, DacteConfig),
    "MDFE": (Damdfe, DamdfeConfig),
}


def gerar(tipo: str, xml: str, cancelado: bool) -> bytes:
    classe, configuracao = _CLASSES[tipo]
    aceita = "watermark_cancelled" in configuracao.__dataclass_fields__
    opcoes = {"watermark_cancelled": True} if cancelado and aceita else {}
    return bytes(classe(xml=xml, config=configuracao(**opcoes)).output())
