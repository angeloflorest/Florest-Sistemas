# Express — atendimento por pesquisa e senha

A aba Atendimentos abre na fila operacional. Novo atendimento abre a venda com pesquisa por nome/código; a vitrine fica desligada e pode ser habilitada por operador e empresa. Adicionar permite continuar lançando; Adicionar e receber abre os pagamentos, incluindo dividido e nota a prazo.

A finalização gera senha entre 1 e 999 para balcão e pedidos, preservando a regra de reserva até a entrega. Mesas mantêm a identificação pela mesa. O recebimento mostra a senha e agenda automaticamente duas vias no destino Caixa do Print Agent. Cada via tem um trabalho próprio e a mesma senha; recuperar a confirmação usa a mesma chave de impressão. A reimpressão explícita gera novo lote.

A opção fiscal encaminha a venda ao fluxo NFC-e já existente, respeitando a configuração e autorização fiscal. O comprovante de atendimento permanece identificado como não fiscal. A existência de impressora térmica não substitui a autorização fiscal.

Entregue remove o card da fila e libera a senha. O atendimento permanece no Histórico somente para consulta, com comprovante e acesso ao Fiscal; não recebe novos lançamentos nem cancelamento pelo Express depois de entregue. A regra também é aplicada no servidor.

Validação: interface real com PostgreSQL local, pesquisas, personalização do prato, pagamento Pix, integração com a pergunta fiscal simulada, senha na confirmação e no card, entrega, histórico, duas vias, caixa e larguras 1280/768/390. SQL local confirma senha na retirada, dois trabalhos separados, recuperação sem duplicação e bloqueios após entrega. Suíte de integração preserva estoque, misto, nota a prazo, permissões, fechamento e isolamento por empresa. Nenhuma emissão fiscal ou impressão física real foi executada nos testes.

Atualização do recebimento: sem consultas periódicas (o teste deixa a tela parada por mais de 10 segundos e verifica ausência de novas chamadas). Cards com senha e produtos sem repetição, tela de recebimento com total e cliente opcional recolhido. A pergunta fiscal Sim/Não aparece somente depois do pagamento registrado. Novas notas a prazo recebem vencimento no primeiro dia do mês subsequente, calculado no servidor em America/Sao_Paulo; a data não é solicitada ao operador. Vencimentos já registrados não foram modificados.
