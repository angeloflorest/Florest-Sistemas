"""Tela real + PostgreSQL local; não usa contas, dados ou pagamentos de produção."""
import json,mimetypes,os,re,subprocess,threading,uuid
from pathlib import Path
from http.server import BaseHTTPRequestHandler,ThreadingHTTPServer
from playwright.sync_api import sync_playwright,expect
BASE=Path(__file__).resolve().parents[1]
DB=os.getenv('ROTISSERIA_TEST_DATABASE','express8');CONTAINER=os.getenv('ROTISSERIA_TEST_CONTAINER','florest-express-test')
def q(s):return "'"+str(s).replace("'","''")+"'"
def sql(s):
 r=subprocess.run(['docker','exec','-i',CONTAINER,'psql','-U','postgres','-d',DB,'-qAt','-v','ON_ERROR_STOP=1'],input=s,text=True,capture_output=True)
 if r.returncode:raise RuntimeError(r.stderr)
 return r.stdout.strip()
e,u,product,device=[str(uuid.uuid4()) for _ in range(4)]
sql(f"INSERT INTO public.empresas(id,nome,status_conta,bloqueado) VALUES({q(e)},'TESTE LOCAL UI ROTISSERIA','aprovado',false);INSERT INTO auth.users(id,email) VALUES({q(u)},'local-{u}@example.invalid');INSERT INTO public.perfis(id,empresa_id,nome,papel,ativo) VALUES({q(u)},{q(e)},'Teste local','proprietario',true);INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo) VALUES({q(e)},'rotisseria',true);INSERT INTO public.produtos(id,empresa_id,nome,preco_venda,quantidade_estoque,unidade_comercial) VALUES({q(product)},{q(e)},'Porção teste',50,50,'UN');")
def rpc(a,d=None,k=None):return json.loads(sql(f"SET request.jwt.claim.sub={q(u)};SELECT public.rotisseria_rpc({q(a)},{q(json.dumps(d or {}))}::jsonb,{q(k)+'::uuid' if k else 'NULL'});"))
rpc('caixa_vincular',{},device);rpc('caixa_abrir',{'valor':0},device)
sid=rpc('abrir_comanda',{'numero':1})['id']
for qty in [2,1,1]:rpc('lancar',{'id':sid,'produto_id':product,'preco':50,'quantidade':qty,'chave':str(uuid.uuid4())})
class Handler(BaseHTTPRequestHandler):
 def log_message(self,*args):pass
 def do_GET(self):
  if self.path=='/test':
   content=f'''<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/rotisseria.css"><main id="view-rotisseria"></main><script type="module">import{{criarRotisseria}}from'/rotisseria.js';const request=async(p,path='/rpc')=>(await fetch(path,{{method:'POST',body:JSON.stringify(p)}})).json();const supabase={{rpc:(n,p)=>request(p),functions:{{invoke:(n,p)=>request(p.body,'/authorize')}},channel:()=>({{on(){{return this}},subscribe(){{return this}}}}),removeChannel(){{}}}};window.app=criarRotisseria({{supabase,acessoAtual:()=>({{userId:'{u}'}}),perguntarCupom:r=>window.lastFiscal=r,prepararTaxas:async p=>p}});await app.start();window.ready=true;</script>'''.encode();mime='text/html'
  else:
   path=BASE/self.path.lstrip('/').split('?')[0]
   if path.name not in ['rotisseria.js','rotisseria.css']:self.send_error(404);return
   content=path.read_bytes();mime=mimetypes.guess_type(str(path))[0]
  self.send_response(200);self.send_header('Content-Type',mime);self.end_headers();self.wfile.write(content)
 def do_POST(self):
  try:
   p=json.loads(self.rfile.read(int(self.headers['Content-Length'])))
   if self.path=='/authorize':
    token=sql(f"SELECT public.florest_autorizacao_emitir({q(u)},{q(u)},'rotisseria_estornar',{q(p['alvo_id'])},{q(json.dumps(p['parametros']))}::jsonb);");result={'data':{'token':token}}
   else:result={'data':rpc(p['p_acao'],p.get('p_dados'),p.get('p_chave'))}
  except Exception as error:result={'error':{'message':str(error),'code':'P0001'}}
  self.send_response(200);self.send_header('Content-Type','application/json');self.end_headers()
  try:self.wfile.write(json.dumps(result).encode())
  except BrokenPipeError:pass
server=ThreadingHTTPServer(('127.0.0.1',0),Handler);threading.Thread(target=server.serve_forever,daemon=True).start()
try:
 with sync_playwright() as p:
  browser=p.chromium.launch(executable_path='/usr/bin/chromium',headless=True,args=['--no-sandbox'])
  page=browser.new_page(viewport={'width':1366,'height':900});errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
  page.goto(f'http://127.0.0.1:{server.server_port}/test');page.wait_for_function('window.ready')
  page.locator('.rt-comanda').first.click()
  page.get_by_role('button',name='Receber',exact=True).wait_for()
  assert page.locator('.rt-consumption-details').evaluate('(el)=>el.open')
  expect(page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True)).to_have_count(3)
  for width,height in [(1366,633),(1366,720),(1024,600),(820,900),(390,740)]:
   page.set_viewport_size({'width':width,'height':height})
   page.locator('.rt-comanda-scroll').evaluate('(el)=>el.scrollTop=0')
   page.wait_for_timeout(100)
   positions=page.evaluate('''()=>[...document.querySelectorAll('.rt-payment-methods button,.rt-payment-footer>button,.rt-payment-controls input[aria-label=\"Valor a receber (R$)\"]')].map(el=>{const r=el.getBoundingClientRect(),clip=el.closest('.rt-comanda-scroll')?.getBoundingClientRect();return{text:el.textContent,visible:r.top>=0&&r.bottom<=innerHeight&&(!clip||r.bottom<=clip.bottom)}})''')
   assert len(positions)==7 and all(x['visible'] for x in positions),(width,height,positions)
  page.set_viewport_size({'width':1366,'height':633})
  page.once('dialog',lambda dialog:dialog.accept())
  page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True).last.click()
  expect(page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True)).to_have_count(2)
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('150.00')
  if os.getenv('ROTISSERIA_SCREENSHOT'):page.screenshot(path=os.environ['ROTISSERIA_SCREENSHOT'])
  page.get_by_role('button',name='Imprimir comanda',exact=True).click()
  expect(page.get_by_label('Quantidade de vias',exact=True)).to_have_value('2')
  expect(page.get_by_role('button',name='Imprimir no Print Agent',exact=True)).to_be_disabled()
  page.get_by_role('button',name='Fechar',exact=True).click()
  page.get_by_text('Desconto, acréscimo e serviço',exact=True).click()
  page.get_by_label('Desconto (R$)',exact=True).fill('10');page.get_by_label('Acréscimo (R$)',exact=True).fill('5');page.get_by_label('Taxa de serviço (%)',exact=True).fill('10');page.get_by_role('button',name='Aplicar ajustes',exact=True).click()
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('160.00')
  page.get_by_text('Receber por produtos',exact=True).click();page.get_by_label('Selecionar Porção teste',exact=True).first.check();page.get_by_label('Valor de Porção teste',exact=True).first.fill('30')
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('30.00')
  page.get_by_label('Observação do pagamento parcial (opcional)',exact=True).fill('Parte da porção')
  page.get_by_role('button',name='Pix',exact=False).click();page.get_by_role('button',name='Receber',exact=True).click()
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('130.00');page.locator('.rt-payment-history').get_by_text('Parte da porção',exact=True).wait_for()
  page.get_by_role('button',name='Estornar com autorização',exact=True).click()
  page.get_by_label('Motivo do estorno',exact=True).fill('Trocar forma');page.get_by_label('Usuário ou e-mail do proprietário',exact=True).fill('teste');page.get_by_label('Senha do proprietário',exact=True).fill('somente-local');page.get_by_role('button',name='Autorizar e estornar',exact=True).click()
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('160.00')
  for width in [1366,820,390]:
   page.set_viewport_size({'width':width,'height':900});page.get_by_role('button',name='Receber',exact=True).scroll_into_view_if_needed();assert page.get_by_role('button',name='Receber',exact=True).is_visible()
  page.get_by_role('button',name='Cartão de Débito',exact=False).click();page.get_by_role('button',name='Receber',exact=True).click();page.wait_for_function('!!window.lastFiscal')
  assert rpc('detalhe',{'id':sid})['estado']=='concluida'
  assert sql(f"SELECT count(*) FROM public.vendas WHERE empresa_id={q(e)};")=='1'
  # Reabre a própria venda pelo estorno e cancela um produto na tela real.
  page.get_by_role('button',name='Histórico de vendas',exact=True).click()
  page.get_by_role('button',name='Detalhes',exact=True).first.click()
  expect(page.get_by_role('button',name='Reimprimir comprovante',exact=True)).to_be_visible()
  page.get_by_role('button',name='Pagamentos e estornos',exact=True).click()
  page.get_by_role('button',name='Estornar com autorização',exact=True).click()
  page.get_by_label('Motivo do estorno',exact=True).fill('Retornar para corrigir produtos')
  page.get_by_label('Usuário ou e-mail do proprietário',exact=True).fill('teste')
  page.get_by_label('Senha do proprietário',exact=True).fill('somente-local')
  page.get_by_role('button',name='Autorizar e estornar',exact=True).click()
  page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True).last.wait_for()
  page.once('dialog',lambda dialog:dialog.accept())
  page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True).last.click()
  expect(page.locator('.rt-order-lines').get_by_role('button',name='Cancelar',exact=True)).to_have_count(1)
  expect(page.get_by_label('Valor a receber (R$)',exact=True)).to_have_value('105.00')
  page.evaluate('window.lastFiscal=null')
  page.get_by_role('button',name='Receber',exact=True).click();page.wait_for_function('!!window.lastFiscal')
  assert sql(f"SELECT count(*) FROM public.vendas WHERE empresa_id={q(e)};")=='1'
  page.get_by_role('button',name='Caixa',exact=True).click()
  page.get_by_role('button',name='Fechar caixa',exact=True).wait_for()
  page.once('dialog',lambda dialog:dialog.accept())
  page.get_by_role('button',name='Fechar caixa',exact=True).click()
  page.get_by_role('button',name='Abrir caixa',exact=True).wait_for()
  assert rpc('caixa_dados')['caixa'] is None
  assert not errors,errors
  browser.close();print('PASS: tela real com ajustes, parcial por produto, observação, estorno autorizado, saldo, três larguras e quitação no PostgreSQL local')
finally:server.shutdown()
