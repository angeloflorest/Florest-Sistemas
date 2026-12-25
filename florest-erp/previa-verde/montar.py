# Gera uma prévia local sem inicializar o ERP, Supabase ou rotinas fiscais.
import base64,json,re,mimetypes
from pathlib import Path
base=Path(__file__).resolve().parent
root=base.parent/'sistema'
def load(f):return (root/f).read_text()
def url(f):
 return 'data:'+mimetypes.guess_type(f)[0]+';base64,'+base64.b64encode((root/f).read_bytes()).decode()
def trecho(a,b):
 i=s.index(a)
 return s[i:s.index(b,i)]
s=load('index.html')
page=trecho('<!DOCTYPE html>','<div id="banner-vencimento"')+trecho('<div id="view-clientes"','<div id="view-pdv"')+trecho('<div id="view-financeiro"','<!-- ===== FINANCEIRO > CONTAS A RECEBER')+'</div></div></div>'
page=re.sub(r'<script.*?</script>|<link .*?>|<!--.*?-->| on\w+="[^"]*"','',page,flags=re.S)
page=re.sub(r' style="background-image:url\(.*?;"','',page)
page=page.replace('assets/login/pdv-florest.webp','florest/marca/pdv.webp')
css='\n'.join(load('florest/'+f+'.css') for f in ('tema','acesso','interface')).replace('url("fontes/','url("florest/fontes/').replace('url("marca/','url("florest/marca/')
page=page.replace('</head>','<style>'+css+(base/'previa.css').read_text()+'</style></head>')
page=re.sub(r'florest/(?:marca|fontes)/[\w.-]+',lambda m:url(m[0]),page)
page=page.replace('<head>',"""<head><meta http-equiv="Content-Security-Policy" content="default-src 'none'; connect-src 'none'; img-src data:; font-src data:; style-src 'unsafe-inline'; script-src 'unsafe-inline'; form-action 'none'; base-uri 'none'">""").replace('Florest ERP | Florest Sistemas','Florest ERP • Prévia local')
icons={p.stem:p.read_text() for p in (root/'florest/icones').glob('*.svg')}
page+='<script>'+load('florest/interface.js')+'\nconst icons='+json.dumps(icons)+';\n'+(base/'previa.js').read_text()+'</script>'
for f in ['icones/LICENCA-Lucide.txt','fontes/OFL.txt']:page+='<!--'+load('florest/'+f).replace('--','—')+'-->'
assert 'supabase.co' not in page
Path('Florest-Previa.html').write_text(page+'</body></html>')
