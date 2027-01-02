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

function painel(financeiro=true){
  const cards=[],rank=[];
  const graf={},top={replaceChildren(){rank.length=0},append(r){rank.push(r)}};
  const root={querySelectorAll:()=>[],contains:g=>g===graf,
    querySelector:k=>({'.pv-stats':{append:c=>cards.push(c)},'[data-graf]':graf,'[data-top]':top})[k]};
  const ctx=vm.createContext({acesso:{},viewAtual:'inicio',$:()=>root,formatarReais:String,
    podeAcessar:k=>k==='financeiro'&&financeiro,
    document:{createElement:()=>({children:[{},{},{}],append(...nodes){this.children=nodes}})},
    buscarVendasPeriodoRelatorio:async()=>['0.10','0.20'].map(total=>({criado_em:new Date(),total})),
    relatorioProdutosMaisVendidos:async()=>({linhas:[['<produto>',3]]}),
    buscarTodos:async()=>({data:[{valor:'0.07'}]})});
  vm.runInContext(html.slice(html.indexOf('function dataLocalISO('),html.indexOf('function renderPaginacao('))+
    html.slice(html.indexOf('function centavosPainel('),html.indexOf('const CARREGADORES_VIEW')),ctx);
  return {ctx,cards,graf,rank,valores:()=>cards.map(c=>c.children[1].textContent)};
}
test('painel fecha em centavos, rotula a diferença e trata nomes como texto',async()=>{
  const p=painel();
  await p.ctx.abrirPainelFlorest();
  assert.deepEqual(p.valores(),['0.3','0.15','0.23']);
  assert.match(p.cards[2].innerHTML,/Vendas menos despesas/);
  assert.equal(p.rank[0].children[0].textContent,'<produto>');
  assert.match(p.graf.innerHTML,/Total da semana · 0.3$/);
});
test('sem permissão financeira não consulta despesas e sem vendas não calcula ticket',async()=>{
  const p=painel(false);
  let calls=0;
  p.ctx.buscarTodos=async()=>{calls++};
  p.ctx.buscarVendasPeriodoRelatorio=async()=>[];
  await p.ctx.abrirPainelFlorest();
  assert.equal(calls,0);
  assert.deepEqual(p.valores(),['0','—']);
});
test('valor inválido não aparece como zero',async()=>{
  const p=painel();
  p.ctx.buscarVendasPeriodoRelatorio=async()=>[{criado_em:new Date(),total:null}];
  await p.ctx.abrirPainelFlorest();
  assert.deepEqual(p.valores(),['—','—','—']);
});
test('troca de sessão descarta resultados pendentes',async()=>{
  const p=painel();
  const leitura=p.ctx.abrirPainelFlorest();
  p.ctx.acesso={};
  await leitura;
  assert.deepEqual(p.valores(),[undefined,undefined,undefined]);
  assert.equal(p.rank.length,0);
});
