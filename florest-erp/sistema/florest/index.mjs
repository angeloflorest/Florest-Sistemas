/** Interface opcional para JS. Nenhum efeito ao importar. */
import { nomes } from './nomes.mjs';
export const icones = Object.freeze(nomes);
export function aplicarTema(raiz, tema = 'light') {
  if (!['light','dark'].includes(tema)) throw new RangeError('Tema deve ser light ou dark');
  const tinha = raiz.classList.contains('florest');
  const anterior = raiz.getAttribute('data-theme');
  raiz.classList.add('florest');
  raiz.setAttribute('data-theme',tema);
  return () => {
    if (!tinha) raiz.classList.remove('florest');
    if (anterior === null) raiz.removeAttribute('data-theme');
    else raiz.setAttribute('data-theme',anterior);
  };
}
export function criarIcone(nome, opcoes={}) {
  if (!icones.includes(nome)) throw new RangeError('Ícone inexistente no catálogo');
  const {base='/florest/', rotulo='', tamanho=20} = opcoes;
  const ns='http://www.w3.org/2000/svg';
  const svg=document.createElementNS(ns,'svg');
  const use=document.createElementNS(ns,'use');
  svg.setAttribute('viewBox','0 0 24 24');
  svg.setAttribute('class','fl-icon');
  svg.style.width=svg.style.height=tamanho+'px';
  if(rotulo){svg.setAttribute('role','img');svg.setAttribute('aria-label',rotulo)}
  else svg.setAttribute('aria-hidden','true');
  use.setAttribute('href',base.replace(/\/?$/,'/')+'sprite.svg#fl-'+nome);
  svg.append(use);
  return svg;
}
