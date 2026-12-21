-- A marca opt-in do comprovante Express orienta o navegador e o Print Agent.
-- A linha descritiva continua presente para estações com agente antigo.
DO $migration$
DECLARE
  definition text := pg_get_functiondef('private.express_recibo(uuid,uuid)'::regprocedure);
  before_code constant text := $old$'cancelada',a.estado='cancelado');$old$;
  after_code constant text := $new$'cancelada',a.estado='cancelado')
   || CASE WHEN p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND a.senha IS NOT NULL
      THEN jsonb_build_object('senha_cabecalho',true) ELSE '{}'::jsonb END;$new$;
BEGIN
  IF strpos(definition,after_code)>0 THEN RETURN; END IF;
  IF (length(definition)-length(replace(definition,before_code,'')))<>length(before_code) THEN
    RAISE EXCEPTION 'Trecho do comprovante Express não reconhecido; migração não aplicada.';
  END IF;
  EXECUTE replace(definition,before_code,after_code);
END
$migration$;
