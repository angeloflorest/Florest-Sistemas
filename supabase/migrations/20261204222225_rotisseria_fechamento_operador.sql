-- Fechamento na aba Caixa por operador autorizado, independentemente do navegador.
DO $migration$
DECLARE src text;old text;
BEGIN
 src:=pg_get_functiondef('private.rotisseria_rpc(text,jsonb,uuid)'::regprocedure);
 old:='IF NOT private.perm(''rotisseria_caixa'') OR (p_acao<>''receber'' AND NOT dispositivo) THEN';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'Regra do caixa alterada; revisar esta migração.';END IF;
 EXECUTE replace(src,old,'IF NOT private.perm(''rotisseria_caixa'') OR (p_acao NOT IN (''receber'',''caixa_fechar'') AND NOT dispositivo) THEN');
END $migration$;
