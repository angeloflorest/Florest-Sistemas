"""Interface real + PostgreSQL local, sem acessar clientes/serviços de produção.
Requer fixtures.sql e migração Express aplicados no banco indicado.
"""
import json
import mimetypes
import os
from pathlib import Path
import re
import subprocess
import threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from playwright.sync_api import sync_playwright, expect

ROOT = Path(__file__).resolve().parents[2]
CONTAINER = os.environ.get('EXPRESS_TEST_CONTAINER', 'florest-express-test')
DATABASE = os.environ.get('EXPRESS_TEST_DATABASE', 'express4')
UID = 'a0000000-0000-4000-8000-000000000001'
REQUESTS = []

def quote(value):
    return "'" + str(value).replace("'", "''") + "'"

def sql(source):
    result = subprocess.run(['docker', 'exec', '-i', CONTAINER, 'psql', '-U', 'postgres', '-d', DATABASE, '-qAt', '-v', 'ON_ERROR_STOP=1'], input=source, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.strip())
    return result.stdout.strip()

def rpc(action, data=None, key=None):
    return json.loads(sql(f"SET request.jwt.claim.sub={quote(UID)}; SELECT public.express_rpc({quote(action)},{quote(json.dumps(data or {}))}::jsonb,{quote(key) + '::uuid' if key else 'NULL'});"))

class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def do_GET(self):
        if self.path == '/test':
            page = '''<meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><link rel="stylesheet" href="/express.css"><style>body{font:14px system-ui;background:#f3f6fa;margin:18px}.hidden{display:none!important}button,input,select{font:inherit}</style><main id="view-express"></main><script type="module">
import {criarExpress} from '/express.js';
const supabase={rpc:async(name,params)=>{const r=await fetch('/rpc',{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(params)});return r.json();}};
window.app=criarExpress({supabase,acessoAtual:()=>({userId:'a0000000-0000-4000-8000-000000000001'}),perguntarCupom:r=>{window.lastFiscal=r},prepararTaxas:async p=>p,abrirProdutos:()=>{},abrirFiscal:()=>{},abrirFinanceiro:()=>{},abrirImpressoras:()=>{}});await Promise.all([app.start(),app.start()]);window.ready=true;
</script>'''
            content = page.encode(); mime = 'text/html; charset=utf-8'
        else:
            name = self.path.split('?')[0].lstrip('/')
            if name not in ['express.js', 'express-core.js', 'express.css']:
                self.send_error(404); return
            content = (ROOT / 'florest-erp/sistema' / name).read_bytes()
            mime = mimetypes.guess_type(name)[0] or 'text/plain'
        self.send_response(200); self.send_header('Content-Type', mime); self.end_headers(); self.wfile.write(content)

    def do_POST(self):
        try:
            data = json.loads(self.rfile.read(int(self.headers['Content-Length'])))
            REQUESTS.append(data['p_acao'])
            result = {'data': rpc(data['p_acao'], data.get('p_dados'), data.get('p_chave')), 'error': None}
        except Exception as error:
            result = {'data': None, 'error': {'message': str(error), 'code': 'P0001'}}
        self.send_response(200); self.send_header('Content-Type', 'application/json'); self.end_headers()
        try:
            self.wfile.write(json.dumps(result).encode())
        except BrokenPipeError:
            pass

recipe = {'produto_id': 'b0000000-0000-4000-8000-000000000001', 'tipo': 'prato', 'versao': 0,
          'componentes': [{'produto_id': 'b0000000-0000-4000-8000-000000000002', 'consumo': 0.1, 'padrao': 1, 'minimo': 0, 'maximo': 2}, {'produto_id': 'b0000000-0000-4000-8000-000000000003', 'consumo': 0.1, 'padrao': 1, 'minimo': 0, 'maximo': 1}],
          'acrescimos': [{'produto_id': 'b0000000-0000-4000-8000-000000000004', 'consumo': 1, 'preco': 3, 'maximo': 3}]}
import uuid
recipe['versao'] = rpc('produto', {'id': recipe['produto_id']})['versao']
rpc('produto_salvar', recipe, str(uuid.uuid4()))
initial_received = rpc('caixa')['resumo']['total_recebido']
server = ThreadingHTTPServer(('127.0.0.1', 3017), Handler)
threading.Thread(target=server.serve_forever, daemon=True).start()
try:
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(executable_path='/usr/bin/chromium', headless=True, args=['--no-sandbox'])
        page = browser.new_page(viewport={'width': 1280, 'height': 900})
        errors = []
        page.on('pageerror', lambda error: errors.append(str(error)))
        page.on('dialog', lambda dialog: dialog.accept())
        page.goto('http://127.0.0.1:3017/test'); page.wait_for_function('window.ready === true')
        assert page.locator('.ex-product').count() == 0
        before = len(REQUESTS)
        page.wait_for_timeout(11500)
        assert len(REQUESTS) == before, 'Tela parada fez consultas automáticas'
        page.get_by_role('button', name=re.compile('^Novo atendimento')).click()
        assert page.locator('.ex-product').count() == 0
        opening_password = page.locator('.ex-cart .ex-password').inner_text()
        assert opening_password.startswith('Senha ')
        page.get_by_label('Buscar produto · F4', exact=True).fill('Prato')
        page.get_by_role('button', name=re.compile('^Prato feito')).click()
        page.get_by_role('button', name='Diminuir Feijão').click()
        page.get_by_role('button', name='Aumentar Ovo').click()
        page.get_by_role('button', name='Adicionar e receber', exact=True).click()
        assert page.get_by_label('Forma de recebimento',exact=True).count() == 0
        assert page.locator('input[type=date]').count() == 0
        page.get_by_label('Valor a receber agora (R$)',exact=True).fill('10')
        page.get_by_role('button',name='DINHEIRO',exact=True).click()
        expect(page.locator('.bar-saldo-resumo-item').filter(has_text='Já pago').locator('strong')).to_have_text('R$ 10,00')
        page.get_by_role('button',name='PIX',exact=True).click()
        page.get_by_role('button',name='Sim, emitir cupom fiscal',exact=True).wait_for()
        assert page.evaluate('!window.lastFiscal')
        page.get_by_role('button',name='Sim, emitir cupom fiscal',exact=True).click()
        page.wait_for_function('!!window.lastFiscal')
        assert 'SENHA' in page.evaluate('window.lastFiscal.detalhe')
        page.evaluate('window.lastFiscal.aoFechar()')
        page.get_by_text('Pagamento registrado',exact=True).wait_for()
        assert page.locator('.ex-completed-password').inner_text() == opening_password.upper()
        page.get_by_role('button',name='Voltar aos atendimentos',exact=True).click()
        assert page.locator('.ex-order-password strong').count() == 1
        card = page.locator('.ex-ticket').first
        card.get_by_role('button',name='Detalhes',exact=True).click()
        assert page.locator('.ex-cart-line button').count() == 0
        page.get_by_role('button',name='Voltar aos atendimentos',exact=True).click()
        page.get_by_role('button', name='Entregue', exact=True).click()
        page.get_by_text('Nenhum atendimento pendente.', exact=True).wait_for()
        assert page.locator('.ex-order-password strong').count() == 0
        page.get_by_role('button', name='Mesas', exact=True).click()
        expect(page.get_by_role('button', name=re.compile('^Mesa '))).to_have_count(20)
        page.get_by_role('button', name='Pedidos', exact=True).click()
        page.get_by_role('button', name='Novo pedido', exact=True).wait_for()
        page.get_by_role('button', name='Caixa', exact=True).click()
        expected_money = f'{initial_received + 33:,.2f}'.replace(',', 'X').replace('.', ',').replace('X', '.')
        page.get_by_text('Recebido: R$ ' + expected_money, exact=True).wait_for()
        page.get_by_role('button', name='Histórico', exact=True).click()
        page.get_by_role('button', name='Detalhes', exact=True).first.click()
        assert page.get_by_role('button',name='Cancelar venda',exact=True).count() == 0
        page.get_by_role('button', name='Reimprimir comprovante', exact=True).click()
        frame = page.frame_locator('iframe.ex-receipt-preview')
        expect(frame.locator('.senha strong')).to_have_count(2)
        assert frame.locator('.senha strong').first.inner_text().isdigit()
        assert 'Feijão' not in frame.locator('body').inner_text()
        page.get_by_role('button', name=re.compile('^Fechar')).click()
        page.get_by_role('button', name='Configurações', exact=True).click()
        page.get_by_role('button', name='Salvar', exact=True).wait_for()
        for width in [1280, 768, 390]:
            page.set_viewport_size({'width': width, 'height': 900})
            page.get_by_role('button', name='Atendimentos', exact=True).click()
            page.get_by_role('button', name='Novo atendimento', exact=False).wait_for()
            assert page.evaluate('document.documentElement.scrollWidth <= window.innerWidth + 1'), f'Overflow at {width}'
        assert not errors, errors
        browser.close()
        print('Browser: prato personalizado, Pix, senha, entrega, caixa, histórico, reimpressão, mesas e três larguras aprovados.')
finally:
    server.shutdown()
