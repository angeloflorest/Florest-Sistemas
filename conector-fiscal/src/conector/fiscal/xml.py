"""Monta os XML oficiais. O leiaute segue a ordem exata dos esquemas."""

import random
from datetime import datetime
from decimal import Decimal

from lxml import etree

from ..config import config
from ..modelos import (
    Destinatario,
    EmpresaEntrada,
    Endereco,
    IndicadorIE,
    MeioPagamento,
    NFCeEntrada,
    NFeEntrada,
    NFSeEntrada,
    Regime,
    RetencaoISS,
    TributacaoISS,
)
from .assinatura import NS_NFE, NS_NFSE
from .calculo import Calculo, ItemCalculado
from .digitos import dv_chave
from .tabelas import MEIOS_PAGAMENTO, UF_IBGE, url_consulta, url_qrcode

VERSAO_APP = "conector-0.2"
AVISO_NFE = "NF-E EMITIDA EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL"
AVISO_NFCE = "NOTA FISCAL EMITIDA EM AMBIENTE DE HOMOLOGACAO - SEM VALOR FISCAL"
CRT = {
    Regime.SIMPLES_NACIONAL: "1",
    Regime.SIMPLES_EXCESSO_SUBLIMITE: "2",
    Regime.REGIME_NORMAL: "3",
    Regime.MEI: "4",
}
_IE = {IndicadorIE.CONTRIBUINTE: "1", IndicadorIE.ISENTO: "2", IndicadorIE.NAO_CONTRIBUINTE: "9"}
_PRESENCA = {"PRESENCIAL": "1", "INTERNET": "2", "TELEATENDIMENTO": "3", "OUTROS": "9"}
CONDICAO_CCE = (
    "A Carta de Correção é disciplinada pelo § 1º-A do art. 7º do Convênio S/N, de 15 de dezembro de 1970 e pode ser "
    "utilizada para regularização de erro ocorrido na emissão de documento fiscal, desde que o erro não esteja "
    "relacionado com: I - as variáveis que determinam o valor do imposto tais como: base de cálculo, alíquota, "
    "diferença de preço, quantidade, valor da operação ou da prestação; II - a correção de dados cadastrais que "
    "implique mudança do remetente ou do destinatário; III - a data de emissão ou de saída."
)


def montar(ns: str, tag: str, filhos: list, **atributos: str) -> etree._Element:
    """Lista de pares (tag, valor). Valor None é omitido; lista vira subelemento."""
    raiz = etree.Element(f"{{{ns}}}{tag}", nsmap={None: ns}, **atributos)

    def preencher(pai: etree._Element, pares: list) -> None:
        for par in pares:
            nome, valor = par[0], par[1]
            if valor is None:
                continue
            el = etree.SubElement(pai, f"{{{ns}}}{nome}", **(par[2] if len(par) > 2 else {}))
            if isinstance(valor, list):
                preencher(el, valor)
            else:
                el.text = str(valor)

    preencher(raiz, filhos)
    return raiz


def d2(v: Decimal) -> str:
    return f"{v:.2f}"


def _aviso(aviso: str, valor: str) -> str:
    """Fora de produção a norma manda trocar o nome pelo aviso de que não há valor fiscal."""
    return valor if config.tp_amb == "1" else aviso


def _preco(v: Decimal) -> str:
    casas = max(2, -v.normalize().as_tuple().exponent)
    return f"{v:.{casas}f}"


def _endereco(e: Endereco) -> list:
    return [
        ("xLgr", e.logradouro), ("nro", e.numero), ("xCpl", e.complemento), ("xBairro", e.bairro),
        ("cMun", e.codigo_municipio), ("xMun", e.municipio), ("UF", e.uf), ("CEP", e.cep),
        ("cPais", "1058"), ("xPais", "BRASIL"),
    ]  # fmt: skip


def montar_nota(
    empresa: EmpresaEntrada, p: NFeEntrada | NFCeEntrada, calc: Calculo, numero: int
) -> tuple[etree._Element, str]:
    nfce = isinstance(p, NFCeEntrada)
    modelo, uf = ("65" if nfce else "55"), empresa.endereco.uf
    codigo = f"{random.SystemRandom().randrange(10**8):08d}"
    if int(codigo) == numero:
        codigo = f"{(numero + 1) % 10**8:08d}"
    base = f"{UF_IBGE[uf]}{calc.emissao:%y%m}{empresa.cnpj}{modelo}{p.serie:03d}{numero:09d}1{codigo}"
    chave = base + dv_chave(base)
    presenca = "1" if nfce else _PRESENCA[p.presenca]
    interestadual = not nfce and p.destinatario.endereco.uf != uf
    ide = [
        ("cUF", UF_IBGE[uf]), ("cNF", codigo), ("natOp", p.natureza_operacao), ("mod", modelo), ("serie", p.serie),
        ("nNF", numero), ("dhEmi", calc.emissao.isoformat()), ("tpNF", "1"), ("idDest", "2" if interestadual else "1"),
        ("cMunFG", empresa.endereco.codigo_municipio), ("tpImp", "4" if nfce else "1"), ("tpEmis", "1"),
        ("cDV", chave[-1]), ("tpAmb", config.tp_amb), ("finNFe", "1"),
        ("indFinal", "1" if nfce or p.consumidor_final else "0"), ("indPres", presenca),
        ("indIntermed", None if presenca == "1" else "0"), ("procEmi", "0"), ("verProc", VERSAO_APP),
    ]  # fmt: skip
    emit = [
        ("CNPJ", empresa.cnpj), ("xNome", empresa.razao_social), ("xFant", empresa.nome_fantasia),
        ("enderEmit", _endereco(empresa.endereco)), ("IE", empresa.inscricao_estadual),
        ("CRT", CRT[empresa.regime_tributario]),
    ]  # fmt: skip
    itens = [
        ("det", _det(item, c, calc, empresa, nfce and i == 1), {"nItem": str(i)})
        for i, (item, c) in enumerate(zip(p.itens, calc.itens, strict=True), 1)
    ]
    inf = [
        ("ide", ide),
        ("emit", emit),
        ("dest", _consumidor(p) if nfce else _dest(p.destinatario)),
        *itens,
        ("total", _total(p, calc)),
        ("transp", [("modFrete", "9")]),
        ("pag", _pagamentos(p)),
        ("infAdic", [("infCpl", p.informacoes_complementares)] if p.informacoes_complementares else None),
    ]
    if rt := empresa.responsavel_tecnico:
        inf.append(
            ("infRespTec", [("CNPJ", rt.cnpj), ("xContato", rt.contato), ("email", rt.email), ("fone", rt.telefone)])
        )
    raiz = montar(NS_NFE, "NFe", [("infNFe", inf, {"versao": "4.00", "Id": f"NFe{chave}"})])
    if nfce:
        qr = f"{url_qrcode(uf, config.tp_amb)}{chave}|3|{config.tp_amb}"
        raiz.append(montar(NS_NFE, "infNFeSupl", [("qrCode", qr), ("urlChave", url_consulta(uf, config.tp_amb))]))
    return raiz, chave


def _dest(d: Destinatario) -> list:
    return [
        ("CNPJ", d.cnpj), ("CPF", d.cpf), ("xNome", _aviso(AVISO_NFE, d.nome)), ("enderDest", _endereco(d.endereco)),
        ("indIEDest", _IE[d.indicador_ie]), ("IE", d.inscricao_estadual), ("email", d.email),
    ]  # fmt: skip


def _consumidor(p: NFCeEntrada) -> list | None:
    c = p.consumidor
    if not c:
        return None
    return [
        ("CNPJ", c.cnpj),
        ("CPF", c.cpf),
        ("xNome", _aviso(AVISO_NFE, c.nome) if c.nome else None),
        ("indIEDest", "9"),
    ]


def _det(item, c: ItemCalculado, calc: Calculo, empresa: EmpresaEntrada, com_aviso: bool) -> list:
    gtin = item.gtin or "SEM GTIN"
    prod = [
        ("cProd", item.codigo), ("cEAN", gtin), ("xProd", _aviso(AVISO_NFCE, item.descricao) if com_aviso else item.descricao),
        ("NCM", item.ncm), ("CEST", item.cest), ("CFOP", item.cfop),
        ("uCom", item.unidade), ("qCom", f"{item.quantidade:.4f}"), ("vUnCom", _preco(item.valor_unitario)),
        ("vProd", d2(c.bruto)),
        ("cEANTrib", gtin), ("uTrib", item.unidade), ("qTrib", f"{item.quantidade:.4f}"),
        ("vUnTrib", _preco(item.valor_unitario)),
        ("vDesc", d2(item.desconto) if item.desconto else None),
        ("vOutro", d2(item.outros) if item.outros else None), ("indTot", "1"),
    ]  # fmt: skip
    if item.beneficio_fiscal:
        # cBenef fica entre CEST e CFOP no leiaute oficial.
        pos = next(i for i, par in enumerate(prod) if par[0] == "CFOP")
        prod.insert(pos, ("cBenef", item.beneficio_fiscal))
    imp = item.impostos
    imposto = [
        ("vTotTrib", d2(item.tributos_aproximados) if item.tributos_aproximados is not None else None),
        ("ICMS", _grupo_icms(imp.icms, c)),
    ]
    for nome, tag in (("pis", "PIS"), ("cofins", "COFINS")):
        imposto.append(
            (tag, _grupo_contribuicao(getattr(imp, nome), tag, getattr(c, f"base_{nome}"), getattr(c, nome)))
        )
    if imp.ibs_cbs:
        rtc, r = [("CST", imp.ibs_cbs.cst), ("cClassTrib", imp.ibs_cbs.classificacao)], calc.regra
        if imp.ibs_cbs.cst == "000":
            rtc.append(
                (
                    "gIBSCBS",
                    [
                        ("vBC", d2(c.base_rtc)),
                        ("gIBSUF", [("pIBSUF", d2(r.ibs_uf)), ("vIBSUF", d2(c.ibs_uf))]),
                        ("gIBSMun", [("pIBSMun", d2(r.ibs_mun)), ("vIBSMun", d2(c.ibs_mun))]),
                        ("vIBS", d2(c.ibs_uf + c.ibs_mun)),
                        ("gCBS", [("pCBS", d2(r.cbs)), ("vCBS", d2(c.cbs))]),
                    ],
                )
            )
        imposto.append(("IBSCBS", rtc))
    return [("prod", prod), ("imposto", imposto)]


def _grupo_icms(t, c: ItemCalculado) -> list:
    retidos = []
    if r := t.st_retido:
        retidos = [
            ("vBCSTRet", d2(r.base)),
            ("pST", d2(r.aliquota)),
            ("vICMSSubstituto", d2(r.icms_substituto)),
            ("vICMSSTRet", d2(r.icms_retido)),
        ]
        if f := r.fcp:
            retidos += [("vBCFCPSTRet", d2(f.base)), ("pFCPSTRet", d2(f.aliquota)), ("vFCPSTRet", d2(f.valor))]
    if t.csosn:
        grupo = "ICMSSN500" if t.csosn == "500" else "ICMSSN102"
        return [(grupo, [("orig", t.origem), ("CSOSN", t.csosn), *retidos])]
    if t.cst in ("40", "41", "50", "60"):
        return [("ICMS60" if t.cst == "60" else "ICMS40", [("orig", t.origem), ("CST", t.cst), *retidos])]
    return [
        (
            f"ICMS{t.cst}",
            [
                ("orig", t.origem), ("CST", t.cst), ("modBC", "3"),
                ("pRedBC", d2(t.reducao_base) if t.cst == "20" else None),
                ("vBC", d2(c.base_icms)), ("pICMS", d2(t.aliquota)), ("vICMS", d2(c.icms)),
                *([] if t.aliquota_fcp is None else [
                    *([("vBCFCP", d2(c.base_fcp))] if t.cst == "20" else []),
                    ("pFCP", d2(t.aliquota_fcp)), ("vFCP", d2(c.fcp)),
                ]),
            ],
        )
    ]  # fmt: skip


def _grupo_contribuicao(t, tag: str, base: Decimal, valor: Decimal) -> list:
    if t.cst in ("01", "02"):
        campos = [("CST", t.cst), ("vBC", d2(base)), (f"p{tag}", d2(t.aliquota)), (f"v{tag}", d2(valor))]
        return [(f"{tag}Aliq", campos)]
    if t.cst in ("49", "99"):
        return [(f"{tag}Outr", [("CST", t.cst), ("vBC", "0.00"), (f"p{tag}", "0.00"), (f"v{tag}", "0.00")])]
    return [(f"{tag}NT", [("CST", t.cst)])]


def _total(p, calc: Calculo) -> list:
    t, z = calc.totais, "0.00"
    icms = [
        ("vBC", d2(t["base_icms"])), ("vICMS", d2(t["icms"])), ("vICMSDeson", z), ("vFCP", d2(t["fcp"])), ("vBCST", z),
        ("vST", z), ("vFCPST", z), ("vFCPSTRet", d2(sum((i.impostos.icms.st_retido.fcp.valor for i in p.itens if i.impostos.icms.st_retido and i.impostos.icms.st_retido.fcp), Decimal("0")))), ("vProd", d2(t["produtos"])), ("vFrete", z), ("vSeg", z),
        ("vDesc", d2(t["desconto"])), ("vII", z), ("vIPI", z), ("vIPIDevol", z), ("vPIS", d2(t["pis"])),
        ("vCOFINS", d2(t["cofins"])), ("vOutro", d2(t["outros"])), ("vNF", d2(t["total"])),
    ]  # fmt: skip
    if any(i.tributos_aproximados is not None for i in p.itens):
        icms.append(("vTotTrib", d2(sum((i.tributos_aproximados or Decimal("0") for i in p.itens), Decimal("0")))))
    total = [("ICMSTot", icms)]
    if any(i.impostos.ibs_cbs for i in p.itens):
        zeros = [("vDif", z), ("vDevTrib", z)]
        creditos = [("vCredPres", z), ("vCredPresCondSus", z)]
        ibs = [
            ("gIBSUF", [*zeros, ("vIBSUF", d2(calc.soma("ibs_uf")))]),
            ("gIBSMun", [*zeros, ("vIBSMun", d2(calc.soma("ibs_mun")))]),
            ("vIBS", d2(t["ibs"])),
            *creditos,
        ]
        cbs = [*zeros, ("vCBS", d2(t["cbs"])), *creditos]
        total.append(("IBSCBSTot", [("vBCIBSCBS", d2(t["base_ibs_cbs"])), ("gIBS", ibs), ("gCBS", cbs)]))
    return total


def _pagamentos(p) -> list:
    linhas = []
    for x in p.pagamentos:
        eletronico = x.meio in (MeioPagamento.CARTAO_CREDITO, MeioPagamento.CARTAO_DEBITO, MeioPagamento.PIX)
        linhas.append(
            (
                "detPag",
                [
                    ("tPag", MEIOS_PAGAMENTO[x.meio]),
                    ("xPag", x.descricao if x.meio == MeioPagamento.OUTROS else None),
                    ("vPag", d2(x.valor)),
                    ("card", [("tpIntegra", "2")] if eletronico else None),
                ],
            )
        )
    return [*linhas, ("vTroco", d2(p.troco) if p.troco else None)]


def montar_evento(chave: str, cnpj: str, tipo: str, sequencia: int, quando: datetime, dados: dict, protocolo: str):
    if tipo == "CANCELAMENTO":
        codigo, det = "110111", [("descEvento", "Cancelamento"), ("nProt", protocolo), ("xJust", dados["texto"])]
    else:
        codigo = "110110"
        det = [("descEvento", "Carta de Correção"), ("xCorrecao", dados["texto"]), ("xCondUso", CONDICAO_CCE)]
    inf = [
        ("cOrgao", chave[:2]), ("tpAmb", config.tp_amb), ("CNPJ", cnpj), ("chNFe", chave),
        ("dhEvento", quando.isoformat()), ("tpEvento", codigo), ("nSeqEvento", sequencia), ("verEvento", "1.00"),
        ("detEvento", det, {"versao": "1.00"}),
    ]  # fmt: skip
    return montar(NS_NFE, "evento", [("infEvento", inf, {"Id": f"ID{codigo}{chave}{sequencia:02d}"})], versao="1.00")


def montar_inutilizacao(
    empresa: EmpresaEntrada, modelo: str, serie: int, ini: int, fim: int, quando: datetime, just: str
):
    uf, ano = UF_IBGE[empresa.endereco.uf], f"{quando:%y}"
    ident = f"ID{uf}{ano}{empresa.cnpj}{modelo}{serie:03d}{ini:09d}{fim:09d}"
    inf = [
        ("tpAmb", config.tp_amb), ("xServ", "INUTILIZAR"), ("cUF", uf), ("ano", ano), ("CNPJ", empresa.cnpj),
        ("mod", modelo), ("serie", serie), ("nNFIni", ini), ("nNFFin", fim), ("xJust", just),
    ]  # fmt: skip
    return montar(NS_NFE, "inutNFe", [("infInut", inf, {"Id": ident})], versao="4.00")


# ---------- NFS-e nacional ----------


def montar_dps(empresa: EmpresaEntrada, p: NFSeEntrada, calc: Calculo, numero: int) -> tuple[etree._Element, str]:
    municipio = empresa.endereco.codigo_municipio
    ident = f"DPS{municipio}2{empresa.cnpj}{p.serie:05d}{numero:015d}"
    regime = empresa.regime_tributario
    simples = {Regime.MEI: "2", Regime.REGIME_NORMAL: "1"}.get(regime, "3")
    apuracao = {Regime.SIMPLES_NACIONAL: "1", Regime.SIMPLES_EXCESSO_SUBLIMITE: "2"}.get(regime)
    t = p.tomador
    toma = None
    if t:
        end = t.endereco and [
            ("endNac", [("cMun", t.endereco.codigo_municipio), ("CEP", t.endereco.cep)]),
            ("xLgr", t.endereco.logradouro), ("nro", t.endereco.numero), ("xCpl", t.endereco.complemento),
            ("xBairro", t.endereco.bairro),
        ]  # fmt: skip
        toma = [("CNPJ", t.cnpj), ("CPF", t.cpf), ("xNome", t.nome), ("end", end), ("email", t.email)]
    s = p.servico
    if p.percentual_tributos_simples is not None:
        total_trib = [("pTotTribSN", d2(p.percentual_tributos_simples))]
    else:
        total_trib = [("indTotTrib", "0")]
    trib = [
        (
            "tribMun",
            [
                ("tribISSQN", "1" if p.iss.tributacao == TributacaoISS.TRIBUTAVEL else "4"),
                ("tpRetISSQN", "2" if p.iss.retencao == RetencaoISS.RETIDO_TOMADOR else "1"),
                ("pAliq", d2(p.iss.aliquota) if p.iss.aliquota is not None else None),
            ],
        ),
        ("tribFed", _pis_cofins_servico(p, calc)),
        ("totTrib", total_trib),
    ]
    desconto = [("vDescIncond", d2(p.desconto_incondicionado))] if p.desconto_incondicionado else None
    rtc = p.ibs_cbs and [
        ("cIndOp", p.ibs_cbs.indicador_operacao),
        ("valores", [("trib", [("CST", p.ibs_cbs.cst), ("cClassTrib", p.ibs_cbs.classificacao)])]),
    ]
    inf = [
        ("tpAmb", config.tp_amb), ("dhEmi", calc.emissao.isoformat()), ("verAplic", VERSAO_APP), ("serie", f"{p.serie:05d}"),
        ("nDPS", numero), ("dCompet", (p.competencia or calc.emissao.date()).isoformat()), ("tpEmit", "1"),
        ("finNFSe", "0"), ("cLocEmi", municipio),
        (
            "prest",
            [
                ("CNPJ", empresa.cnpj), ("IM", empresa.inscricao_municipal),
                ("regTrib", [("opSimpNac", simples), ("regApTribSN", apuracao), ("regEspTrib", "0")]),
            ],
        ),
        ("toma", toma),
        ("indDest", "0"),
        (
            "serv",
            [
                ("locPrest", [("cLocPrestacao", s.codigo_municipio)]),
                (
                    "cServ",
                    [("cTribNac", s.codigo_tributacao_nacional), ("cNBS", s.codigo_nbs), ("xDescServ", s.descricao)],
                ),
            ],
        ),
        (
            "valores",
            [("vServPrest", [("vServ", d2(p.valor_servico))]), ("vDescCondIncond", desconto), ("trib", trib)],
        ),
        ("IBSCBS", rtc),
    ]  # fmt: skip
    return montar(NS_NFSE, "DPS", [("infDPS", inf, {"Id": ident})], versao="1.02"), ident


def _pis_cofins_servico(p: NFSeEntrada, calc: Calculo) -> list | None:
    t = p.pis_cofins
    if not t:
        return None
    campos = [("CST", t.cst)]
    if t.cst in ("01", "02"):
        c = calc.itens[0]
        campos += [
            ("vBCPisCofins", d2(c.base_pis)), ("pAliqPis", d2(t.aliquota_pis)), ("pAliqCofins", d2(t.aliquota_cofins)),
            ("vPis", d2(c.pis)), ("vCofins", d2(c.cofins)),
        ]  # fmt: skip
    return [("piscofins", campos)]


def montar_evento_nfse(chave: str, cnpj: str, quando: datetime, texto: str):
    det = [("xDesc", "Cancelamento de NFS-e"), ("cMotivo", "9"), ("xMotivo", texto)]
    inf = [
        ("tpAmb", config.tp_amb), ("verAplic", VERSAO_APP), ("dhEvento", quando.isoformat()), ("CNPJAutor", cnpj),
        ("chNFSe", chave), ("e101101", det),
    ]  # fmt: skip
    return montar(NS_NFSE, "pedRegEvento", [("infPedReg", inf, {"Id": f"PRE{chave}101101"})], versao="1.02")
