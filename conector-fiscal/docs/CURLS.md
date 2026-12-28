# Chamadas prontas em curl

Todas as rotas da API, na ordem em que se usa. Rode na pasta do projeto, no mesmo terminal, com `curl` e [`jq`](https://jqlang.org). Os dados são fictícios.

No Postman ou Insomnia, importe `docs/openapi.json`.

## 1. Preparar

`CHAVE` é a chave de acesso criada com `python -m conector criar-integrador "Nome"`.

```bash
export URL=${URL:-http://localhost:8000}
export CHAVE=${CHAVE:-cf_teste_COLE_AQUI}

# Atalho: autenticação, JSON e uma Idempotency-Key nova a cada chamada
api() { curl -sS -H "Authorization: Bearer $CHAVE" -H "Content-Type: application/json" -H "Idempotency-Key: $(date +%s%N)-$RANDOM" "$@"; }
```

Sem o atalho, a chamada completa é assim:

```bash
curl -sS "$URL/v1/capacidades" -H "Authorization: Bearer $CHAVE" | jq '.documentos[].nome'
```

> O atalho gera uma chave nova a cada vez, o que é bom para testar. No seu sistema faça o contrário: **guarde a `Idempotency-Key` e repita a mesma** ao reenviar um pedido que ficou sem resposta.

## 2. Empresa

Cadastrar e guardar o `id`:

```bash
export EMPRESA=$(api -X POST "$URL/v1/empresas" -d @exemplos/empresa.json | jq -r .id)
echo "$EMPRESA"
```

Se vier `null`, o CNPJ do exemplo já foi cadastrado. Troque o `cnpj` em `exemplos/empresa.json` ou pegue o `id` na lista:

```bash
api "$URL/v1/empresas" | jq '.[] | {id, cnpj, razao_social, certificado}'
```

Atualizar o cadastro mantendo o mesmo CNPJ:

```bash
api -X PUT "$URL/v1/empresas/$EMPRESA" -d @exemplos/empresa.json | jq
```

Enviar o certificado A1. **Só em homologação e produção:** a simulação responde `409`. A senha é lida do teclado para não ficar no histórico.

```bash certificado
read -rsp "Senha do certificado: " SENHA; echo
base64 -w0 empresa.pfx | SENHA="$SENHA" jq -Rs '{arquivo: ., senha: env.SENHA}' \
  | api -X PUT "$URL/v1/empresas/$EMPRESA/certificado" -d @- | jq .certificado
unset SENHA
```

No macOS, use `base64 -i empresa.pfx | tr -d '\n'` no lugar de `base64 -w0 empresa.pfx`.

Testar a conexão com o órgão. `tipo` pode ser `NFE`, `NFCE`, `NFSE`, `CTE` ou `MDFE`:

```bash
api "$URL/v1/empresas/$EMPRESA/conexao?tipo=NFE" | jq
```

Definir o próximo número, se a empresa já emitia por outro sistema:

```bash
api -X PUT "$URL/v1/empresas/$EMPRESA/series" -d '{"tipo": "NFSE", "serie": 1, "proximo_numero": 1501}' | jq
```

## 3. Validar sem emitir

Troque `nfe` por `nfce`, `nfse`, `cte` ou `mdfe`. Nada é gravado e todos os erros voltam de uma vez.

```bash
for TIPO in nfe nfce nfse cte mdfe; do
  jq --arg e "$EMPRESA" '.empresa_id = $e' exemplos/$TIPO.json \
    | api -X POST "$URL/v1/$TIPO/validar" -d @- | jq -c "{tipo: \"$TIPO\", valido, erros}"
done
```

Um erro de propósito, para ver o formato:

```bash
jq --arg e "$EMPRESA" '.empresa_id = $e | .valor_total = "30.00"' exemplos/nfe.json \
  | api -X POST "$URL/v1/nfe" -d @- | jq
```

## 4. Emitir

A `referencia` identifica a venda no seu sistema e não pode se repetir. Aqui ela ganha um sufixo para o exemplo poder rodar várias vezes.

```bash
corpo() { jq --arg e "$EMPRESA" --arg r "$1-$(date +%s%N)" '.empresa_id = $e | .referencia = $r' "exemplos/$1.json"; }
```

NF-e:

```bash
export NFE=$(corpo nfe | api -X POST "$URL/v1/nfe" -d @- | tee /dev/stderr | jq -r .id)
```

NFC-e, o cupom fiscal eletrônico:

```bash
export NFCE=$(corpo nfce | api -X POST "$URL/v1/nfce" -d @- | tee /dev/stderr | jq -r .id)
```

NFS-e:

```bash
export NFSE=$(corpo nfse | api -X POST "$URL/v1/nfse" -d @- | tee /dev/stderr | jq -r .id)
```

CT-e:

```bash
export CTE=$(corpo cte | api -X POST "$URL/v1/cte" -d @- | tee /dev/stderr | jq -r .id)
```

MDF-e:

```bash
export MDFE=$(corpo mdfe | api -X POST "$URL/v1/mdfe" -d @- | tee /dev/stderr | jq -r .id)
```

## 5. Consultar e baixar

```bash
api "$URL/v1/documentos/$NFE" | jq '{status, numero, chave, protocolo, pendencia, retorno_fisco}'
api "$URL/v1/documentos/$NFE/historico" | jq
```

XML e PDF. O XML é o documento fiscal: guarde sem alterar.

```bash
api "$URL/v1/documentos/$NFE/xml" -o nota.xml
api "$URL/v1/documentos/$NFE/pdf" -o nota.pdf
```

Buscar pela sua referência, ou filtrar por tipo, status e empresa:

```bash
export REF=$(api "$URL/v1/documentos/$NFE" | jq -r .referencia)
api "$URL/v1/documentos?referencia=$REF" | jq '.itens[] | {id, status, chave}'
api "$URL/v1/documentos?tipo=NFCE&status=AUTORIZADO&empresa_id=$EMPRESA&limite=10" | jq '{quantos: (.itens | length), proximo_cursor}'
```

## 6. Corrigir, encerrar, cancelar e inutilizar

Recuperar o cupom pela referência da venda, quando o ERP não recebeu o ID remoto.
Esta chamada não emite nem libera nova emissão se não encontrar o documento:

```bash
export REFNFCE=$(api "$URL/v1/documentos/$NFCE" | jq -r .referencia)
jq -n --arg r "$REFNFCE" '{referencia: $r}' \
  | api -X POST "$URL/v1/empresas/$EMPRESA/nfce/recuperar" -d @- | jq
api -X POST "$URL/v1/documentos/$NFCE/conciliar" | jq '{status, revisao_necessaria, pendencia}'
```

`conciliar` consulta uma NFC-e pendente sem transmitir novamente. Uma NFC-e
concluída apenas tem seu estado devolvido. Se `revisao_necessaria=true`, a fila
não retransmite automaticamente e a venda continua bloqueada para nova nota.

Carta de correção da NF-e:

```bash
api -X POST "$URL/v1/documentos/$NFE/carta-correcao" -d '{"correcao": "O volume correto da mercadoria é 2 caixas de papelão"}' | jq
```

Carta de correção do CT-e, campo a campo:

```bash
api -X POST "$URL/v1/documentos/$CTE/carta-correcao" \
  -d '{"alteracoes": [{"grupo": "rem", "campo": "fone", "valor": "3432100000"}]}' | jq
```

Incluir condutor e encerrar o MDF-e:

```bash
api -X POST "$URL/v1/documentos/$MDFE/condutores" -d '{"nome": "Ana Exemplo", "cpf": "12345678909"}' | jq
api -X POST "$URL/v1/documentos/$MDFE/encerramento" -d '{"codigo_municipio": "3550308"}' | jq
```

Cancelar. Vale para todos os documentos:

```bash
api -X POST "$URL/v1/documentos/$NFCE/cancelamento" -d '{"justificativa": "Venda desfeita a pedido do cliente"}' | jq
api "$URL/v1/documentos/$NFCE/eventos" | jq
```

Inutilizar números que não serão usados:

```bash
export N=$(( $(api "$URL/v1/documentos/$NFE" | jq -r .numero) + 1 ))
jq -n --arg e "$EMPRESA" --argjson n "$N" \
  '{empresa_id: $e, tipo: "NFE", serie: 1, numero_inicial: $n, numero_final: ($n + 2), justificativa: "Numeração pulada por falha no sistema de origem"}' \
  | api -X POST "$URL/v1/inutilizacoes" -d @- | jq
```

## 7. Webhook

Troque pelo endereço HTTPS do seu sistema. Guarde o `segredo`: ele só aparece nesta resposta.

```bash
export RETORNO=${RETORNO:-https://seu-sistema.com.br/retorno-fiscal}
export WEBHOOK=$(jq -n --arg u "$RETORNO" '{url: $u}' | api -X POST "$URL/v1/webhooks" -d @- | tee /dev/stderr | jq -r .id)
api "$URL/v1/webhooks" | jq
```

Remover:

```bash
api -X DELETE "$URL/v1/webhooks/$WEBHOOK" -w 'HTTP %{http_code}\n'
```

## 8. Situações difíceis, só na simulação

O fisco autoriza, mas a resposta se perde. A chamada devolve `202` e, segundos depois, a consulta mostra `AUTORIZADO`:

```bash
export LENTA=$(corpo nfce | api -X POST "$URL/v1/nfce" -H "X-Simular: timeout" -d @- | jq -r .id)
api "$URL/v1/documentos/$LENTA" | jq '{status, pendencia}'
sleep 6
api "$URL/v1/documentos/$LENTA" | jq '{status, chave}'
```

O fisco recusa a nota:

```bash
corpo nfce | api -X POST "$URL/v1/nfce" -H "X-Simular: rejeitar" -d @- | jq '{status, retorno_fisco}'
```

Repetir o mesmo pedido não gera segunda nota. Os dois `id` são iguais:

```bash
export PEDIDO=$(corpo nfce) IDEM="pedido-$(date +%s%N)"
for VEZ in 1 2; do
  curl -sS -X POST "$URL/v1/nfce" -H "Authorization: Bearer $CHAVE" -H "Content-Type: application/json" \
    -H "Idempotency-Key: $IDEM" -d "$PEDIDO" | jq -c '{id, numero, status}'
done
```
