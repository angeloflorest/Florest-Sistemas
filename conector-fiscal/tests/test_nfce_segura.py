"""Regressões de NFC-e: decisões, timeout, conciliação e leiaute fiscal."""

from uuid import UUID

import psycopg
import pytest

import test_orgaos as orgaos
from conector import autorizador, servico
from conector.fiscal import assinatura
from conector.sefaz import Fisco
from test_conector import codigos, liberar, sql

ca = orgaos.ca
loja = orgaos.loja
orgao = orgaos.orgao
retomar = orgaos.retomar


@pytest.mark.parametrize("codigo", ["539", "110", "205", "301", "302", "303", "777"])
def test_retornos_nao_liberam_nova_nfce(codigo):
    with pytest.raises(autorizador.RequerRevisao):
        Fisco()._recusa({"tipo": "NFCE"}, codigo, "retorno de teste")


def test_nfce_rejeitada_permite_correcao_com_nova_chave(erp):
    corpo = erp.corpo("nfce")
    rejeitada = erp.post("/v1/nfce", corpo, X_Simular="rejeitar").json()
    assert rejeitada["status"] == "REJEITADO"
    assert rejeitada["retorno_fisco"]["codigo"] == "215"
    autorizada = erp.post("/v1/nfce", corpo).json()
    assert autorizada["status"] == "AUTORIZADO"
    assert autorizada["numero"] == rejeitada["numero"] + 1


def test_recuperacao_sem_id_respeita_empresa_e_integrador(erp, nova):
    corpo = erp.corpo("nfce")
    doc = erp.post("/v1/nfce", corpo).json()
    rota = f"/v1/empresas/{erp.empresa['id']}/nfce/recuperar"
    resposta = erp.post(rota, {"referencia": corpo["referencia"]})
    assert resposta.status_code == 200
    assert resposta.json()["id"] == doc["id"]
    outro = nova()
    assert outro.post(rota, {"referencia": corpo["referencia"]}).status_code == 404
    ausente = erp.post(rota, {"referencia": "venda-ainda-nao-localizada"})
    assert ausente.status_code == 404 and "não libera" in ausente.json()["mensagem"]


def test_timeout_recupera_original_sem_retransmitir(loja, orgao):
    corpo = loja.corpo("nfce")
    orgao.modo = "cai_depois"
    doc = loja.post("/v1/nfce", corpo).json()
    assert doc["status"] == "PROCESSANDO"
    orgao.modo = "normal"
    liberar()
    antes = len(orgao.pedidos)
    resposta = loja.post(f"/v1/documentos/{doc['id']}/conciliar")
    assert resposta.json()["status"] == "AUTORIZADO"
    assert not any(m == "POST" and p.endswith("autorizacao") for m, p, _ in orgao.pedidos[antes:])
    assert (
        loja.post(f"/v1/empresas/{loja.empresa['id']}/nfce/recuperar", {"referencia": corpo["referencia"]}).json()["id"]
        == doc["id"]
    )


def test_conciliacao_inconclusiva_suspende_retransmissao(loja, orgao):
    corpo = loja.corpo("nfce")
    orgao.modo = "fora"
    doc = loja.post("/v1/nfce", corpo).json()
    orgao.modo = "normal"
    liberar()
    antes = len(orgao.pedidos)
    resposta = loja.post(f"/v1/documentos/{doc['id']}/conciliar").json()
    assert resposta["status"] == "PROCESSANDO" and resposta["revisao_necessaria"]
    assert not any(p.endswith("autorizacao") for _, p, _ in orgao.pedidos[antes:])
    retomar()
    assert not any(p.endswith("autorizacao") for _, p, _ in orgao.pedidos[antes:])
    assert loja.post("/v1/nfce", corpo).status_code == 409


def test_resposta_539_fica_bloqueada(loja, orgao):
    orgao.modo = "rejeitar"
    corpo = loja.corpo("nfce")
    doc = loja.post("/v1/nfce", corpo).json()
    assert doc["status"] == "PROCESSANDO" and doc["revisao_necessaria"]
    assert "539" in doc["pendencia"]
    assert loja.post("/v1/nfce", corpo).status_code == 409


def test_protocolo_incompleto_nao_autoriza(loja, orgao, monkeypatch):
    original = orgao._prot

    def sem_protocolo(*args, **kwargs):
        texto = original(*args, **kwargs)
        import re

        return re.sub(r"<nProt>.*?</nProt>", "", texto)

    monkeypatch.setattr(orgao, "_prot", sem_protocolo)
    doc = loja.emitir("nfce").json()
    assert doc["status"] == "PROCESSANDO" and doc["revisao_necessaria"]
    assert doc["protocolo"] is None


def test_banco_recusa_protocolo_vazio(erp):
    doc = erp.emitir("nfce").json()
    with pytest.raises(psycopg.errors.CheckViolation):
        sql("UPDATE documento SET protocolo = '' WHERE id = %s", doc["id"])


def test_defesa_servico_nao_grava_autorizacao_incompleta(erp):
    corpo = erp.corpo("nfce")
    # Sem nota transmitida: simula a fronteira do autorizador devolvendo decisão incompleta.
    with pytest.MonkeyPatch.context() as patch:
        patch.setattr(servico, "_tentar_agora", lambda *_: None)
        doc = erp.post("/v1/nfce", corpo).json()
    with pytest.raises(autorizador.RequerRevisao):
        servico._decidir(UUID(doc["id"]), autorizador.Decisao("100", "autorizada", True, protocolo=""))
    assert erp.get(doc["links"]["consulta"]).json()["status"] == "PROCESSANDO"


def test_conciliacao_respeita_espera_do_consumo_indevido(loja, orgao):
    orgao.modo = "fora"
    doc = loja.emitir("nfce").json()
    orgao.modo = "consumo"
    retomar()
    antes = len(orgao.pedidos)
    assert loja.post(f"/v1/documentos/{doc['id']}/conciliar").json()["status"] == "PROCESSANDO"
    assert len(orgao.pedidos) == antes


def test_campos_fiscais_e_responsavel_tecnico_entram_no_xml(nova):
    erp = nova(
        responsavel_tecnico={
            "cnpj": "11222333000181",
            "contato": "Suporte Fiscal",
            "email": "fiscal@example.com",
            "telefone": "3433334444",
        }
    )
    corpo = erp.corpo("nfce")
    item = corpo["itens"][0]
    item["impostos"]["icms"]["aliquota_fcp"] = "2.00"
    item["tributos_aproximados"] = "5.00"
    item["beneficio_fiscal"] = "MG000001"
    doc = erp.post("/v1/nfce", corpo).json()
    assert doc["status"] == "AUTORIZADO", doc
    xml = erp.get(doc["links"]["xml"]).text
    assert assinatura.falhas_leiaute(xml, "procnfe") == []
    raiz = assinatura.ler(xml)
    assert raiz.findtext(".//{*}infRespTec/{*}xContato") == "Suporte Fiscal"
    assert raiz.findtext(".//{*}ICMSTot/{*}vFCP") == "0.60"
    assert raiz.findtext(".//{*}ICMSTot/{*}vTotTrib") == "5.00"
    assert raiz.findtext(".//{*}cBenef") == "MG000001"


@pytest.mark.parametrize("regime,codigo", [("REGIME_NORMAL", "60"), ("SIMPLES_NACIONAL", "500")])
def test_retencao_anterior_no_xml(nova, regime, codigo):
    erp = nova(regime_tributario=regime)
    corpo = erp.corpo("nfce")
    item = corpo["itens"][0]
    item["cest"] = "2806300"
    item["impostos"]["icms"] = {
        "cst" if codigo == "60" else "csosn": codigo,
        "st_retido": {
            "base": "30.00",
            "aliquota": "18.00",
            "icms_substituto": "1.00",
            "icms_retido": "4.40",
            "fcp": {"base": "30.00", "aliquota": "2.00", "valor": "0.60"},
        },
    }
    doc = erp.post("/v1/nfce", corpo).json()
    assert doc["status"] == "AUTORIZADO", doc
    raiz = assinatura.ler(erp.get(doc["links"]["xml"]).text)
    assert raiz.findtext(".//{*}vICMSSTRet") == "4.40"
    assert raiz.findtext(".//{*}ICMSTot/{*}vFCPSTRet") == "0.60"


def test_crt2_usa_cst_no_conector(nova):
    erp = nova(regime_tributario="SIMPLES_EXCESSO_SUBLIMITE")
    assert erp.emitir("nfce").json()["status"] == "AUTORIZADO"
    corpo = erp.corpo("nfce")
    corpo["itens"][0]["impostos"]["icms"] = {"csosn": "102"}
    assert ("itens[0].impostos.icms.cst", "OBRIGATORIO") in codigos(erp.post("/v1/nfce", corpo))


def test_fcp_cst20_exige_base_independente(erp):
    corpo = erp.corpo("nfce")
    icms = {"cst": "20", "aliquota": "18.00", "reducao_base": "50.00", "aliquota_fcp": "2.00"}
    corpo["itens"][0]["impostos"]["icms"] = icms
    assert ("itens[0].impostos.icms.base_fcp", "OBRIGATORIO") in codigos(erp.post("/v1/nfce", corpo))
    icms["base_fcp"] = "29.80"
    doc = erp.post("/v1/nfce", corpo).json()
    assert doc["status"] == "AUTORIZADO", doc
    raiz = assinatura.ler(erp.get(doc["links"]["xml"]).text)
    assert raiz.findtext(".//{*}ICMS20/{*}vBC") == "14.90"
    assert raiz.findtext(".//{*}ICMS20/{*}vBCFCP") == "29.80"
    assert raiz.findtext(".//{*}ICMSTot/{*}vFCP") == "0.60"


def test_precisao_preco_peso_pagamentos_e_troco(erp):
    corpo = erp.corpo("nfce")
    item = corpo["itens"][0]
    item.update(quantidade="0.3333", valor_unitario="19.9999", desconto="0.67", outros="1.00")
    corpo.update(valor_total="7.00", pagamentos=[{"meio": "DINHEIRO", "valor": "10.00"}], troco="3.00")
    doc = erp.post("/v1/nfce", corpo).json()
    assert doc["status"] == "AUTORIZADO", doc
    raiz = assinatura.ler(erp.get(doc["links"]["xml"]).text)
    assert raiz.findtext(".//{*}vUnCom") == "19.9999"
    assert raiz.findtext(".//{*}vTroco") == "3.00"


def test_cancelamento_sem_protocolo_nao_confirma(loja, orgao, monkeypatch):
    doc = loja.emitir("nfce").json()
    original = orgao._evento

    def sem_protocolo(*args):
        import re

        return re.sub(r"<nProt>.*?</nProt>", "", original(*args))

    monkeypatch.setattr(orgao, "_evento", sem_protocolo)
    resposta = loja.post(f"/v1/documentos/{doc['id']}/cancelamento", {"justificativa": "Venda desfeita pelo cliente"})
    assert resposta.json()["status"] == "PROCESSANDO"
    assert loja.get(doc["links"]["consulta"]).json()["status"] == "AUTORIZADO"
