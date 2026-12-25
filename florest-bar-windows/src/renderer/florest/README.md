# @florest/ui · 1.0.0

Pacote local de estilos, recursos e funções opcionais. Sem dependências de execução ou etapa de compilação obrigatória.

## HTML, PHP e projetos sem npm

Copie esta pasta com as subpastas para a área pública em /florest/. Use cabecalho.html como modelo. Carregue acesso.css apenas no login, depois de tema.css. Acrescente a classe florest ao contêiner de teste e use as classes demonstradas no arquivo INTEGRACAO.md do kit. A cor escura é ativada com data-theme="dark" no mesmo contêiner.

## Projetos com npm e empacotador

Copie o arquivo florest-ui-1.0.0.tgz do kit para a pasta vendor do projeto, mantenha-o no controle de versão e rode o comando na raiz do projeto.

```sh
npm install ./vendor/florest-ui-1.0.0.tgz
```

Importe os estilos uma vez na entrada da aplicação. No navegador, depois de montar o componente, selecione o contêiner e o destino do ícone.

```js
import '@florest/ui/tema.css'
import { aplicarTema, criarIcone, icones } from '@florest/ui'

const raiz = document.querySelector('#area-piloto')
const desfazer = aplicarTema(raiz, 'light')
const destino = raiz.querySelector('[data-icone-clientes]')
destino.replaceChildren(criarIcone('users', { tamanho: 22 }))
// Para restaurar o estado do contêiner ao sair da tela, chame desfazer().
// A lista icones contém os 105 nomes disponíveis.
```

O import do CSS trata a apresentação. Para o sprite, o favicon e o manifesto, copie sprite.svg, marca/ e manifest.webmanifest para /florest/ na mesma origem. Use o cabeçalho fornecido sem duplicar a folha já importada. Se o caminho for diferente, ajuste a opção base de criarIcone, o cabeçalho e o manifesto. Para mudar o tema após a montagem, altere raiz.dataset.theme entre light e dark. A função não grava preferências no navegador. Em renderização no servidor, use as funções de DOM apenas no cliente.

Os estilos incluem botões, avisos, campos, validação, caixa de diálogo, abas, menu, tabela rolável, resumo, item de PDV, indicadores e estado vazio. As classes visuais não implementam navegação ou regras de negócio. Use os comportamentos e componentes acessíveis existentes.

Mantenha fontes/OFL.txt e icones/LICENCA-Lucide.txt nas distribuições. tokens.json contém os valores de cores, gradientes e espaçamentos em ambos os temas. O arquivo tema.css é a referência de implementação.
