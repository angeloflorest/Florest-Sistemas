const fs=require('node:fs'), assert=require('node:assert/strict');
const html=fs.readFileSync(__dirname+'/../index.html','utf8');
const fn=name=>html.split('function '+name+'(')[1].split(/\r?\n}/)[0];
const resumir=Function(['escapeHtml','formatarReais','formatarQuantidade','resumirVendasProduto'].map(n=>'function '+n+'('+fn(n)+'\n}').join('\n')+'\nreturn resumirVendasProduto')();
const item=(v,p,q,s,t)=>({venda_id:v,produto_id:p,quantidade:q,subtotal:s,vendas:{total:t},produtos:{nome:'Café <'+p+'>',codigo:'P'+p,unidade_comercial:'UN'}});
const lista=[item(1,1,1,10,27),item(1,1,1,10,27),item(1,2,1,10,27),item(2,1,0.5,5,6)];
const r=resumir(lista);
assert.equal(r.linhas.length,2);
assert.equal(r.linhas[0][2],'2,5 UN');
assert.equal(r.linhas[0][3],'2');
assert.match(r.linhas[0][6],/24,00$/);
assert.match(r.totalizadores[6],/33,00$/);
assert.equal(r.totalizadores[3],'2');
assert.deepEqual(resumir(lista,'p2').linhas,[r.linhas[1]]);
assert.equal(resumir(lista,'cafe').linhas.length,2);
assert.equal(resumir(lista,'xyz').linhas.length,0);
assert.match(r.linhas[0][1],/&lt;/);
assert.equal(resumir(Array.from({length:15},(_,i)=>item(i,i,1,10,10))).linhas.length,15);
if(process.argv[2]){
 const dados=JSON.parse(fs.readFileSync(process.argv[2]));
 const rel=resumir(dados.map(i=>item(...i)));
 console.log(rel.metricas,rel.totalizadores);
}
console.log('OK');
