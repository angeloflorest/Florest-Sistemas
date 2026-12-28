# Guia de integração

Para quem vai ligar um ERP, PDV, site ou outro sistema ao Conector Fiscal. O contrato campo a campo está no Swagger, em `/docs`, e todas as chamadas prontas estão em `CURLS.md`.

> Existem três ambientes, cada um com endereço e chave próprios. **Simulação:** dados fictícios, sem órgão nenhum. **Homologação:** órgãos de verdade, sem valor fiscal. **Produção:** notas válidas. O campo `ambiente` diz de onde veio cada documento. Seu código não muda entre eles.

## O fluxo

1. Seu sistema conclui a venda ou o serviço.
2. Envia os dados ao conector, com uma `referencia` sua e uma `Idempotency-Key`.
3. O conector valida, calcula, numera, assina e pede a autorização.
4. Você recebe `id`, `status`, `chave`, `numero`, `protocolo` e os links do XML e do PDF.
5. Você grava esses dados na venda. Se a decisão demorar, ela chega por webhook.

## 1. Autenticação

Envie a chave recebida em todas as chamadas, sempre do servidor. Não a coloque em aplicativo, página ou programa instalado no cliente.

```
Authorization: Bearer cf_teste_...
```

## 2. Cadastrar a empresa

```bash
curl -X POST $URL/v1/empresas -H "Authorization: Bearer $CHAVE" \
  -H "Content-Type: application/json" -d @exemplos/empresa.json
```

Guarde o `id`: ele é o `empresa_id` das emissões. Cada CNPJ pertence a um único integrador.

Fora da simulação, envie também o certificado A1 da empresa e teste a conexão:

```bash
curl -X PUT $URL/v1/empresas/$ID/certificado -H "Authorization: Bearer $CHAVE" -H "Content-Type: application/json" \
  -d "{\"arquivo\": \"$(base64 -w0 empresa.pfx)\", \"senha\": \"...\"}"
curl "$URL/v1/empresas/$ID/conexao?tipo=NFE" -H "Authorization: Bearer $CHAVE"
```

O certificado fica cifrado e a senha é descartada. Acompanhe `certificado.validade` e reenvie quando renovar.

**A empresa já emite por outro sistema?** Use uma série nova ou informe o próximo número em `PUT /v1/empresas/{id}/series` antes da primeira emissão. Dois sistemas nunca podem usar a mesma série ao mesmo tempo.

## 3. Emitir

```bash
curl -X POST $URL/v1/nfce -H "Authorization: Bearer $CHAVE" \
  -H "Idempotency-Key: venda-815-t1" -H "Content-Type: application/json" -d @exemplos/nfce.json
```

Troque o `empresa_id` do exemplo pelo seu. Os endereços são `/v1/nfe`, `/v1/nfce`, `/v1/nfse`, `/v1/cte` e `/v1/mdfe`. Acrescente `/validar` para conferir os dados sem emitir.

**Valores:** texto com ponto decimal, como `"1234.56"`. **Datas:** ISO 8601 com fuso, como `2027-01-15T10:00:00-03:00`.

### Quem informa o quê

| Seu sistema informa | O conector faz |
|---|---|
| Itens, quantidades, preços e pagamentos | Confere as somas e recusa divergência |
| NCM, CFOP, CST ou CSOSN, e alíquotas de ICMS, PIS, COFINS e ISS | Calcula os valores dos impostos |
| Classificação de IBS e CBS | Aplica as alíquotas nacionais da data |
| | Número, chave de acesso, XML, assinatura e PDF |

O conector nunca escolhe a tributação do produto. Quem define a classificação é o contador da empresa.

## 4. Tratar a resposta

| Situação | O que fazer |
|---|---|
| `200` com `AUTORIZADO` | Grave o retorno e baixe o XML e o PDF |
| `200` com `REJEITADO` | Leia `retorno_fisco`, corrija e envie de novo com a mesma `referencia` e **outra** `Idempotency-Key` |
| `202` com `PROCESSANDO` | Aguarde o webhook ou consulte o `id` após 2, 5, 10 e 30 segundos. Não emita outra nota. O campo `pendencia` explica a espera |
| Sem resposta, `500`, `502`, `503` ou `504` | Repita o **mesmo corpo** com a **mesma** `Idempotency-Key` |
| `409` `REFERENCIA_JA_EMITIDA` | A venda já tem nota. Consulte o `documento_id` |
| `409` `CHAVE_REUTILIZADA` | A `Idempotency-Key` foi usada com outro conteúdo. Revise seu código |
| `422` | Corrija os campos de `erros`. Nenhum número foi gasto |

Exemplo de erro:

```json
{
  "codigo": "DADOS_INVALIDOS",
  "mensagem": "2 problema(s) encontrado(s). Nada foi emitido.",
  "erros": [
    {"campo": "itens[0].cfop", "codigo": "CFOP", "mensagem": "CFOP incompatível: venda interna começa com 5."},
    {"campo": "valor_total", "codigo": "TOTAL_DIVERGENTE", "mensagem": "Você informou 30.00, os itens somam 29.80."}
  ],
  "request_id": "0f6c..."
}
```

Programe pelo `codigo`, não pela `mensagem`: o texto pode mudar.

## 5. Vincular na sua venda

| Campo | Observação |
|---|---|
| `id` | Use em consultas, downloads e cancelamento |
| `status` e `versao` | Só atualize se a `versao` recebida for maior que a gravada |
| `chave`, `numero`, `serie`, `protocolo` | A chave tem 50 posições na NFS-e e 44 nos demais. Pode conter letras: guarde como texto |
| XML | É o documento fiscal. Guarde sem alterar nenhum byte |

Perdeu o `id`? Busque com `GET /v1/documentos?referencia=SUA_REFERENCIA`.

## 6. Receber avisos por webhook

Cadastre um endereço HTTPS em `POST /v1/webhooks` e guarde o `segredo`, que só aparece uma vez. Os avisos são `documento.autorizado`, `documento.rejeitado`, `documento.cancelado` e `documento.encerrado`.

Confira a assinatura **antes** de ler o corpo:

```python
import hashlib, hmac, time


def aviso_valido(cabecalho: str, corpo: bytes, segredo: str) -> bool:
    partes = dict(p.split("=", 1) for p in cabecalho.split(","))  # X-Conector-Assinatura
    esperado = hmac.new(segredo.encode(), partes["t"].encode() + b"." + corpo, hashlib.sha256).hexdigest()
    return hmac.compare_digest(esperado, partes["v1"]) and abs(time.time() - int(partes["t"])) < 300
```

- Responda `2xx` em até 10 segundos e processe depois.
- Outra resposta gera até oito novas tentativas, a primeira em 10 segundos e a última após 24 horas.
- O mesmo aviso pode chegar repetido ou fora de ordem. Descarte pelo `id` e pela `documento.versao`.

## 7. Cancelar, corrigir, inutilizar e encerrar

| Ação | Endereço | Regra |
|---|---|---|
| Cancelar | `POST /v1/documentos/{id}/cancelamento` | Todos. O prazo depende do documento, do estado e do município |
| Corrigir | `POST /v1/documentos/{id}/carta-correcao` | NF-e com `correcao`, CT-e com `alteracoes`. Não muda valores, impostos nem partes |
| Encerrar | `POST /v1/documentos/{id}/encerramento` | MDF-e, sempre ao fim da viagem |
| Incluir condutor | `POST /v1/documentos/{id}/condutores` | MDF-e |
| Inutilizar | `POST /v1/inutilizacoes` | NF-e e NFC-e. Para números que não serão usados, como os de notas rejeitadas |

Confira o `status` do evento devolvido: `REGISTRADO`, `REJEITADO` ou `PROCESSANDO`. Com `PROCESSANDO`, a nota **continua válida** até o órgão confirmar: consulte `GET /v1/documentos/{id}/eventos` ou aguarde o webhook.

## 8. Testar situações difíceis

No ambiente de simulação, envie `X-Simular` na emissão:

| Valor | O que acontece | O que seu sistema deve provar |
|---|---|---|
| `rejeitar` | O fisco recusa | Mostra o motivo e permite corrigir |
| `timeout` | O fisco autoriza, mas a resposta se perde | Aguarda e não emite outra nota |
| `indisponivel` | O fisco cai e volta | Trata o `202` e recebe a decisão depois |

## Lista antes de ir adiante

- [ ] Repetir o mesmo envio não gera segunda nota
- [ ] `202` não é tratado como erro nem como autorização
- [ ] `409` e `422` aparecem de forma clara para o usuário
- [ ] Webhook confere a assinatura e ignora versão antiga
- [ ] XML é guardado sem alteração
- [ ] Cancelamento rejeitado ou em processamento não cancela a venda
- [ ] Todo MDF-e é encerrado ao fim da viagem
