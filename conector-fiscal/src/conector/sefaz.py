"""Conexão real com os órgãos: SEFAZ dos estados (NF-e, NFC-e e CT-e), SVRS (MDF-e) e Sefin Nacional (NFS-e).

Regra que vale para tudo aqui: na dúvida, `SemResposta`. Quem chama consulta o órgão antes de enviar de novo.
"""

import base64
import gzip
import re
import zlib
from datetime import datetime, timedelta

import httpx
from lxml import etree

from .autorizador import Decisao, RequerRevisao, SemResposta, Situacao
from .certificados import contexto_tls
from .config import config
from .fiscal import assinatura as a
from .fiscal import enderecos
from .fiscal.especies import ESPECIES, documento_final
from .fiscal.tabelas import UF_IBGE

TEMPO = httpx.Timeout(45, connect=15)
AUTORIZADO = {"100", "150"}
# O órgão não decidiu: serviço parado, em processamento ou excesso de consultas.
TRANSITORIO = {"103", "105", "106", "108", "109", "656", "678", "999"}
EVENTO_OK = {"134", "135", "136", "155"}
EVENTO_REPETIDO = {"573", "631"}
# Na consulta: a chave não existe lá. Reenviar é seguro, porque o próprio órgão recusa número já usado.
DESCONHECIDO = {"217", "561", "562", "613"}
# Mesma política conservadora do emissor do ERP: somente rejeições catalogadas
# liberam outra tentativa de NFC-e. Duplicidade/denegação nunca entram nesta lista.
REJEICOES_NFCE = frozenset(
    {
        "203",
        "209",
        "213",
        "215",
        "225",
        "228",
        "252",
        "297",
        "391",
        "395",
        "441",
        "442",
        "444",
        "610",
        "753",
        "878",
    }
)
_SOAP = "http://www.w3.org/2003/05/soap-envelope"

# (serviço no WSDL, operação) por documento.
_OPERACOES = {
    "NFE": {
        "autorizacao": ("NFeAutorizacao4", "nfeAutorizacaoLote"),
        "consulta": ("NFeConsultaProtocolo4", "nfeConsultaNF"),
        "evento": ("NFeRecepcaoEvento4", "nfeRecepcaoEvento"),
        "inutilizacao": ("NFeInutilizacao4", "nfeInutilizacaoNF"),
        "situacao": ("NFeStatusServico4", "nfeStatusServicoNF"),
    },
    "CTE": {
        "autorizacao": ("CTeRecepcaoSincV4", "cteRecepcao"),
        "consulta": ("CTeConsultaV4", "cteConsultaCT"),
        "evento": ("CTeRecepcaoEventoV4", "cteRecepcaoEvento"),
        "situacao": ("CTeStatusServicoV4", "cteStatusServicoCT"),
    },
    "MDFE": {
        "autorizacao": ("MDFeRecepcaoSinc", "mdfeRecepcao"),
        "consulta": ("MDFeConsulta", "mdfeConsultaMDF"),
        "evento": ("MDFeRecepcaoEvento", "mdfeRecepcaoEvento"),
        "situacao": ("MDFeStatusServico", "mdfeStatusServicoMDF"),
    },
}
_OPERACOES["NFCE"] = _OPERACOES["NFE"]


def _sem_decisao(codigo: str, motivo: str) -> SemResposta:
    erro = SemResposta(f"{codigo} {motivo}".strip() or "o órgão respondeu sem código de retorno")
    if codigo == "656":  # consumo indevido: insistir prolonga o bloqueio do CNPJ
        erro.espera = timedelta(hours=1)
    return erro


def _t(el: etree._Element | None, caminho: str) -> str:
    """Texto do primeiro elemento, sem olhar o namespace."""
    achado = el.find("/".join(f"{{*}}{p}" for p in caminho.split("/"))) if el is not None else None
    return (achado.text or "").strip() if achado is not None else ""


def _compactar(xml: str) -> str:
    return base64.b64encode(gzip.compress(xml.encode())).decode()


def _expandir(texto: str) -> str:
    limite, d = 20_000_000, zlib.decompressobj(31)
    dados = d.decompress(base64.b64decode(texto), limite)
    if d.unconsumed_tail:
        raise SemResposta("a resposta do órgão passou do tamanho aceito")
    return dados.decode()


def _pedir(metodo: str, url: str, pem: str, **opcoes) -> httpx.Response:
    try:
        with httpx.Client(verify=contexto_tls(pem), timeout=TEMPO, follow_redirects=False) as c:
            return c.request(metodo, url, **opcoes)
    except httpx.HTTPError as e:
        raise SemResposta(f"falha de comunicação com {httpx.URL(url).host}: {type(e).__name__} {e}".strip()) from e


def _soap(tipo: str, servico: str, uf: str, pem: str, corpo: str) -> etree._Element:
    """Envia ao órgão e devolve o elemento de retorno oficial."""
    familia = "nfe" if tipo in ("NFE", "NFCE") else tipo.lower()
    wsdl, operacao = _OPERACOES[tipo][servico]
    ns = f"http://www.portalfiscal.inf.br/{familia}/wsdl/{wsdl}"
    cabecalho = ""
    if tipo == "MDFE":
        cabecalho = (
            f'<soap12:Header><mdfeCabecMsg xmlns="{ns}"><cUF>{UF_IBGE[uf]}</cUF><versaoDados>3.00</versaoDados>'
            "</mdfeCabecMsg></soap12:Header>"
        )
    envelope = (
        f'<?xml version="1.0" encoding="UTF-8"?><soap12:Envelope xmlns:soap12="{_SOAP}">{cabecalho}<soap12:Body>'
        f'<{familia}DadosMsg xmlns="{ns}">{corpo}</{familia}DadosMsg></soap12:Body></soap12:Envelope>'
    )
    r = _pedir(
        "POST",
        enderecos.endereco(tipo, servico, uf, config.tp_amb),
        pem,
        content=envelope.encode(),
        headers={"Content-Type": f'application/soap+xml; charset=utf-8; action="{ns}/{operacao}"'},
    )
    try:
        raiz = a.ler(r.content)
    except etree.XMLSyntaxError:
        raise SemResposta(f"o órgão respondeu HTTP {r.status_code} sem XML") from None
    falha = raiz.find(f".//{{{_SOAP}}}Fault")
    if falha is not None or not r.is_success:
        motivo = " ".join("".join(falha.itertext()).split())[:200] if falha is not None else ""
        raise SemResposta(f"o órgão respondeu HTTP {r.status_code} {motivo}".strip())
    msg = next((e for e in raiz.iter() if isinstance(e.tag, str) and re.search(r"\}\w*Result(Msg)?$", e.tag)), None)
    if msg is None:
        raise SemResposta("o órgão respondeu em formato desconhecido")
    if len(msg):
        # Reprocessar solta o retorno do envelope SOAP e dos namespaces dele.
        el = a.ler(etree.tostring(msg[0], with_tail=False))
        etree.cleanup_namespaces(el)
        return el
    try:
        return a.ler((msg.text or "").strip())  # alguns autorizadores devolvem o XML como texto
    except etree.XMLSyntaxError:
        raise SemResposta("o órgão respondeu sem conteúdo") from None


class Fisco:
    # ---------- SEFAZ ----------

    def autorizar(self, doc: dict) -> Decisao:
        if doc["tipo"] == "NFSE":
            return self._autorizar_nfse(doc)
        tipo, uf, xml = doc["tipo"], doc["empresa"]["endereco"]["uf"], doc["xml_envio"]
        if tipo in ("NFE", "NFCE"):
            corpo = (
                f'<enviNFe xmlns="{a.NS_NFE}" versao="4.00"><idLote>{doc["numero_envio"]}</idLote>'
                f"<indSinc>1</indSinc>{xml}</enviNFe>"
            )
        else:
            corpo = _compactar(xml)
        r = _soap(tipo, "autorizacao", uf, doc["pem"], corpo)
        prot = r.find(f"{{*}}{ESPECIES[tipo].protocolo}")
        codigo, motivo = _t(r, "cStat"), _t(r, "xMotivo")
        if prot is not None:
            return self._protocolo(doc, prot)
        if codigo in TRANSITORIO:
            raise _sem_decisao(codigo, motivo)
        return self._recusa(doc, codigo, motivo)

    def _recusa(self, doc: dict, codigo: str, motivo: str) -> Decisao:
        if not codigo:
            raise SemResposta("o órgão respondeu sem código de retorno")
        if codigo == "204":  # já autorizado antes: a resposta anterior se perdeu
            if d := self.consultar(doc):
                return d
            if doc["tipo"] == "NFCE":
                raise RequerRevisao(f"{codigo} {motivo}. Duplicidade exige conciliação; não emita outro cupom.")
            raise SemResposta(f"{codigo} {motivo}")
        if doc["tipo"] == "NFCE" and codigo not in REJEICOES_NFCE:
            raise RequerRevisao(f"{codigo} {motivo}. Retorno não liberado para reemissão; consulte esta NFC-e.")
        return Decisao(codigo, motivo)

    def _protocolo(self, doc: dict, prot: etree._Element) -> Decisao:
        e = ESPECIES[doc["tipo"]]
        codigo, motivo = _t(prot, "infProt/cStat"), _t(prot, "infProt/xMotivo")
        if codigo in TRANSITORIO:
            raise _sem_decisao(codigo, motivo)
        if codigo not in AUTORIZADO:
            return self._recusa(doc, codigo, motivo)
        # Só aceita o protocolo se ele for deste documento, deste ambiente e deste conteúdo.
        enviado = a.ler(doc["xml_envio"]).findtext(".//{*}DigestValue")
        digest = _t(prot, "infProt/digVal")
        if _t(prot, f"infProt/{e.campo_chave}") != doc["id_envio"] or _t(prot, "infProt/tpAmb") != config.tp_amb:
            raise RuntimeError("o protocolo devolvido é de outro documento ou ambiente")
        if digest and digest != enviado:
            raise RuntimeError("o conteúdo autorizado pelo órgão é diferente do enviado")
        protocolo = _t(prot, "infProt/nProt")
        if doc["tipo"] == "NFCE" and not re.fullmatch(r"(?:\d{15}|\d{17})", protocolo):
            raise RequerRevisao("Autorização de NFC-e sem protocolo válido. Consulte antes de qualquer nova emissão.")
        final = documento_final(
            doc["tipo"], doc["xml_envio"], etree.tostring(prot, encoding="unicode", with_tail=False)
        )
        if doc["tipo"] == "NFCE" and a.falhas_leiaute(final, "procnfe"):
            raise RequerRevisao("O XML autorizado da NFC-e não passou na validação do leiaute. Requer conciliação.")
        return Decisao(
            codigo,
            motivo,
            True,
            doc["id_envio"],
            doc["numero_envio"],
            protocolo,
            final,
            datetime.fromisoformat(_t(prot, "infProt/dhRecbto")),
        )

    def _situacao_documento(self, doc: dict) -> etree._Element:
        tipo = doc["tipo"]
        familia, ns, versao = {
            "CTE": ("CTe", a.NS_CTE, "4.00"),
            "MDFE": ("MDFe", a.NS_MDFE, "3.00"),
        }.get(tipo, ("NFe", a.NS_NFE, "4.00"))
        corpo = (
            f'<consSit{familia} xmlns="{ns}" versao="{versao}"><tpAmb>{config.tp_amb}</tpAmb><xServ>CONSULTAR</xServ>'
            f"<ch{familia}>{doc['id_envio']}</ch{familia}></consSit{familia}>"
        )
        return _soap(tipo, "consulta", doc["empresa"]["endereco"]["uf"], doc["pem"], corpo)

    def consultar(self, doc: dict) -> Decisao | None:
        if doc["tipo"] == "NFSE":
            return self._consultar_nfse(doc)
        r = self._situacao_documento(doc)
        prot = r.find(f"{{*}}{ESPECIES[doc['tipo']].protocolo}")
        if prot is not None and _t(prot, "infProt/cStat") in AUTORIZADO:
            return self._protocolo(doc, prot)
        codigo, motivo = _t(r, "cStat"), _t(r, "xMotivo")
        if doc["tipo"] == "NFCE" and codigo in {"561", "562", "613"}:
            raise RequerRevisao(f"{codigo} {motivo}. Há divergência na chave; nenhuma retransmissão foi liberada.")
        if codigo in DESCONHECIDO:
            return None
        if doc["tipo"] == "NFCE" and codigo in {"101", "110", "205", "301", "302", "303", "539"}:
            raise RequerRevisao(f"{codigo} {motivo} (na consulta). Não emita outro cupom para esta venda.")
        raise _sem_decisao(codigo, f"{motivo} (na consulta)")

    def evento(self, doc: dict, ev: dict) -> Decisao:
        if doc["tipo"] == "NFSE":
            return self._evento_nfse(doc, ev)
        tipo, uf = doc["tipo"], doc["empresa"]["endereco"]["uf"]
        corpo = ev["xml"]
        if tipo in ("NFE", "NFCE"):
            corpo = f'<envEvento xmlns="{a.NS_NFE}" versao="1.00"><idLote>1</idLote>{corpo}</envEvento>'
        r = _soap(tipo, "evento", uf, doc["pem"], corpo)
        inf = r.find(".//{*}retEvento/{*}infEvento")
        if inf is None:
            inf = r.find("{*}infEvento")
        codigo, motivo = (
            (_t(inf, "cStat"), _t(inf, "xMotivo")) if inf is not None else (_t(r, "cStat"), _t(r, "xMotivo"))
        )
        if codigo in EVENTO_OK:
            if tipo == "NFCE":
                self._validar_evento_nfce(doc, ev, inf, codigo)
            return Decisao(codigo, motivo, True, protocolo=_t(inf, "nProt") or None)
        if codigo in EVENTO_REPETIDO:
            return self._evento_existente(doc, ev, codigo, motivo)
        if codigo in TRANSITORIO or not codigo:
            raise _sem_decisao(codigo, motivo)
        return Decisao(codigo, motivo)

    def _validar_evento_nfce(self, doc: dict, ev: dict, inf: etree._Element | None, codigo: str) -> None:
        enviado = a.ler(ev["xml"]).find("{*}infEvento")
        if (
            codigo not in {"135", "155"}
            or _t(inf, "chNFe") != doc["chave"]
            or _t(inf, "tpAmb") != config.tp_amb
            or _t(inf, "tpEvento") != _t(enviado, "tpEvento")
            or _t(inf, "nSeqEvento") != str(ev["sequencia"])
            or not re.fullmatch(r"(?:\d{15}|\d{17})", _t(inf, "nProt"))
        ):
            raise SemResposta(
                "O cancelamento da NFC-e não tem confirmação completa para o documento e ambiente enviados."
            )

    def _evento_existente(self, doc: dict, ev: dict, codigo: str, motivo: str) -> Decisao:
        """O órgão diz que já tem este evento. Busca o protocolo para fechar o que ficou sem resposta."""
        meu = a.ler(ev["xml"]).find("{*}infEvento")
        situacao = self._situacao_documento(doc)
        for inf in situacao.iter("{*}infEvento"):
            igual = _t(inf, "tpEvento") == _t(meu, "tpEvento") and int(_t(inf, "nSeqEvento") or 0) == ev["sequencia"]
            if igual and _t(inf, "cStat") in EVENTO_OK:
                if doc["tipo"] == "NFCE":
                    self._validar_evento_nfce(doc, ev, inf, _t(inf, "cStat"))
                return Decisao(_t(inf, "cStat"), _t(inf, "xMotivo"), True, protocolo=_t(inf, "nProt") or None)
        if ev["tipo"] == "CANCELAMENTO" and _t(situacao, "cStat") == "101":
            if doc["tipo"] == "NFCE":
                raise SemResposta("A NFC-e consta cancelada, mas o protocolo do evento ainda não foi conciliado.")
            return Decisao("101", _t(situacao, "xMotivo"), True)
        # Dizer que foi recusado seria falso: o órgão afirma que o evento existe.
        raise SemResposta(f"{codigo} {motivo}, mas a consulta ainda não mostra o evento")

    def inutilizar(self, pedido: dict) -> Decisao:
        r = _soap(pedido["tipo"], "inutilizacao", pedido["empresa"]["endereco"]["uf"], pedido["pem"], pedido["xml"])
        codigo, motivo = _t(r, "infInut/cStat"), _t(r, "infInut/xMotivo")
        if codigo == "102":
            return Decisao(codigo, motivo, True, protocolo=_t(r, "infInut/nProt") or None)
        if codigo == "563" and pedido["tentativas"] > 1:  # a primeira tentativa valeu e a resposta se perdeu
            achado = re.search(r"\d{15,17}", motivo)
            return Decisao("102", motivo, True, protocolo=achado.group() if achado else None)
        if codigo in TRANSITORIO or not codigo:
            raise _sem_decisao(codigo, motivo)
        return Decisao(codigo, motivo)

    def situacao(self, tipo: str, uf: str, pem: str) -> Situacao:
        if tipo == "NFSE":
            # A Sefin não tem consulta de situação. Uma DPS inexistente responde 404 quando a conexão está boa.
            r = _pedir("GET", f"{enderecos.SEFIN[config.tp_amb]}/dps/DPS{'0' * 42}", pem)
            bom = r.status_code in (400, 404)
            return Situacao(bom, None, None, None if bom else f"a Sefin Nacional respondeu HTTP {r.status_code}")
        amb = f"<tpAmb>{config.tp_amb}</tpAmb>"
        if tipo == "CTE":
            corpo = (
                f'<consStatServCTe xmlns="{a.NS_CTE}" versao="4.00">{amb}<cUF>{UF_IBGE[uf]}</cUF><xServ>STATUS</xServ>'
                "</consStatServCTe>"
            )
        elif tipo == "MDFE":
            corpo = f'<consStatServMDFe xmlns="{a.NS_MDFE}" versao="3.00">{amb}<xServ>STATUS</xServ></consStatServMDFe>'
        else:
            corpo = (
                f'<consStatServ xmlns="{a.NS_NFE}" versao="4.00">{amb}<cUF>{UF_IBGE[uf]}</cUF><xServ>STATUS</xServ>'
                "</consStatServ>"
            )
        r = _soap(tipo, "situacao", uf, pem, corpo)
        return Situacao(_t(r, "cStat") == "107", _t(r, "cStat"), _t(r, "xMotivo"), None)

    # ---------- Sefin Nacional ----------

    @staticmethod
    def _sefin(metodo: str, rota: str, pem: str, corpo: dict | None = None) -> tuple[int, dict]:
        r = _pedir(metodo, enderecos.SEFIN[config.tp_amb] + rota, pem, json=corpo)
        try:
            dados = r.json()
        except ValueError:
            dados = {}
        if r.status_code in (401, 403, 408, 429, 496) or r.status_code >= 500 or not isinstance(dados, dict):
            raise SemResposta(f"a Sefin Nacional respondeu HTTP {r.status_code}")
        return r.status_code, dados

    @staticmethod
    def _erros(dados: dict) -> list[tuple[str, str]]:
        """A Sefin varia maiúsculas e o nome da lista conforme o serviço."""
        d = {k.lower(): v for k, v in dados.items()}
        lista = d.get("erros") or d.get("erro") or []
        saida = []
        for x in lista if isinstance(lista, list) else [lista]:
            if isinstance(x, dict):
                x = {k.lower(): v for k, v in x.items()}
                texto = " ".join(str(x[k]) for k in ("descricao", "complemento") if x.get(k))
                saida.append((str(x.get("codigo") or "ERRO"), texto or "Sem descrição"))
        return saida

    def _nfse(self, doc: dict, dados: dict) -> Decisao:
        if not dados.get("nfseXmlGZipB64"):
            raise SemResposta("a Sefin Nacional respondeu sem o XML da NFS-e")
        xml = _expandir(dados["nfseXmlGZipB64"])
        inf = a.ler(xml).find(".//{*}infNFSe")
        dps = inf.find("{*}DPS/{*}infDPS")
        if dps is None or dps.get("Id") != doc["id_envio"] or _t(dps, "tpAmb") != config.tp_amb:
            raise RuntimeError("a NFS-e devolvida é de outra DPS ou ambiente")
        # A DPS é identificada só por CNPJ, série e número. Outro sistema pode ter usado o mesmo número antes.
        if a.resumo_c14n(dps) != a.resumo_c14n(a.ler(doc["xml_envio"]).find("{*}infDPS")):
            return Decisao("E0014", "Este número de DPS já foi usado em outra nota. Ajuste o próximo número da série.")
        return Decisao(
            _t(inf, "cStat") or "100",
            "NFS-e gerada",
            True,
            inf.get("Id").removeprefix("NFS"),
            int(_t(inf, "nNFSe")),
            _t(inf, "nDFSe"),
            xml,
            datetime.fromisoformat(_t(inf, "dhProc")),
        )

    def _autorizar_nfse(self, doc: dict) -> Decisao:
        situacao, dados = self._sefin("POST", "/nfse", doc["pem"], {"dpsXmlGZipB64": _compactar(doc["xml_envio"])})
        if situacao in (200, 201):
            return self._nfse(doc, dados)
        erros = self._erros(dados)
        if not erros:
            raise SemResposta(f"a Sefin Nacional respondeu HTTP {situacao} sem explicar o motivo")
        if any(c == "E0014" for c, _ in erros):  # DPS já convertida em NFS-e
            if d := self._consultar_nfse(doc):
                return d
            raise SemResposta("E0014 a Sefin diz que a nota existe, mas a consulta ainda não a mostra")
        return Decisao(erros[0][0], "; ".join(f"{c} {t}" for c, t in erros)[:1000])

    def _consultar_nfse(self, doc: dict) -> Decisao | None:
        situacao, dados = self._sefin("GET", f"/dps/{doc['id_envio']}", doc["pem"])
        if situacao == 404:
            return None
        chave = str(dados.get("chaveAcesso") or "").removeprefix("NFS")
        if situacao != 200 or not re.fullmatch(r"[0-9A-Z]{50}", chave):
            raise SemResposta(f"consulta da DPS respondeu HTTP {situacao}")
        situacao, dados = self._sefin("GET", f"/nfse/{chave}", doc["pem"])
        if situacao != 200:
            raise SemResposta(f"consulta da NFS-e respondeu HTTP {situacao}")
        return self._nfse(doc, dados)

    def _evento_nfse(self, doc: dict, ev: dict) -> Decisao:
        rota = f"/nfse/{doc['chave']}/eventos"
        situacao, dados = self._sefin(
            "POST", rota, doc["pem"], {"pedidoRegistroEventoXmlGZipB64": _compactar(ev["xml"])}
        )
        if situacao not in (200, 201):
            erros = self._erros(dados)
            if not erros:
                raise SemResposta(f"a Sefin Nacional respondeu HTTP {situacao} sem explicar o motivo")
            # Já cancelada: confirma no órgão antes de aceitar ou recusar.
            situacao, dados = self._sefin("GET", f"{rota}/101101/1", doc["pem"])
            if situacao != 200:
                return Decisao(erros[0][0], "; ".join(f"{c} {t}" for c, t in erros)[:1000])
        if not dados.get("eventoXmlGZipB64"):
            raise SemResposta("a Sefin Nacional respondeu sem o XML do evento")
        evento = a.ler(_expandir(dados["eventoXmlGZipB64"]))
        if evento.findtext(".//{*}chNFSe") != doc["chave"] or evento.find(".//{*}e101101") is None:
            raise RuntimeError("o evento devolvido é de outra nota")
        return Decisao("135", "Evento registrado na NFS-e", True, protocolo=evento.findtext(".//{*}nDFSe"))
