"""Casos de uso: emitir, processar, cancelar, corrigir e inutilizar."""

import base64
import hashlib
import logging
import re
import threading
from datetime import UTC, date, datetime, timedelta
from uuid import UUID, uuid4

import psycopg
from psycopg.types.json import Jsonb

from . import autorizador as fisco
from . import certificados
from .banco import transacao
from .config import config
from .erros import ErroApi, ErroCampo, invalido
from .fiscal import assinatura, calculo, enderecos, pdf, transporte, xml
from .fiscal.digitos import cpf_valido
from .fiscal.tabelas import UF_IBGE
from .modelos import (
    CTeEntrada,
    EmpresaEntrada,
    MDFeEntrada,
    NFCeEntrada,
    NFeEntrada,
    NFSeEntrada,
    Notificacao,
    Tipo,
    TipoNotificacao,
)

log = logging.getLogger("conector")
TIPO_DE = {
    NFeEntrada: Tipo.NFE,
    NFCeEntrada: Tipo.NFCE,
    NFSeEntrada: Tipo.NFSE,
    CTeEntrada: Tipo.CTE,
    MDFeEntrada: Tipo.MDFE,
}
MODELO = {"NFE": "55", "NFCE": "65"}
TRAVA = timedelta(minutes=5)  # maior que a soma dos tempos de espera da rede


def _nao_achou(oque: str) -> ErroApi:
    return ErroApi(404, "NAO_ENCONTRADO", f"{oque} não encontrado para esta chave de acesso.")


def resumo(rota: str, corpo) -> str:
    return hashlib.sha256((rota + corpo.model_dump_json()).encode()).hexdigest()


def _repetida(con, integrador: UUID, chave: str, digest: str) -> UUID | None:
    """Trava a chave até o fim da transação e devolve o recurso já criado por ela, se houver."""
    con.execute("SELECT pg_advisory_xact_lock(hashtextextended(%s, 0))", (f"{integrador}:{chave}",))
    r = con.execute("SELECT resumo, recurso_id FROM idempotencia WHERE chave = %s", (chave,)).fetchone()
    if r and r["resumo"] != digest:
        raise ErroApi(409, "CHAVE_REUTILIZADA", "Esta Idempotency-Key já foi usada com outro conteúdo.")
    return r and r["recurso_id"]


def _guardar_chave(con, integrador: UUID, chave: str, digest: str, recurso: UUID) -> None:
    con.execute("INSERT INTO idempotencia VALUES (%s, %s, %s, %s)", (integrador, chave, digest, recurso))


# ---------- empresas ----------


def atualizar_empresa(integrador: UUID, ident: UUID, e: EmpresaEntrada) -> dict:
    if erros := calculo.validar_empresa(e):
        raise invalido(erros)
    with transacao(integrador) as con:
        atual = _empresa_da_rota(con, ident)
        if atual["cnpj"] != e.cnpj:
            raise ErroApi(409, "CNPJ_IMUTAVEL", "O CNPJ da empresa não pode ser alterado. Cadastre outra empresa.")
        r = con.execute(
            "UPDATE empresa SET dados = %s WHERE id = %s RETURNING *",
            (Jsonb(e.model_dump(mode="json")), ident),
        ).fetchone()
    return _empresa_json(r)


def cadastrar_empresa(integrador: UUID, e: EmpresaEntrada) -> dict:
    if erros := calculo.validar_empresa(e):
        raise invalido(erros)
    teste = assinatura.certificado_teste(e.razao_social, e.cnpj) if config.simulado else None
    try:
        with transacao(integrador) as con:
            r = con.execute(
                "INSERT INTO empresa (integrador_id, cnpj, dados, certificado_teste) VALUES (%s, %s, %s, %s) RETURNING *",
                (integrador, e.cnpj, Jsonb(e.model_dump(mode="json")), teste),
            ).fetchone()
    except psycopg.errors.UniqueViolation:
        raise ErroApi(409, "CNPJ_INDISPONIVEL", "Este CNPJ não pode ser cadastrado por esta chave de acesso.") from None
    return _empresa_json(r)


def _empresa_json(r: dict) -> dict:
    if config.simulado:
        situacao = "TESTE"
    elif not r["certificado_cifrado"]:
        situacao = "AUSENTE"
    else:
        situacao = "VENCIDO" if r["certificado_validade"] <= datetime.now(UTC) else "VALIDO"
    return {
        **r["dados"],
        "id": r["id"],
        "criada_em": r["criada_em"],
        "certificado": {
            "situacao": situacao,
            "titular": r["certificado_titular"],
            "validade": r["certificado_validade"],
        },
        "producao_liberada": r["producao_liberada_por"] is not None,
    }


def _empresa_da_rota(con, ident: UUID) -> dict:
    r = con.execute("SELECT * FROM empresa WHERE id = %s", (ident,)).fetchone()
    if not r:
        raise _nao_achou("Empresa")
    return r


def guardar_certificado(integrador: UUID, ident: UUID, arquivo: str, senha: str) -> dict:
    if config.simulado:
        raise ErroApi(409, "SIMULACAO", "Na simulação o conector usa um certificado próprio. Não envie o verdadeiro.")
    with transacao(integrador) as con:
        cnpj = _empresa_da_rota(con, ident)["cnpj"]
    try:
        pem, validade, titular = certificados.ler_pfx(arquivo, senha, cnpj)
    except ValueError as e:
        raise invalido([ErroCampo("arquivo", "CERTIFICADO", str(e))]) from None
    with transacao(integrador) as con:
        r = con.execute(
            """UPDATE empresa SET certificado_cifrado = %s, certificado_validade = %s, certificado_titular = %s
               WHERE id = %s RETURNING *""",
            (certificados.cifrar(pem, ident), validade, titular, ident),
        ).fetchone()
    return _empresa_json(r)


def ajustar_serie(integrador: UUID, ident: UUID, p) -> dict:
    """Para quem já emitia em outro sistema. Só avança: voltar repetiria números."""
    with transacao(integrador) as con:
        _empresa_da_rota(con, ident)
        r = con.execute(
            """INSERT INTO serie VALUES (%s, %s, %s, %s, %s)
               ON CONFLICT (empresa_id, tipo, serie) DO UPDATE SET proximo = excluded.proximo
               WHERE serie.proximo <= excluded.proximo RETURNING proximo""",
            (integrador, ident, p.tipo, p.serie, p.proximo_numero),
        ).fetchone()
        if not r:
            raise ErroApi(409, "NUMERO_JA_USADO", "O conector já passou deste número. Informe um maior.")
    return p.model_dump()


# Vagas para falar com o órgão dentro da própria requisição. Sem vaga, a nota segue pela fila: um órgão lento não pode
# ocupar todas as linhas de execução da API.
_VAGAS = threading.BoundedSemaphore(20)


def _tentar_agora(processar, ident: UUID) -> None:
    if _VAGAS.acquire(blocking=False):
        try:
            processar(ident)
        finally:
            _VAGAS.release()


def _pem(reg: dict) -> str:
    """Certificado da empresa pronto para uso."""
    if config.simulado:
        return reg["certificado_teste"]
    return certificados.decifrar(bytes(reg["certificado_cifrado"]), reg["id"])


def _impedimentos(reg: dict) -> list[ErroCampo]:
    """O que falta para esta empresa emitir no ambiente atual."""
    if config.simulado:
        return []
    erros = []
    if not reg["certificado_cifrado"]:
        texto = "Envie o certificado A1 em PUT /v1/empresas/{id}/certificado."
        erros.append(ErroCampo("empresa_id", "CERTIFICADO_AUSENTE", texto))
    elif reg["certificado_validade"] <= datetime.now(UTC):
        erros.append(ErroCampo("empresa_id", "CERTIFICADO_VENCIDO", "O certificado venceu. Envie o novo."))
    if config.ambiente == "producao" and not reg["producao_liberada_por"]:
        texto = "A empresa ainda não foi liberada para emitir com valor fiscal."
        erros.append(ErroCampo("empresa_id", "PRODUCAO_NAO_LIBERADA", texto))
    return erros


def testar_conexao(integrador: UUID, ident: UUID, tipo: str) -> dict:
    with transacao(integrador) as con:
        reg = _empresa_da_rota(con, ident)
    uf = reg["dados"]["endereco"]["uf"]
    saida = {
        "tipo": tipo,
        "orgao": "Sefin Nacional" if tipo == "NFSE" else enderecos.autorizador_de(tipo, uf),
        "ambiente": config.ambiente,
        "disponivel": False,
        "retorno_fisco": None,
        "detalhe": None,
    }
    if erros := [e for e in _impedimentos(reg) if e.codigo.startswith("CERTIFICADO")]:
        return saida | {"detalhe": erros[0].mensagem}
    if not _VAGAS.acquire(blocking=False):
        raise ErroApi(503, "OCUPADO", "Há muitas chamadas aguardando os órgãos. Tente em alguns segundos.")
    try:
        r = fisco.atual().situacao(tipo, uf, _pem(reg))
    except fisco.SemResposta as e:
        return saida | {"detalhe": str(e)}
    finally:
        _VAGAS.release()
    retorno = {"codigo": r.codigo, "motivo": r.motivo or ""} if r.codigo else None
    return saida | {"disponivel": r.disponivel, "retorno_fisco": retorno, "detalhe": r.detalhe}


def listar_empresas(integrador: UUID) -> list[dict]:
    with transacao(integrador) as con:
        return [_empresa_json(r) for r in con.execute("SELECT * FROM empresa ORDER BY criada_em LIMIT 500")]


def _empresa(con, ident: UUID) -> dict:
    r = con.execute("SELECT * FROM empresa WHERE id = %s", (ident,)).fetchone()
    if not r:
        raise ErroApi(
            422,
            "DADOS_INVALIDOS",
            "1 problema(s) encontrado(s). Nada foi emitido.",
            [ErroCampo("empresa_id", "NAO_ENCONTRADA", "Empresa não cadastrada para esta chave de acesso.")],
        )
    return r


# ---------- emissão ----------


def _calcular(empresa: EmpresaEntrada, p) -> tuple[calculo.Calculo, list[ErroCampo]]:
    if isinstance(p, NFSeEntrada):
        return calculo.calcular_servico(empresa, p)
    if isinstance(p, CTeEntrada):
        return transporte.calcular_cte(empresa, p)
    if isinstance(p, MDFeEntrada):
        return transporte.calcular_mdfe(empresa, p)
    return calculo.calcular_mercadoria(empresa, p)


def _totais_json(c: calculo.Calculo) -> dict:
    return {k: f"{v:.2f}" for k, v in c.totais.items()}


def _gerar_xml(empresa: EmpresaEntrada, pem: str, p, calc, numero: int) -> tuple[str, str]:
    """Monta, assina e confere no leiaute oficial. Falha aqui não consome número."""
    if isinstance(p, NFSeEntrada):
        raiz, ident = xml.montar_dps(empresa, p, calc, numero)
        texto, esquema = assinatura.assinar(raiz, "infDPS", pem, "sha256"), "dps"
    elif isinstance(p, CTeEntrada):
        raiz, ident = transporte.montar_cte(empresa, p, calc, numero)
        texto, esquema = assinatura.assinar(raiz, "infCte", pem), "cte"
    elif isinstance(p, MDFeEntrada):
        raiz, ident = transporte.montar_mdfe(empresa, p, calc, numero)
        texto, esquema = assinatura.assinar(raiz, "infMDFe", pem), "mdfe"
    else:
        raiz, ident = xml.montar_nota(empresa, p, calc, numero)
        texto, esquema = assinatura.assinar(raiz, "infNFe", pem), "nfe"
    if falhas := assinatura.falhas_leiaute(texto, esquema):
        raise invalido([ErroCampo("", "LEIAUTE", f) for f in falhas[:20]])
    return texto, ident


def validar(integrador: UUID, p) -> dict:
    with transacao(integrador) as con:
        reg = _empresa(con, p.empresa_id)
    empresa = EmpresaEntrada(**reg["dados"])
    calc, erros = _calcular(empresa, p)
    erros = _impedimentos(reg) + erros
    if not erros:
        try:
            _gerar_xml(empresa, _pem(reg), p, calc, 1)
        except ErroApi as e:
            erros = e.erros
    return {"valido": not erros, "erros": erros, "totais": None if erros else _totais_json(calc)}


def emitir(integrador: UUID, p, chave: str, cenario: str) -> dict:
    tipo = TIPO_DE[type(p)]
    if cenario != "autorizar" and not config.simulado:
        raise invalido([ErroCampo("X-Simular", "NAO_PERMITIDO", "Este cabeçalho só existe na simulação.")])
    digest = resumo(f"emitir/{tipo}/{cenario}", p)
    with transacao(integrador) as con:
        if ja := _repetida(con, integrador, chave, digest):
            ident = ja
        else:
            ident = _criar(con, integrador, tipo, p, cenario)
            _guardar_chave(con, integrador, chave, digest, ident)
    # A nota já está gravada. Se este processo cair a partir daqui, o worker retoma.
    if not ja:
        _tentar_agora(processar, ident)
    return obter(integrador, ident)


def _criar(con, integrador: UUID, tipo: Tipo, p, cenario: str) -> UUID:
    reg = _empresa(con, p.empresa_id)
    empresa = EmpresaEntrada(**reg["dados"])
    calc, erros = _calcular(empresa, p)
    if erros := _impedimentos(reg) + erros:
        raise invalido(erros)
    # A trava da série vem antes da busca pela referência e serializa vendas iguais com chaves diferentes.
    n = con.execute(
        """INSERT INTO serie VALUES (%s, %s, %s, %s, 2)
           ON CONFLICT (empresa_id, tipo, serie) DO UPDATE SET proximo = serie.proximo + 1
           RETURNING proximo - 1 AS n""",
        (integrador, p.empresa_id, tipo, p.serie),
    ).fetchone()["n"]
    viva = con.execute(
        "SELECT id FROM documento WHERE empresa_id=%s AND tipo=%s AND referencia=%s AND status <> 'REJEITADO'",
        (p.empresa_id, tipo, p.referencia),
    ).fetchone()
    if viva:
        raise ErroApi(
            409,
            "REFERENCIA_JA_EMITIDA",
            "Já existe documento para esta referência. Consulte-o.",
            documento_id=viva["id"],
        )
    texto, id_envio = _gerar_xml(empresa, _pem(reg), p, calc, n)
    nfse = tipo == Tipo.NFSE
    try:
        with con.transaction():
            r = con.execute(
                """INSERT INTO documento (integrador_id, empresa_id, tipo, referencia, serie, numero_envio, numero, id_envio,
                                          chave, totais, entrada, xml_envio, cenario, emitido_em)
                   VALUES (%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s,%s) RETURNING id""",
                (
                    integrador, p.empresa_id, tipo, p.referencia, p.serie, n, None if nfse else n, id_envio,
                    None if nfse else id_envio, Jsonb(_totais_json(calc)), Jsonb(p.model_dump(mode="json")), texto,
                    cenario, calc.emissao,
                ),
            ).fetchone()  # fmt: skip
    except psycopg.errors.UniqueViolation:
        raise ErroApi(409, "REFERENCIA_JA_EMITIDA", "Já existe documento para esta referência. Consulte-o.") from None
    _registrar(con, integrador, r["id"], 1, "PROCESSANDO", "Validado, numerado e assinado")
    return r["id"]


def _registrar(con, integrador, doc, versao: int, status: str, detalhe: str) -> None:
    con.execute(
        "INSERT INTO historico (integrador_id, documento_id, versao, status, detalhe) VALUES (%s,%s,%s,%s,%s)",
        (integrador, doc, versao, status, detalhe),
    )


def processar(ident: UUID, somente_consulta: bool = False) -> bool:
    """Leva um documento pendente até a decisão do fisco. Seguro para repetir e para rodar em paralelo."""
    with transacao(sistema=True) as con:
        doc = _reivindicar(con, "documento", ident)
        if not doc:
            return False
        reg = con.execute("SELECT * FROM empresa WHERE id = %s", (doc["empresa_id"],)).fetchone()
    orgao = fisco.atual()
    try:
        doc |= {"empresa": reg["dados"], "pem": _pem(reg)}
        decisao = orgao.consultar(doc) if doc["transmitido_em"] else None
        if decisao is None:
            if somente_consulta or doc.get("revisao_necessaria"):
                raise fisco.RequerRevisao("A consulta não confirmou a situação. Nenhuma NFC-e foi retransmitida.")
            with transacao(sistema=True) as con:
                con.execute("UPDATE documento SET transmitido_em = now() WHERE id = %s", (ident,))
            decisao = orgao.autorizar(doc)
        _decidir(ident, decisao)
    except Exception as e:
        _adiar("documento", ident, doc["tentativas"], e)
        return False
    return True


def _adiar(tabela: str, ident: UUID, tentativas: int, erro: Exception) -> None:
    """Sem decisão: guarda o motivo e volta para a fila. O intervalo dobra até 5 minutos."""
    if isinstance(erro, fisco.SemResposta):
        motivo = str(erro)
    else:
        log.exception("falha ao processar %s %s", tabela, ident)
        motivo = f"falha interna em análise: {erro}" if isinstance(erro, RuntimeError) else "falha interna em análise"
    espera = getattr(erro, "espera", None) or timedelta(seconds=min(2 ** min(tentativas, 9), 300))
    with transacao(sistema=True) as con:
        con.execute(
            f"UPDATE {tabela} SET trava_ate = NULL, proxima_em = now() + %s, pendencia = %s"
            + (", revisao_necessaria = revisao_necessaria OR %s" if tabela == "documento" else "")
            + " WHERE id = %s AND status = 'PROCESSANDO'",
            (espera, motivo[:500], *([isinstance(erro, fisco.RequerRevisao)] if tabela == "documento" else []), ident),
        )


def _reivindicar(con, tabela: str, ident: UUID) -> dict | None:
    return con.execute(
        f"""UPDATE {tabela} SET trava_ate = now() + %s, tentativas = tentativas + 1
            WHERE id = %s AND status = 'PROCESSANDO' AND (trava_ate IS NULL OR trava_ate < now()) RETURNING *""",
        (TRAVA, ident),
    ).fetchone()


def _decidir(ident: UUID, d: fisco.Decisao) -> None:
    status = "AUTORIZADO" if d.autorizado else "REJEITADO"
    with transacao(sistema=True) as con:
        atual = con.execute("SELECT * FROM documento WHERE id = %s FOR UPDATE", (ident,)).fetchone()
        if not atual or atual["status"] != "PROCESSANDO":
            return
        if atual["tipo"] == "NFCE":
            if d.autorizado and not (
                d.codigo in {"100", "150"}
                and d.chave == atual["id_envio"]
                and d.numero == atual["numero_envio"]
                and re.fullmatch(r"(?:\d{15}|\d{17})", d.protocolo or "")
                and d.xml
                and atual["xml_envio"] in d.xml
                and d.quando
                and d.quando.tzinfo is not None
            ):
                raise fisco.RequerRevisao("Autorização de NFC-e incompleta ou divergente do documento original.")
            if d.autorizado and assinatura.falhas_leiaute(d.xml, "procnfe"):
                raise fisco.RequerRevisao("XML autorizado da NFC-e inválido. Requer conciliação.")
            if not d.autorizado:
                from .sefaz import REJEICOES_NFCE

                if d.codigo not in REJEICOES_NFCE:
                    raise fisco.RequerRevisao(f"{d.codigo} {d.motivo}. Requer conciliação antes de nova emissão.")
        r = con.execute(
            """UPDATE documento SET status=%s, versao=versao+1, retorno_codigo=%s, retorno_motivo=%s, protocolo=%s,
                      chave=coalesce(chave, %s), numero=coalesce(numero, %s), xml_autorizado=%s, autorizado_em=%s,
                      trava_ate=NULL, pendencia=NULL, revisao_necessaria=false
               WHERE id=%s AND status='PROCESSANDO' RETURNING *""",
            (status, d.codigo, d.motivo, d.protocolo, d.chave, d.numero, d.xml, d.quando, ident),
        ).fetchone()
        if r:
            _registrar(con, r["integrador_id"], ident, r["versao"], status, f"{d.codigo} {d.motivo}")
            notificar(con, r)


# ---------- consulta ----------


def documento_json(r: dict) -> dict:
    base = f"/v1/documentos/{r['id']}"
    pronto = r["xml_autorizado"] is not None
    codigo = r["retorno_codigo"]
    return {
        **{c: r[c] for c in ("id", "referencia", "empresa_id", "tipo", "status", "versao", "serie", "numero")},
        **{c: r[c] for c in ("protocolo", "totais", "emitido_em", "autorizado_em")},
        # Antes da autorização a chave existe, mas ainda não vale: só é devolvida quando há decisão favorável.
        "chave": r["chave"] if pronto else None,
        "retorno_fisco": {"codigo": codigo, "motivo": r["retorno_motivo"]} if codigo else None,
        "ambiente": config.ambiente,
        "pendencia": r["pendencia"] if r["status"] == "PROCESSANDO" else None,
        "revisao_necessaria": r.get("revisao_necessaria", False),
        "links": {
            "consulta": base,
            "xml": f"{base}/xml" if pronto else None,
            "pdf": f"{base}/pdf" if pronto else None,
        },
    }


def _documento(con, ident: UUID, trava: str = "") -> dict:
    r = con.execute(f"SELECT * FROM documento WHERE id = %s {trava}", (ident,)).fetchone()
    if not r:
        raise _nao_achou("Documento")
    return r


def obter(integrador: UUID, ident: UUID) -> dict:
    with transacao(integrador) as con:
        return documento_json(_documento(con, ident))


def recuperar_nfce(integrador: UUID, empresa_id: UUID, referencia: str) -> dict:
    """Recupera a venda sem ID remoto. Ausência não autoriza emissão em outro motor."""
    with transacao(integrador) as con:
        _empresa_da_rota(con, empresa_id)
        doc = con.execute(
            """SELECT * FROM documento WHERE empresa_id=%s AND tipo='NFCE' AND referencia=%s
               ORDER BY (status <> 'REJEITADO') DESC, criado_em DESC, id DESC LIMIT 1""",
            (empresa_id, referencia),
        ).fetchone()
    if not doc:
        raise ErroApi(
            404,
            "NAO_ENCONTRADO",
            "NFC-e não localizada. Isso não libera reemissão: uma requisição anterior pode estar em curso.",
        )
    return documento_json(doc)


def conciliar_nfce(integrador: UUID, ident: UUID) -> dict:
    """Consulta a SEFAZ; nunca retransmite nem cria outra nota."""
    with transacao(integrador) as con:
        doc = _documento(con, ident)
    if doc["tipo"] != "NFCE":
        raise ErroApi(409, "NAO_PERMITIDO", "Esta conciliação é exclusiva da NFC-e.")
    if doc["status"] == "PROCESSANDO" and doc["proxima_em"] <= datetime.now(UTC):
        _tentar_agora(lambda numero: processar(numero, somente_consulta=True), ident)
    return obter(integrador, ident)


def listar(integrador: UUID, filtros: dict, limite: int, cursor: str | None) -> dict:
    partes, valores = ["true"], []
    for coluna, valor in filtros.items():
        if valor is not None:
            partes.append(f"{coluna} = %s")
            valores.append(valor)
    if cursor:
        try:
            quando, ident = base64.urlsafe_b64decode(cursor).decode().split("|")
            valores += [datetime.fromisoformat(quando), UUID(ident)]
        except ValueError:
            raise ErroApi(400, "CURSOR_INVALIDO", "Use o valor de proximo_cursor sem alterar.") from None
        partes.append("(criado_em, id) < (%s, %s)")
    with transacao(integrador) as con:
        linhas = con.execute(
            f"SELECT * FROM documento WHERE {' AND '.join(partes)} ORDER BY criado_em DESC, id DESC LIMIT %s",
            (*valores, limite + 1),
        ).fetchall()
    proximo = None
    if len(linhas) > limite:
        linhas = linhas[:limite]
        u = linhas[-1]
        proximo = base64.urlsafe_b64encode(f"{u['criado_em'].isoformat()}|{u['id']}".encode()).decode()
    return {"itens": [documento_json(r) for r in linhas], "proximo_cursor": proximo}


def arquivo(integrador: UUID, ident: UUID, formato: str) -> tuple[bytes, str]:
    with transacao(integrador) as con:
        r = _documento(con, ident)
    if not r["xml_autorizado"]:
        raise ErroApi(409, "SEM_ARQUIVO", f"O documento está {r['status']}. O arquivo só existe após a autorização.")
    if formato == "xml":
        return r["xml_autorizado"].encode(), r["chave"]
    return pdf.gerar(r["tipo"], r["xml_autorizado"], r["status"] == "CANCELADO"), r["chave"]


def historico(integrador: UUID, ident: UUID) -> list[dict]:
    with transacao(integrador) as con:
        _documento(con, ident)
        return con.execute("SELECT * FROM historico WHERE documento_id = %s ORDER BY versao", (ident,)).fetchall()


# ---------- eventos ----------


def _evento_json(r: dict) -> dict:
    codigo = r["retorno_codigo"]
    retorno = {"codigo": codigo, "motivo": r["retorno_motivo"]} if codigo else None
    return {**r, "retorno_fisco": retorno, "pendencia": r["pendencia"] if r["status"] == "PROCESSANDO" else None}


def eventos(integrador: UUID, ident: UUID) -> list[dict]:
    with transacao(integrador) as con:
        _documento(con, ident)
        linhas = con.execute("SELECT * FROM evento WHERE documento_id = %s ORDER BY registrado_em", (ident,))
        return [_evento_json(r) for r in linhas]


def _ler(integrador: UUID, tabela: str, ident: UUID) -> dict:
    with transacao(integrador) as con:
        return _evento_json(con.execute(f"SELECT * FROM {tabela} WHERE id = %s", (ident,)).fetchone())


FINAIS = {"CANCELAMENTO": "CANCELADO", "ENCERRAMENTO": "ENCERRADO"}
PERMITIDOS = {
    "CANCELAMENTO": (("NFE", "NFCE", "NFSE", "CTE", "MDFE"), "Este documento não pode ser cancelado."),
    "CARTA_CORRECAO": (("NFE", "CTE"), "Carta de correção só existe para NF-e e CT-e."),
    "ENCERRAMENTO": (("MDFE",), "Encerramento só existe para MDF-e."),
    "CONDUTOR": (("MDFE",), "Inclusão de condutor só existe para MDF-e."),
}


def registrar_evento(
    integrador: UUID, ident: UUID, tipo: str, dados: dict, texto: str, idem: tuple[str, str] | None = None
) -> dict:
    """Grava o evento assinado e o envia ao órgão. Sem resposta, o worker continua."""
    with transacao(integrador) as con:
        if idem and (ja := _repetida(con, integrador, *idem)):
            novo, evento = None, ja
        else:
            novo, evento = _criar_evento(con, integrador, ident, tipo, dados, texto)
            if idem:
                _guardar_chave(con, integrador, *idem, evento)
    if novo:
        _tentar_agora(processar_evento, evento)
    return _ler(integrador, "evento", evento)


def _criar_evento(con, integrador, ident, tipo, dados, texto) -> tuple[bool, UUID]:
    doc = _documento(con, ident, "FOR UPDATE")
    tipos, recusa = PERMITIDOS[tipo]
    if doc["tipo"] not in tipos:
        raise ErroApi(409, "NAO_PERMITIDO", recusa)
    vivos = con.execute("SELECT * FROM evento WHERE documento_id = %s AND status <> 'REJEITADO'", (ident,)).fetchall()
    if tipo in FINAIS and (igual := next((e for e in vivos if e["tipo"] == tipo), None)):
        return False, igual["id"]  # repetir cancelamento ou encerramento devolve o que já existe
    if doc["status"] != "AUTORIZADO":
        raise ErroApi(409, "SITUACAO", f"O documento precisa estar AUTORIZADO. Situação: {doc['status']}.")
    if any(e["status"] == "PROCESSANDO" for e in vivos):
        raise ErroApi(409, "EVENTO_EM_ANDAMENTO", "Há outro evento deste documento aguardando o órgão.")
    sequencia = sum(e["tipo"] == tipo for e in vivos) + 1
    if tipo == "CARTA_CORRECAO" and sequencia > 20:
        raise ErroApi(409, "LIMITE", "O limite é de 20 cartas de correção por documento.")
    reg = _empresa(con, doc["empresa_id"])
    if erros := _impedimentos(reg):
        raise invalido(erros)
    empresa = EmpresaEntrada(**reg["dados"])
    quando = calculo.momento(None, empresa.endereco.uf)
    argumentos = (doc["chave"], empresa.cnpj, tipo, sequencia, quando, dados, doc["protocolo"])
    alvo, algoritmo = "infEvento", "sha1"
    if doc["tipo"] == "NFSE":
        raiz = xml.montar_evento_nfse(doc["chave"], empresa.cnpj, quando, texto)
        alvo, algoritmo, esquema = "infPedReg", "sha256", "nfse_evento"
    elif doc["tipo"] in ("CTE", "MDFE"):
        raiz, esquema = transporte.montar_evento(doc["tipo"], *argumentos), f"{doc['tipo'].lower()}_evento"
    else:
        raiz, esquema = xml.montar_evento(*argumentos), f"nfe_{tipo.lower()}"
    assinado = assinatura.assinar(raiz, alvo, _pem(reg), algoritmo)
    # Os esquemas públicos dos eventos da NF-e ainda só aceitam CNPJ numérico; para o alfanumérico não há como conferir.
    conferivel = empresa.cnpj.isdigit() or not esquema.startswith("nfe_")
    if conferivel and (f := assinatura.falhas_leiaute(assinado, esquema)):
        raise invalido([ErroCampo("", "LEIAUTE", x) for x in f])
    r = con.execute(
        """INSERT INTO evento (integrador_id, documento_id, tipo, sequencia, status, texto, xml)
           VALUES (%s, %s, %s, %s, 'PROCESSANDO', %s, %s) RETURNING id""",
        (integrador, ident, tipo, sequencia, texto, assinado),
    ).fetchone()
    return True, r["id"]


def processar_evento(ident: UUID) -> bool:
    with transacao(sistema=True) as con:
        ev = _reivindicar(con, "evento", ident)
        if not ev:
            return False
        doc = _documento(con, ev["documento_id"])
        reg = con.execute("SELECT * FROM empresa WHERE id = %s", (doc["empresa_id"],)).fetchone()
    try:
        # Reenviar é seguro: o identificador do evento é o mesmo e o órgão recusa duplicidade.
        d = fisco.atual().evento(doc | {"empresa": reg["dados"], "pem": _pem(reg)}, ev)
    except Exception as e:
        _adiar("evento", ident, ev["tentativas"], e)
        return False
    with transacao(sistema=True) as con:
        feito = con.execute(
            """UPDATE evento SET status = %s, protocolo = %s, retorno_codigo = %s, retorno_motivo = %s,
                      registrado_em = clock_timestamp(), trava_ate = NULL, pendencia = NULL
               WHERE id = %s AND status = 'PROCESSANDO' RETURNING id""",
            ("REGISTRADO" if d.autorizado else "REJEITADO", d.protocolo, d.codigo, d.motivo, ident),
        ).fetchone()
        if feito and d.autorizado and ev["tipo"] in FINAIS:
            status = FINAIS[ev["tipo"]]
            novo = con.execute(
                "UPDATE documento SET status = %s, versao = versao + 1 WHERE id = %s RETURNING *", (status, doc["id"])
            ).fetchone()
            _registrar(con, doc["integrador_id"], doc["id"], novo["versao"], status, f"{d.codigo} {d.motivo}")
            notificar(con, novo)
    return True


def cancelar(integrador: UUID, ident: UUID, justificativa: str) -> dict:
    return registrar_evento(integrador, ident, "CANCELAMENTO", {"texto": justificativa}, justificativa)


def corrigir(integrador: UUID, ident: UUID, p, idem: tuple[str, str]) -> dict:
    with transacao(integrador) as con:
        cte = _documento(con, ident)["tipo"] == "CTE"
    usar, evitar = ("alteracoes", "correcao") if cte else ("correcao", "alteracoes")
    if not getattr(p, usar) or getattr(p, evitar):
        raise invalido([ErroCampo(usar, "OBRIGATORIO", f"Neste documento informe {usar}, sem {evitar}.")])
    if cte:
        dados = {"alteracoes": [a.model_dump() for a in p.alteracoes]}
        texto = "; ".join(f"{a.grupo}/{a.campo}: {a.valor}" for a in p.alteracoes)
    else:
        dados, texto = {"texto": p.correcao}, p.correcao
    return registrar_evento(integrador, ident, "CARTA_CORRECAO", dados, texto, idem)


def encerrar(integrador: UUID, ident: UUID, p) -> dict:
    data = (p.data or calculo.momento(None, "MG").date()).isoformat()
    if p.codigo_municipio[:2] not in UF_IBGE.values():
        raise invalido([ErroCampo("codigo_municipio", "MUNICIPIO_UF", "Código de município inexistente.")])
    if date.fromisoformat(data) > calculo.momento(None, "MG").date():
        raise invalido([ErroCampo("data", "DATA", "O encerramento não pode ser no futuro.")])
    dados = {"codigo_municipio": p.codigo_municipio, "data": data}
    return registrar_evento(
        integrador, ident, "ENCERRAMENTO", dados, f"Encerrado em {p.codigo_municipio} no dia {data}"
    )


def incluir_condutor(integrador: UUID, ident: UUID, p, idem: tuple[str, str]) -> dict:
    if not cpf_valido(p.cpf):
        raise invalido([ErroCampo("cpf", "DIGITO_VERIFICADOR", "CPF inválido.")])
    return registrar_evento(integrador, ident, "CONDUTOR", p.model_dump(), f"Condutor {p.nome}", idem)


# ---------- inutilização ----------


def inutilizar(integrador: UUID, p, chave: str) -> dict:
    digest = resumo("inutilizar", p)
    with transacao(integrador) as con:
        ja = _repetida(con, integrador, chave, digest)
        if not ja:
            ident = _criar_inutilizacao(con, integrador, p)
            _guardar_chave(con, integrador, chave, digest, ident)
    if not ja:
        _tentar_agora(processar_inutilizacao, ident)
    return _ler(integrador, "inutilizacao", ja or ident)


def _criar_inutilizacao(con, integrador: UUID, p) -> UUID:
    reg = _empresa(con, p.empresa_id)
    if erros := _impedimentos(reg):
        raise invalido(erros)
    if p.numero_final < p.numero_inicial or p.numero_final - p.numero_inicial >= 1000:
        raise invalido([ErroCampo("numero_final", "FAIXA", "A faixa deve ser crescente e ter até 1000 números.")])
    # Reserva a faixa primeiro: nenhum documento novo pode nascer dentro dela depois desta trava.
    con.execute(
        """INSERT INTO serie VALUES (%s, %s, %s, %s, %s)
           ON CONFLICT (empresa_id, tipo, serie) DO UPDATE SET proximo = greatest(serie.proximo, excluded.proximo)""",
        (integrador, p.empresa_id, p.tipo, p.serie, p.numero_final + 1),
    )
    faixa = (p.empresa_id, p.tipo, p.serie)
    ocupado = con.execute(
        """SELECT numero_envio AS n FROM documento WHERE empresa_id=%s AND tipo=%s AND serie=%s
           AND numero_envio BETWEEN %s AND %s AND status <> 'REJEITADO' LIMIT 1""",
        (*faixa, p.numero_inicial, p.numero_final),
    ).fetchone()
    if ocupado:
        raise ErroApi(409, "NUMERO_EM_USO", f"O número {ocupado['n']} já tem documento e não pode ser inutilizado.")
    repetida = con.execute(
        """SELECT 1 FROM inutilizacao WHERE empresa_id=%s AND tipo=%s AND serie=%s AND status <> 'REJEITADO'
           AND numero_inicial <= %s AND numero_final >= %s LIMIT 1""",
        (*faixa, p.numero_final, p.numero_inicial),
    ).fetchone()
    if repetida:
        raise ErroApi(409, "JA_INUTILIZADA", "Parte desta faixa já foi inutilizada ou está em processamento.")
    empresa = EmpresaEntrada(**reg["dados"])
    quando = calculo.momento(None, empresa.endereco.uf)
    raiz = xml.montar_inutilizacao(
        empresa, MODELO[p.tipo], p.serie, p.numero_inicial, p.numero_final, quando, p.justificativa
    )
    assinado = assinatura.assinar(raiz, "infInut", _pem(reg))
    if f := assinatura.falhas_leiaute(assinado, "inut"):
        raise invalido([ErroCampo("", "LEIAUTE", x) for x in f])
    r = con.execute(
        """INSERT INTO inutilizacao (integrador_id, empresa_id, tipo, serie, numero_inicial, numero_final, status, xml)
           VALUES (%s, %s, %s, %s, %s, %s, 'PROCESSANDO', %s) RETURNING id""",
        (integrador, *faixa, p.numero_inicial, p.numero_final, assinado),
    ).fetchone()
    return r["id"]


def processar_inutilizacao(ident: UUID) -> bool:
    with transacao(sistema=True) as con:
        r = _reivindicar(con, "inutilizacao", ident)
        if not r:
            return False
        reg = con.execute("SELECT * FROM empresa WHERE id = %s", (r["empresa_id"],)).fetchone()
    try:
        d = fisco.atual().inutilizar(r | {"empresa": reg["dados"], "pem": _pem(reg)})
    except Exception as e:
        _adiar("inutilizacao", ident, r["tentativas"], e)
        return False
    with transacao(sistema=True) as con:
        con.execute(
            """UPDATE inutilizacao SET status = %s, protocolo = %s, retorno_codigo = %s, retorno_motivo = %s,
                      registrada_em = clock_timestamp(), trava_ate = NULL, pendencia = NULL
               WHERE id = %s AND status = 'PROCESSANDO'""",
            ("REGISTRADO" if d.autorizado else "REJEITADO", d.protocolo, d.codigo, d.motivo, ident),
        )
    return True


# ---------- notificações ----------

_AVISO = {
    "AUTORIZADO": TipoNotificacao.AUTORIZADO,
    "REJEITADO": TipoNotificacao.REJEITADO,
    "CANCELADO": TipoNotificacao.CANCELADO,
    "ENCERRADO": TipoNotificacao.ENCERRADO,
}


def notificar(con, doc: dict) -> None:
    """Entra na mesma transação da mudança: ou as duas coisas acontecem, ou nenhuma."""
    tipo = _AVISO[doc["status"]]
    destinos = con.execute(
        "SELECT id FROM webhook WHERE integrador_id = %s AND ativo AND %s = ANY(eventos)", (doc["integrador_id"], tipo)
    ).fetchall()
    for w in destinos:
        ident = uuid4()
        agora = con.execute("SELECT now() AS n").fetchone()["n"]
        # Passa pelo mesmo modelo da consulta: o aviso e o GET devolvem exatamente o mesmo documento.
        texto = Notificacao(id=ident, tipo=tipo, criada_em=agora, documento=documento_json(doc)).model_dump_json()
        con.execute(
            "INSERT INTO entrega (id, integrador_id, webhook_id, corpo) VALUES (%s, %s, %s, %s)",
            (ident, doc["integrador_id"], w["id"], texto),
        )
