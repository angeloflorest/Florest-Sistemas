"""Certificado A1: leitura, conferência, guarda cifrada e conexão autenticada com os órgãos."""

import base64
import json
import os
import re
import ssl
import subprocess
import sys
import tempfile
import threading
from datetime import UTC, datetime
from uuid import UUID

import certifi
from cryptography import x509
from cryptography.exceptions import InvalidTag
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.x509.oid import NameOID, ObjectIdentifier

from .config import config

_OID_CNPJ = ObjectIdentifier("2.16.76.1.3.3")  # campo do CNPJ nos certificados ICP-Brasil


_UM_POR_VEZ = threading.Lock()


def _cnpj(cert: x509.Certificate) -> str | None:
    try:
        nomes = cert.extensions.get_extension_for_class(x509.SubjectAlternativeName).value
        for n in nomes.get_values_for_type(x509.OtherName):
            if n.type_id == _OID_CNPJ:
                if achado := re.search(rb"[0-9A-Z]{12}[0-9]{2}$", n.value):
                    return achado.group().decode()
    except x509.ExtensionNotFound:
        pass
    for cn in cert.subject.get_attributes_for_oid(NameOID.COMMON_NAME):
        if achado := re.search(r":([0-9A-Z]{12}[0-9]{2})$", str(cn.value)):
            return achado.group(1)
    return None


def ler_pfx(arquivo: str, senha: str, cnpj: str) -> tuple[str, datetime, str]:
    """Devolve (PEM, validade, titular). ValueError traz o motivo para mostrar a quem enviou."""
    with _UM_POR_VEZ:
        try:
            r = subprocess.run(
                [sys.executable, "-m", "conector.abrir_pfx"],
                input=json.dumps({"arquivo": arquivo, "senha": senha}),
                capture_output=True,
                text=True,
                timeout=15,
            )
        except subprocess.TimeoutExpired:
            raise ValueError("O certificado demorou demais para abrir. Exporte o arquivo .pfx de novo.") from None
    if r.returncode == 4:
        raise ValueError("O arquivo não contém um certificado A1 com chave privada RSA.")
    if r.returncode:
        raise ValueError("Não foi possível abrir o certificado. Confira o arquivo .pfx em base64 e a senha.")
    pem = r.stdout
    cert = x509.load_pem_x509_certificate(pem.encode())
    agora = datetime.now(UTC)
    if not cert.not_valid_before_utc <= agora < cert.not_valid_after_utc:
        raise ValueError(f"Certificado fora da validade. Venceu ou vence em {cert.not_valid_after_utc:%d/%m/%Y}.")
    dono = _cnpj(cert)
    if not dono:
        raise ValueError("Não há CNPJ neste certificado. Use um e-CNPJ do tipo A1.")
    if dono[:8] != cnpj[:8]:
        raise ValueError("O certificado pertence a outra empresa: a raiz do CNPJ é diferente.")
    titular = cert.subject.get_attributes_for_oid(NameOID.COMMON_NAME)
    return pem, cert.not_valid_after_utc, str(titular[0].value) if titular else dono


def cifrar(pem: str, empresa: UUID) -> bytes:
    nonce = os.urandom(12)
    return nonce + AESGCM(base64.b64decode(config.chave_cofre)).encrypt(nonce, pem.encode(), empresa.bytes)


def decifrar(dados: bytes, empresa: UUID) -> str:
    # O id da empresa entra na conferência: copiar o certificado para outra linha do banco não funciona.
    try:
        aberto = AESGCM(base64.b64decode(config.chave_cofre)).decrypt(dados[:12], dados[12:], empresa.bytes)
    except InvalidTag:
        raise RuntimeError("o certificado não abre com a CHAVE_COFRE atual") from None
    return aberto.decode()


def contexto_tls(pem: str) -> ssl.SSLContext:
    """TLS com certificado de cliente. A identidade do servidor é sempre conferida."""
    ctx = ssl.create_default_context(cafile=certifi.where())
    if config.ca_fisco:
        ctx.load_verify_locations(cafile=config.ca_fisco)
    ctx.minimum_version = ssl.TLSVersion.TLSv1_2
    ctx.post_handshake_auth = True
    # O Python só aceita certificado por arquivo. Este nasce com acesso restrito e é apagado em seguida.
    descritor, caminho = tempfile.mkstemp()
    try:
        with os.fdopen(descritor, "w") as f:
            f.write(pem)
        ctx.load_cert_chain(caminho)
    finally:
        os.unlink(caminho)
    return ctx
