# Entrega do módulo Express — 02/12/2026

Estado em 03/12/2026: migração aplicada no Supabase de produção após autorização expressa do usuário. Versão registrada: `20261203170528`. Express habilitado somente na empresa de teste vinculada a `bar@gmail.com`. Frontend ERP e Portal Admin publicados e conferidos nos domínios oficiais. Consultas iniciais na empresa de teste confirmaram 20 mesas, 15 produtos na primeira página, 999 senhas disponíveis, nenhum atendimento pendente e caixa ainda fechado. Não foram criadas vendas ou abertos caixas durante a conferência produtiva.

Base: `origin/main` em `8f07d99506fc5e5ce236681bd138b498edd9a49a`.

## Conteúdo

- Express independente no ERP e controle comercial por empresa no Portal Admin.
- Mesas, pedidos manuais de delivery/retirada, PDV por categoria, combos por quantidade, pratos com composição padrão e acréscimos.
- Caixa Express com pagamentos divididos, nota a prazo por cliente, sangrias, suprimentos, fechamento contado, histórico, contas a pagar e relatórios.
- Senhas aleatórias 1–999 com preferência por inéditas no caixa, exclusividade entre pendências e reinício da ordem operacional por caixa.
- Entrega separada de pagamento, retirada do card da fila e fechamento bloqueado com pendências.
- Estoque transacional na finalização, componentes efetivamente escolhidos, histórico preservado, cancelamento com devolução física opcional.
- Janela fiscal existente e comprovante não fiscal com senha; navegador e fila do Print Agent existente.

Orientações de uso, permissões e limites da primeira versão: `florest-erp/sistema/EXPRESS.md`.

## Validação concluída

- Três testes Node de regras e comprovante.
- PostgreSQL 16 local: combos, quantidades, acréscimos, retirada de componente, estoque, pagamentos divididos, nota a prazo e seu recebimento no caixa Express, idempotência, esgotamento 999, liberação/entrega, fechamento, reinício, permissões e isolamento entre empresas.
- Regressão local: abertura/fechamento dos caixas PDV, Bar, Gastronomia e Rotisseria; venda no PDV original; contas a pagar Express.
- Chromium com PostgreSQL local: personalização, Pix, senha, entrega, caixa, histórico, reimpressão, mesas e larguras 1280/768/390.
- Concorrência local: 24 vendas paralelas sem senha repetida e oito repetições simultâneas de uma finalização retornando uma venda única.
- Sintaxe dos módulos JS e scripts de ERP/Admin; diff preservando as terminações de linha do HTML existente.

Não foram feitas cobranças bancárias, emissão fiscal real ou impressão física. Fixtures sintéticas usadas exclusivamente no PostgreSQL local, sem copiar dados dos estabelecimentos.

## Procedimento de publicação

1. Reconferir `main`, as definições compartilhadas guardadas por hash e os testes afetados.
2. Aplicar `supabase/migrations/*_express_modulo.sql` no projeto ERP `etulhyboogqhyyevpnlo`.
3. Conferir funções, RLS, privilégios e verificadores de segurança; reconciliar a versão do arquivo com a versão registrada no histórico do Supabase.
4. Publicar o frontend ERP e Portal Admin, preservando atualizações posteriores da main.
5. Verificar os arquivos efetivamente servidos pelos domínios existentes.
6. Liberar Express somente nas empresas selecionadas pelo responsável no Portal Admin.

A migração cria estruturas próprias e acrescenta ramos Express em rotinas compartilhadas. Tem transação, guarda de hash e timeout curto de locks. Não deve ser executada como simples SQL solto sem registrar o histórico de migração. Não habilita o módulo automaticamente em nenhuma empresa.

## Conferência da publicação em 03/12/2026

Código integrado à main no commit `4f462f266d78cce9596a04e58b60fae651534cc8` (PR #5). Os arquivos `index.html`, `express.js`, `express-core.js` e `express.css` servidos em `erp.florestsistemas.com.br` e o HTML de `admin.florestsistemas.com.br` foram comparados byte a byte com a versão enviada. Apenas a empresa de teste autorizada tem o módulo Express ativo. As seis tabelas privadas têm RLS e não concedem SELECT direto a authenticated; a RPC pública não permite execução por anon.
