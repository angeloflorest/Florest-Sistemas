BEGIN;
SET LOCAL lock_timeout='3s';
SET LOCAL statement_timeout='30s';
ALTER TABLE private.express_atendimentos DROP CONSTRAINT express_atendimentos_check1;
ALTER TABLE private.express_atendimentos ADD CONSTRAINT express_atendimentos_check1 CHECK (senha IS NULL OR origem IN ('pdv','pedido'));
-- Preserve a autorização, os bloqueios e a idempotência da RPC existente.
DO $patch$
DECLARE f text;
BEGIN
 f:=pg_get_functiondef('private.express_finalizar(uuid,jsonb)'::regprocedure);
 IF md5(f)<>'af421d29d4cef49db3b5f8261d6c39e4' THEN RAISE EXCEPTION 'Base Express finalizar alterada; revisar a migração.';END IF;
 f:=replace(f,'IF a.origem=''pdv'' THEN','IF a.origem IN (''pdv'',''pedido'') THEN');
 EXECUTE f;
 f:=pg_get_functiondef('private.express_operar(uuid,text,jsonb)'::regprocedure);
 IF md5(f)<>'b3267297ce1a4f32659463a35bd5694c' THEN RAISE EXCEPTION 'Base Express operar alterada; revisar a migração.';END IF;
 f:=replace(f,$old$  res:=private.express_recibo(p_empresa,a.id);
  id:=private.impressao_job_criar(p_empresa,'caixa','recibo','express:recibo:'||a.id||':'||(p_dados->>'chave_impressao')::uuid,'Express — Venda '||a.ordem,res,auth.uid());
  RETURN jsonb_build_object('job_id',id,'impressora_configurada',EXISTS(SELECT 1 FROM public.impressao_destino_impressora WHERE empresa_id=p_empresa AND destino_codigo='caixa'));$old$,$new$  lim:=coalesce((p_dados->>'vias')::integer,1);
  IF lim NOT BETWEEN 1 AND 2 THEN RAISE EXCEPTION 'Escolha uma ou duas vias.';END IF;
  lista:='[]'::jsonb;
  FOR num IN 1..lim LOOP
   res:=private.express_recibo(p_empresa,a.id);
   res:=jsonb_set(res,'{itens}',jsonb_build_array(jsonb_build_object('nome',CASE WHEN num=1 THEN 'VIA DO CLIENTE' ELSE 'VIA DO ESTABELECIMENTO' END,'descritivo',true))||(res->'itens'));
   id:=private.impressao_job_criar(p_empresa,'caixa','recibo','express:recibo:'||a.id||':'||(p_dados->>'chave_impressao')::uuid||CASE WHEN num=1 THEN '' ELSE ':via2' END,'Express — Venda '||a.ordem||' — Via '||num,res,auth.uid());
   lista:=lista||jsonb_build_array(id);
  END LOOP;
  RETURN jsonb_build_object('job_id',id,'job_ids',lista,'vias',lim,'impressora_configurada',EXISTS(SELECT 1 FROM public.impressao_destino_impressora WHERE empresa_id=p_empresa AND destino_codigo='caixa'));$new$);
 IF position('FOR num IN 1..lim LOOP' in f)=0 THEN RAISE EXCEPTION 'Trecho de impressão Express não encontrado.';END IF;
 f:=replace(f,$old$ IF p_acao='cancelar' THEN
  IF a.estado='cancelado'$old$,$new$ IF p_acao='cancelar' THEN
  IF a.estado='entregue' THEN RAISE EXCEPTION 'Pedido entregue: disponível somente para consulta no Histórico.';END IF;
  IF a.estado='cancelado'$new$);
 EXECUTE f;
END $patch$;
COMMIT;
