// Rotisseria uses the current ERP session; no server credentials or independent product catalog.
export const ROTISSERIA_INTERVALO_MS = 60000;
export function quantidadeRotisseria(texto){
 const s=String(texto).trim(); if(!/^\d+(?:[.,]\d{1,4})?$/.test(s))throw Error('Informe uma quantidade positiva, com até quatro casas decimais.');
 const n=Number(s.replace(',','.'));if(!Number.isFinite(n)||n<=0||n>999999999)throw Error('Quantidade inválida.');return n;
}
export function comandaRotisseriaHtml(data,{largura=80}={}){
 const paper=Number(largura)===58?58:80;
 const esc=v=>String(v??'').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
 const money=v=>Number(v||0).toLocaleString('pt-BR',{style:'currency',currency:'BRL'});
 const number=v=>Number(v).toLocaleString('pt-BR',{maximumFractionDigits:4});
 const rows=data.itens.map(i=>i.descritivo?`<tr><td>${esc(i.nome)}</td></tr>`:`<tr><td><div>${esc(i.nome)}</div><div class="valores"><span>${i.quantidade==null?'':esc(number(i.quantidade))}${i.preco_unitario==null?'':' × '+esc(money(i.preco_unitario))}</span><strong>${esc(money(i.subtotal))}</strong></div></td></tr>`).join('');
 return `<!doctype html><html lang="pt-BR"><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'"><title>${data.origem==='cardapio'?'Pedido':'Comanda'} ${esc(data.numero_comanda)}</title><style>@page{size:${paper}mm 200mm;margin:0}html{background:#edf0f3}body{box-sizing:border-box;width:${paper}mm;padding:3mm;font:600 15.6px "Courier New",monospace;color:#000;background:#fff;margin:0 auto;overflow-wrap:anywhere}h1{font-size:22.1px;text-align:center}h2{font-size:18px}table{table-layout:fixed}.valores{display:flex;justify-content:space-between;gap:6px;font-size:14.3px;margin-top:4px}.valores strong{white-space:nowrap}@media print{html{background:#fff}body{margin:0}}table{width:100%;border-collapse:collapse}th,td{padding:5px 1px;border-bottom:1px solid #aaa;text-align:left}th:not(:first-child),td:not(:first-child){text-align:right}td:first-child{white-space:pre-line}tr{break-inside:avoid}thead{display:table-header-group}.totais{text-align:right;margin-top:16px}.nao-fiscal{margin-top:20px;font-weight:bold}</style></head><body><h1>${esc(data.empresa_nome||data.empresa)}</h1><h2>${data.origem==='cardapio'?'Pedido':'Comanda'} ${esc(data.numero_comanda)}</h2><p>${esc(data.data_hora)}</p><table><thead><tr><th>Produtos</th></tr></thead><tbody>${rows}</tbody></table><div class="totais"><p>Total consumido: ${esc(money(data.total))}</p><p>Total já pago: ${esc(money(data.ja_pago))}</p><p>Saldo pendente: ${esc(money(data.falta_pagar))}</p></div><p class="nao-fiscal">${data.recibo_quitado?'COMPROVANTE — NÃO É DOCUMENTO FISCAL':'CONFERÊNCIA DA COMANDA — NÃO É DOCUMENTO FISCAL'}</p></body></html>`;
}
export function ordenarAtendimentosRotisseria(rows){return [...rows].sort((a,b)=>Number(b.origem==='cardapio'||b.itens>0)-Number(a.origem==='cardapio'||a.itens>0)||a.numero-b.numero);}
const atendimentoRotisseria=a=>(a.origem==='cardapio'?'Pedido ':'Comanda ')+a.numero;
export function criarRotisseria({supabase,perguntarCupom,acessoAtual,emitirNFCe,mensagemFiscal,fiscalPermitido,abrirImpressoras,prepararTaxas,imprimirFiscal,contingenciaFiscal}){
 const root=document.getElementById('view-rotisseria');
 const st={ctx:null,area:'comandas',selected:null,detail:null,running:null,pending:false,channel:null,timer:null,debounce:null,recovery:null,recoveryDelay:8000,epoch:0,user:null,token:null,historyPage:0,openSeq:0,productSeq:0};
 const $=id=>document.getElementById(id), money=n=>Number(n).toLocaleString('pt-BR',{style:'currency',currency:'BRL'}), when=d=>new Date(d).toLocaleString('pt-BR');
 const el=(tag,text,cls)=>{const x=document.createElement(tag);if(text!==undefined)x.textContent=text;if(cls)x.className=cls;return x;};
 function notice(e,{status='error'}={}){
  const text=e?.message||String(e||'');
  const top=$('rt-dialog')?.open?$('rt-dialog'):$('rt-comanda-dialog')?.open?$('rt-comanda-dialog'):null;
  const rootBox=$('rt-msg');if(rootBox){rootBox.replaceChildren();rootBox.hidden=true;}
  document.querySelectorAll('#rt-dialog [data-rt-feedback],#rt-comanda-dialog [data-rt-feedback]').forEach(m=>m.remove());
  if(!text)return;
  const box=top?el('p'):rootBox;if(!box)return;
  if(top){box.dataset.rtFeedback='';top.append(box);}
  box.textContent=text;box.hidden=false;box.className=status==='error'?'rt-feedback-error':'rt-feedback-info';box.setAttribute('role',status==='error'?'alert':'status');
 }
 const btn=(text,fn,cls)=>{const b=el('button',text,cls);b.type='button';b.onclick=async()=>{if(b.disabled)return;b.disabled=true;try{await fn();}catch(e){notice(e);}finally{if(b.isConnected)b.disabled=b.dataset.sent==='true';}};return b;};
 const visible=()=>!document.hidden&&!root.classList.contains('hidden');
 function permitted(k){return !!st.ctx?.permissoes?.[k];}
 const readActions=new Set(['contexto','detalhe','buscar','clientes','catalogo_venda','config_dados','pagamentos_contexto','caixa_dados','historico']);
 async function rpc(action,data={}){
  const epoch=st.epoch,read=readActions.has(action);
  const args={p_acao:action,p_dados:data,p_chave:st.token};
  for(let attempt=0;;attempt++){
   if(epoch!==st.epoch||acessoAtual().userId!==st.user)throw Error('A sessão mudou. Abra o módulo novamente.');
   const request=supabase.rpc('rotisseria_rpc',args);
   const signal=read&&typeof request.abortSignal==='function'?AbortSignal.timeout(7000):null;
   let response;
   try{response=await (signal?request.abortSignal(signal):request);}
   catch(error){response={error};}
   if(epoch!==st.epoch||acessoAtual().userId!==st.user)throw Error('A sessão mudou. Abra o módulo novamente.');
   const {data:result,error,status}=response;
   if(!error)return result;
   const code=error.code||'';
   const gatewayFailure=[502,503,504,520,521,522,523,524].includes(status);
   const connectionFailure=/^PGRST00[0-3]$/.test(code)||status===0||error.name==='TypeError'||signal?.aborted;
   if(read&&(gatewayFailure||connectionFailure)&&attempt===0){
    await new Promise(resolve=>setTimeout(resolve,450+Math.random()*350));
    continue;
   }
   const e=Error(gatewayFailure||connectionFailure?'Conexão instável com o servidor. '+(read?'Tente atualizar em instantes.':'Confira o resultado da operação antes de repetir.'):error.message||'Não foi possível consultar a Rotisseria.');
   e.transient=!!(gatewayFailure||connectionFailure);
   e.confirmedFailure=!gatewayFailure&&!connectionFailure&&(/^[A-Z0-9]{5}$|^PGRST/.test(code));
   throw e;
  }
 }
 function field(parent,label,type='text',value=''){const wrap=el('label',undefined,'rt-field'),input=el(type==='select'?'select':type==='textarea'?'textarea':'input');input.setAttribute('aria-label',label);wrap.append(el('span',label));if(type!=='select'&&type!=='textarea')input.type=type;input.value=value;wrap.append(input);parent.append(wrap);return input;}
 function select(parent,label,options,value){const s=field(parent,label,'select');for(const [v,t]of options){const o=el('option',t);o.value=v;s.append(o);}s.value=value||'';return s;}
 function submit(form,label,fn){const b=el('button',label,'rt-primary');b.type='submit';form.append(b);form.onsubmit=async e=>{e.preventDefault();if(b.disabled)return;b.disabled=true;try{await fn();}catch(err){notice(err);}finally{if(b.isConnected)b.disabled=b.dataset.sent==='true';}};return b;}
 function section(parent,title){const s=el('section',undefined,'rt-panel');s.append(el('h3',title));parent.append(s);return s;}
 function closeDialog(){const d=$('rt-dialog');if(d){d.close();d.remove();}}
 function dialog(title){closeDialog();const d=el('dialog');d.id='rt-dialog';d.className='rt-dialog';d.append(btn('Fechar',closeDialog,'rt-close'),el('h2',title));document.body.append(d);d.addEventListener('cancel',e=>{e.preventDefault();closeDialog();});d.showModal();return d;}
 function activeDevice(){return st.ctx?.dispositivo_caixa&&permitted('caixa');}
 async function token(){const a=acessoAtual(),key=`florest-rotisseria-caixa:${a.userId}`;let value=localStorage.getItem(key);if(!value){value=crypto.randomUUID();localStorage.setItem(key,value);}st.token=value;}
 function shell(){root.replaceChildren();root.append(el('h2','Módulo Rotisseria'),el('p','Comandas compartilhadas · peso informado manualmente pela balança','rt-muted'));const header=el('div',undefined,'rt-toolbar');header.id='rt-status';root.append(header);const nav=el('nav',undefined,'rt-tabs');nav.setAttribute('aria-label','Rotisseria');for(const [key,label]of [['comandas','Comandas'],['caixa','Caixa'],['historico','Histórico de vendas'],['produtos','Produtos'],['fotos','Fotos'],['configuracoes','Configurações']]){if((key==='caixa'||key==='historico')&&!permitted('caixa')||['configuracoes','produtos','fotos'].includes(key)&&!permitted('configurar'))continue;const b=btn(label,()=>changeArea(key));b.dataset.area=key;nav.append(b);}root.append(nav);const msg=el('div');msg.id='rt-msg';msg.role='status';msg.hidden=true;root.append(msg);const body=el('div');body.id='rt-body';root.append(body);status();}
 function status(){const h=$('rt-status');if(h)h.replaceChildren(el('span',st.ctx.caixa?`Caixa #${st.ctx.caixa.numero} aberto`:'Caixa fechado','rt-tag'));}
 function closeComanda(){const d=$('rt-comanda-dialog');if(d){d.close();d.remove();}document.documentElement.classList.remove('rt-focus');}
 async function exitComanda(){
  if(st.detail?.estado==='aberta'&&!st.detail.itens.some(i=>!i.cancelado)){
   try{await rpc('fechar_vazia',{id:st.detail.id});}catch(e){await refresh();if(!st.detail?.itens.some(i=>!i.cancelado))throw e;}
  }
  st.selected=null;st.detail=null;st.openSeq++;closeDialog();closeComanda();await refresh();
 }
 function pager(parent,list,render,{minWidth=145,minHeight=120}={}){
  const space=el('div',undefined,'rt-page-space'),grid=el('div'),nav=el('div',undefined,'rt-page-nav');parent.append(space,nav);space.append(grid);let page=0;
  const draw=()=>{if(!space.isConnected)return;const cols=Math.max(1,Math.floor(space.clientWidth/minWidth)),rows=Math.max(1,Math.floor(space.clientHeight/minHeight)),size=cols*rows,pages=Math.max(1,Math.ceil(list.length/size));page=Math.min(page,pages-1);grid.className='rt-page-grid';grid.style.gridTemplateColumns=`repeat(${cols},minmax(0,1fr))`;grid.style.gridTemplateRows=`repeat(${Math.min(rows,Math.max(1,Math.ceil(Math.min(size,list.length)/cols)))},minmax(0,1fr))`;grid.replaceChildren(...list.slice(page*size,(page+1)*size).map(render));nav.replaceChildren();if(pages>1){nav.append(btn('Anterior',()=>{page=Math.max(0,page-1);draw();}),el('span',`${page+1} / ${pages}`),btn('Próxima',()=>{page=Math.min(pages-1,page+1);draw();}));}else nav.append(el('span',list.length?`${list.length} produto(s)`:'Nenhum produto encontrado.'));};
  const ro=new ResizeObserver(()=>{if(!space.isConnected){ro.disconnect();return;}draw();});ro.observe(space);requestAnimationFrame(draw);return {update(items){list=items;page=0;draw();},destroy(){ro.disconnect();}};
 }

 async function changeArea(area){st.area=area;closeDialog();root.querySelectorAll('[data-area]').forEach(b=>b.classList.toggle('active',b.dataset.area===area));const body=$('rt-body');body.replaceChildren();notice('');if(area==='comandas')renderComandas(body);else if(area==='caixa')await renderCaixa(body);else if(area==='historico')renderHistorico(body);else if(area==='produtos')await (await import('./rotisseria-produtos.js')).montarProdutosRotisseria(body,produtosUI());else if(area==='fotos')await (await import('./rotisseria-produtos.js')).montarFotosRotisseria(body,produtosUI());else await renderConfig(body);}
 function produtosUI(){return {el,btn,field,select,submit,section,dialog,rpc,notice,refresh,photo,image,money,storage:supabase.storage,empresaId:st.ctx.empresa_id};}
 function renderComandas(body){const grid=el('div',undefined,'rt-comandas');grid.id='rt-comandas';body.append(grid);const workspace=el('div');workspace.id='rt-workspace';body.append(workspace);cards();if(st.detail)renderDetail();}
 function cards(){const grid=$('rt-comandas');if(!grid)return;grid.replaceChildren();for(const c of ordenarAtendimentosRotisseria(st.ctx.comandas)){const b=btn('',()=>openComanda(c));b.className='rt-comanda '+(c.itens>0?'ocupada':'livre')+(st.selected===c.id&&c.id?' selected':'');b.append(el('strong',atendimentoRotisseria(c),'rt-card-label'),el('span',c.itens>0?money(c.saldo??c.total):'Livre'),el('small',c.itens>0?`${c.itens} item(ns)`:'Toque para abrir'));if(c.origem==='cardapio'){b.classList.add('rt-digital-order');b.append(el('strong',c.solicitante?.nome||'Cliente'),el('small','Pedido pelo cardápio digital'),el('strong',c.solicitante?.modalidade==='entrega'?'ENTREGA':'RETIRADA',c.solicitante?.modalidade==='entrega'?'rt-order-mode rt-order-mode-delivery':'rt-order-mode'));grid.append(b);continue;}
  const card=el('div',undefined,'rt-named-card');
  card.append(b);
  const name=c.nome_atendimento||'Adicionar nome';
  const edit=permitted('lancar')?btn(name,()=>editComandaName(c),'rt-comanda-name'):el('span',c.nome_atendimento||'','rt-comanda-name');
  if(permitted('lancar'))edit.setAttribute('aria-label','Editar nome · '+atendimentoRotisseria(c)+' · '+name);
  card.append(edit);grid.append(card);
 }}
 function editComandaName(c){
  const d=dialog(atendimentoRotisseria(c)),form=el('form');d.append(form);
  const input=field(form,'Nome da pessoa','text',c.nome_atendimento||'');input.maxLength=80;input.focus();
  submit(form,'Salvar nome',async()=>{
   await rpc('nome_comanda',{id:c.id,numero:c.numero,nome:input.value.trim()});
   closeDialog();await refresh();
  });
 }
 async function openComanda(c){const seq=++st.openSeq;if(!c.id&&!permitted('lancar'))throw Error('Sem permissão para abrir comanda.');const s=c.id?c:await rpc('abrir_comanda',{numero:c.numero});if(seq!==st.openSeq)return;const detail=await rpc('detalhe',{id:s.id});if(seq!==st.openSeq)return;st.selected=s.id;st.detail=detail;await refresh();if(st.area==='comandas')renderDetail();}
 function image(p){const wrap=el('div',undefined,'rt-photo');if(p.foto?.startsWith('data:image/jpeg;base64,')){const i=el('img');i.src=p.foto;i.alt=p.nome;i.loading='lazy';wrap.append(i);}else wrap.append(el('span',p.nome.slice(0,2).toUpperCase()));return wrap;}
 function productButton(p,choose){const b=btn('',()=>choose(p),'rt-product');b.append(image(p),el('strong',p.nome),el('span',`${money(p.preco_venda)} / ${p.unidade_comercial||'UN'}`));return b;}
 function searchProducts(parent,onChoose,showHighlights=true){
  const input=field(parent,'Pesquisar produto por nome, código ou código de barras');input.placeholder='Digite o nome ou código do produto';input.autocomplete='off';let seq=0,timer;
  let show;
  if(parent.classList.contains('rt-catalog')){const pages=pager(parent,st.ctx.destaques,p=>productButton(p,onChoose));show=list=>pages.update(list);}
  else{const grid=el('div',undefined,'rt-products');parent.append(grid);show=list=>{grid.replaceChildren(...list.map(p=>productButton(p,onChoose)));};}
  show(showHighlights?st.ctx.destaques:[]);
  input.oninput=()=>{const version=++seq;clearTimeout(timer);if(!input.value.trim()){show(showHighlights?st.ctx.destaques:[]);return;}timer=setTimeout(async()=>{try{const found=await rpc('buscar',{busca:input.value.trim()});if(version===seq&&input.isConnected)show(found);}catch(e){if(version===seq&&input.isConnected)notice(e);}},300);};
 }

 function renderDetail(){
  const a=st.detail;if(!a||a.estado!=='aberta'){st.selected=null;st.detail=null;closeDialog();closeComanda();cards();return;}
  closeComanda();const d=el('dialog');d.id='rt-comanda-dialog';d.className='rt-dialog rt-comanda-dialog';d.setAttribute('aria-labelledby','rt-comanda-title');
  const head=el('header',undefined,'rt-comanda-head'),title=el('h2',atendimentoRotisseria(a));title.id='rt-comanda-title';const toggle=btn('Selecionar produtos',()=>{d.classList.toggle('rt-show-items');toggle.textContent=d.classList.contains('rt-show-items')?'Voltar ao pagamento':'Selecionar produtos';},'rt-mobile-items');toggle.hidden=!permitted('lancar');head.append(title,toggle,btn('Sair da comanda',exitComanda,'rt-exit'));d.append(head);if(a.origem==='cardapio'){const who=el('p',`${a.solicitante?.nome||'Cliente'} · ${a.solicitante?.telefone||''} · Pedido pelo cardápio digital`,'rt-order-customer');if(a.solicitante?.observacao)who.append(el('span',' · '+a.solicitante.observacao));who.append(el('strong',a.solicitante?.modalidade==='entrega'?'ENTREGA':'RETIRADA','rt-order-mode'));if(a.solicitante?.modalidade==='entrega')who.append(el('span','Endereço de entrega: '+(a.solicitante.endereco||'Não informado'),'rt-order-address'));d.append(who);}
  const columns=el('div',undefined,'rt-comanda-columns');d.append(columns);if(permitted('lancar')){const catalog=el('section',undefined,'rt-catalog');catalog.append(el('h3','Selecionar produto'));columns.append(catalog);searchProducts(catalog,quantityDialog);}
  const items=el('section',undefined,'rt-comanda-items');items.id='rt-items';columns.append(items);document.body.append(d);d.addEventListener('cancel',e=>{e.preventDefault();exitComanda().catch(notice);});d.showModal();document.documentElement.classList.add('rt-focus');renderItems();
 }
 function renderItems(){
  const host=$('rt-items'),a=st.detail;if(!host||!a)return;if(a.estado!=='aberta'){renderDetail();return;}
  const renderKey=JSON.stringify([a.id,a.versao,a.total,a.total_pago,a.itens,st.ctx.caixa?.id,activeDevice(),permitted('caixa')]);if(host.dataset.renderKey===renderKey)return;host.dataset.renderKey=renderKey;host.replaceChildren();const box=el('div',undefined,'rt-comanda-scroll'),footer=el('div',undefined,'rt-payment-footer');host.append(box,footer);box.append(el('h3','Recebimento da comanda'));const stats=el('div',undefined,'rt-consumption-totals');for(const [label,value]of [...(Number(a.financeiro?.desconto)>0?[['Desconto aplicado',a.financeiro.desconto]]:[]),['Total da conta',a.total],['Total pago',a.total_pago||0],['Saldo pendente',a.saldo??a.total]]){const item=el('div');item.append(el('span',label),el('strong',money(value)));stats.append(item);}box.append(stats);
  const rows=a.itens.filter(i=>!i.cancelado),consumption=el('details',undefined,'rt-consumption-details'),space=el('div',undefined,'rt-order-lines');consumption.open=true;consumption.append(el('summary','Produtos da comanda ('+rows.length+')'),space);box.append(consumption);
  space.replaceChildren(...rows.map(i=>{const row=el('div',undefined,'rt-order-line');row.append(el('strong',i.nome),el('span',i.composicao?.tipo==='combo'?money(i.preco):`${Number(i.quantidade).toLocaleString('pt-BR',{maximumFractionDigits:4})} ${i.unidade} × ${money(i.preco)}`),el('b',money(i.subtotal)));if(i.composicao){const line=el('span',(i.composicao.itens||[]).map(x=>`${x.acompanhamento?x.acompanhamento+' → ':''}${x.nome}${x.descricao?' — '+x.descricao:''}${i.composicao.tipo==='combo'?'':`: ${(Number(x.quantidade)*Number(i.quantidade)).toLocaleString('pt-BR',{maximumFractionDigits:4})} ${x.unidade||'UN'}`}`).join('; '),'rt-composition-lines');row.append(line);}if(permitted('lancar'))row.append(btn('Cancelar',async()=>{if(!confirm('Cancelar este item?'))return;await rpc('cancelar_item',{id:a.id,item_id:i.id});await refresh();notice('');}));return row;}));
  if(rows.length)consumption.append(btn('Imprimir comanda',()=>printComanda(a.id),'rt-print-comanda'));
  const payment=section(box,'Recebimento');payment.classList.add('rt-inline-payment');
  if(!permitted('caixa'))payment.append(el('p','Seu usuário não tem permissão para receber. Solicite o recebimento ao caixa.','rt-muted'));
  else if(!st.ctx.caixa)payment.append(btn('Abrir caixa para receber',async()=>{await exitComanda();await changeArea('caixa');},'rt-primary'));
  else if(rows.length&&Number(a.saldo??a.total)>0)receiveDialog(a,payment,footer).catch(notice);
  else payment.append(el('p','Adicione produtos para receber.','rt-muted'));
  if((a.pagamentos||[]).length)box.append(btn(`Ver pagamentos (${a.pagamentos.length})`,()=>paymentHistory(a)));
 }
 async function printComanda(id){return printOptions({id});}
 async function printOptions(target){
  notice('');const data=await rpc('impressao_lote',{...target,canal:'navegador'}),d=dialog((data.recibo_quitado?'Reimprimir comprovante · ':'Imprimir comanda · ')+data.numero_comanda);
  d.append(el('p',`${data.itens.length} produto(s) · Total: ${money(data.total)}`));
  const copies=select(d,'Quantidade de vias',[['1','1 via'],['2','2 vias']],'2');
  const paper=select(d,'Papel da impressora térmica',[['80','80 mm'],['58','58 mm']],'80');
  const ticket=el('iframe');ticket.title='Prévia do cupom térmico não fiscal';ticket.className='rt-thermal-preview';ticket.setAttribute('sandbox','');const updatePreview=()=>{ticket.srcdoc=comandaRotisseriaHtml(data,{largura:Number(paper.value)});};paper.onchange=updatePreview;updatePreview();d.append(ticket);
  d.append(btn('Imprimir pelo navegador',()=>printInBrowser(data,Number(paper.value),Number(copies.value))));
  let pending=null;const thermal=btn('Imprimir no Print Agent',async()=>{pending||={...target,canal:'impressora',vias:Number(copies.value),chave:crypto.randomUUID()};let result;try{result=await rpc('impressao_lote',pending);}catch(e){if(e.confirmedFailure)pending=null;throw e;}pending=null;thermal.textContent='Reimprimir no Print Agent';notice(result.vias+' via(s) enviada(s) à fila. A impressão física depende do Print Agent e da impressora.',{status:'info'});});
  thermal.disabled=!st.ctx.config?.impressora_id;d.append(thermal);
  if(!st.ctx.config?.impressora_id)d.append(el('p','Selecione a impressora Bematech em Rotisseria → Configurações → Impressora. Ela precisa aparecer no Print Agent do computador do cliente.','rt-muted'));
 }
 async function printInBrowser(data,largura=80,vias=1){
  const frame=el('iframe');frame.title='Impressão da comanda';frame.className='rt-print-frame';const host=$('rt-dialog')||root;
  await new Promise((resolve,reject)=>{frame.onload=()=>{try{const win=frame.contentWindow;if(vias===2){const copy=win.document.body.innerHTML;win.document.body.innerHTML='<section><p>VIA 1 DE 2</p>'+copy+'</section><section style="break-before:page"><p>VIA 2 DE 2</p>'+copy+'</section>';}const paper=largura===58?58:80;const height=Math.ceil((vias===2?win.document.body.firstElementChild.getBoundingClientRect().height:win.document.body.getBoundingClientRect().height)*25.4/96)+2;const style=win.document.createElement('style');style.textContent=`@page{size:${paper}mm ${Math.max(40,height)}mm;margin:0}`;win.document.head.append(style);const cleanup=()=>frame.remove();win.addEventListener('afterprint',cleanup,{once:true});win.focus();win.print();setTimeout(cleanup,60000);resolve();}catch(e){frame.remove();reject(e);}};frame.srcdoc=comandaRotisseriaHtml(data,{largura});host.append(frame);});
 }
 function paymentHistory(a){const d=dialog('Pagamentos · '+atendimentoRotisseria(a));paymentRows(d,a);}

 async function quantityDialog(p){const target=st.detail?.id,request=++st.productSeq;let recipe=null;if(p.tipo_item){recipe=await rpc('catalogo_venda',{produto_id:p.id});}if(request!==st.productSeq||st.selected!==target||st.area!=='comandas')return;if(!st.detail||st.detail.estado!=='aberta')throw Error('Selecione uma comanda aberta.');const session=st.detail.id,d=dialog(p.nome),form=el('form');d.append(form);const unit=(p.unidade_comercial||'UN').toUpperCase(),weight=['KG','K','QUILO'].includes(unit),fraction=weight||p.venda_granel;const amount=recipe?.tipo==='combo'?{value:'1',focus(){}}:field(form,weight?'Peso em kg (ex.: 1,132)':`Quantidade (${unit})`,'text',fraction?'':'1');amount.inputMode=fraction?'decimal':'numeric';amount.required=true;const preview=el('p','Preço: '+money(p.preco_venda)+(weight?' por kg':` / ${unit}`),'rt-total');form.append(preview);amount.oninput=()=>{try{preview.textContent='Total: '+money(quantidadeRotisseria(amount.value)*Number(p.preco_venda));}catch{preview.textContent='Informe a quantidade para calcular.';}};
 let getChoices=()=>({escolhas:[],acompanhamentos:[]});if(recipe)getChoices=(await import('./rotisseria-produtos.js')).montarEscolhasRotisseria(form,recipe,produtosUI());
 let pending=null;submit(form,recipe?.tipo==='combo'?'Confirmar combo':'Confirmar lançamento',async()=>{if(st.selected!==session||st.detail?.estado!=='aberta')throw Error('A comanda mudou. Feche esta janela e selecione novamente.');const qtd=quantidadeRotisseria(amount.value);if(!fraction&&!Number.isInteger(qtd))throw Error('Informe uma quantidade inteira para este produto.');const proposed={id:session,produto_id:p.id,quantidade:qtd,preco:Number(p.preco_venda),chave:pending?.chave||crypto.randomUUID(),...(recipe?{catalogo_versao:recipe.versao,...getChoices()}: {})};if(pending&&JSON.stringify(pending)!==JSON.stringify(proposed))throw Error('Há um envio sem confirmação. Confirme os mesmos dados e escolhas antes de alterá-los.');pending||=proposed;try{await rpc('lancar',pending);}catch(e){if(e.confirmedFailure)pending=null;throw e;}closeDialog();await refresh();notice('');});amount.focus();}
 function clearRecovery(){
  clearTimeout(st.recovery);
  st.recovery=null;
  st.recoveryDelay=8000;
  const banner=$('rt-connection');
  if(banner)banner.hidden=true;
 }
 function scheduleRecovery(callback){
  if(st.recovery!==null)return;
  const epoch=st.epoch;
  st.recovery=setTimeout(()=>{
   st.recovery=null;
   if(epoch!==st.epoch||root.classList.contains('hidden'))return;
   if(document.hidden){scheduleRecovery(callback);return;}
   void callback().catch(()=>{});
  },st.recoveryDelay);
  st.recoveryDelay=Math.min(st.recoveryDelay*2,ROTISSERIA_INTERVALO_MS);
 }
 function showStaleData(){
  let banner=$('rt-connection');
  if(!banner){
   banner=el('p','Conexão instável. A tela mostra a última consulta. Reconectando automaticamente…','rt-feedback-info');
   banner.id='rt-connection';
   banner.setAttribute('role','status');
   $('rt-status')?.after(banner);
  }
  banner.hidden=false;
 }
 async function refresh(){if(st.running){st.pending=true;return st.running;}st.running=(async()=>{do{st.pending=false;const ctx=await rpc('contexto',{config_em:st.ctx?.config?.atualizado_em||null});st.ctx={...ctx,config:{...st.ctx?.config,...ctx.config},destaques:ctx.destaques??st.ctx?.destaques??[]};const old=st.detail,target=st.selected;let detail=target?await rpc('detalhe',{id:target}):null;if(target!==st.selected){st.pending=true;continue;}if(!visible())continue;st.detail=detail;clearRecovery();status();if(st.area==='comandas'){cards();if(old?.id===detail?.id){renderItems();if(detail&&detail.estado!=='aberta')renderDetail();}else if(detail)renderDetail();}}while(st.pending);})().catch(e=>{if(e.transient&&visible()&&$('rt-status')){showStaleData();scheduleRecovery(refresh);}else if(visible())notice('Dados desatualizados. '+e.message);throw e;}).finally(()=>{st.running=null;});return st.running;}
 async function receiveDialog(a,parent=null,footer=null){
  if(!st.ctx.caixa)throw Error('Abra o caixa da Rotisseria antes de receber.');
  const d=parent||dialog('Receber · '+atendimentoRotisseria(a));d.append(el('p','Carregando recebimento…','rt-payment-loading'));
  const context=await rpc('pagamentos_contexto',{id:a.id})||{};
  if(!d.isConnected||st.detail?.id!==a.id||st.detail?.versao!==a.versao)return;
  d.querySelector('.rt-payment-loading')?.remove();
  const finance=a.financeiro||{subtotal:a.total,desconto:0,acrescimo:0,servico:0,servico_percentual:0,entrega:0,total:a.total};
  const breakdown=el('details',undefined,'rt-payment-breakdown'),summary=el('div',undefined,'rt-account-summary');breakdown.append(el('summary','Resumo completo da conta'),summary);d.append(breakdown);
  for(const [label,amount]of [['Subtotal dos produtos',finance.subtotal],['Desconto',-Number(finance.desconto)],['Acréscimo',finance.acrescimo],['Serviço '+Number(finance.servico_percentual||0)+'%',finance.servico],...(a.solicitante?.modalidade==='entrega'?[['Taxa de entrega',finance.entrega]]:[]),['Total da conta',a.total],['Recebido',a.total_pago||0],['Saldo a pagar',a.saldo??a.total]]){const row=el('div');row.append(el('span',label),el('b',money(amount||0)));summary.append(row);}
  const balance=Number(a.saldo??a.total),storageKey='florest-rotisseria-recebimento:'+st.ctx.empresa_id+':'+st.user+':'+a.id;
  let pending=null;try{pending=JSON.parse(sessionStorage.getItem(storageKey)||'null');}catch{throw Error('Não foi possível recuperar o recebimento pendente. Verifique o armazenamento deste navegador.');}
  let ajustePendente=false, atualizandoAjuste=false, sincronizarReceber=()=>{}, bloquearAjuste=()=>{};
  if(!a.venda_id&&!pending){const adjust=el('details',undefined,'rt-payment-adjustments');adjust.append(el('summary','Desconto, acréscimo e serviço'));d.append(adjust);bloquearAjuste=ativo=>{adjust.inert=ativo;};const form=el('form',undefined,'rt-payment-grid');adjust.append(form);
   const discount=field(form,'Desconto (R$)','number',finance.desconto||0),extra=field(form,'Acréscimo (R$)','number',finance.acrescimo||0),service=field(form,'Taxa de serviço (%)','number',finance.servico_percentual||0);for(const input of [discount,extra,service]){input.min=0;input.step='.01';input.required=true;}service.max=100;service.step='.0001';service.disabled=Number(a.total_pago)>0;
   let delivery;if(a.solicitante?.modalidade==='entrega'){delivery=field(form,'Taxa de entrega (R$)','number',finance.entrega||0);delivery.min=0;delivery.step='.01';delivery.required=true;}
   const inputs=[discount,extra,service,...(delivery?[delivery]:[])], originais=inputs.map(i=>Number(i.value)), preview=el('p',undefined,'rt-total');preview.setAttribute('aria-live','polite');form.append(preview);
   const centavos=n=>Math.round(Number(n||0)*100), subtotal=centavos(finance.subtotal), recebido=centavos(a.total_pago)+centavos(a.total_a_prazo);
   const totais=()=>{const servico=Math.round(subtotal*Math.round(Number(service.value)*10000)/1000000), total=subtotal-centavos(discount.value)+centavos(extra.value)+servico+centavos(delivery?.value);return {total,saldo:total-recebido};};
   function atualizarPrevia(){ajustePendente=inputs.some((i,n)=>i.value===''||Number(i.value)!==originais[n]);sincronizarReceber();if(inputs.some(i=>i.value===''||!i.validity.valid)){preview.textContent='Confira os valores do ajuste.';return;}const {total,saldo}=totais();preview.textContent='Total com ajustes: '+money(total/100)+' · '+(saldo<0?'Abaixo do valor já recebido.':'Saldo a pagar: '+money(saldo/100))+(ajustePendente?' · Aplique os ajustes antes de receber.':'');}
   for(const input of inputs)input.addEventListener('input',atualizarPrevia);
   atualizarPrevia();
   submit(form,'Aplicar ajustes',async()=>{if(!ajustePendente)return;if(centavos(discount.value)>subtotal||totais().saldo<0)throw Error('O desconto não pode superar o subtotal nem deixar o total abaixo do valor já recebido.');atualizandoAjuste=true;sincronizarReceber();try{const result=await rpc('ajustar',{id:a.id,versao:a.versao,desconto:Number(discount.value),acrescimo:Number(extra.value),...(!service.disabled?{servico_percentual:Number(service.value)}:{}),...(delivery?{taxa_entrega:Number(delivery.value)}:{})});if(result.estado==='concluida'){st.selected=null;st.detail=null;closeDialog();closeComanda();await completed(result.pagamento_resultado,Number(result.financeiro?.desconto??discount.value));}await refresh();}finally{atualizandoAjuste=false;sincronizarReceber();}});
  }
  const form=el('form',undefined,'rt-payment-form'),controls=el('fieldset');form.id='rt-receive-'+crypto.randomUUID();controls.className='rt-payment-controls';form.append(controls);d.append(form);
  let method='Dinheiro';const forms=el('div',undefined,'rt-payment-methods');controls.append(forms);
  const value=field(controls,'Valor a receber (R$)','number',balance.toFixed(2));value.min='.01';value.step='.01';value.required=true;
  const mode=el('p',undefined,'rt-payment-mode');mode.setAttribute('aria-live','polite');controls.append(mode);
  const symbols={'Dinheiro':'R$','Pix':'◇','Cartão de Débito':'▣','Cartão de Crédito':'▤','Nota a Prazo':'▦'};
  const brand=select(controls,'Bandeira / taxa',[],'');
  const change=el('p',undefined,'rt-total');controls.append(change);
  const updateChange=()=>{const received=Number(value.value);change.textContent=method==='Dinheiro'?'Troco: '+money(Math.max(0,received-balance)):'';mode.textContent=received>0&&received<balance?'Pagamento parcial · restará '+money(balance-received):'Quitação do saldo · '+money(balance);};
  value.addEventListener('input',updateChange);
  const customer=el('details',undefined,'rt-payment-customer');customer.append(el('summary','Cliente e CPF (opcional)'));controls.append(customer);
  const client=select(customer,'Cliente',[['','Consumidor não identificado'],...(a.cliente_id?[[a.cliente_id,a.cliente_nome||'Cliente vinculado à comanda']]:[])],a.cliente_id||'');
  const find=field(customer,'Pesquisar cliente');let timer,seq=0;find.oninput=()=>{clearTimeout(timer);const version=++seq;timer=setTimeout(async()=>{try{const list=await rpc('clientes',{busca:find.value});if(version!==seq||!client.isConnected)return;const selected=client.value,selectedText=client.selectedOptions[0]?.textContent;client.replaceChildren(new Option('Consumidor não identificado',''),...list.map(c=>new Option(c.nome,c.id)));if(selected&&!list.some(c=>c.id===selected))client.append(new Option(selectedText||'Cliente selecionado',selected));client.value=selected;}catch(e){notice(e);}},300);};
  const venc=field(customer,'Vencimento da nota a prazo','date',new Date(Date.now()-new Date().getTimezoneOffset()*60000).toISOString().slice(0,10));venc.parentElement.hidden=true;
  const cpf=field(customer,'CPF na nota (opcional)');cpf.inputMode='numeric';
  const selection=el('details',undefined,'rt-payment-products');selection.append(el('summary','Receber por produtos'));controls.append(selection);const selected=[];
  selection.append(el('p','Escolha os produtos e o valor de cada um. Descontos e taxas entram no saldo da conta.','rt-muted'));
  function selectedProducts(){return selected.filter(x=>x.check.checked).map(x=>({item_id:x.item.item_id,valor:Number(x.value.value)}));}
  function sumSelection(){const rows=selectedProducts();value.readOnly=rows.length>0;value.value=(rows.length?rows.reduce((n,x)=>n+Math.round(x.valor*100),0)/100:balance).toFixed(2);updateChange();}
  for(const item of context.itens||[]){if(item.cancelado)continue;const remaining=Math.max(0,Number(item.limite)-Number(item.pago)),line=el('div',undefined,'rt-payment-product');const check=el('input');check.type='checkbox';check.setAttribute('aria-label','Selecionar '+item.nome);check.disabled=remaining<=0;line.append(check,el('span',item.nome+' · '+(remaining<=0?'Pago':'Falta '+money(remaining))));const amount=field(line,'Valor de '+item.nome,'number',remaining.toFixed(2));amount.min='.01';amount.max=remaining;amount.step='.01';amount.disabled=true;amount.required=true;check.onchange=()=>{amount.disabled=!check.checked;sumSelection();};amount.oninput=sumSelection;selected.push({item,check,value:amount});selection.append(line);}
  if(!(context.itens||[]).length)selection.hidden=true;const unspecified=Number(a.total_pago||0)-(context.itens||[]).reduce((n,x)=>n+Number(x.pago||0),0);if(unspecified>.009)selection.append(el('p',money(unspecified)+' já recebidos por valor, sem discriminação de produtos.','rt-muted'));
  const observation=field(controls,'Observação do pagamento parcial (opcional)');observation.maxLength=200;observation.placeholder='Ex.: parte da porção ou pagamento de um cliente';
  function choose(next){if(pending)return;method=next;forms.querySelectorAll('button').forEach(b=>{const active=b.dataset.method===method;b.classList.toggle('active',active);b.setAttribute('aria-pressed',String(active));});venc.parentElement.hidden=method!=='Nota a Prazo';venc.required=client.required=method==='Nota a Prazo';value.max=method==='Dinheiro'?'':balance;
   brand.replaceChildren();const config=context.taxas,rules=config?.ativo?(config.regras||[]).filter(r=>r.forma===method):[];for(const rule of rules)brand.append(new Option((rule.bandeira||'Padrão')+' · '+rule.percentual+'%',rule.bandeira||''));brand.parentElement.hidden=!rules.length;
   if(method==='Nota a Prazo'){customer.open=true;for(const x of selected){x.check.checked=false;x.value.disabled=true;}value.readOnly=false;value.value=balance.toFixed(2);}updateChange();
  }
  for(const name of Object.keys(symbols)){const button=btn('',()=>choose(name));button.dataset.method=name;button.append(el('span',symbols[name]),el('strong',name));forms.append(button);}choose(method);
  controls.append(el('p','Para dividir o pagamento, informe um valor menor e receba uma forma de cada vez.','rt-muted'));
  const feedback=el('p');feedback.role='status';form.append(feedback);
  const clearPending=()=>{pending=null;sessionStorage.removeItem(storageKey);};
  const receive=submit(form,pending?'Recuperar recebimento':'Receber',async()=>{
   if(!pending&&(ajustePendente||atualizandoAjuste))throw Error('Aplique os ajustes antes de receber.');
   if(!pending&&!form.reportValidity())return;controls.disabled=true;bloquearAjuste(true);
   try{
    if(!pending){const amount=Number(value.value);if(!Number.isFinite(amount)||amount<=0||(method!=='Dinheiro'&&amount>balance))throw Error('Informe um valor válido para o recebimento.');
     const products=selectedProducts();if(products.some(x=>!Number.isFinite(x.valor)||x.valor<=0)||products.reduce((n,x)=>n+Math.round(x.valor*100),0)>Math.round(balance*100))throw Error('A seleção supera o saldo financeiro. Confira os valores.');
     const attempt={id:a.id,versao:a.versao,forma:method,valor:amount,cpf:cpf.value,cliente_id:client.value||a.cliente_id||null,vencimento:method==='Nota a Prazo'?venc.value:null,chave:crypto.randomUUID(),produtos_selecionados:products,observacao:observation.value.trim()};
     let payment={forma_pagamento:method,valor:Math.min(amount,balance)};if(context.taxas?.id)payment.taxas={config_id:context.taxas.id,bandeira:brand.value||null};
     if(method!=='Nota a Prazo'&&prepararTaxas)[payment]=await prepararTaxas([payment]);
     const proposed={...attempt,metadados:payment.taxas?{taxas:payment.taxas}:{}};sessionStorage.setItem(storageKey,JSON.stringify(proposed));pending=proposed;
    }
    feedback.textContent='Registrando recebimento…';const result=await rpc('receber',pending);clearPending();closeDialog();
    if(result.finalizada!==false){st.selected=null;st.detail=null;closeComanda();await completed(result,Number(a.financeiro?.desconto||0));await refresh();}
    else{await refresh();if(!parent&&st.detail?.estado==='aberta')await receiveDialog(st.detail);notice('');}
   }catch(e){if(e.confirmedFailure){clearPending();await refresh();if(st.detail&&st.detail.versao!==a.versao){if(!parent){closeDialog();await receiveDialog(st.detail);}notice('A comanda mudou. Confira o saldo atualizado.');return;}}feedback.textContent=e.message;throw e;}
   finally{bloquearAjuste(!!pending);if(controls.isConnected){controls.disabled=!!pending;receive.textContent=pending?'Recuperar recebimento':'Receber';}}
  });
  sincronizarReceber=()=>{if(!pending)receive.disabled=ajustePendente||atualizandoAjuste;};
  sincronizarReceber();
  if(footer){receive.setAttribute('form',form.id);footer.replaceChildren(receive);}
  if(pending){controls.disabled=true;feedback.textContent='Há um recebimento sem resposta confirmada. Recupere antes de registrar outro.';}
  if((a.pagamentos||[]).length){const payments=section(d,'Pagamentos recebidos');paymentRows(payments,a);}
 }
 function paymentRows(parent,a){for(const p of a.pagamentos||[]){const row=el('div',undefined,'rt-payment-history');row.append(el('b',p.forma+' · '+money(p.valor)+(p.estornado?' · Estornado':'')),el('small',when(p.criado_em)));for(const item of p.metadados?.produtos||[])row.append(el('span',item.nome+' · '+money(item.valor)));if(p.metadados?.observacao)row.append(el('span',p.metadados.observacao));if(p.motivo)row.append(el('span','Motivo: '+p.motivo));if(!p.estornado&&permitted('caixa')&&p.forma!=='Nota a Prazo')row.append(btn('Estornar com autorização',()=>authorizeRefund(a,p)));parent.append(row);}}
 async function authorizeRefund(a,p){const d=dialog('Estornar recebimento'),form=el('form');d.append(el('p',p.forma+' · '+money(p.valor)),form);const reason=field(form,'Motivo do estorno','textarea'),user=field(form,'Usuário ou e-mail do proprietário'),password=field(form,'Senha do proprietário','password');reason.required=user.required=password.required=true;reason.minLength=3;reason.maxLength=500;password.autocomplete='off';submit(form,'Autorizar e estornar',async()=>{const {data,error}=await supabase.functions.invoke('florest-autorizar-operacao',{body:{operacao:'rotisseria_estornar',alvo_id:p.id,identificacao:user.value,senha:password.value,parametros:{motivo:reason.value.trim()}}});password.value='';if(error||!data?.token){
    const response=error?.context;
    if(response?.status===401)throw Error('Sua sessão venceu. Entre novamente no ERP e tente estornar pelo histórico.');
    const failure=await response?.json?.().catch(()=>null);
    throw Error(failure?.mensagem||data?.mensagem||'Não foi possível autorizar o estorno. Confira o acesso do proprietário.');
   }const current=await rpc('detalhe',{id:a.id});await rpc('estornar',{id:a.id,versao:current.versao,pagamento_id:p.id,token:data.token,motivo:reason.value.trim()});closeDialog();st.selected=a.id;await refresh();await changeArea('comandas');});}

 async function emit(venda){
  if(!await fiscalPermitido())throw Error('A emissão pelo caixa está desativada nas configurações fiscais da empresa.');
  const feedback=el('div');feedback.role='status';($('rt-dialog')||root).append(feedback);
  if(contingenciaFiscal&&await contingenciaFiscal(venda,feedback))return;
  const docs=await rpc('fiscal',{venda_id:venda});const nfces=docs.filter(d=>d.tipo_documento==='nfce');
  const doc=nfces.find(d=>!['cancelada','rejeitada'].includes(d.status))||nfces[nfces.length-1];
  if(!doc)throw Error('Não foi encontrado documento NFC-e para esta venda.');
  const result=doc.status==='autorizada'?{status:'autorizada',numero:doc.numero}:await emitirNFCe(doc.id);
  const text=document.createElement('template');text.innerHTML=mensagemFiscal(result);notice(text.content.textContent,{status:result.status==='autorizada'?'info':'error'});
  if(result.status==='autorizada'&&imprimirFiscal)feedback.append(btn('Imprimir NFC-e autorizada',()=>imprimirFiscal(doc.id)));
 }

 async function completed(result,desconto=0){
  if(desconto>0){const d=dialog('Venda #'+result.numero_venda+' finalizada');d.append(el('p','Desconto aplicado: '+money(desconto)),el('p','Total final: '+money(result.total),'rt-total'),btn('Concluir sem emitir',closeDialog),btn('Opções do cupom fiscal',()=>{closeDialog();mostrarOpcoesFiscais(result);},'rt-primary'));return;}
  mostrarOpcoesFiscais(result);
 }
 function mostrarOpcoesFiscais(result){perguntarCupom({chave:'rotisseria:'+result.venda_id,vendaId:result.venda_id,numeroVenda:result.numero_venda,detalhe:result.titulo_id?'Nota a prazo: '+money(result.valor_a_receber)+' — disponível no Financeiro.':'Troco: '+money(result.troco||0),imprimirComprovante:()=>printReceipt(result.venda_id)});}
 async function printReceipt(venda){return printOptions({venda_id:venda});}
 async function renderCaixa(body){const data=await rpc('caixa_dados');if(!body.isConnected||st.area!=='caixa')return;const panel=section(body,'Caixa da Rotisseria');
 if(data.caixa){panel.append(el('p',`Caixa #${data.caixa.numero} · ${data.caixa.aberto_por_nome} · ${when(data.caixa.aberto_em)}`),el('p','Total recebido: '+money(data.resumo.total_recebido),'rt-total'),el('p','Dinheiro esperado: '+money(data.resumo.saldo_dinheiro_esperado)));for(const f of data.resumo.por_forma)panel.append(el('p',f.forma+': '+money(f.total)));if(permitted('caixa'))panel.append(btn('Fechar caixa',async()=>{if(!confirm('Concluir o fechamento deste caixa? As comandas abertas serão preservadas para o próximo caixa.'))return;await rpc('caixa_fechar',{id:data.caixa.id});await refresh();await changeArea('caixa');}));}
 else{const f=el('form');panel.append(f);const value=field(f,'Valor inicial em dinheiro (R$)','number','0');value.min=0;value.step='.01';value.required=true;submit(f,'Abrir caixa',async()=>{if(!activeDevice())await rpc('caixa_vincular',{nome:'Caixa Rotisseria'});await rpc('caixa_abrir',{valor:Number(value.value)});await refresh();await changeArea('caixa');});}
 const fold=el('details',undefined,'rt-cash-history');fold.append(el('summary','Histórico de caixas'));body.append(fold);let loaded=false;fold.ontoggle=async()=>{if(!fold.open||loaded)return;try{const data=await rpc('caixa_dados',{historico:true});const history=section(fold,'Caixas anteriores');for(const c of data.historico){const row=el('div',undefined,'rt-item');row.append(el('strong',`Caixa #${c.numero} · ${c.status}`),el('span',when(c.aberto_em)));if(c.fechamento_resumo)row.append(btn('Ver fechamento',()=>{const d=dialog('Fechamento · Caixa #'+c.numero),r=c.fechamento_resumo;d.append(el('p',`Aberto por ${c.aberto_por_nome} · Fechado por ${c.fechado_por_nome}`),el('p','Recebido: '+money(r.total_recebido)),el('p','Dinheiro esperado: '+money(r.saldo_dinheiro_esperado)));for(const x of r.por_forma||[])d.append(el('p',x.forma+': '+money(x.total)));}));history.append(row);}loaded=true;}catch(e){notice(e);}};}
 function renderHistorico(body){const form=el('form',undefined,'rt-toolbar');body.append(form);const de=field(form,'De','date'),ate=field(form,'Até','date');const rows=el('div');body.append(rows);st.historyPage=0;const load=async()=>{const found=await rpc('historico',{de:de.value,ate:ate.value,pagina:st.historyPage});if(!rows.isConnected)return;rows.replaceChildren(el('p','Página '+(st.historyPage+1)));if(!found.length)rows.append(el('p','Nenhuma venda neste período.'));for(const v of found){const r=el('div',undefined,'rt-sale-row');r.append(el('strong',`Venda #${v.numero_venda} · ${atendimentoRotisseria({...v,numero:v.comanda})}`),el('span',`${when(v.criado_em)} · ${v.solicitante?.nome||v.cliente_nome||'Consumidor'} · ${v.forma_pagamento}`),el('b',money(v.total)),btn('Detalhes',async()=>{const a=await rpc('detalhe',{id:v.sessao_id}),d=dialog('Venda #'+v.numero_venda);for(const i of a.itens.filter(i=>!i.cancelado))d.append(el('p',`${i.nome} · ${i.quantidade} ${i.unidade} · ${money(i.subtotal)}`));if(Number(a.financeiro?.desconto)>0)d.append(el('p','Desconto aplicado: '+money(a.financeiro.desconto)));d.append(el('p','Total final: '+money(a.total),'rt-total'));if(permitted('caixa'))d.append(btn('Pagamentos e estornos',()=>paymentHistory(a)));if(permitted('caixa'))d.append(btn('Reimprimir comprovante',()=>printReceipt(v.id)));if(activeDevice())d.append(btn('Emitir / consultar NFC-e',()=>emit(v.id)));}));rows.append(r);}const nav=el('div',undefined,'rt-toolbar');if(st.historyPage)nav.append(btn('Anterior',async()=>{st.historyPage--;await load();}));if(found.length===100)nav.append(btn('Próxima',async()=>{st.historyPage++;await load();}));rows.append(nav);};submit(form,'Pesquisar',async()=>{st.historyPage=0;await load();});load().catch(notice);}
 async function photo(file){if(!file.type.startsWith('image/')||file.size>10000000)throw Error('Selecione uma imagem de até 10 MB.');const bitmap=await createImageBitmap(file);try{const canvas=document.createElement('canvas');canvas.width=320;canvas.height=240;const ctx=canvas.getContext('2d');ctx.fillStyle='#fff';ctx.fillRect(0,0,320,240);const k=Math.min(320/bitmap.width,240/bitmap.height);ctx.drawImage(bitmap,(320-bitmap.width*k)/2,(240-bitmap.height*k)/2,bitmap.width*k,bitmap.height*k);return canvas.toDataURL('image/jpeg',.75);}finally{bitmap.close();}}
 async function renderConfig(body){const nav=el('nav',undefined,'rt-tabs'),content=el('div');body.append(nav,content);async function tab(digital){const panel=el('div');content.replaceChildren(panel);nav.querySelectorAll('button').forEach(b=>b.classList.toggle('active',b.dataset.digital===String(digital)));if(digital)await(await import('./rotisseria-cardapio-admin.js')).montarCardapioRotisseria(panel,produtosUI());else await renderConfigGeral(panel);}for(const [name,digital]of [['Geral',false],['Cardápio digital',true]]){const b=btn(name,()=>tab(digital));b.dataset.digital=String(digital);nav.append(b);}await tab(false);}
 async function renderConfigGeral(body){const data=await rpc('config_dados');if(!body.isConnected||st.area!=='configuracoes')return;const config=data.config||{},form=el('form');body.append(form);const basic=section(form,'Tela de comandas');const count=field(basic,'Quantidade de comandas','number',config.quantidade??5);count.min=1;count.max=50;count.required=true;const highlights=field(basic,'Produtos principais exibidos na comanda (0 a 20)','number',config.destaques??10);highlights.min=0;highlights.max=20;highlights.required=true;basic.append(el('p','Escolha abaixo os produtos que aparecerão com foto na tela grande da comanda. Nome, unidade, preço e tributação continuam no Cadastro de Produtos do ERP.','rt-muted'));
 basic.append(btn('Salvar configurações',()=>form.requestSubmit(),'rt-primary'));const list=el('div');basic.append(list);let choices=(config.produtos||[]).map(p=>({...p,nome:st.ctx.destaques.find(x=>x.id===p.id)?.nome||p.nome||'Produto cadastrado'}));
 const render=()=>{list.replaceChildren();for(const [index,p]of choices.entries()){const row=el('div',undefined,'rt-config-product');row.append(image(p),el('strong',p.nome));const upload=field(row,'Foto do produto','file');upload.accept='image/*';upload.onchange=async()=>{try{upload.disabled=true;p.foto=await photo(upload.files[0]);render();}catch(e){notice(e);}finally{upload.disabled=false;}};row.append(btn('↑',()=>{if(index){[choices[index-1],choices[index]]=[choices[index],choices[index-1]];render();}}),btn('↓',()=>{if(index<choices.length-1){[choices[index+1],choices[index]]=[choices[index],choices[index+1]];render();}}),btn('Remover',()=>{choices=choices.filter(x=>x!==p);render();}));list.append(row);}};render();const add=section(form,'Escolher produtos para os botões da comanda');searchProducts(add,p=>{if(choices.some(x=>x.id===p.id))throw Error('Produto já está nos destaques.');if(choices.length>=20)throw Error('O limite é de 20 produtos destacados.');choices.push({id:p.id,nome:p.nome,foto:p.foto||''});render();},false);
 const printing=section(form,'Impressora da Rotisseria');const printer=select(printing,'Impressora para comprovantes',[['','Selecione uma impressora'],...data.impressoras.map(p=>[p.id,p.nome])],config.impressora_id);printing.append(btn('Cadastrar / conectar impressoras',abrirImpressoras),el('p','Usa o cadastro e o Print Agent existentes do ERP. O cupom fiscal segue o fluxo fiscal atual.','rt-muted'));submit(form,'Salvar configurações',async()=>{await rpc('config_salvar',{quantidade:Number(count.value),destaques:Number(highlights.value),produtos:choices.map(({id,nome,foto})=>({id,nome,foto})),impressora_id:printer.value||null});await refresh();notice('');});}
 async function start(){const a=acessoAtual();if(st.user!==a.userId){stop();st.user=a.userId;st.ctx=null;st.selected=null;st.detail=null;st.area='comandas';}await token();try{if(st.running)await st.running.catch(()=>{});st.ctx=await rpc('contexto');clearRecovery();if(st.selected)st.detail=await rpc('detalhe',{id:st.selected});shell();await changeArea(st.area);if(!st.channel){st.channel=supabase.channel('rotisseria:'+st.ctx.empresa_id).on('postgres_changes',{event:'*',schema:'public',table:'rotisseria_sinais',filter:'empresa_id=eq.'+st.ctx.empresa_id},()=>{if(!visible()||st.recovery!==null)return;clearTimeout(st.debounce);st.debounce=setTimeout(()=>refresh().catch(()=>{}),350);}).subscribe();}if(!st.timer)st.timer=setInterval(()=>{if(visible()&&st.recovery===null)refresh().catch(()=>{});},ROTISSERIA_INTERVALO_MS);}catch(e){root.replaceChildren(el('h2','Módulo Rotisseria'),el('p',e.transient?'Conexão instável. O ERP tentará reconectar automaticamente.':e.message),btn('Tentar novamente',async()=>{clearRecovery();await start();}));if(e.transient)scheduleRecovery(start);}}
 function stop(){st.epoch++;clearRecovery();clearInterval(st.timer);clearTimeout(st.debounce);st.timer=null;if(st.channel)supabase.removeChannel(st.channel);st.channel=null;st.pending=false;closeDialog();closeComanda();}
 return {start,stop};
}
