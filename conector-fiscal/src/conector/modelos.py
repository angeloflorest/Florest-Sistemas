"""Contrato público. Descrições e exemplos daqui alimentam o Swagger."""

import re
from datetime import date, datetime
from decimal import Decimal
from enum import StrEnum
from typing import Annotated, Any
from uuid import UUID

from pydantic import (
    AfterValidator,
    BaseModel,
    BeforeValidator,
    ConfigDict,
    Field,
    PlainSerializer,
    SecretStr,
    WithJsonSchema,
)


def _limpo(v: str) -> str:
    v = re.sub(r"\s+", " ", v).strip()
    ruim = next((c for c in v if not " " <= c <= "ÿ" or "\x7f" <= c <= "\x9f"), None)
    if ruim:
        raise ValueError(f"caractere não aceito pelo leiaute fiscal: {ruim!r}")
    return v


def _digitos(v: Any) -> Any:
    return re.sub(r"[.\-/() ]", "", v).upper() if isinstance(v, str) else v


def _sem_exotico(v: Any) -> Any:
    if isinstance(v, bool):
        raise ValueError("informe um valor decimal, por exemplo 14.90")
    if isinstance(v, str) and not re.fullmatch(r"\d{1,13}(\.\d+)?", v):
        raise ValueError("use só dígitos e ponto decimal, por exemplo 1234.56")
    return v


def _decimal(casas: int, exemplo: str) -> Any:
    return Annotated[
        Decimal,
        BeforeValidator(_sem_exotico),
        Field(ge=0, max_digits=13 + casas, decimal_places=casas),
        PlainSerializer(lambda v: format(v, "f"), return_type=str),
        WithJsonSchema(
            {
                "type": "string",
                "pattern": rf"^\d{{1,13}}(\.\d{{1,{casas}}})?$",
                "examples": [exemplo],
            }
        ),
    ]


def texto(minimo: int, maximo: int) -> Any:
    # O limite vale depois de limpar os espaços.
    return Annotated[
        str,
        BeforeValidator(lambda v: _limpo(v) if isinstance(v, str) else v),
        Field(min_length=minimo, max_length=maximo),
    ]


Valor = _decimal(2, "29.80")
Preco = _decimal(10, "14.90")
Quantidade = _decimal(4, "2")
Aliquota = Annotated[_decimal(2, "18.00"), AfterValidator(lambda v: v if v <= 100 else _erro("máximo de 100%"))]
Cnpj = Annotated[
    str,
    BeforeValidator(_digitos),
    Field(pattern=r"^[0-9A-Z]{12}[0-9]{2}$", description="Com ou sem máscara. Aceita o CNPJ alfanumérico."),
]
Cpf = Annotated[str, BeforeValidator(_digitos), Field(pattern=r"^\d{11}$", description="Com ou sem máscara.")]
Uf = Annotated[
    str,
    Field(pattern=r"^(AC|AL|AM|AP|BA|CE|DF|ES|GO|MA|MG|MS|MT|PA|PB|PE|PI|PR|RJ|RN|RO|RR|RS|SC|SE|SP|TO)$"),
]
Referencia = Annotated[
    str,
    Field(
        pattern=r"^[A-Za-z0-9._:-]{1,60}$",
        description="Identificador da venda ou do serviço **no seu sistema**. É por ele que você vincula o retorno.",
    ),
]


def _erro(msg: str):
    raise ValueError(msg)


class Base(BaseModel):
    model_config = ConfigDict(extra="forbid")


# ---------- cadastro ----------


class Regime(StrEnum):
    SIMPLES_NACIONAL = "SIMPLES_NACIONAL"
    SIMPLES_EXCESSO_SUBLIMITE = "SIMPLES_EXCESSO_SUBLIMITE"
    REGIME_NORMAL = "REGIME_NORMAL"
    MEI = "MEI"


class Endereco(Base):
    logradouro: texto(2, 60) = Field(examples=["Avenida Rondon Pacheco"])
    numero: texto(1, 60) = Field(description="Use `S/N` quando não houver.", examples=["1000"])
    complemento: texto(1, 60) | None = Field(None, examples=["Sala 12"])
    bairro: texto(2, 60) = Field(examples=["Centro"])
    codigo_municipio: str = Field(pattern=r"^\d{7}$", description="Código IBGE, 7 dígitos.", examples=["3170206"])
    municipio: texto(2, 60) = Field(examples=["Uberlândia"])
    uf: Uf = Field(examples=["MG"])
    cep: Annotated[str, BeforeValidator(_digitos)] = Field(pattern=r"^\d{8}$", examples=["38400000"])


class ResponsavelTecnico(Base):
    cnpj: Cnpj
    contato: texto(2, 60)
    email: str = Field(pattern=r"^[^\s@]+@[^\s@]+\.[^\s@]+$", max_length=60)
    telefone: Annotated[str, BeforeValidator(_digitos)] = Field(pattern=r"^\d{6,14}$")


class EmpresaEntrada(Base):
    """Empresa emitente do documento fiscal."""

    cnpj: Cnpj = Field(examples=["12345678000195"])
    razao_social: texto(2, 60) = Field(examples=["Empresa Exemplo Ltda"])
    nome_fantasia: texto(1, 60) | None = Field(None, examples=["Loja Exemplo"])
    inscricao_estadual: Annotated[str, BeforeValidator(_digitos)] | None = Field(
        None, pattern=r"^\d{2,14}$", description="Obrigatória para NF-e e NFC-e.", examples=["0010000000000"]
    )
    inscricao_municipal: texto(1, 15) | None = Field(None, description="Usada na NFS-e.", examples=["152422"])
    regime_tributario: Regime = Field(examples=["REGIME_NORMAL"])
    endereco: Endereco
    responsavel_tecnico: ResponsavelTecnico | None = None


class Retorno(BaseModel):
    codigo: str = Field(description="Código oficial (cStat).", examples=["100"])
    motivo: str = Field(examples=["Autorizado o uso da NF-e"])


class SituacaoCertificado(StrEnum):
    TESTE = "TESTE"
    AUSENTE = "AUSENTE"
    VALIDO = "VALIDO"
    VENCIDO = "VENCIDO"


class Certificado(BaseModel):
    situacao: SituacaoCertificado = Field(description="Na simulação é sempre `TESTE`, gerado pelo conector.")
    titular: str | None = None
    validade: datetime | None = None


class Empresa(EmpresaEntrada):
    id: UUID
    criada_em: datetime
    certificado: Certificado
    producao_liberada: bool = Field(description="A liberação é feita por quem opera o conector, nunca pela API.")


class CertificadoEntrada(Base):
    arquivo: str = Field(
        min_length=100, max_length=100_000, description="Conteúdo do arquivo `.pfx` ou `.p12` (tipo A1), em base64."
    )
    senha: SecretStr = Field(max_length=200, description="Usada só para abrir o arquivo. Não é guardada.")


class SerieEntrada(Base):
    tipo: str = Field(pattern="^(NFE|NFCE|NFSE|CTE|MDFE)$", examples=["NFSE"])
    serie: int = Field(1, ge=1, le=49999)
    proximo_numero: int = Field(ge=1, le=999999999, description="Próximo número livre.", examples=[1501])


class Conexao(BaseModel):
    """Resultado de uma consulta real ao órgão com o certificado da empresa."""

    tipo: str
    orgao: str = Field(description="Quem autoriza este documento para a empresa.", examples=["MG"])
    ambiente: str
    disponivel: bool
    retorno_fisco: Retorno | None
    detalhe: str | None = Field(description="Motivo da falha, quando houver.")


# ---------- mercadorias ----------


class IndicadorIE(StrEnum):
    CONTRIBUINTE = "CONTRIBUINTE"
    ISENTO = "ISENTO"
    NAO_CONTRIBUINTE = "NAO_CONTRIBUINTE"


class Destinatario(Base):
    cpf: Cpf | None = Field(None, examples=["12345678909"])
    cnpj: Cnpj | None = None
    nome: texto(2, 60) = Field(examples=["Maria Exemplo"])
    indicador_ie: IndicadorIE = Field(IndicadorIE.NAO_CONTRIBUINTE)
    inscricao_estadual: Annotated[str, BeforeValidator(_digitos)] | None = Field(None, pattern=r"^\d{2,14}$")
    email: str | None = Field(None, pattern=r"^[^\s@]+@[^\s@]+\.[^\s@]+$", max_length=60)
    endereco: Endereco


class Consumidor(Base):
    """Identificação opcional do consumidor na NFC-e."""

    cpf: Cpf | None = Field(None, examples=["12345678909"])
    cnpj: Cnpj | None = None
    nome: texto(2, 60) | None = None


class FcpRetido(Base):
    base: Valor
    aliquota: Aliquota
    valor: Valor


class IcmsRetido(Base):
    """Valores da retenção anterior, informados a partir do documento de entrada."""

    base: Valor
    aliquota: Aliquota
    icms_substituto: Valor
    icms_retido: Valor
    fcp: FcpRetido | None = None


class Icms(Base):
    origem: str = Field("0", pattern=r"^[0-8]$", description="Origem da mercadoria. `0` é nacional.")
    cst: str | None = Field(
        None,
        pattern=r"^\d{2}$",
        description="Regime normal ou excesso de sublimite. Aceitos: `00`, `20`, `40`, `41`, `50`, `60`.",
        examples=["00"],
    )
    csosn: str | None = Field(
        None, pattern=r"^\d{3}$", description="Simples Nacional e MEI. Aceitos: `102`, `103`, `300`, `400`, `500`."
    )
    aliquota: Aliquota | None = Field(None, description="Obrigatória nos CST `00` e `20`.")
    reducao_base: Aliquota | None = Field(None, description="Percentual de redução. Obrigatório no CST `20`.")
    st_retido: IcmsRetido | None = Field(
        None, description="Retenção anterior, somente CST 60/CSOSN 500. Não calcula nova ST."
    )
    aliquota_fcp: Aliquota | None = Field(None, description="FCP da operação própria nos CST 00/20, quando aplicável.")
    base_fcp: Valor | None = Field(
        None, description="Base própria do FCP, obrigatória com FCP no CST 20; não presume a redução do ICMS."
    )


class Contribuicao(Base):
    cst: str = Field(
        pattern=r"^\d{2}$",
        description="Tributado: `01`, `02`. Sem débito: `04` a `09`. Outras: `49`, `99`.",
        examples=["01"],
    )
    aliquota: Aliquota | None = Field(None, description="Obrigatória nos CST `01` e `02`.")


class IbsCbs(Base):
    cst: str = Field(pattern=r"^\d{3}$", description="Aceitos: `000` (tributado) e `410` (sem incidência).")
    classificacao: str = Field(pattern=r"^\d{6}$", description="Código cClassTrib da tabela oficial.")


class Impostos(Base):
    """Você informa a classificação e as alíquotas de ICMS, PIS e COFINS. O conector calcula os valores."""

    icms: Icms
    pis: Contribuicao
    cofins: Contribuicao
    ibs_cbs: IbsCbs | None = Field(None, description="Obrigatório no regime normal. As alíquotas são do conector.")


class Item(Base):
    codigo: texto(1, 60) = Field(description="Código do produto no seu sistema.", examples=["P001"])
    descricao: texto(1, 120) = Field(examples=["Caneca de cerâmica"])
    gtin: str | None = Field(None, description="Código de barras. Omita se não houver.", examples=["7891000100103"])
    ncm: Annotated[str, BeforeValidator(_digitos)] = Field(pattern=r"^\d{8}$", examples=["69120000"])
    cest: Annotated[str, BeforeValidator(_digitos)] | None = Field(
        None, pattern=r"^\d{7}$", description="Obrigatório com substituição tributária (CST `60` ou CSOSN `500`)."
    )
    cfop: str = Field(pattern=r"^[1-7]\d{3}$", examples=["5102"])
    unidade: texto(1, 6) = Field(examples=["UN"])
    quantidade: Quantidade
    valor_unitario: Preco
    desconto: Valor = Decimal("0")
    outros: Valor = Field(
        Decimal("0"), description="Acréscimo do item, como taxa de serviço rateada. Entra no total da nota."
    )
    impostos: Impostos
    beneficio_fiscal: str | None = Field(None, pattern=r"^(?:[A-Z]{2}\d{6}|[A-Z]{2}\d{8}|SEM CBENEF)$")
    tributos_aproximados: Valor | None = Field(
        None, description="Valor estimado dos tributos do item, informado pelo ERP; não é inferido pelo conector."
    )


class MeioPagamento(StrEnum):
    DINHEIRO = "DINHEIRO"
    CHEQUE = "CHEQUE"
    CARTAO_CREDITO = "CARTAO_CREDITO"
    CARTAO_DEBITO = "CARTAO_DEBITO"
    CREDITO_LOJA = "CREDITO_LOJA"
    BOLETO = "BOLETO"
    PIX = "PIX"
    TRANSFERENCIA = "TRANSFERENCIA"
    SEM_PAGAMENTO = "SEM_PAGAMENTO"
    OUTROS = "OUTROS"


class Pagamento(Base):
    meio: MeioPagamento = Field(examples=["DINHEIRO"])
    valor: Valor
    descricao: texto(2, 60) | None = Field(None, description="Obrigatória quando o meio é `OUTROS`.")


class _Mercadoria(Base):
    empresa_id: UUID = Field(description="Empresa emitente, devolvida por `POST /v1/empresas`.")
    referencia: Referencia = Field(examples=["pedido-815"])
    serie: int = Field(1, ge=1, le=889, description="O conector controla o número dentro da série.")
    data_emissao: datetime | None = Field(
        None, description="Com fuso horário. Omita para usar o momento do envio. Na simulação aceita data futura."
    )
    natureza_operacao: texto(1, 60) = Field("VENDA")
    itens: list[Item] = Field(min_length=1, max_length=990)
    pagamentos: list[Pagamento] = Field(min_length=1, max_length=100)
    troco: Valor = Decimal("0")
    valor_total: Valor = Field(description="Total calculado pelo seu sistema. O conector confere e recusa divergência.")
    informacoes_complementares: texto(1, 5000) | None = None


class Presenca(StrEnum):
    PRESENCIAL = "PRESENCIAL"
    INTERNET = "INTERNET"
    TELEATENDIMENTO = "TELEATENDIMENTO"
    OUTROS = "OUTROS"


class NFeEntrada(_Mercadoria):
    destinatario: Destinatario
    consumidor_final: bool = Field(description="`true` quando a mercadoria não será revendida nem industrializada.")
    presenca: Presenca = Presenca.PRESENCIAL


class NFCeEntrada(_Mercadoria):
    consumidor: Consumidor | None = Field(None, description="Obrigatório a partir de R$ 10.000,00.")


# ---------- serviços ----------


class Tomador(Base):
    cpf: Cpf | None = None
    cnpj: Cnpj | None = Field(None, examples=["11222333000181"])
    nome: texto(2, 150) = Field(examples=["Cliente Exemplo S.A."])
    email: str | None = Field(None, pattern=r"^[^\s@]+@[^\s@]+\.[^\s@]+$", max_length=80)
    endereco: Endereco | None = None


class Servico(Base):
    codigo_tributacao_nacional: str = Field(
        pattern=r"^\d{6}$", description="Item, subitem e desdobro da lista nacional.", examples=["010101"]
    )
    codigo_nbs: str | None = Field(None, pattern=r"^\d{9}$", examples=["115022000"])
    descricao: texto(1, 2000) = Field(examples=["Desenvolvimento de sistema sob encomenda"])
    codigo_municipio: str = Field(pattern=r"^\d{7}$", description="IBGE do local da prestação.", examples=["3170206"])
    municipio: texto(2, 150) = Field(examples=["Uberlândia"])


class TributacaoISS(StrEnum):
    TRIBUTAVEL = "TRIBUTAVEL"
    NAO_INCIDENCIA = "NAO_INCIDENCIA"


class RetencaoISS(StrEnum):
    NAO_RETIDO = "NAO_RETIDO"
    RETIDO_TOMADOR = "RETIDO_TOMADOR"


class Iss(Base):
    tributacao: TributacaoISS = TributacaoISS.TRIBUTAVEL
    retencao: RetencaoISS = RetencaoISS.NAO_RETIDO
    aliquota: Aliquota | None = Field(
        None, description="Entre 0 e 5%. Obrigatória quando tributável.", examples=["2.00"]
    )


class IbsCbsServico(IbsCbs):
    indicador_operacao: str = Field(pattern=r"^\d{6}$", description="Código cIndOp da tabela oficial.")


class PisCofinsServico(Base):
    cst: str = Field(pattern=r"^\d{2}$", description="Tributado: `01`, `02`. Sem débito: `04` a `09`.", examples=["01"])
    aliquota_pis: Aliquota | None = Field(None, examples=["0.65"])
    aliquota_cofins: Aliquota | None = Field(None, examples=["3.00"])


class NFSeEntrada(Base):
    empresa_id: UUID
    referencia: Referencia = Field(examples=["contrato-77-2026-12"])
    serie: int = Field(1, ge=1, le=49999)
    data_emissao: datetime | None = None
    competencia: date | None = Field(None, description="Data da prestação. Omita para usar a data de emissão.")
    tomador: Tomador | None = None
    servico: Servico
    valor_servico: Valor = Field(examples=["1000.00"])
    desconto_incondicionado: Valor = Decimal("0")
    iss: Iss
    pis_cofins: PisCofinsServico | None = Field(None, description="PIS e COFINS próprios. Reduzem a base de IBS e CBS.")
    ibs_cbs: IbsCbsServico | None = Field(None, description="Obrigatório no regime normal.")
    percentual_tributos_simples: Aliquota | None = Field(
        None, description="Alíquota total do Simples Nacional. Obrigatória para `SIMPLES_NACIONAL`."
    )


# ---------- transporte ----------

Placa = Annotated[
    str, BeforeValidator(_digitos), Field(pattern=r"^[A-Z]{3}[0-9][A-Z0-9][0-9]{2}$", examples=["ABC1D23"])
]
ChaveNota = Annotated[
    str,
    BeforeValidator(_digitos),
    Field(pattern=r"^[0-9]{6}[0-9A-Z]{12}[0-9]{26}$", description="Chave de 44 posições."),
]
Rntrc = Annotated[str, Field(pattern=r"^(\d{8}|ISENTO)$", description="Registro na ANTT.", examples=["12345678"])]


class Local(Base):
    codigo_municipio: str = Field(pattern=r"^\d{7}$", examples=["3170206"])
    municipio: texto(2, 60) = Field(examples=["Uberlândia"])
    uf: Uf = Field(examples=["MG"])


class Participante(Base):
    cpf: Cpf | None = None
    cnpj: Cnpj | None = Field(None, examples=["11222333000181"])
    nome: texto(2, 60) = Field(examples=["Indústria Exemplo Ltda"])
    inscricao_estadual: Annotated[str, BeforeValidator(_digitos)] | None = Field(None, pattern=r"^\d{2,14}$")
    endereco: Endereco


class TomadorCte(StrEnum):
    REMETENTE = "REMETENTE"
    DESTINATARIO = "DESTINATARIO"


class IcmsTransporte(Base):
    cst: str | None = Field(
        None, pattern=r"^\d{2}$", description="Aceitos: `00`, `20`, `40`, `41`, `51`. Omita no Simples Nacional e MEI."
    )
    aliquota: Aliquota | None = None
    reducao_base: Aliquota | None = None


class UnidadeCarga(StrEnum):
    M3 = "M3"
    KG = "KG"
    TONELADA = "TONELADA"
    UNIDADE = "UNIDADE"
    LITRO = "LITRO"


class MedidaCarga(Base):
    unidade: UnidadeCarga = Field(examples=["KG"])
    quantidade: Quantidade


class CargaCte(Base):
    produto_predominante: texto(1, 60) = Field(examples=["Peças automotivas"])
    valor: Valor = Field(examples=["15000.00"])
    medidas: list[MedidaCarga] = Field(min_length=1, max_length=20)


class ComponenteFrete(Base):
    nome: texto(1, 15) = Field(examples=["FRETE PESO"])
    valor: Valor


class CTeEntrada(Base):
    empresa_id: UUID
    referencia: Referencia = Field(examples=["viagem-501"])
    serie: int = Field(1, ge=1, le=889)
    data_emissao: datetime | None = None
    natureza_operacao: texto(1, 60) = Field("PRESTACAO DE SERVICO DE TRANSPORTE")
    cfop: str = Field(pattern=r"^[56]\d{3}$", examples=["6353"])
    rntrc: Rntrc
    inicio: Local
    fim: Local
    tomador: TomadorCte = Field(description="Quem contrata e paga o transporte.")
    remetente: Participante
    destinatario: Participante
    valor_total: Valor = Field(description="Valor total da prestação.", examples=["1200.00"])
    componentes: list[ComponenteFrete] = Field(default_factory=list, max_length=50)
    icms: IcmsTransporte = Field(default_factory=IcmsTransporte)
    pis_cofins: Valor = Field(
        Decimal("0"), description="Soma de PIS e COFINS embutida no frete. Reduz a base de IBS e CBS e não vai no XML."
    )
    ibs_cbs: IbsCbs | None = Field(None, description="Obrigatório no regime normal.")
    carga: CargaCte
    notas: list[ChaveNota] = Field(min_length=1, max_length=2000, description="NF-e transportadas.")
    observacao: texto(1, 2000) | None = None


class TipoEmitenteMdfe(StrEnum):
    TRANSPORTADOR = "TRANSPORTADOR"
    CARGA_PROPRIA = "CARGA_PROPRIA"


class Condutor(Base):
    nome: texto(2, 60) = Field(examples=["José Exemplo"])
    cpf: Cpf = Field(examples=["12345678909"])


class Rodado(StrEnum):
    TRUCK = "TRUCK"
    TOCO = "TOCO"
    CAVALO_MECANICO = "CAVALO_MECANICO"
    VAN = "VAN"
    UTILITARIO = "UTILITARIO"
    OUTROS = "OUTROS"


class Carroceria(StrEnum):
    NAO_APLICAVEL = "NAO_APLICAVEL"
    ABERTA = "ABERTA"
    FECHADA_BAU = "FECHADA_BAU"
    GRANELEIRA = "GRANELEIRA"
    PORTA_CONTAINER = "PORTA_CONTAINER"
    SIDER = "SIDER"


class Veiculo(Base):
    placa: Placa
    renavam: str | None = Field(None, pattern=r"^\d{9,11}$")
    tara_kg: int = Field(ge=1, le=999999, examples=[7500])
    capacidade_kg: int | None = Field(None, ge=1, le=999999)
    rodado: Rodado
    carroceria: Carroceria
    uf: Uf = Field(examples=["MG"])


class Reboque(Base):
    placa: Placa
    renavam: str | None = Field(None, pattern=r"^\d{9,11}$")
    tara_kg: int = Field(ge=1, le=999999)
    capacidade_kg: int = Field(ge=1, le=999999)
    carroceria: Carroceria
    uf: Uf


class Descarga(Base):
    codigo_municipio: str = Field(pattern=r"^\d{7}$", examples=["3550308"])
    municipio: texto(2, 60) = Field(examples=["São Paulo"])
    ctes: list[ChaveNota] = Field(default_factory=list, max_length=4000)
    notas: list[ChaveNota] = Field(default_factory=list, max_length=4000)


class TipoCarga(StrEnum):
    GRANEL_SOLIDO = "GRANEL_SOLIDO"
    GRANEL_LIQUIDO = "GRANEL_LIQUIDO"
    FRIGORIFICADA = "FRIGORIFICADA"
    CONTEINERIZADA = "CONTEINERIZADA"
    CARGA_GERAL = "CARGA_GERAL"
    NEOGRANEL = "NEOGRANEL"


class CargaMdfe(Base):
    tipo: TipoCarga = Field(examples=["CARGA_GERAL"])
    produto_predominante: texto(2, 120) = Field(examples=["Peças automotivas"])
    ncm: Annotated[str, BeforeValidator(_digitos)] | None = Field(None, pattern=r"^\d{8}$")
    valor: Valor = Field(examples=["15000.00"])
    peso_kg: Quantidade = Field(examples=["3200"])
    cep_carregamento: Annotated[str, BeforeValidator(_digitos)] | None = Field(None, pattern=r"^\d{8}$")
    cep_descarregamento: Annotated[str, BeforeValidator(_digitos)] | None = Field(None, pattern=r"^\d{8}$")


class ResponsavelSeguro(StrEnum):
    EMITENTE = "EMITENTE"
    CONTRATANTE = "CONTRATANTE"


class Seguro(Base):
    responsavel: ResponsavelSeguro
    cnpj_contratante: Cnpj | None = Field(None, description="Obrigatório quando o responsável é o contratante.")
    seguradora: texto(1, 30)
    cnpj_seguradora: Cnpj
    apolice: texto(1, 20)
    averbacoes: list[texto(1, 40)] = Field(min_length=1, max_length=100)


class Contratante(Base):
    cpf: Cpf | None = None
    cnpj: Cnpj | None = None
    nome: texto(2, 60)


class MDFeEntrada(Base):
    empresa_id: UUID
    referencia: Referencia = Field(examples=["manifesto-501"])
    serie: int = Field(1, ge=1, le=889)
    data_emissao: datetime | None = None
    emitente: TipoEmitenteMdfe = Field(description="`TRANSPORTADOR` manifesta CT-e. `CARGA_PROPRIA` manifesta NF-e.")
    uf_inicio: Uf = Field(examples=["MG"])
    uf_fim: Uf = Field(examples=["SP"])
    percurso: list[Uf] = Field(default_factory=list, max_length=25, description="Estados no meio do caminho, em ordem.")
    carregamento: list[Local] = Field(min_length=1, max_length=50)
    descarregamento: list[Descarga] = Field(min_length=1, max_length=100)
    veiculo: Veiculo
    reboques: list[Reboque] = Field(default_factory=list, max_length=3)
    condutores: list[Condutor] = Field(min_length=1, max_length=10)
    rntrc: Rntrc | None = Field(None, description="Obrigatório para `TRANSPORTADOR`.")
    ciot: list[Annotated[str, Field(pattern=r"^\d{12}$")]] = Field(default_factory=list, max_length=10)
    contratantes: list[Contratante] = Field(default_factory=list, max_length=100)
    seguros: list[Seguro] = Field(default_factory=list, max_length=20)
    carga: CargaMdfe
    observacao: texto(1, 5000) | None = None


# ---------- retornos ----------


class Tipo(StrEnum):
    NFE = "NFE"
    NFCE = "NFCE"
    NFSE = "NFSE"
    CTE = "CTE"
    MDFE = "MDFE"


class Status(StrEnum):
    PROCESSANDO = "PROCESSANDO"
    AUTORIZADO = "AUTORIZADO"
    REJEITADO = "REJEITADO"
    CANCELADO = "CANCELADO"
    ENCERRADO = "ENCERRADO"


class Links(BaseModel):
    consulta: str
    xml: str | None = None
    pdf: str | None = None


class Totais(BaseModel):
    total: Valor
    produtos: Valor | None = None
    desconto: Valor | None = None
    base_icms: Valor | None = None
    icms: Valor | None = None
    pis: Valor | None = None
    cofins: Valor | None = None
    base_ibs_cbs: Valor | None = None
    ibs: Valor | None = None
    cbs: Valor | None = None
    base_iss: Valor | None = None
    iss: Valor | None = None
    liquido: Valor | None = None


class Documento(BaseModel):
    """Retorno para você gravar junto da venda ou do serviço no seu sistema."""

    id: UUID = Field(description="Identificador do documento no conector.")
    referencia: str = Field(description="A mesma referência que você enviou.")
    empresa_id: UUID
    tipo: Tipo
    status: Status
    versao: int = Field(description="Cresce a cada mudança. Ignore notificações com versão menor que a já gravada.")
    serie: int
    numero: int | None = Field(description="Número da nota. Na NFS-e só existe depois da autorização.")
    chave: str | None = Field(description="Chave de acesso: 50 posições na NFS-e e 44 nos demais.")
    protocolo: str | None
    retorno_fisco: Retorno | None
    pendencia: str | None = Field(description="Por que ainda não há decisão. Só aparece em `PROCESSANDO`.")
    revisao_necessaria: bool = Field(
        False, description="Quando true, emissão bloqueada e retransmissão automática suspensa."
    )
    totais: Totais
    ambiente: str = Field(description="Só `producao` tem valor fiscal.", examples=["simulacao"])
    emitido_em: datetime
    autorizado_em: datetime | None
    links: Links


class ListaDocumentos(BaseModel):
    itens: list[Documento]
    proximo_cursor: str | None = Field(description="Envie em `cursor` para ler a próxima página.")


class ErroItem(BaseModel):
    campo: str = Field(description="Caminho do campo no JSON enviado.", examples=["itens[0].ncm"])
    codigo: str = Field(examples=["FORMATO"])
    mensagem: str


class Erro(BaseModel):
    codigo: str = Field(examples=["DADOS_INVALIDOS"])
    mensagem: str
    erros: list[ErroItem] = []
    request_id: str = Field(description="Informe este código ao pedir suporte.")
    documento_id: UUID | None = Field(None, description="Documento já existente, em caso de conflito.")


class Validacao(BaseModel):
    valido: bool
    erros: list[ErroItem]
    totais: Totais | None = Field(description="Valores calculados pelo conector. Nulo se os dados forem inválidos.")


class CancelamentoEntrada(Base):
    justificativa: texto(15, 255) = Field(examples=["Venda desfeita a pedido do cliente"])


class RecuperarNfceEntrada(Base):
    referencia: Referencia


class AlteracaoCte(Base):
    grupo: str = Field(pattern=r"^[A-Za-z0-9]{1,20}$", description="Grupo do XML.", examples=["rem"])
    campo: str = Field(pattern=r"^[A-Za-z0-9]{1,20}$", description="Campo do XML.", examples=["fone"])
    valor: texto(1, 500) = Field(examples=["3432100000"])


class CorrecaoEntrada(Base):
    """Não pode mudar valores, impostos, partes nem data de emissão."""

    correcao: texto(15, 1000) | None = Field(
        None, description="Para NF-e.", examples=["O volume correto da mercadoria é 2 caixas de papelão"]
    )
    alteracoes: list[AlteracaoCte] | None = Field(None, min_length=1, max_length=99, description="Para CT-e.")


class EncerramentoEntrada(Base):
    codigo_municipio: str = Field(pattern=r"^\d{7}$", description="Onde a viagem terminou.", examples=["3550308"])
    data: date | None = Field(None, description="Omita para usar hoje.")


class TipoEvento(StrEnum):
    CANCELAMENTO = "CANCELAMENTO"
    CARTA_CORRECAO = "CARTA_CORRECAO"
    ENCERRAMENTO = "ENCERRAMENTO"
    CONDUTOR = "CONDUTOR"


class StatusEvento(StrEnum):
    PROCESSANDO = "PROCESSANDO"
    REGISTRADO = "REGISTRADO"
    REJEITADO = "REJEITADO"


class Evento(BaseModel):
    id: UUID
    documento_id: UUID
    tipo: TipoEvento
    sequencia: int
    status: StatusEvento
    texto: str
    protocolo: str | None
    retorno_fisco: Retorno | None
    pendencia: str | None
    registrado_em: datetime


class MudancaStatus(BaseModel):
    versao: int
    status: Status
    detalhe: str
    ocorrido_em: datetime


class InutilizacaoEntrada(Base):
    empresa_id: UUID
    tipo: Annotated[
        Tipo, AfterValidator(lambda v: v if v in (Tipo.NFE, Tipo.NFCE) else _erro("só existe para NFE e NFCE"))
    ]
    serie: int = Field(1, ge=1, le=889)
    numero_inicial: int = Field(ge=1, le=999999999)
    numero_final: int = Field(ge=1, le=999999999)
    justificativa: texto(15, 255) = Field(examples=["Numeração pulada por falha no sistema de origem"])


class Inutilizacao(BaseModel):
    id: UUID
    empresa_id: UUID
    tipo: Tipo
    serie: int
    numero_inicial: int
    numero_final: int
    status: StatusEvento
    protocolo: str | None
    retorno_fisco: Retorno | None
    pendencia: str | None
    registrada_em: datetime


class TipoNotificacao(StrEnum):
    AUTORIZADO = "documento.autorizado"
    REJEITADO = "documento.rejeitado"
    CANCELADO = "documento.cancelado"
    ENCERRADO = "documento.encerrado"


class WebhookEntrada(Base):
    url: str = Field(pattern=r"^https?://", max_length=500, examples=["https://seu-sistema.com.br/retorno-fiscal"])
    eventos: list[TipoNotificacao] = Field(default_factory=lambda: list(TipoNotificacao), min_length=1)


class Webhook(BaseModel):
    id: UUID
    url: str
    eventos: list[TipoNotificacao]
    criado_em: datetime


class WebhookCriado(Webhook):
    segredo: str = Field(description="Usado para conferir a assinatura. Só aparece nesta resposta.")


class Notificacao(BaseModel):
    """Corpo enviado ao seu endereço."""

    id: UUID = Field(description="Igual em todas as tentativas da mesma notificação.")
    tipo: TipoNotificacao
    criada_em: datetime
    documento: Documento


class CapacidadeDocumento(BaseModel):
    tipo: str
    nome: str
    situacao: str = Field(description="`disponivel` ou `planejado`.")
    observacao: str
    limites: list[str]


class Capacidades(BaseModel):
    ambiente: str
    documentos: list[CapacidadeDocumento]
