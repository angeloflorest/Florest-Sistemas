"""Exemplos usados no Swagger, no guia e nos testes. Todos fictícios."""

from .fiscal.digitos import dv_chave

EMPRESA = {
    "cnpj": "12.345.678/0001-95",
    "razao_social": "Empresa Exemplo Ltda",
    "nome_fantasia": "Loja Exemplo",
    "inscricao_estadual": "0010000000000",
    "inscricao_municipal": "152422",
    "regime_tributario": "REGIME_NORMAL",
    "endereco": {
        "logradouro": "Avenida Rondon Pacheco",
        "numero": "1000",
        "bairro": "Centro",
        "codigo_municipio": "3170206",
        "municipio": "Uberlândia",
        "uf": "MG",
        "cep": "38400-000",
    },
}
ID_EMPRESA = "7f7c1b1e-5a43-4f0e-9d0e-0d6d6f3f2a11"

ITEM = {
    "codigo": "P001",
    "descricao": "Caneca de cerâmica",
    "ncm": "69120000",
    "cfop": "5102",
    "unidade": "UN",
    "quantidade": "2",
    "valor_unitario": "14.90",
    "impostos": {
        "icms": {"origem": "0", "cst": "00", "aliquota": "18.00"},
        "pis": {"cst": "01", "aliquota": "1.65"},
        "cofins": {"cst": "01", "aliquota": "7.60"},
        "ibs_cbs": {"cst": "000", "classificacao": "000001"},
    },
}
NFCE = {
    "empresa_id": ID_EMPRESA,
    "referencia": "venda-pdv03-815",
    "itens": [ITEM],
    "pagamentos": [{"meio": "DINHEIRO", "valor": "30.00"}],
    "troco": "0.20",
    "valor_total": "29.80",
}
NFE = {
    "empresa_id": ID_EMPRESA,
    "referencia": "pedido-816",
    "consumidor_final": True,
    "destinatario": {
        "cpf": "123.456.789-09",
        "nome": "Maria Exemplo",
        "endereco": {
            "logradouro": "Rua das Acácias",
            "numero": "45",
            "bairro": "Martins",
            "codigo_municipio": "3170206",
            "municipio": "Uberlândia",
            "uf": "MG",
            "cep": "38400-100",
        },
    },
    "itens": [ITEM],
    "pagamentos": [{"meio": "PIX", "valor": "29.80"}],
    "valor_total": "29.80",
}
NFSE = {
    "empresa_id": ID_EMPRESA,
    "referencia": "contrato-77-2026-12",
    "tomador": {"cnpj": "11.222.333/0001-81", "nome": "Cliente Exemplo S.A."},
    "servico": {
        "codigo_tributacao_nacional": "010101",
        "codigo_nbs": "115022000",
        "descricao": "Desenvolvimento de sistema sob encomenda",
        "codigo_municipio": "3170206",
        "municipio": "Uberlândia",
    },
    "valor_servico": "1000.00",
    "iss": {"aliquota": "2.00"},
    "ibs_cbs": {"cst": "000", "classificacao": "000001", "indicador_operacao": "100301"},
}


def chave_exemplo(modelo: str, numero: int = 816) -> str:
    base = f"31261212345678000195{modelo}001{numero:09d}112345678"
    return base + dv_chave(base)


_REMETENTE = {
    "cnpj": "11.222.333/0001-81",
    "nome": "Indústria Exemplo Ltda",
    "inscricao_estadual": "0020000000000",
    "endereco": EMPRESA["endereco"],
}
_DESTINATARIO = {
    "cnpj": "44.555.666/0001-81",
    "nome": "Atacado Exemplo S.A.",
    "inscricao_estadual": "110042490114",
    "endereco": {
        "logradouro": "Rua da Mooca",
        "numero": "500",
        "bairro": "Mooca",
        "codigo_municipio": "3550308",
        "municipio": "São Paulo",
        "uf": "SP",
        "cep": "03104-000",
    },
}
CTE = {
    "empresa_id": ID_EMPRESA,
    "referencia": "viagem-501",
    "cfop": "6353",
    "rntrc": "12345678",
    "inicio": {"codigo_municipio": "3170206", "municipio": "Uberlândia", "uf": "MG"},
    "fim": {"codigo_municipio": "3550308", "municipio": "São Paulo", "uf": "SP"},
    "tomador": "REMETENTE",
    "remetente": _REMETENTE,
    "destinatario": _DESTINATARIO,
    "valor_total": "1200.00",
    "componentes": [{"nome": "FRETE PESO", "valor": "1000.00"}, {"nome": "PEDAGIO", "valor": "200.00"}],
    "icms": {"cst": "00", "aliquota": "12.00"},
    "pis_cofins": "43.80",
    "ibs_cbs": {"cst": "000", "classificacao": "000001"},
    "carga": {
        "produto_predominante": "Peças automotivas",
        "valor": "15000.00",
        "medidas": [{"unidade": "KG", "quantidade": "3200"}],
    },
    "notas": [chave_exemplo("55")],
}
MDFE = {
    "empresa_id": ID_EMPRESA,
    "referencia": "manifesto-501",
    "emitente": "TRANSPORTADOR",
    "uf_inicio": "MG",
    "uf_fim": "SP",
    "carregamento": [{"codigo_municipio": "3170206", "municipio": "Uberlândia", "uf": "MG"}],
    "descarregamento": [{"codigo_municipio": "3550308", "municipio": "São Paulo", "ctes": [chave_exemplo("57")]}],
    "veiculo": {
        "placa": "ABC1D23",
        "tara_kg": 7500,
        "capacidade_kg": 14000,
        "rodado": "TRUCK",
        "carroceria": "FECHADA_BAU",
        "uf": "MG",
    },
    "condutores": [{"nome": "José Exemplo", "cpf": "123.456.789-09"}],
    "rntrc": "12345678",
    "contratantes": [{"cnpj": "11.222.333/0001-81", "nome": "Indústria Exemplo Ltda"}],
    "seguros": [
        {
            "responsavel": "EMITENTE",
            "seguradora": "Seguradora Exemplo",
            "cnpj_seguradora": "77.888.999/0001-81",
            "apolice": "123456",
            "averbacoes": ["0001"],
        }
    ],
    "carga": {
        "tipo": "CARGA_GERAL",
        "produto_predominante": "Peças automotivas",
        "valor": "15000.00",
        "peso_kg": "3200",
        "cep_carregamento": "38400-000",
        "cep_descarregamento": "03104-000",
    },
}

# ---------- respostas ----------

_ID = "c0a1f3de-52b7-4c0e-8a53-6f1d9e2b7a10"
_QUANDO = "2026-12-25T18:48:53-03:00"
_BASE = f"/v1/documentos/{_ID}"
DOCUMENTO = {
    "id": _ID,
    "referencia": "venda-pdv03-815",
    "empresa_id": ID_EMPRESA,
    "tipo": "NFCE",
    "status": "AUTORIZADO",
    "versao": 2,
    "serie": 1,
    "numero": 1,
    "chave": "31261212345678000195650010000000011305053986",
    "protocolo": "931260000000002",
    "retorno_fisco": {"codigo": "100", "motivo": "Autorizado o uso da NF-e"},
    "totais": {
        "total": "29.80",
        "produtos": "29.80",
        "desconto": "0.00",
        "base_icms": "29.80",
        "icms": "5.36",
        "pis": "0.49",
        "cofins": "2.26",
        "base_ibs_cbs": "21.69",
        "ibs": "0.02",
        "cbs": "0.20",
        "base_iss": None,
        "iss": None,
        "liquido": None,
    },
    "pendencia": None,
    "revisao_necessaria": False,
    "ambiente": "simulacao",
    "emitido_em": _QUANDO,
    "autorizado_em": _QUANDO,
    "links": {"consulta": _BASE, "xml": f"{_BASE}/xml", "pdf": f"{_BASE}/pdf"},
}
PENDENTE = DOCUMENTO | {
    "pendencia": "falha de comunicação com nfce.fazenda.mg.gov.br: ReadTimeout",
    "status": "PROCESSANDO",
    "versao": 1,
    "chave": None,
    "protocolo": None,
    "retorno_fisco": None,
    "autorizado_em": None,
    "links": {"consulta": _BASE, "xml": None, "pdf": None},
}
_EVENTO = {
    "id": "5b0a7c52-0f0e-4c57-9a06-3c1c2a9b1d44",
    "documento_id": _ID,
    "tipo": "CANCELAMENTO",
    "sequencia": 1,
    "status": "REGISTRADO",
    "texto": "Venda desfeita a pedido do cliente",
    "protocolo": "900000000000003",
    "retorno_fisco": {"codigo": "135", "motivo": "Evento registrado e vinculado ao documento"},
    "pendencia": None,
    "registrado_em": _QUANDO,
}
_PEDIDO = "0f6c2b9e4d7a4c1f8b3e5a6d7c8f9012"
RESPOSTAS = {
    "Conexao": {
        "tipo": "NFE",
        "orgao": "MG",
        "ambiente": "homologacao",
        "disponivel": True,
        "retorno_fisco": {"codigo": "107", "motivo": "Serviço em Operação"},
        "detalhe": None,
    },
    "Documento": DOCUMENTO,
    "ListaDocumentos": {"itens": [DOCUMENTO], "proximo_cursor": None},
    "Validacao": {"valido": True, "erros": [], "totais": DOCUMENTO["totais"]},
    "Evento": _EVENTO,
    "Inutilizacao": {
        "id": "a4e0b1f7-3f0b-4f5c-8f43-0d7a4f1c2b90",
        "empresa_id": ID_EMPRESA,
        "tipo": "NFCE",
        "serie": 1,
        "numero_inicial": 10,
        "numero_final": 12,
        "status": "REGISTRADO",
        "protocolo": "900000000000004",
        "retorno_fisco": {"codigo": "102", "motivo": "Inutilização de número homologado"},
        "pendencia": None,
        "registrada_em": _QUANDO,
    },
    "Notificacao": {
        "id": "e2b1c9a0-7d3e-4f58-b1a7-90c4d2e6f813",
        "tipo": "documento.autorizado",
        "criada_em": _QUANDO,
        "documento": DOCUMENTO,
    },
}


def _erro(codigo: str, mensagem: str, erros: list | None = None, documento: str | None = None) -> dict:
    corpo = {"codigo": codigo, "mensagem": mensagem, "erros": erros or [], "request_id": _PEDIDO}
    return corpo | ({"documento_id": documento} if documento else {})


ERROS = {
    "400": _erro("CURSOR_INVALIDO", "Use o valor de proximo_cursor sem alterar."),
    "401": _erro("NAO_AUTENTICADO", "Informe uma chave de acesso válida em Authorization: Bearer."),
    "404": _erro("NAO_ENCONTRADO", "Documento não encontrado para esta chave de acesso."),
    "409": _erro("REFERENCIA_JA_EMITIDA", "Já existe documento para esta referência. Consulte-o.", documento=_ID),
    "422": _erro(
        "DADOS_INVALIDOS",
        "2 problema(s) encontrado(s). Nada foi emitido.",
        [
            {
                "campo": "itens[0].cfop",
                "codigo": "CFOP",
                "mensagem": "CFOP incompatível: venda interna começa com 5.",
            },
            {
                "campo": "valor_total",
                "codigo": "TOTAL_DIVERGENTE",
                "mensagem": "Você informou 30.00, os itens somam 29.80.",
            },
        ],
    ),
}
