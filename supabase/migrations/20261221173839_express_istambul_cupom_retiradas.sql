-- Somente comprovante não fiscal do Express da Istambul: em pratos, listar as retiradas.
-- Guardar a retirada junto do item conserva o texto mesmo se a receita mudar depois.
DO $migration$
DECLARE
  definition text;
  before_code text;
  after_code text;
BEGIN
  definition := pg_get_functiondef('private.express_item(uuid,jsonb)'::regprocedure);
  before_code := $old$linhas jsonb:='[]';baixas$old$;
  after_code := $new$linhas jsonb:='[]';retirados jsonb:='[]';baixas$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_item(uuid,jsonb) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  before_code := $old$   selecionado:=selecionado+n;
   IF n>0 THEN$old$;
  after_code := $new$   selecionado:=selecionado+n;
   IF p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND c.tipo='prato' AND n=0 AND coalesce((x->>'padrao')::integer,0)>0 THEN
    retirados:=retirados||jsonb_build_array(ap.nome);
   END IF;
   IF n>0 THEN$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_item(uuid,jsonb) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  before_code := $old$'baixas',baixas,'solicitacao',p_dados);$old$;
  after_code := $new$'baixas',baixas,'solicitacao',p_dados)
  || CASE WHEN p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND c.tipo='prato' THEN jsonb_build_object('retirados_cupom',retirados) ELSE '{}'::jsonb END;$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_item(uuid,jsonb) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  EXECUTE definition;

  definition := pg_get_functiondef('private.express_recibo(uuid,uuid)'::regprocedure);
  before_code := $old$pag jsonb;empresa text;$old$;
  after_code := $new$pag jsonb;empresa text;retirados jsonb;sem_itens text[];n integer;$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_recibo(uuid,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  before_code := $old$  FOR x IN SELECT value FROM jsonb_array_elements(it->'componentes') LOOP$old$;
  after_code := $new$  retirados:=NULL;
  IF p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid THEN
   IF jsonb_typeof(it->'retirados_cupom')='array' THEN
    retirados:=it->'retirados_cupom';
   ELSE
    -- Os comprovantes antigos só usam a receita quando a versão armazenada ainda coincide.
    SELECT coalesce((
     SELECT jsonb_agg(p.nome ORDER BY cl.ord)
     FROM jsonb_array_elements(c.componentes) WITH ORDINALITY cl(comp,ord)
     JOIN public.produtos p ON p.empresa_id=p_empresa AND p.id=(cl.comp->>'produto_id')::uuid
     WHERE coalesce((cl.comp->>'padrao')::integer,0)>0 AND EXISTS (
      SELECT 1 FROM jsonb_array_elements(coalesce(it->'solicitacao'->'escolhas','[]'::jsonb)) sel
      WHERE sel->>'produto_id'=cl.comp->>'produto_id' AND (sel->>'quantidade')::integer=0
     )
    ),'[]'::jsonb) INTO retirados
    FROM private.express_produtos c
    WHERE c.empresa_id=p_empresa AND c.produto_id=(it->>'produto_id')::uuid AND c.tipo='prato'
      AND c.versao=(it->'solicitacao'->>'catalogo_versao')::integer;
   END IF;
  END IF;
  IF retirados IS NOT NULL AND jsonb_array_length(retirados)>0 THEN
   SELECT array_agg('sem '||lower(btrim(nome)) ORDER BY ord)
    INTO sem_itens FROM jsonb_array_elements_text(retirados) WITH ORDINALITY t(nome,ord);
   n:=cardinality(sem_itens);
   IF n>0 THEN
    linhas:=linhas||jsonb_build_array(jsonb_build_object(
     'nome','S'||substr(CASE WHEN n=1 THEN sem_itens[1] ELSE array_to_string(sem_itens[1:n-1],', ')||' e '||sem_itens[n] END,2),
     'descritivo',true));
   END IF;
  END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(it->'componentes')
   WHERE retirados IS NULL OR value->>'tipo'='acrescimo'
  LOOP$new$;
  IF strpos(definition, after_code) = 0 THEN
    IF (length(definition) - length(replace(definition, before_code, ''))) <> length(before_code) THEN
      RAISE EXCEPTION 'Trecho de private.express_recibo(uuid,uuid) não reconhecido.';
    END IF;
    definition := replace(definition, before_code, after_code);
  END IF;
  EXECUTE definition;
END
$migration$;
