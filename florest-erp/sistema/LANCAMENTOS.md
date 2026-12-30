# Lançamentos

Tela única de consulta das entradas e saídas comerciais da empresa.

## O que aparece

- Notas de entrada por XML e entradas manuais já lançadas
- Vendas do PDV principal, PDV móvel, Bar, Gastronomia, Rotisseria, Express e Pacotes Pet
- Modelo do documento na mesma linha: 55 NF-e, 65 NFC-e, NFS-e, entrada manual ou sem documento

## Banco de teste

Migration `20261229234500_lancamentos_consulta_unificada.sql`:

- `public.lancamentos_pesquisar(...)` lista e resume o período
- `public.lancamentos_detalhar(...)` abre o detalhe da entrada ou da venda

As funções são `SECURITY DEFINER`, filtram `empresa_id` da sessão e só devolvem origens que o usuário já podia consultar. Quem tem Fiscal ou Relatórios vê todas as origens da empresa, porque a lista de documentos fiscais passou para esta tela.

Migration seguinte `20261229235500_lancamentos_fiscal_relatorios.sql` libera essas duas permissões na consulta.

Migration `20261230081000_lancamentos_filtros_multiplos.sql` permite marcar mais de uma origem, modelo ou situação no mesmo filtro.

## Telas que continuam

- Notas de Entrada: importar XML e entrada manual
- Fiscal: emitir cupom, NF-e 55, contingência, correção e XML do contador
- Módulos de venda: operação do dia

Os históricos antigos de consulta saíram dessas telas e passaram para Lançamentos. No detalhe da venda ficam as ações: editar PDV, ações do Bar, cancelar NFC-e, abrir no Fiscal, reimprimir comprovante e cancelar venda do Express.

Os filtros de lançamento, documento, origem e situação ficam em bolinha com o nome na frente. Documento, origem e situação aceitam mais de uma marca. A escolha aplica na hora.
