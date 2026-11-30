# Conferência dos fontes do ERP — 30/11/2026

Base da consolidação: `origin/main` em `33c7716`, preservando as atualizações de Fiscal, cardápios e demais módulos já presentes. Os arquivos da interface publicados não foram substituídos por cópias de trabalho antigas.

## Fontes recuperados

Foram recuperadas as 27 Edge Functions ativas do projeto Supabase do ERP, com seus 62 arquivos e módulos auxiliares. `supabase/functions/manifesto-publicado.json` registra versão e SHA-256 de cada arquivo. A configuração `supabase/config.toml` registra a política JWT observada e o caminho de entrada. A função `fiscal-nfe55` conserva a estrutura de pastas recebida do servidor para preservar seus imports relativos, inclusive sua cópia do modelo fiscal.

As pastas históricas `florest-erp/funcoes-supabase/`, `florest-erp/backend-referencia/2026-10-23/` e `petgestor/funcoes-supabase/` continuam preservadas. Para o backend do ERP instalado nesta data, a referência atual é `supabase/functions/` e `supabase/schema-reference/2026-11-30/`.

O PDV Windows 0.3.1 foi recuperado do commit local `fb91dbb` da branch `fix/pdv-sync-catalogo`. Apenas a pasta `florest-pdv-windows/` e seu workflow existente foram incorporados; as versões antigas da interface web presentes naquela branch não foram trazidas. Fontes e configuração do build foram incluídos, sem `node_modules`, banco SQLite, instaladores ou dados do terminal.

Foram registradas 561 rotinas SQL e a estrutura instalada dos esquemas `public` e `private`, incluindo permissões, RLS, gatilhos e dependências estruturais. Esse material complementa as migrações e a estrutura inicial já versionadas. A referência não contém registros dos estabelecimentos nem valores correntes de sequências ou segredos do Vault.

## O que permanece fora

Fotos, artes produzidas nesta conversa, vídeos, arquivos dos clientes, conteúdo dos cardápios cadastrados, vendas, credenciais, certificados, bancos locais, caches e builds. Fotos e demais recursos visuais já rastreados anteriormente na `main` não foram apagados, pois isso quebraria referências do sistema publicado. Nenhuma foto nova foi incorporada.

## Validações

- Inventário dos 27 serviços, SHA-256 e imports relativos dos 62 arquivos.
- Sintaxe JavaScript/TypeScript dos serviços, sem executar chamadas externas.
- Integridade da referência SQL: 561 rotinas, 159 tabelas, 74 gatilhos e 189 políticas.
- PDV Windows: `npm run check` e 38 testes aprovados em ambiente local. O build e a instalação física no Windows não foram repetidos nesta consolidação.
- Conferência dos fontes web publicados e preservação do `index.html` da `main` mais recente.
- Revisão dos arquivos novos para impedir inclusão de credenciais, fotos embutidas e registros de clientes.

Nenhuma migração foi aplicada nem função foi republicada no Supabase durante esta tarefa. Esta é uma consolidação de fontes no GitHub; não altera a situação de homologação do iFood/99Food nem ativa estabelecimentos.
