# Express — atendimento por pesquisa e senha

A aba Atendimentos abre na fila operacional. Novo atendimento abre a venda com pesquisa por nome/código; a vitrine fica desligada e pode ser habilitada por operador e empresa. Adicionar permite continuar lançando; Adicionar e receber abre os pagamentos, incluindo dividido e nota a prazo.

A abertura gera e reserva uma senha entre 1 e 999 para balcão e pedidos. A senha é preservada no recebimento, e sua reserva continua até entrega ou cancelamento. Mesas mantêm a identificação pela mesa. O recebimento mostra a senha e agenda automaticamente duas vias no destino Caixa do Print Agent. Cada via tem um trabalho próprio e a mesma senha; recuperar a confirmação usa a mesma chave de impressão. A reimpressão explícita gera novo lote.

A opção fiscal encaminha a venda ao fluxo NFC-e já existente, respeitando a configuração e autorização fiscal. O comprovante de atendimento permanece identificado como não fiscal. A existência de impressora térmica não substitui a autorização fiscal.

Entregue remove o card da fila e libera a senha. O atendimento permanece no Histórico somente para consulta, com comprovante e acesso ao Fiscal; não recebe novos lançamentos nem cancelamento pelo Express depois de entregue. A regra também é aplicada no servidor.

Validação: interface real com PostgreSQL local, pesquisas, personalização do prato, pagamento Pix, integração com a pergunta fiscal simulada, senha na confirmação e no card, entrega, histórico, duas vias, caixa e larguras 1280/768/390. SQL local confirma senha na retirada, dois trabalhos separados, recuperação sem duplicação e bloqueios após entrega. Suíte de integração preserva estoque, misto, nota a prazo, permissões, fechamento e isolamento por empresa. Nenhuma emissão fiscal ou impressão física real foi executada nos testes.

Atualização do recebimento: sem consultas periódicas (o teste deixa a tela parada por mais de 10 segundos e verifica ausência de novas chamadas). Cards com senha e produtos sem repetição, tela de recebimento com total e cliente opcional recolhido. A pergunta fiscal Sim/Não aparece somente depois do pagamento registrado. Novas notas a prazo recebem vencimento no primeiro dia do mês subsequente, calculado no servidor em America/Sao_Paulo; a data não é solicitada ao operador. Vencimentos já registrados não foram modificados.

Recebimento com controles do Bar: saldo consumido, recebido e a receber; valor livre e botões Dinheiro/Pix/Débito/Crédito; nota a prazo do saldo; desconto, acréscimo e serviço em reais; recebimentos individuais e estorno permitido a quem possui express_cancelar. Não há seletor Pagamento dividido. Cada clique registra um recebimento durável e idempotente; somente a quitação ou o lançamento do saldo a prazo consolida a venda e baixa estoque. Os parciais entram imediatamente no resumo do caixa e deixam de ser somados como pendentes quando os mesmos valores são consolidados em vendas_pagamentos, evitando duplicação.

As senhas abertas entram no índice de reserva e no limite de 999. A migração mantém senhas existentes e atribui senhas aos rascunhos de balcão/pedido ainda abertos. Novas senhas preferem números ainda não usados no caixa. A abertura é serializada por empresa e há índice único para impedir duplicidade.

O contexto fiscal exclusivo do serviço confere pagamento e saldo a prazo, desconto e demais ajustes do Express. O emissor mantém autenticação JWT, validação e rateio em centavos; outros tipos de venda preservam seus fluxos. As duas vias discriminam ajustes e a nota a prazo somente do restante. Testes locais cobrem abertura, reserva, parcial/estorno, notas do saldo, fechamento, estoque, idempotência, permissões e isolamento. Nenhuma impressão física nem emissão fiscal real foi disparada nos testes.
