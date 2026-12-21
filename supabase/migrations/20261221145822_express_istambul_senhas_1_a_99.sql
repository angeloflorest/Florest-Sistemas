-- Somente novas senhas de retirada da Istambul usam a faixa 1–99.
-- Senhas existentes e o índice único para atendimentos ativos ficam intactos.
DO $migration$
DECLARE
  definition text;
  before_code text;
  after_code text;
BEGIN
  definition := pg_get_functiondef('private.express_reservar_senha(uuid,uuid)'::regprocedure);
  before_code := $old$DECLARE n integer;$old$;
  after_code := $new$DECLARE n integer; limite constant integer := (CASE WHEN e = '370aaa34-ba87-4039-9b65-1998998019a0'::uuid THEN 99 ELSE 999 END);$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_reservar_senha(uuid,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  before_code := $old$generate_series(1,999)s$old$;
  after_code := $new$generate_series(1,limite)s$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_reservar_senha(uuid,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  before_code := $old$'As 999 senhas estão reservadas. Entregue ou cancele um atendimento.'$old$;
  after_code := $new$'As % senhas estão reservadas. Entregue ou cancele um atendimento.', limite$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_reservar_senha(uuid,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  EXECUTE definition;

  definition := pg_get_functiondef('public.express_rpc(text,jsonb,uuid)'::regprocedure);
  before_code := $old$999-(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=e AND senha IS NOT NULL AND estado IN ('aberto','aguardando','pronto'))$old$;
  after_code := $new$(CASE WHEN e = '370aaa34-ba87-4039-9b65-1998998019a0'::uuid THEN 99 ELSE 999 END)-(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=e AND senha BETWEEN 1 AND (CASE WHEN e = '370aaa34-ba87-4039-9b65-1998998019a0'::uuid THEN 99 ELSE 999 END) AND estado IN ('aberto','aguardando','pronto'))$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de public.express_rpc(text,jsonb,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  EXECUTE definition;
END
$migration$;
