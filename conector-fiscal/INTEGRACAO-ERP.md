# Emissor NFC-e por empresa no ERP

No topo de **Configurações** foram adicionados os botões **Emitir pela Dados Jah** e **Emitir pelo conector**. A seleção vale somente para a empresa autenticada, mediante permissão de Configurações. As configurações existentes permanecem na Dados Jah por padrão.

O conector está limitado à **homologação** no backend e no banco. Instalar o conector no ERP publicado não habilita emissão fiscal de produção por esse motor. A primeira autorização e o primeiro cancelamento reais na SEFAZ de homologação ainda dependem do A1 e do cadastro fiscal da empresa.

O upload existente de certificado envia o A1 ao motor selecionado. O A1 do conector fica protegido no Vault; a senha não é persistida. A tela mostra o certificado do motor selecionado. O cadastro e o certificado da Dados Jah permanecem independentes.

## Segurança e integração

- O número é reservado pelo RPC existente do ERP. Chave e XML assinado são persistidos antes de transmitir.
- Resposta incerta bloqueia nova emissão e troca de motor, inclusive para Dados Jah. Consulta usa a chave original e não retransmite o XML.
- Consulta e cancelamento seguem o provedor gravado no documento, mesmo que a empresa selecione outro motor para notas futuras.
- O worker consulta pendências a cada cinco minutos, com token próprio no Vault; não emite notas.
- O fluxo Dados Jah foi preservado integralmente: removendo apenas a importação e o desvio condicional do endpoint de emissão, o código equivale ao que estava publicado antes desta integração, ignorando finais de linha e espaços finais.

Validação executada: 105 testes do núcleo, seis cenários do seletor, TypeScript dos seis endpoints e sintaxe JavaScript do HTML. A matriz anterior de 31 XMLs também foi validada por XSD e assinatura independente. Os seis endpoints publicados recusaram chamadas sem sessão/token válido com HTTP 401.

## Instalação

Migrações de estrutura: `20261228235524` e `20261229001323`. Durante a revisão de publicação foi adicionada a trava temporária `20261229110117`, para impedir selecionar o conector antes de integrar o endpoint compartilhado do ERP. Depois da autorização explícita do usuário e da publicação dos endpoints, a migração `20261229110432` removeu somente essa trava temporária; a restrição de homologação permanece.

Na conferência após os endpoints, as 12 empresas continuavam na Dados Jah, sem documentos emitidos pelo novo conector. Nenhuma empresa foi automaticamente transferida e nenhuma nota foi emitida durante a instalação.

Para testar: Configurações → conferir ambiente **Homologação** → **Emitir pelo conector** → conferir responsável técnico → enviar A1 pela seção existente → emitir uma venda de teste e conferir autorização, XML e DANFE → cancelar e conferir o protocolo do evento.
