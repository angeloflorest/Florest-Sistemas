# Testes Express — somente PostgreSQL local

Pré-requisitos: Docker com `postgres:16-alpine`, Python 3, Node 24 e Playwright Python com Chromium em `/usr/bin/chromium` para o teste de interface.

O bootstrap reconstrói tabelas/rotinas da referência já versionada, sem ler registros do servidor. Não substitui um backup completo nem reproduz os serviços externos do Supabase. O contexto `auth.uid()` é simulado apenas neste banco isolado. Os testes de integração usam transações com rollback; interface e concorrência mantêm vendas fictícias no banco local.

```sh
docker run --detach --name florest-express-test --env POSTGRES_PASSWORD=express-local-only postgres:16-alpine
docker exec florest-express-test createdb -U postgres express_test
python tests/express/bootstrap.py | docker exec -i florest-express-test psql -U postgres -d express_test -v ON_ERROR_STOP=1
```

Aplicar **somente no banco local** o arquivo `supabase/migrations/*_express_modulo.sql`, depois `fixtures.sql`. Abrir o caixa inicial como usuário fictício `a0000000-0000-4000-8000-000000000001`, com fundo 100, pela RPC `express_rpc('caixa_abrir','{"valor":100}',gen_random_uuid())`.

Executar, nesta ordem, sem paralelizar suítes que usam as mesmas fixtures:

```sh
node --test tests/express/core.test.mjs
docker exec -i florest-express-test psql -U postgres -d express_test -v ON_ERROR_STOP=1 < tests/express/integration.sql
docker exec -i florest-express-test psql -U postgres -d express_test -v ON_ERROR_STOP=1 < tests/express/regressions.sql
EXPRESS_TEST_DATABASE=express_test python tests/express/browser.py
EXPRESS_TEST_DATABASE=express_test python tests/express/concurrency.py
```

Asserções principais: combo de quantidade exata; prato sem componente removido no consumo/comprovante; acréscimos; pagamentos divididos; nota a prazo e recebimento no caixa de origem; concorrência de senhas; repetição idempotente; esgotamento 999; entrega e liberação; proibição de fechamento pendente; reinício por caixa; separação entre empresas; permissões; quatro tipos de caixa legados; despesas Express e reimpressão.
