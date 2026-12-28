"""CT-e e MDF-e rodoviários: validação, cálculo e XML."""

import random
from datetime import datetime

from lxml import etree

from ..config import config
from ..modelos import (
    CTeEntrada,
    EmpresaEntrada,
    MDFeEntrada,
    Participante,
    ResponsavelSeguro,
    TipoEmitenteMdfe,
    TomadorCte,
)
from . import enderecos
from .assinatura import NS_CTE, NS_MDFE
from .calculo import SIMPLES, ZERO, Calculo, ItemCalculado, _data, _Erros, _ibs_cbs, _municipio, _pessoa, percentual
from .digitos import cnpj_valido, cpf_valido, dv_chave
from .tabelas import UF_IBGE
from .xml import CRT, VERSAO_APP, d2, montar

AVISO_CTE = "CTE EMITIDO EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL"
_UNIDADE = {"M3": "00", "KG": "01", "TONELADA": "02", "UNIDADE": "03", "LITRO": "04"}
_RODADO = {"TRUCK": "01", "TOCO": "02", "CAVALO_MECANICO": "03", "VAN": "04", "UTILITARIO": "05", "OUTROS": "06"}
_CARROCERIA = {
    "NAO_APLICAVEL": "00", "ABERTA": "01", "FECHADA_BAU": "02", "GRANELEIRA": "03", "PORTA_CONTAINER": "04", "SIDER": "05",
}  # fmt: skip
_TIPO_CARGA = {
    "GRANEL_SOLIDO": "01", "GRANEL_LIQUIDO": "02", "FRIGORIFICADA": "03", "CONTEINERIZADA": "04", "CARGA_GERAL": "05",
    "NEOGRANEL": "06",
}  # fmt: skip
CONDICAO_CCE_CTE = (
    "A Carta de Correção é disciplinada pelo Art. 58-B do CONVÊNIO/SINIEF 06/89: Fica permitida a utilização de carta de "
    "correção, para regularização de erro ocorrido na emissão de documentos fiscais relativos à prestação de serviço de "
    "transporte, desde que o erro não esteja relacionado com: I - as variáveis que determinam o valor do imposto tais "
    "como: base de cálculo, alíquota, diferença de preço, quantidade, valor da prestação;II - a correção de dados "
    "cadastrais que implique mudança do emitente, tomador, remetente ou do destinatário;III - a data de emissão ou de "
    "saída."
)


def _chave(erros: _Erros, campo: str, chave: str, modelos: tuple[str, ...]) -> None:
    if chave[-1] != dv_chave(chave[:-1]):
        erros.add(campo, "DIGITO_VERIFICADOR", "Chave de acesso inválida.")
    elif chave[20:22] not in modelos:
        erros.add(campo, "MODELO", f"A chave deve ser de documento modelo {' ou '.join(modelos)}.")


def _inscricao(erros: _Erros, empresa: EmpresaEntrada) -> None:
    if not empresa.inscricao_estadual:
        erros.add("empresa_id", "INSCRICAO_ESTADUAL", "A empresa precisa de inscrição estadual para este documento.")


# ---------- CT-e ----------


def calcular_cte(empresa: EmpresaEntrada, p: CTeEntrada) -> tuple[Calculo, list]:
    erros = _Erros()
    emissao, regra = _data(erros, p.data_emissao, empresa.endereco.uf)
    calc = Calculo(emissao, regra)
    _inscricao(erros, empresa)
    for nome in ("remetente", "destinatario"):
        x = getattr(p, nome)
        _pessoa(erros, nome, x)
        _municipio(erros, f"{nome}.endereco", x.endereco.codigo_municipio, x.endereco.uf)
    for nome in ("inicio", "fim"):
        x = getattr(p, nome)
        _municipio(erros, nome, x.codigo_municipio, x.uf)
    if p.cfop[0] != ("5" if p.inicio.uf == p.fim.uf else "6"):
        erros.add("cfop", "CFOP", "Comece com 5 no transporte dentro do estado e com 6 entre estados.")
    if p.valor_total == 0:
        erros.add("valor_total", "VALOR_ZERO", "O valor deve ser maior que zero.")
    soma = sum((c.valor for c in p.componentes), ZERO)
    if p.componentes and soma != p.valor_total:
        erros.add("componentes", "TOTAL_DIVERGENTE", f"Os componentes somam {soma:.2f}, total {p.valor_total:.2f}.")
    for i, chave in enumerate(p.notas):
        _chave(erros, f"notas[{i}]", chave, ("55",))
    if len(set(p.notas)) != len(p.notas):
        erros.add("notas", "REPETIDA", "Há chave repetida.")

    c = ItemCalculado(p.valor_total, p.valor_total)
    t, simples = p.icms, empresa.regime_tributario in SIMPLES
    if simples:
        if t.cst or t.aliquota or t.reducao_base:
            erros.add("icms", "REGIME", "Empresa do Simples Nacional ou MEI não informa CST nem alíquota no CT-e.")
    elif t.cst not in ("00", "20", "40", "41", "51"):
        erros.add("icms.cst", "OBRIGATORIO" if not t.cst else "NAO_SUPORTADO", "Use 00, 20, 40, 41 ou 51.")
    else:
        tributado = t.cst in ("00", "20")
        if tributado != bool(t.aliquota):
            erros.add("icms.aliquota", "ALIQUOTA", "Obrigatória nos CST 00 e 20 e proibida nos demais.")
        if (t.cst == "20") != bool(t.reducao_base):
            erros.add("icms.reducao_base", "REDUCAO", "Obrigatória no CST 20 e proibida nos demais.")
        if tributado and t.aliquota:
            c.base_icms = percentual(p.valor_total, 100 - (t.reducao_base or ZERO))
            c.icms = percentual(c.base_icms, t.aliquota)
    _ibs_cbs(erros, "ibs_cbs", p.ibs_cbs, empresa.regime_tributario)
    if p.pis_cofins > p.valor_total:
        erros.add("pis_cofins", "LIMITE", "Não pode ser maior que o valor da prestação.")
    if p.ibs_cbs and p.ibs_cbs.cst == "000" and regra:
        c.base_rtc = max(p.valor_total - c.icms - p.pis_cofins, ZERO)
        c.ibs_uf = percentual(c.base_rtc, regra.ibs_uf)
        c.ibs_mun = percentual(c.base_rtc, regra.ibs_mun)
        c.cbs = percentual(c.base_rtc, regra.cbs)
    calc.itens = [c]
    calc.totais = {
        "total": p.valor_total, "base_icms": c.base_icms, "icms": c.icms, "base_ibs_cbs": c.base_rtc,
        "ibs": c.ibs_uf + c.ibs_mun, "cbs": c.cbs,
    }  # fmt: skip
    return calc, erros


def _nova_chave(empresa: EmpresaEntrada, modelo: str, serie: int, numero: int, emissao: datetime) -> tuple[str, str]:
    codigo = f"{random.SystemRandom().randrange(10**8):08d}"
    base = f"{UF_IBGE[empresa.endereco.uf]}{emissao:%y%m}{empresa.cnpj}{modelo}{serie:03d}{numero:09d}1{codigo}"
    return base + dv_chave(base), codigo


def _participante(p: Participante, tag: str) -> list:
    e = p.endereco
    nome = p.nome if config.tp_amb == "1" else AVISO_CTE
    return [
        ("CNPJ", p.cnpj), ("CPF", p.cpf), ("IE", p.inscricao_estadual), ("xNome", nome),
        (
            tag,
            [
                ("xLgr", e.logradouro), ("nro", e.numero), ("xCpl", e.complemento), ("xBairro", e.bairro),
                ("cMun", e.codigo_municipio), ("xMun", e.municipio), ("CEP", e.cep), ("UF", e.uf),
                ("cPais", "1058"), ("xPais", "BRASIL"),
            ],
        ),
    ]  # fmt: skip


def _endereco_emitente(empresa: EmpresaEntrada) -> list:
    e = empresa.endereco
    return [
        ("xLgr", e.logradouro), ("nro", e.numero), ("xCpl", e.complemento), ("xBairro", e.bairro),
        ("cMun", e.codigo_municipio), ("xMun", e.municipio), ("CEP", e.cep), ("UF", e.uf),
    ]  # fmt: skip


def _emitente(empresa: EmpresaEntrada) -> list:
    return [
        ("CNPJ", empresa.cnpj), ("IE", empresa.inscricao_estadual), ("xNome", empresa.razao_social),
        ("xFant", empresa.nome_fantasia), ("enderEmit", _endereco_emitente(empresa)),
    ]  # fmt: skip


def montar_cte(empresa: EmpresaEntrada, p: CTeEntrada, calc: Calculo, numero: int) -> tuple[etree._Element, str]:
    chave, codigo = _nova_chave(empresa, "57", p.serie, numero, calc.emissao)
    c, uf = calc.itens[0], empresa.endereco.uf
    pagador = p.remetente if p.tomador == TomadorCte.REMETENTE else p.destinatario
    ide = [
        ("cUF", UF_IBGE[uf]), ("cCT", codigo), ("CFOP", p.cfop), ("natOp", p.natureza_operacao), ("mod", "57"),
        ("serie", p.serie), ("nCT", numero), ("dhEmi", calc.emissao.isoformat()), ("tpImp", "1"), ("tpEmis", "1"),
        ("cDV", chave[-1]), ("tpAmb", config.tp_amb), ("tpCTe", "0"), ("procEmi", "0"), ("verProc", VERSAO_APP),
        ("cMunEnv", empresa.endereco.codigo_municipio), ("xMunEnv", empresa.endereco.municipio), ("UFEnv", uf),
        ("modal", "01"), ("tpServ", "0"),
        ("cMunIni", p.inicio.codigo_municipio), ("xMunIni", p.inicio.municipio), ("UFIni", p.inicio.uf),
        ("cMunFim", p.fim.codigo_municipio), ("xMunFim", p.fim.municipio), ("UFFim", p.fim.uf),
        ("retira", "1"), ("indIEToma", "1" if pagador.inscricao_estadual else "9"),
        ("toma3", [("toma", "0" if p.tomador == TomadorCte.REMETENTE else "3")]),
    ]  # fmt: skip
    t = p.icms
    if empresa.regime_tributario in SIMPLES:
        icms = [("ICMSSN", [("CST", "90"), ("indSN", "1")])]
    elif t.cst in ("40", "41", "51"):
        icms = [("ICMS45", [("CST", t.cst)])]
    else:
        reducao = d2(t.reducao_base) if t.cst == "20" else None
        campos = [("CST", t.cst), ("pRedBC", reducao), ("vBC", d2(c.base_icms))]
        icms = [(f"ICMS{t.cst}", [*campos, ("pICMS", d2(t.aliquota)), ("vICMS", d2(c.icms))])]
    rtc = None
    if p.ibs_cbs:
        rtc, r = [("CST", p.ibs_cbs.cst), ("cClassTrib", p.ibs_cbs.classificacao)], calc.regra
        if p.ibs_cbs.cst == "000":
            grupo = [
                ("vBC", d2(c.base_rtc)),
                ("gIBSUF", [("pIBSUF", d2(r.ibs_uf)), ("vIBSUF", d2(c.ibs_uf))]),
                ("gIBSMun", [("pIBSMun", d2(r.ibs_mun)), ("vIBSMun", d2(c.ibs_mun))]),
                ("vIBS", d2(c.ibs_uf + c.ibs_mun)),
                ("gCBS", [("pCBS", d2(r.cbs)), ("vCBS", d2(c.cbs))]),
            ]
            rtc.append(("gIBSCBS", grupo))
    total = d2(p.valor_total)
    medidas = [
        ("infQ", [("cUnid", _UNIDADE[m.unidade]), ("tpMed", "00"), ("qCarga", f"{m.quantidade:.4f}")])
        for m in p.carga.medidas
    ]
    normal = [
        ("infCarga", [("vCarga", d2(p.carga.valor)), ("proPred", p.carga.produto_predominante), *medidas]),
        ("infDoc", [("infNFe", [("chave", n)]) for n in p.notas]),
        ("infModal", [("rodo", [("RNTRC", p.rntrc)])], {"versaoModal": "4.00"}),
    ]
    inf = [
        ("ide", ide),
        ("compl", [("xObs", p.observacao)] if p.observacao else None),
        ("emit", [*_emitente(empresa), ("CRT", CRT[empresa.regime_tributario])]),
        ("rem", _participante(p.remetente, "enderReme")),
        ("dest", _participante(p.destinatario, "enderDest")),
        (
            "vPrest",
            [
                ("vTPrest", total), ("vRec", total),
                *[("Comp", [("xNome", x.nome), ("vComp", d2(x.valor))]) for x in p.componentes],
            ],
        ),
        ("imp", [("ICMS", icms), ("IBSCBS", rtc)]),
        ("infCTeNorm", normal),
    ]  # fmt: skip
    qr = f"{enderecos.endereco('CTE', 'qrcode', uf, config.tp_amb)}?chCTe={chave}&tpAmb={config.tp_amb}"
    raiz = montar(NS_CTE, "CTe", [("infCte", inf, {"versao": "4.00", "Id": f"CTe{chave}"})])
    raiz.append(montar(NS_CTE, "infCTeSupl", [("qrCodCTe", qr)]))
    return raiz, chave


# ---------- MDF-e ----------


def calcular_mdfe(empresa: EmpresaEntrada, p: MDFeEntrada) -> tuple[Calculo, list]:
    erros = _Erros()
    emissao, regra = _data(erros, p.data_emissao, empresa.endereco.uf)
    _inscricao(erros, empresa)
    if not empresa.cnpj.isdigit():
        texto = "O leiaute atual do MDF-e ainda não aceita emitente com CNPJ alfanumérico."
        erros.add("empresa_id", "NAO_SUPORTADO", texto)
    transportador = p.emitente == TipoEmitenteMdfe.TRANSPORTADOR
    for i, x in enumerate(p.carregamento):
        _municipio(erros, f"carregamento[{i}]", x.codigo_municipio, x.uf)
        if x.uf != p.uf_inicio:
            erros.add(f"carregamento[{i}].uf", "UF", f"O carregamento deve ficar em {p.uf_inicio}, estado de início.")
    vistas: set[str] = set()
    for i, x in enumerate(p.descarregamento):
        campo = f"descarregamento[{i}]"
        _municipio(erros, campo, x.codigo_municipio, p.uf_fim)
        usar, evitar = (x.ctes, x.notas) if transportador else (x.notas, x.ctes)
        if not usar or evitar:
            quais = "ctes" if transportador else "notas"
            erros.add(campo, "DOCUMENTOS", f"{p.emitente} informa {quais} em cada descarregamento.")
        for lista, modelos in (("ctes", ("57",)), ("notas", ("55",))):
            for j, chave in enumerate(getattr(x, lista)):
                _chave(erros, f"{campo}.{lista}[{j}]", chave, modelos)
                if chave in vistas:
                    erros.add(f"{campo}.{lista}[{j}]", "REPETIDA", "Este documento já está no manifesto.")
                vistas.add(chave)
    if {p.uf_inicio, p.uf_fim} & set(p.percurso):
        erros.add("percurso", "UF", "Informe só os estados intermediários, sem o de início nem o de fim.")
    for i, c in enumerate(p.condutores):
        if not cpf_valido(c.cpf):
            erros.add(f"condutores[{i}].cpf", "DIGITO_VERIFICADOR", "CPF inválido.")
    if transportador and not p.rntrc:
        erros.add("rntrc", "OBRIGATORIO", "Informe o RNTRC do transportador.")
    if transportador and not p.seguros:
        erros.add("seguros", "OBRIGATORIO", "Informe o seguro da carga.")
    if transportador and not p.contratantes:
        erros.add("contratantes", "OBRIGATORIO", "Informe quem contratou o transporte.")
    for i, c in enumerate(p.contratantes):
        _pessoa(erros, f"contratantes[{i}]", c)
    for i, s in enumerate(p.seguros):
        if (s.responsavel == ResponsavelSeguro.CONTRATANTE) != bool(s.cnpj_contratante):
            erros.add(
                f"seguros[{i}].cnpj_contratante", "OBRIGATORIO", "Informe só quando o responsável é o contratante."
            )
        if s.cnpj_contratante and not cnpj_valido(s.cnpj_contratante):
            erros.add(f"seguros[{i}].cnpj_contratante", "DIGITO_VERIFICADOR", "CNPJ inválido.")
        if not cnpj_valido(s.cnpj_seguradora):
            erros.add(f"seguros[{i}].cnpj_seguradora", "DIGITO_VERIFICADOR", "CNPJ inválido.")
    g = p.carga
    if g.peso_kg == 0:
        erros.add("carga.peso_kg", "VALOR_ZERO", "O peso deve ser maior que zero.")
    if len(vistas) == 1 and not (g.cep_carregamento and g.cep_descarregamento):
        erros.add("carga", "LOTACAO", "Com um só documento, informe cep_carregamento e cep_descarregamento.")
    return Calculo(emissao, regra, [], {"total": g.valor}), erros


def montar_mdfe(empresa: EmpresaEntrada, p: MDFeEntrada, calc: Calculo, numero: int) -> tuple[etree._Element, str]:
    chave, codigo = _nova_chave(empresa, "58", p.serie, numero, calc.emissao)
    uf, transportador = empresa.endereco.uf, p.emitente == TipoEmitenteMdfe.TRANSPORTADOR
    ide = [
        ("cUF", UF_IBGE[uf]), ("tpAmb", config.tp_amb), ("tpEmit", "1" if transportador else "2"), ("mod", "58"),
        ("serie", p.serie), ("nMDF", numero), ("cMDF", codigo), ("cDV", chave[-1]), ("modal", "1"),
        ("dhEmi", calc.emissao.isoformat()), ("tpEmis", "1"), ("procEmi", "0"), ("verProc", VERSAO_APP),
        ("UFIni", p.uf_inicio), ("UFFim", p.uf_fim),
        *[
            ("infMunCarrega", [("cMunCarrega", x.codigo_municipio), ("xMunCarrega", x.municipio)])
            for x in p.carregamento
        ],
        *[("infPercurso", [("UFPer", u)]) for u in p.percurso],
    ]  # fmt: skip
    antt = [
        ("RNTRC", p.rntrc),
        *[("infCIOT", [("CIOT", c), ("CNPJ", empresa.cnpj)]) for c in p.ciot],
        *[("infContratante", [("xNome", c.nome), ("CPF", c.cpf), ("CNPJ", c.cnpj)]) for c in p.contratantes],
    ]
    v = p.veiculo
    tracao = [
        ("placa", v.placa), ("RENAVAM", v.renavam), ("tara", v.tara_kg), ("capKG", v.capacidade_kg),
        *[("condutor", [("xNome", c.nome), ("CPF", c.cpf)]) for c in p.condutores],
        ("tpRod", _RODADO[v.rodado]), ("tpCar", _CARROCERIA[v.carroceria]), ("UF", v.uf),
    ]  # fmt: skip
    reboques = [
        (
            "veicReboque",
            [
                ("placa", r.placa), ("RENAVAM", r.renavam), ("tara", r.tara_kg), ("capKG", r.capacidade_kg),
                ("tpCar", _CARROCERIA[r.carroceria]), ("UF", r.uf),
            ],
        )
        for r in p.reboques
    ]  # fmt: skip
    rodo = [("infANTT", antt if any(x[1] is not None for x in antt) else None), ("veicTracao", tracao), *reboques]
    descargas = [
        (
            "infMunDescarga",
            [
                ("cMunDescarga", x.codigo_municipio),
                ("xMunDescarga", x.municipio),
                *[("infCTe", [("chCTe", n)]) for n in x.ctes],
                *[("infNFe", [("chNFe", n)]) for n in x.notas],
            ],
        )
        for x in p.descarregamento
    ]
    seguros = []
    for s in p.seguros:
        contratante = s.responsavel == ResponsavelSeguro.CONTRATANTE
        cnpj = s.cnpj_contratante if contratante else empresa.cnpj
        partes = [
            ("infResp", [("respSeg", "2" if contratante else "1"), ("CNPJ", cnpj)]),
            ("infSeg", [("xSeg", s.seguradora), ("CNPJ", s.cnpj_seguradora)]),
            ("nApol", s.apolice),
            *[("nAver", a) for a in s.averbacoes],
        ]
        seguros.append(("seg", partes))
    g, lotacao = p.carga, None
    if g.cep_carregamento and g.cep_descarregamento:
        lotacao = [
            ("infLocalCarrega", [("CEP", g.cep_carregamento)]),
            ("infLocalDescarrega", [("CEP", g.cep_descarregamento)]),
        ]
    ctes, notas = sum(len(x.ctes) for x in p.descarregamento), sum(len(x.notas) for x in p.descarregamento)
    inf = [
        ("ide", ide),
        ("emit", _emitente(empresa)),
        ("infModal", [("rodo", rodo)], {"versaoModal": "3.00"}),
        ("infDoc", descargas),
        *seguros,
        (
            "prodPred",
            [
                ("tpCarga", _TIPO_CARGA[g.tipo]), ("xProd", g.produto_predominante), ("NCM", g.ncm),
                ("infLotacao", lotacao),
            ],
        ),
        (
            "tot",
            [
                ("qCTe", ctes or None), ("qNFe", notas or None), ("vCarga", d2(g.valor)), ("cUnid", "01"),
                ("qCarga", f"{g.peso_kg:.4f}"),
            ],
        ),
        ("infAdic", [("infCpl", p.observacao)] if p.observacao else None),
    ]  # fmt: skip
    qr = f"{enderecos.endereco('MDFE', 'qrcode', uf, config.tp_amb)}?chMDFe={chave}&tpAmb={config.tp_amb}"
    raiz = montar(NS_MDFE, "MDFe", [("infMDFe", inf, {"versao": "3.00", "Id": f"MDFe{chave}"})])
    raiz.append(montar(NS_MDFE, "infMDFeSupl", [("qrCodMDFe", qr)]))
    return raiz, chave


# ---------- eventos ----------


def montar_evento(
    tipo_doc: str, chave: str, cnpj: str, tipo: str, sequencia: int, quando: datetime, dados: dict, protocolo: str
) -> etree._Element:
    cte = tipo_doc == "CTE"
    if tipo == "CANCELAMENTO":
        codigo, grupo = "110111", "evCancCTe" if cte else "evCancMDFe"
        det = [("descEvento", "Cancelamento"), ("nProt", protocolo), ("xJust", dados["texto"])]
    elif tipo == "CARTA_CORRECAO":
        codigo, grupo = "110110", "evCCeCTe"
        itens = [
            (
                "infCorrecao",
                [("grupoAlterado", a["grupo"]), ("campoAlterado", a["campo"]), ("valorAlterado", a["valor"])],
            )
            for a in dados["alteracoes"]
        ]
        det = [("descEvento", "Carta de Correção"), *itens, ("xCondUso", CONDICAO_CCE_CTE)]
    elif tipo == "ENCERRAMENTO":
        codigo, grupo, municipio = "110112", "evEncMDFe", dados["codigo_municipio"]
        det = [
            ("descEvento", "Encerramento"), ("nProt", protocolo), ("dtEnc", dados["data"]), ("cUF", municipio[:2]),
            ("cMun", municipio),
        ]  # fmt: skip
    else:
        codigo, grupo = "110114", "evIncCondutorMDFe"
        det = [("descEvento", "Inclusao Condutor"), ("condutor", [("xNome", dados["nome"]), ("CPF", dados["cpf"])])]
    ns, raiz, campo, versao, casas = (
        (NS_CTE, "eventoCTe", "chCTe", "4.00", 3) if cte else (NS_MDFE, "eventoMDFe", "chMDFe", "3.00", 2)
    )
    inf = [
        ("cOrgao", chave[:2]), ("tpAmb", config.tp_amb), ("CNPJ", cnpj), (campo, chave),
        ("dhEvento", quando.isoformat()), ("tpEvento", codigo), ("nSeqEvento", sequencia),
        ("detEvento", [(grupo, det)], {"versaoEvento": versao}),
    ]  # fmt: skip
    ident = f"ID{codigo}{chave}{sequencia:0{casas}d}"
    return montar(ns, raiz, [("infEvento", inf, {"Id": ident})], versao=versao)
