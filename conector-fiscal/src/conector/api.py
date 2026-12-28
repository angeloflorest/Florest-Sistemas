import hashlib
import re
import threading
from contextlib import asynccontextmanager
from enum import StrEnum
from typing import Annotated
from uuid import UUID, uuid4

from fastapi import APIRouter, Body, Depends, FastAPI, Header, Query, Request, Response
from fastapi.exceptions import RequestValidationError
from fastapi.responses import JSONResponse
from fastapi.security import HTTPAuthorizationCredentials, HTTPBearer
from starlette.exceptions import HTTPException

from . import exemplos, notificacoes, servico, worker
from . import modelos as m
from .banco import fixar_ambiente, pool, transacao
from .config import config
from .erros import ErroApi, ErroCampo, invalido
from .fiscal.tabelas import regras_rtc

DESCRICAO = """
Envie os dados da venda ou do serviço e receba o documento fiscal pronto: chave, número, protocolo, XML e PDF.

> O campo `ambiente` de cada documento diz onde ele foi emitido. **Só `producao` tem valor fiscal.**

### Em cinco passos
1. Informe sua chave de acesso em **Authorize** (`Authorization: Bearer cf_teste_...`).
2. Cadastre a empresa emitente em `POST /v1/empresas` e guarde o `id`. Fora da simulação, envie também o certificado A1.
3. Teste seus dados em `/validar`. Nada é emitido, e todos os erros voltam de uma vez.
4. Emita com `POST /v1/nfe`, `/nfce`, `/nfse`, `/cte` ou `/mdfe`, sempre com `Idempotency-Key`.
5. Grave `id`, `status`, `chave`, `numero` e `protocolo` junto da sua venda, ligados pela `referencia`.

### Como ler a resposta
| HTTP | Significado | O que fazer |
|---|---|---|
| `200` | Há decisão. Olhe o campo `status` | `AUTORIZADO`: baixe XML e PDF. `REJEITADO`: corrija e envie de novo |
| `202` | Recebido, ainda sem decisão do fisco | Aguarde o webhook ou consulte pelo `id`. **Não emita outra nota** |
| `409` | Conflito com algo que já existe | Consulte o `documento_id` devolvido |
| `422` | Dados inválidos, nada foi emitido | Corrija os campos listados em `erros` |

**Ficou sem resposta?** Repita o mesmo corpo com a mesma `Idempotency-Key`. A nota nunca sai em dobro.

### Simular situações do fisco
Só no ambiente de simulação, envie o cabeçalho `X-Simular` na emissão: `rejeitar`, `timeout` ou `indisponivel`.
"""

TAGS = [
    {"name": "Começar", "description": "O que está disponível e o cadastro das empresas emitentes."},
    {"name": "NF-e", "description": "Nota Fiscal Eletrônica de mercadorias, modelo 55."},
    {"name": "NFC-e", "description": "Nota de consumidor, modelo 65. É o cupom fiscal eletrônico atual."},
    {"name": "NFS-e", "description": "Nota de serviço no padrão nacional."},
    {"name": "CT-e", "description": "Conhecimento de transporte rodoviário de carga, modelo 57."},
    {"name": "MDF-e", "description": "Manifesto de carga, modelo 58, com encerramento e troca de condutor."},
    {"name": "Documentos", "description": "Consulta, arquivos e histórico, iguais para todos os tipos."},
    {"name": "Eventos", "description": "Cancelamento, carta de correção e inutilização de números."},
    {"name": "Webhooks", "description": "Aviso automático ao seu sistema quando o status muda."},
]


@asynccontextmanager
async def _vida(_: FastAPI):
    config.conferir()
    pool.open(wait=True, timeout=15)
    fixar_ambiente()
    parar, fio = threading.Event(), None
    if config.worker_embutido:
        fio = threading.Thread(target=worker.rodar, args=(parar,), daemon=True)
        fio.start()
    yield
    parar.set()
    if fio:
        fio.join(5)
    pool.close()


app = FastAPI(
    title="Conector Fiscal",
    version="0.2.0",
    description=DESCRICAO,
    openapi_tags=TAGS,
    servers=[{"url": config.url_publica}],
    lifespan=_vida,
    swagger_ui_parameters={"persistAuthorization": True, "defaultModelsExpandDepth": 0, "docExpansion": "list"},
)

# ---------- erros ----------

_MENSAGENS = {
    "missing": ("OBRIGATORIO", "Campo obrigatório."),
    "extra_forbidden": ("CAMPO_DESCONHECIDO", "Este campo não existe no contrato."),
    "string_pattern_mismatch": ("FORMATO", "Formato inválido. Esperado: {pattern}"),
    "string_too_short": ("TAMANHO", "Mínimo de {min_length} caractere(s)."),
    "string_too_long": ("TAMANHO", "Máximo de {max_length} caracteres."),
    "too_short": ("QUANTIDADE", "Informe ao menos {min_length}."),
    "too_long": ("QUANTIDADE", "Máximo de {max_length}."),
    "enum": ("OPCAO", "Valor não aceito. Use: {expected}."),
    "decimal_max_places": ("CASAS_DECIMAIS", "Máximo de {decimal_places} casas decimais."),
    "greater_than_equal": ("LIMITE", "O mínimo é {ge}."),
    "less_than_equal": ("LIMITE", "O máximo é {le}."),
    "uuid_parsing": ("FORMATO", "Identificador inválido."),
    "json_invalid": ("JSON", "O corpo não é um JSON válido."),
    "string_type": ("TIPO", "Informe um texto."),
    "int_parsing": ("TIPO", "Informe um número inteiro."),
    "bool_parsing": ("TIPO", "Informe true ou false."),
    "bool_type": ("TIPO", "Informe true ou false."),
}


def _campo(loc: tuple) -> str:
    partes = loc[1:] if loc and loc[0] in ("body", "query", "path", "header") else loc
    return re.sub(r"^\.", "", "".join(f"[{p}]" if isinstance(p, int) else f".{p}" for p in partes))


def _traduzir(e: dict) -> ErroCampo:
    if e["type"] == "value_error":
        texto = str(e["ctx"]["error"])
        return ErroCampo(_campo(e["loc"]), "FORMATO", texto[0].upper() + texto[1:] + ".")
    codigo, texto = _MENSAGENS.get(e["type"], ("FORMATO", "Valor inválido."))
    contexto = {k: str(v).replace(" or ", " ou ") for k, v in e.get("ctx", {}).items()}
    return ErroCampo(_campo(e["loc"]), codigo, texto.format_map(contexto))


def _responder(request: Request, e: ErroApi) -> JSONResponse:
    corpo = e.corpo(request.state.request_id)
    if e.documento_id:
        corpo["documento_id"] = str(e.documento_id)
    cabecalhos = {"WWW-Authenticate": "Bearer"} if e.status == 401 else None
    return JSONResponse(corpo, e.status, cabecalhos)


@app.exception_handler(ErroApi)
async def _erro_api(request: Request, e: ErroApi):
    return _responder(request, e)


@app.exception_handler(RequestValidationError)
async def _erro_contrato(request: Request, e: RequestValidationError):
    return _responder(request, invalido([_traduzir(x) for x in e.errors()]))


@app.exception_handler(HTTPException)
async def _erro_http(request: Request, e: HTTPException):
    textos = {404: "Endereço inexistente.", 405: "Método não aceito neste endereço."}
    return _responder(request, ErroApi(e.status_code, "HTTP", textos.get(e.status_code, str(e.detail))))


class LimiteDeCorpo:
    """Conta os bytes recebidos. O Content-Length não basta: ele pode faltar ou mentir."""

    def __init__(self, app, maximo: int = 5_000_000):
        self.app, self.maximo = app, maximo

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http":
            return await self.app(scope, receive, send)
        partes, total, fim = [], 0, False
        while not fim:
            msg = await receive()
            if msg["type"] != "http.request":
                return None
            total += len(msg.get("body", b""))
            if total > self.maximo:
                erro = ErroApi(413, "TAMANHO", "O corpo passa do limite de 5 MB.")
                return await JSONResponse(erro.corpo(uuid4().hex), 413, {"Connection": "close"})(scope, receive, send)
            partes.append(msg.get("body", b""))
            fim = not msg.get("more_body")
        corpo, entregue = b"".join(partes), False

        async def receber():
            nonlocal entregue
            if entregue:
                return await receive()
            entregue = True
            return {"type": "http.request", "body": corpo, "more_body": False}

        return await self.app(scope, receber, send)


@app.middleware("http")
async def _request_id(request: Request, proximo):
    request.state.request_id = uuid4().hex
    try:
        resposta = await proximo(request)
    except Exception:
        worker.log.exception("erro inesperado, request_id=%s", request.state.request_id)
        texto = "Falha interna. Repita com a mesma Idempotency-Key."
        resposta = _responder(request, ErroApi(500, "FALHA_INTERNA", texto))
    resposta.headers["X-Request-Id"] = request.state.request_id
    return resposta


app.add_middleware(LimiteDeCorpo)


# ---------- dependências ----------

_bearer = HTTPBearer(auto_error=False, scheme_name="Chave de acesso", description="Chave de acesso do integrador.")


def _integrador(cred: Annotated[HTTPAuthorizationCredentials | None, Depends(_bearer)]) -> UUID:
    if cred:
        resumo = hashlib.sha256(cred.credentials.encode()).hexdigest()
        with transacao() as con:
            r = con.execute("SELECT id FROM integrador WHERE chave_hash = %s AND ativo", (resumo,)).fetchone()
        if r:
            return r["id"]
    raise ErroApi(401, "NAO_AUTENTICADO", "Informe uma chave de acesso válida em Authorization: Bearer.")


Integrador = Annotated[UUID, Depends(_integrador)]
Chave = Annotated[
    str,
    Header(
        alias="Idempotency-Key",
        min_length=8,
        max_length=100,
        description="Identificador único deste pedido. Repita o mesmo valor ao reenviar.",
        examples=["venda-pdv03-815-t1"],
    ),
]


class Cenario(StrEnum):
    AUTORIZAR = "autorizar"
    REJEITAR = "rejeitar"
    TIMEOUT = "timeout"
    INDISPONIVEL = "indisponivel"


Simular = Annotated[
    Cenario,
    Header(
        alias="X-Simular",
        description=(
            "Só na simulação. `rejeitar`: o fisco recusa. `timeout`: o fisco autoriza, mas a resposta se perde. "
            "`indisponivel`: o fisco fica fora do ar e volta em seguida."
        ),
    ),
]


def _erros(*codigos: int) -> dict:
    textos = {
        400: "Pedido malformado",
        401: "Chave de acesso ausente ou inválida",
        404: "Não encontrado para esta chave de acesso",
        409: "Conflito com a situação atual",
        422: "Dados inválidos. Nada foi emitido",
    }
    return {c: {"model": m.Erro, "description": textos[c]} for c in codigos}


v1 = APIRouter(prefix="/v1", responses=_erros(401, 422))


def _exemplo(corpo: dict, nome: str = "Exemplo") -> dict:
    return {"exemplo": {"summary": nome, "value": corpo}}


# ---------- começar ----------


@v1.get("/capacidades", tags=["Começar"], summary="Ver o que o conector emite", response_model=m.Capacidades)
def capacidades(_: Integrador):
    regras = regras_rtc()
    periodo = f"Regras de {min(r.inicio for r in regras).isoformat()} a {max(r.fim for r in regras).isoformat()}; lacunas de vigência bloqueiam emissão"
    comuns = ["Sem DIFAL, frete, seguro, IPI e cálculo de nova substituição tributária", periodo]
    lista = [
        ("NFE", "NF-e, modelo 55", "disponivel", "Venda dentro do estado e venda a contribuinte de outro estado.", comuns),
        ("NFCE", "NFC-e, modelo 65", "disponivel", "Venda presencial. É o cupom fiscal eletrônico atual.",
         [*comuns, "Sem emissão offline, que exige um programa instalado no caixa"]),
        ("NFSE", "NFS-e nacional, leiaute 1.02", "disponivel", "Empresas e municípios que usam o emissor nacional.",
         ["Sem sistemas próprios de prefeitura", "Sem retenções federais, obra, evento e exportação"]),
        ("CTE", "CT-e, modelo 57", "disponivel", "Transporte rodoviário normal, com remetente ou destinatário pagando.",
         ["Sem outros modais, subcontratação, redespacho, complemento e substituição"]),
        ("MDFE", "MDF-e, modelo 58", "disponivel", "Transporte rodoviário, próprio ou contratado.",
         ["Sem outros modais, vale-pedágio e dados de pagamento do frete"]),
    ]  # fmt: skip
    campos = ("tipo", "nome", "situacao", "observacao", "limites")
    return {"ambiente": config.ambiente, "documentos": [dict(zip(campos, x, strict=True)) for x in lista]}


@v1.post(
    "/empresas", tags=["Começar"], summary="Cadastrar empresa emitente", status_code=201, response_model=m.Empresa,
    responses=_erros(409),
)  # fmt: skip
def cadastrar_empresa(
    quem: Integrador, dados: Annotated[m.EmpresaEntrada, Body(openapi_examples=_exemplo(exemplos.EMPRESA))]
):
    """Na simulação o conector gera um certificado de teste. Nos outros ambientes, envie o certificado em seguida."""
    return servico.cadastrar_empresa(quem, dados)


@v1.get("/empresas", tags=["Começar"], summary="Listar empresas", response_model=list[m.Empresa])
def listar_empresas(quem: Integrador):
    return servico.listar_empresas(quem)


@v1.put(
    "/empresas/{id}", tags=["Começar"], summary="Atualizar empresa emitente", response_model=m.Empresa,
    responses=_erros(404, 409),
)  # fmt: skip
def atualizar_empresa(
    quem: Integrador, id: UUID, dados: Annotated[m.EmpresaEntrada, Body(openapi_examples=_exemplo(exemplos.EMPRESA))]
):
    """Atualiza o cadastro. O CNPJ precisa ser o mesmo já gravado."""
    return servico.atualizar_empresa(quem, id, dados)


@v1.put(
    "/empresas/{id}/certificado", tags=["Começar"], summary="Enviar certificado A1", response_model=m.Empresa,
    responses=_erros(404, 409),
)  # fmt: skip
def enviar_certificado(quem: Integrador, id: UUID, dados: m.CertificadoEntrada):
    """O conector confere validade e CNPJ, guarda o certificado cifrado e descarta a senha. Reenvie quando renovar.

    Não existe forma de baixar o certificado depois. Na simulação este endereço é recusado.
    """
    return servico.guardar_certificado(quem, id, dados.arquivo, dados.senha.get_secret_value())


@v1.put(
    "/empresas/{id}/series", tags=["Começar"], summary="Definir o próximo número", response_model=m.SerieEntrada,
    responses=_erros(404, 409),
)  # fmt: skip
def ajustar_serie(quem: Integrador, id: UUID, dados: m.SerieEntrada):
    """Use antes da primeira emissão se a empresa já emitia por outro sistema. Prefira uma série nova.

    Dois sistemas nunca devem emitir na mesma série ao mesmo tempo.
    """
    return servico.ajustar_serie(quem, id, dados)


@v1.get(
    "/empresas/{id}/conexao", tags=["Começar"], summary="Testar conexão com o órgão", response_model=m.Conexao,
    responses=_erros(404),
)  # fmt: skip
def testar_conexao(quem: Integrador, id: UUID, tipo: m.Tipo):
    """Consulta o órgão de verdade com o certificado da empresa, sem emitir nada."""
    return servico.testar_conexao(quem, id, tipo)


# ---------- emissão ----------

_RESPOSTAS_EMISSAO = {
    200: {"description": "Há decisão. Confira `status`: `AUTORIZADO` ou `REJEITADO`."},
    202: {"model": m.Documento, "description": "Recebido e gravado, ainda sem decisão. Consulte pelo `id`."},
    **_erros(409),
}


def _emitir(quem, dados, chave, simular, resposta: Response):
    doc = servico.emitir(quem, dados, chave, simular)
    resposta.headers["Location"] = doc["links"]["consulta"]
    if doc["status"] == "PROCESSANDO":
        resposta.status_code = 202
        resposta.headers["Retry-After"] = "2"
    return doc


def _rotas_emissao(rota: str, tag: str, modelo: type, exemplo: dict, resumo: str, detalhe: str) -> None:
    Corpo = Annotated[modelo, Body(openapi_examples=_exemplo(exemplo))]

    def emitir(quem: Integrador, chave: Chave, dados: Corpo, resposta: Response, simular: Simular = Cenario.AUTORIZAR):
        return _emitir(quem, dados, chave, simular, resposta)

    def validar(quem: Integrador, dados: Corpo):
        return servico.validar(quem, dados)

    v1.add_api_route(
        f"/{rota}", emitir, methods=["POST"], tags=[tag], summary=f"Emitir {tag}", description=f"{resumo}\n\n{detalhe}",
        response_model=m.Documento, responses=_RESPOSTAS_EMISSAO, operation_id=f"emitir_{rota}",
    )  # fmt: skip
    v1.add_api_route(
        f"/{rota}/validar", validar, methods=["POST"], tags=[tag], summary=f"Validar {tag} sem emitir",
        description="Confere campos, contas e leiaute oficial. Não usa número nem grava nada. Devolve todos os erros.",
        response_model=m.Validacao, operation_id=f"validar_{rota}",
    )  # fmt: skip


_IMPOSTOS = (
    "Você envia a classificação fiscal de cada item. O conector calcula os impostos, confere os totais e recusa "
    "qualquer divergência."
)
_rotas_emissao("nfe", "NF-e", m.NFeEntrada, exemplos.NFE, "Nota de venda de mercadoria.", _IMPOSTOS)
_rotas_emissao("nfce", "NFC-e", m.NFCeEntrada, exemplos.NFCE, "Cupom fiscal eletrônico de venda presencial.", _IMPOSTOS)
_rotas_emissao(
    "nfse", "NFS-e", m.NFSeEntrada, exemplos.NFSE, "Nota de serviço no padrão nacional.",
    "O número da nota só existe depois da autorização, porque é o fisco que o atribui.",
)  # fmt: skip

_rotas_emissao(
    "cte", "CT-e", m.CTeEntrada, exemplos.CTE, "Conhecimento de transporte rodoviário de carga.",
    "O conector calcula ICMS, IBS e CBS do frete e confere as chaves das notas transportadas.",
)  # fmt: skip
_rotas_emissao(
    "mdfe", "MDF-e", m.MDFeEntrada, exemplos.MDFE, "Manifesto que acompanha a viagem.",
    "Encerre o manifesto ao fim da viagem: com um em aberto, o órgão pode recusar o próximo do mesmo veículo.",
)  # fmt: skip


# ---------- documentos ----------


@v1.get(
    "/documentos", tags=["Documentos"], summary="Listar e buscar pela sua referência", response_model=m.ListaDocumentos,
    responses=_erros(400),
)  # fmt: skip
def listar_documentos(
    quem: Integrador,
    referencia: Annotated[str | None, Query(description="O identificador da venda no seu sistema.")] = None,
    empresa_id: UUID | None = None,
    tipo: m.Tipo | None = None,
    status: m.Status | None = None,
    limite: Annotated[int, Query(ge=1, le=100)] = 50,
    cursor: str | None = None,
):
    filtros = {"referencia": referencia, "empresa_id": empresa_id, "tipo": tipo, "status": status}
    return servico.listar(quem, filtros, limite, cursor)


_DOC = _erros(404)


@v1.get("/documentos/{id}", tags=["Documentos"], summary="Consultar", response_model=m.Documento, responses=_DOC)
def consultar(quem: Integrador, id: UUID):
    return servico.obter(quem, id)


@v1.post(
    "/empresas/{id}/nfce/recuperar",
    tags=["Documentos"],
    summary="Recuperar NFC-e pela venda sem reemitir",
    response_model=m.Documento,
    responses=_erros(404),
)
def recuperar_nfce(quem: Integrador, id: UUID, dados: m.RecuperarNfceEntrada):
    return servico.recuperar_nfce(quem, id, dados.referencia)


@v1.post(
    "/documentos/{id}/conciliar",
    tags=["Documentos"],
    summary="Conciliar NFC-e pendente sem retransmitir",
    response_model=m.Documento,
    responses=_erros(404, 409),
)
def conciliar_nfce(quem: Integrador, id: UUID):
    return servico.conciliar_nfce(quem, id)


def _baixar(quem, id, formato, midia):
    dados, nome = servico.arquivo(quem, id, formato)
    return Response(
        dados, media_type=midia, headers={"Content-Disposition": f'attachment; filename="{nome}.{formato}"'}
    )


@v1.get(
    "/documentos/{id}/xml", tags=["Documentos"], summary="Baixar XML autorizado", response_class=Response,
    responses={200: {"content": {"application/xml": {}}}, **_erros(404, 409)},
)  # fmt: skip
def baixar_xml(quem: Integrador, id: UUID):
    """É o documento fiscal de verdade. Guarde este arquivo sem alterar nenhum byte."""
    return _baixar(quem, id, "xml", "application/xml")


@v1.get(
    "/documentos/{id}/pdf", tags=["Documentos"], summary="Baixar PDF para impressão", response_class=Response,
    responses={200: {"content": {"application/pdf": {}}}, **_erros(404, 409)},
)  # fmt: skip
def baixar_pdf(quem: Integrador, id: UUID):
    """DANFE, cupom, DANFSe, DACTE ou DAMDFE, conforme o tipo. É só a representação impressa do XML."""
    return _baixar(quem, id, "pdf", "application/pdf")


@v1.get(
    "/documentos/{id}/historico", tags=["Documentos"], summary="Ver mudanças de status",
    response_model=list[m.MudancaStatus], responses=_DOC,
)  # fmt: skip
def ver_historico(quem: Integrador, id: UUID):
    return servico.historico(quem, id)


# ---------- eventos ----------


@v1.get(
    "/documentos/{id}/eventos",
    tags=["Eventos"],
    summary="Listar eventos",
    response_model=list[m.Evento],
    responses=_DOC,
)
def listar_eventos(quem: Integrador, id: UUID):
    return servico.eventos(quem, id)


_EVENTO_202 = {
    202: {"model": m.Evento, "description": "Gravado, aguardando o órgão. Consulte os eventos do documento."}
}


def _evento(r: dict, resposta: Response) -> dict:
    if r["status"] == "PROCESSANDO":
        resposta.status_code = 202
        resposta.headers["Retry-After"] = "2"
    return r


@v1.post(
    "/documentos/{id}/cancelamento", tags=["Eventos"], summary="Cancelar", response_model=m.Evento,
    responses=_EVENTO_202 | _erros(404, 409),
)  # fmt: skip
def cancelar(quem: Integrador, id: UUID, dados: m.CancelamentoEntrada, resposta: Response):
    """Pode ser repetido sem risco. Confira `status` do evento: fora do prazo o fisco responde `REJEITADO`.

    Prazos da simulação: 24 horas para NF-e e MDF-e, 30 minutos para NFC-e e 7 dias para CT-e. O prazo real varia por
    estado e município.
    """
    return _evento(servico.cancelar(quem, id, dados.justificativa), resposta)


@v1.post(
    "/documentos/{id}/carta-correcao", tags=["Eventos"], summary="Enviar carta de correção", response_model=m.Evento,
    responses=_EVENTO_202 | _erros(404, 409),
)  # fmt: skip
def corrigir(quem: Integrador, id: UUID, chave: Chave, dados: m.CorrecaoEntrada, resposta: Response):
    """Para NF-e use `correcao`; para CT-e, `alteracoes`. Cada carta substitui a anterior, então repita as correções que continuam valendo."""
    return _evento(servico.corrigir(quem, id, dados, (chave, servico.resumo(f"corrigir/{id}", dados))), resposta)


@v1.post(
    "/documentos/{id}/encerramento", tags=["Eventos"], summary="Encerrar MDF-e", response_model=m.Evento,
    responses=_EVENTO_202 | _erros(404, 409),
)  # fmt: skip
def encerrar(quem: Integrador, id: UUID, dados: m.EncerramentoEntrada, resposta: Response):
    """Registre ao fim da viagem. Pode ser repetido sem risco."""
    return _evento(servico.encerrar(quem, id, dados), resposta)


@v1.post(
    "/documentos/{id}/condutores", tags=["Eventos"], summary="Incluir condutor no MDF-e", response_model=m.Evento,
    responses=_EVENTO_202 | _erros(404, 409),
)  # fmt: skip
def incluir_condutor(quem: Integrador, id: UUID, chave: Chave, dados: m.Condutor, resposta: Response):
    digest = servico.resumo(f"condutor/{id}", dados)
    return _evento(servico.incluir_condutor(quem, id, dados, (chave, digest)), resposta)


@v1.post(
    "/inutilizacoes", tags=["Eventos"], summary="Inutilizar números", response_model=m.Inutilizacao,
    responses={202: {"model": m.Inutilizacao, "description": "Gravado, aguardando o órgão."}} | _erros(409),
)  # fmt: skip
def inutilizar(quem: Integrador, chave: Chave, dados: m.InutilizacaoEntrada, resposta: Response):
    """Informa ao fisco números que não serão usados, como os de notas rejeitadas. A série continua após a faixa."""
    return _evento(servico.inutilizar(quem, dados, chave), resposta)


# ---------- webhooks ----------


@v1.post(
    "/webhooks", tags=["Webhooks"], summary="Cadastrar endereço de retorno", status_code=201,
    response_model=m.WebhookCriado,
)  # fmt: skip
def cadastrar_webhook(quem: Integrador, dados: m.WebhookEntrada):
    """O `segredo` só aparece nesta resposta. Use-o para conferir o cabeçalho `X-Conector-Assinatura`."""
    return notificacoes.cadastrar(quem, dados.url, dados.eventos)


@v1.get("/webhooks", tags=["Webhooks"], summary="Listar endereços", response_model=list[m.Webhook])
def listar_webhooks(quem: Integrador):
    return notificacoes.listar(quem)


@v1.delete("/webhooks/{id}", tags=["Webhooks"], summary="Remover endereço", status_code=204, responses=_erros(404))
def remover_webhook(quem: Integrador, id: UUID):
    notificacoes.remover(quem, id)


@app.webhooks.post(
    "mudanca-de-status",
    tags=["Webhooks"],
    summary="Notificação enviada ao seu sistema",
    responses={422: {"description": "Qualquer resposta fora de 2xx gera nova tentativa."}},
)
def _aviso(
    corpo: m.Notificacao,
    assinatura: Annotated[str, Header(alias="X-Conector-Assinatura", description="`t=<segundos>,v1=<hmac>`")],
):
    """Responda com qualquer código 2xx em até 10 segundos. Outra resposta gera até oito novas tentativas.

    A mesma notificação pode chegar mais de uma vez ou fora de ordem: use `id` e `documento.versao` para descartar.
    A assinatura é o HMAC-SHA256 de `t + "." + corpo`, em hexadecimal, com o segredo do webhook.
    """


app.include_router(v1)


@app.get("/saude", include_in_schema=False)
def saude():
    with transacao() as con:
        con.execute("SELECT 1")
    return {"situacao": "ok", "ambiente": config.ambiente}


@app.get("/", include_in_schema=False)
def inicio():
    return Response(status_code=307, headers={"Location": "/docs"})


_openapi_padrao = app.openapi


def _openapi() -> dict:
    """Acrescenta exemplos reais às respostas, para o Swagger não mostrar só os tipos."""
    if app.openapi_schema:
        return app.openapi_schema
    spec = _openapi_padrao()
    operacoes = [op for grupo in ("paths", "webhooks") for r in spec.get(grupo, {}).values() for op in r.values()]
    for op in operacoes:
        for codigo, r in op["responses"].items():
            corpo = r.get("content", {}).get("application/json")
            esquema = (corpo or {}).get("schema", {})
            nome = (esquema.get("$ref") or esquema.get("items", {}).get("$ref", "")).rsplit("/", 1)[-1]
            exemplo = exemplos.PENDENTE if (codigo, nome) == ("202", "Documento") else exemplos.RESPOSTAS.get(nome)
            if nome == "Erro":
                exemplo = exemplos.ERROS.get(codigo)
            if corpo is not None and exemplo:
                corpo["example"] = [exemplo] if "items" in esquema else exemplo
        entrada = op.get("requestBody", {}).get("content", {}).get("application/json", {})
        if entrada.get("schema", {}).get("$ref", "").endswith("/Notificacao"):
            entrada["example"] = exemplos.RESPOSTAS["Notificacao"]
    return spec


app.openapi = _openapi
