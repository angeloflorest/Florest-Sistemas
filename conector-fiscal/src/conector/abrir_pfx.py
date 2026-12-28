"""Abre um .pfx em processo separado: o próprio arquivo define quanto cálculo exige, e um hostil exigiria horas."""

import base64
import json
import sys

from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.rsa import RSAPrivateKey
from cryptography.hazmat.primitives.serialization import pkcs12


def main() -> int:
    pedido = json.load(sys.stdin)
    try:
        dados = base64.b64decode(pedido["arquivo"], validate=True)
        chave, cert, cadeia = pkcs12.load_key_and_certificates(dados, pedido["senha"].encode())
    except ValueError:
        return 3
    if not isinstance(chave, RSAPrivateKey) or cert is None:
        return 4
    pem = chave.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()
    )
    for c in (cert, *cadeia):
        pem += c.public_bytes(serialization.Encoding.PEM)
    sys.stdout.write(pem.decode())
    return 0


if __name__ == "__main__":
    sys.exit(main())
