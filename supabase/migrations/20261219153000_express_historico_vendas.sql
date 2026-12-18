DO $mig$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc WHERE oid='public.express_rpc(text,jsonb,uuid)'::regprocedure AND md5(prosrc)='6bd2facfe4e692961912e0ade81d8f30';
 def:=replace(def,$src$ IF p_acao='catalogo' AND p_dados->>'modo'='rapido' THEN$src$,$src$ IF p_acao='historico' AND p_dados->>'modo'='vendas' THEN
 SELECT jsonb_build_object('itens',coalesce(jsonb_agg(x ORDER BY x.criado_em DESC,x.id DESC),'[]'::jsonb))
 INTO res FROM (
 SELECT atd.id,atd.senha,v.numero_venda,v.total,v.criado_em,
 (SELECT df.status FROM public.documentos_fiscais df
 WHERE df.empresa_id=e AND df.venda_id=v.id AND df.tipo_documento='nfce'
 ORDER BY (df.status='autorizada') DESC NULLS LAST,df.created_at DESC,df.id DESC LIMIT 1) cupom
 FROM private.express_atendimentos atd JOIN public.vendas v ON v.empresa_id=atd.empresa_id AND v.id=atd.venda_id
 WHERE atd.empresa_id=e AND atd.estado IN ('aguardando','pronto','entregue') AND v.cancelada_em IS NULL
 AND (termo='' OR CASE p_dados->>'campo'
 WHEN 'valor' THEN v.total=termo::numeric
 WHEN 'senha' THEN atd.senha::text=termo
 ELSE v.numero_venda::text=termo END)
 ORDER BY v.criado_em DESC,atd.id DESC LIMIT 11 OFFSET offset_n
 ) x;
 RETURN res;
 END IF;
 IF p_acao='catalogo' AND p_dados->>'modo'='rapido' THEN$src$);
 def:=replace(def,$src$  ), achados AS ($src$,$src$   AND (coalesce(p_dados->>'somente_compostos','')<>'true' OR c.tipo IN ('prato','combo'))
  ), achados AS ($src$);
 EXECUTE def;
END $mig$;