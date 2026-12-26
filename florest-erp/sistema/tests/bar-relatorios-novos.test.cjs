const {test} = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');
const html = fs.readFileSync(path.join(__dirname,'../index.html'),'utf8');
const source = html.slice(html.indexOf('const barNovoDia ='),html.indexOf('// ---------- Fim dos cálculos puros'));
const ctx=vm.createContext({Intl,Date,Map,Set,Number,JSON,Error}); vm.runInContext(source,ctx);
const calc=(tipo,f,d)=>JSON.parse(JSON.stringify(ctx.barNovoCalcular(tipo,f,d)));
const filtros={dataInicio:'2026-10-01',dataFim:'2026-10-31',produtos:[]};
const dados=require('./fixtures/bar-relatorios.cjs');

test('período soma cada venda uma vez, exclui cancelamento e distingue recebimento parcial',()=>{
  const r=calc('periodo',filtros,dados());
  assert.deepEqual(r.resumos.slice(0,2),[['Total geral do período',100],['Quantidade de vendas',1]]);
  assert.equal(r.linhas[0][7],50); assert.equal(r.linhas[0][8],50); assert.equal(r.linhas[1][5],0);
});
test('caixa soma pagamentos mistos e parciais uma vez e estorno na data do estorno',()=>{
  const r=calc('caixa',filtros,dados());
  assert.deepEqual(r.resumos.slice(0,3),[['Total recebido',50],['Estornos',10],['Total líquido',40]]);
  assert.equal(r.resumos[3][1],1);
  assert.equal(calc('caixa',{...filtros,caixaId:'outro'},dados()).linhas.length,0);
});
test('produto conta o composto comercial, nunca seus componentes, e conserva preços históricos',()=>{
  const d=dados(); d.itens.push({...d.itens[0],id:'novo',preco_unitario:12});
  const r=calc('produto',filtros,d);
  assert.equal(r.resumos[0][1],74); assert.equal(r.linhas.length,3);
  assert.equal(calc('produto',{...filtros,produtos:['2']},d).resumos[0][1],30);
});
test('cinco produtos: baixa direta não duplica, componentes históricos somam e estornos são excluídos',()=>{
  const r=calc('comparativo',{...filtros,produtos:['1','2','3','4','5']},dados());
  assert.deepEqual(r.resumos.map(x=>x[1]),[5,1,0.25,0,0]);
  assert.deepEqual(r.comparacao.linhas,[['2026-10-02',5,1,0.25,0,0]]);
  assert.ok(r.linhas.some(row=>row[4]==='Componente de produto composto'&&row[5]==='Produto 2'));
});
test('comparativo aceita menos de cinco, rejeita duplicados e produto fora do catálogo da empresa',()=>{
  assert.equal(calc('comparativo',{...filtros,produtos:['1']},dados()).resumos[0][1],5);
  for(const ids of [[],['1','1'],['outra-empresa'],['1','2','3','4','5','6']]) assert.throws(()=>calc('comparativo',{...filtros,produtos:ids},dados()));
});
test('datas são filtradas pelo dia de São Paulo e incluem o último dia',()=>{
  const d=dados(); d.itens=[{id:'i',produto_id:'1',quantidade:1,preco_unitario:1,criado_em:'2026-11-01T02:59:59Z'}];
  assert.equal(calc('produto',filtros,d).linhas[0][1],'2026-10-31');
  d.itens[0].criado_em='2026-11-01T03:00:00Z'; assert.equal(calc('produto',filtros,d).linhas.length,0);
});
test('origens novas mantêm os dez relatórios anteriores no catálogo',()=>{
  const lista=html.slice(html.indexOf('const SECOES_RELATORIOS_BAR ='),html.indexOf('function carregarBarRelatorios'));
  assert.equal((lista.match(/id: '/g)||[]).length,14);
  for(const id of ['bar_historico_mesa','bar_mesas_caixa','bar_faturamento_periodo','bar_comparativo_garcons']) assert.ok(lista.includes(id));
});

// Snapshot temporário opcional, obtido somente por SELECT; nunca versionar dados da empresa.
if(process.env.BAR_REL_SNAPSHOT){
  const {d,esperado,produtos}=JSON.parse(fs.readFileSync(process.env.BAR_REL_SNAPSHOT,'utf8'));
  test('dados reais: quatro relatórios conferem com agregações SQL independentes',()=>{
    const f={dataInicio:'2020-01-01',dataFim:'2030-12-31',produtos:[]};
    assert.equal(calc('periodo',f,d).resumos[0][1],Number(esperado.vendas));
    assert.equal(calc('caixa',f,d).resumos[2][1],Number(esperado.caixa));
    assert.equal(calc('produto',f,d).resumos[0][1],Number(esperado.itens));
    const r=calc('comparativo',{...f,produtos},d);
    for(let i=0;i<produtos.length;i++) assert.ok(Math.abs(r.resumos[i][1]-Number(esperado.consumo[produtos[i]]||0))<1e-9);
    assert.equal(r.resumos.length,5);
    assert.ok(r.linhas.some(x=>x[4]==='Venda direta')); assert.ok(r.linhas.some(x=>x[4]==='Componente de produto composto'));
  });
}
