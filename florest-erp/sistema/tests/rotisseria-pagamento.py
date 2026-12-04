import asyncio,json
from pathlib import Path
from playwright.async_api import async_playwright
base=Path(__file__).resolve().parents[1]
async def main():
 async with async_playwright() as p:
  browser=await p.chromium.launch(executable_path='/usr/bin/chromium',args=['--no-sandbox'])
  page=await browser.new_page(viewport={'width':820,'height':1000})
  errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
  await page.route('https://rt.test/**',lambda route: route.fulfill(body=(base/route.request.url.split('/')[-1]).read_text(),content_type='text/css' if route.request.url.endswith('css') else 'text/javascript') if route.request.url.endswith(('.js','.css')) else route.fulfill(body='<link rel="stylesheet" href="/rotisseria.css"><div id="view-rotisseria"></div>',content_type='text/html'))
  await page.goto('https://rt.test/')
  await page.evaluate('''async()=>{const {criarRotisseria}=await import('/rotisseria.js');window.calls=[];window.detail={id:'a',numero:1,estado:'aberta',versao:1,total:40,total_pago:0,saldo:40,itens:[{id:'i',nome:'Frango',quantidade:1,preco:40,subtotal:40,unidade:'UN'}],pagamentos:[]};window.ctx={config:{quantidade:1,destaques:1},comandas:[{numero:1,id:'a',itens:1,total:40}],destaques:[],caixa:{id:'c',numero:1},dispositivo_caixa:false,permissoes:{lancar:true,caixa:true,configurar:true}};window.app=criarRotisseria({acessoAtual:()=>({userId:'u'}),supabase:{rpc:async(n,args)=>{calls.push(args);return{data:args.p_acao==='contexto'?ctx:args.p_acao==='detalhe'?detail:args.p_acao==='receber'?{finalizada:false}:null}},channel:()=>({on(){return this},subscribe(){return this}}),removeChannel(){}},perguntarCupom:async()=>{}});await app.start()}''')
  await page.locator('.rt-comanda').first.click()
  assert await page.get_by_text('Usar este computador para receber',exact=True).count()==0
  dialogs=[]
  page.on('dialog',lambda d:dialogs.append(d.type))
  await page.get_by_role('button',name='Receber',exact=True).wait_for(state='visible')
  for size in [{'width':1366,'height':768},{'width':820,'height':1000},{'width':390,'height':844}]:
   await page.set_viewport_size(size)
   button=page.get_by_role('button',name='Receber',exact=True)
   await button.scroll_into_view_if_needed();assert await button.is_visible()
  for method in ['Pix','Cartão de Débito','Cartão de Crédito','Nota a Prazo','Dinheiro']:
   await page.get_by_role('button',name=method,exact=False).click()
  await page.get_by_label('Valor a receber (R$)',exact=True).fill('50')
  assert await page.get_by_text('Troco: R$ 10,00').count()==1
  await page.get_by_label('Valor a receber (R$)',exact=True).fill('10')
  await page.get_by_role('button',name='Receber',exact=True).click()
  assert await page.evaluate("calls.some(c=>c.p_acao==='receber'&&c.p_dados.valor===10)")
  assert not dialogs,dialogs
  assert not errors,errors
  await browser.close();print('PASS: pagamento visível desktop/tablet/celular; cinco formas; troco; envio parcial preservado')
asyncio.run(main())
