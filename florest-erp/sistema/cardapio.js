const $=id=>document.getElementById(id),money=n=>Number(n||0).toLocaleString('pt-BR',{style:'currency',currency:'BRL'}),token=new URLSearchParams(location.hash.slice(1)).get('loja')||'',endpoint=(/^(localhost|127\.0\.0\.1|\[::1\])$/.test(location.hostname)?'https://rvgglfsotqpkehekoksn':'https://etulhyboogqhyyevpnlo')+'.supabase.co/functions/v1/gastronomia-cardapio',key='florest-cardapio:'+token;
let catalog,cart=[],pending=null,receipt=null,busy=false,category='',polling=false,tableIdentity=null;try{const saved=JSON.parse(localStorage.getItem(key)||'{}');cart=saved.cart||[];pending=saved.pending||null;receipt=saved.receipt||null}catch{}
const confirmationProtocol='cardapio-confirmacao-v2';
// Tentativas recuperadas sem prova v2 de recusa são incertas, inclusive as gravadas pela versão antiga.
if(pending){pending.resultado=pending.protocolo===confirmationProtocol&&pending.resultado==='rejeitado'?'rejeitado':'incerto';pending.protocolo=confirmationProtocol;save()}
function save(){localStorage.setItem(key,JSON.stringify({cart,pending,receipt}))}function el(tag,text,cls){const e=document.createElement(tag);if(text!=null)e.textContent=text;if(cls)e.className=cls;return e}function button(text,fn,cls){const b=el('button',text,cls);b.type='button';b.onclick=()=>Promise.resolve().then(fn).catch(error);return b}function error(e){$('erro').textContent=e.message||String(e);let s=$('conteudo').querySelector('[role=status]');if(!s){s=el('p','','notice');s.setAttribute('role','status');$('conteudo').prepend(s)}s.textContent=e.message||String(e)}
function validConfirmation(data,chave){return data&&typeof data==='object'&&!Array.isArray(data)&&data.protocolo===confirmationProtocol&&data.chave===chave&&Number.isInteger(data.numero)&&data.numero>0&&['mesa','entrega','retirada'].includes(data.tipo)&&typeof data.segredo==='string'&&/^[a-f0-9]{64}$/.test(data.segredo)&&typeof data.total==='number'&&Number.isFinite(data.total)&&data.total>=0&&typeof data.pagamento_confirmado==='boolean'}
async function api(acao,dados={},chave=null){const r=await fetch(endpoint,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify({acao,token,dados,chave}),signal:AbortSignal.timeout(25000)});let data;try{data=await r.json()}catch{throw Error('Resultado desconhecido. Preserve a tentativa e repita a mesma confirmação.')}if(!r.ok||!data||data.error){const e=Error(typeof data?.error==='string'?data.error:'Não foi possível confirmar o resultado.');e.definitive=acao==='confirmar'&&r.status===422&&data?.protocolo===confirmationProtocol&&data.chave===chave&&data.resultado==='rejeitado'&&data.transacao==='revertida'&&data.codigo==='P0001';throw e}if(acao==='confirmar'&&!validConfirmation(data,chave))throw Error('Resposta incompleta ou incompatível. Preserve a tentativa e repita a mesma confirmação.');return data}
async function confirmPending(){if(!pending)throw Error('Não há confirmação pendente.');const attempt=pending,previouslyUnknown=attempt.resultado!=='novo'&&attempt.resultado!=='rejeitado';attempt.protocolo=confirmationProtocol;attempt.resultado='incerto';save();let response;try{response=await api('confirmar',attempt.dados,attempt.chave)}catch(e){if(pending===attempt){attempt.resultado=e.definitive&&!previouslyUnknown?'rejeitado':'incerto';save()}throw e}if(pending!==attempt)throw Error('A tentativa em andamento mudou. Reabra seu pedido para conferir.');receipt={...response,chave:attempt.chave};cart=[];pending=null;update();return response}
function discardRejectedAttempt(chave){if(!pending||pending.chave!==chave||pending.protocolo!==confirmationProtocol||pending.resultado!=='rejeitado')throw Error('O resultado continua pendente. Repita a mesma confirmação para recuperá-lo.');pending=null;save();cartView()}
function field(parent,name,type='text',value=''){const label=el('label',name),input=el(type==='select'?'select':type==='textarea'?'textarea':'input');input.id='campo-'+crypto.randomUUID();label.htmlFor=input.id;if(input.tagName==='INPUT')input.type=type;input.value=value;parent.append(label,input);return input}function select(parent,name,options){const s=field(parent,name,'select');for(const [v,t]of options){const o=el('option',t);o.value=v;s.append(o)}return s}function modal(title){$('conteudo').replaceChildren(el('h2',title));if(!$('modal').open)$('modal').showModal();return $('conteudo')}
function totals(type){const subtotal=cart.reduce((s,x)=>s+x.quantidade*x.preco,0),service=Math.round(subtotal*catalog.servico_percentual)/100,delivery=type==='entrega'?Number(catalog.taxa_entrega):0;return{subtotal,service,delivery,total:Math.round((subtotal+service+delivery)*100)/100}}
function update(){if(catalog&&!catalog.mesa)return deliveryUpdate();const n=cart.reduce((n,x)=>n+x.quantidade,0);$('ver-carrinho').textContent='Ver pedido ('+n+') · '+money(totals(catalog.mesa?'mesa':'retirada').total);$('acompanhar').hidden=!!catalog.mesa||!receipt;save()}
const normalizeMenuText=text=>text.normalize('NFD').replace(/[\u0300-\u036f]/g,'').toLocaleLowerCase('pt-BR');

// A identidade visual é exclusiva do link público da Gulícia.
const guliciaPhotos = new Map();
function loadGuliciaImages(){
 const photos={"72dde714-f3f3-4bba-a6f1-8f0721949148": 0, "a3ae4064-844f-4435-9300-65e71125c156": 0, "36e2945e-a5c1-434d-9027-bd83e9d88540": 1, "2cff9738-ae88-4222-aa65-40dceba7601d": 1, "339170c0-de35-489d-b15c-fd4d6c2773e5": 2, "af4cea06-fd6f-454c-a509-ca2a2349a55e": 2, "cc4577a5-a87e-4428-879c-2fc00ba1aa88": 3, "6d9edbf0-d5c6-4f6e-8add-9d1f6a28966e": 3, "15aaec36-5ec2-4d47-bb5a-b13321b0f569": 4, "d1ecf9f1-7697-48a5-b598-1e01cd688d33": 4, "34af170f-33c8-41e0-89b9-ea0e704e2b8f": 5, "0416f964-087b-439a-8b17-9f8038309197": 5, "39b67596-8707-4398-a85d-2a2513cf553b": 6, "0d3574cb-e946-432f-9f14-5413b0145009": 6, "b205a39a-0f24-424c-9e7b-a75d15f01f6a": 7, "7d10f26c-034a-4c15-add5-951d975561d1": 7, "0f8dec8f-d3e3-4fe7-8afe-3ae66a56162f": 8, "bed7ff2d-f08b-4937-a864-ee223a293072": 8, "451dbff7-010a-43c4-86c0-000d891b353c": 9, "b29ff4b1-b3f4-4528-8562-111f217d181b": 9, "b0f4ca25-c6f8-41a8-91e0-6b415f1c59fe": 10, "eb26cf42-859f-4072-b160-4c194a22cda9": 10, "5aa7891a-1b23-44c1-aa80-de74904c7c5e": 11, "cd98dead-780d-4ef7-b98b-6562a5cc48a0": 11, "f53b149f-bd47-478b-a422-f8a1871eab63": 12, "d7c892be-39ef-4dd6-8926-43118edd7340": 12, "d7a8506f-50a6-4c2d-9e0d-4959524e44d2": 13, "933cc066-1d6b-439a-b42d-2d45875d3611": 13, "95ae2826-745e-4ebe-864c-65ad74263cc5": 14, "f6afed53-a645-4fd9-830f-60d5e7ab2388": 14, "b1dda263-f37c-4d9a-b3c4-200d7ec0f26a": 15, "7663b8d0-af69-4271-a456-07f4fc6dcd9f": 15, "1377bb6a-1641-4b65-9f61-1ed82a6f32aa": 16, "a36ca9e1-9ae1-438e-8cd7-9c32e715f39e": 16, "cb179054-210f-44f3-a57a-07e828867f06": 17, "76bef987-a1f8-4447-9d23-0ca9cb9d0751": 17, "10434bc2-491d-4a8c-a160-5c26233da6c1": 18, "4f26ed20-86e2-4abf-945d-bff892736e5a": 18, "651f209b-790c-4eb4-b40a-30a7f5ae4e73": 19, "a8aa13ab-9c56-4af5-92a7-dbd33181d6c6": 19, "93d7416e-d05c-4dbf-bbf8-b1209fb14b9d": 20, "afe28eb8-2b74-444b-9be3-4dd6173c09cb": 20, "60397b1d-9dc0-40b2-8aff-ac754f5e955c": 21, "b20eda03-c46d-4ff4-9076-ddc2df25239e": 21, "c9d8e296-70c4-46a9-9567-ea30e511d320": 22, "bdcddf87-2483-4765-a6fc-fa5d49c51341": 22, "dba93a16-99a3-4aa1-a0fb-6845be61f18e": 23, "7b0738e8-b70d-45dd-96cc-adcb0043001d": 23, "140e764d-757c-49aa-ac73-c96e92e06c48": 24, "8d7b6859-a271-4a7b-bfb6-68050d9db809": 24, "30373b0b-e510-4ce7-867e-70df8fa36e5a": 25, "c4a70a0e-23cf-45c7-b07f-a98d32dd55d8": 25, "44fb5d4e-b4d0-4f7f-8b9e-5e45f35f5ca9": 26, "25c0f5a8-bcdd-4c1f-8abc-6f1d8b938f3a": 26, "38c62726-b21a-4cfc-8c38-a3bcd2892216": 27, "e8edb8af-5523-4e8a-819a-b0e51a28729b": 28, "7fd9008a-a7a9-493a-ab73-3f8dcc2c81e9": 29, "708173ed-a876-4430-a735-592411723988": 29, "744bf7d5-c4e0-421a-aa25-66b5449c8daa": 30, "9299c86c-358c-47af-9d98-8635f0e863b7": 30, "ea884953-fb4e-4dfe-be3c-975ffee90e4c": 31, "698969ec-5d43-40ba-b3b8-c122ed2891c2": 31, "0a406317-623f-431d-9f50-2976d5ac7407": 32, "d394bec9-ea80-4c58-93ab-dcfe5cc4c890": 32, "4b397cea-f89c-43b3-8abb-e9aa035e31a5": 33, "ddfa9ba7-5230-41de-98ba-c52a4784b39e": 33, "d8758daf-7897-4e37-81c4-452c86801652": 34, "32b043e6-b35c-4049-91c8-ce85e31ed02c": 34, "f2d7ae9a-46d1-45b8-963e-4ccddde63b06": 35, "b1458830-8b1a-4c97-98fc-b400b6e2c801": 35, "27fc68b4-b9ec-403f-8389-4fbf777b6fba": 36, "80f99050-ce6b-491e-942c-35b2f943dae2": 36, "58fd73e7-5e2d-4712-83e5-70c5ff3e49fe": 37, "c9ed1e4b-6ff4-4f63-ab22-23cdfffb60b4": 37, "c85147dd-73c1-4b7b-a58e-a6afa0485fd8": 38, "95f18c3a-3116-4d31-bd59-9fa368ac2e58": 39, "65ec2a09-71ad-4fd1-994e-d863be3b817c": 40, "d5a92627-6fdd-4fac-824a-b7fffc712ab7": 41, "537b3b4c-bd36-418c-86da-ed5e0a619e31": 42, "0f04f5fc-376f-43aa-b0e4-fae9dd99c400": 43, "01520ab3-11aa-4bbb-a73b-fa8c39dab99e": 44, "6e50c88b-bd94-4af2-9fb0-e313a1a04957": 45, "a14110cb-3957-4548-805e-7e3bf4793c36": 46, "0abeff83-4169-403e-b4c4-d580291938a5": 47, "2328ea6b-1958-423f-b131-d03967ff447a": 48, "85399702-5921-4942-b4d7-913413b34643": 49, "d7126cb5-61ee-4657-a11c-dcf4fe6ba0b6": 50, "fb54321c-20b9-46d7-9db3-9684478e9657": 51, "e6d0e4aa-206e-4bbd-bec3-8e1e68a74143": 52, "f7a6f258-dec5-4465-b53b-f2b42f87ef5f": 53, "c64891f0-fd0f-494b-8899-813bcf64e5c2": 54, "cfae8a60-2b25-4962-91fd-dc699c3f4559": 55, "2c629027-ab7e-4fca-82d2-f59c6f7bb54f": 56, "3918313c-ffc2-483c-b9ff-99c6d620489b": 57};
 for(let i=0;i<4;i++){
  const batch=fetch('./gulicia-'+i+'.json').then(r=>r.ok?r.json():{}).catch(()=>({}));
  for(const [id,n] of Object.entries(photos))if(n%4===i)guliciaPhotos.set(id,batch.then(images=>images[n]));
 }
}
function applyGuliciaTheme(){
 if(token!=='49feebb7e409438c815e81e4473e6684246a3d61f29b4f7fb1c4dd7e054f64af' || catalog.nome?.trim().toUpperCase()!=='GULICIA PASTELARIA')return;
 document.title='Pastelaria Gulícia · Cardápio';
 document.body.classList.add('gulicia');
 loadGuliciaImages();
 document.querySelector('header small').textContent='CARDÁPIO DIGITAL';
 const logo=el('img',null,'gulicia-logo');
 logo.src='./assets/gulicia-logo.webp';
 logo.alt='Pastelaria Gulícia';
 logo.width=511;
 logo.height=474;
 $('nome').replaceChildren(logo);
 const style=document.createElement('style');
 style.textContent=`
 body.gulicia{background:#fff4e2;color:#301717;min-height:100vh}
 .gulicia header{background:radial-gradient(ellipse at 50% 0%,#fff6d8,#ffe7bc 75%);color:#541b19;border-bottom:4px solid #a31e24;text-align:center;padding-block:16px 18px}
 .gulicia header small{display:block;color:#841a20;letter-spacing:.25em;font-weight:900}
 .gulicia h1{margin:6px auto 0}
 .gulicia-logo{display:block;width:clamp(140px,34vw,198px);height:auto;margin-inline:auto}
 .gulicia #mesa{margin:6px auto;font-size:14px}
 .gulicia header input{max-width:620px;background:#fffdf7;border-color:#bd8e74;color:#301717}
 .gulicia nav,.gulicia footer{background:#fff4e2;border-color:#e6c6a6}
 .gulicia nav:has(button:only-child){display:none}
 .gulicia main{grid-template-columns:repeat(auto-fit,minmax(min(100%,310px),1fr));gap:12px}
 .gulicia .product{background:#fffdf8;border:1px solid #e6c6a6;border-radius:14px}
 .gulicia .product:has(.photo-empty){display:block}.gulicia .photo-empty,.gulicia .info p{display:none}
 .gulicia .product .info{display:grid;width:100%;max-width:none;grid-template-columns:1fr auto;align-items:center;padding:16px}
 .gulicia .info h3{grid-column:1/-1;line-height:1.3;align-self:start;overflow-wrap:anywhere}
 .gulicia .price{color:#85191f;font-size:22px}
 .gulicia button:not(.secondary){background:#ffc934;color:#351916}
 .gulicia button.secondary,.gulicia nav button:not(.active){background:#f5ddc1;color:#591d1a}
 .gulicia nav button.active,.gulicia #ver-carrinho{background:#a31e24;color:#fff}
 .gulicia .gulicia-title{grid-column:1/-1;background:linear-gradient(100deg,#a31e24,#74151a);color:#fff8ea;padding:10px 16px;border-left:5px solid #ffce27;margin:10px 0 0;font-size:19px;text-transform:uppercase;letter-spacing:.04em}
 .gulicia .product:has(img){display:grid;grid-template-columns:36% 1fr;align-items:stretch}
 .gulicia .product img{padding:0;background:#fff1d7;height:100%;min-height:135px;width:100%;object-fit:contain}
 .gulicia .product:has(img) .info{padding:12px;gap:8px}
 .gulicia .product:has(img) button{padding:10px;min-height:40px;font-size:14px}
 .gulicia .product:has(img) .price{font-size:18px}
 @media(max-width:370px){.gulicia .product:has(img) .info{display:flex;align-items:start}}
 .gulicia dialog,.gulicia.delivery-menu .delivery-order{color:#301717;background:#fffdf8;border-color:#e6c6a6}
 .gulicia .summary,.gulicia.delivery-menu .delivery-order .summary{background:#fff0d9}
 .gulicia #erro{color:#8a1820}
 .gulicia :focus-visible{outline:3px solid #7c1722;outline-offset:2px}
 `;
 document.head.append(style);
}
function guliciaSection(p){
 if(p.nome.startsWith('Combo '))return 'Combos';
 if(p.nome.startsWith('Adicional '))return 'Adicionais';
 if(p.nome.startsWith('Pastel Especial'))return 'Especial Gulícia';
 if(p.nome.startsWith('Pastel '))return 'Pastéis';
 return 'Bebidas';
}

function applySpettosTheme(){
 if(catalog.nome?.trim().toLocaleUpperCase('pt-BR')!=='SPETTOS DAY')return;
 document.body.classList.add('spettos-day');
 const brand=el('div',null,'spettos-brand');
 brand.setAttribute('role','img');
 brand.setAttribute('aria-label','Spettos Day, Bar e Petiscaria');
 $('nome').before(brand);
 $('nome').textContent='Cardápio';
 document.title='Cardápio · Spettos Day';
}
function spettosCategoryOrder(a,b){
 const preferred=['espetos','porcoes','pratos executivos'];
 const rank=c=>{const index=preferred.indexOf(normalizeMenuText(c.nome));return index<0?(c.ordem||0)+preferred.length:index};
 return rank(a)-rank(b);
}
function render(){if(catalog.mesa&&!tableIdentity)return;const themed=document.body.classList.contains('spettos-day'),term=$('busca').value.trim().toLocaleLowerCase(),cats=catalog.categorias||[],ids=category?new Set([category]):null;if(ids){let size;do{size=ids.size;for(const c of cats)if(ids.has(c.pai))ids.add(c.id)}while(ids.size!==size)}const rows=catalog.produtos.filter(p=>themed?(!ids||ids.has(p.categoria))&&normalizeMenuText(p.nome).includes(normalizeMenuText(term)):term?p.nome.toLocaleLowerCase().includes(term):!ids||ids.has(p.categoria));for(const b of $('categorias').children)b.classList.toggle('active',b.dataset.category===category);const products=$('produtos');
products.replaceChildren();
const destinations=new Map();
if(themed){
 const count=el('p',rows.length===1?'1 produto':rows.length+' produtos','spettos-count');
 count.setAttribute('role','status');
 products.append(count);
 const groups=[...cats].sort(spettosCategoryOrder);
 for(const group of [...groups,{id:null,nome:'Outros produtos'}]){
  if(!rows.some(p=>(cats.some(c=>c.id===p.categoria)?p.categoria:null)===group.id))continue;
  const section=el('section',null,'spettos-section'),grid=el('div',null,'spettos-grid');
  section.append(el('h2',group.nome),grid);
  products.append(section);
  destinations.set(group.id,grid);
 }
}
let lastSection='';
for(const p of rows){
 if(document.body.classList.contains('gulicia')&&!cats.length){
  const section=guliciaSection(p);
  if(lastSection!==section)products.append(el('h2',section,'gulicia-title'));
  lastSection=section;
 }
 const card=el('article',null,'product');if(p.foto?.startsWith('https://')){const img=el('img');img.src=p.foto;img.alt=p.nome;img.loading='lazy';img.referrerPolicy='no-referrer';card.append(img)}else if(guliciaPhotos.has(p.produto_id)){
 const img=el('img');img.alt='';img.loading='lazy';card.append(img);
 guliciaPhotos.get(p.produto_id).then(src=>{if(src&&src.startsWith('data:image/webp;base64,'))img.src=src;else img.remove()});
}else card.append(el('div',themed?'Sem foto cadastrada':p.nome[0],'photo-empty'));const info=el('div',null,'info');info.append(el('h3',p.nome),el('p',cats.find(c=>c.id===p.categoria)?.nome||'Cardápio'),el('div',money(p.preco),'price'),button('Escolher',()=>choose(p)));card.append(info);(destinations.get(p.categoria)||destinations.get(null)||products).append(card)}if(!rows.length)$('produtos').append(el('p','Nenhum produto disponível nesta seleção.'))}
function choose(p){if(!catalog.mesa)return deliveryChoose(p);if(catalog.mesa&&!tableIdentity)return tableIdentify();if(catalog.mesa&&(pending||cart.length))return tableCart();if(pending)throw Error('Resolva a confirmação pendente no carrinho antes de alterar o pedido.');const body=modal(p.nome),form=el('form');body.append(form,el('p','Preço-base '+money(p.preco)+'. Opções incluídas, sem adicional separado.'));const qty=field(form,'Quantidade','number',1);qty.min=1;qty.max=100;qty.step=1;qty.required=true;const choices=[];for(const g of p.grupos){form.append(el('h3',g.nome+' · escolha de '+g.minimo+' a '+g.maximo));for(let i=0;i<g.maximo;i++){const s=select(form,'Opção '+(i+1),[['','Selecione'],...g.opcoes.map(o=>[o.produto_id,o.nome])]);s.required=i<g.minimo;choices.push({g:g.id,nome:g.nome,s})}}const obs=field(form,'Observação','textarea');obs.maxLength=150;const add=el('button',catalog.mesa?'Enviar pedido':'Adicionar ao pedido');add.type='submit';form.append(add);form.onsubmit=async e=>{e.preventDefault();if(busy||!form.reportValidity())return;cart.push({bar_produto_id:p.id,nome:p.nome,preco:Number(p.preco),quantidade:Number(qty.value),observacao:obs.value,escolhas:choices.filter(x=>x.s.value).map(x=>({grupo_id:x.g,produto_id:x.s.value,nome:x.s.selectedOptions[0].textContent,grupo:x.nome}))});update();if(catalog.mesa){await tableSend();return}$('modal').close()}}
function cartView(){if(catalog.mesa)return tableCart();return deliveryCheckout()}
async function tracking(){if(catalog.mesa)return tableSuccess();if(!receipt||polling)return;polling=true;try{const r=await api('acompanhar',{segredo:receipt.segredo},receipt.chave),body=modal('Pedido #'+r.numero);body.append(el('p',(r.tipo==='mesa'?'Pedido enviado à sua mesa':r.tipo==='entrega'?'Entrega':'Retirada')+' · '+({pendente:'Recebido pelo estabelecimento',aguardando_retirada:'Pronto para retirada',aguardando_despacho:'Pronto, aguardando saída',saiu_entrega:'Saiu para entrega',retirado:'Retirado',entregue:'Entregue'}[r.andamento]||r.andamento)),el('p','Situação: '+r.estado),el('p','Valor deste pedido: '+money(r.total_pedido)),el('p',r.pagamento_confirmado?'Pagamento confirmado pelo estabelecimento.':'Forma escolhida: '+r.forma_escolhida+'. Confira o pagamento com o estabelecimento.'));body.append(button('Atualizar acompanhamento',tracking,'secondary'))}catch(e){error(e)}finally{polling=false}}

// O número da mesa vem somente do catálogo resolvido pelo token existente.
function tableIdentify(){
 try{const saved=JSON.parse(sessionStorage.getItem(key+':identificacao')||'null');if(saved&&saved.nome?.trim().length>=2&&saved.nome.length<=160&&/^[0-9]{10,13}$/.test(String(saved.telefone||'').replace(/\D/g,'')))tableIdentity={nome:saved.nome.trim(),telefone:saved.telefone}}catch{}
 const locked=!tableIdentity;for(const id of ['busca','categorias','produtos','ver-carrinho'])$(id).hidden=locked;$('acompanhar').hidden=true;$('fechar').hidden=locked;
 if(!locked){render();update();return}
 const body=modal('Identifique-se para acessar a Mesa '+catalog.mesa),form=el('form');body.append(form);
 const name=field(form,'Seu nome'),phone=field(form,'Telefone com DDD','tel');name.required=phone.required=true;name.minLength=2;name.maxLength=160;phone.maxLength=20;phone.autocomplete='tel';name.autocomplete='name';
 body.append(el('p','Seus dados identificam os pedidos desta sessão. O estabelecimento vincula seu cadastro ao confirmar o pedido.'));
 const submit=el('button','Acessar cardápio');submit.type='submit';form.append(submit);
 form.onsubmit=e=>{e.preventDefault();name.setCustomValidity(name.value.trim().length<2?'Informe seu nome.':'');phone.setCustomValidity(/^[0-9]{10,13}$/.test(phone.value.replace(/\D/g,''))?'':'Informe telefone com DDD.');if(!form.reportValidity())return;tableIdentity={nome:name.value.trim(),telefone:phone.value};try{sessionStorage.setItem(key+':identificacao',JSON.stringify(tableIdentity))}catch{}$('modal').close();tableIdentify()};name.oninput=()=>name.setCustomValidity('');phone.oninput=()=>phone.setCustomValidity('');
}
function tableSuccess(){const body=modal('Pedido enviado com sucesso!');body.append(button('Voltar ao cardápio',()=>{$('modal').close();render()}));$('erro').textContent='';}
function tableCart(){
 if(!tableIdentity)return tableIdentify();const body=modal(pending?'Recuperar envio à mesa':'Seu pedido');
 if(!cart.length&&!pending){body.append(el('p','Seu carrinho está vazio.'));return}
 for(const [i,x]of cart.entries()){const row=el('div',null,'cart-row');row.append(el('b',x.quantidade+' × '+x.nome+' · '+money(x.quantidade*x.preco)));for(const c of x.escolhas||[])row.append(el('p',c.grupo+': '+c.nome));if(x.observacao)row.append(el('p',x.observacao));if(!pending)row.append(button('Remover',()=>{cart.splice(i,1);update();tableCart()},'secondary'));body.append(row)}
 body.append(el('b','Total: '+money(pending?pending.dados.expected_total:totals('mesa').total)));
 const send=button(pending?'Repetir envio pendente':'Enviar pedido',tableSend);send.disabled=busy;body.append(send);
 if(pending){body.append(el('p','Repita para recuperar o resultado com a mesma chave e os mesmos dados, sem duplicar o pedido.','notice'));if(pending.resultado==='rejeitado'){const chave=pending.chave;body.append(button('Revisar após recusa confirmada',()=>discardRejectedAttempt(chave),'secondary'))}}
}
async function tableSend(){
 if(busy)return;if(!tableIdentity)return tableIdentify();if(!pending&&!cart.length)return;
 if(!pending){pending={chave:crypto.randomUUID(),protocolo:confirmationProtocol,resultado:'novo',dados:{tipo:'mesa',nome:tableIdentity.nome,telefone:tableIdentity.telefone,expected_total:totals('mesa').total,itens:cart.map(x=>({bar_produto_id:x.bar_produto_id,quantidade:x.quantidade,preco:x.preco,observacao:x.observacao,escolhas:x.escolhas.map(c=>({grupo_id:c.grupo_id,produto_id:c.produto_id}))}))}};save()}
 busy=true;for(const input of $('conteudo').querySelectorAll('button,input,select,textarea'))input.disabled=true;
 try{await confirmPending();tableSuccess()}catch(e){tableCart();error(e)}finally{busy=false;for(const b of $('conteudo').querySelectorAll('button'))b.disabled=false}
}

// Fluxo exclusivo do link geral; as rotinas de mesa permanecem independentes.
let deliveryDraft={},deliveryStorageWarning='';
const deliveryMethods=['Dinheiro','Pix','Cartão de Débito','Cartão de Crédito'];
function deliveryPersist(required=false){try{save();deliveryStorageWarning='';return true}catch{deliveryStorageWarning='Não foi possível salvar o pedido neste navegador. Libere o armazenamento antes de enviar.';if(required)throw Error(deliveryStorageWarning);return false}}
function deliveryDraftSave(){try{sessionStorage.setItem(key+':checkout',JSON.stringify(deliveryDraft))}catch{}}
function deliveryInit(){
 document.body.classList.add('delivery-menu');
 try{deliveryDraft=JSON.parse(sessionStorage.getItem(key+':checkout')||'null')||JSON.parse(sessionStorage.getItem(key+':identificacao')||'{}')}catch{deliveryDraft={}}
 if(!deliveryDraft||typeof deliveryDraft!=='object'||Array.isArray(deliveryDraft))deliveryDraft={};
 if(!['entrega','retirada'].includes(deliveryDraft.tipo)||catalog[deliveryDraft.tipo]===false)deliveryDraft.tipo=catalog.entrega?'entrega':'retirada';
 if(!Array.isArray(cart))cart=[];
 // Uma recusa comprovada pode voltar à edição. Um resultado incerto conserva a tentativa.
 deliveryReleaseRejected();
}
function deliveryItems(){return pending?pending.dados.itens.map(x=>({...x,nome:catalog.produtos.find(p=>p.id===x.bar_produto_id)?.nome||'Produto do pedido',escolhas:x.escolhas||[]})):cart}
function deliveryReleaseRejected(){if(pending?.protocolo===confirmationProtocol&&pending.resultado==='rejeitado'){
 if(!cart.length)cart=deliveryItems();pending=null;deliveryPersist();return true
}return false}
function deliveryTotals(){return totals(deliveryDraft.tipo||'retirada')}
function deliveryUpdate(){
 const items=deliveryItems(),n=items.reduce((sum,x)=>sum+Number(x.quantidade),0);$('ver-carrinho').textContent=(pending?'Recuperar envio pendente':'Finalizar pedido')+' ('+n+') · '+money(pending?pending.dados.expected_total:deliveryTotals().total);$('acompanhar').hidden=!receipt;
 deliveryPersist();deliverySummary($('checkout-resumo'),!pending&&!busy);const send=$('checkout-enviar');if(send)send.disabled=busy||(!pending&&!cart.length);
}
function deliverySummary(parent,editable=false){
 if(!parent)return;parent.replaceChildren(el('h3','Resumo do pedido'));
 const items=deliveryItems();if(!items.length){parent.append(el('p','Nenhum produto selecionado. Volte ao cardápio para acrescentar produtos.'));return}
 for(const [i,x]of items.entries()){
  const row=el('div',null,'delivery-item'),info=el('div');info.append(el('b',x.nome),el('p',money(x.preco)+' por unidade · Subtotal '+money(x.quantidade*x.preco)));
  if(x.observacao)info.append(el('p',x.observacao));for(const c of x.escolhas||[])if(c.nome)info.append(el('p',(c.grupo?c.grupo+': ':'')+c.nome));row.append(info);
  if(editable&&!pending){const qty=field(row,'Quantidade de '+x.nome,'number',x.quantidade);qty.min=1;qty.max=100;qty.step=1;qty.required=true;qty.onchange=()=>{if(busy||pending)return;const value=Number(qty.value);qty.setCustomValidity(Number.isInteger(value)&&value>=1&&value<=100?'':'Informe uma quantidade de 1 a 100.');if(!qty.reportValidity())return;cart[i].quantidade=value;deliveryUpdate()};row.append(button('Remover '+x.nome,()=>{if(busy||pending)return;cart.splice(i,1);deliveryUpdate()},'secondary'))}else row.append(el('span','Quantidade: '+x.quantidade));
  parent.append(row);
 }
 if(pending){parent.append(el('b','Total da tentativa: '+money(pending.dados.expected_total)));return}
 const t=deliveryTotals(),box=el('div',null,'summary');box.append(el('div','Subtotal dos itens: '+money(t.subtotal)));if(t.service)box.append(el('div','Serviço '+catalog.servico_percentual+'%: '+money(t.service)));if(deliveryDraft.tipo==='entrega')box.append(el('div','Taxa de entrega: '+money(t.delivery)));box.append(el('b','Total: '+money(t.total)));parent.append(box);
}
function deliveryChoose(p){
 if(busy)return;if(pending&&!deliveryReleaseRejected())return deliveryCheckout();
 const body=modal(p.nome),form=el('form',null,'delivery-product-form');body.append(form);const qty=field(form,'Quantidade','number',1);qty.min=1;qty.max=100;qty.step=1;qty.required=true;const choices=[];
 for(const g of p.grupos||[]){form.append(el('h3',g.nome+' · escolha de '+g.minimo+' a '+g.maximo));for(let i=0;i<g.maximo;i++){const s=select(form,'Opção '+(i+1),[['','Selecione'],...g.opcoes.map(o=>[o.produto_id,o.nome])]);s.required=i<g.minimo;choices.push({g:g.id,nome:g.nome,s})}}
 const obs=field(form,'Observação (opcional)','textarea');obs.rows=2;obs.maxLength=150;const add=el('button','Adicionar ao pedido');add.type='submit';form.append(add);
 form.onsubmit=e=>{e.preventDefault();if(busy||pending||!form.reportValidity())return;cart.push({bar_produto_id:p.id,nome:p.nome,preco:Number(p.preco),quantidade:Number(qty.value),observacao:obs.value,escolhas:choices.filter(x=>x.s.value).map(x=>({grupo_id:x.g,produto_id:x.s.value,nome:x.s.selectedOptions[0].textContent,grupo:x.nome}))});deliveryUpdate();$('modal').close();$('erro').textContent=''};
}
function deliveryCheckout(){
 if(busy)return;deliveryReleaseRejected();const body=modal(pending?'Recuperar envio pendente':'Finalizar pedido');
 if(!cart.length&&!pending){body.append(el('p','Escolha pelo menos um produto para finalizar.'));return}
 const form=el('form',null,'delivery-checkout');form.noValidate=true;body.append(form);const fields={},messages={};
 function input(name,label,type='text',required=false,options){const wrap=el('div',null,'delivery-field'),id='checkout-'+name,lab=el('label',label+(required?' *':'')),node=el(options?'select':'input');node.id=id;lab.htmlFor=id;if(!options)node.type=type;else for(const [value,text]of options){const option=el('option',text);option.value=value;node.append(option)}node.value=deliveryDraft[name]||'';node.required=required;
  const message=el('small',null,'field-error');message.id=id+'-erro';node.setAttribute('aria-describedby',message.id);wrap.append(lab,node,message);form.append(wrap);fields[name]=node;messages[name]=message;
  node.oninput=()=>{deliveryDraft[name]=node.value;deliveryDraftSave();node.removeAttribute('aria-invalid');message.textContent=''};return node;
 }
 const type=input('tipo','Tipo de pedido','text',true,[...(catalog.entrega?[['entrega','Entrega']]:[]),...(catalog.retirada?[['retirada','Retirada no estabelecimento']]:[])]);
 const name=input('nome','Nome do cliente','text',true),phone=input('telefone','Telefone com DDD','tel',true);name.maxLength=160;name.autocomplete='name';phone.maxLength=20;phone.autocomplete='tel';
 const street=input('rua','Rua/Avenida','text',true),number=input('numero_endereco','Número (ou S/N)','text',true),district=input('bairro','Bairro','text',true),ref=input('referencia','Complemento ou referência (opcional)');street.maxLength=200;number.maxLength=20;district.maxLength=120;ref.maxLength=300;
 const method=input('forma','Forma de pagamento','text',true,[['','Selecione'],...deliveryMethods.map(x=>[x,x])]);
 const summary=el('section',null,'delivery-checkout-summary'),notice=el('p',null,'notice');summary.id='checkout-resumo';notice.setAttribute('role','status');form.append(summary,notice,el('p','A forma escolhida não confirma pagamento. O estabelecimento confirma o recebimento.','delivery-help'));
 function show(){const delivery=type.value==='entrega';for(const f of [street,number,district,ref]){f.parentElement.hidden=!delivery;f.required=delivery&&f!==ref;if(!delivery){f.removeAttribute('aria-invalid');messages[Object.keys(fields).find(k=>fields[k]===f)].textContent=''}}deliveryDraft.tipo=type.value;deliveryDraftSave();deliveryUpdate()}
 type.onchange=()=>{deliveryDraft.tipo=type.value;show()};show();
 const submit=el('button',pending?'Repetir envio pendente':'Enviar pedido','wide');submit.type='submit';submit.id='checkout-enviar';form.append(submit);
 if(pending){for(const [n,f]of Object.entries(fields)){f.value=pending.dados[n]||'';f.disabled=true}type.value=pending.dados.tipo;for(const f of [street,number,district,ref])f.parentElement.hidden=type.value!=='entrega';if(pending.dados.endereco)summary.append(el('p','Endereço enviado: '+pending.dados.endereco));notice.textContent='O resultado anterior ainda não foi confirmado. Repita a mesma tentativa para recuperar o pedido, sem duplicar. Os dados enviados serão preservados.'}
 const back=button('Continuar escolhendo produtos',()=>{$('modal').close();render()},'secondary');back.disabled=!!pending;body.append(back);
 function invalid(n,message){messages[n].textContent=message;fields[n].setAttribute('aria-invalid','true')}
 function validate(){for(const n of Object.keys(fields)){messages[n].textContent='';fields[n].removeAttribute('aria-invalid')}if(name.value.trim().length<2)invalid('nome','Informe seu nome (pelo menos 2 caracteres).');if(!/^(?:55)?[1-9][0-9][0-9]{8,9}$/.test(phone.value.replace(/\D/g,'')))invalid('telefone','Informe um telefone válido com DDD.');if(!deliveryMethods.includes(method.value))invalid('forma','Selecione uma forma de pagamento.');if(!['entrega','retirada'].includes(type.value)||catalog[type.value]===false)invalid('tipo','Selecione um tipo de pedido disponível.');if(type.value==='entrega'){if(street.value.trim().length<2)invalid('rua','Informe a rua ou avenida.');if(!/^(?:[0-9]+[A-Za-z0-9 /.-]*|S\s*\/?\s*N)$/i.test(number.value.trim()))invalid('numero_endereco','Informe o número ou S/N quando não houver número.');if(district.value.trim().length<2)invalid('bairro','Informe o bairro.')}const first=Object.keys(fields).find(n=>fields[n].getAttribute('aria-invalid')==='true');if(first){fields[first].focus();return false}const quantity=summary.querySelector('input:invalid');if(quantity)quantity.reportValidity();return !quantity}
 form.onsubmit=async e=>{
  e.preventDefault();if(busy)return;if(!pending&&!cart.length){notice.textContent='Acrescente pelo menos um produto antes de enviar.';return}if(!pending&&!validate())return;
  for(const [n,f]of Object.entries(fields))if(!pending)deliveryDraft[n]=f.value;deliveryDraftSave();
  if(!pending){const delivery=type.value==='entrega';pending={chave:crypto.randomUUID(),protocolo:confirmationProtocol,resultado:'novo',dados:{tipo:type.value,nome:name.value.trim(),telefone:phone.value,rua:delivery?street.value.trim():'',numero_endereco:delivery?number.value.trim():'',bairro:delivery?district.value.trim():'',endereco:delivery?street.value.trim()+', '+number.value.trim()+' — '+district.value.trim():'',referencia:delivery?ref.value.trim():'',forma:method.value,expected_total:deliveryTotals().total,itens:cart.map(x=>({bar_produto_id:x.bar_produto_id,quantidade:x.quantidade,preco:x.preco,observacao:x.observacao,escolhas:x.escolhas.map(c=>({grupo_id:c.grupo_id,produto_id:c.produto_id}))}))}}}
  busy=true;submit.disabled=true;back.disabled=true;for(const f of Object.values(fields))f.disabled=true;notice.textContent='Enviando pedido…';deliveryUpdate();
  try{await deliveryConfirmPending();deliverySuccess()}
  catch(e){notice.textContent=e.message||'Não foi possível confirmar o envio.';if(pending?.resultado==='rejeitado'){deliveryReleaseRejected();submit.textContent='Enviar pedido';for(const f of Object.values(fields))f.disabled=false;back.disabled=false}else{submit.textContent='Repetir envio pendente';back.disabled=true}deliveryUpdate()}
  finally{busy=false;deliveryUpdate()}
 };
}
async function deliveryConfirmPending(){
 const attempt=pending;if(!attempt)throw Error('Não há envio pendente.');const previouslyUnknown=attempt.resultado!=='novo'&&attempt.resultado!=='rejeitado';attempt.protocolo=confirmationProtocol;
 // A chave e o conteúdo precisam estar salvos ANTES de qualquer requisição.
 deliveryPersist(true);attempt.resultado='incerto';deliveryPersist(true);let response;
 try{response=await api('confirmar',attempt.dados,attempt.chave)}catch(e){if(pending===attempt){attempt.resultado=e.definitive&&!previouslyUnknown?'rejeitado':'incerto';deliveryPersist()}throw e}
 if(pending!==attempt)throw Error('A tentativa em andamento mudou. Reabra a finalização.');receipt={...response,chave:attempt.chave};cart=[];pending=null;deliveryUpdate();return response;
}
function deliverySuccess(){const body=modal('Pedido recebido com sucesso!');body.append(el('p','Seu pedido foi recebido pelo estabelecimento.'),button('Voltar ao cardápio',()=>{$('modal').close();render()}));$('erro').textContent=''}

$('fechar').onclick=()=>{if(!busy&&(!catalog.mesa||tableIdentity))$('modal').close()};$('modal').addEventListener('cancel',e=>{if(busy||(catalog.mesa&&!tableIdentity))e.preventDefault()});$('busca').oninput=render;$('ver-carrinho').onclick=cartView;$('acompanhar').onclick=tracking;
try{if(!/^[a-f0-9]{64}$/.test(token))throw Error('Use o link ou QR Code fornecido pelo estabelecimento.');catalog=await api('catalogo');$('nome').textContent=catalog.nome;applySpettosTheme();applyGuliciaTheme();$('mesa').textContent=catalog.mesa?'Você está na Mesa '+catalog.mesa:catalog.entrega&&catalog.retirada?'Entrega e retirada':catalog.entrega?'Entrega':'Retirada no estabelecimento';const nav=$('categorias');const all=button('Todos',()=>{category='';render()});all.dataset.category='';const themed=document.body.classList.contains('spettos-day');const categories=[...catalog.categorias].sort(themed?spettosCategoryOrder:(a,b)=>(a.ordem||0)-(b.ordem||0));if(!themed)nav.append(all);else category=categories[0]?.id||'';for(const c of categories){const b=button((c.pai?'↳ ':'')+c.nome,()=>{category=c.id;render()});b.dataset.category=c.id;nav.append(b)}if(themed)nav.append(all);
if(document.body.classList.contains('gulicia')){
 nav.append(all);
}
if(catalog.mesa)tableIdentify();else{deliveryInit();render();update()}}catch(e){$('nome').textContent='Cardápio indisponível';error(e)}

