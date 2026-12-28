"""Conexão real contra servidores locais que imitam os órgãos.

O servidor exige certificado de cliente e confere cada mensagem nos esquemas oficiais. As respostas dele também são
conferidas, para o teste não aceitar um retorno que o órgão jamais daria.
"""

import base64
import gzip
import json
import re
import ssl
import threading
from datetime import UTC, datetime, timedelta
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from ipaddress import ip_address
from uuid import UUID

import pytest
from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from cryptography.hazmat.primitives.serialization import pkcs12
from cryptography.x509.oid import NameOID, ObjectIdentifier
from lxml import etree

from conector import autorizador, certificados, worker
from conector.config import config
from conector.fiscal import assinatura as a
from conector.fiscal import enderecos
from conector.fiscal.especies import ESPECIES
from conftest import dv
from test_conector import codigos, liberar, sql

AGORA = datetime.now(UTC)
JUST = {"justificativa": "Venda desfeita pelo cliente"}
SEFAZ = ["nfe", "nfce", "cte", "mdfe"]


def emitir_cert(nome, ca=None, cnpj=None, dias=30):
    chave = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    sujeito = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, nome)])
    b = (
        x509.CertificateBuilder()
        .subject_name(sujeito)
        .issuer_name(ca[1].subject if ca else sujeito)
        .public_key(chave.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(AGORA - timedelta(days=400))
        .not_valid_after(AGORA + timedelta(days=dias))
        .add_extension(x509.BasicConstraints(ca=ca is None, path_length=None), critical=True)
        .add_extension(x509.SubjectKeyIdentifier.from_public_key(chave.public_key()), critical=False)
    )
    emissora = (ca or (chave,))[0]
    b = b.add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(emissora.public_key()), critical=False)
    if ca is None:
        uso = x509.KeyUsage(True, False, False, False, False, True, True, False, False)
        b = b.add_extension(uso, critical=True)
    elif cnpj:
        # Como na ICP-Brasil: o CNPJ fica em um campo próprio do certificado.
        valor = b"\x04" + bytes([len(cnpj)]) + cnpj.encode()
        nomes = [x509.OtherName(ObjectIdentifier("2.16.76.1.3.3"), valor)]
        b = b.add_extension(x509.SubjectAlternativeName(nomes), critical=False)
    else:
        nomes = [x509.DNSName("localhost"), x509.IPAddress(ip_address("127.0.0.1"))]
        b = b.add_extension(x509.SubjectAlternativeName(nomes), critical=False)
    return chave, b.sign(emissora, hashes.SHA256())


def pem(chave, cert):
    return chave.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    ) + cert.public_bytes(serialization.Encoding.PEM)


def pfx(chave, cert, senha="segredo"):
    cifra = serialization.BestAvailableEncryption(senha.encode())
    return base64.b64encode(pkcs12.serialize_key_and_certificates(b"x", chave, cert, None, cifra)).decode()


def esquema(caminho, xml):
    """Confere no esquema oficial. Falha aqui vira falha do teste."""
    e = a._esquema(caminho)
    raiz = a.ler(xml)
    assert e.validate(raiz), (caminho, [x.message for x in e.error_log][:3])
    return raiz


class Orgao:
    def __init__(self):
        self.modo, self.pedidos, self.falhas = "normal", [], []
        self.docs, self.eventos, self.nfse, self.n = {}, {}, {}, 0

    def seguinte(self):
        self.n += 1
        return self.n

    # ---------- SOAP ----------

    def soap(self, tipo, servico, corpo, cabecalhos):
        ns_wsdl = re.search(r'action="([^"]+)/(\w+)"', cabecalhos["Content-Type"])
        assert cabecalhos["Content-Type"].startswith("application/soap+xml; charset=utf-8") and ns_wsdl
        raiz = a.ler(corpo)
        assert raiz.tag == "{http://www.w3.org/2003/05/soap-envelope}Envelope"
        familia = "nfe" if tipo in ("NFE", "NFCE") else tipo.lower()
        dados = raiz.find(f".//{{{ns_wsdl.group(1)}}}{familia}DadosMsg")
        assert dados is not None
        assert (raiz.find(".//{*}mdfeCabecMsg") is not None) == (tipo == "MDFE")
        if len(dados):
            interno = re.search(r"DadosMsg[^>]*>(.*)</\w+DadosMsg>", corpo.decode(), re.S).group(1)
        else:
            interno = gzip.decompress(base64.b64decode(dados.text)).decode()
        saida = getattr(self, "_" + servico)(tipo, interno)
        prefixo = f"{familia}Result{'Msg' if familia == 'nfe' else ''}"
        return (
            '<?xml version="1.0" encoding="utf-8"?><soap:Envelope xmlns:soap="http://www.w3.org/2003/05/soap-envelope" '
            'xmlns:xsi="http://www.w3.org/2001/XMLSchema-instance"><soap:Body>'
            f'<{prefixo} xmlns="{ns_wsdl.group(1)}">{saida}</{prefixo}></soap:Body></soap:Envelope>'
        )

    def _prot(self, tipo, chave, digest, codigo="100", motivo="Autorizado o uso"):
        e = ESPECIES[tipo]
        nprot = f"<nProt>13126{self.seguinte():010d}</nProt>" if codigo == "100" else ""
        return (
            f'<{e.protocolo} versao="{e.versao}"><infProt><tpAmb>2</tpAmb><verAplic>T1</verAplic>'
            f"<{e.campo_chave}>{chave}</{e.campo_chave}><dhRecbto>2026-12-25T10:00:00-03:00</dhRecbto>{nprot}"
            f"<digVal>{digest}</digVal><cStat>{codigo}</cStat><xMotivo>{motivo}</xMotivo></infProt></{e.protocolo}>"
        )

    def _autorizacao(self, tipo, xml):
        e, nota = ESPECIES[tipo], tipo in ("NFE", "NFCE")
        if nota:
            esquema("nfe/schemas/v4_0/enviNFe_v4.00.xsd", xml)
            documento = re.search(r"<NFe .*</NFe>", xml, re.S).group()
        else:
            documento = xml
        assert a.falhas_leiaute(documento, e.esquema) == []
        a.conferir(documento)
        raiz = a.ler(documento)
        chave, digest = raiz.find(f"{{*}}{e.alvo}").get("Id")[-44:], raiz.findtext(".//{*}DigestValue")
        assert raiz.findtext(".//{*}tpAmb") == "2"
        codigo, motivo, prot = "104", "Lote processado", ""
        if self.modo == "parado":
            codigo, motivo = "108", "Serviço Paralisado Momentaneamente"
        elif self.modo == "em_lote":  # aceita para processar depois
            codigo, motivo = "103", "Lote recebido com sucesso"
            self.docs[chave] = self._prot(tipo, chave, digest)
        elif self.modo in ("rejeitar", "outra_chave"):
            prot = self._prot(
                tipo, chave, digest, "539", "Rejeição: Duplicidade de NF-e, com diferença na Chave de Acesso"
            )
        elif chave in self.docs:
            prot = self._prot(tipo, chave, digest, "204", "Rejeição: Duplicidade de NF-e")
        else:
            self.docs[chave] = prot = self._prot(tipo, chave, digest)
            if self.modo == "de_outro":
                prot = prot.replace(chave, chave[:-1] + str((int(chave[-1]) + 1) % 10))
            if self.modo == "outro_conteudo":
                prot = prot.replace(digest, base64.b64encode(b"x" * 20).decode())
        if not nota and prot:
            codigo, motivo = re.search(r"<cStat>(\d+)</cStat><xMotivo>([^<]+)", prot).groups()
        retorno = {"NFE": "retEnviNFe", "NFCE": "retEnviNFe", "CTE": "retCTe", "MDFE": "retMDFe"}[tipo]
        recebido = "<dhRecbto>2026-12-25T10:00:00-03:00</dhRecbto>" if nota else ""
        inicio = (
            "<tpAmb>2</tpAmb><verAplic>T1</verAplic>"
            if nota
            else "<tpAmb>2</tpAmb><cUF>31</cUF><verAplic>T1</verAplic>"
        )
        uf = "<cUF>31</cUF>" if nota else ""
        saida = (
            f'<{retorno} xmlns="{e.ns}" versao="{e.versao}">{inicio}<cStat>{codigo}</cStat><xMotivo>{motivo}</xMotivo>'
            f"{uf}{recebido}{prot}</{retorno}>"
        )
        if nota and self.modo != "em_lote":
            esquema("nfe/schemas/v4_0/retEnviNFe_v4.00.xsd", saida)
        if tipo == "CTE":
            esquema("cte/schemas/v4_0/retCTe_v4.00.xsd", saida)
        if tipo == "MDFE":
            esquema("mdfe/schemas/v3_0/retMDFe_v3.00.xsd", saida)
        return saida

    def _consulta(self, tipo, xml):
        e = ESPECIES[tipo]
        familia, pasta = {"CTE": ("CTe", "cte/schemas/v4_0"), "MDFE": ("MDFe", "mdfe/schemas/v3_0")}.get(
            tipo, ("NFe", "nfe/schemas/v4_0")
        )
        chave = esquema(f"{pasta}/consSit{familia}_v{e.versao}.xsd", xml).findtext(f"{{*}}{e.campo_chave}")
        prot = self.docs.get(chave, "")
        if self.modo == "consumo":
            return f'<r xmlns="{e.ns}"><cStat>656</cStat><xMotivo>Rejeição: Consumo Indevido</xMotivo></r>'
        if self.modo == "outra_chave":
            return f'<r xmlns="{e.ns}"><cStat>613</cStat><xMotivo>Chave difere da existente em BD</xMotivo></r>'
        codigo, motivo = ("100", "Autorizado o uso") if prot else ("217", "Rejeição: NF-e não consta na base")
        eventos = "".join(v[1] for v in self.eventos.values() if v[0] == chave and self.modo != "evento_oculto")
        return (
            f'<retConsSit{familia} xmlns="{e.ns}" versao="{e.versao}"><tpAmb>2</tpAmb><verAplic>T1</verAplic>'
            f"<cStat>{codigo}</cStat><xMotivo>{motivo}</xMotivo><cUF>31</cUF>{prot}{eventos}</retConsSit{familia}>"
        )

    def _evento(self, tipo, xml):
        e, nota = ESPECIES[tipo], tipo in ("NFE", "NFCE")
        if nota:
            raiz = a.ler(xml)
            pasta = "cancel" if raiz.findtext(".//{*}tpEvento") == "110111" else "cce"
            nome = {"cancel": "envEventoCancNFe", "cce": "envCCe"}[pasta]
            if raiz.findtext(".//{*}CNPJ").isdigit():
                esquema(f"nfe_evento_{pasta}/schemas/v1_0/{nome}_v1.00.xsd", xml)
            assinado = re.search(r"<evento .*</evento>", xml, re.S).group()
        else:
            assert a.falhas_leiaute(xml, f"{tipo.lower()}_evento") == []
            assinado = xml
        a.conferir(assinado)
        inf = a.ler(assinado).find("{*}infEvento")
        ident, chave = inf.get("Id"), inf.findtext(f"{{*}}{e.campo_chave}")
        codigo, motivo, nprot = "135", "Evento registrado e vinculado", f"<nProt>13126{self.seguinte():010d}</nProt>"
        if ident in self.eventos:
            codigo, motivo, nprot = "573" if nota else "631", "Rejeição: Duplicidade de Evento", ""
        elif self.modo == "rejeitar":
            codigo, motivo, nprot = "501", "Rejeição: Prazo de Cancelamento Superior ao Previsto", ""
        campos = (
            f"<tpAmb>2</tpAmb><verAplic>T1</verAplic><cOrgao>31</cOrgao><cStat>{codigo}</cStat><xMotivo>{motivo}</xMotivo>"
            f"<{e.campo_chave}>{chave}</{e.campo_chave}><tpEvento>{inf.findtext('{*}tpEvento')}</tpEvento>"
            f"<nSeqEvento>{inf.findtext('{*}nSeqEvento')}</nSeqEvento>"
            f"<dhRegEvento>2026-12-25T10:00:00-03:00</dhRegEvento>{nprot}"
        )
        nome = {"CTE": "retEventoCTe", "MDFE": "retEventoMDFe"}.get(tipo, "retEvento")
        ret = f'<{nome} xmlns="{e.ns}" versao="{"1.00" if nota else e.versao}"><infEvento>{campos}</infEvento></{nome}>'
        if codigo == "135":
            self.eventos[ident] = (chave, f"<procEvento>{assinado}{ret}</procEvento>")
        if not nota:
            return ret
        return (
            f'<retEnvEvento xmlns="{e.ns}" versao="1.00"><idLote>1</idLote><tpAmb>2</tpAmb><verAplic>T1</verAplic>'
            f"<cOrgao>31</cOrgao><cStat>128</cStat><xMotivo>Lote de Evento Processado</xMotivo>{ret}</retEnvEvento>"
        )

    def _inutilizacao(self, tipo, xml):
        raiz = esquema("nfe/schemas/v4_0/inutNFe_v4.00.xsd", xml)
        a.conferir(xml)
        ident = raiz.find("{*}infInut").get("Id")
        codigo, motivo = "102", "Inutilização de número homologado"
        prot = f"<nProt>13126{self.seguinte():010d}</nProt>"
        if ident in self.eventos:
            codigo, prot = "563", ""
            motivo = "Rejeição: Já existe pedido de Inutilização com a mesma faixa [nProt:131260000000777]"
        self.eventos[ident] = ("", "")
        return (
            f'<retInutNFe xmlns="{a.NS_NFE}" versao="4.00"><infInut><tpAmb>2</tpAmb><verAplic>T1</verAplic>'
            f"<cStat>{codigo}</cStat><xMotivo>{motivo}</xMotivo><cUF>31</cUF>{prot}</infInut></retInutNFe>"
        )

    def _situacao(self, tipo, xml):
        caminho = {
            "CTE": "cte/schemas/v4_0/consStatServCTe_v4.00.xsd",
            "MDFE": "mdfe/schemas/v3_0/consStatServMDFe_v3.00.xsd",
        }.get(tipo, "nfe/schemas/v4_0/consStatServ_v4.00.xsd")
        esquema(caminho, xml)
        return f'<ret xmlns="{ESPECIES[tipo].ns}"><cStat>107</cStat><xMotivo>Serviço em Operação</xMotivo></ret>'

    # ---------- REST da Sefin Nacional ----------

    def rest(self, metodo, rota, corpo):
        def compactar(xml):
            return base64.b64encode(gzip.compress(xml.encode())).decode()

        evento = (
            f"<evento><infEvento><nDFSe>987</nDFSe><pedRegEvento><chNFSe>{rota[6:56]}</chNFSe><e101101/></pedRegEvento>"
            "</infEvento></evento>"
        )
        if metodo == "POST" and rota == "/nfse":
            xml = gzip.decompress(base64.b64decode(json.loads(corpo)["dpsXmlGZipB64"])).decode()
            assert a.falhas_leiaute(xml, "dps") == []
            a.conferir(xml)
            ident = a.ler(xml).find("{*}infDPS").get("Id")
            if self.modo == "rejeitar":
                erro = {"Codigo": "E0312", "Descricao": "Código de tributação inválido", "Complemento": "Verifique"}
                return 400, {"tipoAmbiente": 2, "erros": [erro]}
            if self.modo == "ainda_gravando":
                return 400, {
                    "erros": [{"Codigo": "E9999", "Descricao": "x"}, {"Codigo": "E0014", "Descricao": "Já existe"}]
                }
            if ident in self.nfse:
                return 400, {"erros": [{"Codigo": "E0014", "Descricao": "DPS já convertida em NFS-e"}]}
            doc = sql("SELECT entrada, totais, serie, emitido_em, dados FROM documento d JOIN empresa e "
                      "ON e.id = d.empresa_id WHERE id_envio = %s", ident)[0]  # fmt: skip
            nomes = ("entrada", "totais", "serie", "emitido_em", "empresa")
            d = autorizador.SIMULADO._nfse(
                dict(zip(nomes, doc, strict=True)),
                a.ler(xml),
                self.seguinte(),
                str(self.n),
                AGORA.replace(microsecond=0),
            )
            self.nfse[ident] = (d.chave, d.xml)
            return 201, {"tipoAmbiente": 2, "chaveAcesso": d.chave, "nfseXmlGZipB64": compactar(d.xml)}
        if m := re.fullmatch(r"/dps/(DPS\w{42})", rota):
            if m.group(1) in self.nfse:
                return 200, {"tipoAmbiente": 2, "idDps": m.group(1), "chaveAcesso": "NFS" + self.nfse[m.group(1)][0]}
            return 404, {"erro": {"codigo": "E2220", "descricao": "Não encontrado"}}
        if m := re.fullmatch(r"/nfse/(\w{50})", rota):
            return 200, {"nfseXmlGZipB64": compactar(next(x for c, x in self.nfse.values() if c == m.group(1)))}
        if m := re.fullmatch(r"/nfse/(\w{50})/eventos", rota):
            xml = gzip.decompress(base64.b64decode(json.loads(corpo)["pedidoRegistroEventoXmlGZipB64"])).decode()
            assert a.falhas_leiaute(xml, "nfse_evento") == []
            a.conferir(xml)
            if m.group(1) in self.eventos:
                return 400, {"erro": [{"codigo": "E0840", "descricao": "Evento já vinculado"}]}
            if self.modo == "rejeitar":
                return 400, {"erro": [{"codigo": "E0822", "descricao": "Prazo de cancelamento encerrado"}]}
            self.eventos[m.group(1)] = ("", "")
            return 201, {"eventoXmlGZipB64": compactar(evento)}
        if m := re.fullmatch(r"/nfse/(\w{50})/eventos/101101/1", rota):
            if m.group(1) in self.eventos:
                return 200, {"eventoXmlGZipB64": compactar(evento)}
            return 404, {}
        raise AssertionError(f"rota desconhecida {metodo} {rota}")


@pytest.fixture(scope="module")
def ca():
    return emitir_cert("AC DE TESTE")


@pytest.fixture
def orgao(ca, tmp_path, monkeypatch):
    org = Orgao()
    for tabela in ("documento", "evento", "inutilizacao"):  # sobras de outros testes não podem chegar a este órgão
        sql(f"UPDATE {tabela} SET status = 'REJEITADO' WHERE status = 'PROCESSANDO'")

    class H(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def _atender(self):
            corpo = self.rfile.read(int(self.headers.get("Content-Length") or 0))
            titular = dict(x[0] for x in self.connection.getpeercert()["subject"])["commonName"]
            org.pedidos.append((self.command, self.path, titular))
            if org.modo == "fora":
                return self._responder(503, b"<html>indisponivel</html>", "text/html")
            try:
                partes = self.path.strip("/").split("/")
                if partes[0] == "sefin":
                    situacao, dados = org.rest(self.command, self.path.removeprefix("/sefin"), corpo)
                    saida, tipo = json.dumps(dados).encode(), "application/json"
                else:
                    situacao, tipo = 200, "application/soap+xml; charset=utf-8"
                    saida = org.soap(*partes, corpo, self.headers).encode()
            except Exception as e:
                org.falhas.append(f"{self.path}: {type(e).__name__} {e}")
                return self._responder(500, b"{}", "application/json")
            if org.modo == "cai_depois":  # o órgão processou, mas a resposta não chega
                self.close_connection = True
                self.connection.close()
                return None
            return self._responder(situacao, saida, tipo)

        do_POST = do_GET = _atender

        def _responder(self, situacao, corpo, tipo):
            self.send_response(situacao)
            self.send_header("Content-Type", tipo)
            self.send_header("Content-Length", str(len(corpo)))
            self.end_headers()
            self.wfile.write(corpo)

        def log_message(self, *_):
            pass

    arq_ca, arq_servidor = tmp_path / "ca.pem", tmp_path / "servidor.pem"
    arq_ca.write_bytes(ca[1].public_bytes(serialization.Encoding.PEM))
    arq_servidor.write_bytes(pem(*emitir_cert("localhost", ca)))
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    ctx.load_cert_chain(arq_servidor)
    ctx.load_verify_locations(arq_ca)
    ctx.verify_mode = ssl.CERT_REQUIRED

    class Servidor(ThreadingHTTPServer):
        def handle_error(self, *_):
            pass

    s = Servidor(("127.0.0.1", 0), H)
    s.socket = ctx.wrap_socket(s.socket, server_side=True)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    raiz, original = f"https://localhost:{s.server_port}", enderecos.endereco

    def endereco(tipo, servico, uf, tp_amb):
        assert tp_amb == "2"
        return original(tipo, servico, uf, tp_amb) if servico == "qrcode" else f"{raiz}/{tipo}/{servico}"

    monkeypatch.setattr(enderecos, "endereco", endereco)
    monkeypatch.setattr(enderecos, "SEFIN", {"2": f"{raiz}/sefin"})
    monkeypatch.setattr(config, "ambiente", "homologacao")
    monkeypatch.setattr(config, "chave_cofre", base64.b64encode(b"k" * 32).decode())
    monkeypatch.setattr(config, "ca_fisco", str(arq_ca))
    monkeypatch.setenv("NO_PROXY", "localhost")
    yield org
    s.shutdown()
    assert org.falhas == []


@pytest.fixture
def loja(orgao, nova, ca):
    erp = nova()
    erp.pfx = pfx(*emitir_cert("LOJA EXEMPLO", ca, erp.empresa["cnpj"]))
    r = enviar(erp, erp.pfx)
    assert r.status_code == 200, r.text
    erp.empresa = r.json()
    return erp


def enviar(erp, arquivo, senha="segredo"):
    rota = f"/v1/empresas/{erp.empresa['id']}/certificado"
    return erp.http.put(rota, json={"arquivo": arquivo, "senha": senha}, headers=erp.h)


def retomar():
    liberar()
    sql("UPDATE evento SET proxima_em = now(), trava_ate = NULL")
    sql("UPDATE inutilizacao SET proxima_em = now(), trava_ate = NULL")
    worker.rodada()


# ---------- certificado ----------


def test_certificado_guardado_cifrado(loja):
    cert = loja.empresa["certificado"]
    assert (cert["situacao"], cert["titular"]) == ("VALIDO", "LOJA EXEMPLO")
    ident = UUID(loja.empresa["id"])
    guardado = bytes(sql("SELECT certificado_cifrado FROM empresa WHERE id = %s", ident)[0][0])
    assert b"PRIVATE" not in guardado and "PRIVATE KEY" in certificados.decifrar(guardado, ident)
    with pytest.raises(RuntimeError):
        certificados.decifrar(guardado, UUID(int=1))  # copiado para outra empresa não abre


def test_certificado_recusado(loja, ca, nova):
    cnpj = loja.empresa["cnpj"]
    casos = [
        (pfx(*emitir_cert("OUTRA", ca, dv("999999990001"))), "segredo", "outra empresa"),
        (pfx(*emitir_cert("VENCIDO", ca, cnpj, dias=-1)), "segredo", "validade"),
        (loja.pfx, "errada", "senha"),
        (base64.b64encode(b"x" * 200).decode(), "segredo", "abrir"),
    ]
    for arquivo, senha, trecho in casos:
        r = enviar(loja, arquivo, senha)
        assert r.status_code == 422 and trecho in r.json()["erros"][0]["mensagem"], r.text
        assert senha == "segredo" or senha not in r.text
    assert enviar(nova(), loja.pfx).status_code == 422
    alheia = nova()
    alheia.empresa = loja.empresa
    assert enviar(alheia, loja.pfx).status_code == 404


def test_sem_certificado_nao_emite(orgao, nova):
    erp = nova()
    r = erp.emitir("nfe")
    assert codigos(r) == {("empresa_id", "CERTIFICADO_AUSENTE")} and orgao.pedidos == []


def test_simulacao_recusa_certificado_real(erp):
    assert enviar(erp, "A" * 200).json()["codigo"] == "SIMULACAO"


def test_servidor_falso_nao_recebe_nada(loja, orgao, monkeypatch):
    monkeypatch.setattr(config, "ca_fisco", "")
    d = loja.emitir("nfe").json()
    assert d["status"] == "PROCESSANDO" and "CERTIFICATE_VERIFY_FAILED" in d["pendencia"]
    assert orgao.pedidos == []


# ---------- emissão ----------


@pytest.mark.parametrize("tipo", [*SEFAZ, "nfse"])
def test_autorizacao_real(loja, orgao, tipo):
    r = loja.emitir(tipo)
    d = r.json()
    assert (r.status_code, d["status"], d["ambiente"]) == (200, "AUTORIZADO", "homologacao"), (d, orgao.falhas)
    xml = loja.get(d["links"]["xml"]).text
    assert a.falhas_leiaute(xml, "nfse" if tipo == "nfse" else ESPECIES[tipo.upper()].esquema_final) == []
    assert loja.get(d["links"]["pdf"]).content.startswith(b"%PDF")
    assert orgao.pedidos[-1][2] == "LOJA EXEMPLO"  # o órgão viu o certificado desta empresa
    assert "simulacao" not in xml.lower() and "SIMULADOR" not in d["protocolo"]


@pytest.mark.parametrize("tipo", [*SEFAZ, "nfse"])
def test_resposta_perdida(loja, orgao, tipo):
    orgao.modo = "cai_depois"
    d = loja.emitir(tipo).json()
    assert d["status"] == "PROCESSANDO" and "falha de comunicação" in d["pendencia"]
    orgao.modo, antes = "normal", len(orgao.pedidos)
    retomar()
    d = loja.get(d["links"]["consulta"]).json()
    assert d["status"] == "AUTORIZADO" and d["pendencia"] is None
    assert not any(m == "POST" and p.endswith(("autorizacao", "/nfse")) for m, p, _ in orgao.pedidos[antes:])


@pytest.mark.parametrize("tipo", [*SEFAZ, "nfse"])
def test_orgao_fora_do_ar_e_volta(loja, orgao, tipo):
    orgao.modo = "fora"
    d = loja.emitir(tipo).json()
    assert d["status"] == "PROCESSANDO" and "503" in d["pendencia"]
    orgao.modo = "normal"
    retomar()
    assert loja.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


@pytest.mark.parametrize("modo,trecho", [("parado", "108"), ("em_lote", "103")])
def test_orgao_adia_a_decisao(loja, orgao, modo, trecho):
    orgao.modo = modo
    d = loja.emitir("nfe").json()
    assert d["status"] == "PROCESSANDO" and trecho in d["pendencia"]
    orgao.modo = "normal"
    retomar()
    assert loja.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


@pytest.mark.parametrize("tipo,codigo", [("nfe", "539"), ("cte", "539"), ("mdfe", "539"), ("nfse", "E0312")])
def test_rejeicao_do_orgao(loja, orgao, tipo, codigo):
    orgao.modo = "rejeitar"
    d = loja.emitir(tipo).json()
    assert (d["status"], d["retorno_fisco"]["codigo"], d["chave"]) == ("REJEITADO", codigo, None)


@pytest.mark.parametrize("modo", ["de_outro", "outro_conteudo"])
def test_protocolo_que_nao_confere_nao_autoriza(loja, orgao, modo):
    orgao.modo = modo
    d = loja.emitir("nfe").json()
    assert d["status"] == "PROCESSANDO" and "em análise" in d["pendencia"]


def test_duplicidade_recupera_a_autorizacao(loja, orgao):
    """O órgão já tinha a nota, mas o conector caiu antes de anotar que transmitiu."""
    orgao.modo = "cai_depois"
    d = loja.emitir("nfe").json()
    sql("UPDATE documento SET transmitido_em = NULL WHERE id = %s", d["id"])
    orgao.modo = "normal"
    retomar()
    assert loja.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


# ---------- eventos ----------


@pytest.mark.parametrize("tipo", [*SEFAZ, "nfse"])
def test_cancelamento_com_resposta_perdida(loja, orgao, tipo):
    d = loja.emitir(tipo).json()
    rota = f"/v1/documentos/{d['id']}/cancelamento"
    orgao.modo = "cai_depois"
    r = loja.post(rota, JUST)
    assert (r.status_code, r.json()["status"]) == (202, "PROCESSANDO")
    assert loja.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"  # ainda não há confirmação
    orgao.modo = "normal"
    retomar()
    e = loja.post(rota, JUST).json()
    assert e["status"] == "REGISTRADO" and e["id"] == r.json()["id"] and e["protocolo"]
    assert loja.get(d["links"]["consulta"]).json()["status"] == "CANCELADO"


@pytest.mark.parametrize("tipo", ["nfe", "nfse"])
def test_cancelamento_recusado_pode_ser_tentado_de_novo(loja, orgao, tipo):
    d = loja.emitir(tipo).json()
    orgao.modo = "rejeitar"
    e = loja.post(f"/v1/documentos/{d['id']}/cancelamento", JUST).json()
    assert e["status"] == "REJEITADO"
    orgao.modo = "normal"
    assert loja.post(f"/v1/documentos/{d['id']}/cancelamento", JUST).json()["status"] == "REGISTRADO"


def test_um_evento_por_vez(loja, orgao):
    d = loja.emitir("nfe").json()
    orgao.modo = "fora"
    loja.post(f"/v1/documentos/{d['id']}/cancelamento", JUST)
    r = loja.post(f"/v1/documentos/{d['id']}/carta-correcao", {"correcao": "O volume correto é de 2 caixas"})
    assert r.json()["codigo"] == "EVENTO_EM_ANDAMENTO"


def test_cartas_e_encerramento(loja, orgao):
    nfe, cte, mdfe = (loja.emitir(t).json() for t in ("nfe", "cte", "mdfe"))
    casos = [
        (nfe, "carta-correcao", {"correcao": "O volume correto é de 2 caixas"}),
        (cte, "carta-correcao", {"alteracoes": [{"grupo": "rem", "campo": "fone", "valor": "3432100000"}]}),
        (mdfe, "condutores", {"nome": "Ana Exemplo", "cpf": "12345678909"}),
        (mdfe, "encerramento", {"codigo_municipio": "3550308"}),
    ]
    for doc, rota, corpo in casos:
        e = loja.post(f"/v1/documentos/{doc['id']}/{rota}", corpo).json()
        assert e["status"] == "REGISTRADO", (rota, e, orgao.falhas)
    assert loja.get(mdfe["links"]["consulta"]).json()["status"] == "ENCERRADO"


def test_inutilizacao_com_resposta_perdida(loja, orgao):
    corpo = {"empresa_id": loja.empresa["id"], "tipo": "NFCE", "numero_inicial": 1, "numero_final": 3} | JUST
    orgao.modo = "cai_depois"
    assert loja.post("/v1/inutilizacoes", corpo, "chave-inut-1").status_code == 202
    orgao.modo = "normal"
    retomar()
    r = loja.post("/v1/inutilizacoes", corpo, "chave-inut-1").json()
    assert (r["status"], r["protocolo"]) == ("REGISTRADO", "131260000000777")


# ---------- operação ----------


@pytest.mark.parametrize("tipo", ["NFE", "NFCE", "CTE", "MDFE", "NFSE"])
def test_conexao(loja, orgao, tipo):
    rota = f"/v1/empresas/{loja.empresa['id']}/conexao"
    r = loja.get(rota, tipo=tipo).json()
    assert r["disponivel"] and r["orgao"] == {"MDFE": "SVRS", "NFSE": "Sefin Nacional"}.get(tipo, "MG"), (
        r,
        orgao.falhas,
    )
    orgao.modo = "fora"
    r = loja.get(rota, tipo=tipo).json()
    assert not r["disponivel"] and "503" in r["detalhe"]


def test_simular_nao_existe_fora_da_simulacao(loja):
    assert codigos(loja.emitir("nfe", simular="timeout")) == {("X-Simular", "NAO_PERMITIDO")}
    assert ("data_emissao", "DATA_FUTURA") in codigos(loja.emitir("nfe", data_emissao="2027-01-15T10:00:00-03:00"))


def test_producao_exige_liberacao(loja, orgao, monkeypatch):
    from conector.__main__ import liberar_producao

    monkeypatch.setattr(config, "ambiente", "producao")
    antes = len(orgao.pedidos)
    assert codigos(loja.emitir("nfe")) == {("empresa_id", "PRODUCAO_NAO_LIBERADA")}
    assert len(orgao.pedidos) == antes
    with pytest.raises(SystemExit):
        liberar_producao(loja.empresa["cnpj"], "outro integrador", "Responsável de Teste")
    liberar_producao(loja.empresa["cnpj"], "teste", "Responsável de Teste")
    r = loja.post("/v1/nfe/validar", loja.corpo("nfe")).json()
    assert r["valido"], r


def test_banco_nao_troca_de_ambiente(cliente, monkeypatch):
    from conector.banco import fixar_ambiente

    monkeypatch.setattr(config, "ambiente", "producao")
    with pytest.raises(RuntimeError, match="Este banco é de simulacao"):
        fixar_ambiente()


def test_xml_final_nao_carrega_nada_do_envelope(loja, orgao):
    d = loja.emitir("nfe").json()
    raiz = etree.fromstring(loja.get(d["links"]["xml"]).content)
    assert {ns for e in raiz.iter() for ns in e.nsmap.values()} == {a.NS_NFE, a._DS}


# ---------- casos achados na revisão independente ----------


def test_nfse_de_outro_sistema_com_o_mesmo_numero(loja, orgao):
    """Outro sistema já usou a DPS 1. A nota antiga não pode ser aceita como se fosse a nova venda."""
    loja.emitir("nfse")
    sql(
        "DELETE FROM historico h USING documento d WHERE d.id = h.documento_id AND d.empresa_id = %s",
        loja.empresa["id"],
    )
    sql("DELETE FROM documento WHERE empresa_id = %s", loja.empresa["id"])
    sql("DELETE FROM serie WHERE empresa_id = %s", loja.empresa["id"])
    d = loja.emitir("nfse", valor_servico="777.00").json()
    assert (d["status"], d["retorno_fisco"]["codigo"]) == ("REJEITADO", "E0014")


def test_nfse_ainda_sendo_gravada_nao_vira_rejeicao(loja, orgao):
    orgao.modo = "ainda_gravando"
    assert loja.emitir("nfse").json()["status"] == "PROCESSANDO"


def test_numero_usado_por_outro_emissor_fecha_como_rejeitado(loja, orgao):
    orgao.modo = "fora"
    d = loja.emitir("nfe").json()
    orgao.modo = "outra_chave"
    retomar()
    d = loja.get(d["links"]["consulta"]).json()
    assert (d["status"], d["retorno_fisco"]["codigo"]) == ("REJEITADO", "539")


def test_consumo_indevido_espera_uma_hora(loja, orgao):
    orgao.modo = "fora"
    d = loja.emitir("nfe").json()
    orgao.modo = "consumo"
    retomar()
    espera = sql("SELECT proxima_em - now() FROM documento WHERE id = %s", d["id"])[0][0]
    assert espera > timedelta(minutes=55)


def test_evento_duplicado_que_a_consulta_nao_mostra(loja, orgao):
    d = loja.emitir("cte").json()
    rota = f"/v1/documentos/{d['id']}/cancelamento"
    orgao.modo = "cai_depois"
    loja.post(rota, JUST)
    orgao.modo = "evento_oculto"
    retomar()
    assert loja.post(rota, JUST).json()["status"] == "PROCESSANDO"
    orgao.modo = "normal"
    retomar()
    assert loja.post(rota, JUST).json()["status"] == "REGISTRADO"
