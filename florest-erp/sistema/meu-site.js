const money=n=>Number(n).toLocaleString('pt-BR',{style:'currency',currency:'BRL'})
const esc=s=>String(s??'').replace(/[&<>"']/g,c=>'&#'+c.charCodeAt(0)+';')
const img=s=>/^https:\/\//i.test(s)?esc(s):''
const color=s=>/^#[a-f0-9]{6}$/i.test(s)?s:'#135c50'
const style=`<style>
[hidden]{display:none!important}*{box-sizing:border-box} :host{display:block;font:15px/1.5 system-ui;color:#162d42;--c:#103153}
h1,h2,h3,p{margin:0 0 12px}h1{font-size:29px;line-height:1.15}h2{font-size:20px}
section,article,dialog{background:white;border:1px solid #dce4ec;padding:20px;border-radius:15px;margin:12px 0}
dialog{margin:auto;width:min(92vw,530px);max-height:88vh;color:inherit}dialog::backdrop{background:#0a223988}
button,a,input,select,textarea{font:inherit}button,a.btn{display:inline-block;font-weight:650;border:none;padding:11px 15px;border-radius:9px;color:#fff;background:var(--c);cursor:pointer;text-decoration:none}
a{color:var(--c)}button:disabled{opacity:.55}button.alt{color:#143151;background:#eaf0f5}button.on{background:#ffce26;color:#122c46}
input,select,textarea{border:1px solid #c9d5e1;border-radius:8px;padding:10px;min-width:0;width:100%;color:#172d40;background:white}input[type=checkbox]{width:18px;height:18px;vertical-align:middle;accent-color:var(--c)}input[type=color]{height:45px;padding:4px}
label{display:block;font-weight:600;font-size:14px;margin:7px 0}small{display:block;color:#51687b;margin:6px 0}
.row{display:flex;gap:10px;align-items:center;flex-wrap:wrap}.spread{justify-content:space-between}.grid{display:grid;gap:14px;grid-template-columns:repeat(auto-fit,minmax(min(100%,260px),1fr))}
.item{padding:12px 0;border-bottom:1px solid #e4e9ee}.item label{flex:1;min-width:180px}
nav{padding:12px 0;position:sticky;top:0;background:white;z-index:2}main{max-width:1180px;margin:auto;padding:0 4% 50px}
.hero{background:var(--c);color:white;border:none;padding:clamp(24px,5vw,68px);overflow:hidden;position:relative;isolation:isolate}
.hero img{position:absolute;inset:0;width:100%;height:100%;object-fit:cover;z-index:-2}
.hero:after{content:"";position:absolute;inset:0;background:linear-gradient(90deg,#001712a8,#00171230);z-index:-1}
.hero h1{font-size:clamp(30px,5vw,60px);max-width:680px;letter-spacing:-.035em}.hero p{max-width:600px}
article{display:flex;flex-direction:column;margin:0;gap:8px;overflow-wrap:anywhere}article img{width:100%;height:205px;object-fit:contain}article strong{font-size:21px;margin-top:auto}
.notice{color:#8c3215;font-weight:600;padding:8px 0;overflow-wrap:anywhere}.muted{color:#586e7d}.pill{background:#e6f3ef;color:#165947;padding:6px 12px;border-radius:30px;font-size:13px}
</style>`
const field=(key,title,value='',type='text')=>'<label>'+title+'<input name="'+key+'" type="'+type+'" value="'+esc(value)+'"></label>'
const box=(key,title,value)=>'<label><input type="checkbox" name="'+key+'" '+(value?'checked':'')+'> '+title+'</label>'
const addr=s=>new URL('loja.html?loja='+encodeURIComponent(s),location.href).href
export async function abrir(root,db){
 const host=document.createElement('div');root.replaceChildren(host)
 const dom=host.attachShadow({mode:'open'}), $=s=>dom.querySelector(s)
 dom.innerHTML=style+'<p>Carregando Meu Site…</p>'
 async function rpc(acao,d={}){const {data,error}=await db.rpc('vitrine_admin',{acao,d});if(error)throw Error(error.message);return data}
 let state=await rpc('abrir'),c={nome:state.nome,cor:'#155346',retirada:true,itens:[],...state.config}
 const selected=new Map(c.itens.map(i=>[i.id,i])),products=new Map(state.produtos.map(i=>[i.id,i]))
 dom.innerHTML=style+`<div class="row spread"><h1>Meu Site</h1><span class="pill" id="status"></span></div>
 <p id="link"></p><div class="row" id="tabs"></div><div class="notice" role="status"></div>
 <form><section><h2>Identidade e endereço</h2><div class="grid">
 ${field('nome','Nome da loja',c.nome)}${field('slug','Endereço da loja',c.slug)}${field('cor','Cor principal',c.cor,'color')}</div>
 <small id="url"></small><div class="grid">${field('logo','Link do logotipo (HTTPS)',c.logo,'url')}${field('banner','Link da imagem de capa (HTTPS)',c.banner,'url')}</div>
 ${field('titulo','Título da capa',c.titulo)}${field('chamada','Chamada ou promoção',c.chamada)}
 <label>Sobre a loja<textarea name="sobre" rows="4">${esc(c.sobre)}</textarea></label>
 <h2>Atendimento</h2><div class="grid">${field('telefone','WhatsApp com DDD',c.telefone)}${field('instagram','Instagram (@perfil)',c.instagram)}${field('horario','Horário de atendimento',c.horario)}${field('endereco','Endereço público',c.endereco)}</div>
 <div class="row">${box('retirada','Aceitar retirada',c.retirada)}${box('entrega','Aceitar entrega sob consulta',c.entrega)}</div>
 <small>Pedidos sujeitos a confirmação. Frete e pagamento são combinados com o comprador.</small></section>
 <section hidden><h2>Catálogo do ERP</h2><p id="count"></p><input id="busca" placeholder="Buscar por nome ou código">
 ${box('apenas','Mostrar só os selecionados',false)}<div id="lista"></div><div class="row" id="pags"></div></section>
 </form><section hidden id="orders"></section><div id="actions" class="row"><button class="alt" id="save">Salvar alterações</button><button id="preview" class="alt">Prévia</button><button id="publish">Publicar site</button><button class="alt" id="pause">Tirar do ar</button></div><div id="show"></div>`
 const msg=t=>{$('.notice').textContent=t;$('.notice').scrollIntoView({block:'nearest'})}
 const form=$('form'), fields=form.elements
 form.onsubmit=e=>e.preventDefault()
 function config(){return {...Object.fromEntries([...new FormData(form)].filter(([k])=>!["apenas","produto","categoria","foto","descricao","destaque"].includes(k))),retirada:fields.retirada.checked,entrega:fields.entrega.checked,itens:[...selected.values()]}}
 function status(){
 $('#status').textContent=state.online?'Publicado':'Ainda não publicado'
 $('#pause').hidden=!state.online
 $('#link').innerHTML=state.online?'<a target="_blank" rel="noopener" href="'+addr(state.online)+'">Abrir site publicado ↗</a>':'Selecione os produtos e publique quando quiser.'
 }
 fields.slug.placeholder='minha-loja'
 fields.slug.oninput=()=>{$('#url').textContent=addr(fields.slug.value||'minha-loja')}
 fields.slug.oninput();status()
 let pg=0
 function count(){$('#count').textContent=selected.size+' selecionados de '+products.size+' ativos. Preços vêm do cadastro de produtos.'}
 function list(){
 count();const q=$('#busca').value.toLowerCase()
 const rows=[...products.values()].filter(p=>(!fields.apenas.checked||selected.has(p.id))&&(p.nome+' '+p.codigo).toLowerCase().includes(q))
 const area=$('#lista');area.replaceChildren()
 for(const id of selected.keys())if(!products.has(id)){const b=document.createElement('button');b.type='button';b.textContent='Remover item inativo '+id.slice(0,6);b.onclick=()=>{selected.delete(id);list()};area.append(b)}
 for(const p of rows.slice(pg*16,pg*16+16)){
 const row=document.createElement('div');row.className='item'
 const i=selected.get(p.id)||{id:p.id,categoria:p.categoria||''}
 row.innerHTML='<div class="row spread">'+box('produto',esc(p.nome),selected.has(p.id))+'<b>'+money(p.preco)+'</b></div><div class="grid">'+field('categoria','Categoria',i.categoria)+field('foto','Link da foto (HTTPS)',i.foto)+field('descricao','Descrição',i.descricao)+box('destaque','Destaque',i.destaque)+'</div>'
 const check=row.querySelector('input'),extra=row.querySelector('.grid')
 extra.style.display=check.checked?'':'none'
 check.onchange=()=>{if(check.checked)selected.set(p.id,i);else selected.delete(p.id);count();extra.style.display=check.checked?'':'none'}
 extra.oninput=e=>i[e.target.name]=e.target.type==='checkbox'?e.target.checked:e.target.value
 area.append(row)
 }
 $('#pags').innerHTML='<button type="button" class="alt" id="prev">Anterior</button> '+(pg+1)+' / '+Math.max(1,Math.ceil(rows.length/16))+' <button type="button" class="alt" id="next">Próxima</button>'
 $('#prev').disabled=!pg;$('#next').disabled=pg*16+16>=rows.length
 for(const [id,d] of [['prev',-1],['next',1]])$('#'+id).onclick=()=>{pg+=d;list();$('#busca').scrollIntoView()}
 }
 $('#busca').oninput=fields.apenas.onchange=()=>{pg=0;list()};list()
 let page=0
 async function orders(){
 const target=$('#orders')
 target.innerHTML='<h2>Pedidos do site</h2><small>Confira disponibilidade e pagamento antes de lançar a venda no ERP. A mudança de situação não movimenta o estoque.</small>'
 try{
 const dados=await rpc('pedidos',{pagina:page})
 target.innerHTML+='<div class="row"><button id="back">Anterior</button><button id="refresh">Atualizar</button><button id="more">Próxima</button></div>'
 $('#back').disabled=!page;$('#more').disabled=dados.length<30
 $('#back').onclick=()=>{page--;orders()};$('#more').onclick=()=>{page++;orders()};$('#refresh').onclick=orders
 if(!dados.length)target.append('Nenhum pedido nesta página.')
 for(const o of dados){
 const d=o.dados,div=document.createElement('section')
 div.innerHTML='<b>#'+o.id.slice(0,8)+' · '+esc(d.nome)+' · '+money(d.total)+'</b><p>'+new Date(o.criado).toLocaleString('pt-BR')+' · '+esc(d.telefone)+' · '+esc(d.modo)+' '+esc(d.endereco)+'</p>'+d.itens.map(i=>esc(i.qtd+' × '+i.nome)+' · '+money(i.preco*i.qtd)).join('<br>')+'<p>'+esc(d.obs)+'</p><select>'+['Novo','Confirmado','Em separação','Concluído','Cancelado'].map(s=>'<option>'+s+'</option>').join('')+'</select>'
 const select=div.querySelector('select');select.value=o.estado
 select.onchange=async()=>{select.disabled=true;try{await rpc('estado',{id:o.id,estado:select.value});o.estado=select.value}catch(e){select.value=o.estado;msg(e.message)}finally{select.disabled=false}}
 target.append(div)
 }
 }catch(e){msg(e.message)}
 }
 ;['Configuração','Produtos','Pedidos'].forEach((label,i)=>{
 const b=document.createElement('button');b.textContent=label
 b.onclick=()=>{for(const [j,x] of [...$('#tabs').children].entries())x.className=i===j?'on':'alt'
 form.children[0].hidden=i!==0;form.children[1].hidden=i!==1;$('#orders').hidden=i!==2;$('#actions').hidden=i===2;$('#show').replaceChildren()
 if(i===2)orders()}
 $('#tabs').append(b)
 })
 $('#tabs button').click()
 for(const [id,acao] of [['save','salvar'],['publish','publicar'],['pause','pausar']])$('#'+id).onclick=async()=>{
 const cfg=config()
 if(acao!=='pausar'&&!/^[a-z0-9][a-z0-9-]{2,59}$/.test(cfg.slug))return msg('Endereço inválido. Use de 3 a 60 letras minúsculas, números e hífens.')
 if(acao!=='salvar'&&!confirm(acao==='pausar'?'Tirar o site do ar?':'Publicar '+cfg.nome+' com '+cfg.itens.length+' produtos em '+addr(cfg.slug)+'?'))return
 const buttons=$('#actions').querySelectorAll('button');buttons.forEach(b=>b.disabled=true)
 try{state=await rpc(acao,{config:cfg,versao:state.versao});status();msg(acao==='publicar'?'Site publicado.':acao==='salvar'?'Salvo. Clique em Publicar site para atualizar a loja pública.':'Site fora do ar.')}catch(e){msg(e.message)}finally{buttons.forEach(b=>b.disabled=false)}
 }
 $('#preview').onclick=()=>{
 const cfg=config();cfg.itens=cfg.itens.filter(i=>products.has(i.id)).map(i=>({...products.get(i.id),...i}))
 const area=$('#show');area.innerHTML='<h2>Prévia • pedidos desativados</h2><div></div>';vitrine(area.lastChild,cfg);area.scrollIntoView()
 }
}
export function vitrine(host,c,send){
 const dom=host.attachShadow({mode:'open'}),$=s=>dom.querySelector(s)
 const cart=new Map(),tel=String(c.telefone||'').replace(/\D/g,''),ig=(c.instagram||'').replace(/^@/,'')
 const cats=[...new Set(c.itens.map(i=>i.categoria).filter(Boolean))]
 const items=[...c.itens].sort((a,b)=>Number(!!b.destaque)-Number(!!a.destaque))
 dom.innerHTML=style+`<main style="--c:${color(c.cor)}"><nav class="row spread"><div class="row">${img(c.logo)?'<img height="42" alt="" src="'+img(c.logo)+'">':''}<b>${esc(c.nome)}</b></div><button id="bag">Carrinho</button></nav>
 <section class="hero">${img(c.banner)?'<img alt="" src="'+img(c.banner)+'">':''}<h1>${esc(c.titulo||c.nome)}</h1><p>${esc(c.chamada)}</p><button class="on" id="browse">Ver produtos ↓</button></section>
 <h2>Produtos</h2><div class="grid"><input id="q" placeholder="Buscar produtos" aria-label="Buscar produtos"><select aria-label="Categoria" id="cat"><option value="">Todas as categorias</option>${cats.map(x=>'<option>'+esc(x)+'</option>').join('')}</select></div><br><div class="grid" id="items"></div>
 <section><h2>${esc(c.nome)}</h2><p>${esc(c.sobre)}</p><p>${esc(c.horario)}</p><p>${esc(c.endereco)}</p><div class="row">${tel?'<a class="btn" href="https://wa.me/'+(tel.length<=11?'55':'')+tel+'">WhatsApp</a>':''}${/^[a-zA-Z0-9._]+$/.test(ig)?'<a href="https://instagram.com/'+ig+'">Instagram</a>':''}</div></section>
 <dialog><button class="alt" id="close">Voltar</button><h2>Seu pedido</h2><div id="lines"></div><form>${field('nome','Nome')}${field('telefone','Telefone com DDD','','tel')}<select name="modo">${c.retirada?'<option value="retirada">Retirada</option>':''}${c.entrega?'<option value="entrega">Entrega</option>':''}</select>${field('endereco','Endereço de entrega')}${field('obs','Observações')}<small>Pagamento, disponibilidade e eventual frete a combinar com a loja. Seus dados serão enviados à loja para atender ao pedido.</small><p class="notice"></p><button id="submit">Enviar pedido</button></form></dialog></main>`
 const dlg=$('dialog'),form=$('form'),f=form.elements
 let key=null
 function refresh(){
 const total=[...cart].reduce((s,[i,n])=>s+i.preco*n,0)
 $('#bag').textContent='Carrinho · '+money(total)
 $('#lines').replaceChildren()
 for(const [i,n] of cart){
 const row=document.createElement('div');row.className='item'
 row.innerHTML=esc(i.nome)+'<div class="row"><button>−</button>'+n+'<button>+</button>'+money(n*i.preco)+'</div>'
 row.querySelectorAll('button').forEach((b,j)=>b.onclick=()=>{key=null;if(!j&&n===1)cart.delete(i);else cart.set(i,Math.min(99,n+(j?1:-1)));refresh()})
 $('#lines').append(row)
 }
 $('#lines').append(cart.size?'Subtotal '+money(total):'Seu carrinho está vazio.')
 form.hidden=!cart.size;$('#submit').disabled=!send
 }
 function render(){
 const area=$('#items');area.replaceChildren()
 for(const i of items.filter(i=>(!$('#cat').value||i.categoria===$('#cat').value)&&i.nome.toLowerCase().includes($('#q').value.toLowerCase()))){
 const a=document.createElement('article')
 a.innerHTML=(img(i.foto)?'<img loading="lazy" referrerpolicy="no-referrer" alt="" src="'+img(i.foto)+'">':'')+'<small>'+esc(i.categoria||c.nome)+(i.destaque?' · Destaque':'')+'</small><h3>'+esc(i.nome)+'</h3>'+esc(i.descricao)+'<strong>'+money(i.preco)+'</strong><button>Adicionar ao carrinho</button>'
 const b=a.querySelector('button');b.onclick=()=>{key=null;cart.set(i,Math.min(99,(cart.get(i)||0)+1));refresh();b.textContent='Adicionado ✓';setTimeout(()=>b.textContent='Adicionar ao carrinho',1200)}
 area.append(a)
 }
 if(!area.children.length)area.textContent='Nenhum produto encontrado.'
 }
 $('#q').oninput=$('#cat').onchange=render;$('#browse').onclick=()=>$('#q').focus()
 $('#close').onclick=()=>dlg.close();$('#bag').onclick=()=>{refresh();dlg.showModal()}
 f.modo.onchange=()=>{f.endereco.parentNode.hidden=f.modo.value!=='entrega'};f.modo.onchange()
 form.onsubmit=async ev=>{
 ev.preventDefault();if(!send||!cart.size)return
 const data=Object.fromEntries(new FormData(form));data.telefone=data.telefone.replace(/\D/g,'')
 if(data.modo==='retirada')data.endereco=''
 key??=crypto.randomUUID();$('#submit').disabled=true
 try{
 const result=await send({...data,chave:key,itens:[...cart].map(([i,qtd])=>({id:i.id,qtd,preco:i.preco}))})
 cart.clear();key=null;form.reset();f.modo.onchange();refresh();$('#lines').textContent='Pedido recebido! Código #'+result.id.slice(0,8)+'. Aguarde a confirmação da loja.'
 }catch(e){$('.notice').textContent=e.message;$('#submit').disabled=false}
 }
 render();refresh()
}
