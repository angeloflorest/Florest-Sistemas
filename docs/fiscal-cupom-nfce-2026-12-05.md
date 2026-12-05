# Cupom fiscal direto no Fiscal

A aba inicial do Fiscal agora é **Emitir cupom fiscal (NFC-e)**. A busca por número da venda deixou de ficar oculta. O usuário pesquisa, confere os itens e usa o emissor existente. Abrir venda pela pesquisa de documentos também seleciona essa aba.

O acesso independe do módulo que originou a venda. A venda, os itens e os documentos continuam filtrados pela empresa ativa, com as permissões e configurações fiscais existentes. Não foram removidas verificações de emitente, autorização ou quitação.

Quando a NFC-e possui retorno incerto, aparece a identificação da tentativa e o atalho **Consultar cupom fiscal na SEFAZ** junto ao cabeçalho da venda. Esse atalho usa o controlador de consulta existente; não cria nem retransmite documento. Emissão duplicada continua bloqueada. Impressão, XML, recuperação e liberação fundamentada de reenvio permanecem no fluxo anterior.

Retirado o texto fixo incorreto que dizia que a integração ainda não estava conectada. Nenhuma configuração fiscal ou credencial foi alterada.

Validação: navegação na aba real em Chromium; 16 testes de pesquisa, concorrência, NFC-e pendente, retorno incerto, isolamento de empresa e regressão de navegação/consulta NF-e 55, com transporte simulado. Nenhum documento fiscal real foi emitido ou consultado na SEFAZ pelos testes.
