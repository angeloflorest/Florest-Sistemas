DO $mig$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc WHERE oid='private.express_operar(uuid,text,jsonb)'::regprocedure AND md5(prosrc)='3ad7e0a3f3b48af8c00e0e190c0b4578';
 IF strpos(def,$s$IF coalesce((p_dados->>'devolver_estoque')::boolean,false) THEN
    FOR r IN SELECT * FROM private.express_consumos WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT devolvido ORDER BY produto_id LOOP
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=p_empresa AND public.produtos.id=r.produto_id;
    END LOOP;
    UPDATE private.express_consumos SET devolvido=true WHERE empresa_id=p_empresa AND atendimento_id=a.id;
   END IF;$s$)=0 THEN RAISE EXCEPTION 'Revisar devolução'; END IF;
 EXECUTE replace(def,$s$IF coalesce((p_dados->>'devolver_estoque')::boolean,false) THEN
    FOR r IN SELECT * FROM private.express_consumos WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT devolvido ORDER BY produto_id LOOP
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=p_empresa AND public.produtos.id=r.produto_id;
    END LOOP;
    UPDATE private.express_consumos SET devolvido=true WHERE empresa_id=p_empresa AND atendimento_id=a.id;
   END IF;$s$,$s$FOR r IN SELECT * FROM private.express_consumos WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT devolvido ORDER BY produto_id LOOP
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=p_empresa AND public.produtos.id=r.produto_id;
    END LOOP;
    UPDATE private.express_consumos SET devolvido=true WHERE empresa_id=p_empresa AND atendimento_id=a.id;$s$);
END $mig$;