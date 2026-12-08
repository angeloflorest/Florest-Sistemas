import test from 'node:test';
import assert from 'node:assert/strict';
import { validarEscolhasExpress, comprovanteExpressHtml } from '../../florest-erp/sistema/express-core.js';

test('Combo exige quantidade exata, permite repetir sabores e não altera preço-base', () => {
  const p = { tipo: 'combo', quantidade_combo: 10, preco_venda: 35, componentes: [{ produto_id: 'carne', maximo: 10 }, { produto_id: 'queijo', maximo: 10 }], acrescimos: [] };
  assert.throws(() => validarEscolhasExpress(p, { carne: 0, queijo: 0 }, {}), /Complete/);
  assert.throws(() => validarEscolhasExpress(p, { carne: 10, queijo: 1 }, {}), /Complete/);
  assert.equal(validarEscolhasExpress(p, { carne: 4, queijo: 6 }, {}).totalUnitario, 35);
});
test('Retirar componente não reduz o preço; acréscimos são somados', () => {
  const p = { tipo: 'prato', preco_venda: 30, componentes: [{ produto_id: 'feijao', padrao: 1, maximo: 1 }], acrescimos: [{ produto_id: 'ovo', preco: 3, maximo: 2 }, { produto_id: 'bife', preco: 7, maximo: 2 }] };
  assert.equal(validarEscolhasExpress(p, { feijao: 0 }, {}).totalUnitario, 30);
  assert.equal(validarEscolhasExpress(p, { feijao: 0 }, { ovo: 1, bife: 1 }).totalUnitario, 40);
  assert.throws(() => validarEscolhasExpress(p, {}, { ovo: 3 }), /acréscimos/);
});
test('Comprovante mantém a senha, indica nota a prazo e escapa conteúdo comercial', () => {
  const html = comprovanteExpressHtml({ empresa: '<script>alert(1)</script>', senha: 497, ordem: 1, venda: 100, origem: 'pdv', itens: [{ nome: 'SENHA: 497', descritivo: true }, { nome: 'Prato', quantidade: 1, subtotal: 40 }], total: 40, pagamentos: [{ forma: 'Nota a Prazo — a receber', valor: 40 }] });
  assert.match(html, /<strong>497<\/strong>/);
  assert.match(html, /Nota a Prazo — a receber/);
  assert.doesNotMatch(html, /<script>/);
  assert.equal((html.match(/SENHA: 497/g) || []).length, 0);
});

test('Duas vias possuem a mesma senha e identificação do cliente e do estabelecimento', () => {
  const html = comprovanteExpressHtml({ empresa: 'Teste', senha: 497, vias: 2, itens: [], pagamentos: [] });
  assert.equal((html.match(/<strong>497<\/strong>/g) || []).length, 2);
  assert.match(html, /VIA DO CLIENTE/);assert.match(html, /VIA DO ESTABELECIMENTO/);
  assert.match(html, /break-after:page/);
});
