# Conector NFC-e em TypeScript — homologação

Implementação do cupom da venda (modelo 65), executada em Supabase Edge Functions. Não requer o processo Python, uma VPS ou hospedagem adicional. NF-e 55, NFS-e, CT-e e MDF-e não fazem parte desta conversão e permanecem nos seus fluxos existentes.

## Situação desta entrega

- Implantado exclusivamente em **florest-erp-testes**, projeto `rvgglfsotqpkehekoksn`, no plano Free que já existia.
- Nenhuma assinatura, projeto ou recurso pago contratado. Os limites do plano continuam aplicáveis; isto não representa garantia de capacidade ilimitada ou disponibilidade contínua.
- Produção não foi alterada. O backend recusa emissão nativa fora de homologação, inclusive se o cliente tentar mudar o corpo da requisição.
- As empresas existentes continuam com `nfce_motor = dadosjah`. A seleção do conector é explícita e individual por empresa.
- **Ainda falta a autorização e o cancelamento reais na SEFAZ de homologação com um A1 da empresa.** Nenhum A1 real foi fornecido ou obtido pelo assistente. Teste sintético não equivale a autorização fiscal.

## Operação

Abra `homologacao-supabase.html` no navegador e entre com a empresa e o usuário do **ERP de testes**. O painel usa somente a URL do projeto de testes, não aceita URL arbitrária e não mantém senha ou sessão no armazenamento do navegador.

1. Confira que o cadastro fiscal da empresa está completo e em homologação.
2. Envie o A1 pelo painel. O arquivo e a senha seguem diretamente por HTTPS ao Supabase. A senha serve apenas para abrir o PFX; a chave PKCS8 e a cadeia do certificado ficam cifradas no Vault. O CNPJ e a validade são conferidos. O A1 da Dados Jah permanece independente.
3. Cadastre o responsável técnico com dados reais e selecione o conector somente nessa empresa.
4. Escolha uma venda de teste já concluída, prepare o documento e use **Validar sem transmitir**.
5. Emita em homologação. Confira chave, número, série, protocolo, XML autorizado e DANFE PDF de 80 mm com QR Code.
6. Consulte o documento e teste o cancelamento, conferindo o protocolo do evento. A emissão em produção só poderá ser discutida depois dessa validação real.

O responsável técnico pode ser definido por empresa ou pelos secrets `RESPTEC_*` que já existirem. O conector não inventa CNPJ, NCM, CFOP, CST, CSOSN, classificação ou alíquota para suprir cadastro incompleto.

## Recuperação e Dados Jah

O número é reservado pelo mesmo RPC do ERP, compartilhando o controle de numeração. Chave, XML assinado, identidade e marcador de envio são persistidos antes de transmitir. Uma tentativa iniciada nunca é retransmitida por cliques repetidos.

Timeout, resposta incompleta, duplicidade, denegação e código não catalogado mantêm a venda bloqueada. A consulta é pela chave original. O retorno 217 também não libera automaticamente uma nova nota ou a Dados Jah. Uma rotina a cada cinco minutos consulta até duas pendências; **ela nunca emite ou retransmite XML**. O cStat 656 impõe espera de uma hora.

O token exclusivo desse worker fica no Vault e só permite buscar o lote de consultas. A função do worker valida esse token; não usa chave pública como autorização. Sem pendência, o agendamento não chama uma Edge Function. Não há `service_role` no painel.

O retorno manual à Dados Jah permanece disponível. O banco impede a troca enquanto houver tentativa incerta ou cancelamento pendente. Uma NFC-e já iniciada mantém o provedor original para consulta e cancelamento, mesmo após a seleção de outro emissor para vendas futuras.

Não há liberação automática de tentativa incerta: situações que a consulta não resolve precisam de conciliação fiscal antes de qualquer nova emissão.

## Código

- `supabase/functions/_shared/nfce-direta/`: contrato, cálculo com inteiros, XML, assinatura, A1, transporte mTLS, DANFE e persistência.
- `fiscal-conector-supabase`: ações autenticadas `diagnostico`, `certificado`, `responsavel_tecnico`, `definir_motor`, `vendas`, `preparar_venda`, `listar`, `validar`, `emitir`, `consultar`, `cancelar`, `xml`, `pdf`.
- `fiscal-conector-reconciliar`: consumidor restrito à consulta de pendências.
- Os endpoints existentes de emissão, consulta, cancelamento e upload encaminham ao motor nativo somente conforme a empresa/documento. O caminho Dados Jah foi preservado.
- Migrações `20261228235524` e `20261229001323`: cofre, tentativas duráveis, isolamento, travas, worker e agendamento. As RPCs que acessam XML ou material do certificado são exclusivas de `service_role`.

## Validação executada

- **105 testes Deno aprovados**, incluindo 29 cenários comparados ao cálculo Python, regimes, PIS/COFINS, FCP, ST retido, RTC, pagamentos mistos, Bar, Express a prazo, rejeições e cancelamento incompleto.
- **28 verificações SQL aprovadas** em PostgreSQL local descartável: concorrência, identidade, isolamento entre empresas, imutabilidade, timeout, bloqueio da Dados Jah, cancelamento e auditoria.
- **31 XMLs aprovados** nos XSD da nfelib e na verificação independente de assinatura com signxml: 29 notas, um XML processado e um cancelamento.
- PDF de 80 mm gerado a partir do XML processado, com QR Code. O PDF pode ser regenerado sem nova emissão.
- Prova publicada no runtime Free do Supabase: abertura do A1 sintético em 230 ms, XML/assinatura em 39 ms, PDF de 6.758 bytes, total de 352 ms. Certificado sintético público, resposta fiscal sintética, nenhum acesso ao banco ou à SEFAZ nessa prova.
- Acesso sem sessão real ao conector recusado com HTTP 401; token inválido do worker recusado com HTTP 401. `anon` e `authenticated` não têm SELECT no cofre nem EXECUTE nas RPCs internas.

Os avisos do advisor relativos às três tabelas privadas com RLS sem política são intencionais: acesso direto negado por padrão, feito somente pelo backend. A função pública `nfce_direta_autorizar` verifica sessão e as permissões mantidas no perfil do banco; sua permissão de execução para `authenticated` é intencional. Não concede acesso a certificado, XML ou a outra empresa.

## Reproduzir os testes

Na raiz do repositório, com dependências Python do conector e Deno 2 instalados:

```powershell
python conector-fiscal/testes-typescript/preparar.py
deno test --no-config --allow-read --allow-write --allow-env supabase/functions/_shared/nfce-direta/tests/nfce_test.ts supabase/functions/_shared/nfce-direta/tests/danfe_test.ts supabase/functions/_shared/nfce-direta/tests/erp_test.ts
python conector-fiscal/testes-typescript/validar-xsd.py
```

`testar-sql.py` usa exclusivamente `127.0.0.1:55439/conector_teste_ts_codex`, cria fixtures locais e recria schemas desse banco descartável. Não aponte esse teste para um banco real. O Vault local é um simulador de interface; a criptografia real é a do Vault no Supabase.

O certificado em `tests/fixture.json` é autoassinado, sintético e público. Não é ICP-Brasil e não autoriza notas. Não substitua essa fixture por um A1 de cliente. O teste publicado `runtime_prova.ts` usa apenas essa fixture e nunca faz emissão fiscal.

## Limites que precisam continuar explícitos

A tabela RTC convertida mantém as vigências do conector revisado: até 28/02/2027. Sem regra vigente, o envio é bloqueado. Não foi inventada uma alíquota posterior.

Os endereços das 27 UFs foram transportados da tabela do conector, com os ajustes já existentes para MG. A autorização real precisa ser validada na UF da empresa de teste. O XML passa por validação de contrato e cálculo em runtime; os XSD completos são usados na suíte independente de regressão, não por um validador XSD nativo dentro do Deno.
