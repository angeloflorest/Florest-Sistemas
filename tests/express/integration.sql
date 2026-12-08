\set ON_ERROR_STOP on
BEGIN;
SET request.jwt.claim.sub='a0000000-0000-4000-8000-000000000001';
DO $$
DECLARE a jsonb;p jsonb;r jsonb;dados jsonb;before_qty numeric;before_title numeric;
BEGIN
 p:=jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000005','tipo','combo','versao',0,'quantidade_combo',10,
 'componentes',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','consumo',1,'padrao',0,'minimo',0,'maximo',10),jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000002','consumo',0.1,'padrao',0,'minimo',0,'maximo',10)));
 PERFORM public.express_rpc('produto_salvar',p,gen_random_uuid());
 a:=public.express_rpc('abrir','{"origem":"mesa","mesa":1}',gen_random_uuid());
 dados:=jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000005','quantidade',1,'catalogo_versao',1,'escolhas',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',9)))));
 BEGIN PERFORM public.express_rpc('lancar',dados,gen_random_uuid());RAISE EXCEPTION 'TEST: combo incompleto aceito';EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Complete %' THEN RAISE;END IF;END;
 dados:=jsonb_set(dados,'{itens,0,escolhas}',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',6),jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000002','quantidade',4)));
 PERFORM public.express_rpc('lancar',dados,gen_random_uuid());
 SELECT quantidade_estoque INTO before_qty FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000004';
 SELECT quantidade_estoque INTO before_title FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000005';
 r:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',35))),gen_random_uuid());
 ASSERT r->>'senha' IS NULL;
 ASSERT (SELECT quantidade_estoque=before_qty-6 FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000004');
 ASSERT (SELECT quantidade_estoque=before_title FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000005');
 PERFORM public.express_rpc('cancelar',jsonb_build_object('id',a->>'id','motivo','Teste retorno físico','devolver_estoque',true),gen_random_uuid());
 ASSERT (SELECT quantidade_estoque=before_qty FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000004');
 -- O cancelamento preserva ordem e histórico, portanto o próximo atendimento será 002.
END $$;
ROLLBACK;
BEGIN;
SET request.jwt.claim.sub='a0000000-0000-4000-8000-000000000001';
DO $$
DECLARE a jsonb;cfg jsonb;r jsonb;again jsonb;receipt jsonb;item jsonb;key uuid;customer uuid:='c0000000-0000-4000-8000-000000000001';cash uuid;original_stock numeric;paid_id uuid;used integer;closed jsonb;
BEGIN
 ASSERT jsonb_array_length(public.express_rpc('mesas'))=20;
 ASSERT jsonb_array_length(public.caixa_listar('EXPRESS')->'itens')=1;
 SELECT id INTO cash FROM public.caixas WHERE empresa_id=private.exigir_empresa_ativa() AND tipo_caixa='EXPRESS' AND status='aberto';
 PERFORM public.express_rpc('produto_salvar',jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000001','tipo','prato','versao',0,'componentes',jsonb_build_array(
 jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000002','consumo',0.1,'padrao',1,'minimo',0,'maximo',2),
 jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000003','consumo',0.1,'padrao',1,'minimo',0,'maximo',1)),
 'acrescimos',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','consumo',1,'preco',3,'maximo',3))),gen_random_uuid());
 cfg:=public.express_rpc('produto','{"id":"b0000000-0000-4000-8000-000000000001"}');
 ASSERT cfg->>'tipo'='prato';
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 item:=jsonb_build_object('id',gen_random_uuid(),'produto_id','b0000000-0000-4000-8000-000000000001','catalogo_versao',1,'quantidade',1,
 'escolhas',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000002','quantidade',1),jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000003','quantidade',0)),
 'extras',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1)));
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(item)),gen_random_uuid());
 a:=public.express_rpc('detalhe',a);ASSERT (a->>'total')::numeric=33;
 SELECT quantidade_estoque INTO original_stock FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000003';
 key:=gen_random_uuid();cfg:=jsonb_build_object('id',a->>'id','versao',2,'cliente_id',customer,'prazo',false,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Dinheiro','valor',13),jsonb_build_object('forma_pagamento','Pix','valor',20)));
 r:=public.express_rpc('finalizar',cfg,key);again:=public.express_rpc('finalizar',cfg,key);
 ASSERT r=again;ASSERT (r->>'senha')::int BETWEEN 1 AND 999;ASSERT (r->>'ordem')::int=1;
 ASSERT (SELECT count(*)=1 FROM public.vendas WHERE id=(r->>'venda_id')::uuid);
 ASSERT (SELECT count(*)=2 FROM public.vendas_pagamentos WHERE venda_id=(r->>'venda_id')::uuid);
 ASSERT (SELECT sum(subtotal)=33 FROM public.itens_venda WHERE venda_id=(r->>'venda_id')::uuid);
 ASSERT (SELECT quantidade_estoque=original_stock FROM public.produtos WHERE id='b0000000-0000-4000-8000-000000000003');
 receipt:=public.express_rpc('recibo',jsonb_build_object('id',a->>'id'));ASSERT receipt->>'senha'=r->>'senha';ASSERT NOT EXISTS(SELECT 1 FROM jsonb_array_elements(receipt->'itens') WHERE value->>'nome' LIKE '%Feijão%');
 BEGIN
  PERFORM public.express_rpc('caixa_fechar',jsonb_build_object('caixa_id',cash,'contado',113),gen_random_uuid());RAISE EXCEPTION 'TEST: caixa fechou com pendência';
 EXCEPTION WHEN SQLSTATE 'EX001' THEN NULL;END;
 BEGIN PERFORM public.caixa_fechar(cash);RAISE EXCEPTION 'TEST: fechamento genérico ignorou pendências';EXCEPTION WHEN SQLSTATE 'EX001' THEN NULL;END;
 PERFORM public.express_rpc('entregar',jsonb_build_object('id',a->>'id'),gen_random_uuid());
 ASSERT NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.express_rpc('fila','{"origem":"pdv"}')->'itens') WHERE value->>'id'=a->>'id');
 paid_id:=(a->>'id')::uuid;
 -- Nova venda deve preferir uma senha não usada neste caixa.
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1,'catalogo_versao',0))),gen_random_uuid());
 again:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'cliente_id',customer,'prazo',true,'vencimento',current_date+30,'pagamentos','[]'::jsonb),gen_random_uuid());
 ASSERT again->>'senha'<>r->>'senha';ASSERT (SELECT saldo_aberto=3 FROM public.contas_receber WHERE venda_id=(again->>'venda_id')::uuid);
 ASSERT (SELECT count(*)=0 FROM public.vendas_pagamentos WHERE venda_id=(again->>'venda_id')::uuid);
 PERFORM public.express_rpc('entregar',jsonb_build_object('id',a->>'id'),gen_random_uuid());
 -- Recebimento posterior usa o caixa Express, sem lançar uma nova venda.
 cfg:=public.contas_receber_preparar(ARRAY[(again->>'titulo_id')::uuid]);ASSERT cfg->>'tipo_caixa'='EXPRESS';
 cfg:=public.contas_receber_receber(ARRAY[(again->>'titulo_id')::uuid],jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',3)),gen_random_uuid()::text);
 ASSERT cfg->'caixa'->>'tipo_caixa'='EXPRESS';
 ASSERT public.express_rpc('detalhe',jsonb_build_object('id',a->>'id'))->>'financeiro'='pago';
 PERFORM public.express_rpc('movimento',jsonb_build_object('caixa_id',cash,'tipo','suprimento','valor',10,'motivo','Teste suprimento'),gen_random_uuid());
 PERFORM public.express_rpc('movimento',jsonb_build_object('caixa_id',cash,'tipo','sangria','valor',5,'motivo','Teste sangria'),gen_random_uuid());
 cfg:=public.express_rpc('caixa');ASSERT (cfg->'resumo'->>'saldo_dinheiro_esperado')::numeric=118;
 -- Após esgotar os inéditos, uma senha entregue pode ser reutilizada, nunca uma ativa.
 INSERT INTO private.express_atendimentos(empresa_id,caixa_id,origem,estado,senha,criado_por)
 SELECT private.exigir_empresa_ativa(),cash,'pdv','aguardando',n,auth.uid() FROM generate_series(1,999)n;
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1,'catalogo_versao',0))),gen_random_uuid());
 BEGIN
  PERFORM public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',3))),gen_random_uuid());RAISE EXCEPTION 'TEST: aceitou senha duplicada';
 EXCEPTION WHEN SQLSTATE 'EX999' THEN NULL;END;
 ASSERT (SELECT venda_id IS NULL FROM private.express_atendimentos WHERE id=(a->>'id')::uuid);
 DELETE FROM private.express_atendimentos WHERE venda_id IS NULL AND estado='aguardando' AND senha=497;
 again:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',3))),gen_random_uuid());ASSERT (again->>'senha')::int=497;
 -- Capacidade esgotada não perdeu a venda nem consumiu estoque antes de falhar.
 PERFORM public.express_rpc('entregar',jsonb_build_object('id',a->>'id'),gen_random_uuid());
 DELETE FROM private.express_atendimentos WHERE venda_id IS NULL AND estado='aguardando';
 -- Falta de estoque é atômica: nada de financeiro parcial.
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',9999,'catalogo_versao',0))),gen_random_uuid());
 BEGIN
  PERFORM public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',29997))),gen_random_uuid());RAISE EXCEPTION 'TEST: aceitou estoque insuficiente';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Estoque insuficiente%' THEN RAISE;END IF;END;
 PERFORM public.express_rpc('cancelar',jsonb_build_object('id',a->>'id','motivo','Teste sem estoque'),gen_random_uuid());
 -- Pedido entregue permanece somente para consulta.
 BEGIN
  PERFORM public.express_rpc('cancelar',jsonb_build_object('id',paid_id,'motivo','Teste estorno','devolver_estoque',false),gen_random_uuid());
  RAISE EXCEPTION 'TEST: cancelou pedido entregue';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Pedido entregue:%' THEN RAISE;END IF;END;
 ASSERT (SELECT cancelada_em IS NULL FROM public.vendas WHERE id=(r->>'venda_id')::uuid);
 closed:=public.express_rpc('caixa_fechar',jsonb_build_object('caixa_id',cash,'contado',105,'motivo','Teste conferência'),gen_random_uuid());
 PERFORM public.express_rpc('caixa_abrir','{"valor":0}',gen_random_uuid());
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1,'catalogo_versao',0))),gen_random_uuid());
 again:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',3))),gen_random_uuid());ASSERT (again->>'ordem')::int=1;
 -- Empresa B não lê atendimento da empresa A.
 PERFORM set_config('request.jwt.claim.sub','a0000000-0000-4000-8000-000000000002',true);
 BEGIN
  PERFORM public.express_rpc('detalhe',jsonb_build_object('id',paid_id));RAISE EXCEPTION 'TEST: vazamento entre empresas';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM<>'Atendimento não encontrado.' THEN RAISE;END IF;END;
 PERFORM set_config('request.jwt.claim.sub','a0000000-0000-4000-8000-000000000003',true);
 BEGIN
  PERFORM public.express_rpc('caixa_abrir','{"valor":0}',gen_random_uuid());RAISE EXCEPTION 'TEST: ignorou permissão';
 EXCEPTION WHEN insufficient_privilege THEN NULL;END;
 ASSERT NOT has_function_privilege('anon','public.express_rpc(text,jsonb,uuid)','execute');
 ASSERT NOT has_function_privilege('authenticated','private.express_finalizar(uuid,jsonb)','execute');
 ASSERT NOT has_table_privilege('authenticated','private.express_atendimentos','SELECT');
 UPDATE public.perfis SET permissoes=ARRAY['express_visualizar','express_caixa'] WHERE id='a0000000-0000-4000-8000-000000000003';
 ASSERT public.taxas_pagamento_obter() IS NOT NULL;
 RAISE NOTICE 'Express: pagamentos, estoque, nota a prazo, senha, esgotamento, entrega, caixa e isolamento aprovados.';
END $$;
ROLLBACK;
