# NFC-e da venda no ERP — contrato para a versão corrigida

O conector transmite diretamente à SEFAZ e gera XML e PDF com as bibliotecas
locais. Não chama a API da Dados Jah e não exige assinatura dessa API. A
instalação, manutenção, certificado e regras fiscais continuam sendo requisitos
de operação do próprio conector.

## Fluxo da venda

1. Gravar a venda no ERP e criar seu registro fiscal.
2. Determinar motor e ambiente da empresa no servidor. Manter Dados Jah como
   padrão no ERP durante a transição. O navegador não escolhe segredo nem URL.
3. Confirmar cadastro, certificado, classificação dos produtos e total usando
   `/v1/nfce/validar`, quando necessário.
4. Persistir no ERP a referência estável, empresa do conector e Idempotency-Key
   antes do POST `/v1/nfce`. Se a gravação falhar, não enviar.
5. Interpretar o corpo, não somente HTTP: `AUTORIZADO` exige chave, protocolo,
   identidade e ambiente consistentes; `PROCESSANDO` nunca libera outra nota.
6. Baixar XML e PDF separadamente. Falha ao baixar não desfaz autorização e não
   autoriza reemissão. Reimprimir o mesmo documento.

## Sem resposta

- Recuperar pelo ID remoto, quando conhecido.
- Sem ID, `POST /v1/empresas/{empresa_id}/nfce/recuperar` com
  `{"referencia":"referencia-original-da-venda"}`. A resposta prioriza a tentativa
  viva e depois a rejeição mais recente. Empresa e integrador são conferidos.
- Um 404 não comprova que uma requisição anterior não será concluída. Não mudar
  de motor nem emitir outra NFC-e nessa situação.
- `POST /v1/documentos/{id}/conciliar` consulta a situação pendente; nunca
  transmite nem cria documento. Respeita o intervalo de espera, inclusive consumo
  indevido. GET normal devolve o estado salvo, que a fila atualiza.
- `revisao_necessaria=true`: transmissão automática suspensa. Corrigir/analisar a
  causa e consultar novamente. Não limpar o bloqueio direto no banco.
- Repetição de transporte usa o mesmo corpo e a mesma Idempotency-Key. Uma
  rejeição definitivamente confirmada pode originar nova tentativa com outra
  chave; preservar o histórico e não confundir com timeout.

## Cancelamento

POST `/v1/documentos/{id}/cancelamento` com justificativa. `PROCESSANDO` é
pendência, `REJEITADO` não cancela a nota e `REGISTRADO` confirma o evento. A fila
retoma cancelamentos sem resposta. O documento só muda para cancelado com a
confirmação. Guardar protocolo, histórico e XML original.

## Campos fiscais novos

- Cadastro: `responsavel_tecnico` com `cnpj`, `contato`, `email` e `telefone`.
  O grupo é opcional no contrato; verificar exigências da UF. Não foi adicionado
  suporte a CSRT nesta entrega.
- Item: `beneficio_fiscal` para cBenef e `tributos_aproximados` para vTotTrib.
  Informar tributos aproximados de todos os itens ou omitir em todos. O conector
  não inventa tabela IBPT nem estima alíquotas por descrição.
- ICMS: `aliquota_fcp` para operação própria em CST 00/20.
  No CST 20, informar também `base_fcp`: a redução de ICMS não é presumida para FCP.
- ICMS: `st_retido` em CST 60/CSOSN 500, com `base`, `aliquota`,
  `icms_substituto`, `icms_retido` e opcional `fcp` (`base`, `aliquota`, `valor`).
  São valores da retenção anterior; não é cálculo de nova substituição tributária.
- CRT 2 usa CST. O adaptador atual do ERP ainda precisa corrigir seu mapeamento
  de CRT 2 antes de habilitar empresas desse regime.
- Preço unitário aceita até dez casas; quantidade, quatro. O ERP deve preservar
  a precisão e conferir total, descontos/acréscimos, pagamentos e troco.

## Vigências fiscais

A tabela embarcada continua fechada até 28/02/2027. Não foram inventadas regras
posteriores. `REGRAS_RTC_ARQUIVO` permite atualizar sem alterar o código Python,
com regras aprovadas e fonte identificada. Ele substitui a tabela inteira; manter
as vigências históricas necessárias. Reiniciar o serviço após atualizar.

Formato: lista JSON com campos `inicio`, `fim`, `cbs`, `ibs_uf`, `ibs_mun` e
`fonte`. Datas ISO, alíquotas percentuais decimais de até duas casas e sem
vigências sobrepostas. Exemplo de estrutura, usando apenas uma regra já existente:

```json
[{"inicio":"2026-01-01","fim":"2026-12-31","cbs":"0.90","ibs_uf":"0.10","ibs_mun":"0.00","fonte":"LC 214/2025"}]
```

Arquivo inválido impede a inicialização. Data fora das regras continua bloqueada.
O cadastro da regra não substitui revisão fiscal e homologação de novos leiautes.

## Instalação e liberação

Aplicar a migration aditiva `004_nfce_conciliacao_segura.sql` pelo comando de
migração do conector. Usar instalações e bancos separados por ambiente. A
liberação de produção por empresa permanece obrigatória e não foi executada.

Antes de conectar ao ERP: adaptar seletor por empresa, marcadores da tentativa,
botão de consulta, confirmação das gravações e retorno à Dados Jah com controle
de série e pendências. Os arquivos do ERP e suas Edge Functions não foram
alterados neste pacote. NF-e 55 e contingência continuam nos caminhos atuais.

Pronto para produção exige, além dos testes locais, homologação da versão exata
por meio do ERP, impressão física e revisão dos cenários fiscais da empresa.
