const $=id=>document.getElementById(id),q=s=>document.querySelector(s),all=s=>[...document.querySelectorAll(s)];
const brl=v=>v.toLocaleString('pt-BR',{style:'currency',currency:'BRL'}),icon=k=>'<span class="demo-icon">'+icons[k]+'</span>';
const products=[['Café espresso','coffee',7,85,56],['Croissant','croissant',12,7,43],['Sanduíche natural','sandwich',16,42,31],['Suco de laranja','cup-soda',9,28,27],['Fatia de bolo','cake-slice',14,6,18],['Cookie de chocolate','cookie',8,32,15],['Pizza individual','pizza',20,22,11],['Chopp Individual','cup-soda',12,65,9]];
const nav=[['inicio','Visão geral','layout-dashboard'],['clientes','Clientes','users'],['produtos','Produtos','package'],['estoque','Estoque','warehouse'],['pdv','PDV / Vendas','shopping-cart'],['express','Express','monitor'],['notas','Notas de Entrada','file-text'],['financeiro','Financeiro','wallet'],['relatorios','Relatórios','chart-no-axes-combined']];
const main=q('.main'),cart=new Map();
const rows=a=>a.map(r=>'<tr>'+r.map(v=>'<td>'+v+'</td>').join('')+'</tr>').join('');
const table=(h,a)=>'<div class="table-card"><table><thead><tr>'+h.map(x=>'<th>'+x+'</th>').join('')+'</tr></thead><tbody>'+rows(a)+'</tbody></table></div>';
const title=(t,s,b='')=>'<div class="demo-title"><div><h2>'+t+'</h2><p>'+s+'</p></div>'+b+'</div>';
const btn=(t,f)=>'<button class="btn-accent" onclick="'+f+'">'+t+'</button>';
const total=products.reduce((s,p)=>s+p[2]*p[4],0);
const date=new Date().toLocaleDateString('pt-BR',{day:'numeric',month:'long',year:'numeric'});
let timer;
function toast(t='Prévia visual • Nenhuma alteração real será feita.'){
 clearTimeout(timer);$('demo-toast').hidden=false;$('demo-toast').textContent=t;timer=setTimeout(()=>$('demo-toast').hidden=true,2600);
}
document.body.insertAdjacentHTML('beforeend','<div id="demo-toast" hidden role="status"></div>');
q('.sidebar-nav').innerHTML='<div class="nav-group-label">Gestão</div>'+nav.map(([id,n,k],i)=>(i===4?'<div class="nav-group-label">Operação</div>':'')+'<div tabindex="0" role="button" class="nav-item enabled" data-view="'+id+'"><span class="nav-icon-badge">'+icons[k]+'</span>'+n+'</div>').join('');
for(const [id] of nav)if(!$('view-'+id))main.insertAdjacentHTML('beforeend','<div class="hidden" id="view-'+id+'"></div>');
q('.topbar .tema-switch').insertAdjacentHTML('beforebegin','<span class="demo-pill">Prévia · Dados fictícios</span>');
for(const id of ['topbar-empresa','topbar-empresa-mini'])$(id).textContent='Café Florest';
$('topbar-email').textContent='Ambiente de teste';
for(const id of ['sidebar-avatar-inicial','topbar-avatar-inicial'])$(id).textContent='C';
function menu(aberto){q('.sidebar').classList.toggle('aberta',aberto);$('sidebar-overlay').classList.toggle('hidden',!aberto)}
$('btn-menu-mobile').onclick=()=>menu(true);
$('sidebar-overlay').onclick=()=>menu(false);
function go(id){
 menu(false);
 $('auth-screen').classList.toggle('hidden',!!id);$('app-screen').classList.toggle('hidden',!id);
 for(const [key] of nav)$('view-'+key).classList.toggle('hidden',id!==key);
 all('.nav-item').forEach(n=>n.classList.toggle('active',n.dataset.view===id));
 if(['pdv','express'].includes(id))sale(id);
 scrollTo(0,0);
}
all('.nav-item').forEach(n=>{n.onclick=()=>go(n.dataset.view);n.onkeydown=e=>{if(e.key==='Enter')n.click()}});
$('btn-logout').onclick=()=>go('');
$('auth-card-titulo').textContent='Acesse o Florest ERP';
$('auth-card-subtitulo').textContent='Prévia com dados fictícios. Não é preciso fazer login.';
all('#auth-screen input').forEach(i=>{i.readOnly=true;i.required=false});
$('login-erp-empresa').value='contato@cafeflorest.example';
$('login-erp-usuario').value='Administrador';
$('login-erp-senha').value='demonstracao';
$('btn-login-erp').textContent='Explorar o sistema →';
$('form-login-erp').onsubmit=e=>{e.preventDefault();go('inicio')};
$('view-inicio').innerHTML=title('Visão geral','Café Florest · '+date,btn('+ Nova venda',"go('pdv')"))+
 '<div class="demo-stats">'+[['Vendas de hoje',brl(total),'trending-up','54 vendas concluídas'],['Ticket médio',brl(total/54),'receipt-text','Valor médio por venda'],['Saldo do dia',brl(total-438),'wallet','Despesas de R$ 438,00']].map(([t,v,k,s])=>'<div class="fl-card"><div class="demo-row"><b>'+t+'</b>'+icon(k)+'</div><strong>'+v+'</strong><p class="demo-note">'+s+'</p></div>').join('')+'</div>'+
 '<div class="demo-grid"><div class="fl-card"><div class="demo-row"><h3>Vendas da semana</h3><span class="demo-pill">Últimos 7 dias</span></div><div class="demo-bars">'+[1050,1410,860,1530,1120,1750,total].map((v,i)=>{let d=new Date();d.setDate(d.getDate()-6+i);return '<div title="'+brl(v)+'" style="height:'+v/24+'%"><small>'+(i===6?'Hoje':d.toLocaleDateString('pt-BR',{weekday:'short'}))+'</small></div>'}).join('')+'</div><p class="demo-note">Total da semana · <b>'+brl(7720+total)+'</b></p></div>'+
 '<div class="fl-card"><h3>Mais vendidos hoje</h3>'+products.slice(0,4).map(([n,k,,,v])=>'<div class="demo-line">'+icon(k)+'<b>'+n+'</b>'+v+' un.</div>').join('')+'<button class="link-btn" onclick="go(\'relatorios\')">Ver relatório →</button></div></div>'+
 '<div class="fl-card demo-row" style="margin-top:18px;flex-wrap:wrap"><div><b>2 produtos com estoque baixo</b><p class="demo-note">Croissant e fatia de bolo</p></div><button class="fl-btn" onclick="go(\'estoque\')">Conferir estoque →</button></div>';
$('tabela-produtos-body').innerHTML=rows(products.map(([n,k,v,s],i)=>['00'+(i+1),'<b>'+n+'</b>','—','UN',brl(v),brl(v*.45),s,'']));
$('tabela-estoque-body').innerHTML=rows(products.map(([n,k,v,s])=>[n,s,10,s<10?'<b style="color:var(--fl-danger)">Baixo</b>':'<span class="demo-pill">Normal</span>','']));
$('tabela-clientes-body').innerHTML=rows(['Ana Costa','Bruno Castro','Clara Reis','Daniel Silva'].map((n,i)=>[n,'—',n.split(' ')[0].toLowerCase()+'@example.com','Uberlândia','']));
for(const key of ['cliente','estoque','produto']){
 const input=$('busca-'+key);
 input.oninput=()=>all('#view-'+(key==='estoque'?key:key+'s')+' tbody tr').forEach((tr,i)=>tr.hidden=!tr.textContent.toLowerCase().includes(input.value.toLowerCase())||(key==='estoque'&&$('estoque-so-baixo').checked&&products[i][3]>=10));
}
$('estoque-so-baixo').onchange=$('busca-estoque').oninput;
$('view-notas').innerHTML=title('Notas de Entrada','Compras e movimentações de estoque',btn('+ Entrada manual','toast()'))+table(['Data','Fornecedor','Valor','Situação'],[['Hoje','Café da Serra',brl(350),'Confirmada'],['Ontem','Padaria Central',brl(88),'Confirmada']]);
function finance(period='hoje'){
 const m={hoje:1,semana:5,mes:20}[period];
 $('fin-entradas').textContent=brl(total*m);$('fin-despesas').textContent=brl(438*m);$('fin-saldo').textContent=brl((total-438)*m);
 $('tabela-financeiro-body').innerHTML=rows([['Período','Vendas da loja','Entrada',brl(total*m),''],['Período','Compras de mercadorias','Saída',brl(438*m),'']]);
 all('.period-tab-btn').forEach(b=>b.classList.toggle('active',b.dataset.periodo===period));
}
finance();all('.period-tab-btn').forEach(b=>b.onclick=()=>finance(b.dataset.periodo));
$('view-relatorios').innerHTML=title('Vendas por produto','Hoje · '+date)+'<div class="field"><label>Produto</label><select id="demo-product"><option value="">Todos os produtos</option>'+products.map(([n],i)=>'<option value="'+i+'">'+n+'</option>').join('')+'</select></div><div id="demo-report"></div>';
$('demo-product').onchange=()=>{$('demo-report').innerHTML=table(['Produto','Quantidade vendida','Valor total'],products.filter((p,i)=>!$('demo-product').value||i===+$('demo-product').value).map(([n,k,v,s,q])=>[n,q,brl(v*q)]))};
$('demo-product').onchange();
function sale(id){
 let sum=0;
 const lines=[...cart].map(([i,n])=>{sum+=products[i][2]*n;return '<div class="demo-line"><b>'+n+' × '+products[i][0]+'</b>'+brl(products[i][2]*n)+'<button class="link-btn" data-minus="'+i+'">−</button></div>'}).join('');
 const view=$('view-'+id);
 view.innerHTML=title(id==='pdv'?'Frente de caixa':'Express','Venda simulada · Sem movimentação de estoque')+'<div class="demo-grid"><section class="fl-card"><h3>Adicionar produtos</h3><div class="demo-items">'+products.map(([n,k,p],i)=>'<button class="fl-card" data-add="'+i+'">'+icon(k)+'<b>'+n+'</b>'+brl(p)+'</button>').join('')+'</div></section><section class="fl-card"><h3>Pedido atual</h3>'+(lines||'<p class="demo-note">Selecione um produto para começar.</p>')+'<h2>Total '+brl(sum)+'</h2><button class="fl-btn primary" data-finish '+(!sum?'disabled':'')+'>Simular pagamento</button></section></div>';
 view.onclick=e=>{
 const b=e.target.closest('button');if(!b)return;
 const i=Number(b.dataset.add??b.dataset.minus);
 if(b.hasAttribute('data-finish')){cart.clear();toast('Simulação concluída. Nenhuma venda foi registrada.')}
 else{const n=(cart.get(i)||0)+(b.hasAttribute('data-add')?1:-1);if(n>0)cart.set(i,n);else cart.delete(i)}
 sale(id)};
}
all('.main button').forEach(b=>{if(!b.onclick&&!b.classList.contains('tema-switch'))b.onclick=()=>toast()});
go('');
