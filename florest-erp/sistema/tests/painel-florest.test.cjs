const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const html = fs.readFileSync(__dirname+'/../index.html','utf8');

function ambiente(permissoes) {
  const state = { aberta:null, efeitos:0, acesso:{papel:'operador',permissoes}, MODULOS_ACESSO:[
    {k:'pdv',view:'pdv'}, {k:'relatorios',view:'relatorios'},
  ], $:()=>({classList:{add(){},remove(){}}}) };
  vm.createContext(state);
  for(const name of ['podeAcessar','primeiroModuloPermitido','irParaTelaInicial','abrirView']) {
    const start=html.indexOf('function '+name+'(');
    assert.ok(start>0);
    vm.runInContext(html.slice(start,html.indexOf('\n}',start)+2),state);
  }
  return state;
}
test('Operador de caixa mantém entrada direta no PDV e não pode abrir o painel',()=>{
  const ctx=ambiente(['pdv']);
  ctx.abrirView('inicio');
  ctx.abrirView=v=>ctx.aberta=v;
  ctx.irParaTelaInicial();
  assert.equal(ctx.aberta,'pdv');
});
test('Acesso a relatórios libera a visão geral sem conceder acesso financeiro',()=>{
  const ctx=ambiente(['relatorios','pdv']);
  ctx.abrirView=v=>ctx.aberta=v;
  ctx.irParaTelaInicial();
  assert.equal(ctx.aberta,'inicio');
  assert.equal(ctx.podeAcessar('financeiro'),false);
  assert.equal(ctx.podeAcessar('estoque'),false);
});
