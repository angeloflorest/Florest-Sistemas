const {test}=require('node:test');
const assert=require('node:assert/strict');
const html=require('node:fs').readFileSync(require('node:path').join(__dirname,'../index.html'),'utf8');
const buscar=require('node:vm').runInNewContext('('+html.match(/async function buscarTodos\([\s\S]*?\n}/)[0]+')');
function consulta(n,falha){
  return ()=>({range(inicio,fim){
    if(inicio===falha) return {error:new Error('rede')};
    return {data:Array.from({length:Math.min(fim+1,n)-inicio},(_,i)=>inicio+i)};
  }});
}
for(const n of [0,999,1000,1001,100000,100001]){
  test('completude de '+n+' registros',async()=>{
    const {data,error}=await buscar(consulta(n),{exigirCompleto:true});
    if(n>100000){
      assert.equal(data,null);
      assert.match(error.message,/incompleta/);
    }else{
      assert.equal(error,null);
      assert.equal(data.length,n);
      assert.ok(data.every((x,i)=>x===i));
    }
  });
}
for(const falha of [1000,2000]){
  test('erro de rede no deslocamento '+falha,async()=>{
    const r=await buscar(consulta(2000,falha),{maximo:2000,exigirCompleto:true});
    assert.equal(r.data,null);
    assert.equal(r.error.message,'rede');
  });
}
test('limite intencional não múltiplo da página',async()=>{
  const r=await buscar(consulta(3000),{maximo:1250});
  assert.equal(r.data.length,1250);
});
