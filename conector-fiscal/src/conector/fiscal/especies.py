"""O que muda de um documento para outro no envelope oficial."""

from dataclasses import dataclass

from .assinatura import NS_CTE, NS_MDFE, NS_NFE


@dataclass(frozen=True)
class Especie:
    modelo: str
    ns: str
    alvo: str  # elemento assinado
    esquema: str
    esquema_final: str
    raiz_final: str
    versao: str
    protocolo: str
    campo_chave: str


ESPECIES = {
    "NFE": Especie("55", NS_NFE, "infNFe", "nfe", "procnfe", "nfeProc", "4.00", "protNFe", "chNFe"),
    "NFCE": Especie("65", NS_NFE, "infNFe", "nfe", "procnfe", "nfeProc", "4.00", "protNFe", "chNFe"),
    "CTE": Especie("57", NS_CTE, "infCte", "cte", "proccte", "cteProc", "4.00", "protCTe", "chCTe"),
    "MDFE": Especie("58", NS_MDFE, "infMDFe", "mdfe", "procmdfe", "mdfeProc", "3.00", "protMDFe", "chMDFe"),
}


def documento_final(tipo: str, xml_assinado: str, protocolo: str) -> str:
    """Junta documento e protocolo. O XML assinado entra byte a byte: reescrevê-lo invalidaria a assinatura."""
    e = ESPECIES[tipo]
    return (
        f'<?xml version="1.0" encoding="UTF-8"?><{e.raiz_final} xmlns="{e.ns}" versao="{e.versao}">'
        f"{xml_assinado}{protocolo}</{e.raiz_final}>"
    )
