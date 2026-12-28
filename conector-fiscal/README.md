# Conector Fiscal

API que recebe os dados de qualquer sistema, valida, gera o documento fiscal e devolve o retorno para vincular na origem.

Conecta direto aos órgãos, sem intermediário: SEFAZ dos 27 estados, SVRS e Sefin Nacional.

| Documento | Órgão | Eventos |
|---|---|---|
| NF-e (55) | SEFAZ do estado ou autorizador virtual | Cancelamento, carta de correção, inutilização |
| NFC-e (65), o cupom fiscal eletrônico atual | SEFAZ do estado ou autorizador virtual | Cancelamento, inutilização |
| CT-e (57) rodoviário | SEFAZ do estado ou autorizador virtual | Cancelamento, carta de correção |
| MDF-e (58) rodoviário | SVRS, para todo o país | Cancelamento, encerramento, condutor |
| NFS-e, padrão nacional 1.02 | Sefin Nacional | Cancelamento |

**Validação desta entrega:** os testes usam banco exclusivo e servidores locais que imitam os órgãos, exigem certificado e conferem os esquemas. A homologação informada pela equipe não foi repetida nesta revisão. A versão corrigida precisa de validação em homologação antes de liberação de produção. Veja `docs/INTEGRACAO-ERP-NFCE.md`.

## Rodar com Docker

```bash
docker compose up --build -d
docker compose exec api python -m conector criar-integrador "Meu ERP"
```

Abra http://localhost:8000/docs, clique em **Authorize** e cole a chave exibida.

## Rodar sem Docker

Precisa de Python 3.12, [uv](https://docs.astral.sh/uv/) e PostgreSQL 16 ou superior.

```bash
export DATABASE_URL=postgresql://postgres:postgres@localhost:5432/conector
uv sync
uv run python -m conector migrar
uv run python -m conector criar-integrador "Meu ERP"
uv run python -m conector api
```

## Testar

```bash
createdb conector_teste        # é apagado a cada execução
TEST_DATABASE_URL=postgresql://postgres:postgres@localhost:5432/conector_teste uv run pytest
```

Com a API no ar, `uv run python exemplos/cliente_exemplo.py CHAVE` percorre a integração como um sistema de terceiro.

## Configuração

| Variável | Padrão | Uso |
|---|---|---|
| `DATABASE_URL` | banco local | PostgreSQL |
| `AMBIENTE` | `simulacao` | `simulacao`, `homologacao` ou `producao`. Cada banco fica preso ao primeiro ambiente usado |
| `CHAVE_COFRE` | | Obrigatória fora da simulação. Cifra os certificados. Gere com `python -m conector gerar-chave` |
| `CA_FISCO` | | Arquivo PEM com as autoridades da ICP-Brasil, para reconhecer os servidores dos órgãos |
| `WORKER_EMBUTIDO` | `true` | `false` se rodar `python -m conector worker` à parte |
| `PERMITIR_WEBHOOK_LOCAL` | `false` | Aceita http e rede interna. Só para desenvolvimento |
| `URL_PUBLICA` | `/` | Endereço mostrado no Swagger |
| `REGRAS_RTC_ARQUIVO` | tabela embarcada | Caminho de um JSON com vigências e alíquotas aprovadas. Arquivo inválido impede a inicialização. Reinicie após atualizar. |

## Onde está cada coisa

| Caminho | Conteúdo |
|---|---|
| `BUILDER.md` | Passo a passo para publicar |
| `docs/GUIA-INTEGRACAO.md` | Guia para quem vai integrar |
| `docs/CURLS.md` | Todas as chamadas em curl, prontas para copiar |
| `docs/openapi.json`, `docs/referencia.html` | Contrato e referência navegável, sem precisar da API no ar |
| `exemplos/` | JSON de envio, cliente de exemplo e, em `retornos/`, XML e PDF gerados na simulação |
| `docs/DECISOES.md` | Decisões, limites e o que falta para emitir de verdade |
| `src/conector/modelos.py` | Contrato público |
| `src/conector/fiscal/` | Validação, cálculo, XML, assinatura e PDF |
| `src/conector/autorizador.py` | Contrato com o fisco e simulador |
| `src/conector/sefaz.py` | Conexão real com os órgãos |
| `src/conector/fiscal/enderecos.py` | Endereço de cada serviço por estado e ambiente |
