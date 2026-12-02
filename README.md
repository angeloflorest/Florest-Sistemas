# Florest Sistemas — código-fonte

Consolidação dos fontes disponíveis em 30/11/2026. O repositório reúne as aplicações, o código dos cardápios digitais, integrações, impressão e backend. Não é uma cópia dos registros dos estabelecimentos.

| Componente | Fonte |
| --- | --- |
| ERP web, Gastronomia, Bar e Rotisseria | `florest-erp/sistema/` |
| Express — Mesas, Pedidos, Venda Rápida e caixa próprio (02/12/2026) | `florest-erp/sistema/express*`, orientações em `florest-erp/sistema/EXPRESS.md` |
| Cardápios digitais | `florest-erp/sistema/gastronomia-*`, `rotisseria-cardapio*` e `bar-cardapio*` |
| iFood e 99Food | `supabase/functions/gastronomia-ifood/`, `gastronomia-99food/` e módulos web correspondentes |
| Backend publicado no Supabase | `supabase/functions/` |
| Rotinas SQL e estrutura instaladas em 30/11/2026 | `supabase/schema-reference/2026-11-30/` |
| Migrações e estrutura histórica | `supabase/migrations/` e `florest-erp/banco-de-dados/` |
| PDV Windows 0.3.1 | `florest-pdv-windows/` |
| Print Agent Windows | `florest-print-agent/` |
| Bar Windows | `florest-bar-windows/` |
| PDV móvel e Inventário | `florest-pdv-movel/` e `florest-inventario/` |
| Administração, aplicativo e PetGestor | `admin/`, `aplicativo/` e `petgestor/` |

## Conferência e uso

Consulte [a conferência dos fontes](docs/fontes-erp-2026-11-30.md). Para conferir os arquivos e dependências dos 27 serviços recuperados: `node scripts/verificar-fontes-publicados.mjs`. Esse comando também confere o inventário da estrutura SQL, sem conectar ao banco.

As credenciais não acompanham o código. `supabase/functions/.env.example` lista somente os nomes necessários. Segredos devem ser configurados no servidor. Nenhuma senha, token de autenticação, certificado ou valor do Vault foi exportado.

Esta consolidação não publica funções no Supabase, não aplica migrações e não modifica registros de clientes. Código implementado não significa homologação de uma plataforma ou validação física de uma impressora; essas etapas continuam com seus estados próprios.

Fotos, vídeos, artes, pedidos e conteúdo cadastrado dos cardápios não foram adicionados. Os recursos visuais que já estavam rastreados na `main` foram preservados para manter as referências da aplicação. O ícone técnico do PDV Windows acompanha seus fontes porque é usado pelo empacotador; não é foto ou conteúdo de estabelecimento.
