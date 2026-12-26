module.exports = function dados(){return {
  produtos:[1,2,3,4,5,6].map(id=>({id:String(id),nome:'Produto '+id,unidade_comercial:id===3?'KG':'UN'})),
  mesas:[{id:'mesa',numero:1}], caixas:[{id:'cx',tipo_caixa:'BAR',numero:7,aberto_por_nome:'Operador',aberto_em:'2026-10-01T10:00:00Z'}],
  comandas:[{id:'c',mesa_id:'mesa',venda_id:'v',status:'aberta'},{id:'cancelada',venda_id:'vc',cancelada_em:'2026-10-10T12:00:00Z'}],
  vendas:[{id:'v',numero_venda:1,total:100,tipo:'bar',criado_em:'2026-10-02T12:00:00Z'},{id:'vc',total:50,criado_em:'2026-10-02T12:00:00Z',cancelada_em:'2026-10-10T12:00:00Z'}],
  pagamentos:[{id:'p1',comanda_id:'c',caixa_id:'cx',total:30,criado_em:'2026-10-02T12:00:00Z'},
    {id:'p2',comanda_id:'c',caixa_id:'cx',total:20,criado_em:'2026-10-03T12:00:00Z'},
    {id:'p3',comanda_id:'c',caixa_id:'cx',total:10,criado_em:'2026-09-30T12:00:00Z',estornado:true,estornado_em:'2026-10-04T12:00:00Z'}],
  formas:[{pagamento_id:'p1',forma_pagamento:'PIX',valor:20},{pagamento_id:'p1',forma_pagamento:'Dinheiro',valor:10},{pagamento_id:'p2',forma_pagamento:'PIX',valor:20},{pagamento_id:'p3',forma_pagamento:'PIX',valor:10}],
  barProdutos:[], itens:[
    {id:'i1',comanda_id:'c',produto_id:'1',quantidade:2,preco_unitario:10,criado_em:'2026-10-02T12:00:00Z'},
    {id:'i2',comanda_id:'c',produto_id:'2',quantidade:1,preco_unitario:30,criado_em:'2026-10-02T12:00:00Z'},
    {id:'i3',comanda_id:'c',produto_id:'1',quantidade:50,preco_unitario:10,criado_em:'2026-10-02T12:00:00Z',estornado:true},
    {id:'i4',comanda_id:'cancelada',produto_id:'1',quantidade:100,preco_unitario:10,criado_em:'2026-10-02T12:00:00Z'},
  ], baixas:[
    {id:'b1',pedido_item_id:'i1',produto_id:'1',quantidade:2,criado_em:'2026-10-02T12:00:00Z'},
    {id:'b2',pedido_item_id:'i2',produto_id:'1',quantidade:3,criado_em:'2026-10-02T12:00:00Z'},
    {id:'b3',pedido_item_id:'i2',produto_id:'3',quantidade:0.25,criado_em:'2026-10-02T12:00:00Z'},
    {id:'b4',pedido_item_id:'i2',produto_id:'4',quantidade:1,criado_em:'2026-10-02T12:00:00Z',estornada:true},
    {id:'b5',pedido_item_id:'i3',produto_id:'5',quantidade:100,criado_em:'2026-10-02T12:00:00Z'},
    {id:'b6',pedido_item_id:'i4',produto_id:'5',quantidade:100,criado_em:'2026-10-02T12:00:00Z'},
  ]};};
