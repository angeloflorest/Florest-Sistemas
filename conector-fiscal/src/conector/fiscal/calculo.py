"""Validação de negócio e cálculo. Junta todos os erros antes de responder."""

from dataclasses import dataclass, field
from datetime import datetime, timedelta, timezone
from decimal import ROUND_HALF_UP, Decimal

from ..config import config
from ..erros import ErroCampo
from ..modelos import (
    EmpresaEntrada,
    IndicadorIE,
    MeioPagamento,
    NFCeEntrada,
    NFeEntrada,
    NFSeEntrada,
    Regime,
    RetencaoISS,
    TributacaoISS,
)
from .digitos import cnpj_valido, cpf_valido, gtin_valido
from .tabelas import CFOP_NFCE, FUSO_UF, UF_IBGE, RegraRTC, regra_rtc

ZERO = Decimal("0.00")
LIMITE_IDENTIFICACAO = Decimal("10000")
LIMITE_NFCE = Decimal("200000")
SIMPLES = (Regime.SIMPLES_NACIONAL, Regime.MEI)


def centavos(v: Decimal) -> Decimal:
    return v.quantize(Decimal("0.01"), ROUND_HALF_UP)


def percentual(base: Decimal, aliquota: Decimal) -> Decimal:
    return centavos(base * aliquota / 100)


@dataclass
class ItemCalculado:
    bruto: Decimal
    liquido: Decimal
    base_icms: Decimal = ZERO
    icms: Decimal = ZERO
    fcp: Decimal = ZERO
    base_fcp: Decimal = ZERO
    base_pis: Decimal = ZERO
    pis: Decimal = ZERO
    base_cofins: Decimal = ZERO
    cofins: Decimal = ZERO
    base_rtc: Decimal = ZERO
    ibs_uf: Decimal = ZERO
    ibs_mun: Decimal = ZERO
    cbs: Decimal = ZERO


@dataclass
class Calculo:
    emissao: datetime
    regra: RegraRTC | None
    itens: list[ItemCalculado] = field(default_factory=list)
    totais: dict[str, Decimal] = field(default_factory=dict)

    def soma(self, nome: str) -> Decimal:
        return sum((getattr(i, nome) for i in self.itens), ZERO)


class _Erros(list[ErroCampo]):
    def add(self, campo: str, codigo: str, mensagem: str) -> None:
        self.append(ErroCampo(campo, codigo, mensagem))


def momento(data: datetime | None, uf: str) -> datetime:
    fuso = timezone(timedelta(hours=FUSO_UF.get(uf, -3)))
    return (data or datetime.now(fuso)).astimezone(fuso).replace(microsecond=0)


def validar_empresa(e: EmpresaEntrada) -> list[ErroCampo]:
    erros = _Erros()
    if not cnpj_valido(e.cnpj):
        erros.add("cnpj", "DIGITO_VERIFICADOR", "CNPJ inválido.")
    _municipio(erros, "endereco", e.endereco.codigo_municipio, e.endereco.uf)
    if e.responsavel_tecnico and not cnpj_valido(e.responsavel_tecnico.cnpj):
        erros.add("responsavel_tecnico.cnpj", "DIGITO_VERIFICADOR", "CNPJ do responsável técnico inválido.")
    return erros


def _municipio(erros: _Erros, campo: str, codigo: str, uf: str) -> None:
    if codigo[:2] != UF_IBGE[uf]:
        erros.add(f"{campo}.codigo_municipio", "MUNICIPIO_UF", f"O código do município não pertence a {uf}.")


def _pessoa(erros: _Erros, campo: str, p) -> None:
    if bool(p.cpf) == bool(p.cnpj):
        erros.add(campo, "IDENTIFICACAO", "Informe cpf ou cnpj, um dos dois.")
    elif p.cpf and not cpf_valido(p.cpf):
        erros.add(f"{campo}.cpf", "DIGITO_VERIFICADOR", "CPF inválido.")
    elif p.cnpj and not cnpj_valido(p.cnpj):
        erros.add(f"{campo}.cnpj", "DIGITO_VERIFICADOR", "CNPJ inválido.")


def _data(erros: _Erros, data: datetime | None, uf: str) -> tuple[datetime, RegraRTC | None]:
    if data is not None and data.tzinfo is None:
        erros.add("data_emissao", "FUSO", "Informe o fuso horário, por exemplo 2027-01-15T10:00:00-03:00.")
        data = data.replace(tzinfo=timezone(timedelta(hours=-3)))
    emissao = momento(data, uf)
    if not config.simulado and emissao > datetime.now(emissao.tzinfo) + timedelta(minutes=5):
        erros.add("data_emissao", "DATA_FUTURA", "A data de emissão não pode estar no futuro.")
    regra = regra_rtc(emissao.date())
    if regra is None:
        erros.add(
            "data_emissao",
            "REGRA_SEM_VIGENCIA",
            "Não há regra fiscal cadastrada para esta data. Atualize as vigências antes de emitir.",
        )
    return emissao, regra


def calcular_mercadoria(empresa: EmpresaEntrada, p: NFeEntrada | NFCeEntrada) -> tuple[Calculo, list[ErroCampo]]:
    erros = _Erros()
    nfce = isinstance(p, NFCeEntrada)
    emissao, regra = _data(erros, p.data_emissao, empresa.endereco.uf)
    calc = Calculo(emissao, regra)
    if not empresa.inscricao_estadual:
        erros.add("empresa_id", "INSCRICAO_ESTADUAL", "A empresa precisa de inscrição estadual para este documento.")

    interestadual = False
    if nfce:
        if p.consumidor:
            _pessoa(erros, "consumidor", p.consumidor)
    else:
        interestadual = _destinatario(erros, empresa, p)

    for i, item in enumerate(p.itens):
        calc.itens.append(_item(erros, f"itens[{i}]", item, empresa, regra, nfce, interestadual))

    produtos, liquido = calc.soma("bruto"), calc.soma("liquido")
    calc.totais = {
        "total": liquido,
        "produtos": produtos,
        "desconto": sum((i.desconto for i in p.itens), ZERO),
        "outros": sum((i.outros for i in p.itens), ZERO),
        "base_icms": calc.soma("base_icms"),
        "icms": calc.soma("icms"),
        "fcp": calc.soma("fcp"),
        "pis": calc.soma("pis"),
        "cofins": calc.soma("cofins"),
        "base_ibs_cbs": calc.soma("base_rtc"),
        "ibs": calc.soma("ibs_uf") + calc.soma("ibs_mun"),
        "cbs": calc.soma("cbs"),
    }
    _totais(erros, p, liquido, nfce)
    return calc, erros


def _destinatario(erros: _Erros, empresa: EmpresaEntrada, p: NFeEntrada) -> bool:
    d = p.destinatario
    _pessoa(erros, "destinatario", d)
    _municipio(erros, "destinatario.endereco", d.endereco.codigo_municipio, d.endereco.uf)
    contribuinte = d.indicador_ie == IndicadorIE.CONTRIBUINTE
    if contribuinte != bool(d.inscricao_estadual):
        erros.add(
            "destinatario.inscricao_estadual",
            "INSCRICAO_ESTADUAL",
            "Obrigatória para CONTRIBUINTE e proibida para os demais.",
        )
    if d.indicador_ie == IndicadorIE.NAO_CONTRIBUINTE and not p.consumidor_final:
        erros.add("consumidor_final", "CONSUMIDOR_FINAL", "Quem não é contribuinte é sempre consumidor final.")
    interestadual = d.endereco.uf != empresa.endereco.uf
    if interestadual and p.consumidor_final:
        erros.add(
            "destinatario.endereco.uf",
            "NAO_SUPORTADO",
            "Venda interestadual a consumidor final exige diferencial de alíquota (DIFAL), ainda não disponível.",
        )
    return interestadual


def _item(erros, campo, item, empresa, regra, nfce, interestadual) -> ItemCalculado:
    if item.quantidade == 0 or item.valor_unitario == 0:
        erros.add(campo, "VALOR_ZERO", "Quantidade e valor unitário devem ser maiores que zero.")
    bruto = centavos(item.quantidade * item.valor_unitario)
    if item.desconto > bruto:
        erros.add(f"{campo}.desconto", "DESCONTO", "O desconto é maior que o valor do item.")
    liquido = bruto - item.desconto + item.outros
    if item.gtin and not gtin_valido(item.gtin):
        erros.add(f"{campo}.gtin", "DIGITO_VERIFICADOR", "GTIN inválido. Omita o campo se o produto não tiver código.")
    if nfce and item.cfop not in CFOP_NFCE:
        erros.add(f"{campo}.cfop", "CFOP", f"CFOP não aceito na NFC-e. Use um de: {', '.join(sorted(CFOP_NFCE))}.")
    elif not nfce and item.cfop[0] != ("6" if interestadual else "5"):
        tipo = "interestadual começa com 6" if interestadual else "interna começa com 5"
        erros.add(f"{campo}.cfop", "CFOP", f"CFOP incompatível: venda {tipo}.")
    c = ItemCalculado(bruto, liquido)
    if (
        item.beneficio_fiscal
        and item.beneficio_fiscal != "SEM CBENEF"
        and not item.beneficio_fiscal.startswith(empresa.endereco.uf)
    ):
        erros.add(f"{campo}.beneficio_fiscal", "UF", "O benefício fiscal deve pertencer à UF do emitente.")
    imp, simples = item.impostos, empresa.regime_tributario in SIMPLES
    _icms(erros, f"{campo}.impostos.icms", imp.icms, simples, item.cest, campo, c)
    for nome in ("pis", "cofins"):
        _contribuicao(erros, f"{campo}.impostos.{nome}", getattr(imp, nome), nome, c)
    _ibs_cbs(erros, f"{campo}.impostos.ibs_cbs", imp.ibs_cbs, empresa.regime_tributario)
    if imp.ibs_cbs and imp.ibs_cbs.cst == "000" and regra:
        # A base exclui os tributos atuais (LC 214/2025, art. 12).
        c.base_rtc = max(liquido - c.icms - c.fcp - c.pis - c.cofins, ZERO)
        c.ibs_uf = percentual(c.base_rtc, regra.ibs_uf)
        c.ibs_mun = percentual(c.base_rtc, regra.ibs_mun)
        c.cbs = percentual(c.base_rtc, regra.cbs)
    return c


def _icms(erros, campo, icms, simples, cest, campo_item, c) -> None:
    usar, outro = ("csosn", "cst") if simples else ("cst", "csosn")
    codigo = getattr(icms, usar)
    aceitos = {"102", "103", "300", "400", "500"} if simples else {"00", "20", "40", "41", "50", "60"}
    if getattr(icms, outro):
        erros.add(f"{campo}.{outro}", "REGIME", f"O regime tributário da empresa usa {usar}, não {outro}.")
    if not codigo:
        erros.add(f"{campo}.{usar}", "OBRIGATORIO", f"Informe o {usar}.")
        return
    if codigo not in aceitos:
        erros.add(
            f"{campo}.{usar}", "NAO_SUPORTADO", f"Código ainda não disponível. Use: {', '.join(sorted(aceitos))}."
        )
        return
    if icms.st_retido is not None and codigo not in ("60", "500"):
        erros.add(f"{campo}.st_retido", "NAO_PERMITIDO", "Retenção anterior somente no CST 60 ou CSOSN 500.")
    if icms.aliquota_fcp is not None and codigo not in ("00", "20"):
        erros.add(f"{campo}.aliquota_fcp", "NAO_PERMITIDO", "FCP próprio disponível somente nos CST 00 e 20.")
    if codigo == "20" and icms.aliquota_fcp is not None and icms.base_fcp is None:
        erros.add(f"{campo}.base_fcp", "OBRIGATORIO", "Informe a base própria do FCP no CST 20.")
    if icms.base_fcp is not None and (codigo != "20" or icms.aliquota_fcp is None):
        erros.add(f"{campo}.base_fcp", "NAO_PERMITIDO", "Base própria do FCP somente com alíquota de FCP no CST 20.")
    if icms.st_retido and icms.st_retido.fcp:
        ret = icms.st_retido.fcp
        if ret.valor != percentual(ret.base, ret.aliquota):
            erros.add(f"{campo}.st_retido.fcp", "TOTAL_DIVERGENTE", "FCP retido diverge da base e alíquota informadas.")
    if codigo in ("60", "500") and not cest:
        erros.add(f"{campo_item}.cest", "OBRIGATORIO", "Informe o CEST em item com substituição tributária.")
    tributado = codigo in ("00", "20")
    if tributado and not icms.aliquota:
        erros.add(f"{campo}.aliquota", "OBRIGATORIO", f"Informe a alíquota no CST {codigo}.")
    if not tributado and icms.aliquota:
        erros.add(f"{campo}.aliquota", "NAO_PERMITIDO", f"O código {codigo} não aceita alíquota.")
    if (codigo == "20") != bool(icms.reducao_base):
        erros.add(f"{campo}.reducao_base", "REDUCAO", "Obrigatória no CST 20 e proibida nos demais.")
    if tributado and icms.aliquota:
        c.base_icms = centavos(c.liquido * (100 - (icms.reducao_base or 0)) / 100)
        c.icms = percentual(c.base_icms, icms.aliquota)
        c.base_fcp = (icms.base_fcp or ZERO) if codigo == "20" else c.base_icms
        c.fcp = percentual(c.base_fcp, icms.aliquota_fcp or ZERO)


def _contribuicao(erros, campo, t, nome, c) -> None:
    if t.cst not in {"01", "02", "04", "05", "06", "07", "08", "09", "49", "99"}:
        erros.add(f"{campo}.cst", "NAO_SUPORTADO", "CST ainda não disponível.")
        return
    if t.cst in ("01", "02"):
        if not t.aliquota:
            erros.add(f"{campo}.aliquota", "OBRIGATORIO", f"Informe a alíquota no CST {t.cst}.")
            return
        setattr(c, f"base_{nome}", c.liquido)
        setattr(c, nome, percentual(c.liquido, t.aliquota))
    elif t.aliquota:
        erros.add(f"{campo}.aliquota", "NAO_PERMITIDO", f"O CST {t.cst} não aceita alíquota.")


def _ibs_cbs(erros, campo, t, regime) -> None:
    if t is None:
        if regime == Regime.REGIME_NORMAL:
            erros.add(campo, "OBRIGATORIO", "Informe a classificação de IBS e CBS: a empresa é do regime normal.")
        return
    if t.cst not in ("000", "410"):
        erros.add(f"{campo}.cst", "NAO_SUPORTADO", "CST ainda não disponível. Use 000 ou 410.")
    elif t.classificacao[:3] != t.cst:
        erros.add(f"{campo}.classificacao", "CLASSIFICACAO", "Os três primeiros dígitos devem ser iguais ao CST.")


def _totais(erros, p, liquido, nfce) -> None:
    aproximados = [i.tributos_aproximados is not None for i in p.itens]
    if any(aproximados) and not all(aproximados):
        erros.add(
            "itens", "TRIBUTOS_INCOMPLETOS", "Informe os tributos aproximados de todos os itens ou omita em todos."
        )
    if p.valor_total != liquido:
        erros.add(
            "valor_total", "TOTAL_DIVERGENTE", f"Você informou {p.valor_total:.2f}, os itens somam {liquido:.2f}."
        )
    meios = [x.meio for x in p.pagamentos]
    pago = sum((x.valor for x in p.pagamentos), ZERO)
    for i, x in enumerate(p.pagamentos):
        if x.meio == MeioPagamento.OUTROS and not x.descricao:
            erros.add(f"pagamentos[{i}].descricao", "OBRIGATORIO", "Descreva o meio de pagamento OUTROS.")
    if MeioPagamento.SEM_PAGAMENTO in meios:
        if nfce or len(meios) > 1 or pago or p.troco:
            erros.add("pagamentos", "SEM_PAGAMENTO", "SEM_PAGAMENTO só vale na NF-e, sozinho, com valor e troco zero.")
    elif pago - p.troco != liquido:
        erros.add(
            "pagamentos",
            "PAGAMENTO_DIVERGENTE",
            f"Pagamentos menos troco somam {pago - p.troco:.2f}, total {liquido:.2f}.",
        )
    dinheiro = sum((x.valor for x in p.pagamentos if x.meio == MeioPagamento.DINHEIRO), ZERO)
    if p.troco > dinheiro:
        erros.add("troco", "TROCO", "O troco não pode ser maior que o valor pago em dinheiro.")
    if nfce and liquido >= LIMITE_NFCE:
        erros.add("valor_total", "EXIGE_NFE", "A partir de R$ 200.000,00 emita NF-e.")
    elif nfce and liquido >= LIMITE_IDENTIFICACAO and not p.consumidor:
        erros.add("consumidor", "OBRIGATORIO", "Identifique o consumidor a partir de R$ 10.000,00.")


def calcular_servico(empresa: EmpresaEntrada, p: NFSeEntrada) -> tuple[Calculo, list[ErroCampo]]:
    erros = _Erros()
    emissao, regra = _data(erros, p.data_emissao, empresa.endereco.uf)
    calc = Calculo(emissao, regra)
    if p.competencia and p.competencia > emissao.date():
        erros.add("competencia", "DATA", "A competência não pode ser posterior à emissão.")
    if p.tomador:
        _pessoa(erros, "tomador", p.tomador)
        if p.tomador.endereco:
            _municipio(erros, "tomador.endereco", p.tomador.endereco.codigo_municipio, p.tomador.endereco.uf)
    elif p.iss.retencao == RetencaoISS.RETIDO_TOMADOR:
        erros.add("tomador", "OBRIGATORIO", "Informe o tomador quando ele retém o ISS.")
    if p.servico.codigo_municipio[:2] not in UF_IBGE.values():
        erros.add("servico.codigo_municipio", "MUNICIPIO_UF", "Código de município inexistente.")
    if p.valor_servico == 0:
        erros.add("valor_servico", "VALOR_ZERO", "O valor deve ser maior que zero.")
    if p.desconto_incondicionado > p.valor_servico:
        erros.add("desconto_incondicionado", "DESCONTO", "O desconto é maior que o valor do serviço.")
    tributavel = p.iss.tributacao == TributacaoISS.TRIBUTAVEL
    if tributavel and p.iss.aliquota is None:
        erros.add("iss.aliquota", "OBRIGATORIO", "Informe a alíquota do ISS.")
    if not tributavel and (p.iss.aliquota or p.iss.retencao != RetencaoISS.NAO_RETIDO):
        erros.add("iss", "NAO_PERMITIDO", "Sem incidência de ISS não há alíquota nem retenção.")
    if p.iss.aliquota and p.iss.aliquota > 5:
        erros.add("iss.aliquota", "ALIQUOTA", "O ISS vai até 5%.")
    _ibs_cbs(erros, "ibs_cbs", p.ibs_cbs, empresa.regime_tributario)
    if empresa.regime_tributario in (Regime.SIMPLES_NACIONAL, Regime.SIMPLES_EXCESSO_SUBLIMITE):
        if p.percentual_tributos_simples is None:
            erros.add("percentual_tributos_simples", "OBRIGATORIO", "Informe a alíquota total do Simples Nacional.")
    elif p.percentual_tributos_simples is not None:
        erros.add("percentual_tributos_simples", "NAO_PERMITIDO", "Só para empresas do Simples Nacional.")

    t = p.pis_cofins
    if t:
        tributado = t.cst in ("01", "02")
        if t.cst not in ("01", "02", "04", "05", "06", "07", "08", "09"):
            erros.add("pis_cofins.cst", "NAO_SUPORTADO", "CST ainda não disponível.")
        if tributado != (t.aliquota_pis is not None and t.aliquota_cofins is not None):
            erros.add("pis_cofins", "ALIQUOTA", "As alíquotas são obrigatórias nos CST 01 e 02 e proibidas nos demais.")

    base = max(p.valor_servico - p.desconto_incondicionado, ZERO)
    iss = percentual(base, p.iss.aliquota) if tributavel and p.iss.aliquota else ZERO
    c = ItemCalculado(p.valor_servico, base)
    if t and t.cst in ("01", "02") and t.aliquota_pis is not None and t.aliquota_cofins is not None:
        c.base_pis = c.base_cofins = base
        c.pis, c.cofins = percentual(base, t.aliquota_pis), percentual(base, t.aliquota_cofins)
    if p.ibs_cbs and p.ibs_cbs.cst == "000" and regra:
        c.base_rtc = max(base - iss - c.pis - c.cofins, ZERO)
        c.ibs_uf = percentual(c.base_rtc, regra.ibs_uf)
        c.ibs_mun = percentual(c.base_rtc, regra.ibs_mun)
        c.cbs = percentual(c.base_rtc, regra.cbs)
    calc.itens = [c]
    calc.totais = {
        "total": p.valor_servico,
        "desconto": p.desconto_incondicionado,
        "base_iss": base if tributavel else ZERO,
        "iss": iss,
        "pis": c.pis,
        "cofins": c.cofins,
        "base_ibs_cbs": c.base_rtc,
        "ibs": c.ibs_uf + c.ibs_mun,
        "cbs": c.cbs,
        "liquido": base - (iss if p.iss.retencao == RetencaoISS.RETIDO_TOMADOR else ZERO),
    }
    return calc, erros
