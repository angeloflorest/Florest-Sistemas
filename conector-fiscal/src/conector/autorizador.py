"""Fronteira com o fisco: o contrato que todo autorizador cumpre e o simulador usado em `simulacao`.

A conexão real com os órgãos está em `sefaz.py`.
"""

from dataclasses import dataclass
from datetime import datetime, timedelta
from decimal import Decimal
from typing import Protocol

from lxml import etree

from .banco import transacao
from .config import config
from .fiscal import assinatura as a
from .fiscal.calculo import momento, percentual
from .fiscal.digitos import dv_chave
from .fiscal.especies import ESPECIES, documento_final
from .fiscal.tabelas import regra_rtc
from .fiscal.xml import montar


class SemResposta(Exception):
    """A rede falhou. Não se sabe se o fisco recebeu: é obrigatório consultar antes de reenviar."""

    espera: timedelta | None = None  # intervalo mínimo pedido pelo órgão


class RequerRevisao(SemResposta):
    """A nota pode existir. Bloqueia emissão e suspende retransmissão automática."""


@dataclass
class Decisao:
    codigo: str
    motivo: str
    autorizado: bool = False
    chave: str | None = None
    numero: int | None = None
    protocolo: str | None = None
    xml: str | None = None
    quando: datetime | None = None


@dataclass
class Situacao:
    disponivel: bool
    codigo: str | None
    motivo: str | None
    detalhe: str | None


class Autorizador(Protocol):
    def autorizar(self, doc: dict) -> Decisao: ...

    def consultar(self, doc: dict) -> Decisao | None:
        """None quando o fisco não conhece o documento."""

    def evento(self, doc: dict, ev: dict) -> Decisao: ...

    def inutilizar(self, pedido: dict) -> Decisao: ...

    def situacao(self, tipo: str, uf: str, pem: str) -> Situacao: ...


class Simulado:
    """Imita o fisco: valida leiaute e assinatura, recusa duplicidade e lembra o que autorizou."""

    def autorizar(self, doc: dict) -> Decisao:
        if doc["cenario"] == "indisponivel" and doc["tentativas"] <= 2:
            raise SemResposta("serviço simulado fora do ar")
        decisao = self._decidir(doc)
        if doc["cenario"] == "timeout":
            raise SemResposta("autorizado, mas a resposta se perdeu")
        return decisao

    def _decidir(self, doc: dict) -> Decisao:
        nfse = doc["tipo"] == "NFSE"
        xml = doc["xml_envio"]
        if a.falhas_leiaute(xml, "dps" if nfse else ESPECIES[doc["tipo"]].esquema):
            return Decisao("225", "Rejeição: Falha no Schema XML")
        try:
            titular = a.conferir(xml)
        except Exception:
            return Decisao("297", "Rejeição: Assinatura difere do calculado")
        raiz = a.ler(xml)
        emitente = raiz.findtext(".//{*}prest/{*}CNPJ" if nfse else ".//{*}emit/{*}CNPJ")
        if titular[:8] != emitente[:8]:
            return Decisao("213", "Rejeição: CNPJ-Base do Emitente difere do CNPJ-Base do Certificado Digital")
        digest = raiz.findtext(".//{*}DigestValue")
        with transacao(sistema=True) as con:
            con.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 1))", (doc["id_envio"],))
            ja = con.execute("SELECT * FROM fisco_simulado WHERE id_envio = %s", (doc["id_envio"],)).fetchone()
            if ja:
                return self._ler(ja)
            if doc["cenario"] == "rejeitar":
                return Decisao("215" if doc["tipo"] == "NFCE" else "999", "Rejeição: recusa pedida em X-Simular")
            quando = momento(None, "MG")
            protocolo = str(con.execute("SELECT nextval('fisco_protocolo') AS n").fetchone()["n"])
            if nfse:
                n = con.execute("SELECT nextval('fisco_nfse') AS n").fetchone()["n"]
                d = self._nfse(doc, raiz, n, protocolo, quando)
            else:
                d = self._nota(doc, digest, protocolo, quando)
            con.execute(
                "INSERT INTO fisco_simulado VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s)",
                (doc["id_envio"], digest, d.codigo, d.motivo, d.chave, d.numero, d.protocolo, d.xml, d.quando),
            )
            return d

    @staticmethod
    def _ler(r: dict) -> Decisao:
        return Decisao(
            r["codigo"],
            r["motivo"],
            True,
            r["chave"],
            r["numero"],
            r["protocolo"],
            r["xml_autorizado"],
            r["autorizado_em"],
        )

    def consultar(self, doc: dict) -> Decisao | None:
        with transacao(sistema=True) as con:
            r = con.execute("SELECT * FROM fisco_simulado WHERE id_envio = %s", (doc["id_envio"],)).fetchone()
        return self._ler(r) if r else None

    def _nota(self, doc: dict, digest: str, protocolo: str, quando: datetime) -> Decisao:
        chave, e = doc["id_envio"], ESPECIES[doc["tipo"]]
        nprot = f"9{chave[:2]}{quando:%y}{int(protocolo):010d}"
        motivo = f"Autorizado o uso {'da NF-e' if e.ns == a.NS_NFE else f'do {e.raiz_final[:-4].upper()}'}"
        campos = [
            ("tpAmb", config.tp_amb), ("verAplic", "SIMULADOR"), (e.campo_chave, chave),
            ("dhRecbto", quando.isoformat()), ("nProt", nprot), ("digVal", digest), ("cStat", "100"),
            ("xMotivo", motivo),
        ]  # fmt: skip
        prot = etree.tostring(montar(e.ns, e.protocolo, [("infProt", campos)], versao=e.versao), encoding="unicode")
        xml = documento_final(doc["tipo"], doc["xml_envio"], prot)
        return Decisao("100", motivo, True, chave, doc["numero_envio"], nprot, xml, quando)

    def _nfse(self, doc: dict, dps: etree._Element, n: int, protocolo: str, quando: datetime) -> Decisao:
        """No padrão nacional quem gera e assina a NFS-e é a Sefin. Aqui o simulador faz esse papel."""
        e, p, t = doc["empresa"], doc["entrada"], doc["totais"]
        end = e["endereco"]
        # Chave do leiaute 1.02: termina com a série da DPS e um código de 4 posições.
        base = (
            f"{end['codigo_municipio']}22{e['cnpj']}{n:013d}{quando:%y%m}{doc['serie']:05d}{int(protocolo) % 10**4:04d}"
        )
        chave = base + dv_chave(base)
        rtc = None
        if p.get("ibs_cbs") and p["ibs_cbs"]["cst"] == "000":
            regra = regra_rtc(momento(doc["emitido_em"], end["uf"]).date())
            base_rtc = Decimal(t["base_ibs_cbs"])
            r = {"ibs_uf": f"{regra.ibs_uf:.2f}", "ibs_mun": f"{regra.ibs_mun:.2f}", "cbs": f"{regra.cbs:.2f}"}
            r |= {
                "v_ibs_uf": f"{percentual(base_rtc, regra.ibs_uf):.2f}",
                "v_ibs_mun": f"{percentual(base_rtc, regra.ibs_mun):.2f}",
            }
            rtc = [
                ("cLocalidadeIncid", p["servico"]["codigo_municipio"]),
                ("xLocalidadeIncid", p["servico"]["municipio"]),
                (
                    "valores",
                    [
                        ("vBC", t["base_ibs_cbs"]),
                        ("uf", [("pIBSUF", r["ibs_uf"]), ("pAliqEfetUF", r["ibs_uf"])]),
                        ("mun", [("pIBSMun", r["ibs_mun"]), ("pAliqEfetMun", r["ibs_mun"])]),
                        ("fed", [("pCBS", r["cbs"]), ("pAliqEfetCBS", r["cbs"])]),
                    ],
                ),
                (
                    "totCIBS",
                    [
                        ("vTotNF", t["liquido"]),
                        (
                            "gIBS",
                            [
                                ("vIBSTot", t["ibs"]),
                                ("gIBSUFTot", [("vIBSUF", r["v_ibs_uf"])]),
                                ("gIBSMunTot", [("vIBSMun", r["v_ibs_mun"])]),
                            ],
                        ),
                        ("gCBS", [("vCBS", t["cbs"])]),
                    ],
                ),
            ]
        s = p["servico"]
        tributavel = p["iss"]["tributacao"] == "TRIBUTAVEL"
        retido = p["iss"]["retencao"] == "RETIDO_TOMADOR"
        nfse = montar(
            a.NS_NFSE,
            "NFSe",
            [
                (
                    "infNFSe",
                    [
                        ("xLocEmi", end["municipio"]), ("xLocPrestacao", s["municipio"]), ("nNFSe", n),
                        ("cLocIncid", s["codigo_municipio"]), ("xLocIncid", s["municipio"]),
                        ("xTribNac", f"Código {s['codigo_tributacao_nacional']} (descrição não consultada na simulação)"),
                        ("verAplic", "SIMULADOR"), ("ambGer", "2"), ("tpEmis", "1"), ("procEmi", "1"),
                        ("cStat", "100"), ("dhProc", quando.isoformat()), ("nDFSe", protocolo),
                        (
                            "emit",
                            [
                                ("CNPJ", e["cnpj"]), ("IM", e.get("inscricao_municipal")), ("xNome", e["razao_social"]),
                                (
                                    "enderNac",
                                    [
                                        ("xLgr", end["logradouro"]), ("nro", end["numero"]),
                                        ("xCpl", end.get("complemento")), ("xBairro", end["bairro"]),
                                        ("cMun", end["codigo_municipio"]), ("UF", end["uf"]), ("CEP", end["cep"]),
                                    ],
                                ),
                            ],
                        ),
                        (
                            "valores",
                            [
                                ("vBC", t["base_iss"] if tributavel else None),
                                ("pAliqAplic", f"{float(p['iss']['aliquota']):.2f}" if tributavel else None),
                                ("vISSQN", t["iss"] if tributavel else None),
                                ("vTotalRet", t["iss"] if retido else None), ("vLiq", t["liquido"]),
                            ],
                        ),
                        ("IBSCBS", rtc),
                    ],
                    {"Id": f"NFS{chave}"},
                )
            ],
            versao="1.02",
        )  # fmt: skip
        nfse[0].append(dps)
        xml = '<?xml version="1.0" encoding="UTF-8"?>' + a.assinar(nfse, "infNFSe", _cert_sefin(), "sha256")
        return Decisao("100", "NFS-e gerada", True, chave, n, protocolo, xml, quando)

    def evento(self, doc: dict, ev: dict) -> Decisao:
        horas = {"NFE": 24, "NFCE": 0.5, "CTE": 168, "MDFE": 24}.get(doc["tipo"])
        if ev["tipo"] == "CANCELAMENTO" and horas:
            if momento(None, "MG") > doc["autorizado_em"] + timedelta(hours=horas):
                return Decisao("501", "Rejeição: Prazo de Cancelamento Superior ao Previsto na Legislação")
        return self._protocolar("135", "Evento registrado e vinculado ao documento")

    def inutilizar(self, pedido: dict) -> Decisao:
        return self._protocolar("102", "Inutilização de número homologado")

    def situacao(self, tipo: str, uf: str, pem: str) -> Situacao:
        return Situacao(True, "107", "Serviço simulado em operação", None)

    @staticmethod
    def _protocolar(codigo: str, motivo: str) -> Decisao:
        with transacao(sistema=True) as con:
            n = con.execute("SELECT nextval('fisco_protocolo') AS n").fetchone()["n"]
        return Decisao(codigo, motivo, True, protocolo=f"9{n:014d}")


_sefin: str | None = None


def _cert_sefin() -> str:
    global _sefin
    _sefin = _sefin or a.certificado_teste("SEFIN SIMULADA", "00000000000000")
    return _sefin


def atual() -> Autorizador:
    if config.simulado:
        return SIMULADO
    from .sefaz import Fisco  # só carrega a conexão real quando ela é usada

    return Fisco()


SIMULADO = Simulado()
