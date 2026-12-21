-- O Express já grava cliente_nome no atendimento. Incluí-lo na lista de mesas
-- da Istambul aproveita a mesma leitura e não altera o contrato dos demais.
DO $migration$
DECLARE
  definition text := pg_get_functiondef('public.express_rpc(text,jsonb,uuid)'::regprocedure);
  before_code constant text := $old$jsonb_build_object('numero',n,'id',mesa_atual.id,'estado',mesa_atual.estado,'total',mesa_atual.total) ORDER BY n$old$;
  after_code constant text := $new$jsonb_build_object('numero',n,'id',mesa_atual.id,'estado',mesa_atual.estado,'total',mesa_atual.total) ||
    CASE WHEN e = '370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND mesa_atual.id IS NOT NULL
      THEN jsonb_build_object('cliente_nome',mesa_atual.cliente_nome) ELSE '{}'::jsonb END ORDER BY n$new$;
BEGIN
  IF strpos(definition, after_code) > 0 THEN RETURN; END IF;
  IF (length(definition)-length(replace(definition,before_code,''))) <> length(before_code) THEN
    RAISE EXCEPTION 'Trecho da lista de mesas Express não reconhecido; migração não aplicada.';
  END IF;
  EXECUTE replace(definition,before_code,after_code);
END
$migration$;
