# Emissor NFC-e por empresa no ERP

No topo de **Configurações** ficam os botões **Emitir pela Dados Jah**, **NFCE Conector (Homologação)** e **Conector Florest (homologação e produção)**. A seleção vale somente para a empresa autenticada, mediante permissão de Configurações. As configurações existentes permanecem na Dados Jah por padrão.

O Conector Florest (`conector_supabase`) emite em homologação e em produção. Homologação gera documento sem valor fiscal (`tpAmb=2`). Produção envia com valor fiscal (`tpAmb=1`) para NFC-e modelo 65, NF-e modelo 55 e NFS-e nacional. O NFCE Conector externo permanece em homologação. A primeira autorização real depende do A1, do cadastro fiscal e do ambiente escolhido na empresa.

O upload existente de certificado envia o A1 ao motor selecionado. O A1 do conector fica protegido no Vault; a senha não é persistida. A tela mostra o certificado do motor selecionado. O cadastro e o certificado da Dados Jah permanecem independentes.

## Segurança e integração

- O número é reservado pelo RPC existente do ERP. Chave e XML assinado são persistidos antes de transmitir.
- Resposta incerta bloqueia nova emissão e troca de motor, inclusive para Dados Jah. Consulta usa a chave original e não retransmite o XML.
- Consulta e cancelamento seguem o provedor e o ambiente gravados no documento, mesmo que a empresa selecione outro motor ou ambiente para notas futuras.
- O worker consulta pendências a cada cinco minutos, com token próprio no Vault; não emite notas.
- O fluxo Dados Jah foi preservado. O NFCE Conector externo de homologação também permanece.

## Fiscal: inutilizar numeração e contingência

- **Fiscal › Inutilizar numeração** envia à SEFAZ a faixa de cupom (65) ou de nota (55) que não será usada.
- **Fiscal › Notas em contingência** permite ativar a contingência quando o Conector Florest está selecionado. A NFC-e sai com `tpEmis=9`, fica pendente de autorização e pode ser transmitida quando a SEFAZ voltar.
- **Fiscal › Emitir NFS-e** envia a DPS à Sefin Nacional no ambiente da empresa.

## Instalação

Além das migrações já publicadas do conector, aplicar:

- `20270102110000_conector_fiscal_producao_inutilizacao_contingencia.sql`
- `20270102113000_conector_nfse_emissoes.sql`
- `20270102120000_fiscal_contingencia_parametros_padrao.sql`

Publicar as funções do conector, inclusive a nova `fiscal-nfse` (`verify_jwt = true`), e republicar as funções que importam `_shared/nfce-direta`.

O HTML deste pacote foi montado sobre `origin/main` `d6225cd836cd4f57a3d86cb549c1a0dcebb3983f`. Se a main mudar, reaplicar só as alterações do conector sobre o HTML novo.
