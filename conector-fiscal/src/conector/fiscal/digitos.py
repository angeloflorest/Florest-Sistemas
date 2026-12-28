"""Dígitos verificadores. O CNPJ alfanumérico usa o valor ASCII menos 48, inclusive na chave de acesso."""

import re


def _mod11(texto: str) -> str:
    soma = sum((ord(c) - 48) * (2 + i % 8) for i, c in enumerate(reversed(texto)))
    resto = soma % 11
    return "0" if resto < 2 else str(11 - resto)


def cnpj_valido(v: str) -> bool:
    if not re.fullmatch(r"[0-9A-Z]{12}[0-9]{2}", v) or len(set(v)) == 1:
        return False
    d1 = _mod11(v[:12])
    return v[12:] == d1 + _mod11(v[:12] + d1)


def cpf_valido(v: str) -> bool:
    if not re.fullmatch(r"\d{11}", v) or len(set(v)) == 1:
        return False
    for n in (9, 10):
        resto = sum(int(v[i]) * (n + 1 - i) for i in range(n)) * 10 % 11 % 10
        if resto != int(v[n]):
            return False
    return True


def gtin_valido(v: str) -> bool:
    if not re.fullmatch(r"\d{8}|\d{12,14}", v):
        return False
    soma = sum(int(c) * (3 if i % 2 == 0 else 1) for i, c in enumerate(reversed(v[:-1])))
    return (10 - soma % 10) % 10 == int(v[-1])


def dv_chave(sem_dv: str) -> str:
    return _mod11(sem_dv)
