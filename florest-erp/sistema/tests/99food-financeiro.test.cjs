const {test}=require('node:test'),assert=require('node:assert/strict');
const mod=import('../../../supabase/functions/gastronomia-99food/normalize.mjs');
function sample(){return {order_id:'5764703136254068546',order_index:3,status:200,delivery_type:2,fulfillment_mode:0,pay_type:2,pay_channel:153,price:{order_price:18500,real_price:18399,real_pay_price:18399,delivery_price:100,items_discount:900,others_fees:{service_price:699,coupon_discount:900},customer_need_paying_money:18399},order_items:[{app_item_id:'pizza',name:'Pizza',amount:1,total_price:18500,sub_item_list:[{app_item_id:'borda',name:'Borda',amount:1,total_price:1200}]}],receive_address:{name:'Teste'}}}
test('preserva total do pedido real e não duplica cupom/desconto',async()=>{const {normalizeOrder}=await mod,n=normalizeOrder(sample());assert.equal(n.total,18399);assert.equal(n.a_cobrar,18399);assert.equal(n.pago_online,0);assert.equal(n.precos.desconto_itens,900);assert.equal(n.precos.cupom,900);assert.equal(n.precos.servico,699);assert.equal(n.itens[0].total,18500);assert.equal(n.itens[0].adicionais[0].total,1200);assert.deepEqual(n.avisos,[])});
test('online é crédito da plataforma e não recebimento presencial',async()=>{const {normalizeOrder}=await mod,d=sample();d.pay_type=1;d.pay_channel=212;const n=normalizeOrder(d);assert.equal(n.a_cobrar,0);assert.equal(n.pago_online,18399)});
test('repasse da plataforma não cria cobrança ao cliente pela loja',async()=>{
 const {normalizeOrder}=await mod;
 for(const valor of [undefined,0,19000]){
  const d=sample();
  d.delivery_type=1;
  if(valor!==undefined)d.price.shop_paid_money=valor;
  const n=normalizeOrder(d);
  assert.equal(n.aguardando_valor_presencial,false);
  assert.equal(n.pago_online,18399);
  assert.equal(n.a_cobrar,0);
  assert.equal(n.valor_presencial_loja,0);
  assert.equal(n.taxa_presencial_plataforma,0);
 }
});
test('confirmação de dinheiro exige valor do entregador e recebimento confirmado',async()=>{
 const {commandSpec}=await import('../../../supabase/functions/gastronomia-99food/core.mjs');
 const d=sample();
 d.delivery_type=1;
 const confirmar=recebimento_confirmado=>commandSpec({acao:'confirmar_dinheiro'},{detalhe:d,recebimento_confirmado});
 assert.throws(()=>confirmar(true),/recebimento real/);
 d.price.shop_paid_money=0;
 assert.throws(()=>confirmar(true),/recebimento real/);
 for(const invalido of [true,'19000',[19000],0.5,-1,Infinity,Number.MAX_SAFE_INTEGER+1]){
  d.price.shop_paid_money=invalido;
  assert.throws(()=>confirmar(true),/recebimento real/);
 }
 d.price.shop_paid_money=19000;
 for(const invalido of ['false','true',1,{},[]]){
  assert.throws(()=>confirmar(invalido),/recebimento real/);
 }
 assert.throws(()=>confirmar(false),/recebimento real/);
 assert.equal(confirmar(true).path,'/v1/order/order/payConfirm');
});
test('entrega própria separa valor pendente, zero e taxa excedente',async()=>{
 const {normalizeOrder}=await mod,d=sample();
 delete d.price.customer_need_paying_money;
 assert.equal(normalizeOrder(d).aguardando_valor_presencial,true);
 assert.equal(normalizeOrder(d).pago_online,0);
 d.price.customer_need_paying_money=0;
 assert.equal(normalizeOrder(d).aguardando_valor_presencial,false);
 assert.equal(normalizeOrder(d).a_cobrar,0);
 d.price.customer_need_paying_money=19000;
 const n=normalizeOrder(d);
 assert.equal(n.a_cobrar,19000);
 assert.equal(n.valor_presencial_loja,18399);
 assert.equal(n.taxa_presencial_plataforma,601);
});
test('retirada e POS preservam o valor a conferir',async()=>{const {normalizeOrder}=await mod,d=sample();d.fulfillment_mode=1;d.delivery_type=0;d.pay_type=3;const n=normalizeOrder(d);assert.equal(n.tipo,'retirada');assert.equal(n.forma_presencial,'Cartão na entrega');assert.equal(n.a_cobrar,18399)});
test('reembolso ou soma divergente bloqueiam consolidação automática',async()=>{const {normalizeOrder}=await mod,d=sample();d.price.refund_price=100;d.order_items[0].total_price=10000;const n=normalizeOrder(d);assert.equal(n.avisos.length,2)});
test('valores monetários inválidos e quantidade zero são recusados',async()=>{const {normalizeOrder}=await mod,d=sample();d.price.real_price=1.5;assert.throws(()=>normalizeOrder(d),/Valor inválido/);d.price.real_price=100;d.order_items[0].amount=0;assert.throws(()=>normalizeOrder(d),/Quantidade inválida/)});
module.exports={sample};

test('modelo 1 da entrega 99Food não exige real_price e não incorpora frete/serviço da plataforma',async()=>{const {normalizeOrder}=await mod,d=sample();d.delivery_type=1;delete d.price.real_price;delete d.price.real_pay_price;d.price.service_price=699;d.price.meal_top_up_price=100;d.promotions=[{promo_type:2,promo_discount:900,shop_subside_price:200}];const n=normalizeOrder(d);assert.equal(n.total,18400);assert.equal(n.precos.total_cliente,null);assert.equal(n.precos.subsidio_loja,200);assert.deepEqual(n.avisos,[])});

test('ERP e função conciliam pagamento parcial e limites de centavos da entrega própria',async()=>{
 const erp=await import('../99food/normalize.mjs');
 const backend=await mod;
 for(const [cobranca,loja,online,taxa] of [
  [0,0,18399,0],
  [1,1,18398,0],
  [7500,7500,10899,0],
  [18398,18398,1,0],
  [18399,18399,0,0],
  [18400,18399,0,1]
 ]){
  const pedido=sample();
  pedido.order_id='1000000000000000001';
  pedido.price.customer_need_paying_money=cobranca;
  const entrada=JSON.stringify(pedido);
  const resultado=backend.normalizeOrder(JSON.parse(entrada));
  assert.deepEqual(erp.normalizeOrder(JSON.parse(entrada)),resultado);
  assert.equal(resultado.aguardando_valor_presencial,false);
  assert.equal(resultado.a_cobrar,cobranca);
  assert.equal(resultado.valor_presencial_loja,loja);
  assert.equal(resultado.pago_online,online);
  assert.equal(resultado.taxa_presencial_plataforma,taxa);
  assert.equal(resultado.total,loja+online);
  assert.equal(resultado.a_cobrar,loja+taxa);
 }
});

test('99Food não repete pagamento aceito quando a gravação local perde a resposta',async()=>{
 const {runWorker}=await import('../../../supabase/functions/gastronomia-99food/worker.mjs');
 const {FoodError}=await import('../../../supabase/functions/gastronomia-99food/core.mjs');
 for(const gravado of [false,true])for(const status of [200,600,900]){
  const connection={appId:'11',shopId:'22',appShopId:'teste'};
  const detalhe={order_id:'33',shop_id:'22',status:200,delivery_type:1,pay_type:2,price:{shop_paid_money:100}};
  let estado='pendente',envios=0;
  const tentativas=[];
  async function rpc(nome,args){
   switch(nome){
    case 'reservar':return 'teste';
    case 'liberar':return;
    case 'token':return {token:'teste',expira_em:new Date(60000).toISOString()};
    case 'fila':return {eventos:[],comando:estado==='confirmado'?null:{id:'44',order_id:'33',acao:'confirmar_dinheiro',estado}};
    case 'detalhe':return {detalhe,status_99food:detalhe.status};
    case 'pedido':return {recebimento_confirmado:true};
    case 'comando_resultado':
     tentativas.push(args.estado);
     if(args.estado==='confirmado'){
      if(gravado)estado=args.estado;
      throw new FoodError('Resposta local perdida');
     }
     estado=args.estado;
     return;
    default:throw new Error(nome);
   }
  }
  async function fetchImpl(url,options){
   const post=options.method==='POST';
   if(post)envios++;
   return {ok:true,text:async()=>JSON.stringify({errno:0,data:post?true:detalhe})};
  }
  const executar=()=>runWorker({connection,rpc,fetchImpl,secret:'teste',now:()=>0});
  await executar();
  assert.deepEqual(tentativas,['enviando','confirmado']);
  detalhe.status=status;
  await executar();
  await executar();
  assert.equal(estado,gravado?'confirmado':'incerto');
  assert.equal(envios,1);
 }
});

test('99Food distingue código ausente ou inválido de recusa explícita após POST',async()=>{
 const {createAPI,FoodError}=await import('../../../supabase/functions/gastronomia-99food/core.mjs');
 const connection={appId:'11',shopId:'22',appShopId:'teste'};
 const rpc=async nome=>{
  assert.equal(nome,'token');
  return {token:'teste',expira_em:new Date(60000).toISOString()};
 };
 const apiPara=body=>createAPI({connection,rpc,secret:'teste',now:()=>0,
  fetchImpl:async()=>({ok:true,text:async()=>JSON.stringify(body)})});
 for(const errno of [undefined,null,false,'0',{},[],0.5,Number.MAX_SAFE_INTEGER+1]){
  const api=apiPara({errno,data:true});
  await assert.rejects(api.send('/v1/order/order/payConfirm','33'),
   e=>e instanceof FoodError&&e.uncertain===true&&e.code===0);
  await assert.rejects(api.order('33'),
   e=>e instanceof FoodError&&e.uncertain===false&&/código válido/.test(e.message));
 }
 await assert.rejects(apiPara({errno:12004}).send('/v1/order/order/payConfirm','33'),
  e=>e instanceof FoodError&&e.uncertain===false&&e.code===12004);
});

test('consulta indisponível após envio cede a vez sem repetir pagamento',async()=>{
 const {runWorker}=await import('../../../supabase/functions/gastronomia-99food/worker.mjs');
 const fila=['incerto','enviando','enviado'].map((estado,i)=>({id:String(33+i),order_id:String(33+i),acao:i===2?'confirmar':'confirmar_dinheiro',estado}));
 const consultas=[],resultados=[];
 let posts=0;
 async function rpc(nome,args){
  switch(nome){
   case 'reservar':return 'teste';
   case 'liberar':case 'pedido_erro':return;
   case 'token':return {token:'teste',expira_em:new Date(60000).toISOString()};
   case 'fila':return {eventos:[],comando:fila[0]};
   case 'comando_resultado':
    resultados.push([args.id,args.estado]);
    // Simular a ordenação pelo instante da última atualização.
    fila.push(fila.shift());
    return;
   default:throw new Error(nome);
  }
 }
 async function fetchImpl(url,options){
  if(options.method==='POST')posts++;
  consultas.push(new URL(url).searchParams.get('order_id'));
  return {ok:false,status:503};
 }
 const connection={appId:'11',shopId:'22',appShopId:'teste'};
 for(let i=0;i<3;i++)await runWorker({connection,rpc,fetchImpl,secret:'teste',now:()=>0});
 assert.deepEqual(consultas,['33','34','35']);
 assert.deepEqual(resultados,[['33','incerto'],['34','incerto'],['35','enviado']]);
 assert.equal(posts,0);
});
