DO $mig$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc WHERE oid='public.express_rpc(text,jsonb,uuid)'::regprocedure AND md5(prosrc)='fa45f4a3d7644df87b1ce4897a589946';
 def:=replace(def,'produtos,jsonb_array_length(itens) quantidade_itens',$src$produtos,jsonb_array_length(itens) quantidade_itens,
    (SELECT jsonb_agg(jsonb_build_object('nome',item->>'nome','quantidade',item->'quantidade') ORDER BY pos)
     FROM jsonb_array_elements(itens) WITH ORDINALITY AS dados(item,pos)) linhas_pedido$src$);
 IF strpos(def,'linhas_pedido')=0 THEN RAISE EXCEPTION 'Confirme a consulta de pedidos'; END IF;
 EXECUTE def;
END $mig$;