import hashlib
import hmac
import json
import socket
import threading
import time
import uuid
from concurrent.futures import ThreadPoolExecutor
from decimal import Decimal
from http.server import BaseHTTPRequestHandler, HTTPServer

import psycopg
import pytest

from conector import autorizador, banco, notificacoes, servico, worker
from conector.fiscal import assinatura
from conector.fiscal.digitos import cnpj_valido, cpf_valido, gtin_valido
from conector.fiscal.especies import ESPECIES
from conftest import BANCO, dv

TIPOS = ["nfe", "nfce", "nfse", "cte", "mdfe"]
SIMPLES = {
    "icms": {"csosn": "102"},
    "pis": {"cst": "49"},
    "cofins": {"cst": "49"},
}


def sql(q, *v):
    with psycopg.connect(BANCO) as con:
        con.execute("SET app.sistema = 'on'")  # o isolamento vale até para o dono das tabelas
        c = con.execute(q, v)
        return c.fetchall() if c.description else None


def liberar():
    """Adianta o relógio das filas."""
    sql("UPDATE documento SET proxima_em = now(), trava_ate = NULL, criado_em = criado_em - interval '1 minute'")
    sql("UPDATE entrega SET proxima_em = now()")
    sql("UPDATE webhook SET pausa_ate = now()")


def codigos(r):
    return {(e["campo"], e["codigo"]) for e in r.json()["erros"]}


# ---------- emissão ----------


@pytest.mark.parametrize("tipo", TIPOS)
def test_emissao_completa(erp, tipo):
    r = erp.emitir(tipo)
    d = r.json()
    assert (r.status_code, d["status"], d["numero"] > 0, d["ambiente"]) == (200, "AUTORIZADO", True, "simulacao")
    assert r.headers["location"] == d["links"]["consulta"]
    xml = erp.get(d["links"]["xml"]).text
    final = "nfse" if tipo == "nfse" else ESPECIES[tipo.upper()].esquema_final
    assert assinatura.falhas_leiaute(xml, final) == []
    raiz = assinatura.ler(xml)
    interno = raiz.find(".//{*}DPS") if tipo == "nfse" else raiz[0]
    # A assinatura continua válida depois de o documento entrar no arquivo final.
    assert assinatura.conferir(assinatura.etree.tostring(interno, with_tail=False).decode()) == erp.empresa["cnpj"]
    assert raiz.findtext(".//{*}tpAmb") == "2"
    pdf = erp.get(d["links"]["pdf"])
    assert pdf.content.startswith(b"%PDF") and d["chave"] in pdf.headers["content-disposition"]
    assert [h["status"] for h in erp.get(f"/v1/documentos/{d['id']}/historico").json()] == ["PROCESSANDO", "AUTORIZADO"]


@pytest.mark.parametrize("tipo", TIPOS)
def test_cnpj_alfanumerico(nova, tipo):
    erp = nova(cnpj=dv(uuid.uuid4().hex[:6].upper() + "AB0001"))
    if tipo == "mdfe":
        assert codigos(erp.emitir(tipo)) == {("empresa_id", "NAO_SUPORTADO")}
        return
    d = erp.emitir(tipo).json()
    assert d["status"] == "AUTORIZADO"
    r = erp.post(f"/v1/documentos/{d['id']}/cancelamento", {"justificativa": "Venda desfeita pelo cliente"})
    assert r.json()["status"] == "REGISTRADO"


def test_calculo_conferido_a_mao(erp):
    # 29,80 x 18% = 5,364; x 1,65% = 0,4917; x 7,60% = 2,2648. Base nova: 29,80 - 5,36 - 0,49 - 2,26 = 21,69.
    item = erp.corpo("nfe")["itens"][0]
    t = erp.emitir("nfe", itens=[item], data_emissao="2027-01-15T10:00:00-03:00").json()["totais"]
    assert (t["icms"], t["pis"], t["cofins"], t["base_ibs_cbs"]) == ("5.36", "0.49", "2.26", "21.69")
    # Janeiro de 2027: CBS 10,40% = 2,25576; IBS 0,05% + 0,05% = 0,01 + 0,01.
    assert (t["cbs"], t["ibs"], t["total"]) == ("2.26", "0.02", "29.80")


def test_virada_de_regra_usa_hora_local(erp):
    def cbs(data):
        return erp.post("/v1/nfe/validar", erp.corpo("nfe", data_emissao=data)).json()["totais"]["cbs"]

    assert cbs("2027-01-01T02:59:59Z") == "0.20"  # ainda 31/12 em Minas
    assert cbs("2027-01-01T03:00:00Z") == "2.26"


def test_sem_regra_fiscal_bloqueia(erp):
    r = erp.emitir("nfe", data_emissao="2027-03-01T00:00:00-03:00")
    assert codigos(r) == {("data_emissao", "REGRA_SEM_VIGENCIA")}


def test_simples_nacional(nova):
    erp = nova(regime_tributario="SIMPLES_NACIONAL")
    item = erp.corpo("nfce")["itens"][0] | {"impostos": SIMPLES}
    assert erp.emitir("nfce", itens=[item]).json()["status"] == "AUTORIZADO"
    assert ("itens[0].impostos.icms.csosn", "OBRIGATORIO") in codigos(erp.emitir("nfce"))
    corpo = erp.corpo("nfse", percentual_tributos_simples="6.00")
    del corpo["ibs_cbs"]
    assert erp.post("/v1/nfse", corpo).json()["status"] == "AUTORIZADO"


@pytest.mark.parametrize("cst", ["20", "40", "41", "50", "60"])
def test_situacoes_de_icms(erp, cst):
    item = erp.corpo("nfe")["itens"][0]
    item["cest"] = "2806300"
    item["impostos"]["icms"] = {"cst": cst} | ({"aliquota": "18", "reducao_base": "33.33"} if cst == "20" else {})
    item["impostos"]["pis"] = item["impostos"]["cofins"] = {"cst": "06"}
    item["impostos"]["ibs_cbs"] = {"cst": "410", "classificacao": "410001"}
    d = erp.emitir("nfe", itens=[item]).json()
    assert d["status"] == "AUTORIZADO"
    assert d["totais"]["base_icms"] == ("19.87" if cst == "20" else "0.00")


def test_iss_retido(erp):
    d = erp.emitir("nfse", iss={"aliquota": "2.00", "retencao": "RETIDO_TOMADOR"}).json()
    assert (d["totais"]["iss"], d["totais"]["liquido"]) == ("20.00", "980.00")


# ---------- validação ----------


def test_devolve_todos_os_erros_de_uma_vez(erp):
    corpo = erp.corpo("nfe", valor_total="30.00")
    corpo["destinatario"]["cpf"] = "11111111111"
    corpo["itens"][0] |= {"gtin": "7891000100104", "cfop": "6102"}
    esperado = {
        ("destinatario.cpf", "DIGITO_VERIFICADOR"),
        ("itens[0].gtin", "DIGITO_VERIFICADOR"),
        ("itens[0].cfop", "CFOP"),
        ("valor_total", "TOTAL_DIVERGENTE"),
    }
    assert codigos(erp.post("/v1/nfe", corpo)) == esperado
    v = erp.post("/v1/nfe/validar", corpo)
    assert (v.status_code, v.json()["valido"], codigos(v)) == (200, False, esperado)


def test_erros_de_contrato_em_portugues(erp):
    corpo = erp.corpo("nfce", aliquota="1")
    corpo["itens"][0]["ncm"] = "12"
    corpo["itens"][0]["valor_unitario"] = "1,50"
    del corpo["valor_total"]
    r = erp.post("/v1/nfce", corpo)
    assert {("aliquota", "CAMPO_DESCONHECIDO"), ("itens[0].ncm", "FORMATO"), ("valor_total", "OBRIGATORIO")} < codigos(
        r
    )
    assert "itens[0].valor_unitario" in {e["campo"] for e in r.json()["erros"]}
    assert r.json()["request_id"] == r.headers["x-request-id"]
    assert not any("should" in e["mensagem"] or "{" in e["mensagem"][:10] for e in r.json()["erros"])


def test_caractere_que_o_fisco_recusa(erp):
    item = erp.corpo("nfe")["itens"][0] | {"descricao": "Caneca – azul"}
    assert codigos(erp.emitir("nfe", itens=[item])) == {("itens[0].descricao", "FORMATO")}
    item["descricao"] = "  Caneca &   <azul>\n é "
    assert erp.emitir("nfe", itens=[item]).json()["status"] == "AUTORIZADO"


@pytest.mark.parametrize(
    "valor,consumidor,esperado",
    [
        ("9999.99", False, None),
        ("10000.00", False, ("consumidor", "OBRIGATORIO")),
        ("10000.00", True, None),
        ("199999.99", True, None),
        ("200000.00", True, ("valor_total", "EXIGE_NFE")),
    ],
)
def test_limites_da_nfce(erp, valor, consumidor, esperado):
    item = erp.corpo("nfce")["itens"][0] | {"quantidade": "1", "valor_unitario": valor}
    extra = {"consumidor": {"cpf": "12345678909"}} if consumidor else {}
    corpo = erp.corpo("nfce", itens=[item], valor_total=valor, troco="0", **extra)
    corpo["pagamentos"] = [{"meio": "PIX", "valor": valor}]
    assert codigos(erp.post("/v1/nfce/validar", corpo)) == ({esperado} if esperado else set())


def test_interestadual(erp):
    corpo = erp.corpo("nfe", consumidor_final=False)
    d = corpo["destinatario"]
    del d["cpf"]
    d |= {"cnpj": "11222333000181", "indicador_ie": "CONTRIBUINTE", "inscricao_estadual": "110042490114"}
    d["endereco"] |= {"uf": "SP", "codigo_municipio": "3550308", "municipio": "São Paulo"}
    corpo["itens"][0]["cfop"] = "6102"
    assert erp.post("/v1/nfe", corpo).json()["status"] == "AUTORIZADO"
    corpo |= {"consumidor_final": True, "referencia": "outra"}
    assert ("destinatario.endereco.uf", "NAO_SUPORTADO") in codigos(erp.post("/v1/nfe", corpo))


def test_dados_invalidos_nao_gastam_numero(erp):
    erp.emitir("nfe", valor_total="1.00")
    erp.post("/v1/nfe/validar", erp.corpo("nfe"))
    assert erp.emitir("nfe").json()["numero"] == 1


def test_digitos():
    assert cnpj_valido("12ABC34501DE35") and cnpj_valido("11222333000181") and not cnpj_valido("11222333000182")
    assert cpf_valido("12345678909") and not cpf_valido("12345678900")
    assert gtin_valido("7891000100103") and not gtin_valido("7891000100104")


# ---------- repetição e concorrência ----------


def test_trinta_repeticoes_geram_uma_nota(erp):
    corpo, chave = erp.corpo("nfce"), uuid.uuid4().hex
    with ThreadPoolExecutor(15) as ex:
        rs = list(ex.map(lambda _: erp.post("/v1/nfce", corpo, chave), range(30)))
    assert {r.status_code for r in rs} <= {200, 202}
    assert len({r.json()["id"] for r in rs}) == 1
    assert sql("SELECT count(*) FROM documento WHERE empresa_id = %s", erp.empresa["id"]) == [(1,)]


def test_trinta_vendas_geram_trinta_numeros(erp):
    with ThreadPoolExecutor(15) as ex:
        rs = list(ex.map(lambda _: erp.emitir("nfce").json(), range(30)))
    assert sorted(r["numero"] for r in rs) == list(range(1, 31))
    assert {r["status"] for r in rs} == {"AUTORIZADO"}


def test_mesma_venda_com_chaves_diferentes(erp):
    corpo = erp.corpo("nfce")
    with ThreadPoolExecutor(10) as ex:
        rs = list(ex.map(lambda _: erp.post("/v1/nfce", corpo), range(10)))
    assert sorted(r.status_code for r in rs) == [200] + [409] * 9
    unico = next(r.json()["id"] for r in rs if r.status_code == 200)
    assert {r.json()["documento_id"] for r in rs if r.status_code == 409} == {unico}


def test_chave_com_outro_conteudo(erp):
    chave = uuid.uuid4().hex
    erp.emitir("nfce", chave)
    assert erp.emitir("nfce", chave).json()["codigo"] == "CHAVE_REUTILIZADA"


# ---------- falhas do fisco ----------


@pytest.mark.parametrize("tipo", TIPOS)
def test_resposta_perdida_nao_duplica(erp, tipo, monkeypatch):
    r = erp.emitir(tipo, simular="timeout")
    d = r.json()
    assert (r.status_code, d["status"], d["chave"], r.headers["retry-after"]) == (202, "PROCESSANDO", None, "2")
    assert erp.get(d["links"]["consulta"] + "/xml").json()["codigo"] == "SEM_ARQUIVO"

    def proibido(*_):
        raise AssertionError("reenviou sem consultar")

    monkeypatch.setattr(autorizador.SIMULADO, "autorizar", proibido)
    liberar()
    worker.rodada()
    assert erp.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


def test_fisco_fora_do_ar_e_volta(erp):
    d = erp.emitir("nfe", simular="indisponivel").json()
    for _ in range(3):
        liberar()
        worker.rodada()
    assert erp.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


def test_queda_do_processo_antes_de_transmitir(erp, monkeypatch):
    monkeypatch.setattr(servico, "processar", lambda _: False)
    d = erp.emitir("nfe").json()
    monkeypatch.undo()
    assert d["status"] == "PROCESSANDO"
    liberar()
    worker.rodada()
    assert erp.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


def test_dois_workers_no_mesmo_documento(erp, monkeypatch):
    monkeypatch.setattr(servico, "processar", lambda _: False)
    ident = erp.emitir("nfe").json()["id"]
    monkeypatch.undo()
    with ThreadPoolExecutor(8) as ex:
        assert sum(ex.map(lambda _: servico.processar(uuid.UUID(ident)), range(8))) == 1


def test_rejeicao_permite_novo_envio(erp):
    corpo = erp.corpo("nfe")
    d = erp.post("/v1/nfe", corpo, X_Simular="rejeitar").json()
    assert (d["status"], d["retorno_fisco"]["codigo"], d["links"]["xml"]) == ("REJEITADO", "999", None)
    novo = erp.post("/v1/nfe", corpo).json()
    assert (novo["status"], novo["numero"]) == ("AUTORIZADO", 2)


def test_simulador_recusa_xml_adulterado(erp):
    d = erp.emitir("nfe").json()
    (xml,) = sql("SELECT xml_envio FROM documento WHERE id = %s", d["id"])[0]
    base = {"tipo": "NFE", "cenario": "autorizar", "tentativas": 1, "id_envio": "x"}
    s = autorizador.Simulado()
    assert s.autorizar(base | {"xml_envio": xml.replace("<vNF>29.80", "<vNF>19.80")}).codigo == "297"
    assert s.autorizar(base | {"xml_envio": xml.replace("<vNF>29.80", "<vNF>abc")}).codigo == "225"


# ---------- eventos ----------


@pytest.mark.parametrize("tipo", TIPOS)
def test_cancelamento(erp, tipo):
    d = erp.emitir(tipo).json()
    rota, corpo = f"/v1/documentos/{d['id']}/cancelamento", {"justificativa": "Venda desfeita pelo cliente"}
    with ThreadPoolExecutor(5) as ex:
        rs = [r.json() for r in ex.map(lambda _: erp.post(rota, corpo), range(5))]
    # Quem chega junto pode ver o mesmo evento ainda em andamento.
    assert len({r["id"] for r in rs}) == 1 and "REGISTRADO" in {r["status"] for r in rs}
    depois = erp.get(d["links"]["consulta"]).json()
    assert (depois["status"], depois["versao"]) == ("CANCELADO", 3)
    assert erp.get(d["links"]["pdf"]).content.startswith(b"%PDF")


def test_cancelamento_fora_do_prazo(erp):
    d = erp.emitir("nfce").json()
    sql("UPDATE documento SET autorizado_em = autorizado_em - interval '31 minutes' WHERE id = %s", d["id"])
    e = erp.post(f"/v1/documentos/{d['id']}/cancelamento", {"justificativa": "Venda desfeita pelo cliente"}).json()
    assert (e["status"], e["retorno_fisco"]["codigo"]) == ("REJEITADO", "501")
    assert erp.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


def test_carta_de_correcao(erp):
    d, chave = erp.emitir("nfe").json(), uuid.uuid4().hex
    rota, corpo = f"/v1/documentos/{d['id']}/carta-correcao", {"correcao": "O volume correto é de 2 caixas"}
    a, b = erp.post(rota, corpo, chave).json(), erp.post(rota, corpo, chave).json()
    assert a["id"] == b["id"] and erp.post(rota, corpo).json()["sequencia"] == 2
    nfce = erp.emitir("nfce").json()
    assert erp.post(f"/v1/documentos/{nfce['id']}/carta-correcao", corpo).json()["codigo"] == "NAO_PERMITIDO"


def test_inutilizacao(erp):
    erp.emitir("nfe")
    base = {"empresa_id": erp.empresa["id"], "tipo": "NFE", "justificativa": "Falha no sistema de origem"}
    assert (
        erp.post("/v1/inutilizacoes", base | {"numero_inicial": 1, "numero_final": 3}).json()["codigo"]
        == "NUMERO_EM_USO"
    )
    faixa, chave = base | {"numero_inicial": 2, "numero_final": 5}, uuid.uuid4().hex
    a, b = erp.post("/v1/inutilizacoes", faixa, chave).json(), erp.post("/v1/inutilizacoes", faixa, chave).json()
    assert a["status"] == "REGISTRADO" and a["id"] == b["id"]
    assert erp.post("/v1/inutilizacoes", faixa).json()["codigo"] == "JA_INUTILIZADA"
    assert erp.emitir("nfe").json()["numero"] == 6


# ---------- segurança ----------


def test_um_integrador_nao_ve_o_outro(erp, nova):
    outro, d = nova(), erp.emitir("nfe").json()
    rota = d["links"]["consulta"]
    for r in ("", "/xml", "/pdf", "/eventos", "/historico"):
        assert outro.get(rota + r).status_code == 404
    assert outro.post(rota + "/cancelamento", {"justificativa": "Tentativa indevida aqui"}).status_code == 404
    assert outro.get("/v1/documentos").json()["itens"] == []
    assert codigos(outro.post("/v1/nfe", erp.corpo("nfe"))) == {("empresa_id", "NAO_ENCONTRADA")}
    r = outro.post(
        "/v1/empresas",
        {k: v for k, v in erp.empresa.items() if k not in ("id", "criada_em", "certificado", "producao_liberada")},
    )
    assert r.json()["codigo"] == "CNPJ_INDISPONIVEL"


def test_isolamento_no_proprio_banco(erp):
    erp.emitir("nfe")
    with banco.transacao() as con:
        assert con.execute("SELECT count(*) AS n FROM documento").fetchone()["n"] == 0
        assert con.execute("SELECT current_user AS u").fetchone()["u"] == "conector_app"


def test_banco_impede_nota_de_voltar_atras(erp):
    d = erp.emitir("nfe").json()
    with pytest.raises(psycopg.errors.RaiseException, match="transição proibida"):
        sql("UPDATE documento SET status = 'PROCESSANDO' WHERE id = %s", d["id"])
    with pytest.raises(psycopg.errors.RaiseException, match="imutáveis"):
        sql("UPDATE documento SET xml_autorizado = 'x' WHERE id = %s", d["id"])


def test_autenticacao(cliente):
    for h in ({}, {"Authorization": "Bearer cf_teste_errada"}, {"Authorization": "Basic abc"}):
        r = cliente.get("/v1/empresas", headers=h)
        assert (r.status_code, r.json()["codigo"]) == (401, "NAO_AUTENTICADO")


def test_configuracao_insegura_nao_sobe():
    from conector.config import Config

    boa = "A" * 43 + "="
    Config(ambiente="homologacao", chave_cofre=boa, webhook_local=False).conferir()
    for ruim in (
        {"ambiente": "teste"},
        {"ambiente": "producao", "chave_cofre": ""},
        {"ambiente": "homologacao", "chave_cofre": "curta"},
        {"ambiente": "producao", "chave_cofre": boa, "webhook_local": True},
    ):
        with pytest.raises(RuntimeError):
            Config(**ruim).conferir()


@pytest.mark.parametrize(
    "url",
    [
        "https://127.0.0.1/x",
        "https://169.254.169.254/",
        "https://[::1]/",
        "http://8.8.8.8/",
        "https://8.8.8.8/\x01",
        "https://[64:ff9b::a9fe:a9fe]/",
    ],
)
def test_webhook_recusa_rede_interna(monkeypatch, url):
    from conector.config import Config

    monkeypatch.setattr(notificacoes, "config", Config(webhook_local=False))
    with pytest.raises(ValueError):
        notificacoes._destino(url)


# ---------- consulta e webhook ----------


def test_paginacao_e_busca(erp):
    ids = [erp.emitir("nfce").json()["id"] for _ in range(5)]
    vistos, cursor = [], None
    while True:
        p = erp.get("/v1/documentos", limite=2, **({"cursor": cursor} if cursor else {})).json()
        vistos += [d["id"] for d in p["itens"]]
        cursor = p["proximo_cursor"]
        if not cursor:
            break
    assert vistos == ids[::-1]
    d = erp.emitir("nfe", referencia="pedido-42").json()
    assert [x["id"] for x in erp.get("/v1/documentos", referencia="pedido-42").json()["itens"]] == [d["id"]]
    assert erp.get("/v1/documentos", cursor="lixo").status_code == 400


@pytest.fixture
def receptor():
    recebidos, respostas = [], []

    class H(BaseHTTPRequestHandler):
        def do_POST(self):
            corpo = self.rfile.read(int(self.headers["Content-Length"])).decode()
            recebidos.append((dict(self.headers), corpo))
            self.send_response(respostas.pop(0) if respostas else 204)
            self.end_headers()

        def log_message(self, *_):
            pass

    s = HTTPServer(("127.0.0.1", 0), H)
    threading.Thread(target=s.serve_forever, daemon=True).start()
    yield f"http://localhost:{s.server_port}/retorno", recebidos, respostas
    s.shutdown()


def test_webhook(erp, receptor):
    url, recebidos, respostas = receptor
    w = erp.post("/v1/webhooks", {"url": url}).json()
    assert "segredo" not in erp.get("/v1/webhooks").json()[0]
    respostas.append(500)
    d = erp.emitir("nfse").json()
    worker.rodada()
    assert len(recebidos) == 1
    liberar()
    worker.rodada()
    assert len(recebidos) == 2 and recebidos[0][1] == recebidos[1][1]  # nova tentativa, mesmo conteúdo
    cab, corpo = recebidos[1]
    t, v1 = (p.split("=")[1] for p in cab["X-Conector-Assinatura"].split(","))
    assert hmac.new(w["segredo"].encode(), f"{t}.{corpo}".encode(), hashlib.sha256).hexdigest() == v1
    aviso = json.loads(corpo)
    assert aviso["tipo"] == "documento.autorizado" and aviso["documento"] == d
    assert erp.http.delete(f"/v1/webhooks/{w['id']}", headers=erp.h).status_code == 204
    erp.emitir("nfse")
    liberar()
    worker.rodada()
    assert len(recebidos) == 2


def test_openapi_descreve_tudo(cliente):
    spec = cliente.get("/openapi.json").json()
    assert "mudanca-de-status" in spec["webhooks"]
    for rota, ops in spec["paths"].items():
        for op in ops.values():
            assert op["summary"] and op["tags"] and "401" in op["responses"], rota
    assert "HTTPValidationError" not in spec["components"]["schemas"]
    assert cliente.get("/docs").status_code == 200


def test_somas_de_itens_batem_com_o_total(erp):
    item = erp.corpo("nfe")["itens"][0] | {"quantidade": "0.3333", "valor_unitario": "9.99", "desconto": "0.01"}
    corpo = erp.corpo("nfe", itens=[item] * 7, valor_total="23.24")
    corpo["pagamentos"][0]["valor"] = "23.24"
    d = erp.post("/v1/nfe", corpo).json()
    raiz = assinatura.ler(erp.get(d["links"]["xml"]).text)
    for campo in ("vICMS", "vPIS", "vCOFINS", "vProd", "vCBS"):
        partes = [Decimal(e.text) for e in raiz.findall(f".//{{*}}det//{{*}}{campo}")]
        assert sum(partes) == Decimal(raiz.findtext(f".//{{*}}total//{{*}}{campo}")), campo


def test_exemplos_seguem_o_contrato(erp):
    from conector import exemplos, modelos

    for nome, corpo in exemplos.RESPOSTAS.items():
        modelo = getattr(modelos, nome)
        assert modelo.model_validate(corpo).model_dump(mode="json").keys() == corpo.keys(), nome
    for corpo in exemplos.ERROS.values():
        modelos.Erro.model_validate(corpo)
    # O exemplo de resposta é o resultado real do exemplo de envio.
    d = erp.emitir("nfce").json()
    assert d["totais"] == exemplos.DOCUMENTO["totais"] and d.keys() == exemplos.DOCUMENTO.keys()


# ---------- transporte ----------


def test_cte_calculo_e_erros(erp):
    t = erp.emitir("cte").json()["totais"]
    # 1200 x 12% = 144. Base nova: 1200 - 144 - 43,80 = 1012,20.
    assert (t["icms"], t["base_ibs_cbs"], t["cbs"]) == ("144.00", "1012.20", "9.11")
    corpo = erp.corpo("cte", cfop="5353", valor_total="1300.00", icms={"cst": "40", "aliquota": "12"})
    corpo["notas"] = [corpo["notas"][0][:-1] + "0", corpo["notas"][0][:-1] + "0"]
    achados = codigos(erp.post("/v1/cte", corpo))
    assert {("cfop", "CFOP"), ("componentes", "TOTAL_DIVERGENTE"), ("icms.aliquota", "ALIQUOTA")} <= achados
    assert {("notas[0]", "DIGITO_VERIFICADOR"), ("notas", "REPETIDA")} <= achados


@pytest.mark.parametrize("icms", [{"cst": "20", "aliquota": "12", "reducao_base": "20"}, {"cst": "40"}, {"cst": "51"}])
def test_cte_situacoes_de_icms(erp, icms):
    assert erp.emitir("cte", icms=icms, tomador="DESTINATARIO").json()["status"] == "AUTORIZADO"


def test_cte_e_mdfe_no_simples(nova):
    erp = nova(regime_tributario="SIMPLES_NACIONAL")
    corpo = erp.corpo("cte", icms={})
    del corpo["ibs_cbs"]
    assert erp.post("/v1/cte", corpo).json()["status"] == "AUTORIZADO"
    assert erp.emitir("mdfe").json()["status"] == "AUTORIZADO"


def test_cte_carta_de_correcao(erp):
    d = erp.emitir("cte").json()
    rota = f"/v1/documentos/{d['id']}/carta-correcao"
    mudanca = {"alteracoes": [{"grupo": "rem", "campo": "fone", "valor": "3432100000"}]}
    assert erp.post(rota, mudanca).json()["status"] == "REGISTRADO"
    assert codigos(erp.post(rota, {"correcao": "O volume correto é de 2 caixas"})) == {("alteracoes", "OBRIGATORIO")}


def test_mdfe_da_carga_propria_ate_o_encerramento(erp):
    nota = erp.corpo("cte")["notas"]
    destino = {"codigo_municipio": "3550308", "municipio": "São Paulo", "notas": nota}
    corpo = erp.corpo("mdfe", emitente="CARGA_PROPRIA", descarregamento=[destino], percurso=["GO"])
    for campo in ("rntrc", "contratantes", "seguros"):
        del corpo[campo]
    d = erp.post("/v1/mdfe", corpo).json()
    assert d["status"] == "AUTORIZADO"
    base = f"/v1/documentos/{d['id']}"
    assert (
        erp.post(f"{base}/condutores", {"nome": "Ana Exemplo", "cpf": "12345678909"}).json()["status"] == "REGISTRADO"
    )
    fim = {"codigo_municipio": "3550308"}
    a, b = erp.post(f"{base}/encerramento", fim).json(), erp.post(f"{base}/encerramento", fim).json()
    assert a["status"] == "REGISTRADO" and a["id"] == b["id"]
    assert erp.get(base).json()["status"] == "ENCERRADO"
    r = erp.post(f"{base}/cancelamento", {"justificativa": "Tentativa depois de encerrar"})
    assert r.json()["codigo"] == "SITUACAO"


def test_mdfe_exige_dados_do_transportador(erp):
    corpo = erp.corpo("mdfe", percurso=["SP"])
    for campo in ("rntrc", "contratantes", "seguros"):
        del corpo[campo]
    del corpo["carga"]["cep_carregamento"]
    campos = {c for c, _ in codigos(erp.post("/v1/mdfe", corpo))}
    assert campos == {"rntrc", "contratantes", "seguros", "carga", "percurso"}


def test_todos_os_estados_tem_endereco():
    from conector.fiscal.enderecos import _SERVICOS, endereco
    from conector.fiscal.tabelas import UF_IBGE

    for uf in UF_IBGE:
        for tipo in ("NFE", "NFCE", "CTE", "MDFE"):
            for serv in _SERVICOS.get(tipo, _SERVICOS["NFE"]):
                prod, teste = endereco(tipo, serv, uf, "1"), endereco(tipo, serv, uf, "2")
                if serv != "qrcode":
                    assert prod.startswith("https://") and teste.startswith("https://"), (uf, tipo, serv)
                    assert prod != teste, (uf, tipo, serv)


def test_webhook_lento_ou_invalido_nao_prende_a_fila(erp, monkeypatch):
    s = socket.create_server(("127.0.0.1", 0))  # aceita a conexão e nunca responde
    monkeypatch.setattr(notificacoes, "PRAZO", 1)
    inicio = time.monotonic()
    erro = notificacoes._enviar(f"http://localhost:{s.getsockname()[1]}/", "x", "y", "{}")
    assert "Timeout" in erro and time.monotonic() - inicio < 3
    assert "ValueError" in notificacoes._enviar("https://8.8.8.8/\x01", "x", "y", "{}")
    s.close()


def test_corpo_gigante_sem_tamanho_declarado(cliente):
    r = cliente.post("/v1/nfe", content=(b"x" * 100_000 for _ in range(60)))
    assert r.status_code == 413


def test_continuar_a_numeracao_de_outro_sistema(erp):
    rota = f"/v1/empresas/{erp.empresa['id']}/series"

    def ajustar(n):
        return erp.http.put(rota, json={"tipo": "NFE", "proximo_numero": n}, headers=erp.h)

    assert ajustar(1501).status_code == 200
    assert erp.emitir("nfe").json()["numero"] == 1501
    assert ajustar(1500).json()["codigo"] == "NUMERO_JA_USADO"


def test_sem_vaga_a_nota_segue_pela_fila(erp, monkeypatch):
    monkeypatch.setattr(servico, "_VAGAS", threading.BoundedSemaphore(1))
    servico._VAGAS.acquire()
    d = erp.emitir("nfe").json()
    assert d["status"] == "PROCESSANDO"
    liberar()
    worker.rodada()
    assert erp.get(d["links"]["consulta"]).json()["status"] == "AUTORIZADO"


def test_api_nao_consegue_liberar_producao(erp):
    with pytest.raises(psycopg.errors.InsufficientPrivilege), banco.transacao(sistema=True) as con:
        con.execute("UPDATE empresa SET producao_liberada_por = 'x'")
    with pytest.raises(psycopg.errors.InsufficientPrivilege), banco.transacao(sistema=True) as con:
        con.execute(
            "INSERT INTO empresa (integrador_id, cnpj, dados, producao_liberada_por) "
            "SELECT integrador_id, 'x', dados, 'x' FROM empresa LIMIT 1"
        )


def test_remover_cadastro_indevido(nova):
    from conector.__main__ import remover_empresa

    a = nova()
    remover_empresa(a.empresa["cnpj"])
    b = nova(cnpj=a.empresa["cnpj"])
    b.emitir("nfe")
    with pytest.raises(SystemExit):
        remover_empresa(b.empresa["cnpj"])
