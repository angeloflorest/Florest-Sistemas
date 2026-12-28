# Decisões e limites

Situação em 25/12/2026.

## Decisões

| Decisão | Motivo |
|---|---|
| O integrador informa a classificação fiscal e o conector calcula | Serve a qualquer empresa. Alíquota nunca é deduzida pela descrição |
| Uma rota por documento, consulta única para todos | O Swagger mostra só os campos daquele documento e o retorno é sempre igual |
| Emissão responde na hora quando possível, senão `202` | Atende o caixa e protege quando o fisco demora |
| O documento é gravado e assinado antes de ir à rede | Queda no meio não perde nem duplica nota. Após dúvida, o conector consulta antes de reenviar |
| `Idempotency-Key` e `referencia` únicas | A primeira protege a repetição, a segunda protege a venda se a chave mudar |
| Trava no banco contra retrocesso de status | Erro de programa não desfaz uma autorização |
| Isolamento por linha no PostgreSQL | Uma consulta mal escrita não mostra dados de outro integrador |
| `nfelib` (MIT) para esquemas, assinatura própria | Bibliotecas atuais recusam RSA-SHA1, que a NF-e exige. Os testes conferem com `signxml` |
| Regra de IBS e CBS com vigência fechada | Sem regra para a data, o conector bloqueia em vez de usar a anterior |
| Conexão direta com os órgãos | Sem custo por nota nem intermediário com acesso ao certificado |
| O protocolo só vale se chave, ambiente e conteúdo forem os enviados | Uma resposta trocada nunca vira autorização |
| Eventos na mesma fila da emissão | Cancelamento sem resposta não fica perdido nem é dado como feito |
| Um banco por ambiente e liberação de produção por empresa | Evita nota de teste em produção e o contrário |
| Certificado cifrado com AES-256, preso à empresa | Cópia do banco, sozinha, não expõe a chave privada |
| NFS-e no leiaute 1.02 | Desde 08/12/2026 a homologação nacional só aceita esse leiaute |
| "Cupom fiscal" é NFC-e | ECF e SAT foram desativados. O SAT paulista não pode ser emitido desde 01/01/2026 |

## O que foi e o que não foi provado

- **Provado:** formato das mensagens nos esquemas oficiais, autenticação por certificado, queda antes e depois do processamento, serviço paralisado, rejeição, duplicidade, protocolo trocado, cancelamento e inutilização sem resposta.
- **Não provado:** comportamento dos órgãos reais. Só a homologação mostra rejeições de regra fiscal, diferenças entre estados e a cadeia de certificados de cada servidor.
- **Endereços:** NF-e conferida entre duas fontes abertas, com a tabela de MG batendo com o catálogo recebido. Os demais têm uma fonte. Não foi possível abrir o portal oficial a partir do ambiente de desenvolvimento.
- **Esquemas da NFS-e 1.02:** vieram de um repositório público que diz reproduzir o pacote oficial de 08/12/2026. Confira com o do portal antes da produção.

## Limites desta versão

- **NFS-e de prefeitura com sistema próprio:** fora. Cada provedor tem protocolo próprio e precisa de um conector. São Paulo capital é um exemplo.
- **Outros documentos:** NF3e (energia), NFCom (telecomunicações), NFAg (água), BP-e (passagem) e CT-e OS são setoriais e ficaram fora.
- **Regras embarcadas até 28/02/2027.** Vigências posteriores exigem regra aprovada, por `REGRAS_RTC_ARQUIVO` ou atualização da tabela. Não há extensão automática.
- **NF-e e NFC-e sem:** DIFAL, frete, seguro, IPI, cálculo de nova substituição tributária, devolução, redução de IBS e CBS, Imposto Seletivo, exportação, combustíveis e medicamentos. FCP próprio está disponível nos CST 00/20.
- **ICMS-ST retido (CST 60 e CSOSN 500):** o contrato aceita valores da retenção anterior e FCP retido quando informados pelo ERP. Não inventa valores quando ausentes.
- **NFS-e sem:** retenções federais, obra, evento e exportação. Os campos novos do Simples Nacional (release 4 da NT 009) ainda não estão no esquema disponível.
- **CT-e:** só rodoviário normal, com remetente ou destinatário pagando. Sem subcontratação, redespacho, complemento e substituição.
- **MDF-e:** só rodoviário. Sem vale-pedágio e sem dados de pagamento do frete, que podem ser exigidos no transporte por terceiros. O leiaute atual não aceita emitente com CNPJ alfanumérico.
- **PDF do MDF-e cancelado:** sai sem a marca de cancelado, que a biblioteca de impressão não oferece.
- **Consulta recusada por prazo (cStat 526):** o documento fica em `PROCESSANDO` com o motivo em `pendencia` e precisa de análise.
- **Contingência:** não há troca automática para SVC nem emissão offline da NFC-e. Com o órgão parado, o documento espera e é enviado quando ele volta.
- **Certificado A3** (cartão ou token) não funciona em servidor. Só A1.
- **Limites da NFC-e:** R$ 10 mil para identificação e R$ 200 mil para troca por NF-e, os mesmos para todos os estados. Confirmar estado a estado.
- **CNPJ alfanumérico em eventos da NF-e:** os esquemas disponíveis só aceitam números, então o conector assina sem conferir o leiaute.
- **Leiaute da NF-e:** a `nfelib` 3.4.0 não tem três campos da NT 2025.002 v1.60 (`cCIBObra`, `nDPI`, `indTransicao408`), que não são usados aqui.
- **Nomes trocados:** fora de produção a norma manda substituir o nome do destinatário e, na NFC-e, a descrição do primeiro item pelo aviso de que não há valor fiscal.

## Pontos para o contador confirmar

1. Base de IBS e CBS: valor menos desconto, ICMS ou ISS, PIS e COFINS. No CT-e, PIS e COFINS vêm somados no campo `pis_cofins`.
2. PIS e COFINS calculados sobre o valor líquido, sem excluir o ICMS da base.
3. Dispensa de IBS e CBS para Simples Nacional e MEI até 28/02/2027.
4. Arredondamento por item, com meio centavo para cima.

## Para emitir com valor fiscal

1. Uma empresa credenciada em homologação e seu certificado A1.
2. Rodar os cinco documentos em homologação e corrigir o que os órgãos rejeitarem.
3. Aprovação do contador nos pontos acima.
4. Limite de requisições, métricas, cópia de segurança, retenção dos XML e contrato de tratamento de dados.
5. Liberação de cada empresa pelo responsável, como descrito no `BUILDER.md`.

## Licenças das dependências

`brazilfiscalreport`, `fpdf2` e `psycopg` são LGPL-3.0: podem ser usadas em produto fechado como bibliotecas separadas, mantendo os avisos e a possibilidade de troca. Confirme com o jurídico antes de distribuir o software a terceiros.
