"""Tabelas de domínio usadas pelo conector. Conferir a cada nova nota técnica."""

from dataclasses import dataclass
from datetime import date
from decimal import Decimal

from nfelib.nfe.client.v4_0.servers_nfce import ESTADO_CONSULTA_NFCE, ESTADO_QRCODE

UF_IBGE = {
    "RO": "11", "AC": "12", "AM": "13", "RR": "14", "PA": "15", "AP": "16", "TO": "17", "MA": "21", "PI": "22",
    "CE": "23", "RN": "24", "PB": "25", "PE": "26", "AL": "27", "SE": "28", "BA": "29", "MG": "31", "ES": "32",
    "RJ": "33", "SP": "35", "PR": "41", "SC": "42", "RS": "43", "MS": "50", "MT": "51", "GO": "52", "DF": "53",
}  # fmt: skip
FUSO_UF = {"AC": -5, "AM": -4, "RR": -4, "RO": -4, "MT": -4, "MS": -4}

MEIOS_PAGAMENTO = {
    "DINHEIRO": "01", "CHEQUE": "02", "CARTAO_CREDITO": "03", "CARTAO_DEBITO": "04", "CREDITO_LOJA": "05",
    "BOLETO": "15", "PIX": "17", "TRANSFERENCIA": "18", "SEM_PAGAMENTO": "90", "OUTROS": "99",
}  # fmt: skip
CFOP_NFCE = {"5101", "5102", "5103", "5104", "5115", "5405", "5656", "5667", "5933"}


@dataclass(frozen=True)
class RegraRTC:
    """Alíquotas nacionais de IBS e CBS por vigência."""

    inicio: date
    fim: date
    cbs: Decimal
    ibs_uf: Decimal
    ibs_mun: Decimal
    fonte: str


REGRAS_RTC = [
    RegraRTC(date(2026, 1, 1), date(2026, 12, 31), Decimal("0.90"), Decimal("0.10"), Decimal("0.00"), "LC 214/2025"),
    RegraRTC(
        date(2027, 1, 1), date(2027, 2, 28), Decimal("10.40"), Decimal("0.05"), Decimal("0.05"),
        "Comunicado conjunto RFB/CGIBS de 23/12/2026",
    ),
]  # fmt: skip


def regra_rtc(dia: date) -> RegraRTC | None:
    """Devolve None sem regra cadastrada: o conector bloqueia em vez de reaproveitar uma regra vencida."""
    return next((r for r in REGRAS_RTC if r.inicio <= dia <= r.fim), None)


# A tabela da nfelib ainda aponta MG para o host antigo hnfce. A SEF/MG publica
# estes endereços em https://portalsped.fazenda.mg.gov.br/spedmg/nfce/web-services/
# e rejeita a NFC-e com 878 ou 395 quando urlChave ou o QR Code divergem.
_MG_QRCODE = "portalsped.fazenda.mg.gov.br/portalnfce/sistema/qrcode.xhtml?p="
_MG_CONSULTA = {"1": "portalsped.fazenda.mg.gov.br/portalnfce", "2": "hportalsped.fazenda.mg.gov.br/portalnfce"}


def url_qrcode(uf: str, tp_amb: str) -> str:
    if uf == "MG":
        return "https://" + _MG_QRCODE
    return "https://" + ESTADO_QRCODE[uf][tp_amb]


def url_consulta(uf: str, tp_amb: str) -> str:
    if uf == "MG":
        return "https://" + _MG_CONSULTA["2" if tp_amb == "2" else "1"]
    lista = ESTADO_CONSULTA_NFCE.get(uf)
    if lista:
        return "https://" + (lista[-1] if tp_amb == "2" else lista[0])
    return url_qrcode(uf, tp_amb).split("?")[0]
