const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const vm=require('node:vm');
const pages=['index.html','loja.html','cardapio.html','bar-cardapio.html',
  'rotisseria-cardapio.html','cardapio/bar-teste/index.html','../../admin/sistema/index.html'];
const read=file=>fs.readFileSync(path.join(__dirname,'..',file),'utf8');

test('guarda das prévias precede recursos e preserva hosts oficiais',()=>{
  for(const file of pages){
    const html=read(file);
    const guard=html.match(/<script data-florest-preview>([\s\S]*?)<\/script>/);
    assert.ok(guard,file);
    assert.doesNotMatch(html.slice(0,guard.index),/<(?:script|link|iframe|img)\b/i);
    for(const hostname of ['erp.florestsistemas.com.br','admin.florestsistemas.com.br','localhost','exemplo.vercel.app.test']){
      vm.runInNewContext(guard[1],{location:{hostname}});
    }
  }
});
test('prévia bloqueia conexões e formulários em todas as páginas', {skip:!process.env.ERP_PREVIEW_BROWSER},async()=>{
  const {chromium}=require(process.env.ERP_PREVIEW_BROWSER);
  const browser=await chromium.launch({executablePath:process.env.ERP_CHROME,headless:true});
  try{
    for(const file of pages){
      const page=await browser.newPage({serviceWorkers:'block'});
      const outbound=[];
      const url='https://previa-sintetica.vercel.app/'+path.basename(file);
      await page.route('**/*',route=>{
        if(route.request().url()===url && route.request().isNavigationRequest()){
          return route.fulfill({contentType:'text/html',body:read(file)+'<script>window.sondaExecutada=true</script>'});
        }
        outbound.push([route.request().resourceType(),new URL(route.request().url()).hostname]);
        return route.abort();
      });
      await page.goto(url);
      await page.getByText(/Prévia protegida/).waitFor({timeout:3000});
      assert.equal(await page.locator('form,input,button').count(),0,file);
      assert.equal(await page.evaluate(async()=>{
        try{await fetch('https://teste.invalid/sonda');return false}catch{return true}
      }),true);
      assert.equal(await page.evaluate(()=>window.sondaExecutada),undefined);
      // O pré-carregador pode solicitar recursos estáticos antes de ler a política.
      for(const [type,host] of outbound){
        assert.ok(['stylesheet','image','script'].includes(type),type);
        assert.ok(['previa-sintetica.vercel.app','fonts.googleapis.com','takeat-imgs.takeat.app'].includes(host),host);
      }
      await page.close();
    }
  }finally{await browser.close()}
});
