# Estrutura e rotinas instaladas — 30/11/2026

Referência obtida exclusivamente por leitura dos catálogos do PostgreSQL do backend do Florest ERP. Nenhuma tabela da aplicação foi exportada com seus registros.

- `public-functions.sql`: 287 rotinas do esquema público.
- `private-functions.sql`: 274 rotinas do esquema privado.
- `estrutura.json`: 159 tabelas, definições de colunas, constraints, índices, 4 views, 74 gatilhos, 189 políticas RLS, enums e extensões.
- `permissoes-e-tipos.json`: proprietários e permissões das rotinas, opções de execução e definições das 13 sequências, sem seus valores correntes.
- `migracoes-instaladas.json`: inventário das 87 migrações registradas e correspondência com os arquivos locais. Algumas migrações têm timestamps locais anteriores ao timestamp efetivo de aplicação; isso está documentado sem renomear histórico nem repetir execução.
- `historico-recuperado/`: 14 fontes históricos do servidor que não estavam localizados nas migrações versionadas.

O reparo pontual de dados `bar_reabertura_venda_1104_nova_ponte` foi identificado no inventário, mas seus comandos sobre dados de cliente não foram exportados. Arquivos de conteúdo equivalente já existentes no repositório são apontados pelo inventário.

Esses arquivos não são um instalador autônomo nem um dump restaurável. A reconstrução em outro projeto exige ordenar dependências, criar tipos/extensões/objetos e revisar permissões e configurações. Não executar os SQLs diretamente sobre produção e não mover o histórico recuperado para a fila de novas migrações. Rotinas SQL são código; credenciais consultadas por elas em tempo de execução não estão nos arquivos.
