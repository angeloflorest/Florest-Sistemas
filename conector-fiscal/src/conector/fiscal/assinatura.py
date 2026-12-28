"""Assinatura XMLDSig e validação no leiaute oficial.

A NF-e ainda exige RSA-SHA1, que bibliotecas atuais recusam ao assinar. Por isso a assinatura é montada aqui e
conferida nos testes por uma implementação independente (signxml).
"""

import base64
import hashlib
import re
from datetime import UTC, datetime, timedelta
from functools import lru_cache
from importlib.resources import files
from threading import Lock

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import padding, rsa
from cryptography.x509.oid import NameOID
from lxml import etree
from signxml import DigestAlgorithm, SignatureConfiguration, SignatureMethod, XMLVerifier

NS_NFE = "http://www.portalfiscal.inf.br/nfe"
NS_CTE = "http://www.portalfiscal.inf.br/cte"
NS_MDFE = "http://www.portalfiscal.inf.br/mdfe"
NS_NFSE = "http://www.sped.fazenda.gov.br/nfse"
_DS = "http://www.w3.org/2000/09/xmldsig#"
_C14N = "http://www.w3.org/TR/2001/REC-xml-c14n-20010315"
_ALGORITMOS = {
    "sha1": (hashes.SHA1, hashlib.sha1, _DS + "rsa-sha1", _DS + "sha1"),
    "sha256": (
        hashes.SHA256,
        hashlib.sha256,
        "http://www.w3.org/2001/04/xmldsig-more#rsa-sha256",
        "http://www.w3.org/2001/04/xmlenc#sha256",
    ),
}
_SEGURO = etree.XMLParser(resolve_entities=False, no_network=True)


def ler(xml: bytes | str) -> etree._Element:
    return etree.fromstring(xml.encode() if isinstance(xml, str) else xml, _SEGURO)


def _c14n(el: etree._Element) -> bytes:
    # Reprocessar antes é necessário: o lxml injeta xmlns="" ao canonicalizar um subelemento.
    return etree.tostring(ler(etree.tostring(el, with_tail=False)), method="c14n")


def resumo_c14n(el: etree._Element) -> str:
    return hashlib.sha256(_c14n(el)).hexdigest()


def certificado_teste(nome: str, cnpj: str) -> str:
    """Certificado autoassinado para o simulador. Não é ICP-Brasil e nenhuma SEFAZ o aceita."""
    chave = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    sujeito = x509.Name(
        [
            x509.NameAttribute(NameOID.ORGANIZATION_NAME, "CERTIFICADO DE TESTE SEM VALOR"),
            x509.NameAttribute(NameOID.COMMON_NAME, f"{nome[:45]}:{cnpj}"),
        ]
    )
    agora = datetime.now(UTC)
    cert = (
        x509.CertificateBuilder()
        .subject_name(sujeito)
        .issuer_name(sujeito)
        .public_key(chave.public_key())
        .serial_number(x509.random_serial_number())
        .not_valid_before(agora - timedelta(days=1))
        .not_valid_after(agora + timedelta(days=365))
        .sign(chave, hashes.SHA256())
    )
    pem = chave.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    )
    return (pem + cert.public_bytes(serialization.Encoding.PEM)).decode()


def assinar(xml: etree._Element, alvo: str, pem: str, algoritmo: str = "sha1") -> str:
    """Assina o elemento `alvo` e anexa a assinatura como último filho da raiz."""
    hash_rsa, resumo, uri_assinatura, uri_resumo = _ALGORITMOS[algoritmo]
    chave = serialization.load_pem_private_key(pem.encode(), None)
    cert = x509.load_pem_x509_certificate(pem.encode())
    el = xml.find(f"{{*}}{alvo}")
    digest = base64.b64encode(resumo(_c14n(el)).digest()).decode()
    info = (
        f'<SignedInfo xmlns="{_DS}"><CanonicalizationMethod Algorithm="{_C14N}"/>'
        f'<SignatureMethod Algorithm="{uri_assinatura}"/><Reference URI="#{el.get("Id")}"><Transforms>'
        f'<Transform Algorithm="{_DS}enveloped-signature"/><Transform Algorithm="{_C14N}"/></Transforms>'
        f'<DigestMethod Algorithm="{uri_resumo}"/><DigestValue>{digest}</DigestValue></Reference></SignedInfo>'
    )
    valor = base64.b64encode(chave.sign(_c14n(ler(info)), padding.PKCS1v15(), hash_rsa())).decode()
    x5 = base64.b64encode(cert.public_bytes(serialization.Encoding.DER)).decode()
    xml.append(
        ler(
            f'<Signature xmlns="{_DS}">{info}<SignatureValue>{valor}</SignatureValue><KeyInfo><X509Data>'
            f"<X509Certificate>{x5}</X509Certificate></X509Data></KeyInfo></Signature>"
        )
    )
    return etree.tostring(xml, encoding="unicode")


def conferir(xml: str) -> str:
    """Confere a assinatura com o signxml e devolve o CNPJ do titular do certificado."""
    raiz = ler(xml)
    der = base64.b64decode(raiz.findtext(f"./{{{_DS}}}Signature//{{*}}X509Certificate"))
    cert = x509.load_der_x509_certificate(der)
    XMLVerifier().verify(
        xml.encode(),
        x509_cert=cert,
        id_attribute="Id",
        expect_config=SignatureConfiguration(
            signature_methods=frozenset({SignatureMethod.RSA_SHA1, SignatureMethod.RSA_SHA256}),
            digest_algorithms=frozenset({DigestAlgorithm.SHA1, DigestAlgorithm.SHA256}),
        ),
    )
    return cert.subject.get_attributes_for_oid(NameOID.COMMON_NAME)[0].value.rsplit(":", 1)[-1]


_NFELIB = "nfe/schemas/v4_0/", "cte/schemas/v4_0/", "mdfe/schemas/v3_0/"
ESQUEMAS = {
    "nfe": f"{_NFELIB[0]}nfe_v4.00.xsd",
    "procnfe": f"{_NFELIB[0]}procNFe_v4.00.xsd",
    "inut": f"{_NFELIB[0]}inutNFe_v4.00.xsd",
    "nfe_cancelamento": "nfe_evento_cancel/schemas/v1_0/eventoCancNFe_v1.00.xsd",
    "nfe_carta_correcao": "nfe_evento_cce/schemas/v1_0/CCe_v1.00.xsd",
    "cte": f"{_NFELIB[1]}cte_v4.00.xsd",
    "proccte": f"{_NFELIB[1]}procCTe_v4.00.xsd",
    "cte_evento": f"{_NFELIB[1]}eventoCTe_v4.00.xsd",
    "mdfe": f"{_NFELIB[2]}mdfe_v3.00.xsd",
    "procmdfe": f"{_NFELIB[2]}procMDFe_v3.00.xsd",
    "mdfe_evento": f"{_NFELIB[2]}eventoMDFe_v3.00.xsd",
    "dps": "nfse_1_02/DPS_v1.02.xsd",
    "nfse": "nfse_1_02/NFSe_v1.02.xsd",
    "nfse_evento": "nfse_1_02/pedRegEvento_v1.02.xsd",
}
# Partes que o esquema principal aceita sem conferir e que têm esquema próprio.
_INTERNOS = {
    ("cte", "rodo"): f"{_NFELIB[1]}cteModalRodoviario_v4.00.xsd",
    ("cte_evento", "evCancCTe"): f"{_NFELIB[1]}evCancCTe_v4.00.xsd",
    ("cte_evento", "evCCeCTe"): f"{_NFELIB[1]}evCCeCTe_v4.00.xsd",
    ("mdfe", "rodo"): f"{_NFELIB[2]}mdfeModalRodoviario_v3.00.xsd",
    ("mdfe_evento", "evCancMDFe"): f"{_NFELIB[2]}evCancMDFe_v3.00.xsd",
    ("mdfe_evento", "evEncMDFe"): f"{_NFELIB[2]}evEncMDFe_v3.00.xsd",
    ("mdfe_evento", "evIncCondutorMDFe"): f"{_NFELIB[2]}evIncCondutorMDFe_v3.00.xsd",
}


@lru_cache
def _esquema(caminho: str) -> etree.XMLSchema:
    raiz = files("conector").joinpath("esquemas") if caminho.startswith("nfse_") else files("nfelib")
    return etree.XMLSchema(etree.parse(str(raiz.joinpath(caminho))))


_trava = Lock()


def _conferir_esquema(caminho: str, el: etree._Element) -> list[str]:
    esquema = _esquema(caminho)
    # O registro de erros do lxml é compartilhado pelo esquema: sem trava, um pedido leria o erro de outro.
    with _trava:
        if esquema.validate(el):
            return []
        return [re.sub(r"\{http[^}]*\}", "", e.message) for e in esquema.error_log]


def falhas_leiaute(xml: str, nome: str) -> list[str]:
    raiz = ler(xml)
    falhas = _conferir_esquema(ESQUEMAS[nome], raiz)
    for (principal, tag), caminho in _INTERNOS.items():
        if principal == nome:
            for el in raiz.iter(f"{{*}}{tag}"):
                falhas += _conferir_esquema(caminho, ler(etree.tostring(el, with_tail=False)))
    return falhas
