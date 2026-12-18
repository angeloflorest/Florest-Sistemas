DO $mig$
DECLARE def text;
BEGIN
 SELECT pg_get_functiondef(oid) INTO STRICT def FROM pg_proc
 WHERE oid='private.express_finalizar(uuid,jsonb)'::regprocedure AND md5(prosrc)='0548827f4f5740c5f48c7580ab468a88';
 def:=replace(def,'IF saldo IS NULL OR saldo<r.quantidade THEN',
 $src$IF saldo IS NULL OR (saldo < r.quantidade AND NOT EXISTS (
    SELECT 1 FROM public.configuracoes_empresa cfg
    WHERE cfg.empresa_id=p_empresa AND cfg.permitir_venda_sem_estoque IS TRUE
  )) THEN$src$);
 IF strpos(def,'cfg.permitir_venda_sem_estoque IS TRUE')=0 THEN RAISE EXCEPTION 'Revisar validação do estoque Express'; END IF;
 EXECUTE def;
END $mig$;