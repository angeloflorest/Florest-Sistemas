# Recebimento da Rotisseria — 04/12/2026

A comanda mantém o catálogo e exibe o recebimento diretamente ao lado, com o mesmo fluxo de conta da Gastronomia: resumo, ajustes, pagamento por valor ou produtos, histórico e estorno autorizado. Não há vinculação de computador nem confirmação adicional para receber.

- Parcial por valor: o saldo permanece aberto; a próxima forma recebe somente o restante.
- Parcial por produtos: seleção com valor individual e observação, discriminada no histórico. Recebimentos antigos sem discriminação permanecem identificados por valor.
- Dinheiro com troco, Pix, débito, crédito e nota a prazo com cliente/vencimento.
- Bandeiras e taxas vêm do cadastro existente, exibidas dentro do recebimento.
- Resumo com subtotal, desconto, acréscimo, serviço percentual, entrega quando aplicável, recebido e saldo.
- Serviço calculado sobre o subtotal dos produtos, como na Gastronomia; percentual não muda após receber, até regularizar os pagamentos.
- Estorno exige autorização individual do proprietário, motivo, caixa original aberto e regularidade fiscal. A vinculação do computador para fechar caixa e imprimir continua preservada.
- Nota a prazo já consolidada exige regularização pelo Financeiro; comanda já reutilizada ou caixa original fechado exige tratamento administrativo, sem reabrir a conta de outro cliente.
- Requisições pendentes guardam a chave na sessão do navegador; o reenvio conserva os mesmos dados. Requisições concorrentes conferem a versão da comanda.
- Estorno e repagamento mantêm a mesma venda e não repetem a baixa de estoque. O histórico original permanece no razão.

## Publicação

Migração `20261204212612_rotisseria_recebimento_completo.sql` aplicada. Função fiscal `fiscal-emitir-documento` versão 31 ativa com JWT obrigatório. A conferência fiscal da Rotisseria usa contexto exclusivo do servidor, valida quitação e rateia desconto/acréscimos por item. Os fluxos de outros tipos de venda foram preservados.

## Validação

- PostgreSQL 16 local: migração integral a partir das definições vigentes, seleção parcial, ajustes, autorização, estorno parcial/consolidado, reenvio, repagamento sem duplicar venda ou estoque, caixa e contexto fiscal.
- Teste anterior de parciais: duas formas, dois turnos, nota a prazo e cobrança no Financeiro.
- Chromium + PostgreSQL local: tela real com desconto/acréscimo/serviço, parcial por produto, observação, estorno autorizado, saldo atualizado e quitação; larguras 1366, 820 e 390.
- Testes unitários de Rotisseria e rateio fiscal; verificação TypeScript da função fiscal com Deno 2.6.1.
- Permissões no servidor: funções privadas inacessíveis a clientes; contexto fiscal exclusivo de `service_role`.

Os testes não movimentaram vendas reais e não emitiram documento na SEFAZ. A validação fiscal cobre cálculo, rateio, quitação e código da emissão; a primeira emissão real ainda depende da configuração fiscal e dos produtos da empresa.

Testes: `florest-erp/sistema/tests/rotisseria-recebimento-completo.sql` (termina em ROLLBACK) e `rotisseria-recebimento-browser.py` (banco local configurável por `ROTISSERIA_TEST_DATABASE` e `ROTISSERIA_TEST_CONTAINER`). Nunca executar as fixtures de teste no banco de produção.

## Correção de visibilidade na comanda

O painel anterior cortava o conteúdo em telas de notebook. O conteúdo agora rola independentemente do catálogo e o botão Receber permanece fora da rolagem, no rodapé. As cinco formas e o valor aparecem antes dos detalhes opcionais. Consumo, resumo completo e impressão ficam acessíveis sem ocupar a área principal do recebimento. No celular, a comanda abre no recebimento e Selecionar produtos alterna para o catálogo.

Teste de geometria sem rolar: cinco formas, campo de valor e botão dentro da área visível nas resoluções 1366×633, 1366×720, 1024×600, 820×900 e 390×740. Teste da tela com PostgreSQL local confirmou parcial, estorno e finalização usando o botão fixo associado ao formulário.

A relação de produtos agora inicia aberta, com quantidade, preço, subtotal e Cancelar em cada lançamento. A lista tem rolagem própria para preservar o acesso ao pagamento. O teste de tela passou a cancelar efetivamente um terceiro item no PostgreSQL local, verificar o novo saldo e então concluir o recebimento.

## Comanda retornada à mesa

Removida a trava genérica que impedia alterar itens de venda já consolidada após a reabertura. Cancelamentos passam a corrigir a projeção em Vendas e os itens comerciais, mantendo o lançamento cancelado na origem e devolvendo o estoque uma única vez. A nova quitação conserva a mesma venda. Cancelar todos os itens libera a comanda vazia ao sair e mantém o cancelamento da venda no histórico. Documentos fiscais autorizados/em processamento e valores já recebidos continuam exigindo a regularização correspondente, para não apagar recebimentos nem modificar uma nota emitida.

A lista recebeu mais altura e fontes maiores; os controles de recebimento ficaram compactos. Testes: quitação → estorno → cancelamento de item na comanda reaberta → nova quitação, na tela real e em PostgreSQL local; cancelamento de todos os itens, estoque e total comercial.

## Botão Fechar caixa

O fechamento passou a exigir a permissão Rotisseria/Caixa do operador, independentemente do computador. A abertura e a impressão mantêm suas regras existentes. O botão aparece na aba Caixa quando há um caixa aberto. O usuário efetua o fechamento após confirmar; nenhuma operação real de fechamento foi executada durante a atualização.

Validado em PostgreSQL local: operador sem permissão não fecha; operador autorizado fecha sem token do dispositivo. Na tela real, o botão foi acionado por outro navegador, o caixa de teste fechou e o formulário Abrir caixa apareceu.

## Print Agent, duas vias e reimpressão

Rotisseria oferece 1 ou 2 vias (padrão 2), prévia e envio pelo navegador ou Print Agent. O histórico disponibiliza Reimprimir comprovante sem depender do computador vinculado ao caixa. Cada via gera um job `recibo` independente com identificação da via, compatível com o agente 1.2.0; reenviar a mesma solicitação não duplica o lote, enquanto reimprimir intencionalmente usa chave nova. Não foi necessária alteração no executável do agente.

Conferência somente de leitura no estabelecimento: agente ativo versão 1.2.0, sem impressora configurada na Rotisseria, apenas HP Deskjet 2540 detectada e nenhum job na fila. Usuário informou que a impressora do cliente é Bematech. A Bematech precisa estar instalada e detectada no Windows do cliente e selecionada na Rotisseria; não foi selecionada a HP nem enviado teste físico. A compatibilidade física do modelo e o driver da Bematech ainda dependem de validação no computador do cliente.

Testes locais: prévia sem enfileirar, duas vias, reenvio idempotente, reimpressão com lote novo, limite de vias, reimpressão de venda quitada por outro navegador, ausência de impressora e preservação de estoque/financeiro. Tela real validou seletor de vias e botão Reimprimir no histórico.

## Atualização de impressão — 05/12/2026

A prévia/browser utiliza fonte 30% maior e nome da empresa no topo. No Print Agent, o payload passou a manter somente o nome comercial em `empresa`; a identificação VIA/COMANDA fica em linha separada. A Bematech MP-4200 HS detectada e informada pelo usuário foi selecionada na configuração antes vazia, sem modificar a HP ou outros módulos e sem enviar impressão física.

Print Agent 1.2.1: fonte escalada em 1,30, reforço de traços raster e comando de corte total ao terminar cada trabalho. Dois jobs preservam o corte entre as vias. O instalador deve ser executado pelo cliente; não há atualização silenciosa do programa instalado nem acesso remoto à configuração Windows.
