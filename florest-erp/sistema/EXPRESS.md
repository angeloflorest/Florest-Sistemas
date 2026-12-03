# Express

Módulo independente, integrado à sessão e à retaguarda do Florest ERP. Ativação por empresa no Portal Admin, sem contratar Bar ou Gastronomia. A migração não habilita Express automaticamente em clientes existentes.

## Uso

1. Portal Admin → editar empresa → ativar **EXPRESS**.
2. No ERP, atribuir as permissões Express aos funcionários. Proprietários usam a regra de acesso existente.
3. Abrir **Express → Caixa**, informar o fundo inicial e abrir o caixa.
4. Vincular/configurar produtos, sabores, composição padrão e acréscimos. Preço-base, nome, unidade e tributação permanecem no cadastro geral.
5. Atender em Mesas, Pedidos ou PDV. O estoque é conferido e baixado na finalização financeira desta primeira versão, sem reserva antecipada em atendimentos ainda não pagos.

Atalhos: **F2** nova venda; **F4** busca de produto; **F8** recebimento; **ESC** fecha a janela atual. O módulo é online.

## Caixa e senhas

- Caixa `EXPRESS` próprio, compartilhado por Mesas, Pedidos e PDV da mesma empresa.
- Dinheiro, Pix, crédito, débito, pagamentos divididos, suprimentos, sangrias, fechamento contado, histórico e justificativa de diferença.
- Nota a prazo exige cliente e vencimento. Usa `contas_receber`; seu recebimento posterior pelo Financeiro usa o Caixa Express aberto.
- Contas a pagar podem usar a origem `EXPRESS`; despesas pagas entram na conferência do caixa.
- Senhas de **1 a 999**, apenas no PDV. Preferência por senhas ainda não usadas naquele caixa; após usar toda a faixa, reutiliza somente as liberadas.
- Ordem interna sequencial por caixa. A numeração comercial do ERP permanece separada e não é reiniciada.
- Confirmar entrega remove o card da fila, preserva a venda e libera a senha.
- O caixa não fecha com atendimentos abertos ou entregas pendentes. A proteção existe também no banco, inclusive pela operação genérica de fechamento.
- Operações repetidas usam uma chave persistida no navegador e no banco. Em conexão incerta, **Conferir operação** retoma a mesma solicitação.

## Estoque, fiscal e impressão

Combos e pratos baixam os componentes efetivamente selecionados, incluindo consumo por porção e acréscimos. O título do combo não baixa também seu próprio estoque. Retirar um componente não reduz o preço-base. Dados comerciais e escolhas são preservados no atendimento; adicionar outro item não reprecifica linhas antigas inalteradas.

Cancelamento exige permissão e motivo. Devolução física ao estoque é uma confirmação separada; alimento preparado não retorna automaticamente. Cancelamento de venda é permitido com o caixa original ainda aberto e sem documento fiscal autorizado nem título com recebimento não estornado.

A venda usa `vendas`, `itens_venda` e os pagamentos existentes. Acréscimos cobrados são representados em itens comerciais próprios, preservando preço e tributação dos produtos. A janela fiscal existente é apresentada após finalizar; ESC não desfaz a venda. Emissão real depende da configuração fiscal da empresa e das permissões fiscais existentes do operador. O motor fiscal/Dados Jah não foi substituído.

Comprovante não fiscal com senha destacada, itens escolhidos e acréscimos: impressão pelo navegador, reimpressão no histórico ou envio à impressora **Caixa** já cadastrada no Print Agent. Falha de impressão não desfaz venda ou senha. Não há configuração de vias.

## Estrutura e isolamento

Frontend carregado sob demanda: `express.js`, `express-core.js`, `express.css`. RPC pública autenticada `express_rpc`; tabelas e auxiliares exclusivamente em `private`, sem concessão de acesso direto para navegador. RLS habilitada, validação explícita de empresa ativa/módulo/permissões, índices de filas e restrição única de senha ativa. Nenhuma chave de servidor no frontend.

O SQL acrescenta ramos Express em integrações compartilhadas mediante verificação do hash da definição anterior. Os ramos dos demais módulos são preservados. A migração usa transação e tempo limite curto para aquisição de locks.

Filas e catálogos paginados em 24 itens, detalhes sob demanda e atualização visível em intervalos de 10 segundos, suspensa durante edição. Não há integração externa, painel TV, painel de cozinha ou roteamento por setor nesta versão.

## Validação

`tests/express/` contém testes de regras de personalização/comprovante, integração PostgreSQL, isolamento/permissões, concorrência, regressão dos caixas existentes e interface Chromium com PostgreSQL local. As fixtures são sintéticas e **não devem ser aplicadas em produção**.

Não foram executadas emissão fiscal real, transações bancárias reais ou impressão em equipamento físico nesta entrega. O teste de navegador usa os componentes Express reais e banco local; as chamadas de emissão e configuração de taxas são substituídas por callbacks de teste para não atingir serviços externos.
