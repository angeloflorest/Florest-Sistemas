"""Cadastro e entrega de webhooks."""

import asyncio
import hashlib
import hmac
import ipaddress
import secrets
import socket
import time
from datetime import timedelta
from urllib.parse import urlsplit
from uuid import UUID

import httpx

from .banco import transacao
from .config import config
from .erros import ErroApi, ErroCampo, invalido

ESPERAS = [timedelta(seconds=s) for s in (10, 60, 300, 1800, 7200, 21600, 43200, 86400)]


def assinar(segredo: str, instante: str, corpo: str) -> str:
    return hmac.new(segredo.encode(), f"{instante}.{corpo}".encode(), hashlib.sha256).hexdigest()


def _destino(url: str) -> str:
    """Resolve o endereço e recusa rede interna. Devolve o IP a usar, para o DNS não mudar no meio do caminho."""
    try:
        httpx.URL(url)
    except httpx.InvalidURL:
        raise ValueError("Endereço inválido.") from None
    partes = urlsplit(url)
    if partes.scheme != "https" and not config.webhook_local:
        raise ValueError("Use um endereço https.")
    if not partes.hostname or partes.username or partes.password:
        raise ValueError("Endereço inválido.")
    porta = partes.port or (443 if partes.scheme == "https" else 80)
    # Só IPv4: há faixas IPv6 que escondem endereços internos.
    try:
        ips = {r[4][0] for r in socket.getaddrinfo(partes.hostname, porta, socket.AF_INET, socket.SOCK_STREAM)}
    except OSError:
        raise ValueError("O endereço não foi encontrado no DNS.") from None
    if not config.webhook_local and any(not ipaddress.ip_address(i).is_global for i in ips):
        raise ValueError("Endereço de rede interna não é permitido.")
    return sorted(ips)[0]


def cadastrar(integrador: UUID, url: str, eventos: list[str]) -> dict:
    try:
        _destino(url)
    except ValueError as e:
        raise invalido([ErroCampo("url", "ENDERECO", str(e))]) from None
    with transacao(integrador) as con:
        return con.execute(
            "INSERT INTO webhook (integrador_id, url, segredo, eventos) VALUES (%s, %s, %s, %s) RETURNING *",
            (integrador, url, "whsec_" + secrets.token_urlsafe(32), eventos),
        ).fetchone()


def listar(integrador: UUID) -> list[dict]:
    with transacao(integrador) as con:
        return con.execute("SELECT * FROM webhook WHERE ativo ORDER BY criado_em").fetchall()


def remover(integrador: UUID, ident: UUID) -> None:
    with transacao(integrador) as con:
        r = con.execute("UPDATE webhook SET ativo = false WHERE id = %s AND ativo RETURNING id", (ident,)).fetchone()
        if not r:
            raise ErroApi(404, "NAO_ENCONTRADO", "Webhook não encontrado para esta chave de acesso.")
        con.execute(
            "UPDATE entrega SET desistiu_em = now(), ultimo_erro = 'webhook removido' "
            "WHERE webhook_id = %s AND entregue_em IS NULL AND desistiu_em IS NULL",
            (ident,),
        )


def entregar_proxima() -> bool:
    """Entrega uma notificação vencida. Devolve False quando a fila está vazia."""
    with transacao(sistema=True) as con:
        # Adia antes de enviar: se o processo cair no meio, a notificação volta sozinha para a fila.
        e = con.execute(
            """UPDATE entrega SET tentativas = tentativas + 1, proxima_em = now() + interval '1 minute'
               WHERE id = (SELECT e.id FROM entrega e JOIN webhook w ON w.id = e.webhook_id
                           WHERE e.entregue_em IS NULL AND e.desistiu_em IS NULL
                             AND e.proxima_em <= now() AND w.pausa_ate <= now()
                           ORDER BY e.proxima_em FOR UPDATE OF e SKIP LOCKED LIMIT 1) RETURNING *"""
        ).fetchone()
        if not e:
            return False
        w = con.execute("SELECT url, segredo FROM webhook WHERE id = %s", (e["webhook_id"],)).fetchone()
    erro = _enviar(w["url"], w["segredo"], str(e["id"]), e["corpo"])
    with transacao(sistema=True) as con:
        if erro is None:
            con.execute("UPDATE entrega SET entregue_em = now(), ultimo_erro = NULL WHERE id = %s", (e["id"],))
            return True
        # Um destino com problema descansa, para não ocupar a vez dos outros.
        con.execute("UPDATE webhook SET pausa_ate = now() + interval '30 seconds' WHERE id = %s", (e["webhook_id"],))
        if e["tentativas"] > len(ESPERAS):
            con.execute("UPDATE entrega SET desistiu_em = now(), ultimo_erro = %s WHERE id = %s", (erro, e["id"]))
        else:
            con.execute(
                "UPDATE entrega SET proxima_em = now() + %s, ultimo_erro = %s WHERE id = %s",
                (ESPERAS[e["tentativas"] - 1], erro, e["id"]),
            )
    return True


PRAZO = 10  # segundos, do início ao fim


def _enviar(url: str, segredo: str, ident: str, corpo: str) -> str | None:
    """Devolve None se entregou, ou o motivo da falha. Toda falha conta como tentativa."""
    try:
        situacao = asyncio.run(_postar(url, segredo, ident, corpo))
        return None if 200 <= situacao < 300 else f"HTTP {situacao}"
    except Exception as e:
        return f"{type(e).__name__}: {e}"[:300]


async def _postar(url: str, segredo: str, ident: str, corpo: str) -> int:
    instante = str(int(time.time()))
    ip, original = _destino(url), httpx.URL(url)
    cabecalhos = {
        "Host": original.netloc.decode(),
        "Content-Type": "application/json",
        "X-Conector-Id": ident,
        "X-Conector-Assinatura": f"t={instante},v1={assinar(segredo, instante, corpo)}",
    }
    # O prazo vale para a troca inteira, e o corpo da resposta nem é lido: só importa o código.
    async with asyncio.timeout(PRAZO), httpx.AsyncClient(timeout=PRAZO, trust_env=False) as c:
        async with c.stream(
            "POST",
            original.copy_with(host=ip),
            content=corpo.encode(),
            headers=cabecalhos,
            extensions={"sni_hostname": original.host},
        ) as r:
            return r.status_code
