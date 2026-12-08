"""Regressão do editor Express com RPC simulado; não altera dados de clientes."""
from pathlib import Path
import json
from playwright.sync_api import sync_playwright, expect
ROOT=Path(__file__).resolve().parents[2]/'florest-erp/sistema'
P='b0000000-0000-4000-8000-000000000001'
E='b0000000-0000-4000-8000-000000000002'
with sync_playwright() as pw:
 browser=pw.chromium.launch(executable_path='/usr/bin/chromium',args=['--no-sandbox'])
 for width in (1366,390):
  page=browser.new_page(viewport={'width':width,'height':768})
  writes=[];errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
  def serve(route):
   name=route.request.url.split('/')[-1].split('?')[0]
   if name=='test':
    route.fulfill(content_type='text/html',body='''<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/express.css"><div id="view-express"></div><script type="module">import {criarExpress} from '/express.js'; const app=criarExpress({supabase:{rpc:async(n,p)=>(await fetch('/rpc',{method:'POST',body:JSON.stringify(p)})).json()},acessoAtual:()=>({userId:'test'}),perguntarCupom:()=>{}});app.start();</script>''')
   elif name=='rpc':
    p=json.loads(route.request.post_data);action=p['p_acao'];data=p['p_dados']
    if action=='contexto':result={'empresa_id':'test','permissoes':{'configurar':True},'caixa':None}
    elif action=='catalogo':result={'itens':([{'id':P,'nome':'Prato teste','tipo':'simples','preco_venda':20,'express_ativo':True}] if not data.get('busca') else [])+[{'id':E,'nome':'Carne adicional','tipo':'simples','preco_venda':5,'express_ativo':True}],'categorias':[]}
    elif action=='produto':result={'nome':'Prato teste','tipo':'simples','quantidade_combo':1,'ativo':True,'versao':0,'componentes':[],'acrescimos':[]}
    elif action=='produto_salvar':writes.append(data);result={'ok':True}
    else:result={'itens':[]}
    route.fulfill(content_type='application/json',body=json.dumps({'data':result,'error':None}))
   elif name in ('express.js','express-core.js','express.css'):
    route.fulfill(content_type='text/css' if name.endswith('css') else 'text/javascript',body=(ROOT/name).read_text())
   else:route.abort()
  page.route('https://express.test/**',serve);page.goto('https://express.test/test')
  page.get_by_role('button',name='Produtos',exact=True).click()
  page.get_by_role('button',name='Configurar',exact=True).first.click()
  page.get_by_role('button',name='Adicionar acréscimo',exact=True).click()
  choice=page.get_by_label('Produto cadastrado',exact=True)
  expect(choice.locator('option')).to_have_count(2)
  page.get_by_role('button',name='Salvar configuração',exact=True).click()
  expect(page.get_by_role('alert')).to_contain_text('Selecione um produto')
  assert not writes
  choice.select_option(E)
  page.get_by_label('Pesquisar produto',exact=True).fill('car')
  page.wait_for_timeout(450)
  expect(choice).to_have_value(E)
  page.get_by_label('Preço (R$)',exact=True).fill('5.50')
  page.get_by_role('button',name='Salvar configuração',exact=True).click()
  expect(page.locator('dialog')).to_have_count(0)
  assert len(writes)==1 and writes[0]['acrescimos'][0]['produto_id']==E,writes
  assert writes[0]['acrescimos'][0]['preco']==5.5
  assert not errors,errors
  print(f'PASSOU {width}px: linha vazia bloqueada sem RPC; pesquisa preserva seleção; gravação correta fecha janela.')
  page.close()
 browser.close()
