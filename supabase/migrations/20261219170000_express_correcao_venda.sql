DO $mig$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc WHERE oid='private.express_operar(uuid,text,jsonb)'::regprocedure AND md5(prosrc)='b5dc6b5e55da21b958deddb8cfea2cd5';
 IF strpos(def,$s$  IF a.estado='entregue' THEN RAISE EXCEPTION 'Pedido entregue: disponível somente para consulta no Histórico.';END IF;$s$)=0 THEN RAISE EXCEPTION 'Revisar cancelamento'; END IF;
 def:=replace(def,$s$  IF a.estado='entregue' THEN RAISE EXCEPTION 'Pedido entregue: disponível somente para consulta no Histórico.';END IF;$s$,$s$  IF a.estado='entregue' AND (a.venda_id IS NULL OR p_dados->>'historico' IS DISTINCT FROM 'true') THEN RAISE EXCEPTION 'Use o Histórico para cancelar uma venda entregue.';END IF;
  IF p_dados->>'historico'='true' THEN
   PERFORM private.express_exigir('express_caixa');
   IF a.venda_id IS NULL OR a.venda_id IS DISTINCT FROM (p_dados->>'venda_id')::uuid OR a.versao IS DISTINCT FROM (p_dados->>'versao')::integer THEN RAISE EXCEPTION 'Venda alterada. Atualize o histórico.'; END IF;
  END IF;
  IF p_dados->>'corrigir'='true' THEN
   PERFORM private.express_exigir('express_lancar');
   IF p_dados->>'historico' IS DISTINCT FROM 'true' OR p_dados->>'devolver_estoque' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Correção inválida.'; END IF;
  END IF;
  IF a.venda_id IS NOT NULL AND a.estado<>'cancelado' THEN
   PERFORM 1 FROM public.vendas v WHERE v.id=a.venda_id AND v.empresa_id=p_empresa AND v.cancelada_em IS NULL FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Venda já cancelada ou indisponível.';END IF;
   IF EXISTS(SELECT 1 FROM public.documentos_fiscais df WHERE df.empresa_id=p_empresa AND df.venda_id=a.venda_id AND df.status='processando') THEN RAISE EXCEPTION 'Aguarde o processamento fiscal.';END IF;
  END IF;$s$);
 IF strpos(def,$s$  RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Operação Express inválida.';$s$)=0 THEN RAISE EXCEPTION 'Revisar cancelamento'; END IF;
 def:=replace(def,$s$  RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Operação Express inválida.';$s$,$s$  IF p_dados->>'corrigir'='true' THEN
   res:=private.express_operar(p_empresa,'abrir',jsonb_build_object('origem',a.origem,'mesa',a.mesa,'modalidade',a.modalidade,'cliente_nome',a.cliente_nome,'endereco',a.endereco));
   UPDATE private.express_atendimentos AS dest SET itens=a.itens,total=a.total,desconto=a.desconto,acrescimo=a.acrescimo,servico=a.servico,cliente_id=a.cliente_id
    WHERE dest.empresa_id=p_empresa AND dest.id=(res->>'id')::uuid AND dest.estado='aberto';
   IF NOT FOUND THEN RAISE EXCEPTION 'Não foi possível abrir a correção.';END IF;
   RETURN res;
  END IF;
  RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Operação Express inválida.';$s$);
 IF strpos(def,$s$motivo=motivo,cancelado_por$s$)=0 THEN RAISE EXCEPTION 'Revisar cancelamento'; END IF;
 def:=replace(def,$s$motivo=motivo,cancelado_por$s$,$s$motivo=operar.motivo,cancelado_por$s$);
 EXECUTE def;
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc WHERE oid='public.express_rpc(text,jsonb,uuid)'::regprocedure AND md5(prosrc)='780b7bc7b3562137aaef859a296c3a24';
 def:=replace(def,'SELECT atd.id,atd.senha,v.numero_venda','SELECT atd.id,atd.senha,atd.itens,atd.caixa_id,v.numero_venda');
 EXECUTE def;
END $mig$;