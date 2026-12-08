\set ON_ERROR_STOP on
BEGIN;
SET request.jwt.claim.sub='a0000000-0000-4000-8000-000000000001';
DO $$
DECLARE a jsonb;r jsonb;cfg jsonb;prints jsonb;retry jsonb;batch uuid:=gen_random_uuid();k uuid:=gen_random_uuid();n integer;
BEGIN
 a:=public.express_rpc('abrir','{"origem":"pedido","modalidade":"retirada","cliente_nome":"TESTE local"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1,'catalogo_versao',0))),gen_random_uuid());
 r:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'pagamentos',jsonb_build_array(jsonb_build_object('forma_pagamento','Pix','valor',3))),gen_random_uuid());
 ASSERT (r->>'senha')::int BETWEEN 1 AND 999,'Pedido de retirada sem senha';
 cfg:=jsonb_build_object('id',a->>'id','chave_impressao',batch,'vias',2);
 prints:=public.express_rpc('imprimir',cfg,k);
 retry:=public.express_rpc('imprimir',cfg,k);ASSERT prints=retry;
 retry:=public.express_rpc('imprimir',cfg,gen_random_uuid());ASSERT prints->'job_ids'=retry->'job_ids','Reenvio duplicou impressão';
 ASSERT jsonb_array_length(prints->'job_ids')=2;
 SELECT count(*) INTO n FROM public.impressao_jobs j WHERE j.id IN (SELECT value::text::uuid FROM jsonb_array_elements_text(prints->'job_ids')) AND j.payload->>'senha'=r->>'senha';
 ASSERT n=2,'Ambas as vias devem conter a senha';
 PERFORM public.express_rpc('pronto',jsonb_build_object('id',a->>'id'),gen_random_uuid());
 PERFORM public.express_rpc('entregar',jsonb_build_object('id',a->>'id'),gen_random_uuid());
 ASSERT NOT EXISTS(SELECT 1 FROM jsonb_array_elements(public.express_rpc('fila','{"origem":"pedido"}')->'itens') WHERE value->>'id'=a->>'id');
 ASSERT public.express_rpc('detalhe',jsonb_build_object('id',a->>'id'))->>'estado'='entregue';
 BEGIN
  PERFORM public.express_rpc('cancelar',jsonb_build_object('id',a->>'id','motivo','Teste local'),gen_random_uuid());
  RAISE EXCEPTION 'TESTE: permitiu alterar entregue';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Pedido entregue:%' THEN RAISE;END IF;END;
 BEGIN
  PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',4,'itens','[]'::jsonb),gen_random_uuid());
  RAISE EXCEPTION 'TESTE: permitiu lançar em entregue';
 EXCEPTION WHEN raise_exception THEN IF SQLERRM NOT LIKE 'Atendimento alterado.%' THEN RAISE;END IF;END;
 -- Nota a prazo sempre vence no dia 1 do próximo mês, mesmo sem data no cliente.
 a:=public.express_rpc('abrir','{"origem":"pdv"}',gen_random_uuid());
 PERFORM public.express_rpc('lancar',jsonb_build_object('id',a->>'id','versao',1,'itens',jsonb_build_array(jsonb_build_object('produto_id','b0000000-0000-4000-8000-000000000004','quantidade',1,'catalogo_versao',0))),gen_random_uuid());
 r:=public.express_rpc('finalizar',jsonb_build_object('id',a->>'id','versao',2,'prazo',true,'cliente_id','c0000000-0000-4000-8000-000000000001','vencimento','2000-01-01','pagamentos','[]'::jsonb),gen_random_uuid());
 ASSERT (SELECT vencimento=((date_trunc('month',now() AT TIME ZONE 'America/Sao_Paulo') + interval '1 month')::date) FROM public.contas_receber WHERE id=(r->>'titulo_id')::uuid),'Nota a prazo com vencimento incorreto';
END $$;
ROLLBACK;
