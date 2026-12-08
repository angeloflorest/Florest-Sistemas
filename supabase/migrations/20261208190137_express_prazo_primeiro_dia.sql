BEGIN;
SET LOCAL lock_timeout='3s';
DO $patch$
DECLARE f text;
BEGIN
 f:=pg_get_functiondef('private.express_finalizar(uuid,jsonb)'::regprocedure);
 IF md5(f)<>'f4110609c86d30110a048e7329d01bd5' THEN RAISE EXCEPTION 'Base Express alterada; revisar vencimento antes de publicar.';END IF;
 f:=replace(f,$old$venc date:=nullif(p_dados->>'vencimento','')::date;$old$,$new$venc date:=((date_trunc('month',now() AT TIME ZONE 'America/Sao_Paulo') + interval '1 month')::date);$new$);
 IF position('venc date:=((date_trunc' in f)=0 THEN RAISE EXCEPTION 'Regra de vencimento não localizada.';END IF;
 EXECUTE f;
END $patch$;
COMMIT;
