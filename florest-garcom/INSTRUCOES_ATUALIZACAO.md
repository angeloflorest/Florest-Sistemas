# Florest Garçom — atualização pontual

## Alterações
- Todo produto (simples ou composto) abre a janela de quantidade, observação e, se houver, escolhas obrigatórias.
- Quantidade digitável ou ajustável com +/- (1 a 999), enviada ao RPC `bar_pedido_lancar` como quantidade do item. Exemplo: quantidade 4 -> baixa de 4 unidades pelo fluxo existente do ERP. Não cria baixa de estoque diretamente no aplicativo.
- Cada confirmação adiciona uma linha independente ao carrinho, mesmo para produtos repetidos, preservando a observação daquela linha.
- A sessão local exige novo login após 12 horas corridas desde a autenticação. O vínculo do aparelho com a empresa é preservado. Verificação na abertura, ao voltar ao primeiro plano e a cada minuto enquanto aberto.

## Instalação e atualização
1. Usar este projeto fonte no Expo/EAS; configurar `EXPO_PUBLIC_SUPABASE_URL` e `EXPO_PUBLIC_SUPABASE_ANON_KEY` em ambiente seguro (não incluídos no ZIP).
2. Validar com `npm ci`, `npx tsc --noEmit` e testes em aparelho antes de distribuir.
3. Para atualizar os APKs existentes, manter `android.package` = `com.florestsistemas.florestgarcom` e usar a MESMA chave de assinatura Android/EAS do APK anterior.
4. Incrementar o `versionCode` da nova build no EAS (projeto usa `appVersionSource: remote`), gerar APK via perfil `preview` e testar atualização sobre a instalação atual antes de compartilhar.
5. Não desinstalar o app antigo para testar atualização: isso não verifica compatibilidade de assinatura.

## Limitações de validação neste ambiente
- Sintaxe de todos os arquivos TS/TSX conferida.
- Ainda não foi feito build APK nem teste de integração com Supabase ou aparelho real.
- A chave de assinatura do APK anterior não está disponível neste projeto; não gerar APK com chave nova para atualização sobre a versão instalada.
