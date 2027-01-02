# Revisão do Conector Florest no fluxo de venda

Escopo: cupom NFC-e da venda existente, consulta, cancelamento, impressão, contingência e registro da inutilização de números. Dados Jah preservada, com seleção por empresa. Não altera produtos, alíquotas, vendas nem certificados cadastrados. NF-e modelo 55 e NFS-e possuem fluxos próprios e não são declaradas homologadas por esta revisão da NFC-e.

## Correções

- Configurações apresenta somente Dados Jah e Conector Florest. Não modifica a seleção de empresas nem o provedor dos documentos históricos.
- Consulta, cancelamento e transmissão de contingência usam o ambiente do XML original, inclusive após mudar o cadastro da empresa. XML sem ambiente confirmado bloqueia a comunicação, sem escolher um ambiente por suposição.
- O certificado é conferido contra o CNPJ emitente original de cada documento. Datas de validade ilegíveis são recusadas.
- Transmissão de contingência grava o estado `enviando` antes do HTTP. Timeout ou interrupção mantém a tentativa pendente, bloqueando nova transmissão e troca para Dados Jah até conciliação. Consulta com retorno 217 não libera outra emissão.
- Consulta que recupera um cancelamento grava o comprovante confirmado e apresenta seu protocolo, mesmo após timeout no pedido inicial.
- Impressão salva o PDF somente se o estado fiscal não mudou durante sua geração.
- QR Code de contingência versão 3 utiliza 1 para CNPJ e 2 para CPF. Versão 2 utiliza o DigestValue hexadecimal do XML assinado, em vez da assinatura dos parâmetros.
- Inutilização registra a solicitação antes de chamar a SEFAZ, bloqueia faixas sobrepostas pendentes/confirmadas e números de documentos já reservados/utilizados. Confirma somente resposta com protocolo, ambiente, emitente e faixa correspondentes. Falta de confirmação permanece desconhecida; não há reenvio automático. A conciliação dessa situação exige conferir o protocolo na SEFAZ antes de liberar uma nova tentativa.

## Verificação

- 136 testes Deno: cálculos, XML, certificado, consulta, cancelamento, impressão, cadastro, integração com os dados da venda, QR Code e recuperação de falhas; transporte fiscal simulado.
- 21 testes PostgreSQL em banco descartável local: persistência anterior ao envio, timeout, concorrência, bloqueio de retransmissão e troca de emissor, recuperação de cancelamento, inutilização, isolamento por empresa e permissões das RPCs.
- 31 XMLs aprovados por validação independente de XSD e assinatura.
- Migração aplicada primeiro ao Supabase de testes; endpoints atualizados nesse ambiente antes da atualização do ERP.
- Acesso sem sessão bloqueado e RPC privilegiada de inutilização sem permissão para anon/authenticated. RLS da tabela preservada.

Os testes desta revisão não enviaram documentos à SEFAZ. Ainda é necessário realizar uma venda, autorizar a NFC-e e cancelar em homologação com o certificado da empresa de teste para validar o comportamento real após esta atualização. Testes automáticos não equivalem a autorização da SEFAZ nem comprovam operação em todas as UFs.

Referência do QR Code: [Manual oficial de padrões técnicos do DANFE-NFC-e e QR Code](https://www.nfe.fazenda.gov.br/portal/exibirArquivo.aspx?AspxAutoDetectCookieSupport=1&conteudo=Dw3K4SSf2zg%3D), seções 4.3 e 4.4.

## Reproduzir os testes

```powershell
deno test --no-config --allow-read --allow-write --allow-env supabase/functions/_shared/nfce-direta/tests
```

O teste SQL usa exclusivamente PostgreSQL local em `127.0.0.1:55439`, banco descartável `conector_revisao_codex`, e requer `psycopg`. Ele recria os esquemas desse banco sintético; não deve receber conexão de produção.

```powershell
python conector-fiscal/testes-typescript/testar-recuperacao-sql.py
```
