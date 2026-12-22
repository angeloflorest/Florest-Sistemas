import {normalizeOrder} from './99food/normalize.mjs?v=repasse99';
const labels={100:'Novo · aguardando confirmação',200:'Confirmado',400:'Despachado · em entrega',500:'Entregador no endereço',600:'Concluído'};
const closedTest=o=>o.ambiente==='teste'&&!!o.teste_encerrado_em&&o.status_99food!==600&&!(o.status_99food>=900);
const platformDelivery=o=>o.detalhe?.delivery_type===1&&o.detalhe?.fulfillment_mode!==1;
const finished=o=>closedTest(o)||o.status_99food===600||o.status_99food>=900;
const inTransit=o=>platformDelivery(o)&&[400,500].includes(o.status_99food)&&!finished(o);
const stateLabel=order=>platformDelivery(order)&&order.status_99food===600?'Entregue · confirmado pela 99Food':inTransit(order)?(order.status_99food===500?'Em entrega · no endereço':'Coletado · em entrega'):closedTest(order)?'Teste encerrado no ERP':order.status_99food===200&&order.pronto?(order.detalhe?.delivery_type===1?'Pronto · aguardando coleta':'Pronto'):order.status_99food>=900?(order.status_99food===922?'Cancelado · prazo de confirmação expirado (922)':'Cancelado · '+order.status_99food):(labels[order.status_99food]||(order.estado==='aceito'?'Aceito na 99Food':'Recebido · aguardando consulta'));
const unavailable=order=>order.status_99food==null&&/12004/.test(order.ultimo_erro||'');
const money=value=>new Intl.NumberFormat('pt-BR',{style:'currency',currency:'BRL'}).format(Number(value||0)/100);
const reasons=[[1010,'Produto esgotado'],[1020,'Loja fechada'],[1030,'Loja sem capacidade de preparo'],[1040,'Acidente ou falta de energia'],[1050,'Problema do cliente'],[1060,'Sem entregador'],[1070,'Cardápio precisa ser atualizado'],[1071,'Fora da área de entrega'],[1072,'Endereço em área insegura'],[1073,'Suspeita de fraude'],[1074,'Dúvida sobre taxas ou promoções'],[1080,'Outro motivo']];
export async function mountSandbox99Food(root,{list,accept,invoke,current,closed=false,transit=false,onTransit=null,canCancel=false,canReceive=false,sharedGrid=false,onCount=()=>{},day=null,showDiagnostics=false}){
 const el=(tag,text,className)=>{const n=document.createElement(tag);if(text!==undefined)n.textContent=text;if(className)n.className=className;return n};
 const section=el('section','','gs-card'),message=el('p','','gs-meta'),orders=sharedGrid?root:el('div','','gs-grid gs-orders-compact');let managed=[],initialRender=true;
 message.setAttribute('role','status');message.hidden=true;
 if(!sharedGrid){section.append(message,orders);root.append(section)}
 const diagnostics=el('details'),diagnosticTitle=el('summary'),diagnosticBody=el('div');diagnostics.append(diagnosticTitle,diagnosticBody);diagnostics.hidden=true;if(showDiagnostics&&!sharedGrid)section.append(diagnostics);
 const formatter=new Intl.DateTimeFormat('pt-BR',{dateStyle:'short',timeStyle:'short',timeZone:'America/Sao_Paulo'});
 const active=()=>current()&&(initialRender||(sharedGrid?root:section).isConnected);
 const notify=text=>{message.textContent=text;message.hidden=!text;if(sharedGrid&&text&&!message.isConnected){root.append(message);managed.push(message)}};
 const call=(action,values={})=>invoke?invoke(action,values):accept(values.order_id);
 let busy=false;
 function button(parent,label,fn){const b=el('button',label,'gs-btn');b.type='button';b.onclick=async()=>{if(!active()||busy)return;busy=true;b.disabled=true;try{await fn()}catch(e){if(active())notify(e.message||'Não foi possível concluir.')}finally{busy=false;b.disabled=false}};parent.append(b);return b}
 async function send(order,action,payload={}){
  const dialog=root.querySelector('.gs-99food-dialog[open]');if(dialog)dialog.dataset.editing='false';
  notify('Enviando operação à 99Food…');
  const result=await call(action,{order_id:order.order_id,chave:crypto.randomUUID(),payload,ambiente:order.ambiente??'teste'});
  if(!active())return;
  notify(result.erro||'Operação registrada. Aguardando confirmação da 99Food.');
  await refresh();
 }
 function field(parent,label,choices){const wrap=el('label',label),input=el(choices?'select':'input');if(choices)for(const [value,text]of choices){const option=el('option',text);option.value=String(value);input.append(option)}wrap.append(input);parent.append(wrap);return input}
 function actionForm(card,title,build){const box=el('details'),summary=el('summary',title),form=el('form','','gs-form-grid');box.append(summary,form);card.append(box);build(form)}
 function submit(form,label,fn){const b=el('button',label,'gs-btn');b.type='submit';form.append(b);form.onsubmit=async event=>{event.preventDefault();if(busy||!active())return;busy=true;b.disabled=true;try{await fn()}catch(e){if(active())notify(e.message||'Não foi possível enviar.')}finally{busy=false;b.disabled=false}}}
 function customerName(a={}){
  const name=(a?.name||[a?.first_name,a?.last_name].filter(Boolean).join(' ')).trim();
  return /^privacy protection$/i.test(name)?'':name;
 }
 function overview(parent,order){
  const d=order.detalhe??{},a=d.receive_address||{};
  const mode=d.fulfillment_mode===1||d.delivery_type===0?'Retirada':d.delivery_type===1?'Entrega 99Food':d.delivery_type===2?'Entrega da loja':'Aguardando modalidade';
  const line=(tag,value)=>{if(value){const node=el(tag,value);node.style.cssText='display:block;margin:4px 0;overflow-wrap:anywhere';parent.append(node)}};
  line('strong',stateLabel(order)+' · '+mode);
  line('div',[customerName(a),a.virtual_phone_number||a.phone].filter(Boolean).join(' · '));
  line('div',[a.poi_address||a['formatted Address'],a.house_number,a.complement,a.reference].filter(Boolean).join(' · '));
  items(parent,d.order_items);
  if(d.remark)line('strong','Observação: '+d.remark);
 }
 function items(parent,lines,depth=0){
  if(depth>8)return;
  const ul=el('ul');ul.style.cssText='margin:6px 0;padding-left:16px;overflow-wrap:anywhere';
  for(const line of (Array.isArray(lines)?lines:[]).slice(0,200)){
   const li=el('li'),price=depth&&!line.total_price?'':' · '+money(line.total_price);
   li.append(el(depth?'span':'strong',(line.amount??1)+' × '+(line.name||'Item')+price));
   if(line.remark){const note=el('strong','Obs.: '+line.remark);note.style.display='block';li.append(note)}
   if(line.sub_item_list?.length)items(li,line.sub_item_list,depth+1);
   ul.append(li);
  }
  if(ul.childElementCount)parent.append(ul);
 }
 let previewOpen=false;
 function print(order){
  if(previewOpen)return;
  const dialog=el('dialog',undefined,'gs99-proof'),article=el('article'),printKey=crypto.randomUUID();
  const style=el('style',`
   dialog.gs99-proof[open]{display:flex;flex-direction:column;width:min(34rem,92vw);max-height:90dvh;padding:0;border:0;border-radius:16px;background:white;color:#102b46;box-shadow:0 16px 64px #041e3966;font:16px/1.45 system-ui;overflow:hidden}
   .gs99-proof::backdrop{background:#061e3866}
   .gs99-proof h2{margin:0;padding:14px 20px;background:#102e50;color:white;font-size:19px}
   .gs99-proof article{overflow:auto;padding:16px 20px;overflow-wrap:anywhere}
   .gs99-proof .proof-actions{padding:12px 18px;display:grid;gap:8px;justify-items:center;border-top:1px solid #d6e0eb;background:#f5f8fc}
   .gs99-proof button{width:min(100%,260px);min-height:40px;border-radius:9px;border:1px solid #91aac3;color:#102e50;background:white;font:600 15px system-ui;cursor:pointer}
   .gs99-proof button:first-of-type{background:#0759ac;color:white;border-color:#0759ac}
   .gs99-proof button:hover{filter:brightness(.93)}
   .gs99-proof button:focus-visible{outline:3px solid #efad09;outline-offset:2px}
   .gs99-proof button:disabled{opacity:.65;cursor:default}
   .gs99-proof [role=status]{font-size:14px;text-align:center}
   .gs99-proof [role=status]:empty{display:none}
  `);
  const title=el('h2','99Food #'+(order.order_index??'—')+(order.ambiente==='producao'?'':' · TESTE'));
  dialog.setAttribute('aria-label','Conferência '+title.textContent);
  overview(article,order);finance(article,order);
  const controls=el('div','','proof-actions'),status=el('div'),sendPrint=el('button','Imprimir'),close=el('button','Fechar');
  status.setAttribute('role','status');sendPrint.type=close.type='button';
  sendPrint.onclick=async()=>{
   if(sendPrint.disabled)return;
   sendPrint.disabled=true;status.textContent='Enviando para impressão…';
   try{
    if(!active()||!invoke)throw Error('Impressão indisponível. Reabra o pedido.');
    const r=await call('imprimir',{order_id:order.order_id,chave:printKey,ambiente:order.ambiente??'teste'});
    if(r.erro)throw Error(r.erro);
    status.textContent='Enviado ao Print Agent. Confira a impressora.';
   }catch(e){status.textContent=e.message||'Falha ao enviar para impressão.';sendPrint.disabled=false}
  };
  dialog.oncancel=e=>e.preventDefault();
  close.onclick=()=>{dialog.close();dialog.remove();previewOpen=false};
  controls.append(status,sendPrint,close);dialog.append(style,title,article,controls);
  document.body.append(dialog);dialog.showModal();previewOpen=true;
 }
 function finance(parent,order,extra=parent){
  let n=order.normalizado;try{if(!n||order.detalhe?.delivery_type===1)n=normalizeOrder(order.detalhe??{})}catch{}
  if(!n){if(order.detalhe?.price)parent.append(el('p','Total informado pela 99Food: '+money(order.detalhe.price.real_pay_price)));return}
  const labels={itens:'Subtotal dos itens',subsidio_loja:'Promoção custeada pela loja',entrega_original:'Entrega antes dos descontos',desconto_itens:'Desconto dos itens',entrega:'Entrega',desconto_entrega:'Desconto da entrega',servico:'Taxa de serviço',pedido_minimo:'Taxa de pedido mínimo',complemento_minimo:'Complemento do pedido mínimo',gorjeta:'Gorjeta',cupom:'Cupom informado (já incluído nos descontos)',reembolso:'Reembolso',cancelamento_parcial:'Ajuste por cancelamento parcial',total_cliente:'Total do cliente',total_loja:'Valor informado para a loja'};
  const details=el('details');
  details.append(el('summary','Detalhes financeiros'));
  for(const [key,label]of Object.entries(labels))if(n.precos[key]!=null&&(n.precos[key]||key==='total_loja'||key==='total_cliente'))details.append(el('p',label+': '+money(n.precos[key]),'gs-meta'));
  const platformDelivery=order.detalhe?.delivery_type===1;
  const row=(label,value,bold=false)=>{
   const line=el('div');line.style.cssText='display:flex;justify-content:space-between;gap:12px;margin:4px 0;flex-wrap:wrap';
   line.append(el('span',label),el(bold?'strong':'span',money(value)));parent.append(line);
  };
  const p=n.precos;
  if(p.desconto_itens)row('Desconto nos itens',-p.desconto_itens);
  if(p.desconto_entrega>0&&p.entrega_original===p.desconto_entrega&&!p.entrega)parent.append(el('div','Entrega grátis · desconto de '+money(p.desconto_entrega)));
  else if(p.entrega_original||p.entrega||p.desconto_entrega){
   if(p.entrega_original||p.entrega)row(p.entrega_original&&p.desconto_entrega?'Entrega antes do desconto':'Entrega',p.entrega_original||p.entrega);
   if(p.desconto_entrega)row('Desconto na entrega',-p.desconto_entrega);
  }
  if(!platformDelivery&&p.servico)row('Taxa de serviço',p.servico);
  if(platformDelivery){
   row('Repasse previsto da 99Food',n.pago_online,true);
   parent.append(el('strong','A loja não cobra do cliente'));
  }else if(!n.aguardando_valor_presencial){
   if(n.pago_online)row('Pago pela plataforma',n.pago_online,true);
   row(n.a_cobrar?'A cobrar · '+n.forma_presencial:'A cobrar',n.a_cobrar,true);
  }
  const d=order.detalhe??{}, cash=(n.pay_channel??d.pay_channel)===153||((n.pay_type??d.pay_type)===2&&n.forma_presencial==='Dinheiro');
  if(cash&&d.delivery_type!==1&&Number.isSafeInteger(n.a_cobrar)&&n.a_cobrar>0&&!n.aguardando_valor_presencial){

   const tender=d.change_for;
   if(Number.isSafeInteger(tender)&&tender>0){
    row('Troco para',tender);
    parent.append(el('p',tender>=n.a_cobrar?'Troco a devolver: '+money(tender-n.a_cobrar):'Confira o troco: valor informado abaixo do total a cobrar.'));
   }
  }
  if(!platformDelivery&&n.aguardando_valor_presencial)parent.append(el('p','Aguardando o valor da cobrança presencial da loja.','msg error'));
  for(const warning of n.avisos||[])parent.append(el('p',warning,'msg error'));
  for(const promo of n.promocoes||[])details.append(el('p','Promoção 99Food · tipo '+(promo.promo_type??'')+(promo.promo_discount!=null?' · desconto '+money(promo.promo_discount):''),'gs-meta'));
  extra.append(details);
 }
 async function refresh(){
  if(previewOpen)return;const received=await list();if(!active()||previewOpen)return;const opened=root.querySelector('.gs-99food-dialog[open]'),openId=opened?.dataset.pedido,scroll=opened?.querySelector('.gs-ifood-dialog-body')?.scrollTop||0;if(opened?.dataset.editing==='true')return;if(sharedGrid){for(const node of managed)node.remove();managed=[]}else orders.replaceChildren();
  const missing=received.filter(unavailable);diagnostics.hidden=!missing.length;diagnosticTitle.textContent='Registros sem consulta na 99Food ('+missing.length+')';diagnosticBody.replaceChildren(el('p','Estes registros retornaram código 12004 e ficam separados dos pedidos em aberto. O histórico foi preservado.','gs-meta'));for(const o of missing)diagnosticBody.append(el('p','Pedido #'+(o.order_index??'—')+' · ID '+o.order_id+' · '+formatter.format(new Date(o.recebido_em))+' · Não disponível para consulta na 99Food.','gs-meta'));
  const daily=received.filter(o=>!unavailable(o)&&(!day||new Intl.DateTimeFormat('en-CA',{timeZone:'America/Sao_Paulo',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date(Number(o.detalhe?.create_time)*1000||o.recebido_em))===day));
  const moving=daily.filter(inTransit);
  onTransit?.(moving.length,daily.filter(o=>platformDelivery(o)&&o.status_99food===600).length);
  const visible=closed?daily.filter(finished):transit?moving:daily.filter(o=>!finished(o)&&(!onTransit||!inTransit(o)));
  onCount(visible.length);
  if(!sharedGrid&&!visible.length)orders.append(el('p',closed?'Nenhum pedido 99Food encerrado.':'Nenhum pedido 99Food em aberto.','gs-meta'));
  for(const order of visible){
   const d=order.detalhe??{},card=el('article','','gs-card gs-order gs-order--99food'),actions=el('div','','gs-actions'),s=order.status_99food,pickup=d.fulfillment_mode===1||d.delivery_type===0,self=d.delivery_type===2;
   if(!sharedGrid)card.append(el('h4','99Food #'+(order.order_index??'—')));
   card.append(el('div',formatter.format(new Date(order.recebido_em)),'gs-meta'));
   if(s===100){const seconds=Math.max(0,300-Math.floor((Date.now()-(Number(d.create_time)*1000||Date.parse(order.recebido_em)))/1000));card.append(el('p',seconds?'Confirme em até '+Math.ceil(seconds/60)+' minuto(s).':'Prazo de confirmação pode ter encerrado; consulte a 99Food.','gs-meta'))}
   const sale=el('section'),footer=el('footer'),cancelSlot=el('div');
   sale.style.cssText='font-size:13px;line-height:1.35;overflow-wrap:anywhere';
   footer.style.cssText='display:grid;gap:0;border-top:1px solid #dedede;margin-top:4px;font-size:12px';
   card.style.cssText='gap:6px;padding:12px;font-size:13px;line-height:1.35';
   card.append(sale);
   overview(sale,order);
   finance(sale,order,footer);
   for(const line of sale.querySelectorAll('li ul,li strong:not(:first-child)'))line.style.fontSize='12px';
   if(order.revisao_motivo)card.append(el('p',order.revisao_motivo,'msg error'));for(const job of order.impressao||[])card.append(el('p','Impressão: '+job.status+(job.erro?' · '+job.erro:''),'gs-meta'));
   if(order.ultimo_erro)card.append(el('p',order.ultimo_erro,'msg error'));
   const pending=(order.comandos||[]).some(c=>['pendente','enviando','enviado','incerto'].includes(c.estado));
   if(platformDelivery(order)&&!finished(order)&&order.ultimo_erro)card.append(el('p','Falha na atualização. Confira o pedido na 99Food antes de agir.','gs-meta'));
   if(pending)card.append(el('p','Aguardando confirmação da 99Food. Consulte o histórico da integração.','gs-meta'));
   if(!closed&&!pending&&!order.ultimo_erro?.includes('12004')){
    if(s===100||(!s&&order.estado==='recebido'))button(actions,'Confirmar pedido',()=>send(order,'confirmar')).style.cssText='font-size:16px;min-height:44px';
    if(s===200&&!order.pronto){
     const step=el('div','','gs-actions');
     button(step,'Pedido pronto',()=>send(order,'pronto'));
     card.append(step);
    }
    if(s===200&&pickup&&d.delivery_type!==1)button(actions,'Confirmar retirada pelo cliente',()=>send(order,'retirada'));
    if(s===200&&order.pronto&&self&&!pickup)actionForm(card,'Despachar entrega da loja',form=>{
     const name=field(form,'Nome completo do entregador'),phone=field(form,'Telefone com DDD (10 ou 11 dígitos)'),minutes=field(form,'Prazo de entrega em minutos');
     name.required=phone.required=minutes.required=true;
     phone.type='tel';name.maxLength=120;
     name.oninput=phone.oninput=()=>{name.setCustomValidity('');phone.setCustomValidity('')};
     minutes.type='number';minutes.min=1;minutes.max=240;minutes.value=30;
     submit(form,'Confirmar despacho',()=>{
      const nome=name.value.trim(),telefone=phone.value.replace(/\D/g,'');
      name.setCustomValidity(nome.split(/\s+/).length<2?'Informe nome e sobrenome do entregador.':'');
      phone.setCustomValidity(/^\d{10,11}$/.test(telefone)?'':'Inclua o DDD e o telefone, com 10 ou 11 dígitos ao todo.');
      if(!form.reportValidity())return;
      return send(order,'despachar',{nome,telefone,minutos:Number(minutes.value)});
     });
    });
    if([400,500].includes(s)&&self&&!pickup){button(actions,'Informar entrega realizada',()=>send(order,'entregue'));actionForm(card,'Concluir com código do cliente',form=>{const code=field(form,'Código de quatro dígitos');code.required=true;code.pattern='[0-9]{4}';code.inputMode='numeric';code.maxLength=4;submit(form,'Validar código e concluir',()=>send(order,'concluir',{codigo:code.value}))})}
    if(canCancel)actionForm(cancelSlot,'Cancelar pedido na 99Food',form=>{const reason=field(form,'Motivo',reasons.filter(([id])=>self||![1060,1071,1072].includes(id))),text=field(form,'Descrição do motivo');text.maxLength=500;text.required=true;submit(form,'Confirmar cancelamento',()=>send(order,'cancelar',{motivo_id:Number(reason.value),motivo:text.value}))});
   }
    if(canCancel&&!pending)for(const event of (order.eventos||[]).filter(e=>e.dados&&['orderCancelApply','orderRefundApply'].includes(e.tipo))){const req=event.dados,refund=event.tipo==='orderRefundApply';actionForm(card,(refund?'Pedido de reembolso':'Solicitação de cancelamento')+' · '+(req.apply_reason||''),form=>{const decision=field(form,'Resposta',[['true','Aceitar solicitação'],['false','Recusar solicitação']]),options=refund?(req.base_reason_list||[]).map(r=>[r.base_reason_id,r.base_reason]):(req.reason_list||[]).map(r=>[r.reason,r.reason]),reason=field(form,'Motivo para recusar',options);submit(form,'Enviar resposta',()=>send(order,refund?'responder_reembolso':'responder_cancelamento',{apply_id:String(req.apply_id),concordar:decision.value==='true',motivo:refund?'':reason.value,motivo_id:refund?reason.value:undefined}))})}
   if(d.delivery_type!==1&&canReceive&&order.ambiente==='producao'&&order.atendimento_id&&!order.recebimento_confirmado&&order.normalizado?.a_cobrar>0)actionForm(card,'Confirmar recebimento presencial',form=>{const method=field(form,'Forma recebida',[['Dinheiro','Dinheiro'],['Pix','Pix'],['Cartão de Débito','Cartão de Débito'],['Cartão de Crédito','Cartão de Crédito']]),proof=field(form,'Confirmo que o valor foi efetivamente recebido');proof.type='checkbox';proof.required=true;form.append(el('p','Valor: '+money(order.normalizado.a_cobrar)));submit(form,'Registrar recebimento',()=>send(order,'receber',{forma:method.value,valor:order.normalizado.a_cobrar/100,confirmado:proof.checked}))});
   button(actions,'Imprimir conferência',()=>print(order)).style.fontSize='12px';card.append(actions);
   const history=el('details');history.append(el('summary','Histórico da integração'),el('p','ID 99Food: '+order.order_id,'gs-meta'));
   for(const c of order.comandos||[])history.append(el('p',`${c.acao}: ${c.estado}${c.erro?' · '+c.erro:''}${c.request_id?' · protocolo '+c.request_id:''}`));
   if(order.ambiente==='teste'&&order.teste_encerrado_em)history.append(el('p','Encerramento manual no ERP · '+formatter.format(new Date(order.teste_encerrado_em))));
   for(const e of order.eventos||[])history.append(el('p',e.tipo+' · '+formatter.format(new Date(e.recebido_em))));const cancelBox=cancelSlot.firstElementChild;footer.prepend(history);if(cancelBox)footer.prepend(cancelBox);
   for(const box of footer.children){
    box.style.cssText='margin:0;padding:0;border:0;background:none;font-size:12px';
    box.querySelector('summary').style.cssText='font-size:12px;font-weight:500;cursor:pointer;line-height:1.4;padding:6px 0';
    if(box===cancelBox)box.querySelector('summary').style.cssText='cursor:pointer;font-size:14px;font-weight:600;line-height:18px;padding:8px 10px;margin:4px 0;border:1px solid #efbaba;border-radius:8px;color:#992626;background:#fff5f5';
    for(const p of box.querySelectorAll('p'))p.style.cssText='margin:3px 0;font-size:12px;overflow-wrap:anywhere';
   }
   card.append(footer);
   if(sharedGrid){
    const compact=el('article','','gs-card gs-order gs-order--99food'),preview=el('div','','gs-order-preview'),customer=customerName(d.receive_address)||'Cliente 99Food';
    compact.append(el('div','99Food','gs-order-channel gs-order-channel--99food'),preview);
    preview.append(el('h3','#'+(order.order_index??'—')+' · '+stateLabel(order)),el('b',customer),el('p',(d.order_items||[]).reduce((sum,item)=>sum+Number(item.amount||0),0)+' un.'+(d.price?.real_pay_price==null?'':' · '+money(d.price.real_pay_price)),'gs-meta'),el('p',formatter.format(new Date(order.recebido_em)),'gs-meta'));
    if(pending)preview.append(el('p','Operação aguardando confirmação','gs-meta'));if(order.ultimo_erro)preview.append(el('p',platformDelivery(order)&&!finished(order)?'Falha na atualização · confira o último status na 99Food':'Requer conferência','gs-meta'));
    const dialog=el('dialog','','gs-ifood-dialog gs-99food-dialog'),head=el('div','','gs-ifood-dialog-head'),content=el('div','','gs-ifood-dialog-body'),close=el('button','Fechar');dialog.dataset.pedido=order.order_id;dialog.setAttribute('aria-label','Pedido 99Food #'+(order.order_index??'—'));close.type='button';close.onclick=()=>dialog.close();head.append(el('h2','Pedido 99Food #'+(order.order_index??'—')),close);content.append(card);dialog.append(head,content);dialog.addEventListener('input',()=>{dialog.dataset.editing='true'});dialog.addEventListener('change',()=>{dialog.dataset.editing='true'});
    button(compact,'Abrir pedido',()=>dialog.showModal());compact.append(dialog);orders.append(compact);managed.push(compact);if(openId===order.order_id){dialog.showModal();content.scrollTop=scroll}
   }else{orders.append(card);managed.push(card)}
  }
 }
 try{await refresh()}catch(e){if(active())notify(e.message||'Não foi possível carregar os pedidos da 99Food.')}finally{initialRender=false}
 // Atualiza somente a lista local; não consulta a API da 99Food a cada tela.
 let syncAlert;
 async function poll(){if(!active())return;if(!previewOpen&&!busy&&!document.hidden&&!(sharedGrid?root:section).querySelector('details[open]'))try{await refresh();syncAlert?.remove()}catch{if(active()){syncAlert??=el('p','Falha ao atualizar a 99Food. Confira o status na plataforma.','gs-meta');syncAlert.setAttribute('role','alert');root.prepend(syncAlert)}}if(active())setTimeout(poll,15000)}
 setTimeout(poll,15000);
}
