# Sistema Florest ERP

Esta pasta contém o código principal da interface do Florest ERP.

## Blocos da interface

| Arquivo | Papel |
| --- | --- |
| `index.html` | Casca: login, menu, views e hosts dos módulos |
| `erp.css` | Estilo principal do ERP |
| `erp-app.js` | Núcleo: sessão, permissões, navegação e módulos ainda no monólito |
| `blocos/clientes.js` | Cadastro de clientes: lista, busca e modal |
| `blocos/fornecedores.js` | Cadastro de fornecedores: lista, busca e modal |
| `blocos/produtos.js` | Cadastro de produtos, importação e inativar/reativar |
| `blocos/estoque.js` | Consulta e ajuste de estoque |
| `blocos/usuarios.js` | Usuários e acessos: lista, permissões e modal |
| `blocos/configuracoes.js` | Venda sem estoque, impressoras e Print Agent |
| `blocos/relatorios.js` | Central de relatórios e documento de impressão |
| `blocos/financeiro.js` | Resumo financeiro e lançamentos do período |
| `blocos/maria.js` | Assistente MARIA: chat, sugestões e atalho flutuante |
| `blocos/pet.js` | Módulo Pet: agenda, pets e pacotes |
| `blocos/pdv.js` | PDV: busca, cupom, pagamento e atalhos de venda |
| `blocos/caixa-comandas.js` | Caixa PDV e Bar, comandas, contas a receber/pagar e histórico |
| `blocos/fiscal.js` | Fiscal: documentos, contingência e configurações fiscais |
| `blocos/notas-entrada.js` | Notas de entrada: lista, XML e conferência |
| `blocos/gastronomia.js` | Gastronomia e discriminação de recebimento das mesas |
| `blocos/bar.js` | Módulo Bar: mesas, pedidos, pagamento, histórico e relatórios |
| `meu-site.js` | Meu Site: já carregado só ao abrir a tela |
| `erp-fonte.cjs` | Reconstrói a fonte completa para testes e para o Bar Windows |
| `rotisseria.*`, `express.*`, `gastronomia-*`, `bar-*`, cardápios | Blocos já separados da casca |

Os testes que antes liam só o `index.html` passam a usar `erp-fonte.cjs`, para continuar encontrando CSS e funções depois da separação.
