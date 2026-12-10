# Correções no Florest Garçom

- Produto simples e composto agora abrem o mesmo modal de quantidade e observação.
- Quantidade entre 1 e 999. Cada item mantém observação independente.
- O envio existente via `bar_pedido_lancar` já envia `quantidade` e `observacao` por linha; não alterado.
- Sessão com limite local de 12 horas corridas, checada na abertura, retorno ao primeiro plano e a cada minuto. Logout apaga o prazo e encerra a sessão Supabase; refresh de token não reinicia o prazo.
- Vínculo do estabelecimento permanece após logout.

## Ainda é necessário testar

- `npm ci` e `npx tsc --noEmit` no computador com Node instalado.
- Android: produto simples, composto, observações distintas, envio e impressão na cozinha/bar.
- Android: reabrir o app, botão Sair e expiração após 12h (testar em ambiente controlado).
- Conferir se a atualização usa o mesmo identificador e certificado de assinatura do APK atual.
- Não incluir `.env` no ZIP. Configure variáveis Expo/EAS preview já cadastradas.
