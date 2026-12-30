"""Valida a aba NFC-e e navegação da pesquisa, sem consultar ou emitir nota real."""
import re, subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
base=Path(__file__).resolve().parents[1]
html=(base/'index.html').read_text(encoding='utf-8')
fonte=subprocess.check_output(['node','-e',"process.stdout.write(require('./erp-fonte.cjs').lerFonteErp())"], cwd=base, text=True)
a=html.index('    <div id="view-fiscal"');b=html.index('    <div id="view-',a+10)
pane=html[a:b].replace('id="view-fiscal" class="hidden"','id="view-fiscal"')
def source(name):
 start=re.search(r'(?:async )?function '+name+r'\(',fonte).start();end=re.search(r'^}\s*$',fonte[start:],re.M).end();return fonte[start:start+end]
with sync_playwright() as p:
 browser=p.chromium.launch(executable_path='/usr/bin/chromium',headless=True,args=['--no-sandbox'])
 page=browser.new_page(viewport={'width':1366,'height':768});errors=[];page.on('pageerror',lambda e:errors.append(str(e)))
 page.set_content('<style>.hidden{display:none!important}button,input{padding:10px} .fcp-tabs{display:flex;gap:10px}</style>'+pane)
 page.add_script_tag(content="const $=id=>document.getElementById(id),FCP={aba:'nfce'};let nfe55Painel=null;function fcpAbrir(){}function ctgAbrirAba(){}function xmlcAbrir(){}function nfe55Abrir(){} async function buscarVendaFiscal(){window.numeroBuscado=$('fiscal-busca-numero').value;}"+source('fcpTrocarAba')+source('fiscalAbrirVendaDaLista')+"$('fiscal-aba-btn-nfce').onclick=()=>fcpTrocarAba('nfce');$('fiscal-aba-btn-docs').onclick=()=>fcpTrocarAba('docs');")
 assert page.get_by_label('Número da venda para cupom fiscal',exact=True).is_visible()
 assert page.get_by_role('button',name='Buscar venda',exact=True).is_visible()
 page.get_by_role('tab',name='Documentos fiscais',exact=True).click()
 assert not page.get_by_label('Número da venda para cupom fiscal',exact=True).is_visible()
 page.evaluate('fiscalAbrirVendaDaLista(1323)')
 assert page.get_by_label('Número da venda para cupom fiscal',exact=True).is_visible()
 assert page.evaluate('window.numeroBuscado')=='1323'
 assert not errors,errors
 browser.close();print('PASS: aba NFC-e visível, busca acessível e pesquisa de documentos abre a venda na aba correta')
