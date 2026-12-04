-- Banco local somente. Nenhum dado de produção; termina em ROLLBACK.
BEGIN;
DO $test$
DECLARE e uuid:=gen_random_uuid();u uuid:=gen_random_uuid();p uuid;sid uuid;i1 uuid;i2 uuid;vid uuid;pay uuid;token uuid;device uuid:=gen_random_uuid();d jsonb;r jsonb;blocked boolean;
BEGIN
 INSERT INTO public.empresas(id,nome,status_conta,bloqueado) VALUES(e,'TESTE LOCAL COMANDA REABERTA','aprovado',false);
 INSERT INTO auth.users(id,email) VALUES(u,'rot-reaberta-'||u||'@example.invalid');
 INSERT INTO public.perfis(id,empresa_id,nome,papel,ativo) VALUES(u,e,'Teste','proprietario',true);
 INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo) VALUES(e,'rotisseria',true);
 INSERT INTO public.produtos(empresa_id,nome,preco_venda,quantidade_estoque,unidade_comercial) VALUES(e,'Produto local',50,50,'UN') RETURNING id INTO p;
 PERFORM set_config('request.jwt.claim.sub',u::text,true);
 PERFORM public.rotisseria_rpc('caixa_vincular','{}',device);PERFORM public.rotisseria_rpc('caixa_abrir','{"valor":0}',device);
 r:=public.rotisseria_rpc('abrir_comanda','{"numero":1}');sid:=(r->>'id')::uuid;
 r:=public.rotisseria_rpc('lancar',jsonb_build_object('id',sid,'produto_id',p,'preco',50,'quantidade',2,'chave',gen_random_uuid()));i1:=(r->>'item_id')::uuid;
 r:=public.rotisseria_rpc('lancar',jsonb_build_object('id',sid,'produto_id',p,'preco',50,'quantidade',1,'chave',gen_random_uuid()));i2:=(r->>'item_id')::uuid;
 d:=public.rotisseria_rpc('detalhe',jsonb_build_object('id',sid));r:=public.rotisseria_rpc('receber',jsonb_build_object('id',sid,'versao',d->'versao','forma','Pix','valor',150,'chave',gen_random_uuid()));vid:=(r->>'venda_id')::uuid;pay:=(r->>'pagamento_id')::uuid;
 d:=public.rotisseria_rpc('detalhe',jsonb_build_object('id',sid));token:=public.florest_autorizacao_emitir(u,u,'rotisseria_estornar',pay,'{"motivo":"Retornar comanda"}');
 d:=public.rotisseria_rpc('estornar',jsonb_build_object('id',sid,'versao',d->'versao','pagamento_id',pay,'motivo','Retornar comanda','token',token));
 PERFORM public.rotisseria_rpc('cancelar_item',jsonb_build_object('id',sid,'item_id',i1));
 d:=public.rotisseria_rpc('detalhe',jsonb_build_object('id',sid));
 IF (d->>'total')::numeric<>50 OR (d->>'saldo')::numeric<>50 THEN RAISE EXCEPTION 'Cancelamento não corrigiu o saldo';END IF;
 IF (SELECT total FROM public.vendas WHERE id=vid)<>50 OR (SELECT sum(subtotal) FROM public.itens_venda WHERE venda_id=vid)<>50 THEN RAISE EXCEPTION 'Projeção comercial não corrigida';END IF;
 IF (SELECT quantidade_estoque FROM public.produtos WHERE id=p)<>49 THEN RAISE EXCEPTION 'Cancelamento não devolveu estoque';END IF;
 IF NOT EXISTS(SELECT 1 FROM private.rotisseria_itens WHERE id=i1 AND cancelado) THEN RAISE EXCEPTION 'Perdeu auditoria do item cancelado';END IF;
 r:=public.rotisseria_rpc('receber',jsonb_build_object('id',sid,'versao',d->'versao','forma','Dinheiro','valor',50,'chave',gen_random_uuid()));pay:=(r->>'pagamento_id')::uuid;
 IF (r->>'venda_id')::uuid<>vid OR NOT (r->>'finalizada')::boolean THEN RAISE EXCEPTION 'Duplicou venda na quitação corrigida';END IF;
 d:=public.rotisseria_rpc('detalhe',jsonb_build_object('id',sid));token:=public.florest_autorizacao_emitir(u,u,'rotisseria_estornar',pay,'{"motivo":"Cancelar restante"}');d:=public.rotisseria_rpc('estornar',jsonb_build_object('id',sid,'versao',d->'versao','pagamento_id',pay,'motivo','Cancelar restante','token',token));
 PERFORM public.rotisseria_rpc('cancelar_item',jsonb_build_object('id',sid,'item_id',i2));
 d:=public.rotisseria_rpc('detalhe',jsonb_build_object('id',sid));IF (d->>'total')::numeric<>0 OR (SELECT quantidade_estoque FROM public.produtos WHERE id=p)<>50 THEN RAISE EXCEPTION 'Não cancelou todos os produtos';END IF;
 PERFORM public.rotisseria_rpc('fechar_vazia',jsonb_build_object('id',sid));
 IF NOT EXISTS(SELECT 1 FROM public.vendas WHERE id=vid AND cancelada_em IS NOT NULL AND total=0) OR (SELECT count(*) FROM public.vendas WHERE empresa_id=e)<>1 THEN RAISE EXCEPTION 'Venda vazia não preservou cancelamento';END IF;
 IF EXISTS(SELECT 1 FROM public.vendas_pagamentos WHERE empresa_id=e) THEN RAISE EXCEPTION 'Pagamento estornado ainda ativo';END IF;
END $test$;
SELECT 'PASS: venda quitada, estorno, cancelamento na comanda reaberta, projeção/estoque, nova quitação sem duplicar e cancelamento de todos os itens' resultado;
ROLLBACK;
