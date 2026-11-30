-- public.admin_aprovar_empresa(p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.admin_aprovar_empresa(p_empresa_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

    if not public.florest_eh_admin() then
        raise exception 'Acesso negado.';
    end if;

    update public.empresas
    set
        status_conta = 'aprovado',
        bloqueado = false,
        aprovado_em = now(),
        aprovado_por = auth.uid(),
        bloqueado_em = null,
        bloqueado_motivo = null
    where id = p_empresa_id;

    if not found then
        raise exception 'Empresa não encontrada.';
    end if;

end;
$function$

-- public.admin_atualizar_empresa(p_empresa_id uuid, p_responsavel text, p_email text, p_vencimento date, p_valor_mensal numeric, p_status_pagamento text, p_observacoes text)
CREATE OR REPLACE FUNCTION public.admin_atualizar_empresa(p_empresa_id uuid, p_responsavel text, p_email text, p_vencimento date, p_valor_mensal numeric, p_status_pagamento text, p_observacoes text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

    if not public.florest_eh_admin() then
        raise exception 'Acesso negado.';
    end if;

    if p_status_pagamento not in ('em_dia', 'atrasado') then
        raise exception 'Status de pagamento inválido.';
    end if;

    update public.empresas
    set
        responsavel = p_responsavel,
        email = p_email,
        vencimento = p_vencimento,
        valor_mensal = p_valor_mensal,
        status_pagamento = p_status_pagamento,
        observacoes = p_observacoes
    where id = p_empresa_id;

    if not found then
        raise exception 'Empresa não encontrada.';
    end if;

end;
$function$

-- public.admin_bloquear_empresa(p_empresa_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.admin_bloquear_empresa(p_empresa_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

    if not public.florest_eh_admin() then
        raise exception 'Acesso negado.';
    end if;

    update public.empresas
    set
        bloqueado = true,
        status_conta = 'bloqueado',
        bloqueado_em = now(),
        bloqueado_motivo = p_motivo
    where id = p_empresa_id;

    if not found then
        raise exception 'Empresa não encontrada.';
    end if;

end;
$function$

-- public.admin_configurar_modulo(p_empresa_id uuid, p_modulo text, p_ativo boolean)
CREATE OR REPLACE FUNCTION public.admin_configurar_modulo(p_empresa_id uuid, p_modulo text, p_ativo boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF NOT public.florest_eh_admin() THEN RAISE EXCEPTION 'Acesso negado.'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.empresas WHERE id=p_empresa_id) THEN RAISE EXCEPTION 'Empresa não encontrada.'; END IF;
 IF p_modulo NOT IN ('pet','bar','gastronomia','rotisseria') THEN RAISE EXCEPTION 'Módulo inválido.'; END IF;
 IF p_ativo AND p_modulo IN ('bar','gastronomia')
    AND p_empresa_id <> '8b48baee-bb29-45ac-8e4d-b9432c603f38'::uuid
    AND EXISTS(SELECT 1 FROM public.empresa_modulos em WHERE em.empresa_id=p_empresa_id AND em.modulo=CASE WHEN p_modulo='bar' THEN 'gastronomia' ELSE 'bar' END AND em.ativo)
 THEN RAISE EXCEPTION 'Uma empresa pode contratar Bar ou Gastronomia, não ambos.'; END IF;
 INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo) VALUES(p_empresa_id,p_modulo,p_ativo)
 ON CONFLICT(empresa_id,modulo) DO UPDATE SET ativo=excluded.ativo;
END $function$

-- public.admin_ler_cadastro_documental(p_empresa uuid)
CREATE OR REPLACE FUNCTION public.admin_ler_cadastro_documental(p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.florest_eh_admin(),false) THEN RAISE EXCEPTION 'Acesso negado.' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.empresas WHERE id=p_empresa) THEN RAISE EXCEPTION 'Empresa não encontrada.';END IF;
 RETURN jsonb_build_object('empresa_id',p_empresa,'cliente',coalesce((SELECT dados FROM private.admin_cadastros_documentais WHERE empresa_id=p_empresa),'{}'::jsonb),'prestador',coalesce((SELECT dados FROM private.admin_prestador_documental WHERE id),'{}'::jsonb));
END $function$

-- public.admin_listar_empresas()
CREATE OR REPLACE FUNCTION public.admin_listar_empresas()
 RETURNS TABLE(empresa_id uuid, nome text, razao_social text, cnpj text, responsavel text, email text, telefone text, status_conta text, bloqueado boolean, vencimento date, valor_mensal numeric, status_pagamento text, observacoes text, pet_ativo boolean, bar_ativo boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

    if not public.florest_eh_admin() then
        raise exception 'Acesso negado.';
    end if;

    return query
    select
        e.id,
        e.nome,
        e.razao_social,
        e.cnpj,
        e.responsavel,
        e.email,
        e.telefone,
        e.status_conta,
        e.bloqueado,
        e.vencimento,
        e.valor_mensal,
        e.status_pagamento,
        e.observacoes,

        coalesce(
            (
                select em.ativo
                from public.empresa_modulos em
                where em.empresa_id = e.id
                  and em.modulo = 'pet'
                limit 1
            ),
            false
        ) as pet_ativo,

        coalesce(
            (
                select em.ativo
                from public.empresa_modulos em
                where em.empresa_id = e.id
                  and em.modulo = 'bar'
                limit 1
            ),
            false
        ) as bar_ativo

    from public.empresas e
    order by e.nome;
end;
$function$

-- public.admin_listar_gastronomia_modulos()
CREATE OR REPLACE FUNCTION public.admin_listar_gastronomia_modulos()
 RETURNS TABLE(empresa_id uuid, ativo boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF NOT public.florest_eh_admin() THEN RAISE EXCEPTION 'Acesso negado.'; END IF;
 RETURN QUERY SELECT em.empresa_id,em.ativo FROM public.empresa_modulos em WHERE em.modulo='gastronomia';
END $function$

-- public.admin_listar_rotisseria_modulos()
CREATE OR REPLACE FUNCTION public.admin_listar_rotisseria_modulos()
 RETURNS TABLE(empresa_id uuid, ativo boolean)
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT * FROM private.admin_listar_rotisseria_modulos();
$function$

-- public.admin_maria_cambio_salvar(p_taxa numeric)
CREATE OR REPLACE FUNCTION public.admin_maria_cambio_salvar(p_taxa numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  if p_taxa is not null and (p_taxa <= 0 or p_taxa > 100) then raise exception 'Taxa de câmbio inválida.'; end if;
  update public.maria_config_global set taxa_brl_por_usd = round(p_taxa, 4), taxa_atualizada_em = case when p_taxa is null then null else now() end,
         atualizado_em = now() where id;
  return jsonb_build_object('ok', true, 'taxa_brl_por_usd', round(p_taxa, 4));
end $function$

-- public.admin_maria_configurar(p_empresa_id uuid, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.admin_maria_configurar(p_empresa_id uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_ov jsonb; k text; v jsonb; v_plano text; v_uid uuid := auth.uid(); v_ativa boolean; v_obs text;
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos.'; end if;
  if not exists (select 1 from public.empresas where id = p_empresa_id) then raise exception 'Empresa não encontrada.'; end if;

  insert into public.maria_empresa_config (empresa_id) values (p_empresa_id) on conflict do nothing;
  select limites_override into v_ov from public.maria_empresa_config where empresa_id = p_empresa_id for update;

  if p_dados ? 'plano' then
    v_plano := p_dados->>'plano';
    if not exists (select 1 from public.maria_planos where codigo = v_plano and ativo) then raise exception 'Plano inexistente ou inativo.'; end if;
  end if;
  if p_dados ? 'ativa' then
    if jsonb_typeof(p_dados->'ativa') <> 'boolean' then raise exception 'O campo ativa deve ser verdadeiro ou falso.'; end if;
    v_ativa := (p_dados->>'ativa')::boolean;
  end if;
  if p_dados ? 'observacao' then v_obs := left(btrim(coalesce(p_dados->>'observacao','')), 500); end if;

  foreach k in array array['limite_interacoes_mes','limite_tokens_mes','limite_custo_usd_mes'] loop
    if p_dados ? k then
      v := p_dados->k;
      if jsonb_typeof(v) = 'null' then v_ov := v_ov || jsonb_build_object(k, null);
      elsif jsonb_typeof(v) = 'number' and (v#>>'{}')::numeric >= 0
            and ((k = 'limite_custo_usd_mes' and (v#>>'{}')::numeric <= 99999999)
              or (k = 'limite_interacoes_mes' and (v#>>'{}')::numeric = trunc((v#>>'{}')::numeric) and (v#>>'{}')::numeric <= 2000000000)
              or (k = 'limite_tokens_mes' and (v#>>'{}')::numeric = trunc((v#>>'{}')::numeric) and (v#>>'{}')::numeric <= 900000000000000))
        then v_ov := v_ov || jsonb_build_object(k, v);
      else raise exception 'Valor inválido para % (inteiro não negativo dentro do limite; custo até 99.999.999).', k; end if;
    end if;
  end loop;
  foreach k in array array['permite_acoes','permite_consultoria'] loop
    if p_dados ? k then
      if jsonb_typeof(p_dados->k) = 'boolean' then v_ov := v_ov || jsonb_build_object(k, p_dados->k);
      elsif jsonb_typeof(p_dados->k) = 'null' then v_ov := v_ov - k;
      else raise exception 'Valor inválido para %.', k; end if;
    end if;
  end loop;
  if p_dados ? 'usar_plano' then
    if jsonb_typeof(p_dados->'usar_plano') <> 'array' then raise exception 'usar_plano deve ser uma lista.'; end if;
    for k in select jsonb_array_elements_text(p_dados->'usar_plano') loop
      if k not in ('limite_interacoes_mes','limite_tokens_mes','limite_custo_usd_mes','permite_acoes','permite_consultoria') then raise exception 'Chave inválida em usar_plano.'; end if;
      v_ov := v_ov - k;
    end loop;
  end if;

  update public.maria_empresa_config set
      ativa = coalesce(v_ativa, ativa), plano = coalesce(v_plano, plano), limites_override = v_ov,
      observacao = case when p_dados ? 'observacao' then nullif(v_obs,'') else observacao end,
      atualizado_em = now(), atualizado_por = v_uid
   where empresa_id = p_empresa_id;
  perform private.maria_auditar(p_empresa_id, v_uid, 'config_admin', null, 'config', private.maria_scrub(p_dados - 'observacao'), private.maria_config_efetiva(p_empresa_id), false, null, null);
  return private.maria_config_efetiva(p_empresa_id);
end $function$

-- public.admin_maria_detalhe(p_empresa_id uuid, p_meses integer)
CREATE OR REPLACE FUNCTION public.admin_maria_detalhe(p_empresa_id uuid, p_meses integer DEFAULT 6)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_taxa numeric; v_m integer := least(greatest(coalesce(p_meses,6),1),24);
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  if not exists (select 1 from public.empresas where id = p_empresa_id) then raise exception 'Empresa não encontrada.'; end if;
  select taxa_brl_por_usd into v_taxa from public.maria_config_global where id;
  return jsonb_build_object(
    'config', private.maria_config_efetiva(p_empresa_id),
    'observacao', (select observacao from public.maria_empresa_config where empresa_id = p_empresa_id),
    'overrides', coalesce((select limites_override from public.maria_empresa_config where empresa_id = p_empresa_id), '{}'::jsonb),
    'taxa_brl_por_usd', v_taxa,
    'meses', coalesce((select jsonb_agg(to_jsonb(x) order by x.mes_ref desc) from (
        select mes_ref, interacoes, chamadas_groq, tokens_entrada, tokens_saida, tokens_cached, tokens_total, custo_usd,
               case when v_taxa is not null then round(custo_usd * v_taxa, 6) end as custo_brl, bloqueios, ultimo_uso
          from public.maria_uso_mensal where empresa_id = p_empresa_id order by mes_ref desc limit v_m) x), '[]'::jsonb),
    'ultimas_interacoes', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select criado_em, user_id, status, operacao, chamadas_groq, tokens_entrada, tokens_saida, tokens_cached, tokens_total,
               custo_usd, modelo, ferramentas, erro_codigo
          from public.maria_interacoes where empresa_id = p_empresa_id order by criado_em desc limit 30) x), '[]'::jsonb),
    'auditoria', coalesce((select jsonb_agg(to_jsonb(x)) from (
        select quando, user_id, evento, tipo, parametros, resultado, confirmada, erro
          from public.maria_auditoria where empresa_id = p_empresa_id order by quando desc, id desc limit 50) x), '[]'::jsonb));
end $function$

-- public.admin_maria_listar()
CREATE OR REPLACE FUNCTION public.admin_maria_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_mes date := private.maria_mes_ref(); v_taxa numeric;
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  select taxa_brl_por_usd into v_taxa from public.maria_config_global where id;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.nome) from (
    select e.id as empresa_id, e.nome, e.status_conta,
           (cfg->>'ativa')::boolean as ativa, cfg->>'plano' as plano, cfg->>'plano_nome' as plano_nome,
           (cfg->>'permite_acoes')::boolean as permite_acoes, (cfg->>'permite_consultoria')::boolean as permite_consultoria,
           coalesce(u.interacoes,0) as interacoes_mes, coalesce(u.chamadas_groq,0) as chamadas_groq_mes,
           coalesce(u.tokens_entrada,0) as tokens_entrada, coalesce(u.tokens_saida,0) as tokens_saida,
           coalesce(u.tokens_cached,0) as tokens_cached, coalesce(u.tokens_total,0) as tokens_total,
           coalesce(u.custo_usd,0) as custo_usd,
           case when v_taxa is not null then round(coalesce(u.custo_usd,0) * v_taxa, 6) end as custo_brl,
           coalesce(u.bloqueios,0) as bloqueios_mes,
           nullif(cfg->>'limite_interacoes_mes','')::integer as limite_interacoes,
           nullif(cfg->>'limite_tokens_mes','')::bigint as limite_tokens,
           nullif(cfg->>'limite_custo_usd_mes','')::numeric as limite_custo_usd,
           case when nullif(cfg->>'limite_interacoes_mes','') is null and nullif(cfg->>'limite_tokens_mes','') is null
                     and nullif(cfg->>'limite_custo_usd_mes','') is null then null
                else round(greatest(
                  case when nullif(cfg->>'limite_interacoes_mes','')::numeric > 0 then coalesce(u.interacoes,0) / (cfg->>'limite_interacoes_mes')::numeric else 0 end,
                  case when nullif(cfg->>'limite_tokens_mes','')::numeric > 0 then coalesce(u.tokens_total,0) / (cfg->>'limite_tokens_mes')::numeric else 0 end,
                  case when nullif(cfg->>'limite_custo_usd_mes','')::numeric > 0 then coalesce(u.custo_usd,0) / (cfg->>'limite_custo_usd_mes')::numeric else 0 end) * 100, 1) end as percentual_usado,
           u.ultimo_uso,
           (select max(i.criado_em) from public.maria_interacoes i where i.empresa_id = e.id and i.status in ('concluida','erro')) as ultimo_uso_geral
      from public.empresas e
      cross join lateral (select private.maria_config_efetiva(e.id) as cfg) c
      left join public.maria_uso_mensal u on u.empresa_id = e.id and u.mes_ref = v_mes) x), '[]'::jsonb);
end $function$

-- public.admin_maria_plano_salvar(p_codigo text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.admin_maria_plano_salvar(p_codigo text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.maria_planos%rowtype; k text; v jsonb;
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  if p_codigo is null or p_codigo !~ '^[a-z0-9_]{2,40}$' then raise exception 'Código do plano inválido (a-z, 0-9, _).'; end if;
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'Dados inválidos.'; end if;
  insert into public.maria_planos (codigo, nome) values (p_codigo, coalesce(nullif(btrim(p_dados->>'nome'), ''), p_codigo)) on conflict do nothing;
  select * into r from public.maria_planos where codigo = p_codigo for update;
  if p_dados ? 'nome' then r.nome := left(coalesce(nullif(btrim(p_dados->>'nome'), ''), r.nome), 80); end if;
  foreach k in array array['limite_interacoes_mes','limite_tokens_mes','limite_custo_usd_mes'] loop
    if p_dados ? k then
      v := p_dados->k;
      if jsonb_typeof(v) not in ('null','number') or (jsonb_typeof(v) = 'number' and (
            (v#>>'{}')::numeric < 0
            or (k = 'limite_custo_usd_mes' and (v#>>'{}')::numeric > 99999999)
            or (k = 'limite_interacoes_mes' and ((v#>>'{}')::numeric <> trunc((v#>>'{}')::numeric) or (v#>>'{}')::numeric > 2000000000))
            or (k = 'limite_tokens_mes' and ((v#>>'{}')::numeric <> trunc((v#>>'{}')::numeric) or (v#>>'{}')::numeric > 900000000000000))))
      then raise exception 'Valor inválido para % (inteiro não negativo dentro do limite; custo até 99.999.999).', k; end if;
      if k = 'limite_interacoes_mes' then r.limite_interacoes_mes := (v#>>'{}')::integer;
      elsif k = 'limite_tokens_mes' then r.limite_tokens_mes := (v#>>'{}')::bigint;
      else r.limite_custo_usd_mes := (v#>>'{}')::numeric; end if;
    end if;
  end loop;
  if p_dados ? 'permite_acoes' then r.permite_acoes := (p_dados->>'permite_acoes')::boolean; end if;
  if p_dados ? 'permite_consultoria' then r.permite_consultoria := (p_dados->>'permite_consultoria')::boolean; end if;
  if p_dados ? 'ativo' then
    if p_codigo = 'sem_limite' and not (p_dados->>'ativo')::boolean then raise exception 'O plano sem_limite não pode ser desativado.'; end if;
    r.ativo := (p_dados->>'ativo')::boolean; end if;
  update public.maria_planos set nome = r.nome, limite_interacoes_mes = r.limite_interacoes_mes, limite_tokens_mes = r.limite_tokens_mes,
         limite_custo_usd_mes = r.limite_custo_usd_mes, permite_acoes = r.permite_acoes, permite_consultoria = r.permite_consultoria,
         ativo = r.ativo, atualizado_em = now() where codigo = p_codigo;
  return (select to_jsonb(p) from public.maria_planos p where p.codigo = p_codigo);
end $function$

-- public.admin_maria_planos_listar()
CREATE OR REPLACE FUNCTION public.admin_maria_planos_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  return coalesce((select jsonb_agg(to_jsonb(p) order by p.codigo) from public.maria_planos p), '[]'::jsonb);
end $function$

-- public.admin_maria_preco_salvar(p_modelo text, p_entrada numeric, p_cached numeric, p_saida numeric, p_vigente_desde timestamp with time zone)
CREATE OR REPLACE FUNCTION public.admin_maria_preco_salvar(p_modelo text, p_entrada numeric, p_cached numeric, p_saida numeric, p_vigente_desde timestamp with time zone DEFAULT now())
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_id bigint;
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  if p_modelo is null or length(btrim(p_modelo)) = 0 or length(p_modelo) > 120 then raise exception 'Modelo inválido.'; end if;
  if p_entrada is null or p_cached is null or p_saida is null or p_entrada < 0 or p_cached < 0 or p_saida < 0 then raise exception 'Preços inválidos.'; end if;
  insert into public.maria_precos_modelo (modelo, vigente_desde, usd_milhao_entrada, usd_milhao_cached, usd_milhao_saida, fonte, criado_por)
  values (btrim(p_modelo), coalesce(p_vigente_desde, now()), p_entrada, p_cached, p_saida, 'Admin', auth.uid())
  on conflict (modelo, vigente_desde) do update set usd_milhao_entrada = excluded.usd_milhao_entrada,
     usd_milhao_cached = excluded.usd_milhao_cached, usd_milhao_saida = excluded.usd_milhao_saida, criado_por = auth.uid()
  returning id into v_id;
  return jsonb_build_object('ok', true, 'id', v_id);
end $function$

-- public.admin_maria_precos_listar()
CREATE OR REPLACE FUNCTION public.admin_maria_precos_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not public.florest_eh_admin() then raise exception 'Acesso negado.'; end if;
  return jsonb_build_object(
    'taxa_brl_por_usd', (select taxa_brl_por_usd from public.maria_config_global where id),
    'taxa_atualizada_em', (select taxa_atualizada_em from public.maria_config_global where id),
    'precos', coalesce((select jsonb_agg(to_jsonb(p) order by p.modelo, p.vigente_desde desc) from public.maria_precos_modelo p), '[]'::jsonb));
end $function$

-- public.admin_reativar_empresa(p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.admin_reativar_empresa(p_empresa_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin

    if not public.florest_eh_admin() then
        raise exception 'Acesso negado.';
    end if;

    update public.empresas
    set
        bloqueado = false,
        status_conta = 'aprovado',
        bloqueado_em = null,
        bloqueado_motivo = null
    where id = p_empresa_id;

    if not found then
        raise exception 'Empresa não encontrada.';
    end if;

end;
$function$

-- public.admin_salvar_cadastro_documental(p_empresa uuid, p_dados jsonb, p_comercial jsonb)
CREATE OR REPLACE FUNCTION public.admin_salvar_cadastro_documental(p_empresa uuid, p_dados jsonb, p_comercial jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NULL OR NOT coalesce(public.florest_eh_admin(),false) THEN RAISE EXCEPTION 'Acesso negado.' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.empresas WHERE id=p_empresa) THEN RAISE EXCEPTION 'Empresa não encontrada.';END IF;
 IF p_comercial IS NULL OR jsonb_typeof(p_comercial)<>'object' THEN RAISE EXCEPTION 'Dados comerciais inválidos.';END IF;
 PERFORM private.admin_validar_cadastro_documental(p_dados);
 PERFORM public.admin_atualizar_empresa(p_empresa,p_comercial->>'responsavel',p_comercial->>'email',nullif(p_comercial->>'vencimento','')::date,nullif(p_comercial->>'valor_mensal','')::numeric,p_comercial->>'status_pagamento',p_comercial->>'observacoes');
 INSERT INTO private.admin_cadastros_documentais(empresa_id,dados,atualizado_por) VALUES(p_empresa,p_dados,auth.uid())
 ON CONFLICT(empresa_id) DO UPDATE SET dados=EXCLUDED.dados,atualizado_em=now(),atualizado_por=auth.uid();
END $function$

-- public.bar_cardapio_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.bar_cardapio_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$SELECT private.bar_cardapio_admin(p_acao,p_dados)$function$

-- public.bar_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid, p_ip text)
CREATE OR REPLACE FUNCTION public.bar_cardapio_publico(p_acao text, p_token text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid, p_ip text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.bar_cardapio_publico(p_acao,p_token,p_dados,p_chave,p_ip) $function$

-- public.bar_clientes_nota_prazo(p_busca text, p_offset integer)
CREATE OR REPLACE FUNCTION public.bar_clientes_nota_prazo(p_busca text DEFAULT ''::text, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa();r jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT (private.perm('bar_caixa') OR private.perm('bar_venda_editar'))
 OR NOT EXISTS(SELECT 1 FROM public.perfis WHERE id=auth.uid() AND empresa_id=e AND tipo_acesso='erp')
 THEN RAISE EXCEPTION 'Sem permissão para selecionar clientes no Bar.' USING errcode='42501'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO r FROM
 (SELECT id,nome FROM public.clientes WHERE empresa_id=e AND
 (coalesce(p_busca,'')='' OR position(lower(left(p_busca,100)) in lower(nome))>0)
 ORDER BY nome,id LIMIT 200 OFFSET greatest(coalesce(p_offset,0),0)) x;
 RETURN r;
END $function$

-- public.bar_comanda_finalizar_nota_prazo(p_comanda_id uuid, p_cliente_id uuid, p_vencimento date)
CREATE OR REPLACE FUNCTION public.bar_comanda_finalizar_nota_prazo(p_comanda_id uuid, p_cliente_id uuid, p_vencimento date)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa();
  v_comanda public.bar_comandas%rowtype;
  v_mesa public.bar_mesas%rowtype;
  v_saldo record;
  v_caixa uuid;
  v_venda uuid;
  v_titulo uuid;
  v_numero integer;
  v_valor numeric(14,2);
BEGIN
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: utilize recebimentos monetários no caixa original, sem conversão em nota a prazo ou pagamento por itens.'; END IF;
  IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm('bar_caixa') THEN
    RAISE EXCEPTION 'Sem permissão para Nota a Prazo no Módulo Bar.' USING errcode='42501';
  END IF;
  -- Sempre mesa -> comanda, inclusive ao recuperar uma resposta perdida.
  PERFORM 1 FROM public.bar_mesas m JOIN public.bar_comandas c ON c.mesa_id=m.id AND c.empresa_id=m.empresa_id
   WHERE c.id=p_comanda_id AND c.empresa_id=v_empresa FOR UPDATE OF m;
  SELECT * INTO v_comanda FROM public.bar_comandas WHERE id=p_comanda_id AND empresa_id=v_empresa FOR UPDATE;
  IF FOUND AND v_comanda.status='fechada' THEN
    SELECT cr.id,cr.venda_id,v.numero_venda,cr.valor_original INTO v_titulo,v_venda,v_numero,v_valor
      FROM public.contas_receber cr JOIN public.vendas v ON v.id=cr.venda_id AND v.empresa_id=cr.empresa_id
      WHERE cr.empresa_id=v_empresa AND cr.venda_id=v_comanda.venda_id AND cr.cliente_id=p_cliente_id
       AND cr.vencimento=p_vencimento AND cr.origem='nota_prazo' AND cr.status<>'cancelado' AND v.cancelada_em IS NULL;
    IF FOUND THEN RETURN jsonb_build_object('comanda_id',v_comanda.id,'mesa_id',v_comanda.mesa_id,'venda_id',v_venda,
     'numero_venda',v_numero,'titulo_id',v_titulo,'valor_a_receber',v_valor,'vencimento',p_vencimento,'repetida',true); END IF;
    RAISE EXCEPTION 'Comanda já finalizada. Confira o histórico antes de repetir com outros dados.';
  END IF;
  IF p_cliente_id IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.clientes WHERE id=p_cliente_id AND empresa_id=v_empresa
  ) THEN
    RAISE EXCEPTION 'Selecione um cliente cadastrado nesta empresa.';
  END IF;
  IF p_vencimento IS NULL OR p_vencimento < (now() AT TIME ZONE 'America/Sao_Paulo')::date THEN
    RAISE EXCEPTION 'Informe um vencimento válido (hoje ou uma data futura).';
  END IF;
  SELECT * INTO v_comanda FROM public.bar_comandas
   WHERE id=p_comanda_id AND empresa_id=v_empresa FOR UPDATE;
  IF NOT FOUND OR v_comanda.status <> 'aberta' THEN
    RAISE EXCEPTION 'Comanda inexistente ou já finalizada. Atualize a mesa.';
  END IF;
  SELECT * INTO v_mesa FROM public.bar_mesas
   WHERE id=v_comanda.mesa_id AND empresa_id=v_empresa FOR UPDATE;
  IF NOT FOUND OR v_mesa.status <> 'ocupada' OR v_mesa.comanda_atual_id IS DISTINCT FROM v_comanda.id THEN
    RAISE EXCEPTION 'Mesa não está ocupada por esta comanda.';
  END IF;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: conversão em título não permitida.'; END IF;
  IF EXISTS(SELECT 1 FROM public.contas_receber WHERE empresa_id=v_empresa AND venda_id=v_comanda.venda_id) THEN
    RAISE EXCEPTION 'A venda já possui título financeiro. Confira o histórico antes de fechar novamente.';
  END IF;
  v_caixa := private.caixa_exigir_aberto('BAR');
  SELECT * INTO v_saldo FROM private.bar_comanda_saldo_calcular(v_comanda.id,v_empresa);
  v_valor := round(v_saldo.saldo,2);
  IF v_valor <= 0.01 THEN
    RAISE EXCEPTION 'Não existe saldo em aberto para Nota a Prazo.';
  END IF;
  IF v_saldo.total_itens_consumido <= 0 THEN
    RAISE EXCEPTION 'Comanda sem consumo válido.';
  END IF;
  -- Finaliza a venda com os itens reais e os pagamentos já recebidos. Nenhum crédito fictício
  -- é registrado em bar_pagamentos; assim o caixa não soma Nota a Prazo como dinheiro.
  v_venda := private.bar_comanda_finalizar_venda(v_comanda.id,v_empresa);
  UPDATE public.vendas SET cliente_id=p_cliente_id,
      forma_pagamento=CASE WHEN v_saldo.total_pago > 0 THEN 'dividido' ELSE 'Nota a Prazo' END,
      caixa_id=v_caixa
   WHERE id=v_venda AND empresa_id=v_empresa;
  SELECT numero_venda INTO v_numero FROM public.vendas WHERE id=v_venda AND empresa_id=v_empresa;
  INSERT INTO public.contas_receber
    (empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por)
  VALUES (v_empresa,p_cliente_id,v_venda,'nota_prazo',v_valor,v_valor,p_vencimento,auth.uid())
  RETURNING id INTO v_titulo;
  IF v_mesa.pessoas_atual <> 0 THEN
    INSERT INTO public.bar_movimentos_pessoas
      (empresa_id,mesa_id,comanda_id,tipo,quantidade,motivo,criado_por)
    VALUES (v_empresa,v_mesa.id,v_comanda.id,'saida_liberacao',-v_mesa.pessoas_atual,
      'Liberação por Nota a Prazo.',auth.uid());
  END IF;
  UPDATE public.bar_comandas SET status='fechada',fechada_em=now(),atualizado_em=now()
    WHERE id=v_comanda.id AND empresa_id=v_empresa;
  UPDATE public.bar_mesas SET status='livre',comanda_atual_id=NULL,aberta_em=NULL,pessoas_atual=0
    WHERE id=v_mesa.id AND empresa_id=v_empresa;
  INSERT INTO public.bar_eventos (empresa_id,tipo,mesa_id,comanda_id,referencia_id,detalhes,criado_por)
    VALUES (v_empresa,'mesa_fechada',v_mesa.id,v_comanda.id,v_titulo,
      jsonb_build_object('modelo','nota_prazo','cliente_id',p_cliente_id,'caixa_id',v_caixa,
                         'valor_a_receber',v_valor,'vencimento',p_vencimento),auth.uid());
  RETURN jsonb_build_object('comanda_id',v_comanda.id,'mesa_id',v_mesa.id,'venda_id',v_venda,
    'numero_venda',v_numero,'titulo_id',v_titulo,'valor_a_receber',v_valor,'vencimento',p_vencimento);
END;
$function$

-- public.bar_comanda_pagamentos_listar(p_comanda_id uuid)
CREATE OR REPLACE FUNCTION public.bar_comanda_pagamentos_listar(p_comanda_id uuid)
 RETURNS TABLE(id uuid, total numeric, criado_em timestamp with time zone, estornado boolean, estornado_em timestamp with time zone, bar_pagamentos_formas jsonb)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa();
BEGIN
  IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(
    ARRAY['bar_caixa','bar_estornar_pagamento']::text[]
  ) THEN
    RAISE EXCEPTION 'Você não tem permissão para consultar pagamentos do bar.' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.bar_comandas c
    WHERE c.id = p_comanda_id AND c.empresa_id = v_empresa) THEN
    RAISE EXCEPTION 'Comanda não encontrada.';
  END IF;
  RETURN QUERY
    SELECT p.id, p.total, p.criado_em, p.estornado, p.estornado_em,
      COALESCE((SELECT jsonb_agg(jsonb_build_object('forma_pagamento', f.forma_pagamento, 'valor', f.valor, 'pagamento_id', p.id, 'criado_por', p.criado_por, 'operador_nome', (SELECT pf.nome FROM public.perfis pf WHERE pf.id=p.criado_por AND pf.empresa_id=v_empresa))
        ORDER BY f.criado_em, f.id)
        FROM public.bar_pagamentos_formas f
        WHERE f.pagamento_id = p.id AND f.empresa_id = v_empresa), '[]'::jsonb)
    FROM public.bar_pagamentos p
    WHERE p.comanda_id = p_comanda_id AND p.empresa_id = v_empresa
    ORDER BY p.criado_em DESC, p.id;
END;
$function$

-- public.bar_comanda_pagar(p_comanda_id uuid, p_item_ids uuid[], p_formas jsonb, p_desconto numeric, p_acrescimo numeric, p_taxa_servico numeric, p_pessoas_liberadas integer)
CREATE OR REPLACE FUNCTION public.bar_comanda_pagar(p_comanda_id uuid, p_item_ids uuid[], p_formas jsonb, p_desconto numeric DEFAULT 0, p_acrescimo numeric DEFAULT 0, p_taxa_servico numeric DEFAULT 0, p_pessoas_liberadas integer DEFAULT 0)
 RETURNS TABLE(venda_id uuid, numero_venda integer, pagamento_id uuid, total numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_taxa_forma jsonb; v_taxa_id uuid;
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_comanda     public.bar_comandas%rowtype;
  v_mesa        public.bar_mesas%rowtype;
  v_subtotal    numeric;
  v_total       numeric;
  v_soma_formas numeric;
  v_invalido    boolean;
  v_venda       uuid;
  v_numero      integer;
  v_pagamento   uuid;
  v_item        record;
  v_item_venda  bigint;
  v_saldo       record;
  v_caixa       uuid;
begin
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: utilize recebimentos monetários no caixa original, sem conversão em nota a prazo ou pagamento por itens.'; END IF;
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_caixa') then
    raise exception 'Você não tem permissão para registrar pagamentos no bar.' using errcode = '42501';
  end if;

  -- Migration 032: RECEBER pagamento exige Caixa BAR aberto.
  v_caixa := private.caixa_exigir_aberto('BAR');

  if p_desconto is null or p_desconto < 0 or p_acrescimo is null or p_acrescimo < 0
     or p_taxa_servico is null or p_taxa_servico < 0 then
    raise exception 'Desconto, acréscimo e taxa de serviço não podem ser negativos.';
  end if;
  if p_pessoas_liberadas is null or p_pessoas_liberadas < 0 then
    raise exception 'Quantidade de pessoas liberadas inválida.';
  end if;
  if p_formas is null or jsonb_typeof(p_formas) <> 'array' or jsonb_array_length(p_formas) = 0 then
    raise exception 'Informe ao menos uma forma de pagamento.';
  end if;
  if jsonb_array_length(p_formas) > 10 then
    raise exception 'Formas de pagamento demais em um único fechamento (máximo 10).';
  end if;

  begin
    select exists (
      select 1 from jsonb_to_recordset(p_formas) as x(forma_pagamento text, valor numeric)
       where x.forma_pagamento is null or btrim(x.forma_pagamento) = '' or x.valor is null or x.valor <= 0
    ) into v_invalido;
  exception when others then
    v_invalido := true;
  end;
  if v_invalido then
    raise exception 'Forma de pagamento inválida (nome e valor maior que zero são obrigatórios).';
  end if;

  PERFORM private.bar_travar_mesa_da_comanda(p_comanda_id,v_empresa);
  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  if v_comanda.status <> 'aberta' then
    raise exception 'Esta comanda não está aberta.';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = v_comanda.mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if p_pessoas_liberadas > v_mesa.pessoas_atual then
    raise exception 'Não é possível liberar % pessoa(s): a mesa tem apenas % no momento.', p_pessoas_liberadas, v_mesa.pessoas_atual;
  end if;

 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: pagamento por itens não permitido.'; END IF;
  -- Itens em aberto (não estornados, ainda não pagos) desta comanda — FOR UPDATE trava contra o
  -- mesmo item entrar em dois fechamentos simultâneos (divisão de conta concorrente).
  create temporary table _bar_itens_pagar on commit drop as
  select bpi.id, bpi.quantidade, bpi.preco_unitario, bpi.produto_id
    from public.bar_pedidos_itens bpi
   where bpi.comanda_id = p_comanda_id
     and bpi.empresa_id = v_empresa
     and bpi.estornado = false
     and bpi.pagamento_id is null
     and (p_item_ids is null or bpi.id = any (p_item_ids))
   order by bpi.id
     for update of bpi;

  if not exists (select 1 from _bar_itens_pagar) then
    raise exception 'Não há itens em aberto para pagamento nesta comanda.';
  end if;
  if p_item_ids is not null and (select count(*) from _bar_itens_pagar) <> array_length(p_item_ids, 1) then
    raise exception 'Um ou mais itens informados não estão disponíveis para pagamento (já pagos, cancelados ou de outra comanda).';
  end if;

  select coalesce(sum(quantidade * preco_unitario), 0) into v_subtotal from _bar_itens_pagar;
  v_total := round(v_subtotal - p_desconto + p_acrescimo + p_taxa_servico, 2);
  if v_total < 0 then
    raise exception 'O total do pagamento não pode ficar negativo (confira desconto/acréscimo).';
  end if;

  select coalesce(sum(x.valor), 0) into v_soma_formas
    from jsonb_to_recordset(p_formas) as x(forma_pagamento text, valor numeric);
  if abs(v_soma_formas - v_total) > 0.01 then
    raise exception 'A soma das formas de pagamento (%) não confere com o total a pagar (%).', v_soma_formas, v_total;
  end if;

  -- REVISÃO 3 — pega-ou-cria a venda central da comanda (1 comanda = 1 venda = N pagamentos).
  if v_comanda.venda_id is null then
    insert into public.contadores_venda as c (empresa_id, ultimo_numero)
    values (v_empresa, 1)
    on conflict (empresa_id) do update set ultimo_numero = c.ultimo_numero + 1
    returning c.ultimo_numero into v_numero;

    insert into public.vendas (empresa_id, numero_venda, cliente_id, forma_pagamento, total, tipo, criado_por)
    values (v_empresa, v_numero, null, 'dividido', 0, 'bar', auth.uid())
    returning id into v_venda;

    update public.bar_comandas set venda_id = v_venda
     where id = v_comanda.id and empresa_id = v_empresa;
    v_comanda.venda_id := v_venda;
  else
    v_venda := v_comanda.venda_id;
    select vd.numero_venda into v_numero from public.vendas vd where vd.id = v_venda and vd.empresa_id = v_empresa;
  end if;

  insert into public.bar_pagamentos
    (empresa_id, comanda_id, venda_id, subtotal, desconto, acrescimo, taxa_servico, total, pessoas_liberadas, criado_por, caixa_id)
  values
    (v_empresa, p_comanda_id, v_venda, v_subtotal, p_desconto, p_acrescimo, p_taxa_servico, v_total, p_pessoas_liberadas, auth.uid(), v_caixa)
  returning id into v_pagamento;

  for v_taxa_forma in select value from jsonb_array_elements(p_formas) loop
    insert into public.bar_pagamentos_formas(empresa_id,pagamento_id,forma_pagamento,valor) values(v_empresa,v_pagamento,btrim(v_taxa_forma->>'forma_pagamento'),round((v_taxa_forma->>'valor')::numeric,2)) returning id into v_taxa_id;
    perform private.taxas_registrar('bar',v_taxa_id,v_taxa_forma);
  end loop;

  for v_item in select id, produto_id, quantidade, preco_unitario from _bar_itens_pagar order by id loop
    insert into public.itens_venda (empresa_id, venda_id, produto_id, quantidade, preco_unitario)
    values (v_empresa, v_venda, v_item.produto_id, v_item.quantidade, v_item.preco_unitario)
    returning id into v_item_venda;

    update public.bar_pedidos_itens
       set pagamento_id = v_pagamento, item_venda_id = v_item_venda
     where id = v_item.id and empresa_id = v_empresa;
  end loop;

  update public.vendas vd set total = vd.total + v_total
   where vd.id = v_venda and vd.empresa_id = v_empresa;

  perform private.bar_venda_recalcular_forma_pagamento(v_venda, v_empresa);

  if p_pessoas_liberadas > 0 then
    update public.bar_mesas set pessoas_atual = pessoas_atual - p_pessoas_liberadas
     where id = v_mesa.id and empresa_id = v_empresa;
    insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, pagamento_id, tipo, quantidade, criado_por)
    values (v_empresa, v_mesa.id, p_comanda_id, v_pagamento, 'saida_liberacao', -p_pessoas_liberadas, auth.uid());
  end if;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, referencia_id, detalhes, criado_por)
  values (v_empresa, 'pagamento_registrado', v_mesa.id, p_comanda_id, v_pagamento,
          jsonb_build_object('total', v_total, 'pessoas_liberadas', p_pessoas_liberadas), auth.uid());

  -- ---------------------------------------------------------------------------
  -- Migration 018 (Revisão 2) — LIBERAÇÃO AUTOMÁTICA DA MESA: usa a MESMA fonte única de verdade
  -- do novo modelo (private.bar_comanda_saldo_calcular) — nunca mais checa item por item. Um
  -- pagamento PARCIAL nunca satisfaz saldo <= 0, então nunca fecha a mesa por engano.
  -- ---------------------------------------------------------------------------
  select * into v_saldo from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);
  if v_saldo.saldo <= 0.01 then
    perform public.bar_mesa_fechar(v_mesa.id);
  end if;

  venda_id := v_venda;
  numero_venda := v_numero;
  pagamento_id := v_pagamento;
  total := v_total;
  return next;
end;
$function$

-- public.bar_comanda_pagar_valor(p_comanda_id uuid, p_valor numeric, p_formas jsonb, p_idempotencia uuid, p_desconto numeric, p_acrescimo numeric, p_taxa_servico numeric)
CREATE OR REPLACE FUNCTION public.bar_comanda_pagar_valor(p_comanda_id uuid, p_valor numeric, p_formas jsonb, p_idempotencia uuid, p_desconto numeric DEFAULT NULL::numeric, p_acrescimo numeric DEFAULT NULL::numeric, p_taxa_servico numeric DEFAULT NULL::numeric)
 RETURNS TABLE(comanda_id uuid, pagamento_id uuid, valor_recebido numeric, saldo_restante numeric, mesa_liberada boolean, venda_id uuid, numero_venda integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_taxa_forma jsonb; v_taxa_id uuid;
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_comanda     public.bar_comandas%rowtype;
  v_mesa        public.bar_mesas%rowtype;
  v_existente   public.bar_pagamentos%rowtype;
  v_soma_formas numeric;
  v_invalido    boolean;
  v_pagamento   uuid;
  v_saldo_antes  record;
  v_saldo_depois record;
  v_venda       uuid;
  v_numero      integer;
  v_fechou      boolean := false;
  v_caixa       uuid;
begin
 PERFORM private.bar_reabertura_guardar(p_comanda_id,v_empresa);
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_caixa') then
    raise exception 'Você não tem permissão para registrar pagamentos no bar.' using errcode = '42501';
  end if;

  if p_idempotencia is null then
    raise exception 'p_idempotencia é obrigatório.';
  end if;
  if p_valor is null or p_valor <= 0 then
    raise exception 'Informe um valor a receber maior que zero.';
  end if;
  if p_formas is null or jsonb_typeof(p_formas) <> 'array' or jsonb_array_length(p_formas) = 0 then
    raise exception 'Informe ao menos uma forma de pagamento.';
  end if;
  if jsonb_array_length(p_formas) > 10 then
    raise exception 'Formas de pagamento demais em um único recebimento (máximo 10).';
  end if;
  if p_desconto is not null and p_desconto < 0 then
    raise exception 'Desconto não pode ser negativo.';
  end if;
  if p_acrescimo is not null and p_acrescimo < 0 then
    raise exception 'Acréscimo não pode ser negativo.';
  end if;
  if p_taxa_servico is not null and p_taxa_servico < 0 then
    raise exception 'Taxa de serviço não pode ser negativa.';
  end if;

  begin
    select exists (
      select 1 from jsonb_to_recordset(p_formas) as x(forma_pagamento text, valor numeric)
       where x.forma_pagamento is null or btrim(x.forma_pagamento) = '' or x.valor is null or x.valor <= 0
    ) into v_invalido;
  exception when others then
    v_invalido := true;
  end;
  if v_invalido then
    raise exception 'Forma de pagamento inválida (nome e valor maior que zero são obrigatórios).';
  end if;

  select coalesce(sum(x.valor), 0) into v_soma_formas
    from jsonb_to_recordset(p_formas) as x(forma_pagamento text, valor numeric);
  if abs(v_soma_formas - p_valor) > 0.01 then
    raise exception 'A soma das formas de pagamento (%) não confere com o valor a receber (%).', v_soma_formas, p_valor;
  end if;

  PERFORM private.bar_travar_mesa_da_comanda(p_comanda_id,v_empresa);
  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = v_comanda.mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;

  -- Idempotência: duplo clique / reenvio de rede com a MESMA chave nunca registra de novo — só
  -- devolve o resultado já efetivado da primeira chamada.
  select * into v_existente from public.bar_pagamentos
   where empresa_id = v_empresa and idempotencia_key = p_idempotencia;
  if found then
    IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) AND (v_existente.comanda_id IS DISTINCT FROM p_comanda_id OR v_existente.total IS DISTINCT FROM p_valor OR (SELECT jsonb_agg(jsonb_build_object('forma_pagamento',f.forma_pagamento,'valor',f.valor) ORDER BY f.forma_pagamento,f.valor) FROM public.bar_pagamentos_formas f WHERE f.pagamento_id=v_existente.id AND f.empresa_id=v_empresa) IS DISTINCT FROM (SELECT jsonb_agg(jsonb_build_object('forma_pagamento',x.forma_pagamento,'valor',x.valor) ORDER BY x.forma_pagamento,x.valor) FROM jsonb_to_recordset(p_formas) AS x(forma_pagamento text,valor numeric))) THEN RAISE EXCEPTION 'Chave de pagamento reutilizada com outro conteúdo.'; END IF;
    select * into v_saldo_depois from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);
    comanda_id := p_comanda_id;
    pagamento_id := v_existente.id;
    valor_recebido := v_existente.total;
    saldo_restante := greatest(v_saldo_depois.saldo, 0);
    mesa_liberada := (v_comanda.status = 'fechada') or (v_mesa.status = 'livre');
    venda_id := v_existente.venda_id;
    if v_existente.venda_id is not null then
      select vd.numero_venda into numero_venda from public.vendas vd
       where vd.id = v_existente.venda_id and vd.empresa_id = v_empresa;
    end if;
    return next;
    return;
  end if;

  -- Migration 032: RECEBER pagamento exige Caixa BAR aberto (lançar/enviar pedido NÃO exige). Fica depois do
  -- replay idempotente acima: repetir um pagamento já registrado nunca falha por caixa fechado depois.
  v_caixa := private.caixa_exigir_aberto('BAR');

  if v_comanda.status <> 'aberta' then
    raise exception 'Esta comanda não está aberta.';
  end if;

 PERFORM private.bar_reabertura_guardar(p_comanda_id,v_empresa);
  -- Ajustes de nível de comanda: SUBSTITUEM (nunca somam) o que já estava persistido. Quando o
  -- parâmetro vem nulo, o valor já salvo é mantido sem alteração — um pagamento parcial seguinte
  -- nunca reaplica o desconto/taxa de novo.
  if p_desconto is not null or p_acrescimo is not null or p_taxa_servico is not null then
    update public.bar_comandas
       set desconto = coalesce(p_desconto, desconto),
           acrescimo = coalesce(p_acrescimo, acrescimo),
           taxa_servico = coalesce(p_taxa_servico, taxa_servico),
           atualizado_em = now()
     where id = v_comanda.id and empresa_id = v_empresa;

    select * into v_comanda from public.bar_comandas
     where id = p_comanda_id and empresa_id = v_empresa;
  end if;

  select * into v_saldo_antes from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);

  if v_saldo_antes.saldo <= 0 then
    raise exception 'Esta comanda não tem saldo em aberto para pagamento.';
  end if;
  if p_valor > v_saldo_antes.saldo + 0.01 then
    raise exception 'O valor informado (R$ %) excede o saldo em aberto desta comanda (R$ %).', round(p_valor, 2), v_saldo_antes.saldo;
  end if;

  insert into public.bar_pagamentos
    (empresa_id, comanda_id, venda_id, subtotal, desconto, acrescimo, taxa_servico, total, pessoas_liberadas, idempotencia_key, criado_por, caixa_id)
  values
    (v_empresa, p_comanda_id, null, p_valor, 0, 0, 0, p_valor, 0, p_idempotencia, auth.uid(), v_caixa)
  returning id into v_pagamento;

  for v_taxa_forma in select value from jsonb_array_elements(p_formas) loop
    insert into public.bar_pagamentos_formas(empresa_id,pagamento_id,forma_pagamento,valor) values(v_empresa,v_pagamento,btrim(v_taxa_forma->>'forma_pagamento'),round((v_taxa_forma->>'valor')::numeric,2)) returning id into v_taxa_id;
    perform private.taxas_registrar('bar',v_taxa_id,v_taxa_forma);
  end loop;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, referencia_id, detalhes, criado_por)
  values (v_empresa, 'pagamento_registrado', v_mesa.id, p_comanda_id, v_pagamento,
          jsonb_build_object('total', p_valor, 'modelo', 'valor_monetario'), auth.uid());

  IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN PERFORM private.bar_reabertura_sincronizar(p_comanda_id,v_empresa); END IF;
  select * into v_saldo_depois from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);

  if v_saldo_depois.saldo <= 0.01 then
    v_venda := private.bar_comanda_finalizar_venda(p_comanda_id, v_empresa);
    perform public.bar_mesa_fechar(v_mesa.id);
    v_fechou := true;
    select vd.numero_venda into v_numero from public.vendas vd where vd.id = v_venda and vd.empresa_id = v_empresa;
  else
    v_venda := v_comanda.venda_id;
    if v_venda is not null then
      select vd.numero_venda into v_numero from public.vendas vd where vd.id = v_venda and vd.empresa_id = v_empresa;
    end if;
  end if;

  comanda_id := p_comanda_id;
  pagamento_id := v_pagamento;
  valor_recebido := p_valor;
  saldo_restante := greatest(v_saldo_depois.saldo, 0);
  mesa_liberada := v_fechou;
  venda_id := v_venda;
  numero_venda := v_numero;
  return next;
end;
$function$

-- public.bar_comanda_resumo_financeiro(p_comanda_id uuid)
CREATE OR REPLACE FUNCTION public.bar_comanda_resumo_financeiro(p_comanda_id uuid)
 RETURNS TABLE(subtotal_aberto numeric, total_pago numeric, total_consumido numeric, itens_em_aberto integer, desconto numeric, acrescimo numeric, taxa_servico numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_existe  boolean;
  v_saldo   record;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm_alguma(array['bar_visualizar', 'bar_mesas', 'bar_pedidos', 'bar_caixa', 'bar_configurar']::text[]) then
    raise exception 'Você não tem permissão para consultar o saldo de comandas do bar.' using errcode = '42501';
  end if;

  select exists (
    select 1 from public.bar_comandas where id = p_comanda_id and empresa_id = v_empresa
  ) into v_existe;
  if not v_existe then
    raise exception 'Comanda não encontrada.';
  end if;

  select * into v_saldo from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);

  subtotal_aberto := greatest(v_saldo.saldo, 0);
  total_pago := v_saldo.total_pago;
  total_consumido := v_saldo.total_final;
  itens_em_aberto := v_saldo.itens_em_aberto;
  desconto := v_saldo.desconto;
  acrescimo := v_saldo.acrescimo;
  taxa_servico := v_saldo.taxa_servico;
  return next;
end;
$function$

-- public.bar_comandas_resumos(p_comanda_ids uuid[])
CREATE OR REPLACE FUNCTION public.bar_comandas_resumos(p_comanda_ids uuid[])
 RETURNS TABLE(comanda_id uuid, subtotal_aberto numeric, total_pago numeric, total_consumido numeric, itens_em_aberto integer, desconto numeric, acrescimo numeric, taxa_servico numeric)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid := private.exigir_empresa_ativa();
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(
   ARRAY['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_configurar']::text[]) THEN
   RAISE EXCEPTION 'Você não tem permissão para consultar o saldo de comandas do bar.' USING ERRCODE='42501';
 END IF;
 IF coalesce(cardinality(p_comanda_ids),0)>200 THEN
   RAISE EXCEPTION 'Consulte até 200 comandas por lote.' USING ERRCODE='22023';
 END IF;
 RETURN QUERY SELECT c.id,greatest(s.saldo,0),s.total_pago,s.total_final,
   s.itens_em_aberto,s.desconto,s.acrescimo,s.taxa_servico
 FROM public.bar_comandas c
 CROSS JOIN LATERAL private.bar_comanda_saldo_calcular(c.id,e) s
 WHERE c.empresa_id=e AND c.id=ANY(p_comanda_ids);
END;
$function$

-- public.bar_configurar_mesas(p_quantidade integer, p_taxa_servico_padrao_percentual numeric)
CREATE OR REPLACE FUNCTION public.bar_configurar_mesas(p_quantidade integer, p_taxa_servico_padrao_percentual numeric DEFAULT NULL::numeric)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_atual    integer;
  v_bloqueio text;
  r          record;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_configurar') then
    raise exception 'Você não tem permissão para configurar o módulo Bar.' using errcode = '42501';
  end if;
  if p_quantidade is null or p_quantidade < 0 or p_quantidade > 500 then
    raise exception 'Quantidade de mesas inválida (de 0 a 500).';
  end if;
  if p_taxa_servico_padrao_percentual is not null and (p_taxa_servico_padrao_percentual < 0 or p_taxa_servico_padrao_percentual > 100) then
    raise exception 'Taxa de serviço padrão inválida (de 0 a 100).';
  end if;

  insert into public.bar_configuracoes (empresa_id, quantidade_mesas, taxa_servico_padrao_percentual, atualizado_por)
  values (v_empresa, p_quantidade, coalesce(p_taxa_servico_padrao_percentual, 0), auth.uid())
  on conflict (empresa_id) do update
    set quantidade_mesas = excluded.quantidade_mesas,
        taxa_servico_padrao_percentual = coalesce(p_taxa_servico_padrao_percentual, public.bar_configuracoes.taxa_servico_padrao_percentual),
        atualizado_por = excluded.atualizado_por
  returning quantidade_mesas into v_atual;

  -- Reduzindo: mesa acima do novo total só pode ser "fechada" (fora de serviço, nunca apagada)
  -- se estiver livre. Mesa ocupada acima do novo total BLOQUEIA a redução inteira.
  select string_agg(numero::text, ', ' order by numero) into v_bloqueio
    from public.bar_mesas
   where empresa_id = v_empresa and numero > p_quantidade and status = 'ocupada';
  if v_bloqueio is not null then
    raise exception 'Não é possível reduzir para % mesa(s): a(s) mesa(s) % está(ão) ocupada(s). Feche a conta antes.', p_quantidade, v_bloqueio;
  end if;

  update public.bar_mesas set status = 'fechada'
   where empresa_id = v_empresa and numero > p_quantidade and status = 'livre';

  -- Cria mesas novas que ainda não existem (1..N) e reabre mesas antigas que estavam "fechadas"
  -- por uma redução anterior e voltaram a caber no novo total (nunca cria linha duplicada).
  for r in select generate_series(1, p_quantidade) as numero loop
    insert into public.bar_mesas (empresa_id, numero, status)
    values (v_empresa, r.numero, 'livre')
    on conflict (empresa_id, numero) do update
      set status = 'livre'
      where public.bar_mesas.status = 'fechada';
  end loop;

  return v_atual;
end;
$function$

-- public.bar_fiscal_saldo(p_venda_id uuid, p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.bar_fiscal_saldo(p_venda_id uuid, p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c public.bar_comandas; s record; v public.vendas; d numeric; o numeric;
BEGIN
 SELECT * INTO v FROM public.vendas WHERE id=p_venda_id AND empresa_id=p_empresa_id AND tipo='bar';
 IF v.id IS NULL OR v.cancelada_em IS NOT NULL THEN RAISE EXCEPTION 'Venda do Bar inexistente ou cancelada.'; END IF;
 SELECT * INTO c FROM public.bar_comandas WHERE venda_id=v.id AND empresa_id=p_empresa_id;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Comanda desta venda não encontrada.'; END IF;
 SELECT * INTO s FROM private.bar_comanda_saldo_calcular(c.id,p_empresa_id);
 SELECT coalesce(sum(desconto),0),coalesce(sum(acrescimo+taxa_servico),0) INTO d,o
 FROM public.bar_pagamentos WHERE comanda_id=c.id AND empresa_id=p_empresa_id AND NOT estornado;
 RETURN jsonb_build_object('comanda_id',c.id,'status',c.status,'saldo',s.saldo,'total_final',s.total_final,
 'total_pago',s.total_pago,'desconto',round(s.desconto+d,2),'outros',round(s.acrescimo+s.taxa_servico+o,2),
 'em_edicao',EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE comanda_id=c.id AND empresa_id=p_empresa_id AND ativa));
END $function$

-- public.bar_funcionarios_nomes()
CREATE OR REPLACE FUNCTION public.bar_funcionarios_nomes()
 RETURNS TABLE(id uuid, nome text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm_alguma(array['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_portaria',
                                    'bar_configurar','bar_cancelar_pedido','bar_corrigir_pessoas',
                                    'bar_estornar_pagamento']::text[]) then
    raise exception 'Você não tem permissão para visualizar o Bar.' using errcode = '42501';
  end if;
  return query
    select p.id, p.nome from public.perfis p where p.empresa_id = v_empresa;
end;
$function$

-- public.bar_garcom_atualizar(p_id uuid, p_nome text, p_usuario text)
CREATE OR REPLACE FUNCTION public.bar_garcom_atualizar(p_id uuid, p_nome text, p_usuario text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_nome    text := btrim(coalesce(p_nome, ''));
  v_usuario text := nullif(lower(btrim(p_usuario)), '');
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = (select auth.uid()) and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if length(v_nome) < 2 or length(v_nome) > 200 then
    raise exception 'Informe o nome do garçom (2 a 200 caracteres).';
  end if;
  if v_usuario is null or v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres.';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_id and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.perfis p
     where p.empresa_id = v_empresa and lower(p.usuario) = v_usuario and p.id <> p_id
  ) then
    raise exception 'Este nome de usuário já está em uso nesta empresa.';
  end if;
  update public.perfis set nome = v_nome, usuario = v_usuario where id = p_id and empresa_id = v_empresa;
end;
$function$

-- public.bar_garcom_autorizar_alvo(p_ator uuid, p_alvo uuid)
CREATE OR REPLACE FUNCTION public.bar_garcom_autorizar_alvo(p_ator uuid, p_alvo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
begin
  select a.o_empresa into v_empresa from private.bar_garcons_ator(p_ator) a;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_alvo and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
end;
$function$

-- public.bar_garcom_excluir(p_id uuid)
CREATE OR REPLACE FUNCTION public.bar_garcom_excluir(p_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_uid     uuid := (select auth.uid());
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = v_uid and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if p_id = v_uid then
    raise exception 'Você não pode excluir o seu próprio acesso por aqui.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_id and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
  update public.perfis set ativo = false where id = p_id and empresa_id = v_empresa;
end;
$function$

-- public.bar_garcom_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_usuario text)
CREATE OR REPLACE FUNCTION public.bar_garcom_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_usuario text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_nome    text := btrim(coalesce(p_nome, ''));
  v_usuario text := nullif(lower(btrim(p_usuario)), '');
begin
  select a.o_empresa into v_empresa from private.bar_garcons_ator(p_ator) a;
  if length(v_nome) < 2 or length(v_nome) > 200 then
    raise exception 'Informe o nome do garçom (2 a 200 caracteres).';
  end if;
  if v_usuario is null or v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres.';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'Usuário de autenticação não encontrado.';
  end if;
  if exists (select 1 from public.perfis p where p.id = p_user_id) then
    raise exception 'Este login já está vinculado a uma empresa.';
  end if;
  if (select count(*) from public.perfis p where p.empresa_id = v_empresa and p.papel = 'funcionario') >= 50 then
    raise exception 'Limite de 50 funcionários por empresa atingido.';
  end if;
  if exists (
    select 1 from public.perfis p
     where p.empresa_id = v_empresa and lower(p.usuario) = v_usuario
  ) then
    raise exception 'Este nome de usuário já está em uso nesta empresa.';
  end if;
  insert into public.perfis (id, empresa_id, nome, usuario, papel, permissoes, ativo, criado_por, tipo_acesso)
  values (p_user_id, v_empresa, v_nome, v_usuario, 'funcionario', private.bar_garcom_permissoes_padrao(), true, p_ator, 'garcom');
  return p_user_id;
end;
$function$

-- public.bar_garcons_listar()
CREATE OR REPLACE FUNCTION public.bar_garcons_listar()
 RETURNS TABLE(id uuid, nome text, usuario text, criado_em timestamp with time zone)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = (select auth.uid()) and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  return query
    select p.id, p.nome, p.usuario, p.criado_em
      from public.perfis p
     where p.empresa_id = v_empresa
       and p.papel = 'funcionario'
       and p.ativo
       and p.tipo_acesso = 'garcom'
     order by p.nome, p.id;
end;
$function$

-- public.bar_garcons_preparar_criacao(p_ator uuid)
CREATE OR REPLACE FUNCTION public.bar_garcons_preparar_criacao(p_ator uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
begin
  select a.o_empresa into v_empresa from private.bar_garcons_ator(p_ator) a;
  if (select count(*) from public.perfis p where p.empresa_id = v_empresa and p.papel = 'funcionario') >= 50 then
    raise exception 'Limite de 50 funcionários por empresa atingido.';
  end if;
end;
$function$

-- public.bar_historico_cancelar(p_venda uuid, p_motivo text, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.bar_historico_cancelar(p_venda uuid, p_motivo text, p_idempotencia uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.bar_historico_exigir('bar_venda_cancelar');v public.vendas;c public.bar_comandas;a public.florest_auditoria_operacoes;r record;antes jsonb;
BEGIN
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa: finalize esse atendimento antes de outra ação administrativa.'; END IF;
 PERFORM private.bar_historico_exigir('bar_historico_detalhar');
 IF p_idempotencia IS NULL OR coalesce(length(btrim(p_motivo)),0) NOT BETWEEN 3 AND 200 THEN RAISE EXCEPTION 'Informe motivo (3 a 200 caracteres) e identificador da operação.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotencia::text,182));
 SELECT * INTO a FROM public.florest_auditoria_operacoes WHERE id=p_idempotencia;
 IF FOUND THEN
  IF a.empresa_id IS DISTINCT FROM e OR a.solicitante_id IS DISTINCT FROM auth.uid() OR a.alvo_id IS DISTINCT FROM p_venda OR a.operacao<>'bar_venda_cancelada' OR a.motivo IS DISTINCT FROM p_motivo THEN RAISE EXCEPTION 'Identificador já usado em outra operação.'; END IF;
  RETURN a.depois;
 END IF;
 SELECT * INTO c FROM public.bar_comandas WHERE venda_id=p_venda AND empresa_id=e;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Venda do Bar não encontrada.'; END IF;
 PERFORM 1 FROM public.bar_mesas WHERE id=c.mesa_id AND empresa_id=e FOR UPDATE;
 SELECT * INTO c FROM public.bar_comandas WHERE id=c.id AND empresa_id=e FOR UPDATE;
 SELECT * INTO v FROM public.vendas WHERE id=p_venda AND empresa_id=e AND tipo='bar' FOR UPDATE;
 IF v.id IS NULL OR v.cancelada_em IS NOT NULL THEN RAISE EXCEPTION 'Venda inexistente ou já cancelada. Atualize o histórico.'; END IF;
 IF c.status NOT IN ('aberta','fechada') THEN RAISE EXCEPTION 'Comanda não elegível para cancelamento administrativo.'; END IF;
 IF private.bar_historico_fiscal_bloqueado(p_venda,e) THEN RAISE EXCEPTION 'Documento fiscal impede cancelamento comum. Utilize o procedimento fiscal próprio.'; END IF;
 IF EXISTS(SELECT 1 FROM public.bar_pagamentos WHERE comanda_id=c.id AND empresa_id=e AND venda_id IS NOT NULL AND venda_id<>p_venda) THEN RAISE EXCEPTION 'Recebimento vinculado a outra venda: exige conciliação.'; END IF;
 IF c.status='aberta' THEN
  -- Refazer gera venda aberta; inclui eventual pedido posterior antes de preservar o snapshot.
  PERFORM private.bar_comanda_finalizar_venda(c.id,e);
 END IF;
 PERFORM private.bar_historico_financeiro_travar(p_venda,e);
 IF EXISTS(SELECT 1 FROM public.vendas_pagamentos WHERE venda_id=p_venda AND empresa_id=e) THEN RAISE EXCEPTION 'Movimento financeiro fora do padrão Bar: concilie antes.'; END IF;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa.'; END IF;
 antes:=public.florest_venda_detalhar(p_venda);
 PERFORM 1 FROM public.produtos WHERE empresa_id=e AND id IN
 (SELECT bx.produto_id FROM public.bar_pedidos_itens_baixas bx JOIN public.bar_pedidos_itens i ON i.id=bx.pedido_item_id AND i.empresa_id=bx.empresa_id WHERE i.comanda_id=c.id AND i.empresa_id=e AND NOT bx.estornada) ORDER BY id FOR UPDATE;
 FOR r IN SELECT bx.produto_id,sum(bx.quantidade) AS quantidade FROM public.bar_pedidos_itens_baixas bx JOIN public.bar_pedidos_itens i ON i.id=bx.pedido_item_id AND i.empresa_id=bx.empresa_id WHERE i.comanda_id=c.id AND i.empresa_id=e AND NOT bx.estornada GROUP BY bx.produto_id ORDER BY bx.produto_id LOOP
  UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE id=r.produto_id AND empresa_id=e;
 END LOOP;
 UPDATE public.bar_pedidos_itens_baixas bx SET estornada=true FROM public.bar_pedidos_itens i WHERE i.id=bx.pedido_item_id AND i.empresa_id=bx.empresa_id AND i.comanda_id=c.id AND i.empresa_id=e AND NOT bx.estornada;
 UPDATE public.bar_pedidos_itens SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=p_motivo WHERE comanda_id=c.id AND empresa_id=e AND NOT estornado;
 UPDATE public.bar_pagamentos SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=p_motivo WHERE comanda_id=c.id AND empresa_id=e AND NOT estornado;
 UPDATE public.contas_receber SET status='cancelado',saldo_aberto=0,cancelado_em=now(),cancelado_por=auth.uid(),motivo_cancelamento=p_motivo WHERE venda_id=p_venda AND empresa_id=e AND status='aberto';
 UPDATE public.vendas SET cancelada_em=now(),cancelada_por=auth.uid(),motivo_cancelamento=p_motivo WHERE id=p_venda AND empresa_id=e;
 -- Comanda faturada permanece fechada com seu venda_id (constraint existente).
 -- O cancelamento administrativo fica em vendas e na auditoria; não apaga o vínculo.
 UPDATE public.bar_comandas SET status='fechada',fechada_em=coalesce(fechada_em,now()),atualizado_em=now() WHERE id=c.id AND empresa_id=e;
 IF EXISTS(SELECT 1 FROM public.bar_mesas WHERE id=c.mesa_id AND empresa_id=e AND comanda_atual_id=c.id AND status='ocupada') THEN
  INSERT INTO public.bar_movimentos_pessoas(empresa_id,mesa_id,comanda_id,tipo,quantidade,motivo,criado_por)
   SELECT e,id,c.id,'saida_liberacao',-pessoas_atual,p_motivo,auth.uid() FROM public.bar_mesas WHERE id=c.mesa_id AND empresa_id=e AND pessoas_atual>0;
  UPDATE public.bar_mesas SET status='livre',comanda_atual_id=NULL,aberta_em=NULL,pessoas_atual=0 WHERE id=c.mesa_id AND empresa_id=e AND comanda_atual_id=c.id;
 END IF;
 -- Não reabre nem libera uma mesa que já foi reutilizada.
 INSERT INTO public.florest_auditoria_operacoes(id,empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
 VALUES(p_idempotencia,e,auth.uid(),auth.uid(),'bar_venda_cancelada',p_venda,p_motivo,antes,jsonb_build_object('ok',true,'venda_id',p_venda),'sucesso');
 RETURN jsonb_build_object('ok',true,'venda_id',p_venda);
END $function$

-- public.bar_historico_catalogo()
CREATE OR REPLACE FUNCTION public.bar_historico_catalogo()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.bar_historico_exigir('bar_venda_editar');r jsonb;
BEGIN
 SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') INTO r FROM (
 SELECT b.id,p.id AS produto_id,p.nome FROM public.bar_produtos b JOIN public.produtos p ON p.id=b.produto_id AND p.empresa_id=b.empresa_id
 WHERE b.empresa_id=e AND b.tipo='simples' AND b.ativo_cardapio AND p.ativo
 AND NOT EXISTS(SELECT 1 FROM public.bar_produtos_componentes k WHERE k.bar_produto_id=b.id AND k.empresa_id=e)
 AND NOT EXISTS(SELECT 1 FROM public.bar_produto_grupos g WHERE g.bar_produto_id=b.id AND g.empresa_id=e)
 ORDER BY p.nome LIMIT 1000) x; RETURN r;
END $function$

-- public.bar_historico_documento(p_documento uuid)
CREATE OR REPLACE FUNCTION public.bar_historico_documento(p_documento uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.bar_historico_exigir('bar_historico_detalhar');r jsonb;
BEGIN
 SELECT jsonb_build_object('id',d.id,'numero',d.numero,'serie',d.serie,'tipo_documento',d.tipo_documento,
 'status',d.status,'chave_acesso',d.chave_acesso,'protocolo',d.protocolo,'xml_conteudo',d.xml_conteudo,
 'xml_url',d.xml_url,'pdf_conteudo',d.pdf_conteudo,'pdf_url',d.pdf_url,'valor',d.valor,'tp_ambiente',d.tp_ambiente,'dh_emissao',d.dh_emissao,'dh_recebimento',d.dh_recebimento)
 INTO r FROM public.documentos_fiscais d JOIN public.vendas v ON v.id=d.venda_id AND v.empresa_id=d.empresa_id
 WHERE d.empresa_id=e AND d.id=p_documento AND v.tipo='bar';
 IF r IS NULL THEN RAISE EXCEPTION 'Documento não encontrado nesta empresa.'; END IF;
 RETURN r;
END $function$

-- public.bar_historico_mesa_editar(p_comanda_id uuid, p_acao text, p_dados jsonb, p_motivo text, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.bar_historico_mesa_editar(p_comanda_id uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb, p_motivo text DEFAULT ''::text, p_idempotencia uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa(); c public.bar_comandas; m public.bar_mesas; v public.vendas;
 r private.bar_reaberturas; a public.florest_auditoria_operacoes; i public.bar_pedidos_itens; pa public.bar_pagamentos;
 b record; s record; q numeric; delta numeric; anterior jsonb; resposta jsonb; pedido jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') THEN RAISE EXCEPTION 'Módulo Bar indisponível.' USING ERRCODE='42501'; END IF;
 IF p_acao='contexto' THEN
  IF NOT private.perm_alguma(ARRAY['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa']) THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  SELECT * INTO r FROM private.bar_reaberturas WHERE empresa_id=e AND comanda_id=p_comanda_id AND ativa;
  RETURN jsonb_build_object('ativa',r.comanda_id IS NOT NULL,'venda_id',r.venda_id,'versao',r.versao,'mesa_id',r.mesa_id);
 END IF;
 PERFORM private.bar_historico_exigir('bar_venda_editar');
 PERFORM private.bar_historico_exigir('bar_mesas');
 IF p_acao NOT IN ('reabrir','quantidade','estornar_pagamento','fechar') THEN RAISE EXCEPTION 'Ação inválida.'; END IF;
 IF p_idempotencia IS NULL OR coalesce(length(btrim(p_motivo)),0) NOT BETWEEN 3 AND 200 THEN RAISE EXCEPTION 'Informe identificador e motivo de 3 a 200 caracteres.'; END IF;
 pedido:=jsonb_build_object('acao',p_acao,'dados',p_dados);
 IF NOT pg_try_advisory_xact_lock(hashtextextended(e::text||':bar:reabrir:'||p_comanda_id::text,0)) THEN RAISE EXCEPTION 'Conta em edição em outro terminal. Atualize e tente novamente.' USING ERRCODE='40001'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotencia::text,182));
 SELECT * INTO a FROM public.florest_auditoria_operacoes WHERE id=p_idempotencia;
 IF FOUND THEN
  IF a.empresa_id IS DISTINCT FROM e OR a.solicitante_id IS DISTINCT FROM auth.uid() OR a.alvo_id IS DISTINCT FROM p_comanda_id OR a.operacao<>'bar_mesa_reedicao' OR a.motivo IS DISTINCT FROM p_motivo OR a.depois->'pedido' IS DISTINCT FROM pedido THEN RAISE EXCEPTION 'Identificador usado em outra operação.'; END IF;
  RETURN a.depois->'resposta';
 END IF;
 SELECT * INTO c FROM public.bar_comandas WHERE id=p_comanda_id AND empresa_id=e;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.' USING ERRCODE='42501'; END IF;
 SELECT * INTO m FROM public.bar_mesas WHERE id=c.mesa_id AND empresa_id=e FOR UPDATE NOWAIT;
 SELECT * INTO c FROM public.bar_comandas WHERE id=p_comanda_id AND empresa_id=e FOR UPDATE NOWAIT;
 PERFORM private.bar_reabertura_validar(c.id,e);
 SELECT * INTO v FROM public.vendas WHERE id=c.venda_id AND empresa_id=e;
 anterior:=private.bar_reabertura_snapshot(c.id,e);
 IF p_acao='reabrir' THEN
  PERFORM private.bar_historico_exigir('bar_historico_detalhar');
  IF c.status<>'fechada' OR c.fechada_em IS NULL OR m.status<>'livre' OR m.comanda_atual_id IS NOT NULL THEN RAISE EXCEPTION 'Venda deve estar fechada e a mesa original livre.'; END IF;
  IF EXISTS(SELECT 1 FROM public.bar_comandas c2 WHERE c2.empresa_id=e AND c2.mesa_id=m.id AND c2.id<>c.id AND c2.criado_em>=c.criado_em)
  OR EXISTS(SELECT 1 FROM public.bar_pedidos pe WHERE pe.comanda_id=c.id AND pe.empresa_id=e AND pe.mesa_id<>m.id)
  OR (
    NOT (
      e = '4d71f26f-20ed-4c79-936f-8f71d487425f'::uuid
      AND c.id = 'a4fde7ba-7618-4555-940f-24e4fdadfbd4'::uuid
      AND v.numero_venda = 1104
    )
    AND EXISTS(SELECT 1 FROM public.bar_eventos be WHERE be.empresa_id=e AND be.comanda_id=c.id AND (be.tipo LIKE '%junt%' OR be.tipo LIKE '%transfer%'))
   )
  THEN RAISE EXCEPTION 'Mesa reutilizada, transferida ou conta juntada: exige conferência específica.'; END IF;
  IF EXISTS(SELECT 1 FROM public.itens_venda iv WHERE iv.empresa_id=e AND iv.venda_id=v.id AND NOT EXISTS(SELECT 1 FROM public.bar_pedidos_itens pi WHERE pi.empresa_id=e AND pi.comanda_id=c.id AND NOT pi.estornado AND pi.item_venda_id=iv.id AND pi.produto_id=iv.produto_id AND pi.quantidade=iv.quantidade AND pi.preco_unitario=iv.preco_unitario))
  OR EXISTS(SELECT 1 FROM public.bar_pedidos_itens pi WHERE pi.empresa_id=e AND pi.comanda_id=c.id AND NOT pi.estornado AND (pi.item_venda_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.itens_venda iv WHERE iv.id=pi.item_venda_id AND iv.venda_id=v.id AND iv.empresa_id=e)))
  THEN RAISE EXCEPTION 'Itens operacionais e faturados não correspondem. Reabertura bloqueada.'; END IF;
  SELECT * INTO s FROM private.bar_comanda_saldo_calcular(c.id,e);
  IF abs(s.saldo)>0.01 OR abs(s.total_final-v.total)>0.01 THEN RAISE EXCEPTION 'Venda não está quitada ou total divergente.'; END IF;
  INSERT INTO private.bar_reaberturas(empresa_id,comanda_id,venda_id,mesa_id,caixa_id,aberto_por,motivo)
  VALUES(e,c.id,v.id,m.id,private.bar_reabertura_caixa_original(c.id,e),auth.uid(),btrim(p_motivo)) ON CONFLICT(empresa_id,comanda_id) DO UPDATE SET ativa=true,versao=private.bar_reaberturas.versao+1,aberto_por=auth.uid(),motivo=excluded.motivo,aberto_em=now();
  UPDATE public.bar_comandas SET status='aberta',fechada_em=NULL WHERE id=c.id AND empresa_id=e;
  UPDATE public.bar_mesas SET status='ocupada',comanda_atual_id=c.id,aberta_em=now(),pessoas_atual=0 WHERE id=m.id AND empresa_id=e;
 ELSE
  IF NOT private.bar_reabertura_guardar(c.id,e) THEN RAISE EXCEPTION 'Reabertura não está ativa.'; END IF;
  SELECT * INTO r FROM private.bar_reaberturas WHERE empresa_id=e AND comanda_id=c.id;
  IF (p_dados->>'versao')::bigint IS DISTINCT FROM r.versao THEN RAISE EXCEPTION 'Conta alterada por outro terminal. Atualize antes de continuar.' USING ERRCODE='40001'; END IF;
  IF p_acao='quantidade' THEN
   PERFORM private.bar_historico_exigir('bar_cancelar_pedido');
   SELECT * INTO i FROM public.bar_pedidos_itens WHERE id=(p_dados->>'item_id')::uuid AND comanda_id=c.id AND empresa_id=e FOR UPDATE;
   IF i.id IS NULL OR i.estornado THEN RAISE EXCEPTION 'Item inválido ou já cancelado.'; END IF;
   q:=(p_dados->>'quantidade')::numeric;
   IF q IS NULL OR q<0 OR q>100000 OR q<>round(q,4) OR q=i.quantidade THEN RAISE EXCEPTION 'Quantidade inválida ou sem alteração.'; END IF;
   IF q>i.quantidade THEN PERFORM private.bar_historico_exigir('bar_pedidos'); END IF;
   IF NOT EXISTS(SELECT 1 FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=i.id AND empresa_id=e AND NOT estornada)
   OR EXISTS(SELECT 1 FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=i.id AND empresa_id=e AND (estornada OR quantidade<=0))
   THEN RAISE EXCEPTION 'Item sem baixas efetivas completas: ajuste de estoque bloqueado.'; END IF;
   IF q>0 AND (EXISTS(SELECT 1 FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=i.id AND empresa_id=e AND NOT estornada AND quantidade*q/i.quantidade<>round(quantidade*q/i.quantidade,4))
   OR EXISTS(SELECT 1 FROM public.bar_pedidos_itens_escolhas WHERE pedido_item_id=i.id AND empresa_id=e AND quantidade*q/i.quantidade<>round(quantidade*q/i.quantidade,4)))
   THEN RAISE EXCEPTION 'Proporção de estoque não representável com quatro casas: ajuste bloqueado, sem arredondamento presumido.'; END IF;
   PERFORM 1 FROM public.produtos WHERE empresa_id=e AND id IN(SELECT produto_id FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=i.id AND empresa_id=e) ORDER BY id FOR UPDATE;
   FOR b IN SELECT produto_id,sum(quantidade) qtd FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=i.id AND empresa_id=e AND NOT estornada GROUP BY produto_id ORDER BY produto_id LOOP
    delta:=b.qtd*(q-i.quantidade)/i.quantidade;
    IF delta>0 THEN
     PERFORM private.produto_exigir_ativo(e,b.produto_id);
     IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=e AND id=b.produto_id AND quantidade_estoque>=delta) THEN RAISE EXCEPTION 'Estoque insuficiente para aumentar a quantidade.'; END IF;
    END IF;
    UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-delta WHERE id=b.produto_id AND empresa_id=e;
    IF NOT FOUND THEN RAISE EXCEPTION 'Produto da baixa não encontrado.'; END IF;
   END LOOP;
   IF q=0 THEN
    UPDATE public.bar_pedidos_itens_baixas SET estornada=true WHERE pedido_item_id=i.id AND empresa_id=e AND NOT estornada;
    UPDATE public.bar_pedidos_itens SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo) WHERE id=i.id AND empresa_id=e;
   ELSE
    UPDATE public.bar_pedidos_itens_baixas SET quantidade=quantidade*q/i.quantidade WHERE pedido_item_id=i.id AND empresa_id=e AND NOT estornada;
    UPDATE public.bar_pedidos_itens_escolhas SET quantidade=quantidade*q/i.quantidade WHERE pedido_item_id=i.id AND empresa_id=e;
    UPDATE public.bar_pedidos_itens SET quantidade=q WHERE id=i.id AND empresa_id=e;
   END IF;
   PERFORM private.bar_reabertura_sincronizar(c.id,e);
  ELSIF p_acao='estornar_pagamento' THEN
   PERFORM private.bar_historico_exigir('bar_estornar_pagamento');
   SELECT * INTO pa FROM public.bar_pagamentos WHERE id=(p_dados->>'pagamento_id')::uuid AND comanda_id=c.id AND empresa_id=e FOR UPDATE;
   IF pa.id IS NULL OR pa.estornado THEN RAISE EXCEPTION 'Recebimento inválido ou já estornado.'; END IF;
   IF (p_dados->>'valor_confirmado')::numeric IS DISTINCT FROM pa.total THEN RAISE EXCEPTION 'Confirme o valor integral do recebimento; suas formas não podem ser estornadas separadamente.'; END IF;
   UPDATE public.bar_pagamentos SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),estorno_motivo=btrim(p_motivo) WHERE id=pa.id AND empresa_id=e;
   -- Trigger de taxas existente preservado. Nenhuma chamada a Pix/adquirente, nem estoque.
   PERFORM private.bar_reabertura_sincronizar(c.id,e);
  ELSIF p_acao='fechar' THEN
   PERFORM private.bar_historico_exigir('bar_caixa');
   -- Desconto/acréscimo/taxa pertencem à mesma transação do fechamento e à auditoria existente.
   FOR b IN SELECT key,value FROM jsonb_each(p_dados) WHERE key IN ('desconto','acrescimo','taxa_servico') LOOP
    IF jsonb_typeof(b.value)<>'number' THEN RAISE EXCEPTION 'Informe ajustes monetários válidos.'; END IF;
    q:=(b.value #>> '{}')::numeric;
    IF q::text IN ('NaN','Infinity','-Infinity') OR q<0 OR q>1000000000 OR q<>round(q,2) THEN RAISE EXCEPTION 'Informe ajustes não negativos com até duas casas decimais.'; END IF;
   END LOOP;
   UPDATE public.bar_comandas SET desconto=coalesce((p_dados->>'desconto')::numeric,desconto),
    acrescimo=coalesce((p_dados->>'acrescimo')::numeric,acrescimo),
    taxa_servico=coalesce((p_dados->>'taxa_servico')::numeric,taxa_servico),atualizado_em=now()
    WHERE id=c.id AND empresa_id=e;
   SELECT * INTO s FROM private.bar_comanda_saldo_calcular(c.id,e);
   IF s.saldo<>0 THEN RAISE EXCEPTION 'A conta deve ficar exatamente quitada após os ajustes (saldo: R$ %). Confira o desconto, receba o restante ou estorne o excedente.',s.saldo; END IF;
   PERFORM public.bar_mesa_fechar(m.id);
  END IF;
 END IF;
 SELECT * INTO r FROM private.bar_reaberturas WHERE empresa_id=e AND comanda_id=c.id;
 resposta:=jsonb_build_object('ok',true,'venda_id',v.id,'comanda_id',c.id,'mesa_id',m.id,'versao',r.versao,'ativa',r.ativa);
 INSERT INTO public.florest_auditoria_operacoes(id,empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
 VALUES(p_idempotencia,e,auth.uid(),auth.uid(),'bar_mesa_reedicao',c.id,p_motivo,anterior,jsonb_build_object('pedido',pedido,'resposta',resposta,'estado',private.bar_reabertura_snapshot(c.id,e)),'sucesso');
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,detalhes,criado_por)
 VALUES(e,'mesa_reedicao',m.id,c.id,p_idempotencia,jsonb_build_object('acao',p_acao,'motivo',p_motivo),auth.uid());
 RETURN resposta;
END $function$

-- public.bar_historico_pesquisar(p_numero bigint, p_mesa integer, p_cliente text, p_inicio date, p_fim date, p_status text, p_offset integer)
CREATE OR REPLACE FUNCTION public.bar_historico_pesquisar(p_numero bigint DEFAULT NULL::bigint, p_mesa integer DEFAULT NULL::integer, p_cliente text DEFAULT ''::text, p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_status text DEFAULT ''::text, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.bar_historico_exigir('bar_historico_consultar');r jsonb;
BEGIN
 IF p_inicio>p_fim THEN RAISE EXCEPTION 'Período inválido.'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(pagina) ORDER BY pagina.numero_venda DESC),'[]') INTO r FROM (SELECT * FROM (
 SELECT v.id,v.numero_venda,v.criado_em,v.total,v.cancelada_em,v.cliente_id,cl.nome AS cliente_nome,m.numero AS mesa_numero,
 CASE WHEN v.cancelada_em IS NOT NULL THEN 'Cancelada'
 WHEN EXISTS(SELECT 1 FROM public.contas_receber t WHERE t.empresa_id=e AND t.venda_id=v.id AND t.status IN ('aberto','parcialmente_pago')) THEN 'A Prazo'
 WHEN c.status='aberta' THEN 'Em aberto' ELSE 'Concluída' END AS situacao,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('id',d.id,'tipo_documento',d.tipo_documento,'numero',d.numero,'serie',d.serie,'status',d.status)),'[]')
 FROM public.documentos_fiscais d WHERE d.empresa_id=e AND d.venda_id=v.id AND d.status<>'nao_emitida') AS documentos
 FROM public.vendas v JOIN public.bar_comandas c ON c.venda_id=v.id AND c.empresa_id=e
 JOIN public.bar_mesas m ON m.id=c.mesa_id AND m.empresa_id=e
 LEFT JOIN public.clientes cl ON cl.id=v.cliente_id AND cl.empresa_id=e
 WHERE v.empresa_id=e AND v.tipo='bar' AND (p_numero IS NULL OR v.numero_venda=p_numero)
 AND (p_mesa IS NULL OR m.numero=p_mesa)
 AND (coalesce(p_cliente,'')='' OR position(lower(left(p_cliente,100)) in lower(coalesce(cl.nome,'')))>0)
 AND (p_inicio IS NULL OR v.criado_em >= (p_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo'))
 AND (p_fim IS NULL OR v.criado_em < ((p_fim+1)::timestamp AT TIME ZONE 'America/Sao_Paulo'))
 ) x WHERE coalesce(p_status,'')='' OR x.situacao=p_status
 ORDER BY x.numero_venda DESC LIMIT 50 OFFSET greatest(coalesce(p_offset,0),0)) pagina;
 RETURN r;
END $function$

-- public.bar_historico_refazer(p_venda uuid, p_mesa uuid, p_motivo text, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.bar_historico_refazer(p_venda uuid, p_mesa uuid, p_motivo text, p_idempotencia uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.bar_historico_exigir('bar_venda_refazer');v public.vendas;m public.bar_mesas;c public.bar_comandas;a public.florest_auditoria_operacoes;itens jsonb;pedido record;nova uuid;n bigint;r jsonb;
BEGIN
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa: finalize esse atendimento antes de outra ação administrativa.'; END IF;
 PERFORM private.bar_historico_exigir('bar_historico_detalhar');
 IF NOT private.perm('bar_pedidos') THEN RAISE EXCEPTION 'Refazer exige também permissão para lançar pedidos.' USING errcode='42501'; END IF;
 IF p_idempotencia IS NULL OR coalesce(length(btrim(p_motivo)),0) NOT BETWEEN 3 AND 200 THEN RAISE EXCEPTION 'Informe motivo e identificador.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(p_idempotencia::text,182));
 SELECT * INTO a FROM public.florest_auditoria_operacoes WHERE id=p_idempotencia;
 IF FOUND THEN
  IF a.empresa_id IS DISTINCT FROM e OR a.solicitante_id IS DISTINCT FROM auth.uid() OR a.operacao<>'bar_venda_refeita' OR a.alvo_id IS DISTINCT FROM p_venda OR a.depois->>'mesa_id' IS DISTINCT FROM p_mesa::text OR a.motivo IS DISTINCT FROM p_motivo THEN RAISE EXCEPTION 'Identificador usado em outra operação.'; END IF;
  RETURN a.depois;
 END IF;
 SELECT * INTO m FROM public.bar_mesas WHERE id=p_mesa AND empresa_id=e FOR UPDATE;
 IF NOT FOUND OR m.status<>'livre' THEN RAISE EXCEPTION 'Selecione uma mesa livre.'; END IF;
 SELECT * INTO v FROM public.vendas WHERE id=p_venda AND empresa_id=e AND tipo='bar' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Venda não encontrada.'; END IF;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa.'; END IF;
 -- Copiar para nova venda nunca altera documento ou registro original, mesmo se autorizado.
 SELECT * INTO c FROM public.bar_comandas WHERE venda_id=p_venda AND empresa_id=e;
 SELECT jsonb_agg(jsonb_build_object('bar_produto_id',i.bar_produto_id,'quantidade',i.quantidade,'observacao',i.observacao,
 'escolhas',(SELECT coalesce(jsonb_agg(jsonb_build_object('grupo_id',x.grupo_id,'produto_id',x.produto_id)),'[]') FROM public.bar_pedidos_itens_escolhas x CROSS JOIN LATERAL generate_series(1,round(x.quantidade/nullif(i.quantidade,0))::integer) repeticao WHERE x.pedido_item_id=i.id AND x.empresa_id=e)))
 INTO itens FROM public.bar_pedidos_itens i WHERE i.comanda_id=c.id AND i.empresa_id=e
 AND (NOT i.estornado OR (v.cancelada_em IS NOT NULL AND i.estornado_em=v.cancelada_em));
 IF itens IS NULL THEN RAISE EXCEPTION 'Sem itens com vínculo operacional seguro para refazer.'; END IF;
 SELECT * INTO pedido FROM public.bar_pedido_lancar(p_mesa,itens,p_idempotencia);
 nova:=private.bar_comanda_finalizar_venda(pedido.comanda_id,e);
 UPDATE public.vendas SET cliente_id=v.cliente_id WHERE id=nova AND empresa_id=e;
 SELECT numero_venda INTO n FROM public.vendas WHERE id=nova AND empresa_id=e;
 r:=jsonb_build_object('ok',true,'venda_id',nova,'numero_venda',n,'mesa_id',p_mesa,'comanda_id',pedido.comanda_id);
 INSERT INTO public.florest_auditoria_operacoes(id,empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
 VALUES(p_idempotencia,e,auth.uid(),auth.uid(),'bar_venda_refeita',p_venda,p_motivo,jsonb_build_object('venda_id',p_venda),r,'sucesso');
 RETURN r;
END $function$

-- public.bar_mesa_abrir(p_mesa_id uuid, p_pessoas integer)
CREATE OR REPLACE FUNCTION public.bar_mesa_abrir(p_mesa_id uuid, p_pessoas integer DEFAULT 0)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_mesas') then
    raise exception 'Você não tem permissão para abrir mesas do bar.' using errcode = '42501';
  end if;
  return private.bar_mesa_abrir_interna(p_mesa_id, coalesce(p_pessoas, 0));
end;
$function$

-- public.bar_mesa_adicionar_pessoas(p_mesa_id uuid, p_quantidade integer)
CREATE OR REPLACE FUNCTION public.bar_mesa_adicionar_pessoas(p_mesa_id uuid, p_quantidade integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_mesa    public.bar_mesas%rowtype;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_mesas') then
    raise exception 'Você não tem permissão para alterar pessoas nas mesas do bar.' using errcode = '42501';
  end if;
  if p_quantidade is null or p_quantidade <= 0 then
    raise exception 'A quantidade a adicionar deve ser maior que zero. Para reduzir, peça a correção ao Caixa.';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if v_mesa.status <> 'ocupada' then
    raise exception 'Esta mesa não está ocupada.';
  end if;

  update public.bar_mesas set pessoas_atual = pessoas_atual + p_quantidade
   where id = p_mesa_id and empresa_id = v_empresa;

  insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, tipo, quantidade, criado_por)
  values (v_empresa, p_mesa_id, v_mesa.comanda_atual_id, 'entrada', p_quantidade, auth.uid());

  return v_mesa.pessoas_atual + p_quantidade;
end;
$function$

-- public.bar_mesa_cancelar(p_mesa_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.bar_mesa_cancelar(p_mesa_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa    uuid := private.exigir_empresa_ativa();
  v_motivo     text := btrim(coalesce(p_motivo, ''), E' \t\r\n');
  v_mesa       public.bar_mesas%rowtype;
  v_comanda    public.bar_comandas%rowtype;
  v_pagamentos integer;
  v_validos    integer;
  v_cancelados integer;
begin
perform private.florest_cancelamento_exigir('bar_mesa_cancelar',p_mesa_id);
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;

  if length(v_motivo) < 3 then
    raise exception 'Informe o motivo do cancelamento da mesa (mínimo 3 caracteres).';
  end if;

  -- Mesmo encadeamento de travas de bar_mesa_fechar / bar_pedido_lancar: mesa primeiro, depois comanda.
  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if v_mesa.status <> 'ocupada' or v_mesa.comanda_atual_id is null then
    raise exception 'Esta mesa não está ocupada (talvez já tenha sido cancelada ou fechada).';
  end if;

  select * into v_comanda from public.bar_comandas
   where id = v_mesa.comanda_atual_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda da mesa não encontrada.';
  end if;
  if v_comanda.status <> 'aberta' then
    raise exception 'A comanda desta mesa não está aberta.';
  end if;

  -- 1) Pagamento de qualquer tipo (inclusive já estornado) ou venda ligada à comanda: fora do cancelamento.
  --    Venda nula => nunca houve documento fiscal para esta comanda (a venda é a origem de todo documento).
  select count(*) into v_pagamentos from public.bar_pagamentos
   where comanda_id = v_comanda.id and empresa_id = v_empresa;
  if v_pagamentos > 0 or v_comanda.venda_id is not null then
    raise exception 'Esta mesa já teve pagamento registrado e não pode ser cancelada. Use o estorno do pagamento (permissão própria); se não restar consumo, feche a mesa normalmente.';
  end if;

  -- 2) Consumo válido pendente: o operador precisa cancelar os itens antes (cada cancelamento é auditado e
  --    devolve o estoque do item).
  select count(*) into v_validos from public.bar_pedidos_itens
   where comanda_id = v_comanda.id and empresa_id = v_empresa and estornado = false;
  if v_validos > 0 then
    raise exception 'Esta mesa ainda tem % item(ns) lançado(s) e não cancelado(s). Cancele os itens antes de cancelar a mesa.', v_validos;
  end if;

  select count(*) into v_cancelados from public.bar_pedidos_itens
   where comanda_id = v_comanda.id and empresa_id = v_empresa and estornado = true;

  -- Pessoas: mesma baixa que o fechamento da mesa faz (log de pessoas nunca é apagado).
  if v_mesa.pessoas_atual <> 0 then
    insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, tipo, quantidade, motivo, criado_por)
    values (v_empresa, p_mesa_id, v_comanda.id, 'saida_liberacao', -v_mesa.pessoas_atual,
            'Liberação no cancelamento da mesa (Migration 045).', auth.uid());
  end if;

  update public.bar_comandas
     set status = 'cancelada', fechada_em = now(),
         cancelada_em = now(), cancelada_por = auth.uid(), cancelamento_motivo = v_motivo
   where id = v_comanda.id and empresa_id = v_empresa;

  update public.bar_mesas
     set status = 'livre', comanda_atual_id = null, aberta_em = null, pessoas_atual = 0
   where id = p_mesa_id and empresa_id = v_empresa;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, detalhes, criado_por)
  values (v_empresa, 'mesa_cancelada', p_mesa_id, v_comanda.id,
          jsonb_build_object('motivo', v_motivo, 'itens_cancelados', v_cancelados, 'mesa_numero', v_mesa.numero),
          auth.uid());

  return jsonb_build_object('ok', true, 'mesa_id', p_mesa_id, 'comanda_id', v_comanda.id,
                            'itens_cancelados', v_cancelados);
end;
$function$

-- public.bar_mesa_corrigir_pessoas(p_mesa_id uuid, p_pessoas_total integer, p_motivo text)
CREATE OR REPLACE FUNCTION public.bar_mesa_corrigir_pessoas(p_mesa_id uuid, p_pessoas_total integer, p_motivo text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_mesa    public.bar_mesas%rowtype;
  v_delta   integer;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_corrigir_pessoas') then
    raise exception 'Você não tem permissão para corrigir a quantidade de pessoas nas mesas do bar.' using errcode = '42501';
  end if;
  if p_pessoas_total is null or p_pessoas_total < 0 then
    raise exception 'Quantidade de pessoas inválida.';
  end if;
  if p_motivo is null or length(btrim(p_motivo)) < 3 then
    raise exception 'Informe o motivo da correção (mínimo 3 caracteres).';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if v_mesa.status <> 'ocupada' then
    raise exception 'Esta mesa não está ocupada.';
  end if;

  v_delta := p_pessoas_total - v_mesa.pessoas_atual;
  if v_delta = 0 then
    return v_mesa.pessoas_atual;
  end if;

  update public.bar_mesas set pessoas_atual = p_pessoas_total
   where id = p_mesa_id and empresa_id = v_empresa;

  insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, tipo, quantidade, motivo, criado_por)
  values (v_empresa, p_mesa_id, v_mesa.comanda_atual_id, 'correcao', v_delta, btrim(p_motivo), auth.uid());

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, criado_por, detalhes)
  values (v_empresa, 'pessoas_corrigidas', p_mesa_id, v_mesa.comanda_atual_id, auth.uid(),
          jsonb_build_object('de', v_mesa.pessoas_atual, 'para', p_pessoas_total, 'motivo', btrim(p_motivo)));

  return p_pessoas_total;
end;
$function$

-- public.bar_mesa_fechar(p_mesa_id uuid)
CREATE OR REPLACE FUNCTION public.bar_mesa_fechar(p_mesa_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_mesa    public.bar_mesas%rowtype;
  v_comanda public.bar_comandas%rowtype;
  v_saldo   record;
begin
 PERFORM private.bar_reabertura_guardar((SELECT comanda_atual_id FROM public.bar_mesas WHERE id=p_mesa_id AND empresa_id=v_empresa),v_empresa);
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm_alguma(array['bar_mesas', 'bar_caixa']::text[]) then
    raise exception 'Você não tem permissão para fechar mesas do bar.' using errcode = '42501';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if v_mesa.status <> 'ocupada' or v_mesa.comanda_atual_id is null then
    raise exception 'Esta mesa não está ocupada.';
  end if;

  select * into v_comanda from public.bar_comandas
   where id = v_mesa.comanda_atual_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda da mesa não encontrada.';
  end if;

  IF private.bar_reabertura_guardar(v_comanda.id,v_empresa) THEN PERFORM private.bar_historico_exigir('bar_caixa'); END IF;
  select * into v_saldo from private.bar_comanda_saldo_calcular(v_comanda.id, v_empresa);
  if v_saldo.saldo > 0.01 then
    raise exception 'Existem itens ou saldo não pagos nesta comanda (saldo em aberto: R$ %). Registre o pagamento antes de fechar a mesa.', v_saldo.saldo;
  end if;

  -- Pagamento normal já finaliza a venda antes de chamar este fechamento.
  -- Sem consumo válido, liberar uma mesa vazia não deve fabricar uma venda de valor zero.
  if v_comanda.venda_id is null and exists (
    select 1 from public.bar_pedidos_itens i
     where i.comanda_id = v_comanda.id and i.empresa_id = v_empresa and not i.estornado
  ) then
    perform private.bar_comanda_finalizar_venda(v_comanda.id,v_empresa);
  end if;
  if v_mesa.pessoas_atual <> 0 then
    insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, tipo, quantidade, motivo, criado_por)
    values (v_empresa, p_mesa_id, v_comanda.id, 'saida_liberacao', -v_mesa.pessoas_atual,
            'Liberação automática no fechamento simplificado (Migration 018).', auth.uid());
  end if;

  IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=v_comanda.id AND rr.ativa) THEN PERFORM private.bar_reabertura_sincronizar(v_comanda.id,v_empresa); END IF;
  update public.bar_comandas set status = 'fechada', fechada_em = now()
   where id = v_comanda.id and empresa_id = v_empresa;

  update public.bar_mesas
     set status = 'livre', comanda_atual_id = null, aberta_em = null, pessoas_atual = 0
   where id = p_mesa_id and empresa_id = v_empresa;

  UPDATE private.bar_reaberturas SET ativa=false WHERE empresa_id=v_empresa AND comanda_id=v_comanda.id AND ativa;
  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, criado_por)
  values (v_empresa, 'mesa_fechada', p_mesa_id, v_comanda.id, auth.uid());
end;
$function$

-- public.bar_mesa_juncoes_listar(p_comanda_id uuid)
CREATE OR REPLACE FUNCTION public.bar_mesa_juncoes_listar(p_comanda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_result jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(ARRAY['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa']::text[]) THEN
   RAISE EXCEPTION 'Sem permissão para consultar junções.' USING ERRCODE='42501';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.bar_comandas WHERE empresa_id=v_empresa AND id=p_comanda_id) THEN
   RAISE EXCEPTION 'Comanda não encontrada.';
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('criado_em',e.criado_em,'criado_por',e.criado_por,
 'detalhes',e.detalhes) ORDER BY e.criado_em),'[]'::jsonb) INTO v_result
 FROM public.bar_eventos e WHERE e.empresa_id=v_empresa AND e.comanda_id=p_comanda_id AND e.tipo='mesas_juntadas';
 RETURN v_result;
END;
$function$

-- public.bar_mesa_transferir(p_mesa_origem_id uuid, p_mesa_destino_numero integer)
CREATE OR REPLACE FUNCTION public.bar_mesa_transferir(p_mesa_origem_id uuid, p_mesa_destino_numero integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_empresa uuid := private.exigir_empresa_ativa();
 v_origem public.bar_mesas%ROWTYPE;
 v_destino public.bar_mesas%ROWTYPE;
 v_comanda public.bar_comandas%ROWTYPE;
 v_destino_id uuid;
 v_lock record;
 v_pedidos integer;
BEGIN
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=v_empresa AND mesa_id=p_mesa_origem_id AND ativa) THEN RAISE EXCEPTION 'Conta reaberta deve permanecer na mesa original.'; END IF;
 IF NOT private.empresa_tem_modulo('bar') THEN
   RAISE EXCEPTION 'Módulo Bar indisponível.' USING ERRCODE='42501';
 END IF;
 IF NOT private.perm_alguma(ARRAY['bar_mesas','bar_caixa']::text[]) THEN
   RAISE EXCEPTION 'Sem permissão para transferir mesas.' USING ERRCODE='42501';
 END IF;
 IF p_mesa_origem_id IS NULL OR p_mesa_destino_numero IS NULL OR p_mesa_destino_numero <= 0 THEN
   RAISE EXCEPTION 'Informe uma mesa de destino válida.';
 END IF;
 SELECT id INTO v_destino_id FROM public.bar_mesas
 WHERE empresa_id=v_empresa AND numero=p_mesa_destino_numero;
 IF v_destino_id IS NULL THEN RAISE EXCEPTION 'Mesa de destino não encontrada.'; END IF;
 IF v_destino_id=p_mesa_origem_id THEN RAISE EXCEPTION 'Origem e destino são a mesma mesa.'; END IF;
 -- Trava as duas mesas em ordem estável para evitar concorrência e deadlock.
 FOR v_lock IN SELECT id FROM public.bar_mesas
    WHERE empresa_id=v_empresa AND id IN (p_mesa_origem_id,v_destino_id)
    ORDER BY id FOR UPDATE LOOP
   NULL;
 END LOOP;
 SELECT * INTO v_origem FROM public.bar_mesas WHERE id=p_mesa_origem_id AND empresa_id=v_empresa;
 SELECT * INTO v_destino FROM public.bar_mesas WHERE id=v_destino_id AND empresa_id=v_empresa;
 IF v_origem.status <> 'ocupada' OR v_origem.comanda_atual_id IS NULL THEN
   RAISE EXCEPTION 'A mesa de origem precisa estar ocupada com comanda aberta.';
 END IF;
 IF v_destino.status <> 'livre' OR v_destino.comanda_atual_id IS NOT NULL THEN
   RAISE EXCEPTION 'A mesa de destino está ocupada ou indisponível.';
 END IF;
 SELECT * INTO v_comanda FROM public.bar_comandas
 WHERE id=v_origem.comanda_atual_id AND empresa_id=v_empresa FOR UPDATE;
 IF NOT FOUND OR v_comanda.status <> 'aberta' OR v_comanda.mesa_id <> v_origem.id THEN
   RAISE EXCEPTION 'Comanda inconsistente ou já encerrada. Transferência bloqueada.';
 END IF;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=v_comanda.id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta deve permanecer na mesa original.'; END IF;
 -- O pedido mantém id/comanda/idempotência; muda apenas a mesa atual de atendimento.
 UPDATE public.bar_pedidos SET mesa_id=v_destino.id
 WHERE empresa_id=v_empresa AND comanda_id=v_comanda.id AND mesa_id=v_origem.id;
 GET DIAGNOSTICS v_pedidos = ROW_COUNT;
 UPDATE public.bar_comandas SET mesa_id=v_destino.id WHERE empresa_id=v_empresa AND id=v_comanda.id;
 UPDATE public.bar_mesas SET status='ocupada', comanda_atual_id=v_comanda.id,
   pessoas_atual=v_origem.pessoas_atual, aberta_em=COALESCE(v_origem.aberta_em,now())
 WHERE id=v_destino.id AND empresa_id=v_empresa;
 UPDATE public.bar_mesas SET status='livre', comanda_atual_id=NULL,
   pessoas_atual=0, aberta_em=NULL
 WHERE id=v_origem.id AND empresa_id=v_empresa;
 INSERT INTO public.bar_eventos (empresa_id,tipo,mesa_id,comanda_id,criado_por,detalhes)
 VALUES (v_empresa,'mesa_transferida',v_destino.id,v_comanda.id,auth.uid(),
 jsonb_build_object('origem_id',v_origem.id,'origem_numero',v_origem.numero,
                    'destino_id',v_destino.id,'destino_numero',v_destino.numero,
                    'pedidos_atualizados',v_pedidos));
 RETURN jsonb_build_object('sucesso',true,'mesa_origem',v_origem.numero,
     'mesa_destino',v_destino.numero,'comanda_id',v_comanda.id);
END;
$function$

-- public.bar_mesas_juntar(p_mesa_origem_id uuid, p_mesa_destino_numero integer)
CREATE OR REPLACE FUNCTION public.bar_mesas_juntar(p_mesa_origem_id uuid, p_mesa_destino_numero integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 v_empresa uuid := private.exigir_empresa_ativa();
 v_destino_id uuid; v_origem public.bar_mesas%ROWTYPE; v_destino public.bar_mesas%ROWTYPE;
 v_co public.bar_comandas%ROWTYPE; v_cd public.bar_comandas%ROWTYPE;
 v_lock record; v_saldo_o record; v_saldo_d record; v_saldo_f record;
 v_itens jsonb; v_pagamentos jsonb; v_qtd integer;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(ARRAY['bar_mesas','bar_caixa']::text[]) THEN
   RAISE EXCEPTION 'Sem permissão para juntar mesas do Bar.' USING ERRCODE='42501';
 END IF;
 IF p_mesa_origem_id IS NULL OR p_mesa_destino_numero IS NULL OR p_mesa_destino_numero<=0 THEN
   RAISE EXCEPTION 'Informe as mesas de origem e destino.';
 END IF;
 SELECT id INTO v_destino_id FROM public.bar_mesas WHERE empresa_id=v_empresa AND numero=p_mesa_destino_numero;
 IF v_destino_id IS NULL OR v_destino_id=p_mesa_origem_id THEN
   RAISE EXCEPTION 'Escolha uma mesa de destino diferente e existente.';
 END IF;
 FOR v_lock IN SELECT id FROM public.bar_mesas WHERE empresa_id=v_empresa AND id IN (p_mesa_origem_id,v_destino_id) ORDER BY id FOR UPDATE LOOP NULL; END LOOP;
 SELECT * INTO v_origem FROM public.bar_mesas WHERE empresa_id=v_empresa AND id=p_mesa_origem_id;
 SELECT * INTO v_destino FROM public.bar_mesas WHERE empresa_id=v_empresa AND id=v_destino_id;
 IF v_origem.status IS DISTINCT FROM 'ocupada' OR v_destino.status IS DISTINCT FROM 'ocupada'
 OR v_origem.comanda_atual_id IS NULL OR v_destino.comanda_atual_id IS NULL THEN
   RAISE EXCEPTION 'Para juntar, as duas mesas precisam estar ocupadas com comandas abertas.';
 END IF;
 FOR v_lock IN SELECT id FROM public.bar_comandas WHERE empresa_id=v_empresa AND id IN (v_origem.comanda_atual_id,v_destino.comanda_atual_id) ORDER BY id FOR UPDATE LOOP NULL; END LOOP;
 SELECT * INTO v_co FROM public.bar_comandas WHERE id=v_origem.comanda_atual_id AND empresa_id=v_empresa;
 SELECT * INTO v_cd FROM public.bar_comandas WHERE id=v_destino.comanda_atual_id AND empresa_id=v_empresa;
 IF v_co.status IS DISTINCT FROM 'aberta' OR v_cd.status IS DISTINCT FROM 'aberta'
 OR v_co.mesa_id IS DISTINCT FROM v_origem.id OR v_cd.mesa_id IS DISTINCT FROM v_destino.id
 OR v_co.venda_id IS NOT NULL OR v_cd.venda_id IS NOT NULL THEN
   RAISE EXCEPTION 'Comanda inconsistente, encerrada ou com venda vinculada. Junção bloqueada.';
 END IF;
 IF EXISTS (SELECT 1 FROM public.bar_pedidos_itens WHERE empresa_id=v_empresa AND comanda_id=v_co.id AND item_venda_id IS NOT NULL)
 OR EXISTS (SELECT 1 FROM public.bar_pagamentos WHERE empresa_id=v_empresa AND comanda_id=v_co.id AND venda_id IS NOT NULL) THEN
   RAISE EXCEPTION 'A mesa de origem possui itens ou pagamentos vinculados a uma venda. Junção bloqueada.';
 END IF;
 SELECT * INTO v_saldo_o FROM private.bar_comanda_saldo_calcular(v_co.id,v_empresa);
 SELECT * INTO v_saldo_d FROM private.bar_comanda_saldo_calcular(v_cd.id,v_empresa);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'pedido_id',pedido_id,'produto_id',produto_id)), '[]'::jsonb)
 INTO v_itens FROM public.bar_pedidos_itens WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'total',total,'estornado',estornado,'criado_em',criado_em)), '[]'::jsonb)
 INTO v_pagamentos FROM public.bar_pagamentos WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_pedidos SET comanda_id=v_cd.id,mesa_id=v_destino.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 GET DIAGNOSTICS v_qtd = ROW_COUNT;
 UPDATE public.bar_pedidos_itens SET comanda_id=v_cd.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_pagamentos SET comanda_id=v_cd.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_comandas SET desconto=coalesce(desconto,0)+coalesce(v_co.desconto,0),
 acrescimo=coalesce(acrescimo,0)+coalesce(v_co.acrescimo,0),
 taxa_servico=coalesce(taxa_servico,0)+coalesce(v_co.taxa_servico,0)
 WHERE empresa_id=v_empresa AND id=v_cd.id;
 SELECT * INTO v_saldo_f FROM private.bar_comanda_saldo_calcular(v_cd.id,v_empresa);
 IF abs(v_saldo_f.saldo-(v_saldo_o.saldo+v_saldo_d.saldo))>0.01
 OR abs(v_saldo_f.total_pago-(v_saldo_o.total_pago+v_saldo_d.total_pago))>0.01
 OR abs(v_saldo_f.total_itens_consumido-(v_saldo_o.total_itens_consumido+v_saldo_d.total_itens_consumido))>0.01 THEN
   RAISE EXCEPTION 'Conferência financeira da junção falhou; nenhuma alteração será aplicada.';
 END IF;
 UPDATE public.bar_comandas SET status='fechada',fechada_em=now() WHERE empresa_id=v_empresa AND id=v_co.id;
 UPDATE public.bar_mesas SET pessoas_atual=coalesce(v_destino.pessoas_atual,0)+coalesce(v_origem.pessoas_atual,0)
 WHERE empresa_id=v_empresa AND id=v_destino.id;
 UPDATE public.bar_mesas SET status='livre',comanda_atual_id=NULL,pessoas_atual=0,aberta_em=NULL
 WHERE empresa_id=v_empresa AND id=v_origem.id;
 -- Preserva a origem original mesmo quando uma mesa já incorporou outra anteriormente.
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,criado_em,detalhes)
 SELECT v_empresa,'mesas_juntadas',v_destino.id,v_cd.id,e.referencia_id,e.criado_por,e.criado_em,e.detalhes
 FROM public.bar_eventos e WHERE e.empresa_id=v_empresa AND e.comanda_id=v_co.id AND e.tipo='mesas_juntadas';
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,detalhes)
 VALUES(v_empresa,'mesas_juntadas',v_destino.id,v_cd.id,v_co.id,auth.uid(),
 jsonb_build_object('origem_id',v_origem.id,'origem_numero',v_origem.numero,
 'origem_comanda_id',v_co.id,'destino_id',v_destino.id,'destino_numero',v_destino.numero,
 'destino_comanda_id',v_cd.id,'itens',v_itens,'pagamentos',v_pagamentos,
 'total_consumido_origem',v_saldo_o.total_itens_consumido,'total_pago_origem',v_saldo_o.total_pago,
 'saldo_origem',v_saldo_o.saldo,'pedidos_transferidos',v_qtd));
 RETURN jsonb_build_object('sucesso',true,'origem',v_origem.numero,'destino',v_destino.numero,
 'comanda_id',v_cd.id,'saldo_restante',v_saldo_f.saldo);
END;
$function$

-- public.bar_pagamento_estornar(p_pagamento_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.bar_pagamento_estornar(p_pagamento_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa       uuid := private.exigir_empresa_ativa();
  v_pagamento     public.bar_pagamentos%rowtype;
  v_venda         public.vendas%rowtype;
  v_comanda       public.bar_comandas%rowtype;
  v_mesa          public.bar_mesas%rowtype;
  v_doc           record;
  v_estilo_antigo boolean;
  v_mesa_ainda_e_desta_comanda boolean;
begin
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=(SELECT comanda_id FROM public.bar_pagamentos WHERE id=p_pagamento_id AND empresa_id=v_empresa) AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: use o estorno individual com confirmação integral na mesa.'; END IF;
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_estornar_pagamento') then
    raise exception 'Você não tem permissão para estornar pagamentos do bar.' using errcode = '42501';
  end if;
  if p_motivo is null or length(btrim(p_motivo)) < 3 then
    raise exception 'Informe o motivo do estorno (mínimo 3 caracteres).';
  end if;

  PERFORM private.bar_travar_mesa_da_comanda((SELECT comanda_id FROM public.bar_pagamentos WHERE id=p_pagamento_id AND empresa_id=v_empresa),v_empresa);
  select * into v_pagamento from public.bar_pagamentos
   where id = p_pagamento_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Pagamento não encontrado.';
  end if;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=v_pagamento.comanda_id AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: use o estorno individual na mesa.'; END IF;
  if v_pagamento.estornado then
    raise exception 'Este pagamento já foi estornado.';
  end if;

  -- Migration 018 (Revisão 2): um pagamento estilo novo pode ainda não ter venda_id (a venda só
  -- é criada quando o saldo chega a zero) — nesse caso não existe documento fiscal nem
  -- itens_venda para checar/reverter, então os blocos abaixo são pulados com segurança.
  if v_pagamento.venda_id is not null then
    select tipo_documento, status, numero into v_doc
      from public.documentos_fiscais
     where venda_id = v_pagamento.venda_id and status in ('processando', 'autorizada')
     limit 1;
    if found then
      raise exception 'Existe um documento fiscal % (status: %, número: %) para a venda desta conta. Trate o cancelamento/substituição fiscal primeiro — o estorno do pagamento do bar foi bloqueado para não ficar inconsistente com o Fiscal.',
        v_doc.tipo_documento, v_doc.status, coalesce(v_doc.numero, '—');
    end if;

    select * into v_venda from public.vendas
     where id = v_pagamento.venda_id and empresa_id = v_empresa
       for update;
    if not found then
      raise exception 'A venda associada a este pagamento não foi encontrada.';
    end if;
    if v_venda.cancelada_em is not null then
      raise exception 'Esta venda já foi cancelada por completo — não é possível estornar pagamentos individuais dela.';
    end if;
  end if;

  v_estilo_antigo := exists (
    select 1 from public.bar_pedidos_itens
     where pagamento_id = p_pagamento_id and empresa_id = v_empresa
  );

  update public.bar_pagamentos
     set estornado = true, estornado_em = now(), estornado_por = auth.uid(), estorno_motivo = btrim(p_motivo)
   where id = p_pagamento_id and empresa_id = v_empresa;

  if v_estilo_antigo then
    -- Comportamento ORIGINAL da Migration 016 (Revisão 3), inalterado: decrementa a venda pelo
    -- valor exato deste pagamento e remove só os itens_venda que ELE gerou.
    update public.vendas set total = total - v_pagamento.total
     where id = v_pagamento.venda_id and empresa_id = v_empresa;

    delete from public.itens_venda iv
     using public.bar_pedidos_itens bpi
     where bpi.pagamento_id = p_pagamento_id
       and bpi.empresa_id = v_empresa
       and bpi.item_venda_id = iv.id
       and iv.empresa_id = v_empresa;
  end if;
  -- Pagamento estilo novo: NUNCA tocou item nem venda ao ser registrado, então estornar também
  -- não toca — só a flag `estornado` acima, que já faz o saldo (private.bar_comanda_saldo_calcular)
  -- recalcular sozinho, na hora, um saldo em aberto maior. vendas.total (quando já existe)
  -- permanece exatamente o mesmo, como pedido explicitamente pelo usuário.

  if v_pagamento.venda_id is not null then
    perform private.bar_venda_recalcular_forma_pagamento(v_pagamento.venda_id, v_empresa);
  end if;

  select * into v_comanda from public.bar_comandas
   where id = v_pagamento.comanda_id and empresa_id = v_empresa
     for update;
  select * into v_mesa from public.bar_mesas
   where id = v_comanda.mesa_id and empresa_id = v_empresa
     for update;

  -- Condição de reabertura — corrigida na primeira versão desta migration, preservada sem
  -- nenhuma mudança: reabre quando a mesa ainda está nesta comanda OU quando a mesa está livre e
  -- nenhuma OUTRA comanda foi criada para ela desde que esta fechou. Nunca reabre por cima de um
  -- atendimento novo já em andamento.
  v_mesa_ainda_e_desta_comanda := (
    v_mesa.comanda_atual_id = v_comanda.id
  ) or (
    v_mesa.status = 'livre' and v_mesa.comanda_atual_id is null
    and not exists (
      select 1 from public.bar_comandas c2
       where c2.mesa_id = v_comanda.mesa_id and c2.empresa_id = v_empresa
         and c2.id <> v_comanda.id
         and c2.criado_em > v_comanda.fechada_em
    )
  );

  if v_mesa_ainda_e_desta_comanda then
    if v_estilo_antigo then
      update public.bar_pedidos_itens
         set pagamento_id = null
       where pagamento_id = p_pagamento_id and empresa_id = v_empresa;
    end if;

    if v_pagamento.pessoas_liberadas > 0 then
      update public.bar_mesas set pessoas_atual = pessoas_atual + v_pagamento.pessoas_liberadas
       where id = v_mesa.id and empresa_id = v_empresa;
      insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, pagamento_id, tipo, quantidade, motivo, criado_por)
      values (v_empresa, v_mesa.id, v_comanda.id, p_pagamento_id, 'correcao', v_pagamento.pessoas_liberadas,
              'Estorno do pagamento: ' || btrim(p_motivo), auth.uid());
    end if;

    if v_comanda.status = 'fechada' then
      update public.bar_comandas set status = 'aberta', fechada_em = null
       where id = v_comanda.id and empresa_id = v_empresa;
      update public.bar_mesas set status = 'ocupada', comanda_atual_id = v_comanda.id,
             aberta_em = coalesce(aberta_em, now())
       where id = v_mesa.id and empresa_id = v_empresa and status <> 'ocupada';
    end if;
  end if;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, referencia_id, detalhes, criado_por)
  values (v_empresa, 'pagamento_estornado', v_comanda.mesa_id, v_pagamento.comanda_id, p_pagamento_id,
          jsonb_build_object(
            'motivo', btrim(p_motivo),
            'venda_id', v_pagamento.venda_id,
            'valor_estornado', v_pagamento.total,
            'estilo', case when v_estilo_antigo then 'itens' else 'valor_monetario' end,
            'itens_reabertos', v_mesa_ainda_e_desta_comanda and v_estilo_antigo,
            'mesa_reaproveitada_por_outro_atendimento', not v_mesa_ainda_e_desta_comanda
          ), auth.uid());
end;
$function$

-- public.bar_pedido_enviar(p_comanda_id uuid, p_itens jsonb, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.bar_pedido_enviar(p_comanda_id uuid, p_itens jsonb, p_idempotencia uuid)
 RETURNS TABLE(pedido_id uuid, itens_criados integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_comanda     public.bar_comandas%rowtype;
  v_sem_estoque boolean;
  v_existente   uuid;
  v_pedido      uuid;
  v_item_id     uuid;
  v_invalido    boolean;
  v_qtd_itens   integer := 0;
  r             record;
  v_nome        text;
  v_estoque     numeric;
  v_itens private.bar_itens_pedido_linha[];
  v_escolhas private.bar_escolha_pedido_linha[] := ARRAY[]::private.bar_escolha_pedido_linha[];
  v_baixas private.bar_baixa_pedido_linha[];
begin
 PERFORM private.bar_reabertura_guardar(p_comanda_id,v_empresa);
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_pedidos') then
    raise exception 'Você não tem permissão para lançar pedidos no bar.' using errcode = '42501';
  end if;
  if p_idempotencia is null then
    raise exception 'Falha interna: identificador de envio (idempotência) é obrigatório.';
  end if;

  -- Reenvio idempotente (duplo clique / retry de rede): devolve o pedido já criado, sem tocar em
  -- estoque de novo — trava de BANCO (UNIQUE empresa_id,idempotencia_key), igual à Migration 016.
  select id into v_existente from public.bar_pedidos
   where empresa_id = v_empresa and idempotencia_key = p_idempotencia;
  if v_existente is not null then
    pedido_id := v_existente;
    select count(*) into v_qtd_itens from public.bar_pedidos_itens bpi where bpi.pedido_id = v_existente;
    itens_criados := v_qtd_itens;
    return next;
    return;
  end if;

  PERFORM private.bar_travar_mesa_da_comanda(p_comanda_id,v_empresa);
  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  SELECT id INTO v_existente FROM public.bar_pedidos WHERE empresa_id=v_empresa AND idempotencia_key=p_idempotencia;
  IF v_existente IS NOT NULL THEN
    pedido_id:=v_existente;
    SELECT count(*) INTO itens_criados FROM public.bar_pedidos_itens i WHERE i.pedido_id=v_existente AND i.empresa_id=v_empresa;
    RETURN NEXT; RETURN;
  END IF;
  if v_comanda.status <> 'aberta' then
    raise exception 'Esta comanda não está aberta para receber pedidos.';
  end if;

 PERFORM private.bar_reabertura_guardar(p_comanda_id,v_empresa);
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'O pedido precisa ter pelo menos um item.';
  end if;
  if jsonb_array_length(p_itens) > 200 then
    raise exception 'Itens demais em um único pedido (máximo 200).';
  end if;

  begin
    select exists (
      select 1 from jsonb_to_recordset(p_itens) as x(bar_produto_id uuid, quantidade numeric, observacao text, escolhas jsonb)
       where x.bar_produto_id is null or x.quantidade is null or x.quantidade <= 0
    ) into v_invalido;
  exception when others then
    v_invalido := true;
  end;
  if v_invalido then
    raise exception 'Item do pedido inválido (produto do cardápio e quantidade maior que zero são obrigatórios).';
  end if;

  select coalesce((select c.permitir_venda_sem_estoque from public.configuracoes_empresa c where c.empresa_id = v_empresa), false)
    into v_sem_estoque;

  -- Itens recebidos, na ordem enviada, já com o "instantâneo" do cardápio (preço/destino/produto
  -- núcleo) — e marcados se usam o modelo NOVO de grupos (usa_grupos = tem ao menos 1 grupo
  -- cadastrado para aquele bar_produto). Um composto sem nenhum grupo cadastrado continua sendo o
  -- modelo antigo (componentes), tratado exatamente como na Migration 016.
  SELECT coalesce(array_agg(ROW(t.*)::private.bar_itens_pedido_linha),ARRAY[]::private.bar_itens_pedido_linha[])
  INTO v_itens FROM (
  select x.ordem, x.bar_produto_id, round(x.quantidade, 4) as quantidade,
         nullif(btrim(coalesce(x.observacao, '')), '') as observacao, x.escolhas,
         bp.produto_id, bp.tipo, bp.destino_operacional, bp.ativo_cardapio,
         p.preco_venda, p.nome as produto_nome,
         exists (select 1 from public.bar_produto_grupos g where g.bar_produto_id = bp.id and g.empresa_id = v_empresa) as usa_grupos
    from rows from (jsonb_to_recordset(p_itens) as (bar_produto_id uuid, quantidade numeric, observacao text, escolhas jsonb))
         with ordinality as x(bar_produto_id, quantidade, observacao, escolhas, ordem)
    left join public.bar_produtos bp on bp.id = x.bar_produto_id and bp.empresa_id = v_empresa
    left join public.produtos p on p.id = bp.produto_id and p.empresa_id = v_empresa) t;

  if exists (select 1 from unnest(v_itens) where produto_id is null) then
    raise exception 'Um ou mais itens do pedido não correspondem a produtos do cardápio do bar desta empresa.';
  end if;
  perform private.produtos_exigir_ativos(v_empresa, (select array_agg(ip.produto_id) from unnest(v_itens) ip));   -- [046:bar_enviar_item]
  if exists (select 1 from unnest(v_itens) where ativo_cardapio = false) then
    raise exception 'Um ou mais itens do pedido estão desativados no cardápio do bar.';
  end if;

  -- Valida e resolve as ESCOLHAS de cada item composto do modelo novo (requisitos #4/#5/#6):
  -- confere que a quantidade de escolhas bate com o configurado por grupo, que cada produto
  -- escolhido é opção válida daquele grupo, e BLOQUEIA o pedido inteiro se qualquer produto físico
  -- escolhido ainda estiver com destino "Não definido" (nunca lança "escondido" no destino errado).


  for r in select * from unnest(v_itens) where tipo = 'composto' and usa_grupos loop
    if r.escolhas is null or jsonb_typeof(r.escolhas) <> 'array' or jsonb_array_length(r.escolhas) = 0 then
      raise exception 'O item "%" é um produto composto e precisa das escolhas obrigatórias (ex.: qual espeto, qual refrigerante).', r.produto_nome;
    end if;

    if exists (
      select 1
        from public.bar_produto_grupos g
       where g.bar_produto_id = r.bar_produto_id and g.empresa_id = v_empresa
         and g.quantidade_escolhas <> (
               select count(*) from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
                where e.grupo_id = g.id
             )
    ) then
      raise exception 'O item "%" não tem a quantidade correta de escolhas em um ou mais grupos (grupos: %).', r.produto_nome,
        (select string_agg(g2.nome, ', ') from public.bar_produto_grupos g2 where g2.bar_produto_id = r.bar_produto_id and g2.empresa_id = v_empresa);
    end if;

    if exists (
      select 1 from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
       where not exists (
               select 1 from public.bar_produto_grupos g where g.id = e.grupo_id and g.bar_produto_id = r.bar_produto_id and g.empresa_id = v_empresa
             )
          or not exists (
               select 1 from public.bar_produto_grupo_opcoes o
                where o.grupo_id = e.grupo_id and o.produto_id = e.produto_id and o.empresa_id = v_empresa
             )
    ) then
      raise exception 'O item "%" tem uma escolha inválida (grupo ou produto não configurado para este item).', r.produto_nome;
    end if;

    if exists (
      select 1
        from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
        join public.bar_produtos bpe on bpe.produto_id = e.produto_id and bpe.empresa_id = v_empresa
       where bpe.destino_operacional = 'sem_destino'
    ) then
      raise exception 'O item "%" tem uma escolha cujo produto físico ainda está com destino "Não definido". Configure o destino (Bar ou Cozinha) desse produto em Destino dos Produtos antes de lançar o pedido.', r.produto_nome;
    end if;

    SELECT v_escolhas || coalesce(array_agg(ROW(t.*)::private.bar_escolha_pedido_linha),ARRAY[]::private.bar_escolha_pedido_linha[])
    INTO v_escolhas FROM (SELECT r.ordem, e.grupo_id, g.nome, e.produto_id, pr.nome, bpe.destino_operacional,
           (r.quantidade * count(*))::numeric(12,4) as quantidade
      from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
      join public.bar_produto_grupos g on g.id = e.grupo_id and g.empresa_id = v_empresa
      join public.produtos pr on pr.id = e.produto_id and pr.empresa_id = v_empresa
      join public.bar_produtos bpe on bpe.produto_id = e.produto_id and bpe.empresa_id = v_empresa
     group by r.ordem, e.grupo_id, e.produto_id, g.nome, pr.nome, bpe.destino_operacional) t;
  end loop;

  -- Baixa de estoque POR ITEM: simples (o próprio produto); composto modelo ANTIGO (componentes
  -- marcados baixar_estoque, idêntico à Migration 016); composto modelo NOVO (exatamente os
  -- produtos físicos escolhidos, já resolvidos acima em unnest(v_escolhas)).
  SELECT coalesce(array_agg(ROW(t.*)::private.bar_baixa_pedido_linha),ARRAY[]::private.bar_baixa_pedido_linha[])
  INTO v_baixas FROM (
  select ip.ordem, ip.produto_id as produto_baixa_id, ip.quantidade as quantidade
    from unnest(v_itens) ip
   where ip.tipo = 'simples'
  union all
  select ip.ordem, c.componente_produto_id as produto_baixa_id, (ip.quantidade * c.quantidade)::numeric as quantidade
    from unnest(v_itens) ip
    join public.bar_produtos_componentes c on c.bar_produto_id = ip.bar_produto_id and c.empresa_id = v_empresa
   where ip.tipo = 'composto' and ip.usa_grupos = false and c.baixar_estoque = true
  union all
  select e.ordem, e.produto_id as produto_baixa_id, e.quantidade
    from unnest(v_escolhas) e) t;

  -- Trava e baixa o estoque núcleo, um produto por vez, em ordem fixa (evita deadlock), pelo TOTAL
  -- agregado deste pedido — mesmo padrão de public.registrar_venda e da Migration 016.
  for r in
    select produto_baixa_id as produto_id, sum(quantidade) as qtd
      from unnest(v_baixas)
     group by produto_baixa_id
     order by produto_baixa_id
  loop
    select p.nome, p.quantidade_estoque into v_nome, v_estoque
      from public.produtos p
     where p.id = r.produto_id and p.empresa_id = v_empresa
       for update;
    if not found then
      raise exception 'Produto do núcleo não encontrado para baixa de estoque.';
    end if;
    perform private.produto_exigir_ativo(v_empresa, r.produto_id);   -- [046:bar_enviar_baixa]
    if v_estoque < r.qtd and not v_sem_estoque then
      raise exception 'Estoque insuficiente para "%": disponível %, necessário %.', v_nome, v_estoque, r.qtd;
    end if;
    update public.produtos set quantidade_estoque = quantidade_estoque - r.qtd
     where id = r.produto_id and empresa_id = v_empresa;
  end loop;

  insert into public.bar_pedidos (empresa_id, comanda_id, mesa_id, idempotencia_key, criado_por)
  values (v_empresa, p_comanda_id, v_comanda.mesa_id, p_idempotencia, auth.uid())
  returning id into v_pedido;

  -- Insere cada item e, na sequência, sua baixa detalhada (para estorno exato depois) e, quando é
  -- um composto do modelo novo, o snapshot das escolhas (para o Bar/Cozinha e o Relatório B). O
  -- item comercial de um composto do modelo novo é gravado com destino_operacional='sem_destino'
  -- (ele mesmo nunca é roteado ao Bar/Cozinha — quem é roteado são as escolhas, uma por destino).
  for r in select * from unnest(v_itens) order by ordem loop
    insert into public.bar_pedidos_itens
      (empresa_id, pedido_id, comanda_id, bar_produto_id, produto_id, quantidade, preco_unitario, destino_operacional, observacao)
    values
      (v_empresa, v_pedido, p_comanda_id, r.bar_produto_id, r.produto_id, r.quantidade,
       round(r.preco_venda, 2),
       case when r.tipo = 'composto' and r.usa_grupos then 'sem_destino' else r.destino_operacional end,
       r.observacao)
    returning id into v_item_id;

    insert into public.bar_pedidos_itens_baixas (empresa_id, pedido_item_id, produto_id, quantidade)
    select v_empresa, v_item_id, b.produto_baixa_id, b.quantidade
      from unnest(v_baixas) b
     where b.ordem = r.ordem;

    if r.tipo = 'composto' and r.usa_grupos then
      insert into public.bar_pedidos_itens_escolhas
        (empresa_id, pedido_item_id, grupo_id, grupo_nome, produto_id, produto_nome, destino_operacional, quantidade)
      select v_empresa, v_item_id, e.grupo_id, e.grupo_nome, e.produto_id, e.produto_nome, e.destino_operacional, e.quantidade
        from unnest(v_escolhas) e
       where e.ordem = r.ordem;
    end if;

    v_qtd_itens := v_qtd_itens + 1;
  end loop;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, referencia_id, detalhes, criado_por)
  values (v_empresa, 'pedido_enviado', v_comanda.mesa_id, p_comanda_id, v_pedido, jsonb_build_object('itens', v_qtd_itens), auth.uid());

  IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=p_comanda_id AND rr.ativa) THEN PERFORM private.bar_reabertura_sincronizar(p_comanda_id,v_empresa); END IF;
  pedido_id := v_pedido;
  itens_criados := v_qtd_itens;
  return next;
end;
$function$

-- public.bar_pedido_item_cancelar(p_item_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.bar_pedido_item_cancelar(p_item_id uuid, p_motivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_item    public.bar_pedidos_itens%rowtype;
  v_mesa_id uuid;
  v_comanda_id uuid;
  v_mesa public.bar_mesas%rowtype;
  v_comanda public.bar_comandas%rowtype;
  r         record;
  v_saldo   record;
begin
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas rr WHERE rr.empresa_id=v_empresa AND rr.comanda_id=(SELECT comanda_id FROM public.bar_pedidos_itens WHERE id=p_item_id AND empresa_id=v_empresa) AND rr.ativa) THEN RAISE EXCEPTION 'Conta reaberta: use Editar quantidade / cancelar na mesa, com auditoria e idempotência.'; END IF;
perform private.florest_cancelamento_exigir('bar_item_cancelar',p_item_id);
if exists(select 1 from public.bar_pedidos_itens i join public.bar_comandas c on c.id=i.comanda_id and c.empresa_id=i.empresa_id join public.documentos_fiscais d on d.venda_id=c.venda_id and d.empresa_id=c.empresa_id where i.id=p_item_id and i.empresa_id=private.exigir_empresa_ativa() and d.status in ('processando','autorizada')) then raise exception 'Documento fiscal impede cancelamento operacional. Utilize o procedimento fiscal separado.'; end if;
if exists(select 1 from public.bar_pedidos_itens where id=p_item_id and empresa_id=private.exigir_empresa_ativa() and item_venda_id is not null) then raise exception 'Item já consolidado em venda. Requer procedimento administrativo separado.'; end if;
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;

  if p_motivo is null or length(btrim(p_motivo)) < 3 then
    raise exception 'Informe o motivo do cancelamento (mínimo 3 caracteres).';
  end if;

  -- Travas na ordem mesa -> comanda -> item, igual ao fechamento e ao lançamento.
  -- A leitura inicial identifica a mesa, mas a validade é rechecada sob as travas.
  select i.comanda_id, c.mesa_id into v_comanda_id, v_mesa_id
    from public.bar_pedidos_itens i
    join public.bar_comandas c on c.id = i.comanda_id and c.empresa_id = i.empresa_id
   where i.id = p_item_id and i.empresa_id = v_empresa;
  if not found then
    raise exception 'Item de pedido não encontrado.';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = v_mesa_id and empresa_id = v_empresa for update;
  if not found or v_mesa.status <> 'ocupada' or v_mesa.comanda_atual_id is distinct from v_comanda_id then
    raise exception 'Mesa não está ocupada com esta comanda.';
  end if;

  select * into v_comanda from public.bar_comandas
   where id = v_comanda_id and empresa_id = v_empresa for update;
  if not found or v_comanda.status <> 'aberta' then
    raise exception 'Esta comanda não está aberta.';
  end if;

  select * into v_item from public.bar_pedidos_itens
   where id = p_item_id and empresa_id = v_empresa and comanda_id = v_comanda_id
     for update;
  if not found then
    raise exception 'Item de pedido não encontrado.';
  end if;
  if v_item.estornado then
    raise exception 'Este item já foi cancelado.';
  end if;

  -- Migration 018 (Revisão 2): item vinculado a um pagamento ESTILO ANTIGO continua bloqueado
  -- aqui, exatamente como a Migration 016 sempre fez — desfazer isso exigiria reverter
  -- itens_venda/vendas.total já assentados; o caminho seguro continua sendo estornar o pagamento
  -- primeiro (public.bar_pagamento_estornar). Um item nunca vinculado a pagamento nenhum (o caso
  -- normal do novo modelo monetário) passa a poder ser cancelado mesmo após já ter havido
  -- pagamento parcial — protegido, em vez disso, pela trava financeira ao final desta função.
  if v_item.pagamento_id is not null then
    raise exception 'Este item já foi incluído em um pagamento e não pode mais ser cancelado. Estorne o pagamento primeiro.';
  end if;


  for r in
    select produto_id, quantidade from public.bar_pedidos_itens_baixas
     where pedido_item_id = p_item_id and empresa_id = v_empresa and estornada = false
     order by produto_id
  loop
    update public.produtos set quantidade_estoque = quantidade_estoque + r.quantidade
     where id = r.produto_id and empresa_id = v_empresa;
    if not found then
      raise exception 'Produto do núcleo não encontrado ao devolver estoque.';
    end if;
  end loop;

  update public.bar_pedidos_itens_baixas
     set estornada = true
   where pedido_item_id = p_item_id and empresa_id = v_empresa and estornada = false;

  update public.bar_pedidos_itens
     set estornado = true, estornado_em = now(), estornado_por = auth.uid(), estorno_motivo = btrim(p_motivo)
   where id = p_item_id and empresa_id = v_empresa;

  -- TRAVA FINANCEIRA (Migration 018, pedida explicitamente pelo usuário): recalcula o saldo já
  -- COM este item cancelado; se os pagamentos válidos ultrapassarem o novo total, desfaz tudo
  -- (o RAISE aborta a transação inteira desta chamada, revertendo também a devolução de estoque
  -- acima) e pede para estornar um pagamento antes.
  select * into v_saldo from private.bar_comanda_saldo_calcular(v_item.comanda_id, v_empresa);
  if v_saldo.saldo < -0.01 then
    raise exception 'Não é possível cancelar este item: os pagamentos já recebidos (R$ %) ficariam maiores que o novo total da conta (R$ %). Estorne um pagamento antes de cancelar.',
      round(v_saldo.total_pago, 2), round(v_saldo.total_final, 2);
  end if;


  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, referencia_id, detalhes, criado_por)
  values (v_empresa, 'item_cancelado', v_mesa_id, v_item.comanda_id, p_item_id, jsonb_build_object('motivo', btrim(p_motivo)), auth.uid());

  -- O cancelamento quitou exatamente o saldo: concluir a comanda na mesma transação.
  -- Mantém a validação de permissões, venda e liberação existentes em bar_mesa_fechar.
  if v_saldo.saldo <= 0.01 then
    perform public.bar_mesa_fechar(v_mesa_id);
  end if;
end;
$function$

-- public.bar_pedido_lancar(p_mesa_id uuid, p_itens jsonb, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.bar_pedido_lancar(p_mesa_id uuid, p_itens jsonb, p_idempotencia uuid)
 RETURNS TABLE(comanda_id uuid, pedido_id uuid, itens_criados integer, mesa_aberta_agora boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_mesa      public.bar_mesas%rowtype;
  v_comanda   uuid;
  v_abriu     boolean := false;
  v_pedido    uuid;
  v_itens_qtd integer;
  v_envio private.bar_envios;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_pedidos') then
    raise exception 'Você não tem permissão para lançar pedidos no bar.' using errcode = '42501';
  end if;

  IF p_idempotencia IS NULL THEN RAISE EXCEPTION 'Identificador do pedido é obrigatório.' USING ERRCODE='22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_empresa::text||':bar:pedido:'||p_idempotencia::text,0));
  SELECT * INTO v_envio FROM private.bar_envios WHERE empresa_id=v_empresa AND chave=p_idempotencia;
  IF FOUND THEN
    IF v_envio.mesa_id IS DISTINCT FROM p_mesa_id OR v_envio.itens IS DISTINCT FROM p_itens THEN
      RAISE EXCEPTION 'Chave de pedido reutilizada com outro conteúdo.' USING ERRCODE='22023';
    END IF;
    comanda_id:=(v_envio.resultado->>'comanda_id')::uuid;pedido_id:=(v_envio.resultado->>'pedido_id')::uuid;
    itens_criados:=(v_envio.resultado->>'itens_criados')::integer;mesa_aberta_agora:=false;
    RETURN NEXT; RETURN;
  END IF;
  -- Pedidos antigos também são recuperados sem abrir outra comanda ou baixar estoque.
  SELECT p.id,p.comanda_id INTO v_pedido,v_comanda FROM public.bar_pedidos p WHERE p.empresa_id=v_empresa AND p.idempotencia_key=p_idempotencia;
  IF FOUND THEN
    comanda_id:=v_comanda;pedido_id:=v_pedido;mesa_aberta_agora:=false;
    SELECT count(*) INTO itens_criados FROM public.bar_pedidos_itens i WHERE i.empresa_id=v_empresa AND i.pedido_id=v_pedido;
    RETURN NEXT; RETURN;
  END IF;
  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  IF jsonb_typeof(p_itens)='array' AND (p_itens->0) ? '_comanda_esperada' AND v_mesa.comanda_atual_id IS DISTINCT FROM ((p_itens->0)->>'_comanda_esperada')::uuid THEN
    RAISE EXCEPTION 'A mesa mudou em outro terminal. Atualize antes de lançar.' USING ERRCODE='40001';
  END IF;
  if v_mesa.status = 'fechada' then
    raise exception 'Esta mesa está fora de serviço.';
  end if;

  if v_mesa.status = 'livre' then
    v_comanda := private.bar_mesa_abrir_interna(p_mesa_id, 0);
    v_abriu := true;
  else
    v_comanda := v_mesa.comanda_atual_id;
    if v_comanda is null then
      raise exception 'Mesa ocupada sem comanda associada (inconsistência) — contate o suporte.';
    end if;
  end if;

  select pe.pedido_id, pe.itens_criados into v_pedido, v_itens_qtd
    from public.bar_pedido_enviar(v_comanda, p_itens, p_idempotencia) pe;

  comanda_id := v_comanda;
  pedido_id := v_pedido;
  itens_criados := v_itens_qtd;
  mesa_aberta_agora := v_abriu;
  INSERT INTO private.bar_envios(empresa_id,chave,mesa_id,itens,resultado)
  VALUES(v_empresa,p_idempotencia,p_mesa_id,p_itens,jsonb_build_object('comanda_id',comanda_id,'pedido_id',pedido_id,'itens_criados',itens_criados,'mesa_aberta_agora',mesa_aberta_agora));
  return next;
end;
$function$

-- public.bar_produto_composto_excluir(p_id uuid, p_confirmar boolean, p_nome_confirmado text)
CREATE OR REPLACE FUNCTION public.bar_produto_composto_excluir(p_id uuid, p_confirmar boolean DEFAULT false, p_nome_confirmado text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  select private.bar_produto_composto_excluir(p_id,p_confirmar,p_nome_confirmado);
$function$

-- public.bar_produto_salvar(p_id uuid, p_produto_id uuid, p_tipo text, p_destino_operacional text, p_ativo_cardapio boolean, p_componentes jsonb, p_grupos jsonb)
CREATE OR REPLACE FUNCTION public.bar_produto_salvar(p_id uuid, p_produto_id uuid, p_tipo text, p_destino_operacional text, p_ativo_cardapio boolean, p_componentes jsonb DEFAULT NULL::jsonb, p_grupos jsonb DEFAULT NULL::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa    uuid := private.exigir_empresa_ativa();
  v_id         uuid;
  v_tipo       text := lower(btrim(coalesce(p_tipo, '')));
  v_destino    text := lower(btrim(coalesce(p_destino_operacional, '')));
  v_invalido   boolean;
  v_grupo      record;
  v_grupo_id   uuid;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_configurar') then
    raise exception 'Você não tem permissão para configurar o cardápio do bar.' using errcode = '42501';
  end if;

  if v_tipo not in ('simples', 'composto') then
    raise exception 'Tipo de item do cardápio inválido.';
  end if;
  if p_produto_id is null or not exists (
       select 1 from public.produtos pr where pr.id = p_produto_id and pr.empresa_id = v_empresa
     ) then
    raise exception 'Produto do catálogo não encontrado.';
  end if;

  -- CORREÇÃO (revisão de segurança pré-produção): com o auto-provisionamento desta mesma migration
  -- (seção 6), TODO produto já nasce com uma linha em bar_produtos (tipo simples, sem_destino) — ou
  -- seja, ao contrário da Migration 016, quando o dono clica em "+ Criar produto composto" e escolhe
  -- um produto do catálogo, quase sempre JÁ existe uma linha bar_produtos para aquele produto_id
  -- (a auto-provisionada). O frontend, ao criar, sempre manda p_id = null (não sabe o id da linha
  -- auto-provisionada). Sem este ajuste, o bloco abaixo bloquearia TODA criação de composto com a
  -- mensagem "Este produto já está cadastrado no cardápio do bar" (e, se não bloqueasse, o INSERT
  -- mais abaixo ainda falharia por violar bar_produtos_empresa_produto_key, o unique(empresa_id,
  -- produto_id) da Migration 016). A correção resolve isto de forma transparente: se p_id não foi
  -- informado mas já existe uma linha para este produto_id (o caso normal, pós auto-provisionamento),
  -- passamos a EDITAR essa linha existente em vez de tentar inserir uma segunda — exatamente o que o
  -- dono espera ("converter este produto em composto"), sem exigir que o frontend descubra o id da
  -- linha auto-provisionada antes de chamar esta função.
  if p_id is null then
    select bp.id into p_id from public.bar_produtos bp
     where bp.empresa_id = v_empresa and bp.produto_id = p_produto_id;
  end if;

  if exists (
       select 1 from public.bar_produtos bp
        where bp.empresa_id = v_empresa and bp.produto_id = p_produto_id and bp.id <> coalesce(p_id, '00000000-0000-0000-0000-000000000000'::uuid)
     ) then
    raise exception 'Este produto já está cadastrado no cardápio do bar.';
  end if;

  if v_tipo = 'simples' then
    -- Item simples: destino é o que o dono escolheu (tela "Destino dos Produtos", individual ou
    -- em lote — ver bar_produtos_definir_destino_em_lote).
    if v_destino not in ('bar', 'cozinha', 'sem_destino') then
      raise exception 'Destino operacional inválido.';
    end if;
    if p_componentes is not null or p_grupos is not null then
      raise exception 'Um item simples não pode ter componentes nem grupos de escolha.';
    end if;
  else
    -- Item composto: destino NUNCA é fixo aqui (requisito #6) — é sempre determinado pelos
    -- produtos físicos efetivamente escolhidos no lançamento do pedido (ver bar_pedido_enviar).
    -- p_destino_operacional é ignorado de propósito para composto.
    v_destino := 'sem_destino';
    if (p_componentes is not null) = (p_grupos is not null) then
      raise exception 'Um item composto precisa de componentes (modelo antigo) OU de grupos de escolha (modelo novo) — nunca os dois, nem nenhum.';
    end if;

    if p_componentes is not null then
      -- Modelo antigo (Migration 016) — mantido tal e qual, só para edição de itens já existentes.
      if jsonb_typeof(p_componentes) <> 'array' or jsonb_array_length(p_componentes) = 0 then
        raise exception 'Um item composto precisa de pelo menos um componente.';
      end if;
      if jsonb_array_length(p_componentes) > 100 then
        raise exception 'Componentes demais em um único item (máximo 100).';
      end if;
      begin
        select exists (
          select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
           where x.componente_produto_id is null or x.quantidade is null or x.quantidade <= 0
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Componente inválido (produto e quantidade maior que zero são obrigatórios).';
      end if;
      if exists (
           select componente_produto_id
             from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            group by componente_produto_id having count(*) > 1
         ) then
        raise exception 'Um componente não pode aparecer duas vezes na mesma lista.';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            where x.componente_produto_id = p_produto_id
         ) then
        raise exception 'Um item composto não pode ter a si mesmo como componente.';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            where not exists (select 1 from public.produtos pr where pr.id = x.componente_produto_id and pr.empresa_id = v_empresa)
         ) then
        raise exception 'Um ou mais componentes não correspondem a produtos do catálogo desta empresa.';
      end if;
      -- CORREÇÃO (revisão de segurança pré-produção): um componente precisa ser sempre um produto
      -- FÍSICO (requisito #1/#3 — "produtos físicos já cadastrados"), nunca outro item composto. Sem
      -- esta checagem seria possível aninhar um composto dentro de outro (ex.: usar "Jantinha" como
      -- componente do "Combo Família"); o backend trataria esse componente como se fosse um produto
      -- de estoque simples e daria baixa direta em produtos.quantidade_estoque do composto aninhado
      -- (que normalmente não é controlado como estoque), em vez de expandir recursivamente a receita
      -- dele — corrompendo silenciosamente o estoque e os dois relatórios.
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            join public.bar_produtos bp2 on bp2.produto_id = x.componente_produto_id and bp2.empresa_id = v_empresa
           where bp2.tipo = 'composto'
         ) then
        raise exception 'Um componente precisa ser um produto físico simples — um item composto (ex.: outra Jantinha ou Combo) não pode ser componente de outro composto.';
      end if;
    else
      -- Modelo novo (requisito #5): p_grupos = array de
      --   { "nome": text, "quantidade_escolhas": int, "ordem": int,
      --     "opcoes": [ { "produto_id": uuid, "ordem": int }, ... ] }
      if jsonb_typeof(p_grupos) <> 'array' or jsonb_array_length(p_grupos) = 0 then
        raise exception 'Um produto composto precisa de pelo menos um grupo de escolha (ex.: "Escolha o espeto").';
      end if;
      if jsonb_array_length(p_grupos) > 20 then
        raise exception 'Grupos de escolha demais em um único produto composto (máximo 20).';
      end if;
      begin
        select exists (
          select 1 from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
           where g.nome is null or length(btrim(g.nome)) = 0
              or g.opcoes is null or jsonb_typeof(g.opcoes) <> 'array' or jsonb_array_length(g.opcoes) = 0
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Grupo de escolha inválido (nome e ao menos uma opção são obrigatórios).';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
            where coalesce(g.quantidade_escolhas, 1) < 1 or coalesce(g.quantidade_escolhas, 1) > jsonb_array_length(g.opcoes)
         ) then
        raise exception 'A quantidade de escolhas de um grupo não pode ser menor que 1 nem maior que o número de opções cadastradas nele.';
      end if;
      begin
        select exists (
          select 1
            from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
            cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
           where op.produto_id is null
              or op.produto_id = p_produto_id
              or not exists (select 1 from public.produtos pr where pr.id = op.produto_id and pr.empresa_id = v_empresa)
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Uma ou mais opções de grupo são inválidas, não correspondem a produtos do catálogo desta empresa, ou referenciam o próprio produto composto.';
      end if;
      -- CORREÇÃO (revisão de segurança pré-produção): mesma proteção do modelo antigo de componentes,
      -- aplicada às opções de um grupo — uma opção precisa ser sempre um produto FÍSICO, nunca outro
      -- item composto (evita compostos aninhados e a corrupção de estoque/relatórios descrita acima).
      if exists (
           select 1
             from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
             cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
             join public.bar_produtos bp2 on bp2.produto_id = op.produto_id and bp2.empresa_id = v_empresa
            where bp2.tipo = 'composto'
         ) then
        raise exception 'Uma opção de grupo precisa ser um produto físico simples — um item composto (ex.: outra Jantinha ou Combo) não pode ser opção de escolha de outro composto.';
      end if;
      if exists (
           select 1
             from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
             cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
            group by g.nome, op.produto_id
           having count(*) > 1
         ) then
        raise exception 'Uma opção não pode aparecer duas vezes no mesmo grupo.';
      end if;
    end if;
  end if;

  if v_tipo = 'composto' then   -- [046:bar_produto_salvar]
    perform private.produtos_exigir_ativos(v_empresa, (
      select array_agg(z.pid) from (
        select x.componente_produto_id as pid
          from jsonb_to_recordset(coalesce(p_componentes, '[]'::jsonb)) as x(componente_produto_id uuid)
        union all
        select op.produto_id
          from jsonb_to_recordset(coalesce(p_grupos, '[]'::jsonb)) as g(opcoes jsonb)
          cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid)) z));
  end if;
  if p_id is null then
    insert into public.bar_produtos (empresa_id, produto_id, tipo, destino_operacional, ativo_cardapio)
    values (v_empresa, p_produto_id, v_tipo, v_destino, coalesce(p_ativo_cardapio, true))
    returning id into v_id;
  else
    update public.bar_produtos
       set produto_id = p_produto_id, tipo = v_tipo, destino_operacional = v_destino,
           ativo_cardapio = coalesce(p_ativo_cardapio, true)
     where id = p_id and empresa_id = v_empresa
    returning id into v_id;
    if v_id is null then
      raise exception 'Item do cardápio do bar não encontrado.';
    end if;
  end if;

  -- Substitui SEMPRE a composição inteira deste item (idêntico em espírito ao comportamento
  -- original de componentes): nunca mistura configuração antiga com nova no mesmo registro. Editar
  -- um composto antigo passando p_grupos migra ele para o modelo novo nesta mesma chamada.
  delete from public.bar_produtos_componentes where bar_produto_id = v_id and empresa_id = v_empresa;
  delete from public.bar_produto_grupos where bar_produto_id = v_id and empresa_id = v_empresa; -- cascade limpa as opções

  if v_tipo = 'composto' and p_componentes is not null then
    insert into public.bar_produtos_componentes (empresa_id, bar_produto_id, componente_produto_id, quantidade, baixar_estoque, ordem)
    select v_empresa, v_id, x.componente_produto_id, x.quantidade, coalesce(x.baixar_estoque, true), coalesce(x.ordem, 0)
      from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer);
  elsif v_tipo = 'composto' and p_grupos is not null then
    for v_grupo in
      select g.nome, coalesce(g.quantidade_escolhas, 1) as quantidade_escolhas, coalesce(g.ordem, 0) as ordem, g.opcoes
        from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
       order by coalesce(g.ordem, 0)
    loop
      insert into public.bar_produto_grupos (empresa_id, bar_produto_id, nome, quantidade_escolhas, ordem)
      values (v_empresa, v_id, btrim(v_grupo.nome), v_grupo.quantidade_escolhas, v_grupo.ordem)
      returning id into v_grupo_id;

      insert into public.bar_produto_grupo_opcoes (empresa_id, grupo_id, produto_id, ordem)
      select v_empresa, v_grupo_id, op.produto_id, coalesce(op.ordem, 0)
        from jsonb_to_recordset(v_grupo.opcoes) as op(produto_id uuid, ordem integer);
    end loop;
  end if;

  return v_id;
end;
$function$

-- public.bar_produtos_definir_destino_em_lote(p_produto_ids uuid[], p_destino_operacional text)
CREATE OR REPLACE FUNCTION public.bar_produtos_definir_destino_em_lote(p_produto_ids uuid[], p_destino_operacional text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_destino text := lower(btrim(coalesce(p_destino_operacional, '')));
  v_qtd     integer;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('bar_configurar') then
    raise exception 'Você não tem permissão para configurar o cardápio do bar.' using errcode = '42501';
  end if;
  if v_destino not in ('bar', 'cozinha', 'sem_destino') then
    raise exception 'Destino operacional inválido.';
  end if;
  if p_produto_ids is null or array_length(p_produto_ids, 1) is null then
    raise exception 'Selecione ao menos um produto.';
  end if;
  if array_length(p_produto_ids, 1) > 500 then
    raise exception 'Selecione no máximo 500 produtos por vez.';
  end if;
  if exists (
       select 1 from unnest(p_produto_ids) as pid
        where not exists (select 1 from public.produtos pr where pr.id = pid and pr.empresa_id = v_empresa)
     ) then
    raise exception 'Um ou mais produtos selecionados não pertencem a esta empresa.';
  end if;

  update public.bar_produtos
     set destino_operacional = v_destino
   where empresa_id = v_empresa
     and produto_id = any (p_produto_ids)
     and tipo = 'simples';
  get diagnostics v_qtd = row_count;

  insert into public.bar_eventos (empresa_id, tipo, detalhes, criado_por)
  values (v_empresa, 'destino_definido_em_lote',
          jsonb_build_object('destino', v_destino, 'quantidade_produtos', array_length(p_produto_ids, 1), 'quantidade_afetada', v_qtd),
          auth.uid());

  return v_qtd;
end;
$function$

-- public.bar_relatorio_dados(p_tipo text, p_inicio date, p_fim date, p_caixa uuid, p_produtos uuid[])
CREATE OR REPLACE FUNCTION public.bar_relatorio_dados(p_tipo text, p_inicio date, p_fim date, p_caixa uuid DEFAULT NULL::uuid, p_produtos uuid[] DEFAULT '{}'::uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa(); ini timestamptz; fim timestamptz; r jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT EXISTS(SELECT 1 FROM public.perfis WHERE id=auth.uid() AND empresa_id=e AND ativo AND papel='proprietario') THEN
 RAISE EXCEPTION 'Relatórios do Bar são exclusivos do proprietário.' USING ERRCODE='42501'; END IF;
 IF p_tipo NOT IN ('periodo','caixa','produto','comparativo') OR p_tipo IS NULL OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio THEN
 RAISE EXCEPTION 'Filtros de relatório inválidos.' USING ERRCODE='22023'; END IF;
 ini:=p_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo'; fim:=(p_fim+1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
 WITH vi AS MATERIALIZED (SELECT * FROM public.vendas WHERE empresa_id=e AND p_tipo='periodo' AND tipo='bar' AND criado_em>=ini AND criado_em<fim),
 bi AS MATERIALIZED (SELECT * FROM public.bar_pedidos_itens i WHERE i.empresa_id=e AND p_tipo IN ('produto','comparativo') AND
 ((i.criado_em>=ini AND i.criado_em<fim) OR (p_tipo='comparativo' AND EXISTS(SELECT 1 FROM public.bar_pedidos_itens_baixas b WHERE b.empresa_id=e AND b.pedido_item_id=i.id AND b.criado_em>=ini AND b.criado_em<fim AND b.produto_id=ANY(p_produtos))))),
 cs AS MATERIALIZED (SELECT c.* FROM public.bar_comandas c WHERE c.empresa_id=e AND
 ((p_tipo='periodo' AND c.venda_id IN(SELECT id FROM vi)) OR (p_tipo IN ('produto','comparativo') AND c.id IN(SELECT comanda_id FROM bi)))),
 ps AS MATERIALIZED (SELECT p.* FROM public.bar_pagamentos p WHERE p.empresa_id=e AND
 ((p_tipo='periodo' AND p.comanda_id IN(SELECT id FROM cs)) OR (p_tipo='caixa' AND
 ((((p.criado_em>=ini AND p.criado_em<fim) OR (p.estornado_em>=ini AND p.estornado_em<fim)) AND (p_caixa IS NULL OR p.caixa_id=p_caixa)) OR (p.estornado AND p.estornado_em IS NULL))))),
 vs AS MATERIALIZED (SELECT v.* FROM public.vendas v WHERE v.empresa_id=e AND v.tipo='bar' AND
 ((p_tipo='periodo' AND v.id IN(SELECT id FROM vi)) OR (p_tipo IN ('produto','comparativo') AND v.id IN(SELECT venda_id FROM cs))))
 SELECT jsonb_build_object('empresa_id',e,
 'produtos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,nome,unidade_comercial FROM public.produtos WHERE empresa_id=e AND p_tipo IN ('produto','comparativo'))t),
 'mesas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,numero FROM public.bar_mesas WHERE empresa_id=e AND id IN(SELECT mesa_id FROM cs))t),
 'caixas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,numero,tipo_caixa,aberto_por_nome,aberto_em,fechado_em FROM public.caixas WHERE empresa_id=e AND tipo_caixa='BAR' AND id IN(SELECT caixa_id FROM ps))t),
 'comandas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,mesa_id,venda_id,status,cancelada_em FROM cs WHERE true)t),
 'vendas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,numero_venda,tipo,total,criado_em,cancelada_em FROM vs WHERE true)t),
 'pagamentos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,comanda_id,venda_id,caixa_id,total,criado_em,estornado,estornado_em FROM ps WHERE true)t),
 'formas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,pagamento_id,forma_pagamento,valor FROM public.bar_pagamentos_formas WHERE empresa_id=e AND pagamento_id IN(SELECT id FROM ps))t),
 'itens',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,comanda_id,produto_id,bar_produto_id,quantidade,preco_unitario,criado_em,estornado FROM bi WHERE true)t),
 'baixas',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,pedido_item_id,produto_id,quantidade,criado_em,estornada FROM public.bar_pedidos_itens_baixas WHERE empresa_id=e AND p_tipo='comparativo' AND pedido_item_id IN(SELECT id FROM bi))t),
 'barProdutos',(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id),'[]'::jsonb) FROM (SELECT id,produto_id FROM public.bar_produtos WHERE empresa_id=e AND id IN(SELECT bar_produto_id FROM bi))t) ) INTO r;
 RETURN r;
END $function$

-- public.bar_relatorio_itens_comerciais(p_data_inicio date, p_data_fim date)
CREATE OR REPLACE FUNCTION public.bar_relatorio_itens_comerciais(p_data_inicio date DEFAULT NULL::date, p_data_fim date DEFAULT NULL::date)
 RETURNS TABLE(produto_id uuid, produto_nome text, quantidade numeric, valor_total numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select bpi.produto_id, p.nome, sum(bpi.quantidade) as quantidade, sum(bpi.quantidade * bpi.preco_unitario) as valor_total
    from public.bar_pedidos_itens bpi
    join public.produtos p on p.id = bpi.produto_id and p.empresa_id = bpi.empresa_id
   where bpi.estornado = false
     and bpi.pagamento_id is not null
     and (p_data_inicio is null or bpi.criado_em >= p_data_inicio::timestamptz)
     and (p_data_fim is null or bpi.criado_em < (p_data_fim + 1)::timestamptz)
   group by bpi.produto_id, p.nome
   order by valor_total desc;
$function$

-- public.bar_relatorio_produtos_fisicos_consumidos(p_data_inicio date, p_data_fim date, p_produto_id uuid)
CREATE OR REPLACE FUNCTION public.bar_relatorio_produtos_fisicos_consumidos(p_data_inicio date DEFAULT NULL::date, p_data_fim date DEFAULT NULL::date, p_produto_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, produto_nome text, quantidade numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select bpib.produto_id, p.nome, sum(bpib.quantidade) as quantidade
    from public.bar_pedidos_itens_baixas bpib
    join public.produtos p on p.id = bpib.produto_id and p.empresa_id = bpib.empresa_id
   where bpib.estornada = false
     and (p_produto_id is null or bpib.produto_id = p_produto_id)
     and (p_data_inicio is null or bpib.criado_em >= p_data_inicio::timestamptz)
     and (p_data_fim is null or bpib.criado_em < (p_data_fim + 1)::timestamptz)
   group by bpib.produto_id, p.nome
   order by quantidade desc;
$function$

-- public.caixa_abrir(p_tipo text, p_valor_inicial numeric)
CREATE OR REPLACE FUNCTION public.caixa_abrir(p_tipo text, p_valor_inicial numeric DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_tipo    text := private.caixa_tipo_validar(p_tipo);
  v_valor   numeric(14,2);
  v_numero  integer;
  v_caixa   public.caixas%rowtype;
begin
  if v_tipo = 'BAR' and not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.caixa_pode_operar(v_tipo) then
    raise exception 'Você não tem permissão para abrir o Caixa %.', case when v_tipo = 'BAR' then 'do Bar' else 'PDV' end
      using errcode = '42501';
  end if;

  if p_valor_inicial is not null and (p_valor_inicial < 0 or p_valor_inicial > 99999999999.99) then
    raise exception 'Valor inicial inválido (zero ou maior, até R$ 99.999.999.999,99).';
  end if;
  v_valor := round(coalesce(p_valor_inicial, 0), 2);

  -- serializa aberturas simultâneas da mesma empresa/tipo (numeração e mensagem amigável);
  -- a garantia de verdade continua sendo o índice único parcial.
  perform pg_advisory_xact_lock(hashtextextended(v_empresa::text || ':caixa:' || v_tipo, 0));

  if exists (select 1 from public.caixas c where c.empresa_id = v_empresa and c.tipo_caixa = v_tipo and c.status = 'aberto') then
    raise exception 'Já existe um Caixa % aberto.', case when v_tipo = 'BAR' then 'do Bar' else 'PDV' end
      using errcode = 'CX002';
  end if;

  select coalesce(max(c.numero), 0) + 1 into v_numero
    from public.caixas c where c.empresa_id = v_empresa and c.tipo_caixa = v_tipo;

  begin
    insert into public.caixas (empresa_id, tipo_caixa, numero, status, aberto_por, aberto_por_nome, valor_inicial)
    values (v_empresa, v_tipo, v_numero, 'aberto', (select auth.uid()), private.caixa_nome_usuario(), v_valor)
    returning * into v_caixa;
  exception when unique_violation then
    raise exception 'Já existe um Caixa % aberto.', case when v_tipo = 'BAR' then 'do Bar' else 'PDV' end
      using errcode = 'CX002';
  end;

  return jsonb_build_object('aberto', true, 'caixa', private.caixa_json(v_caixa),
                            'resumo', private.caixa_calcular(v_caixa), 'pode_operar', true);
end;
$function$

-- public.caixa_atual(p_tipo text)
CREATE OR REPLACE FUNCTION public.caixa_atual(p_tipo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_tipo    text := private.caixa_tipo_validar(p_tipo);
  v_caixa   public.caixas%rowtype;
begin
  -- BAR: consultar o estado para receber não concede acesso aos dados financeiros.
  -- A autorização sobre o responsável é verificada abaixo, antes de calcular o resumo.
  if v_tipo = 'BAR' then
    if not private.caixa_pode_operar(v_tipo) then
      raise exception 'Você não tem permissão para acessar o caixa do Bar.' using errcode = '42501';
    end if;
  elsif not private.caixa_pode_ver(v_tipo) then
    raise exception 'Você não tem permissão para consultar o Caixa %.', case when v_tipo = 'BAR' then 'do Bar' else 'PDV' end
      using errcode = '42501';
  end if;

  select * into v_caixa from public.caixas c
   where c.empresa_id = v_empresa and c.tipo_caixa = v_tipo and c.status = 'aberto';
  if not found then
    return jsonb_build_object('aberto', false, 'caixa', null, 'resumo', null,
                              'pode_operar', private.caixa_pode_operar(v_tipo));
  end if;
  if v_tipo = 'BAR' and not private.caixa_bar_pode_acessar(v_caixa.empresa_id, v_caixa.aberto_por) then
    -- Há caixa aberto para receber pagamentos, mas seus dados não pertencem a este usuário.
    return jsonb_build_object('aberto', false, 'caixa', null, 'resumo', null,
                              'pode_operar', false, 'bloqueado_por_outro', true);
  end if;
  return jsonb_build_object('aberto', true, 'caixa', private.caixa_json(v_caixa),
                            'resumo', private.caixa_calcular(v_caixa),
                            'pode_operar', private.caixa_pode_operar(v_tipo));
end;
$function$

-- public.caixa_detalhe(p_caixa_id uuid)
CREATE OR REPLACE FUNCTION public.caixa_detalhe(p_caixa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_caixa   public.caixas%rowtype;
  v_mov     jsonb;
  v_recebimentos jsonb;
  v_despesas jsonb;
begin
  select * into v_caixa from public.caixas c where c.id = p_caixa_id and c.empresa_id = v_empresa;
  if not found then
    raise exception 'Caixa não encontrado.';
  end if;
  if not private.caixa_pode_ver(v_caixa.tipo_caixa) then
    raise exception 'Você não tem permissão para consultar este caixa.' using errcode = '42501';
  end if;

  if v_caixa.tipo_caixa = 'BAR' and not private.caixa_bar_pode_acessar(v_caixa.empresa_id, v_caixa.aberto_por) then
    raise exception 'Você só pode acessar caixas do Bar abertos por você na sua empresa.' using errcode = '42501';
  end if;

  if v_caixa.tipo_caixa = 'PDV' then
    select coalesce(jsonb_agg(m.j order by m.em desc, m.numero desc), '[]'::jsonb) into v_mov
      from (
        select v.criado_em as em, v.numero_venda as numero,
               jsonb_build_object(
                 'tipo', 'venda', 'id', v.id, 'numero', v.numero_venda, 'em', v.criado_em, 'total', v.total,
                 'forma_pagamento', v.forma_pagamento, 'cancelada', v.cancelada_em is not null,
                 'cliente', (select cl.nome from public.clientes cl where cl.id = v.cliente_id and cl.empresa_id = v_empresa),
                 'valor_recebido', case when v.forma_pagamento = 'Nota a Prazo' then 0 else null end,
                 'pagamentos', coalesce((select jsonb_agg(jsonb_build_object('forma', vp.forma_pagamento, 'valor', vp.valor) order by vp.ordem)
                                           from public.vendas_pagamentos vp
                                          where vp.empresa_id = v.empresa_id and vp.venda_id = v.id), '[]'::jsonb)
               ) as j
          from public.vendas v
         where v.empresa_id = v_empresa and v.caixa_id = v_caixa.id
         order by v.criado_em desc, v.numero_venda desc
         limit 500
      ) m;
  else
    select coalesce(jsonb_agg(m.j order by m.em desc, m.id desc), '[]'::jsonb) into v_mov
      from (
        select p.criado_em as em, p.id,
               jsonb_build_object(
                 'tipo', 'pagamento', 'id', p.id, 'em', p.criado_em, 'total', p.total, 'estornado', p.estornado,
                 'mesa', mesa.numero,
                 'formas', coalesce((select jsonb_agg(jsonb_build_object('forma', f.forma_pagamento, 'valor', f.valor) order by f.criado_em, f.id)
                                       from public.bar_pagamentos_formas f
                                      where f.empresa_id = p.empresa_id and f.pagamento_id = p.id), '[]'::jsonb)
               ) as j
          from public.bar_pagamentos p
          left join public.bar_comandas cm on cm.empresa_id = p.empresa_id and cm.id = p.comanda_id
          left join public.bar_mesas mesa on mesa.empresa_id = cm.empresa_id and mesa.id = cm.mesa_id
         where p.empresa_id = v_empresa and p.caixa_id = v_caixa.id
         order by p.criado_em desc, p.id desc
         limit 500
      ) m;
  end if;

  select coalesce(jsonb_agg(x.j order by x.em desc,x.id), '[]'::jsonb) into v_recebimentos from (
    select r.id,r.recebido_em as em,jsonb_build_object(
      'id',r.id,'tipo','recebimento_nota_prazo','em',r.recebido_em,'total',r.valor_total,
      'cliente',(select cl.nome from public.clientes cl where cl.id=r.cliente_id and cl.empresa_id=v_empresa),
      'usuario',coalesce((select pf.nome from public.perfis pf where pf.id=r.recebido_por and pf.empresa_id=v_empresa),r.recebido_por::text),
      'formas',(select coalesce(jsonb_agg(jsonb_build_object('forma',f.forma_pagamento,'valor',f.valor) order by f.ordem),'[]'::jsonb)
        from public.contas_receber_recebimentos_formas f where f.empresa_id=v_empresa and f.recebimento_id=r.id),
      'titulos',(select coalesce(jsonb_agg(jsonb_build_object('titulo_id',t.titulo_id,'numero_venda',v.numero_venda,'valor',t.valor_baixado)
        order by t.criado_em,t.id),'[]'::jsonb)
        from public.contas_receber_recebimentos_titulos t
        join public.contas_receber cr on cr.id=t.titulo_id and cr.empresa_id=t.empresa_id
        join public.vendas v on v.id=cr.venda_id and v.empresa_id=cr.empresa_id
        where t.empresa_id=v_empresa and t.recebimento_id=r.id)
    ) as j from public.contas_receber_recebimentos r
    where r.empresa_id=v_empresa and r.caixa_id=v_caixa.id order by r.recebido_em desc,r.id limit 500
  ) x;
  SELECT coalesce(jsonb_agg(x.j ORDER BY x.em DESC,x.id),'[]'::jsonb) INTO v_despesas FROM (
    SELECT p.id,p.pago_em AS em,jsonb_build_object('id',p.id,'despesa_id',d.id,'descricao',d.descricao,
      'parcela',d.cp_parcela,'quantidade',d.cp_quantidade,'total',p.valor,'em',p.pago_em,
      'usuario',coalesce(pf.nome,p.pago_por::text),
      'formas',(SELECT jsonb_agg(jsonb_build_object('forma',f.forma_pagamento,'valor',f.valor) ORDER BY f.ordem)
        FROM public.despesas_pagamentos_formas f WHERE f.empresa_id=v_empresa AND f.pagamento_id=p.id)) AS j
    FROM public.despesas_pagamentos p JOIN public.despesas d ON d.empresa_id=p.empresa_id AND d.id=p.despesa_id
    LEFT JOIN public.perfis pf ON pf.id=p.pago_por AND pf.empresa_id=v_empresa
    WHERE p.empresa_id=v_empresa AND p.caixa_id=v_caixa.id ORDER BY p.pago_em DESC,p.id LIMIT 500
  ) x;
  return jsonb_build_object('caixa', private.caixa_json(v_caixa),
                            'resumo', private.caixa_calcular(v_caixa),
                            'resumo_fechamento', v_caixa.fechamento_resumo,
                            'movimentos', v_mov,
                            'recebimentos_titulos', v_recebimentos,
                            'pagamentos_despesas', v_despesas);
end;
$function$

-- public.caixa_fechar(p_caixa_id uuid)
CREATE OR REPLACE FUNCTION public.caixa_fechar(p_caixa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_caixa   public.caixas%rowtype;
  v_resumo  jsonb;
begin
  -- FOR UPDATE: espera as vendas/pagamentos em andamento (que seguram FOR SHARE) e impede novas.
  select * into v_caixa from public.caixas c
   where c.id = p_caixa_id and c.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Caixa não encontrado.';
  end if;
  if not private.caixa_pode_operar(v_caixa.tipo_caixa) then
    raise exception 'Você não tem permissão para fechar o Caixa %.', case when v_caixa.tipo_caixa = 'BAR' then 'do Bar' else 'PDV' end
      using errcode = '42501';
  end if;
  if v_caixa.tipo_caixa = 'BAR' and not private.caixa_bar_pode_acessar(v_caixa.empresa_id, v_caixa.aberto_por) then
    raise exception 'Você só pode acessar caixas do Bar abertos por você na sua empresa.' using errcode = '42501';
  end if;

  if v_caixa.status <> 'aberto' then
    raise exception 'Este caixa já foi fechado.' using errcode = 'CX003';
  end if;

  v_resumo := private.caixa_calcular(v_caixa);

  update public.caixas
     set status = 'fechado', fechado_em = now(), fechado_por = (select auth.uid()),
         fechado_por_nome = private.caixa_nome_usuario(), fechamento_resumo = v_resumo
   where id = v_caixa.id and empresa_id = v_empresa
   returning * into v_caixa;

  return jsonb_build_object('caixa', private.caixa_json(v_caixa), 'resumo', v_resumo);
end;
$function$

-- public.caixa_listar(p_tipo text, p_de date, p_ate date, p_limite integer)
CREATE OR REPLACE FUNCTION public.caixa_listar(p_tipo text DEFAULT NULL::text, p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date, p_limite integer DEFAULT 100)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_tipos    text[];
  v_limite   integer := least(greatest(coalesce(p_limite, 100), 1), 500);
  v_itens    jsonb;
  v_totais   jsonb;
begin
  if p_tipo is null or upper(btrim(p_tipo)) in ('', 'TODOS') then
    select coalesce(array_agg(t order by t), '{}') into v_tipos
      from unnest(array['PDV','BAR','GASTRONOMIA']) t
     where private.caixa_pode_ver(t);
  else
    v_tipos := array[private.caixa_tipo_validar(p_tipo)];
    if not private.caixa_pode_ver(v_tipos[1]) then
      raise exception 'Você não tem permissão para consultar o Caixa %.', case when v_tipos[1] = 'BAR' then 'do Bar' else 'PDV' end
        using errcode = '42501';
    end if;
  end if;
  if coalesce(array_length(v_tipos, 1), 0) = 0 then
    raise exception 'Você não tem permissão para consultar caixas.' using errcode = '42501';
  end if;
  if p_de is not null and p_ate is not null and p_ate < p_de then
    raise exception 'A data final não pode ser anterior à data inicial.';
  end if;

  with sel as (
    select c as cx, c.tipo_caixa, c.aberto_em, c.id
      from public.caixas c
     where c.empresa_id = v_empresa
       and (c.tipo_caixa <> 'BAR' or private.caixa_bar_pode_acessar(c.empresa_id, c.aberto_por))
       and c.tipo_caixa = any (v_tipos)
       and (p_de  is null or (c.aberto_em at time zone 'America/Sao_Paulo')::date >= p_de)
       and (p_ate is null or (c.aberto_em at time zone 'America/Sao_Paulo')::date <= p_ate)
     order by c.aberto_em desc, c.id
     limit v_limite
  ), lin as (
    select s.tipo_caixa, s.aberto_em, s.id,
           private.caixa_json(s.cx) as caixa,
           private.caixa_calcular(s.cx) as resumo
      from sel s
  )
  select coalesce(jsonb_agg(jsonb_build_object('caixa', l.caixa, 'resumo', l.resumo) order by l.aberto_em desc, l.id), '[]'::jsonb),
         jsonb_build_object(
           'caixas', count(*),
           'total_recebido', coalesce(sum((l.resumo ->> 'total_recebido')::numeric), 0),
           'por_tipo', jsonb_build_object(
 'GASTRONOMIA',jsonb_build_object('caixas',count(*) filter(where l.tipo_caixa='GASTRONOMIA'),'total_recebido',coalesce(sum((l.resumo->>'total_recebido')::numeric) filter(where l.tipo_caixa='GASTRONOMIA'),0)),
             'PDV', jsonb_build_object('caixas', count(*) filter (where l.tipo_caixa = 'PDV'),
                                       'total_recebido', coalesce(sum((l.resumo ->> 'total_recebido')::numeric) filter (where l.tipo_caixa = 'PDV'), 0)),
             'BAR', jsonb_build_object('caixas', count(*) filter (where l.tipo_caixa = 'BAR'),
                                       'total_recebido', coalesce(sum((l.resumo ->> 'total_recebido')::numeric) filter (where l.tipo_caixa = 'BAR'), 0))
           )
         )
    into v_itens, v_totais
    from lin l;

  return jsonb_build_object('itens', v_itens, 'totais', v_totais, 'tipos_permitidos', to_jsonb(v_tipos),
                            'limitado', (select count(*) from public.caixas c
                                          where c.empresa_id = v_empresa and c.tipo_caixa = any (v_tipos)
                                            and (c.tipo_caixa <> 'BAR' or private.caixa_bar_pode_acessar(c.empresa_id, c.aberto_por))
                                            and (p_de  is null or (c.aberto_em at time zone 'America/Sao_Paulo')::date >= p_de)
                                            and (p_ate is null or (c.aberto_em at time zone 'America/Sao_Paulo')::date <= p_ate)) > v_limite);
end;
$function$

-- public.caixa_resumo(p_caixa_id uuid)
CREATE OR REPLACE FUNCTION public.caixa_resumo(p_caixa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_caixa   public.caixas%rowtype;
begin
  select * into v_caixa from public.caixas c where c.id = p_caixa_id and c.empresa_id = v_empresa;
  if not found then
    raise exception 'Caixa não encontrado.';
  end if;
  if not private.caixa_pode_ver(v_caixa.tipo_caixa) then
    raise exception 'Você não tem permissão para consultar este caixa.' using errcode = '42501';
  end if;
  if v_caixa.tipo_caixa = 'BAR' and not private.caixa_bar_pode_acessar(v_caixa.empresa_id, v_caixa.aberto_por) then
    raise exception 'Você só pode acessar caixas do Bar abertos por você na sua empresa.' using errcode = '42501';
  end if;

  return jsonb_build_object('caixa', private.caixa_json(v_caixa),
                            'resumo', private.caixa_calcular(v_caixa),
                            'resumo_fechamento', v_caixa.fechamento_resumo);
end;
$function$

-- public.configuracao_venda_sem_estoque_definir(p_permitir boolean)
CREATE OR REPLACE FUNCTION public.configuracao_venda_sem_estoque_definir(p_permitir boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para alterar as configurações.' using errcode = '42501';
  end if;
  if p_permitir is null then
    raise exception 'Valor inválido.';
  end if;
  insert into public.configuracoes_empresa as c (empresa_id, permitir_venda_sem_estoque, atualizado_por)
  values (v_empresa, p_permitir, (select auth.uid()))
  on conflict (empresa_id) do update
     set permitir_venda_sem_estoque = excluded.permitir_venda_sem_estoque,
         atualizado_por = excluded.atualizado_por;
  return p_permitir;
end;
$function$

-- public.contas_pagar_criar(p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.contas_pagar_criar(p_dados jsonb, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid:=private.exigir_empresa_ativa(); v_desc text:=btrim(p_dados->>'descricao');
  v_tipo text:=p_dados->>'tipo'; v_origem text:=p_dados->>'origem';
  v_valor numeric:=(p_dados->>'valor')::numeric; v_venc date:=(p_dados->>'vencimento')::date;
  v_qtd integer:=(p_dados->>'quantidade')::integer; v_dia integer;
  v_obs text:=nullif(btrim(p_dados->>'observacoes'),''); v_req jsonb; v_anterior jsonb;
  v_ids jsonb; v_cent bigint; v_base bigint; v_sobra integer; v_mes date; v_data date; v_parcela numeric; i integer;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão para Contas a Pagar.' USING ERRCODE='42501'; END IF;
  IF p_chave IS NULL OR v_desc IS NULL OR length(v_desc) NOT BETWEEN 1 AND 200
    OR v_valor IS NULL OR v_valor::text IN ('NaN','Infinity','-Infinity') OR v_valor<=0
    OR v_valor>999999999999.99 OR v_valor<>round(v_valor,2) OR v_venc IS NULL OR NOT isfinite(v_venc)
    OR v_tipo IS NULL OR v_tipo NOT IN ('unica','parcelada','recorrente')
    OR v_origem IS NULL OR v_origem NOT IN ('PDV','BAR','GASTRONOMIA') OR v_qtd IS NULL OR v_qtd NOT BETWEEN 1 AND 600
    OR (v_tipo='unica' AND v_qtd<>1) OR length(coalesce(v_obs,''))>4000 THEN
    RAISE EXCEPTION 'Confira descrição, valor positivo com duas casas, vencimento, origem e quantidade (1 a 600).';
  END IF;
  v_dia:=CASE WHEN v_tipo='recorrente' THEN (p_dados->>'dia')::integer ELSE extract(day FROM v_venc)::integer END;
  IF v_dia IS NULL OR v_dia NOT BETWEEN 1 AND 31 THEN RAISE EXCEPTION 'Dia do vencimento deve estar entre 1 e 31.'; END IF;
  v_req:=jsonb_build_object('descricao',v_desc,'tipo',v_tipo,'origem',v_origem,'valor',v_valor,
    'vencimento',v_venc,'quantidade',v_qtd,'dia',v_dia,'observacoes',v_obs);
  PERFORM pg_advisory_xact_lock(hashtextextended('cp_criar:'||v_empresa||':'||p_chave,0));
  SELECT d.cp_solicitacao INTO v_anterior FROM public.despesas d
    WHERE d.empresa_id=v_empresa AND d.cp_lote=p_chave ORDER BY d.cp_parcela LIMIT 1;
  IF FOUND THEN
    IF v_anterior IS DISTINCT FROM v_req THEN RAISE EXCEPTION 'Chave já utilizada para outra conta. Confira o lançamento.'; END IF;
    SELECT jsonb_agg(d.id ORDER BY d.cp_parcela) INTO v_ids FROM public.despesas d WHERE d.empresa_id=v_empresa AND d.cp_lote=p_chave;
    RETURN jsonb_build_object('ids',v_ids,'quantidade',jsonb_array_length(v_ids),'repetida',true);
  END IF;
  v_cent:=(v_valor*100)::bigint; v_base:=v_cent/v_qtd; v_sobra:=(v_cent%v_qtd)::integer;
  IF v_tipo='parcelada' AND v_base<1 THEN RAISE EXCEPTION 'Cada parcela deve ter ao menos um centavo.'; END IF;
  FOR i IN 1..v_qtd LOOP
    v_mes:=(date_trunc('month',v_venc)+(i-1)*interval '1 month')::date;
    v_data:=CASE WHEN v_tipo='unica' THEN v_venc ELSE v_mes+least(v_dia,extract(day FROM v_mes+interval '1 month - 1 day')::integer)-1 END;
    v_parcela:=CASE WHEN v_tipo='parcelada' THEN (v_base+CASE WHEN i<=v_sobra THEN 1 ELSE 0 END)::numeric/100 ELSE v_valor END;
    INSERT INTO public.despesas(empresa_id,descricao,valor,data,vencimento,status,observacoes,
      origem_caixa,cp_tipo,cp_lote,cp_parcela,cp_quantidade,cp_solicitacao)
    VALUES(v_empresa,v_desc,v_parcela,v_data,v_data,'pendente',v_obs,v_origem,v_tipo,p_chave,i,v_qtd,v_req);
  END LOOP;
  SELECT jsonb_agg(d.id ORDER BY d.cp_parcela) INTO v_ids FROM public.despesas d WHERE d.empresa_id=v_empresa AND d.cp_lote=p_chave;
  RETURN jsonb_build_object('ids',v_ids,'quantidade',v_qtd,'repetida',false);
END;
$function$

-- public.contas_pagar_definir_origem(p_despesa uuid, p_origem text)
CREATE OR REPLACE FUNCTION public.contas_pagar_definir_origem(p_despesa uuid, p_origem text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_d public.despesas%rowtype;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  IF p_origem IS NULL OR p_origem NOT IN ('PDV','BAR','GASTRONOMIA') THEN RAISE EXCEPTION 'Informe PDV, BAR ou GASTRONOMIA.'; END IF;
  SELECT * INTO v_d FROM public.despesas WHERE empresa_id=v_empresa AND id=p_despesa FOR UPDATE;
  IF NOT FOUND OR v_d.status='pago' OR v_d.origem_caixa IS NOT NULL OR EXISTS (
    SELECT 1 FROM public.despesas_pagamentos WHERE empresa_id=v_empresa AND despesa_id=p_despesa
  ) THEN RAISE EXCEPTION 'Conta indisponível para definição de origem.'; END IF;
  UPDATE public.despesas SET origem_caixa=p_origem WHERE empresa_id=v_empresa AND id=p_despesa;
END;
$function$

-- public.contas_pagar_listar(p_status text, p_offset integer)
CREATE OR REPLACE FUNCTION public.contas_pagar_listar(p_status text DEFAULT 'aberto'::text, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_hoje date:=(now() AT TIME ZONE 'America/Sao_Paulo')::date;
  v_itens jsonb; v_total integer; v_vencidas integer; v_proximas integer;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  IF p_status IS NULL OR p_status NOT IN ('aberto','parcialmente_pago','pago','vencido','todos') OR p_offset IS NULL OR p_offset<0 THEN RAISE EXCEPTION 'Filtro inválido.'; END IF;
  WITH contas AS (
    SELECT d.*,coalesce(p.pago,0) AS pagamentos,
      CASE WHEN d.status='pago' THEN 0 ELSE greatest(d.valor-coalesce(p.pago,0),0) END AS saldo
    FROM public.despesas d LEFT JOIN LATERAL (SELECT sum(x.valor) AS pago FROM public.despesas_pagamentos x
      WHERE x.empresa_id=v_empresa AND x.despesa_id=d.id) p ON true WHERE d.empresa_id=v_empresa
  ), filtradas AS (
    SELECT * FROM contas WHERE p_status='todos' OR (p_status='pago' AND status='pago')
      OR (p_status='aberto' AND saldo>0) OR (p_status='parcialmente_pago' AND pagamentos>0 AND saldo>0)
      OR (p_status='vencido' AND saldo>0 AND vencimento<v_hoje)
  )
  SELECT (SELECT count(*) FROM filtradas),
    (SELECT count(*) FROM contas WHERE saldo>0 AND vencimento<v_hoje),
    (SELECT count(*) FROM contas WHERE saldo>0 AND vencimento BETWEEN v_hoje AND v_hoje+7),
    coalesce((SELECT jsonb_agg(j ORDER BY vencimento NULLS LAST,id) FROM (
      SELECT d.id,d.vencimento,jsonb_build_object('id',d.id,'descricao',d.descricao,'valor_original',d.valor,
        'valor_pago',CASE WHEN d.status='pago' AND d.pagamentos=0 THEN d.valor ELSE d.pagamentos END,
        'saldo',d.saldo,'vencimento',d.vencimento,'vencido',d.saldo>0 AND d.vencimento<v_hoje,
        'status',CASE WHEN d.status='pago' THEN 'pago' WHEN d.pagamentos>0 THEN 'parcialmente_pago' ELSE 'aberto' END,
        'origem',d.origem_caixa,'tipo',coalesce(d.cp_tipo,'legado'),'parcela',d.cp_parcela,'quantidade',d.cp_quantidade,
        'observacoes',d.observacoes,'historico',coalesce((SELECT jsonb_agg(jsonb_build_object(
          'id',p.id,'valor',p.valor,'em',p.pago_em,'usuario',coalesce(pf.nome,p.pago_por::text),
          'caixa',jsonb_build_object('tipo_caixa',c.tipo_caixa,'numero',c.numero),
          'formas',(SELECT jsonb_agg(jsonb_build_object('forma',f.forma_pagamento,'valor',f.valor) ORDER BY f.ordem)
            FROM public.despesas_pagamentos_formas f WHERE f.empresa_id=v_empresa AND f.pagamento_id=p.id)) ORDER BY p.pago_em,p.id)
          FROM public.despesas_pagamentos p JOIN public.caixas c ON c.empresa_id=p.empresa_id AND c.id=p.caixa_id
          LEFT JOIN public.perfis pf ON pf.id=p.pago_por AND pf.empresa_id=v_empresa
          WHERE p.empresa_id=v_empresa AND p.despesa_id=d.id),'[]'::jsonb)) AS j
      FROM filtradas d ORDER BY d.vencimento NULLS LAST,d.id LIMIT 100 OFFSET p_offset
    ) x),'[]'::jsonb) INTO v_total,v_vencidas,v_proximas,v_itens;
  RETURN jsonb_build_object('itens',v_itens,'total',v_total,'vencidas',v_vencidas,'proximas',v_proximas,'hoje',v_hoje);
END;
$function$

-- public.contas_pagar_pagar(p_despesa uuid, p_pagamentos jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.contas_pagar_pagar(p_despesa uuid, p_pagamentos jsonb, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_d public.despesas%rowtype; v_c public.caixas%rowtype;
  v_p public.despesas_pagamentos%rowtype; v_soma numeric; v_pago numeric; v_formas jsonb; v_req jsonb;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  IF p_chave IS NULL OR p_despesa IS NULL THEN RAISE EXCEPTION 'Conta e chave obrigatórias.'; END IF;
  IF EXISTS(SELECT 1 FROM private.venda_mista_validar_pagamentos(p_pagamentos) x WHERE x.forma_pagamento IN ('Outros','Cartão de Crédito')) THEN
    RAISE EXCEPTION 'Use Dinheiro, Pix ou Cartão de Débito. Crédito exige controle de fatura e está bloqueado nesta etapa.';
  END IF;
  SELECT sum(x.valor),jsonb_agg(jsonb_build_object('forma_pagamento',x.forma_pagamento,'valor',x.valor) ORDER BY x.ordem)
    INTO v_soma,v_formas FROM private.venda_mista_validar_pagamentos(p_pagamentos) x;
  IF v_soma IS NULL OR v_soma<=0 THEN RAISE EXCEPTION 'Informe valor positivo.'; END IF;
  v_req:=jsonb_build_object('despesa',p_despesa,'formas',v_formas);
  PERFORM pg_advisory_xact_lock(hashtextextended('cp_pagar:'||v_empresa||':'||p_chave,0));
  SELECT * INTO v_p FROM public.despesas_pagamentos WHERE empresa_id=v_empresa AND chave_idempotencia=p_chave;
  IF FOUND THEN
    IF v_p.solicitacao IS DISTINCT FROM v_req THEN RAISE EXCEPTION 'Chave utilizada para outro pagamento.'; END IF;
    SELECT * INTO v_c FROM public.caixas WHERE empresa_id=v_empresa AND id=v_p.caixa_id;
    RETURN jsonb_build_object('pagamento_id',v_p.id,'valor',v_p.valor,'repetida',true,
      'caixa',jsonb_build_object('tipo_caixa',v_c.tipo_caixa,'numero',v_c.numero));
  END IF;
  BEGIN
    SELECT * INTO v_d FROM public.despesas WHERE empresa_id=v_empresa AND id=p_despesa FOR UPDATE;
    IF NOT FOUND OR v_d.status='pago' THEN RAISE EXCEPTION 'Conta inexistente ou já paga.'; END IF;
    IF v_d.origem_caixa IS NULL THEN RAISE EXCEPTION 'Defina a origem financeira desta conta antes de pagar.'; END IF;
    IF v_d.origem_caixa='GASTRONOMIA' THEN PERFORM private.gastronomia_exigir('gastronomia_caixa'); END IF;
    SELECT coalesce(sum(valor),0) INTO v_pago FROM public.despesas_pagamentos WHERE empresa_id=v_empresa AND despesa_id=v_d.id;
    IF v_soma>v_d.valor-v_pago THEN RAISE EXCEPTION 'Pagamento maior que o saldo pendente.'; END IF;
    -- Mesmo lock das vendas e recebimentos: o fechamento espera esta transação concluir.
    SELECT * INTO v_c FROM public.caixas WHERE empresa_id=v_empresa AND tipo_caixa=v_d.origem_caixa AND status='aberto' FOR SHARE;
    IF NOT FOUND THEN RAISE EXCEPTION 'Abra o Caixa % para pagar esta conta.',v_d.origem_caixa USING ERRCODE='CX001'; END IF;
    INSERT INTO public.despesas_pagamentos(empresa_id,despesa_id,caixa_id,valor,pago_por,chave_idempotencia,solicitacao)
      VALUES(v_empresa,v_d.id,v_c.id,v_soma,auth.uid(),p_chave,v_req) RETURNING * INTO v_p;
    INSERT INTO public.despesas_pagamentos_formas(empresa_id,pagamento_id,ordem,forma_pagamento,valor)
      SELECT v_empresa,v_p.id,x.ordem,x.forma_pagamento,x.valor FROM private.venda_mista_validar_pagamentos(p_pagamentos) x;
    UPDATE public.despesas SET status=CASE WHEN v_pago+v_soma=valor THEN 'pago' ELSE 'pendente' END,
      pago_em=CASE WHEN v_pago+v_soma=valor THEN (now() AT TIME ZONE 'America/Sao_Paulo')::date ELSE NULL END
      WHERE empresa_id=v_empresa AND id=v_d.id;
    RETURN jsonb_build_object('pagamento_id',v_p.id,'valor',v_soma,'saldo',v_d.valor-v_pago-v_soma,'repetida',false,
      'caixa',jsonb_build_object('tipo_caixa',v_c.tipo_caixa,'numero',v_c.numero));
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION USING ERRCODE=SQLSTATE,MESSAGE=SQLERRM,DETAIL='CP_ETAPA3_SEM_PAGAMENTO';
  END;
END;
$function$

-- public.contas_pagar_preparar(p_despesa uuid)
CREATE OR REPLACE FUNCTION public.contas_pagar_preparar(p_despesa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_d public.despesas%rowtype; v_c public.caixas%rowtype; v_pago numeric;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  SELECT * INTO v_d FROM public.despesas WHERE empresa_id=v_empresa AND id=p_despesa;
  IF NOT FOUND OR v_d.status='pago' THEN RAISE EXCEPTION 'Conta não encontrada ou já paga.'; END IF;
  IF v_d.origem_caixa IS NULL THEN RAISE EXCEPTION 'Defina explicitamente a origem PDV/BAR desta conta antiga antes de pagar.'; END IF;
  SELECT * INTO v_c FROM public.caixas WHERE empresa_id=v_empresa AND tipo_caixa=v_d.origem_caixa AND status='aberto';
  IF NOT FOUND THEN RAISE EXCEPTION 'Abra o Caixa % para pagar esta conta.',v_d.origem_caixa USING ERRCODE='CX001'; END IF;
  SELECT coalesce(sum(valor),0) INTO v_pago FROM public.despesas_pagamentos WHERE empresa_id=v_empresa AND despesa_id=v_d.id;
  RETURN jsonb_build_object('id',v_d.id,'descricao',v_d.descricao,'valor_original',v_d.valor,'valor_pago',v_pago,
    'saldo',v_d.valor-v_pago,'caixa',jsonb_build_object('id',v_c.id,'tipo_caixa',v_c.tipo_caixa,'numero',v_c.numero));
END;
$function$

-- public.contas_receber_cancelar(p_titulo_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.contas_receber_cancelar(p_titulo_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_tit     public.contas_receber%rowtype;
begin
  if not private.perm('financeiro') then
    raise exception 'Você não tem permissão para cancelar contas a receber.' using errcode = '42501';
  end if;
  if p_titulo_id is null then
    raise exception 'Informe o título.';
  end if;
  if v_motivo is null or length(v_motivo) < 3 or length(v_motivo) > 200 then
    raise exception 'Informe o motivo do cancelamento (3 a 200 caracteres).';
  end if;

  select * into v_tit
    from public.contas_receber cr
   where cr.id = p_titulo_id and cr.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Título não encontrado.';
  end if;
  if v_tit.status = 'cancelado' then
    return jsonb_build_object('titulo_id', v_tit.id, 'ja_cancelado', true);
  end if;
  if v_tit.status <> 'aberto' then
    raise exception 'Só é possível cancelar um título totalmente em aberto (este está %).', v_tit.status;
  end if;

  update public.contas_receber
     set status = 'cancelado', saldo_aberto = 0, cancelado_em = now(),
         cancelado_por = (select auth.uid()), motivo_cancelamento = v_motivo
   where id = v_tit.id and empresa_id = v_empresa;

  return jsonb_build_object('titulo_id', v_tit.id, 'ja_cancelado', false);
end;
$function$

-- public.contas_receber_listar(p_cliente_id uuid, p_status text, p_vencimento_ate date, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.contas_receber_listar(p_cliente_id uuid DEFAULT NULL::uuid, p_status text DEFAULT 'aberto'::text, p_vencimento_ate date DEFAULT NULL::date, p_limite integer DEFAULT 200, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_status   text := lower(btrim(coalesce(p_status, 'aberto')));
  v_hoje     date := private.pdv_hoje();
  v_limite   integer := least(greatest(coalesce(p_limite, 200), 1), 500);
  v_offset   integer := greatest(coalesce(p_offset, 0), 0);
  v_titulos  jsonb;
  v_qtd      bigint;
  v_soma     numeric;
begin
  if not private.perm_alguma(array['financeiro','relatorios','dashboard']::text[]) then
    raise exception 'Você não tem permissão para ver contas a receber.' using errcode = '42501';
  end if;
  if v_status not in ('aberto', 'pago', 'cancelado', 'todos') then
    raise exception 'Status inválido (use aberto, pago, cancelado ou todos). "aberto" inclui parcialmente pago.';
  end if;

  -- totais do filtro inteiro (independente da página)
  select count(*), coalesce(sum(cr.saldo_aberto), 0)
    into v_qtd, v_soma
    from public.contas_receber cr
   where cr.empresa_id = v_empresa
     and (p_cliente_id is null or cr.cliente_id = p_cliente_id)
     and (p_vencimento_ate is null or cr.vencimento <= p_vencimento_ate)
     and case v_status when 'aberto' then cr.status in ('aberto', 'parcialmente_pago')
                       when 'pago' then cr.status = 'pago'
                       when 'cancelado' then cr.status = 'cancelado'
                       else true end;

  select coalesce(jsonb_agg(jsonb_build_object(
           'titulo_id',      t.id,
           'cliente_id',     t.cliente_id,
           'cliente_nome',   t.cliente_nome,
           'venda_id',       t.venda_id,
           'numero_venda',   t.numero_venda,
           'venda_cancelada',     (t.venda_cancelada_em is not null),
           'venda_cancelada_em',  t.venda_cancelada_em,
           'origem',         t.origem,
           'tipo_caixa', private.contas_receber_tipo_caixa(t.id,v_empresa),
           'valor_original', t.valor_original,
           'saldo_aberto',   t.saldo_aberto,
           'vencimento',     t.vencimento,
           'status',         t.status,
           'vencido',        (t.status in ('aberto', 'parcialmente_pago') and t.vencimento < v_hoje),
           'criado_em',      t.criado_em,
           'quitado_em',     t.quitado_em,
           'recebimento_id', t.recebimento_id,
           'recebimentos', t.historico_recebimentos
         ) order by t.vencimento, t.criado_em, t.id), '[]'::jsonb)
    into v_titulos
    from (
      select cr.*, cl.nome as cliente_nome, v.numero_venda, v.cancelada_em as venda_cancelada_em, rt.recebimento_id,
        (select coalesce(jsonb_agg(jsonb_build_object('id',r.id,'valor',x.valor_baixado,'saldo_depois',x.saldo_depois,
          'recebido_em',r.recebido_em,'caixa_tipo',cx.tipo_caixa,'caixa_numero',cx.numero,
          'usuario',coalesce(pf.nome,r.recebido_por::text),
          'formas',(select coalesce(jsonb_agg(jsonb_build_object('forma',f.forma_pagamento,'valor',f.valor) order by f.ordem),'[]'::jsonb)
            from public.contas_receber_recebimentos_formas f where f.recebimento_id=r.id and f.empresa_id=v_empresa))
          order by r.recebido_em,x.id),'[]'::jsonb)
         from public.contas_receber_recebimentos_titulos x
         join public.contas_receber_recebimentos r on r.id=x.recebimento_id and r.empresa_id=x.empresa_id
         left join public.caixas cx on cx.id=r.caixa_id and cx.empresa_id=r.empresa_id
         left join public.perfis pf on pf.id=r.recebido_por and pf.empresa_id=r.empresa_id
         where x.empresa_id=v_empresa and x.titulo_id=cr.id) as historico_recebimentos
        from public.contas_receber cr
        join public.clientes cl on cl.empresa_id = cr.empresa_id and cl.id = cr.cliente_id
        join public.vendas v    on v.empresa_id = cr.empresa_id and v.id = cr.venda_id
        left join lateral (
          select x.recebimento_id
            from public.contas_receber_recebimentos_titulos x
           where x.empresa_id = cr.empresa_id and x.titulo_id = cr.id
           order by x.criado_em desc, x.id desc
           limit 1) rt on true
       where cr.empresa_id = v_empresa
         and (p_cliente_id is null or cr.cliente_id = p_cliente_id)
         and (p_vencimento_ate is null or cr.vencimento <= p_vencimento_ate)
         and case v_status when 'aberto' then cr.status in ('aberto', 'parcialmente_pago')
                           when 'pago' then cr.status = 'pago'
                           when 'cancelado' then cr.status = 'cancelado'
                           else true end
       order by cr.vencimento, cr.criado_em, cr.id
       limit v_limite offset v_offset
    ) t;

  return jsonb_build_object('titulos', v_titulos, 'total_registros', v_qtd, 'soma_saldo_aberto', v_soma,
                            'limite', v_limite, 'offset', v_offset);
end;
$function$

-- public.contas_receber_preparar(p_titulos uuid[])
CREATE OR REPLACE FUNCTION public.contas_receber_preparar(p_titulos uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa();
  v_qtd integer; v_clientes integer; v_tipos integer; v_invalidos integer;
  v_cliente uuid; v_tipo text; v_caixa public.caixas%rowtype; v_itens jsonb; v_total numeric;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão para receber contas.' USING ERRCODE='42501'; END IF;
  IF p_titulos IS NULL OR cardinality(p_titulos) NOT BETWEEN 1 AND 200
    OR EXISTS(SELECT 1 FROM unnest(p_titulos) x WHERE x IS NULL)
    OR (SELECT count(DISTINCT x) FROM unnest(p_titulos) x) <> cardinality(p_titulos) THEN
    RAISE EXCEPTION 'Selecione de 1 a 200 títulos distintos.';
  END IF;
  SELECT count(*), count(DISTINCT t.cliente_id), count(DISTINCT t.tipo),
    count(*) FILTER(WHERE t.tipo IS NULL OR t.status NOT IN ('aberto','parcialmente_pago') OR t.saldo_aberto <= 0),
    min(t.cliente_id::text)::uuid, min(t.tipo), sum(t.saldo_aberto)
  INTO v_qtd,v_clientes,v_tipos,v_invalidos,v_cliente,v_tipo,v_total
  FROM (SELECT cr.*, private.contas_receber_tipo_caixa(cr.id,v_empresa) AS tipo
        FROM public.contas_receber cr WHERE cr.empresa_id=v_empresa AND cr.id=ANY(p_titulos)) t;
  IF v_qtd <> cardinality(p_titulos) THEN RAISE EXCEPTION 'Título não encontrado nesta empresa.'; END IF;
  IF v_invalidos > 0 THEN RAISE EXCEPTION 'Há título quitado, cancelado ou com origem de caixa não identificável/divergente. Confira antes de receber.'; END IF;
  IF v_clientes <> 1 THEN RAISE EXCEPTION 'Selecione títulos de um único cliente.'; END IF;
  IF v_tipos <> 1 THEN RAISE EXCEPTION 'Não misture títulos PDV e BAR. Faça operações separadas.'; END IF;
  SELECT * INTO v_caixa FROM public.caixas c
    WHERE c.empresa_id=v_empresa AND c.tipo_caixa=v_tipo AND c.status='aberto';
  IF NOT FOUND THEN RAISE EXCEPTION 'Abra o Caixa % para receber estes títulos.',v_tipo USING ERRCODE='CX001'; END IF;
  SELECT jsonb_agg(jsonb_build_object('titulo_id',cr.id,'numero_venda',v.numero_venda,
    'valor_original',cr.valor_original,'valor_recebido',cr.valor_original-cr.saldo_aberto,'saldo_aberto',cr.saldo_aberto)
    ORDER BY cr.vencimento,cr.criado_em,cr.id) INTO v_itens
  FROM public.contas_receber cr JOIN public.vendas v ON v.id=cr.venda_id AND v.empresa_id=cr.empresa_id
  WHERE cr.empresa_id=v_empresa AND cr.id=ANY(p_titulos);
  RETURN jsonb_build_object('cliente_id',v_cliente,
    'cliente_nome',(SELECT cl.nome FROM public.clientes cl WHERE cl.id=v_cliente AND cl.empresa_id=v_empresa),
    'tipo_caixa',v_tipo,'caixa',jsonb_build_object('id',v_caixa.id,'numero',v_caixa.numero,'tipo_caixa',v_tipo),
    'titulos',v_itens,'saldo_total',v_total);
END;
$function$

-- public.contas_receber_receber(p_titulos uuid[], p_pagamentos jsonb, p_chave_idempotencia text)
CREATE OR REPLACE FUNCTION public.contas_receber_receber(p_titulos uuid[], p_pagamentos jsonb, p_chave_idempotencia text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa();
  v_chave text := btrim(coalesce(p_chave_idempotencia,''));
  v_rec public.contas_receber_recebimentos%rowtype;
  v_solicitacao jsonb; v_formas jsonb; v_soma numeric; v_info jsonb;
  v_tipo text; v_caixa uuid; v_cliente uuid; v_restante numeric; v_baixa numeric;
  v_rateio jsonb := '[]'::jsonb; r record;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão para receber contas.' USING ERRCODE='42501'; END IF;
  IF length(v_chave) NOT BETWEEN 8 AND 100 THEN RAISE EXCEPTION 'Chave de recebimento inválida (8 a 100 caracteres).'; END IF;
  IF p_titulos IS NULL OR cardinality(p_titulos) NOT BETWEEN 1 AND 200
    OR EXISTS(SELECT 1 FROM unnest(p_titulos) x WHERE x IS NULL)
    OR (SELECT count(DISTINCT x) FROM unnest(p_titulos) x) <> cardinality(p_titulos) THEN
    RAISE EXCEPTION 'Selecione de 1 a 200 títulos distintos.';
  END IF;
  IF EXISTS(SELECT 1 FROM private.venda_mista_validar_pagamentos(p_pagamentos) x WHERE x.forma_pagamento='Outros') THEN
    RAISE EXCEPTION 'Use Dinheiro, Pix, Cartão de Débito ou Cartão de Crédito.';
  END IF;
  SELECT sum(x.valor),jsonb_agg(jsonb_build_object('forma_pagamento',x.forma_pagamento,'valor',x.valor) ORDER BY x.ordem)
  INTO v_soma,v_formas FROM private.venda_mista_validar_pagamentos(p_pagamentos) x;
  IF v_soma IS NULL OR v_soma <= 0 THEN RAISE EXCEPTION 'Informe um valor recebido maior que zero.'; END IF;
  v_solicitacao := jsonb_build_object('titulos',(SELECT jsonb_agg(x ORDER BY x) FROM unnest(p_titulos) x),'pagamentos',v_formas);
  PERFORM pg_advisory_xact_lock(hashtextextended('contas_receber_receber:'||v_empresa::text||':'||v_chave,0));
  SELECT * INTO v_rec FROM public.contas_receber_recebimentos x WHERE x.empresa_id=v_empresa AND x.chave_idempotencia=v_chave;
  IF FOUND THEN
    IF v_rec.solicitacao IS DISTINCT FROM v_solicitacao THEN
      RAISE EXCEPTION 'Chave já utilizada por outra operação ou recebimento legado. Confira o histórico; não reutilize a chave.';
    END IF;
    RETURN jsonb_build_object(
    'recebimento_id', v_rec.id, 'cliente_id', v_rec.cliente_id, 'valor_total', v_rec.valor_total,
    'quantidade_titulos', v_rec.quantidade_titulos, 'recebido_em', v_rec.recebido_em, 'repetida', true,
    'caixa', (SELECT jsonb_build_object('id', c.id, 'numero', c.numero, 'tipo_caixa', c.tipo_caixa)
              FROM public.caixas c WHERE c.id = v_rec.caixa_id AND c.empresa_id = v_empresa),
    'titulos', (SELECT coalesce(jsonb_agg(t.titulo_id ORDER BY t.titulo_id), '[]'::jsonb)
                FROM public.contas_receber_recebimentos_titulos t WHERE t.recebimento_id = v_rec.id AND t.empresa_id = v_empresa),
    'rateio', (SELECT coalesce(jsonb_agg(jsonb_build_object('titulo_id',t.titulo_id,'valor',t.valor_baixado,
                  'saldo_antes',t.saldo_antes,'saldo_depois',t.saldo_depois) ORDER BY t.criado_em,t.id), '[]'::jsonb)
                FROM public.contas_receber_recebimentos_titulos t WHERE t.recebimento_id = v_rec.id AND t.empresa_id = v_empresa));
  END IF;

  BEGIN -- Qualquer falha aqui garante que esta chave não confirmou recebimento novo.
  -- Ordem fixa dos locks protege contra concorrência e ultrapassagem de saldo.
  PERFORM 1 FROM public.contas_receber cr WHERE cr.empresa_id=v_empresa AND cr.id=ANY(p_titulos) ORDER BY cr.id FOR UPDATE;
  v_info := public.contas_receber_preparar(p_titulos);
  IF v_soma > (v_info->>'saldo_total')::numeric THEN RAISE EXCEPTION 'O valor recebido supera o saldo em aberto.'; END IF;
  v_tipo := v_info->>'tipo_caixa'; v_cliente := (v_info->>'cliente_id')::uuid;
  -- Receber exige Financeiro; não concede acesso administrativo ao caixa.
  -- O caixa não vem do cliente/API. FOR SHARE impede fechamento durante a operação.
  SELECT c.id INTO v_caixa FROM public.caixas c
    WHERE c.empresa_id=v_empresa AND c.tipo_caixa=v_tipo AND c.status='aberto' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Abra o Caixa % para receber estes títulos.',v_tipo USING ERRCODE='CX001'; END IF;

  -- Rateio determinístico: vencimento, criação e ID; o saldo de cada título nunca fica negativo.
  v_restante := v_soma;
  FOR r IN SELECT cr.id,cr.saldo_aberto FROM public.contas_receber cr
    WHERE cr.empresa_id=v_empresa AND cr.id=ANY(p_titulos) ORDER BY cr.vencimento,cr.criado_em,cr.id LOOP
    v_baixa := least(r.saldo_aberto,v_restante);
    IF v_baixa > 0 THEN
      v_rateio := v_rateio || jsonb_build_array(jsonb_build_object('titulo_id',r.id,'valor',v_baixa,
        'saldo_antes',r.saldo_aberto,'saldo_depois',r.saldo_aberto-v_baixa));
      v_restante := v_restante-v_baixa;
    END IF;
  END LOOP;
  IF v_restante <> 0 THEN RAISE EXCEPTION 'Rateio inconsistente; nada foi recebido.'; END IF;
  INSERT INTO public.contas_receber_recebimentos
    (empresa_id,cliente_id,valor_total,quantidade_titulos,recebido_por,chave_idempotencia,caixa_id,solicitacao)
  VALUES(v_empresa,v_cliente,v_soma,jsonb_array_length(v_rateio),(SELECT auth.uid()),v_chave,v_caixa,v_solicitacao)
  RETURNING * INTO v_rec;
  INSERT INTO public.contas_receber_recebimentos_formas(empresa_id,recebimento_id,ordem,forma_pagamento,valor)
  SELECT v_empresa,v_rec.id,x.ordem,x.forma_pagamento,x.valor FROM private.venda_mista_validar_pagamentos(p_pagamentos) x;
  FOR r IN SELECT * FROM jsonb_to_recordset(v_rateio) AS x(titulo_id uuid,valor numeric,saldo_antes numeric,saldo_depois numeric) LOOP
    INSERT INTO public.contas_receber_recebimentos_titulos
      (empresa_id,recebimento_id,titulo_id,valor_baixado,saldo_antes,saldo_depois)
    VALUES(v_empresa,v_rec.id,r.titulo_id,r.valor,r.saldo_antes,r.saldo_depois);
    UPDATE public.contas_receber cr SET saldo_aberto=r.saldo_depois,
      status=CASE WHEN r.saldo_depois=0 THEN 'pago' ELSE 'parcialmente_pago' END,
      quitado_em=CASE WHEN r.saldo_depois=0 THEN now() ELSE NULL END
      WHERE cr.empresa_id=v_empresa AND cr.id=r.titulo_id;
  END LOOP;
  RETURN jsonb_build_object(
    'recebimento_id', v_rec.id, 'cliente_id', v_rec.cliente_id, 'valor_total', v_rec.valor_total,
    'quantidade_titulos', v_rec.quantidade_titulos, 'recebido_em', v_rec.recebido_em, 'repetida', false,
    'caixa', (SELECT jsonb_build_object('id', c.id, 'numero', c.numero, 'tipo_caixa', c.tipo_caixa)
              FROM public.caixas c WHERE c.id = v_rec.caixa_id AND c.empresa_id = v_empresa),
    'titulos', (SELECT coalesce(jsonb_agg(t.titulo_id ORDER BY t.titulo_id), '[]'::jsonb)
                FROM public.contas_receber_recebimentos_titulos t WHERE t.recebimento_id = v_rec.id AND t.empresa_id = v_empresa),
    'rateio', (SELECT coalesce(jsonb_agg(jsonb_build_object('titulo_id',t.titulo_id,'valor',t.valor_baixado,
                  'saldo_antes',t.saldo_antes,'saldo_depois',t.saldo_depois) ORDER BY t.criado_em,t.id), '[]'::jsonb)
                FROM public.contas_receber_recebimentos_titulos t WHERE t.recebimento_id = v_rec.id AND t.empresa_id = v_empresa));
  EXCEPTION WHEN OTHERS THEN
    RAISE EXCEPTION USING ERRCODE=SQLSTATE, MESSAGE=SQLERRM, DETAIL='CR_ETAPA2_SEM_RECEBIMENTO';
  END;
END;
$function$

-- public.contas_receber_resumo(p_busca text)
CREATE OR REPLACE FUNCTION public.contas_receber_resumo(p_busca text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_busca   text := nullif(private.sem_acentos(btrim(coalesce(p_busca, ''))), '');
  v_hoje    date := private.pdv_hoje();
  v_clientes jsonb;
  v_totais   jsonb;
begin
  if not private.perm_alguma(array['financeiro','relatorios','dashboard']::text[]) then
    raise exception 'Você não tem permissão para ver contas a receber.' using errcode = '42501';
  end if;
  if v_busca is not null and length(v_busca) > 100 then
    raise exception 'Busca longa demais (máximo 100 caracteres).';
  end if;

  with agg as (
    select cr.cliente_id, cl.nome as cliente_nome,
           count(*)                                                     as qtd_titulos,
           sum(cr.saldo_aberto)                                         as saldo_aberto,
           coalesce(sum(cr.saldo_aberto) filter (where cr.vencimento < v_hoje), 0) as saldo_vencido,
           min(cr.vencimento)                                           as proximo_vencimento,
           count(*) filter (where vd.cancelada_em is not null)          as qtd_venda_cancelada,
           coalesce(sum(cr.saldo_aberto) filter (where vd.cancelada_em is not null), 0) as saldo_venda_cancelada
      from public.contas_receber cr
      join public.clientes cl on cl.empresa_id = cr.empresa_id and cl.id = cr.cliente_id
      join public.vendas vd   on vd.empresa_id = cr.empresa_id and vd.id = cr.venda_id
     where cr.empresa_id = v_empresa
       and cr.status in ('aberto', 'parcialmente_pago')
       and (v_busca is null or position(v_busca in private.sem_acentos(cl.nome)) > 0)
     group by cr.cliente_id, cl.nome
  )
  select coalesce((select jsonb_agg(jsonb_build_object(
                     'cliente_id', a.cliente_id, 'cliente_nome', a.cliente_nome, 'qtd_titulos', a.qtd_titulos,
                     'saldo_aberto', a.saldo_aberto, 'saldo_vencido', a.saldo_vencido,
                     'proximo_vencimento', a.proximo_vencimento,
                     'qtd_titulos_venda_cancelada', a.qtd_venda_cancelada) order by a.cliente_nome, a.cliente_id)
                   from (select * from agg order by cliente_nome, cliente_id limit 500) a), '[]'::jsonb),
         jsonb_build_object('clientes', (select count(*) from agg),
                            'qtd_titulos', coalesce((select sum(qtd_titulos) from agg), 0),
                            'saldo_aberto', coalesce((select sum(saldo_aberto) from agg), 0),
                            'saldo_vencido', coalesce((select sum(saldo_vencido) from agg), 0),
                            'qtd_titulos_venda_cancelada', coalesce((select sum(qtd_venda_cancelada) from agg), 0),
                            'saldo_venda_cancelada', coalesce((select sum(saldo_venda_cancelada) from agg), 0))
    into v_clientes, v_totais;

  return jsonb_build_object('totais', v_totais, 'clientes', v_clientes);
end;
$function$

-- public.criar_pacote_manual(p_cliente_id uuid, p_pet_id uuid, p_descricao text, p_sessoes_totais integer, p_data_inicio date, p_data_validade date, p_observacoes text)
CREATE OR REPLACE FUNCTION public.criar_pacote_manual(p_cliente_id uuid, p_pet_id uuid, p_descricao text, p_sessoes_totais integer, p_data_inicio date DEFAULT CURRENT_DATE, p_data_validade date DEFAULT NULL::date, p_observacoes text DEFAULT NULL::text)
 RETURNS pacotes_clientes
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_pacote  public.pacotes_clientes%rowtype;
begin
  -- empresa_id NUNCA vem do frontend: é sempre derivado do usuário autenticado.
  if not private.empresa_tem_modulo('pet') then
    raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('pacotes') then
    raise exception 'Você não tem permissão para cadastrar pacotes.' using errcode = '42501';
  end if;

  if p_sessoes_totais is null or p_sessoes_totais <= 0 then
    raise exception 'A quantidade de sessões deve ser maior que zero.';
  end if;
  if p_descricao is null or btrim(p_descricao) = '' then
    raise exception 'Informe uma descrição para o pacote.';
  end if;

  if p_cliente_id is null or not exists (
       select 1 from public.clientes c where c.id = p_cliente_id and c.empresa_id = v_empresa
     ) then
    raise exception 'Cliente não encontrado.';
  end if;

  if p_pet_id is null then
    raise exception 'Selecione o pet do pacote.';
  end if;
  if not exists (
       select 1 from public.pets p
        where p.id = p_pet_id and p.empresa_id = v_empresa and p.cliente_id = p_cliente_id
     ) then
    raise exception 'O pet informado não pertence a este cliente.';
  end if;

  if p_data_validade is not null and coalesce(p_data_inicio, current_date) is not null
     and p_data_validade < coalesce(p_data_inicio, current_date) then
    raise exception 'A validade não pode ser anterior à data de início.';
  end if;

  insert into public.pacotes_clientes
    (empresa_id, cliente_id, pet_id, produto_id, descricao, sessoes_totais, sessoes_usadas,
     data_inicio, data_validade, observacoes)
  values
    (v_empresa, p_cliente_id, p_pet_id, null, btrim(p_descricao), p_sessoes_totais, 0,
     coalesce(p_data_inicio, current_date), p_data_validade,
     nullif(btrim(coalesce(p_observacoes, '')), ''))
  returning * into v_pacote;

  return v_pacote;
end;
$function$

-- public.dadosjah_vault_criar_segredo(p_nome text, p_valor text)
CREATE OR REPLACE FUNCTION public.dadosjah_vault_criar_segredo(p_nome text, p_valor text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id uuid;
begin
  select vault.create_secret(p_valor, p_nome) into v_id;
  return v_id;
end;
$function$

-- public.dadosjah_vault_obter_segredo(p_secret_id uuid)
CREATE OR REPLACE FUNCTION public.dadosjah_vault_obter_segredo(p_secret_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_valor text;
begin
  select decrypted_secret into v_valor
    from vault.decrypted_secrets
   where id = p_secret_id;
  return v_valor;
end;
$function$

-- public.empresa_tem_modulo(p_modulo text)
CREATE OR REPLACE FUNCTION public.empresa_tem_modulo(p_modulo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select exists (
        select 1
        from public.empresa_modulos em
        join public.perfis p
          on p.empresa_id = em.empresa_id
        where p.id = auth.uid()
          and em.modulo = lower(trim(p_modulo))
          and em.ativo = true
    );
$function$

-- public.estornar_uso_pacote(p_uso_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.estornar_uso_pacote(p_uso_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS TABLE(total_sessoes integer, usadas_sessoes integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_uso     public.pacote_usos%rowtype;
  v_pacote  public.pacotes_clientes%rowtype;
begin
  if not private.empresa_tem_modulo('pet') then
    raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('pacotes') then
    raise exception 'Você não tem permissão para estornar utilizações de pacote.' using errcode = '42501';
  end if;

  select * into v_uso from public.pacote_usos pu
   where pu.id = p_uso_id and pu.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Utilização não encontrada.';
  end if;
  if v_uso.estornado then
    raise exception 'Esta utilização já foi estornada.';
  end if;

  select * into v_pacote from public.pacotes_clientes pc
   where pc.id = v_uso.pacote_id and pc.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Pacote não encontrado.';
  end if;
  if v_pacote.sessoes_usadas <= 0 then
    raise exception 'Este pacote não tem sessões usadas para estornar.';
  end if;

  update public.pacotes_clientes
     set sessoes_usadas = sessoes_usadas - 1
   where id = v_pacote.id and empresa_id = v_empresa;

  update public.pacote_usos
     set estornado = true,
         estornado_em = now(),
         estornado_por = auth.uid(),
         estorno_motivo = nullif(btrim(coalesce(p_motivo, '')), '')
   where id = p_uso_id and empresa_id = v_empresa;

  return query
    select pc.sessoes_totais, pc.sessoes_usadas
      from public.pacotes_clientes pc
     where pc.id = v_pacote.id and pc.empresa_id = v_empresa;
end;
$function$

-- public.fiscal_consulta_conciliar(p_consulta_id uuid, p_xml text, p_xml_divergencias jsonb, p_pdf text, p_xml_url text, p_pdf_url text, p_dh_recebimento timestamp with time zone, p_id_dfe text)
CREATE OR REPLACE FUNCTION public.fiscal_consulta_conciliar(p_consulta_id uuid, p_xml text, p_xml_divergencias jsonb, p_pdf text, p_xml_url text, p_pdf_url text, p_dh_recebimento timestamp with time zone, p_id_dfe text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c      public.fiscal_consultas_documento%rowtype;
  v_doc    public.documentos_fiscais%rowtype;
  v_par    public.fiscal_parametros_consulta%rowtype;
  v_cfg    public.configuracoes_fiscais%rowtype;
  v_tent   jsonb; v_ret jsonb; v_envios jsonb;
  v_cand   boolean; v_div jsonb; v_estado text; v_novo jsonb;
  v_chave  text; v_partes_ok boolean; v_tem_xml boolean; v_agora text := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
begin
  select * into v_c from public.fiscal_consultas_documento where id = p_consulta_id;
  if not found then raise exception 'Consulta não encontrada.'; end if;
  select * into v_doc from public.documentos_fiscais d
   where d.id = v_c.documento_fiscal_id and d.empresa_id = v_c.empresa_id and d.tipo_documento = 'nfce' for update;
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  select * into v_par from public.fiscal_parametros_consulta;
  select * into v_cfg from public.configuracoes_fiscais where empresa_id = v_c.empresa_id;
  v_ret    := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent   := case when jsonb_typeof(v_ret -> 'emissao_tentativa') = 'object' then v_ret -> 'emissao_tentativa' else '{}'::jsonb end;
  v_envios := case when jsonb_typeof(v_tent -> 'envios') = 'array' then v_tent -> 'envios' else '[]'::jsonb end;
  v_chave  := v_c.chave_resposta;
  v_tem_xml := nullif(btrim(coalesce(p_xml, '')), '') is not null;

  if v_c.classe = 'autorizada' then
    -- Revalidação da identidade NO BANCO (defesa em profundidade; não confia só no que a Edge classificou).
    v_cand := exists (select 1 from jsonb_array_elements(v_envios) e where e ->> 'chave_prevista' = v_chave);
    v_div := coalesce(v_c.divergencias, '[]'::jsonb) || coalesce(case when jsonb_typeof(p_xml_divergencias) = 'array' then p_xml_divergencias end, '[]'::jsonb);
    if not private.fiscal_chave_valida(v_chave) then v_div := v_div || '["chave_dv_invalido"]'::jsonb; end if;
    if substr(v_chave, 21, 2) <> '65' then v_div := v_div || '["modelo_diferente_de_65"]'::jsonb; end if;
    if substr(v_chave, 7, 14) is distinct from regexp_replace(coalesce(v_cfg.cnpj, ''), '\D', '', 'g') then v_div := v_div || '["cnpj_emitente_diferente"]'::jsonb; end if;
    if v_doc.serie is null or substr(v_chave, 23, 3)::integer is distinct from nullif(regexp_replace(v_doc.serie, '\D', '', 'g'), '')::integer then v_div := v_div || '["serie_diferente"]'::jsonb; end if;
    if v_doc.numero is null or substr(v_chave, 26, 9)::integer is distinct from nullif(regexp_replace(v_doc.numero, '\D', '', 'g'), '')::integer then v_div := v_div || '["numero_diferente"]'::jsonb; end if;
    if substr(v_chave, 36, 8) is distinct from (v_tent ->> 'cNF') then v_div := v_div || '["cNF_diferente"]'::jsonb; end if;
    if not v_cand then v_div := v_div || '["chave_diferente_da_prevista"]'::jsonb; end if;
    if v_c.identidade_ok is not true then v_div := v_div || '["identidade_nao_confirmada_pela_edge"]'::jsonb; end if;
    select coalesce(jsonb_agg(distinct x), '[]'::jsonb) into v_div from jsonb_array_elements(v_div) x;

    if v_doc.status = 'cancelada' or v_doc.status = 'rejeitada' or v_doc.status = 'nao_emitida' then
      v_div := v_div || jsonb_build_array('documento_em_estado_contraditorio_' || v_doc.status);
    end if;
    if v_doc.chave_acesso is not null and v_doc.chave_acesso <> v_chave then v_div := v_div || '["documento_ja_tem_outra_chave"]'::jsonb; end if;

    if jsonb_array_length(v_div) > 0 then
      update public.documentos_fiscais set atualizado_em = now(),
             retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('conciliacao', jsonb_build_object(
               'estado', 'divergente_requer_suporte', 'consulta_id', v_c.id, 'divergencias', v_div, 'em', v_agora)), true)
       where id = v_doc.id and empresa_id = v_doc.empresa_id;
      insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, mensagem, payload)
      values (v_doc.empresa_id, v_doc.id, 'conciliacao_divergente', v_doc.status,
              'ALERTA: a SEFAZ confirmou autorização, mas a identidade não confere — conciliação automática bloqueada.',
              jsonb_build_object('consulta_id', v_c.id, 'divergencias', v_div));
      return jsonb_build_object('estado', 'divergente_requer_suporte', 'status_documento', v_doc.status, 'divergencias', v_div);
    end if;

    if v_doc.status = 'autorizada' then
      -- repetição: só anexa XML/PDF que faltam (nunca troca chave/protocolo/XML existentes)
      if (v_doc.xml_conteudo is null and v_doc.xml_url is null) and (v_tem_xml or nullif(p_xml_url, '') is not null) then
        update public.documentos_fiscais set
               xml_conteudo = coalesce(xml_conteudo, case when v_tem_xml then p_xml end), xml_url = coalesce(xml_url, nullif(p_xml_url, '')),
               pdf_conteudo = coalesce(pdf_conteudo, nullif(p_pdf, '')), pdf_url = coalesce(pdf_url, nullif(p_pdf_url, '')),
               atualizado_em = now(),
               retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('conciliacao', jsonb_build_object(
                 'estado', 'autorizada_conciliada', 'xml_pendente', false, 'consulta_id', v_c.id, 'em', v_agora)), true)
         where id = v_doc.id and empresa_id = v_doc.empresa_id;
        insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
        values (v_doc.empresa_id, v_doc.id, 'conciliacao_fiscal', 'autorizada', v_c.c_stat, 'XML da NFC-e já autorizada recuperado pela consulta (nenhuma nota nova).', jsonb_build_object('consulta_id', v_c.id));
        return jsonb_build_object('estado', 'xml_recuperado', 'status_documento', 'autorizada', 'xml_pendente', false);
      end if;
      return jsonb_build_object('estado', 'ja_conciliada', 'status_documento', 'autorizada',
                                'xml_pendente', v_doc.xml_conteudo is null and v_doc.xml_url is null);
    end if;

    if v_doc.status <> 'processando' then
      return jsonb_build_object('estado', 'nada_a_fazer', 'status_documento', v_doc.status);
    end if;
    v_estado := case when v_tem_xml or nullif(p_xml_url, '') is not null then 'autorizada_conciliada' else 'autorizada_xml_pendente' end;
    begin
      update public.documentos_fiscais set
             status = 'autorizada', chave_acesso = v_chave, protocolo = v_c.n_prot, c_stat = coalesce(v_c.c_stat, '100'),
             id_dfe = coalesce(id_dfe, nullif(p_id_dfe, ''), nullif(v_c.id_dfe, '')), dh_recebimento = coalesce(dh_recebimento, p_dh_recebimento),
             tp_ambiente = coalesce(tp_ambiente, v_tent ->> 'tpAmb'),
             xml_conteudo = coalesce(xml_conteudo, case when v_tem_xml then p_xml end), xml_url = coalesce(xml_url, nullif(p_xml_url, '')),
             pdf_conteudo = coalesce(pdf_conteudo, nullif(p_pdf, '')), pdf_url = coalesce(pdf_url, nullif(p_pdf_url, '')),
             mensagem_rejeicao = null, atualizado_em = now(),
             retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object(
               'situacao', 'finalizada', 'finalizada_em', v_agora, 'c_stat', v_c.c_stat,
               'chave_prevista_confere', v_cand,
               'conciliacao', jsonb_build_object('estado', v_estado, 'xml_pendente', v_estado = 'autorizada_xml_pendente',
                                                  'consulta_id', v_c.id, 'origem', v_c.origem, 'em', v_agora,
                                                  'fora_de_prazo', v_c.fora_de_prazo)), true)
       where id = v_doc.id and empresa_id = v_doc.empresa_id and status = 'processando';
    exception when unique_violation then
      update public.documentos_fiscais set atualizado_em = now(),
             retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('conciliacao', jsonb_build_object(
               'estado', 'divergente_requer_suporte', 'consulta_id', v_c.id, 'divergencias', '["chave_ou_numero_ja_usado_por_outro_documento"]'::jsonb, 'em', v_agora)), true)
       where id = v_doc.id and empresa_id = v_doc.empresa_id;
      insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, mensagem, payload)
      values (v_doc.empresa_id, v_doc.id, 'conciliacao_divergente', 'processando', 'ALERTA: a chave de acesso já pertence a outro documento.', jsonb_build_object('consulta_id', v_c.id));
      return jsonb_build_object('estado', 'divergente_requer_suporte', 'status_documento', 'processando', 'divergencias', '["chave_ou_numero_ja_usado_por_outro_documento"]'::jsonb);
    end;
    insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
    values (v_doc.empresa_id, v_doc.id, 'conciliacao_fiscal', 'autorizada', v_c.c_stat,
            case when v_estado = 'autorizada_conciliada' then 'NFC-e autorizada confirmada pela consulta: documento existente atualizado (nenhuma nota nova).'
                 else 'NFC-e autorizada confirmada pela consulta, XML ainda indisponível: documento existente atualizado (nenhuma nota nova).' end,
            jsonb_build_object('consulta_id', v_c.id, 'origem', v_c.origem, 'estado', v_estado, 'chave', v_chave, 'protocolo', v_c.n_prot));
    return jsonb_build_object('estado', v_estado, 'status_documento', 'autorizada', 'xml_pendente', v_estado = 'autorizada_xml_pendente');
  end if;

  if v_c.classe in ('denegada', 'cancelada') then
    if v_doc.status <> 'processando' then
      return jsonb_build_object('estado', 'nada_a_fazer', 'status_documento', v_doc.status);
    end if;
    v_div := coalesce(v_c.divergencias, '[]'::jsonb);
    if v_c.identidade_ok is not true or jsonb_array_length(v_div) > 0 or substr(v_chave, 7, 14) is distinct from regexp_replace(coalesce(v_cfg.cnpj, ''), '\D', '', 'g') then
      update public.documentos_fiscais set atualizado_em = now(),
             retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('conciliacao', jsonb_build_object(
               'estado', 'divergente_requer_suporte', 'consulta_id', v_c.id, 'divergencias', v_div, 'em', v_agora)), true)
       where id = v_doc.id and empresa_id = v_doc.empresa_id;
      return jsonb_build_object('estado', 'divergente_requer_suporte', 'status_documento', v_doc.status);
    end if;
    v_estado := case when v_c.classe = 'denegada' then 'denegada_confirmada' else 'cancelada_na_sefaz_requer_suporte' end;
    update public.documentos_fiscais set
           chave_acesso = coalesce(chave_acesso, v_chave), protocolo = coalesce(protocolo, v_c.n_prot), c_stat = v_c.c_stat, atualizado_em = now(),
           mensagem_rejeicao = case when v_c.classe = 'denegada'
              then 'NFC-e DENEGADA pela SEFAZ: a numeração foi consumida. Não reemita; acione o suporte fiscal.'
              else 'NFC-e consta como CANCELADA na SEFAZ. Não reemita; acione o suporte fiscal.' end,
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object(
             'situacao', case when v_c.classe = 'denegada' then 'denegada' else coalesce(v_tent ->> 'situacao', 'desconhecida') end,
             'conciliacao', jsonb_build_object('estado', v_estado, 'consulta_id', v_c.id, 'em', v_agora)), true)
     where id = v_doc.id and empresa_id = v_doc.empresa_id and status = 'processando';
    insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
    values (v_doc.empresa_id, v_doc.id, 'conciliacao_fiscal', 'processando', v_c.c_stat, 'Consulta: NFC-e ' || v_c.classe || ' na SEFAZ. Documento permanece bloqueado.', jsonb_build_object('consulta_id', v_c.id, 'estado', v_estado));
    return jsonb_build_object('estado', v_estado, 'status_documento', 'processando');
  end if;

  if v_c.classe = 'rejeitada' then
    if not v_par.aceitar_rejeicao_dadosjah or v_doc.status <> 'processando' or v_c.identidade_ok is not true then
      return jsonb_build_object('estado', 'nada_a_fazer', 'status_documento', v_doc.status);
    end if;
    update public.documentos_fiscais set status = 'rejeitada', c_stat = v_c.c_stat, mensagem_rejeicao = coalesce(v_c.x_motivo, 'Rejeitada pela SEFAZ (confirmada por consulta).'),
           atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('situacao', 'finalizada', 'finalizada_em', v_agora, 'c_stat', v_c.c_stat,
             'conciliacao', jsonb_build_object('estado', 'rejeitada_confirmada', 'consulta_id', v_c.id, 'em', v_agora)), true)
     where id = v_doc.id and empresa_id = v_doc.empresa_id and status = 'processando';
    insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
    values (v_doc.empresa_id, v_doc.id, 'conciliacao_fiscal', 'rejeitada', v_c.c_stat, 'Rejeição confirmada pela consulta.', jsonb_build_object('consulta_id', v_c.id));
    return jsonb_build_object('estado', 'rejeitada_confirmada', 'status_documento', 'rejeitada');
  end if;

  return jsonb_build_object('estado', 'sem_conciliacao', 'status_documento', v_doc.status);
end $function$

-- public.fiscal_consulta_iniciar(p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_consulta_iniciar(p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para consultar documentos fiscais.' using errcode = '42501';
  end if;
  return private.fiscal_consulta_iniciar(p_documento_fiscal_id);
end $function$

-- public.fiscal_consulta_iniciar_srv(p_empresa_id uuid, p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_consulta_iniciar_srv(p_empresa_id uuid, p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  return private.fiscal_consulta_iniciar_emp(p_empresa_id, p_documento_fiscal_id);
end $function$

-- public.fiscal_consulta_registrar(p_empresa_id uuid, p_documento_fiscal_id uuid, p_usuario_id uuid, p_lock_token uuid, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_consulta_registrar(p_empresa_id uuid, p_documento_fiscal_id uuid, p_usuario_id uuid, p_lock_token uuid, p_dados jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_doc   public.documentos_fiscais%rowtype;
  v_par   public.fiscal_parametros_consulta%rowtype;
  v_tent  jsonb;
  v_cands text[];
  v_id    uuid;
  v_classe text := p_dados ->> 'classe';
  v_origem text := p_dados ->> 'origem';
  v_cstat  text := nullif(p_dados ->> 'c_stat', '');
  v_chave_resp text := nullif(p_dados ->> 'chave_resposta', '');
  v_chave_cons text := nullif(p_dados ->> 'chave_consultada', '');
  v_tp text := p_dados ->> 'tp_amb';
  v_xml_hash text := nullif(p_dados ->> 'xml_sha256', '');
begin
  if p_dados is null or jsonb_typeof(p_dados) <> 'object' then raise exception 'FISCAL_CONSULTA_INVALIDA: dados ausentes.'; end if;
  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = p_empresa_id and d.tipo_documento = 'nfce';
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  if not exists (select 1 from public.fiscal_consulta_locks l
                  where l.documento_fiscal_id = v_doc.id and l.empresa_id = p_empresa_id and l.token = p_lock_token and l.expira_em > now()) then
    raise exception 'FISCAL_CONSULTA_SEM_LEASE: a consulta não está autorizada (lease inexistente ou expirado).';
  end if;
  select * into v_par from public.fiscal_parametros_consulta;
  v_tent  := case when jsonb_typeof(v_doc.retorno_provedor -> 'emissao_tentativa') = 'object' then v_doc.retorno_provedor -> 'emissao_tentativa' else '{}'::jsonb end;
  select coalesce(array_agg(distinct e ->> 'chave_prevista'), '{}') into v_cands
    from jsonb_array_elements(case when jsonb_typeof(v_tent -> 'envios') = 'array' then v_tent -> 'envios' else '[]'::jsonb end) e
   where private.fiscal_chave_valida(e ->> 'chave_prevista');
  if v_tp is distinct from coalesce(v_tent ->> 'tpAmb', v_doc.tp_ambiente) then
    raise exception 'FISCAL_CONSULTA_INVALIDA: ambiente da consulta diferente do ambiente da tentativa.';
  end if;
  if v_chave_cons is not null and not private.fiscal_chave_valida(v_chave_cons) then
    raise exception 'FISCAL_CONSULTA_INVALIDA: chave consultada inválida (DV).';
  end if;
  if v_classe = 'autorizada' then
    if v_cstat not in ('100', '150') or nullif(p_dados ->> 'n_prot', '') is null or not private.fiscal_chave_valida(v_chave_resp) then
      raise exception 'FISCAL_CONSULTA_INVALIDA: "autorizada" exige cStat 100/150, protocolo e chave de acesso válida.';
    end if;
  elsif v_classe in ('cancelada', 'denegada') then
    if not private.fiscal_chave_valida(v_chave_resp) then
      raise exception 'FISCAL_CONSULTA_INVALIDA: "%" exige chave de acesso válida.', v_classe;
    end if;
  elsif v_classe = 'nao_encontrada' then
    if v_origem <> 'sefaz_direta' or v_cstat is distinct from '217' or v_chave_cons is null or not (v_chave_cons = any (v_cands)) then
      raise exception 'FISCAL_CONSULTA_INVALIDA: "não encontrada" só vale na consulta DIRETA na SEFAZ, com cStat 217, de uma chave prevista deste documento.';
    end if;
  elsif v_classe = 'rejeitada' then
    if v_origem <> 'dadosjah_idexternal' or not v_par.aceitar_rejeicao_dadosjah then
      raise exception 'FISCAL_CONSULTA_INVALIDA: rejeição só é registrada como evidência com o parâmetro aceitar_rejeicao_dadosjah ligado.';
    end if;
  end if;
  insert into public.fiscal_consultas_documento (
    empresa_id, documento_fiscal_id, usuario_id, origem, chave_consultada, tp_amb, http_status, c_stat, x_motivo, classe,
    motivo, n_prot, chave_resposta, id_dfe, identidade_ok, divergencias, tem_xml, xml_sha256, fora_de_prazo,
    contrato_confirmado_por, resumo, janela_desde)
  values (
    p_empresa_id, v_doc.id, p_usuario_id, v_origem, v_chave_cons, v_tp, nullif(p_dados ->> 'http_status', '')::integer, v_cstat,
    left(p_dados ->> 'x_motivo', 300), v_classe, left(p_dados ->> 'motivo', 120), nullif(p_dados ->> 'n_prot', ''), v_chave_resp,
    left(p_dados ->> 'id_dfe', 80), nullif(p_dados ->> 'identidade_ok', '')::boolean,
    case when jsonb_typeof(p_dados -> 'divergencias') = 'array' then p_dados -> 'divergencias' else '[]'::jsonb end,
    coalesce((p_dados ->> 'tem_xml')::boolean, false), v_xml_hash, coalesce((p_dados ->> 'fora_de_prazo')::boolean, false),
    left(p_dados ->> 'contrato_confirmado_por', 200),
    case when jsonb_typeof(p_dados -> 'resumo') = 'object' then p_dados -> 'resumo' else '{}'::jsonb end,
    nullif(v_tent ->> 'envio_iniciado_em', '')::timestamptz)
  returning id into v_id;
  insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
  values (p_empresa_id, v_doc.id, 'consulta_fiscal', v_doc.status, v_cstat,
          'Consulta fiscal (' || v_origem || '): ' || v_classe,
          jsonb_build_object('consulta_id', v_id, 'origem', v_origem, 'classe', v_classe, 'motivo', p_dados ->> 'motivo', 'por', p_usuario_id));
  return v_id;
end $function$

-- public.fiscal_contingencia_aplicar_resultado(p_empresa_id uuid, p_ctg_documento_id uuid, p_lease_token uuid, p_origem text, p_resultado jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_aplicar_resultado(p_empresa_id uuid, p_ctg_documento_id uuid, p_lease_token uuid, p_origem text, p_resultado jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_classe text := p_resultado ->> 'classe';
  v_cstat text := nullif(p_resultado ->> 'c_stat', '');
  v_xmot text := left(p_resultado ->> 'x_motivo', 300);
  v_prot text := nullif(p_resultado ->> 'n_prot', '');
  v_http integer := nullif(p_resultado ->> 'http_status', '')::integer;
  v_ret jsonb; v_tent jsonb; v_envios jsonb; v_novo text; v_res text; v_fora boolean; v_dhrec timestamptz; v_xmlauth text;
begin
  if p_origem is null or p_origem not in ('transmissao', 'consulta') then raise exception 'Origem inválida.'; end if;
  if v_classe is null or v_classe not in ('autorizada', 'rejeitada', 'denegada', 'desconhecida', 'nao_enviado') then
    raise exception 'Classe de resultado inválida.';
  end if;
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  select * into v_doc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = p_empresa_id for update;
  if p_origem = 'transmissao' then
    if v_c.status not in ('transmitindo', 'resultado_desconhecido') or v_c.lease_token is distinct from p_lease_token or p_lease_token is null then
      raise exception 'FISCAL_CTG_ESTADO: resultado de transmissão sem lease válido para o documento (estado "%").', v_c.status;
    end if;
  else
    if v_c.status not in ('resultado_desconhecido', 'danfe_impresso', 'transmitindo') or v_classe = 'nao_enviado' then
      raise exception 'FISCAL_CTG_ESTADO: resultado de consulta não se aplica ao estado "%".', v_c.status;
    end if;
    if v_c.status = 'transmitindo' and v_c.lease_expira > now() then
      raise exception 'FISCAL_CTG_EM_ANDAMENTO: transmissão em andamento — aguarde.';
    end if;
  end if;
  v_ret := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent := coalesce(v_ret -> 'emissao_tentativa', '{}'::jsonb);

  if v_classe = 'autorizada' then
    v_dhrec := coalesce(nullif(p_resultado ->> 'dh_recebimento', '')::timestamptz, now());
    if coalesce(p_resultado ->> 'chave_resposta', '') is distinct from v_c.chave_acesso or not private.fiscal_chave_valida(v_c.chave_acesso) then
      raise exception 'FISCAL_AUTORIZACAO_SEM_PROVA: a chave devolvida não confere com a chave congelada do documento.';
    end if;
    if v_prot is null or v_prot !~ '^[0-9]{10,20}$' or v_cstat not in ('100', '150') then
      raise exception 'FISCAL_AUTORIZACAO_SEM_PROVA: autorização exige protocolo e cStat 100/150 (HTTP 201/"processed" NÃO é autorização).';
    end if;
    v_fora := v_cstat = '150' or now() > v_c.prazo_transmissao;
    v_xmlauth := nullif(p_resultado ->> 'xml_autorizado', '');
    update public.fiscal_contingencia_documentos
       set status = 'autorizado', protocolo = v_prot, c_stat = v_cstat, x_motivo = v_xmot, dh_autorizacao = v_dhrec, fora_de_prazo = v_fora,
           lease_token = null, lease_expira = null
     where id = v_c.id;
    update public.documentos_fiscais d
       set status = 'autorizada', chave_acesso = v_c.chave_acesso, protocolo = v_prot, c_stat = v_cstat, dh_recebimento = v_dhrec,
           tp_ambiente = v_c.tp_amb, dh_emissao = v_c.dh_emissao, mensagem_rejeicao = null,
           xml_conteudo = coalesce(v_xmlauth, v_c.xml_assinado),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('situacao', 'finalizada', 'desfecho', 'autorizada', 'modo', 'contingencia')),
           atualizado_em = now()
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    v_novo := 'autorizado'; v_res := 'sucesso';
  elsif v_classe = 'rejeitada' then
    if v_cstat is null then raise exception 'Rejeição sem cStat.'; end if;
    update public.fiscal_contingencia_documentos
       set status = 'rejeitado', c_stat = v_cstat, x_motivo = v_xmot, lease_token = null, lease_expira = null,
           ultima_rejeicao = jsonb_build_object('c_stat', v_cstat, 'x_motivo', v_xmot, 'em', now())
     where id = v_c.id;
    -- o documento fiscal permanece "processando" (a numeração continua reservada; a correção usa o MESMO número, art. 43 p.u.)
    update public.documentos_fiscais d
       set mensagem_rejeicao = v_xmot, c_stat = v_cstat, atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('situacao', 'finalizada', 'desfecho', 'rejeitada_contingencia'))
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    v_novo := 'rejeitado'; v_res := 'rejeicao_fiscal';
  elsif v_classe = 'denegada' then
    update public.fiscal_contingencia_documentos
       set status = 'denegado', c_stat = v_cstat, x_motivo = v_xmot, lease_token = null, lease_expira = null where id = v_c.id;
    update public.documentos_fiscais d
       set mensagem_rejeicao = v_xmot, c_stat = v_cstat, atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('situacao', 'denegada'))
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    v_novo := 'denegado'; v_res := 'rejeicao_fiscal';
  elsif v_classe = 'desconhecida' then
    update public.fiscal_contingencia_documentos set status = 'resultado_desconhecido', lease_expira = null where id = v_c.id;
    update public.documentos_fiscais d
       set atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object('situacao', 'desconhecida', 'categoria', coalesce(p_resultado ->> 'categoria', 'desconhecido')))
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    v_novo := 'resultado_desconhecido'; v_res := 'resultado_desconhecido';
  else -- nao_enviado: SOMENTE com causa que prova que nada saiu para a SEFAZ/provedor
    if coalesce(p_resultado ->> 'causa_nao_enviado', '') not in ('sem_rede_antes_do_envio', 'dns', 'conexao_recusada', 'validacao_local', 'capacidade_bloqueada', 'sefaz_servico_indisponivel') then
      raise exception 'FISCAL_CTG_NAO_ENVIADO: "não enviado" exige causa comprovada (sem_rede_antes_do_envio, dns, conexao_recusada, validacao_local, capacidade_bloqueada, sefaz_servico_indisponivel); caso contrário o resultado é DESCONHECIDO.';
    end if;
    -- Migration 44: a PRÓPRIA SEFAZ respondeu "serviço indisponível/paralisado" (cStat 108/109 configurado): a nota não foi processada.
    if p_resultado ->> 'causa_nao_enviado' = 'sefaz_servico_indisponivel'
       and (v_cstat is null or v_prot is not null or not coalesce(v_cstat = any (select unnest(cstat_indisponibilidade) from public.fiscal_contingencia_parametros), false)) then
      raise exception 'FISCAL_CTG_NAO_ENVIADO: "sefaz_servico_indisponivel" exige cStat de serviço indisponível (parâmetro cstat_indisponibilidade) e nenhum protocolo.';
    end if;
    update public.fiscal_contingencia_documentos
       set status = case when danfe_impresso_em is null then 'preparando' else 'danfe_impresso' end, lease_token = null, lease_expira = null where id = v_c.id;
    v_envios := coalesce(v_tent -> 'envios', '[]'::jsonb);
    if jsonb_array_length(v_envios) > 0 then v_envios := v_envios - (jsonb_array_length(v_envios) - 1); end if;
    perform set_config('florest.fiscal_liberacao', v_doc.id::text, true);
    update public.documentos_fiscais d
       set atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}',
             v_tent || jsonb_build_object('situacao', 'em_curso', 'nao_enviado_causa', p_resultado ->> 'causa_nao_enviado', 'envios', v_envios))
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    perform set_config('florest.fiscal_liberacao', '', true);
    v_novo := case when v_c.danfe_impresso_em is null then 'preparando' else 'danfe_impresso' end; v_res := case p_resultado ->> 'causa_nao_enviado'
      when 'sefaz_servico_indisponivel' then 'sefaz_indisponivel' when 'capacidade_bloqueada' then 'capacidade_nao_confirmada' when 'validacao_local' then 'bloqueado_regra' else 'erro_internet' end;
  end if;

  perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, case when p_origem = 'consulta' then 'consulta' else 'transmissao' end,
    v_res, v_c.motor, v_http, v_cstat, v_xmot, v_prot,
    coalesce(p_resultado -> 'detalhe', '{}'::jsonb) || jsonb_build_object('classe', v_classe, 'origem', p_origem, 'fase', 'resultado'), null);
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', v_novo, 'autorizada', v_novo = 'autorizado',
    'reimpressao_pendente', v_c.reimpressao_pendente, 'fora_de_prazo', coalesce(v_fora, false));
end $function$

-- public.fiscal_contingencia_ativar(p_motivo_codigo text, p_justificativa text, p_cenario text, p_dh_inicio timestamp with time zone)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_ativar(p_motivo_codigo text, p_justificativa text, p_cenario text DEFAULT 'A'::text, p_dh_inicio timestamp with time zone DEFAULT NULL::timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_cfg public.configuracoes_fiscais%rowtype;
  v_just text := btrim(coalesce(p_justificativa, ''));
  v_dh timestamptz;
  v_tp text;
  v_id uuid := gen_random_uuid();
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para ativar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  if not found then raise exception 'Configuração fiscal da empresa não encontrada.'; end if;
  if not (upper(btrim(coalesce(v_cfg.uf, ''))) = any (v_par.ufs_habilitadas)) or private.fiscal_ctg_cuf(v_cfg.uf) is null then
    raise exception 'FISCAL_CTG_UF_NAO_HABILITADA: a contingência offline desta versão está habilitada somente para: %.', array_to_string(v_par.ufs_habilitadas, ', ');
  end if;
  if p_motivo_codigo is null or p_motivo_codigo not in ('indisponibilidade_sefaz', 'falha_internet', 'falha_comunicacao_provedor', 'falha_tecnica_emissor', 'outro_tecnico') then
    raise exception 'Motivo inválido: a contingência só é permitida por problema TÉCNICO (indisponibilidade da SEFAZ, falha de internet, de comunicação com o provedor ou técnica do emissor).';
  end if;
  if not private.fiscal_ctg_xjust_valida(v_just) then
    raise exception 'Justificativa inválida: informe de 15 a 256 caracteres (sem espaços duplos nem os símbolos < > & " '').';
  end if;
  if p_cenario is null or p_cenario not in ('A', 'B') then raise exception 'Cenário inválido.'; end if;
  if not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: a emissão offline NÃO está disponível — o motor que gera, assina e imprime a NFC-e em contingência não foi confirmado. Nenhuma contingência foi ativada e a emissão normal segue inalterada.';
  end if;
  v_tp := case when v_cfg.nfce_ambiente = 'producao' then '1' else '2' end;
  v_dh := coalesce(p_dh_inicio, now());
  if v_dh > now() + interval '5 minutes' then raise exception 'A data/hora de entrada em contingência não pode ser futura.'; end if;
  if v_dh < now() - make_interval(hours => v_par.max_horas_retroativo) then
    raise exception 'A data/hora de entrada em contingência não pode ser anterior a % horas.', v_par.max_horas_retroativo;
  end if;
  begin
    insert into public.fiscal_contingencias (id, empresa_id, tp_amb, uf, cenario, motivo_codigo, justificativa, dh_inicio, ativada_por)
    values (v_id, v_empresa, v_tp, upper(btrim(v_cfg.uf)), p_cenario, p_motivo_codigo, v_just, v_dh, (select auth.uid()));
  exception when unique_violation then
    raise exception 'FISCAL_CONTINGENCIA_JA_ATIVA: já existe contingência ativa para este ambiente.';
  end;
  perform private.fiscal_ctg_log(v_empresa, v_id, null, 'ativacao', 'sucesso', 'manual', null, null, null, null,
    jsonb_build_object('motivo', p_motivo_codigo, 'cenario', p_cenario, 'tp_amb', v_tp), null);
  return jsonb_build_object('contingencia_id', v_id, 'tp_amb', v_tp, 'dh_inicio', v_dh, 'dhCont', private.fiscal_ctg_dh_texto(v_dh), 'xJust', v_just);
end $function$

-- public.fiscal_contingencia_ativar_por_falha(p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_ativar_por_falha(p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_cfg public.configuracoes_fiscais%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_tent jsonb; v_confirmada boolean := false; v_motivo text; v_desde timestamptz; v_av jsonb; v_tp text; v_ctg_id uuid; v_just text; v_dh timestamptz;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_par from public.fiscal_contingencia_parametros;
  if not v_par.ativacao_automatica then
    raise exception 'FISCAL_CTG_AUTOMATICA_DESLIGADA: a entrada automática em contingência está desligada. A contingência continua disponível pela ativação manual (Fiscal > Notas em contingência).';
  end if;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  if not found then raise exception 'Configuração fiscal da empresa não encontrada.'; end if;
  if not (upper(btrim(coalesce(v_cfg.uf, ''))) = any (v_par.ufs_habilitadas)) or private.fiscal_ctg_cuf(v_cfg.uf) is null then
    raise exception 'FISCAL_CTG_UF_NAO_HABILITADA: a contingência offline desta versão está habilitada somente para: %.', array_to_string(v_par.ufs_habilitadas, ', ');
  end if;
  if not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: a emissão offline NÃO está disponível — o motor que gera, assina e imprime a NFC-e em contingência não foi confirmado. A venda continua aguardando emissão fiscal normal; nenhuma contingência foi ativada.';
  end if;

  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = v_empresa and d.tipo_documento = 'nfce' for update;
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  if v_doc.status = 'autorizada' then
    return jsonb_build_object('resultado', 'autorizada_encontrada', 'mensagem', 'A NFC-e já está autorizada: nenhuma contingência é necessária.');
  end if;
  -- idempotente: se já existe contingência viva para este documento, devolve a mesma (nunca outro número)
  if exists (select 1 from public.fiscal_contingencia_documentos c where c.empresa_id = v_empresa and c.documento_fiscal_id = v_doc.id and c.status <> 'descartado') then
    return jsonb_build_object('resultado', 'contingencia', 'reaproveitado', true)
           || public.fiscal_contingencia_iniciar_documento(v_doc.id);
  end if;
  if v_doc.status <> 'processando' then
    raise exception 'FISCAL_CTG_FALHA_NAO_TECNICA: o documento está "%" — só entra em contingência uma emissão que falhou por indisponibilidade técnica.', v_doc.status;
  end if;
  v_tent := v_doc.retorno_provedor -> 'emissao_tentativa';
  v_motivo := private.fiscal_ctg_falha_tecnica(v_tent);
  if v_motivo is null then
    raise exception 'FISCAL_CTG_FALHA_NAO_TECNICA: a falha registrada (%) não é indisponibilidade técnica de comunicação com a SEFAZ/provedor. Rejeições, denegações, erros cadastrais e de validação NÃO autorizam contingência.',
      coalesce(v_tent ->> 'categoria', 'sem categoria');
  end if;

  -- Migration 44: indisponibilidade CONFIRMADA PELA PRÓPRIA SEFAZ (cStat de serviço paralisado na resposta desta tentativa, lista em
  -- fiscal_contingencia_parametros.cstat_indisponibilidade). Nesse caso a nota NÃO foi processada: dispensa a consulta e a janela de espera.
  v_confirmada := coalesce(v_tent ->> 'categoria', '') = 'servico' and coalesce(v_tent ->> 'situacao', '') = 'desconhecida'
                  and coalesce((v_tent ->> 'c_stat') = any (v_par.cstat_indisponibilidade), false)
                  and v_doc.chave_acesso is null and v_doc.protocolo is null and v_doc.id_dfe is null;
  -- 1) a NFC-e já pode ter sido autorizada? Exige consulta REGISTRADA depois da falha e nenhuma autorização encontrada.
  begin
    v_desde := nullif(v_tent ->> 'desconhecida_em', '')::timestamptz;
  exception when others then v_desde := null;
  end;
  if exists (select 1 from public.fiscal_consultas_documento c where c.empresa_id = v_empresa and c.documento_fiscal_id = v_doc.id and c.classe in ('autorizada', 'cancelada', 'denegada')) then
    return jsonb_build_object('resultado', 'autorizada_encontrada', 'mensagem', 'A consulta à SEFAZ encontrou a nota: nenhuma contingência é necessária. Atualize a situação do documento.');
  end if;
  if not v_confirmada and not exists (select 1 from public.fiscal_consultas_documento c where c.empresa_id = v_empresa and c.documento_fiscal_id = v_doc.id
                  and (v_desde is null or c.dh_consulta >= v_desde)) then
    return jsonb_build_object('resultado', 'consulta_necessaria',
      'mensagem', 'Antes de usar a contingência é preciso consultar a situação da NFC-e na SEFAZ (ela pode já estar autorizada).');
  end if;

  -- 2) o MESMO número só é reaproveitado com liberação baseada em evidência (037); sem ela, a venda segue aguardando
  if v_tent ->> 'situacao' = 'desconhecida' and not v_confirmada then
    v_av := private.fiscal_liberacao_avaliar(v_empresa, v_doc.id);
    if (v_av ->> 'elegivel')::boolean is not true then
      return jsonb_build_object('resultado', 'aguardando_evidencia', 'motivos', v_av -> 'motivos', 'aguardar_ate', v_av ->> 'aguardar_ate',
        'mensagem', 'A situação da emissão normal ainda não foi esclarecida. A venda continua aguardando emissão fiscal; repita a consulta quando a SEFAZ responder. Nenhum número novo foi consumido.');
    end if;
  end if;

  -- 3) episódio de contingência (reaproveita o ativo; senão abre um com a justificativa padrão da falha técnica)
  v_tp := case when v_cfg.nfce_ambiente = 'producao' then '1' else '2' end;
  select k.id into v_ctg_id from public.fiscal_contingencias k
   where k.empresa_id = v_empresa and k.tipo_documento = 'nfce' and k.tp_amb = v_tp and k.status = 'ativa';
  if v_ctg_id is null then
    v_just := case v_motivo
      when 'indisponibilidade_sefaz' then 'Indisponibilidade do servico da SEFAZ na emissao da NFC-e. Contingencia offline ativada automaticamente.'
      else 'Falha de comunicacao com o provedor de emissao da NFC-e. Contingencia offline ativada automaticamente.' end;
    -- dhCont = momento da falha técnica (limitado ao retroativo máximo da 041). Inserção direta: a entrada automática é
    -- decisão do sistema, permitida também a quem opera o PDV (a ativação manual da 041 continua exclusiva do Fiscal).
    v_dh := greatest(least(now(), coalesce(v_desde, now())), now() - make_interval(hours => v_par.max_horas_retroativo) + interval '1 minute');
    v_ctg_id := gen_random_uuid();
    begin
      insert into public.fiscal_contingencias (id, empresa_id, tp_amb, uf, cenario, motivo_codigo, justificativa, dh_inicio, ativada_por, automatica)
      values (v_ctg_id, v_empresa, v_tp, upper(btrim(v_cfg.uf)), 'A', v_motivo, v_just, v_dh, (select auth.uid()), true);
      perform private.fiscal_ctg_log(v_empresa, v_ctg_id, null, 'ativacao', 'sucesso', 'navegador', null, null, null, null,
        jsonb_build_object('origem', 'falha_tecnica', 'automatica', true, 'documento_fiscal_id', v_doc.id, 'categoria', v_tent ->> 'categoria',
                           'codigo', v_tent ->> 'desfecho_codigo', 'motivo', v_motivo, 'tp_amb', v_tp), null);
    exception when unique_violation then
      select k.id into v_ctg_id from public.fiscal_contingencias k
       where k.empresa_id = v_empresa and k.tipo_documento = 'nfce' and k.tp_amb = v_tp and k.status = 'ativa';
    end;
  end if;

  -- 4) libera o marcador com a evidência (reaproveita a regra da 037) e inicia o documento (número + chave tpEmis=9)
  if v_tent ->> 'situacao' = 'desconhecida' and v_confirmada then
    -- Mesma liberação da 037 (mesmo número/série/cNF), mas com a evidência de que a PRÓPRIA SEFAZ respondeu "serviço paralisado".
    perform set_config('florest.fiscal_liberacao', v_doc.id::text, true);
    update public.documentos_fiscais d set status = 'nao_emitida', mensagem_rejeicao = null, atualizado_em = now(),
           retorno_provedor = jsonb_set(d.retorno_provedor, '{emissao_tentativa}', (d.retorno_provedor -> 'emissao_tentativa') || jsonb_build_object(
             'situacao', 'liberada_para_reenvio',
             'confirmacao', jsonb_build_object('tipo', 'sefaz_servico_indisponivel_confirmado', 'c_stat', v_tent ->> 'c_stat', 'automatica', true,
               'por', (select auth.uid()), 'em', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"'), 'situacao_anterior', v_tent ->> 'situacao')))
     where d.id = v_doc.id and d.empresa_id = v_empresa;
    perform set_config('florest.fiscal_liberacao', '', true);
    insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, c_stat, mensagem, payload)
    values (v_empresa, v_doc.id, 'liberacao_tentativa_desconhecida', 'nao_emitida', v_tent ->> 'c_stat',
            'Liberada para contingência com o MESMO número: a SEFAZ informou serviço indisponível (cStat ' || coalesce(v_tent ->> 'c_stat', '?') || '); a nota não foi processada.',
            jsonb_build_object('tipo', 'sefaz_servico_indisponivel_confirmado', 'c_stat', v_tent ->> 'c_stat', 'nNF', v_tent ->> 'nNF', 'serie', v_tent ->> 'serie'));
  elsif v_tent ->> 'situacao' = 'desconhecida' then
    perform private.fiscal_liberar_tentativa(v_doc.id,
      'Contingencia offline por falha tecnica: consultas diretas na SEFAZ confirmam a ausencia da nota (' || coalesce(v_tent ->> 'categoria', '?') || ').');
  end if;
  return jsonb_build_object('resultado', 'contingencia', 'contingencia_id', v_ctg_id, 'motivo', v_motivo, 'indisponibilidade_confirmada', v_confirmada)
         || public.fiscal_contingencia_iniciar_documento(v_doc.id);
end $function$

-- public.fiscal_contingencia_definir_capacidades(p_motor text, p_capacidades jsonb, p_evidencia text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_definir_capacidades(p_motor text, p_capacidades jsonb, p_evidencia text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_atual jsonb; v_novo jsonb; k text;
  v_chaves constant text[] := array['tpemis9_xml','assinatura','qr_v3_offline','transmissao_xml_assinado','consulta_chave','reenvio_idempotente','inutilizacao','cancelamento','emissao_post_tpemis9'];
begin
  if p_motor is null or p_motor not in ('nenhum', 'dadosjah', 'local') then raise exception 'Motor inválido.'; end if;
  if jsonb_typeof(p_capacidades) <> 'object' then raise exception 'Capacidades inválidas.'; end if;
  select capacidades into v_atual from public.fiscal_contingencia_parametros;
  v_novo := v_atual;
  for k in select jsonb_object_keys(p_capacidades) loop
    if not (k = any (v_chaves)) or jsonb_typeof(p_capacidades -> k) <> 'boolean' then raise exception 'Capacidade desconhecida ou não booleana: %', k; end if;
    v_novo := v_novo || jsonb_build_object(k, p_capacidades -> k);
  end loop;
  if v_novo <> v_atual and (v_novo @> '{"assinatura": true}' or v_novo @> '{"emissao_post_tpemis9": true}' or p_motor <> 'nenhum')
     and char_length(btrim(coalesce(p_evidencia, ''))) < 20 then
    raise exception 'Registre a EVIDÊNCIA da confirmação (documento, resposta oficial ou teste real; mínimo 20 caracteres).';
  end if;
  update public.fiscal_contingencia_parametros set capacidades = v_novo, motor_ativo = p_motor,
         capacidade_evidencia = left(nullif(btrim(coalesce(p_evidencia, '')), ''), 1000);
  return jsonb_build_object('motor_ativo', p_motor, 'capacidades', v_novo, 'motor_apto', private.fiscal_ctg_motor_apto());
end $function$

-- public.fiscal_contingencia_descartar(p_ctg_documento_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_descartar(p_ctg_documento_id uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_ret jsonb;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para descartar documentos em contingência.' using errcode = '42501';
  end if;
  if char_length(btrim(coalesce(p_motivo, ''))) < 10 then raise exception 'Informe o motivo do descarte (mínimo 10 caracteres).'; end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.danfe_impresso_em is not null then
    raise exception 'FISCAL_CTG_ESTADO: o DANFE deste documento já foi impresso — a NFC-e foi emitida e NÃO pode ser descartada (art. 42 §3). Transmita-a; se a operação não ocorreu, cancele após a autorização (art. 40).';
  end if;
  if v_c.status not in ('preparando', 'preparado') then
    raise exception 'FISCAL_CTG_ESTADO: o documento está "%" e não pode ser descartado.', v_c.status;
  end if;
  select * into v_doc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = v_empresa for update;
  v_ret := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  update public.fiscal_contingencia_documentos set status = 'descartado', descarte_motivo = left(btrim(p_motivo), 300) where id = v_c.id;
  -- libera o documento fiscal para uma nova tentativa (a numeração consumida fica na reconciliação, para inutilização).
  update public.documentos_fiscais d
     set status = 'nao_emitida', numero = null, serie = null, chave_acesso = null,
         retorno_provedor = (v_ret - 'emissao_tentativa') || jsonb_build_object('contingencia_descartada',
            jsonb_build_object('nNF', v_c.numero, 'serie', v_c.serie, 'em', now(), 'ctg_documento_id', v_c.id)),
         atualizado_em = now()
   where d.id = v_doc.id and d.empresa_id = v_empresa;
  insert into public.fiscal_contingencia_reconciliacao (empresa_id, contingencia_id, tipo, documento_fiscal_id, tp_amb, serie, numero_ini, numero_fim, acao_sugerida)
  values (v_empresa, v_c.contingencia_id, 'numero_descartado', v_c.documento_fiscal_id, v_c.tp_amb, v_c.serie, v_c.numero, v_c.numero, 'inutilizar_art41')
  on conflict do nothing;
  perform private.fiscal_ctg_log(v_empresa, v_c.contingencia_id, v_c.id, 'descarte', 'sucesso', 'manual', null, null, null, null,
    jsonb_build_object('nNF', v_c.numero, 'motivo', left(btrim(p_motivo), 300)), null);
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', 'descartado', 'numero', v_c.numero, 'serie', v_c.serie,
    'aviso', 'Número consumido e nunca impresso: ficou na reconciliação como candidato a inutilização (art. 41).');
end $function$

-- public.fiscal_contingencia_encerrar(p_contingencia_id uuid, p_observacao text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_encerrar(p_contingencia_id uuid, p_observacao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_ctg public.fiscal_contingencias%rowtype;
  v_rec integer;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para encerrar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_ctg from public.fiscal_contingencias k where k.id = p_contingencia_id and k.empresa_id = v_empresa for update;
  if not found then raise exception 'Contingência não encontrada.'; end if;
  if v_ctg.status <> 'ativa' then raise exception 'Esta contingência já foi encerrada.'; end if;
  if exists (select 1 from public.fiscal_contingencia_documentos c
              where c.empresa_id = v_empresa and c.contingencia_id = v_ctg.id and c.status = 'transmitindo' and c.lease_expira > now()) then
    raise exception 'FISCAL_CTG_EM_ANDAMENTO: há transmissão em andamento. Aguarde o resultado antes de encerrar.';
  end if;
  if exists (select 1 from public.fiscal_contingencia_documentos c
              where c.empresa_id = v_empresa and c.contingencia_id = v_ctg.id and c.status in ('preparando', 'preparado') and c.danfe_impresso_em is null) then
    raise exception 'FISCAL_CTG_PENDENTE: há NFC-e em contingência preparada(s) e ainda não impressa(s). Imprima o DANFE ou descarte o documento (a numeração fica registrada para inutilização) antes de encerrar.';
  end if;
  update public.fiscal_contingencias set status = 'encerrada', dh_fim = now(), encerrada_por = (select auth.uid()),
         obs_encerramento = left(nullif(btrim(coalesce(p_observacao, '')), ''), 500)
   where id = v_ctg.id;
  v_rec := private.fiscal_ctg_reconciliacao_gerar(v_empresa, v_ctg.id);
  perform private.fiscal_ctg_log(v_empresa, v_ctg.id, null, 'encerramento', 'sucesso', 'manual', null, null, null, null,
    jsonb_build_object('reconciliacao_gerada', v_rec), null);
  return jsonb_build_object('contingencia_id', v_ctg.id, 'encerrada', true, 'pendencias_reconciliacao', v_rec,
    'aviso', 'Documentos já impressos continuam pendentes de transmissão dentro do prazo. Revise a reconciliação (arts. 40, 41 e 44).');
end $function$

-- public.fiscal_contingencia_iniciar_documento(p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_iniciar_documento(p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_cfg public.configuracoes_fiscais%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_ctg public.fiscal_contingencias%rowtype;
  v_cd  public.fiscal_contingencia_documentos%rowtype;
  v_res record;
  v_cnpj text; v_serie text; v_tp text; v_cnf text; v_dh timestamptz; v_chave text; v_ret jsonb;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  if not found then raise exception 'Configuração fiscal da empresa não encontrada.'; end if;
  if not (upper(btrim(coalesce(v_cfg.uf, ''))) = any (v_par.ufs_habilitadas)) or private.fiscal_ctg_cuf(v_cfg.uf) is null then
    raise exception 'FISCAL_CTG_UF_NAO_HABILITADA: a contingência offline desta versão está habilitada somente para: %.', array_to_string(v_par.ufs_habilitadas, ', ');
  end if;
  v_cnpj := regexp_replace(coalesce(v_cfg.cnpj, ''), '\D', '', 'g');
  if v_cnpj !~ '^[0-9]{14}$' then raise exception 'CNPJ do emitente inválido na configuração fiscal.'; end if;
  v_serie := coalesce(nullif(btrim(v_cfg.nfce_serie), ''), '1');
  if v_serie !~ '^[0-9]{1,3}$' then raise exception 'Série da NFC-e inválida na configuração fiscal.'; end if;
  v_tp := case when v_cfg.nfce_ambiente = 'producao' then '1' else '2' end;

  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = v_empresa and d.tipo_documento = 'nfce' for update;
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;

  -- idempotente: a mesma venda repetida devolve o MESMO documento de contingência (nunca outro número).
  select * into v_cd from public.fiscal_contingencia_documentos c
   where c.empresa_id = v_empresa and c.documento_fiscal_id = v_doc.id and c.status <> 'descartado';
  if found then return private.fiscal_ctg_identidade(v_cd) || jsonb_build_object('reaproveitado', true); end if;

  select * into v_ctg from public.fiscal_contingencias k
   where k.empresa_id = v_empresa and k.tipo_documento = 'nfce' and k.tp_amb = v_tp and k.status = 'ativa' for share;
  if not found then
    raise exception 'FISCAL_CONTINGENCIA_INATIVA: não há contingência ativa. A contingência só é ativada manualmente, por problema técnico (Fiscal > Notas em contingência).';
  end if;
  if not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: a emissão offline NÃO está disponível (motor não confirmado). Nenhum número foi consumido.';
  end if;
  if v_doc.status not in ('nao_emitida', 'processando') then
    raise exception 'O documento fiscal está "%" e não pode entrar em contingência.', v_doc.status;
  end if;
  if exists (select 1 from public.vendas v where v.id = v_doc.venda_id and v.empresa_id = v_empresa and v.cancelada_em is not null) then
    raise exception 'A venda está cancelada.';
  end if;
  if v_doc.status = 'nao_emitida' then
    update public.documentos_fiscais d set status = 'processando', atualizado_em = now() where d.id = v_doc.id and d.empresa_id = v_empresa;
  end if;

  loop
    v_cnf := lpad((floor(random() * 99999999) + 1)::bigint::text, 8, '0');
    exit when v_cnf !~ '^(.)\1{7}$' and v_cnf <> '12345678';
  end loop;

  perform set_config('florest.fiscal_ctg_reserva', v_doc.id::text, true);
  select * into v_res from private.fiscal_reservar_numero_documento(v_doc.id, v_serie, v_cnf, v_tp);
  perform set_config('florest.fiscal_ctg_reserva', '', true);
  if v_res.o_c_nf = lpad(v_res.o_numero::text, 8, '0') or v_res.o_serie <> v_serie then
    raise exception 'FISCAL_CTG_CNF_INVALIDO: cNF igual ao número da nota (ou série divergente). Tente novamente (a reserva foi desfeita).';
  end if;

  v_dh := greatest(now(), v_ctg.dh_inicio);
  v_chave := private.fiscal_ctg_montar_chave(private.fiscal_ctg_cuf(v_cfg.uf), to_char(v_dh at time zone 'America/Sao_Paulo', 'YYMM'),
                                             v_cnpj, v_serie::int, v_res.o_numero, v_res.o_c_nf);
  insert into public.fiscal_contingencia_documentos
    (empresa_id, contingencia_id, documento_fiscal_id, venda_id, tp_amb, serie, numero, c_nf, chave_acesso, dh_emissao, dh_cont, x_just,
     valor_total, motor, prazo_transmissao, criado_por)
  values (v_empresa, v_ctg.id, v_doc.id, v_doc.venda_id, v_tp, v_serie, v_res.o_numero, v_res.o_c_nf, v_chave, v_dh, v_ctg.dh_inicio, v_ctg.justificativa,
          v_doc.valor, v_par.motor_ativo, private.fiscal_ctg_prazo(v_dh, v_ctg.uf), (select auth.uid()))
  returning * into v_cd;

  select d.retorno_provedor into v_ret from public.documentos_fiscais d where d.id = v_doc.id;
  update public.documentos_fiscais d
     set retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}',
           (v_ret -> 'emissao_tentativa') || jsonb_build_object('modo', 'contingencia', 'tpEmis', '9', 'contingencia_id', v_ctg.id)),
         atualizado_em = now()
   where d.id = v_doc.id and d.empresa_id = v_empresa;

  perform private.fiscal_ctg_log(v_empresa, v_ctg.id, v_cd.id, 'inicio_documento', 'sucesso', v_par.motor_ativo, null, null, null, null,
    jsonb_build_object('nNF', v_res.o_numero, 'serie', v_serie, 'reaproveitou_reserva', v_res.o_reaproveitado), null);
  return private.fiscal_ctg_identidade(v_cd) || jsonb_build_object('reaproveitado', false);
end $function$

-- public.fiscal_contingencia_listar(p_status text[], p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_listar(p_status text[] DEFAULT NULL::text[], p_limite integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_lim integer := least(greatest(coalesce(p_limite, 50), 1), 200);
  v_off integer := greatest(coalesce(p_offset, 0), 0);
  v_total integer; v_itens jsonb;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para consultar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select count(*) into v_total from public.fiscal_contingencia_documentos c
   where c.empresa_id = v_empresa and (p_status is null or c.status = any (p_status));
  select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc), '[]'::jsonb) into v_itens from (
    select c.id, c.contingencia_id, c.documento_fiscal_id, c.venda_id, v.numero_venda, c.tp_amb, c.serie, c.numero, c.chave_acesso,
           c.dh_emissao, c.valor_total, c.status, c.motor, c.danfe_impresso_em, c.danfe_impressoes, c.reimpressao_pendente,
           c.prazo_transmissao, (c.prazo_transmissao < now() and c.status in ('danfe_impresso','transmitindo','resultado_desconhecido','rejeitado')) as vencido,
           c.tentativas_transmissao, c.ultima_tentativa_em, c.protocolo, c.c_stat, c.x_motivo, c.dh_autorizacao, c.fora_de_prazo,
           c.regeneracoes, c.criado_em, d.status as status_documento_fiscal
      from public.fiscal_contingencia_documentos c
      join public.documentos_fiscais d on d.id = c.documento_fiscal_id and d.empresa_id = c.empresa_id
      left join public.vendas v on v.id = c.venda_id and v.empresa_id = c.empresa_id
     where c.empresa_id = v_empresa and (p_status is null or c.status = any (p_status))
     order by c.criado_em desc limit v_lim offset v_off) x;
  return jsonb_build_object('total', v_total, 'itens', v_itens);
end $function$

-- public.fiscal_contingencia_marcar_danfe_impresso(p_ctg_documento_id uuid, p_via_arquivada boolean, p_dispositivo text, p_origem text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_marcar_danfe_impresso(p_ctg_documento_id uuid, p_via_arquivada boolean, p_dispositivo text DEFAULT NULL::text, p_origem text DEFAULT 'navegador'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para confirmar a impressão do DANFE.' using errcode = '42501';
  end if;
  if p_origem is null or p_origem not in ('navegador', 'print_agent') then raise exception 'Origem de impressão inválida.'; end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.status in ('preparando', 'descartado') then
    raise exception 'FISCAL_CTG_ESTADO: o documento está "%" — não há XML assinado para imprimir.', v_c.status;
  end if;
  if v_c.status = 'preparado' and v_c.danfe_impresso_em is null and p_via_arquivada is not true then
    raise exception 'FISCAL_CTG_VIA: confirme que uma via do DANFE ficará arquivada no estabelecimento até a autorização (art. 39/42).';
  end if;
  update public.fiscal_contingencia_documentos
     set danfe_impressoes = danfe_impressoes + 1,
         danfe_impresso_em = coalesce(danfe_impresso_em, now()),
         danfe_impresso_por = coalesce(danfe_impresso_por, (select auth.uid())),
         via_arquivada = via_arquivada or coalesce(p_via_arquivada, false),
         reimpressao_pendente = case when status = 'autorizado' then false else reimpressao_pendente end,
         status = case when status = 'preparado' then 'danfe_impresso' else status end
   where id = v_c.id
  returning * into v_c;
  perform private.fiscal_ctg_log(v_empresa, v_c.contingencia_id, v_c.id, 'impressao', 'sucesso', p_origem, null, null, null, null,
    jsonb_build_object('impressao_n', v_c.danfe_impressoes), p_dispositivo);
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', v_c.status, 'danfe_impressoes', v_c.danfe_impressoes,
    'emitida_em', v_c.danfe_impresso_em, 'prazo_transmissao', v_c.prazo_transmissao, 'reimpressao_pendente', v_c.reimpressao_pendente);
end $function$

-- public.fiscal_contingencia_obter(p_ctg_documento_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_obter(p_ctg_documento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_t jsonb;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para consultar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  select coalesce(jsonb_agg(to_jsonb(t) order by t.dh desc), '[]'::jsonb) into v_t from (
    select id, tipo, resultado, motor, http_status, c_stat, x_motivo, n_prot, detalhe, dispositivo, dh
      from public.fiscal_contingencia_tentativas where empresa_id = v_empresa and ctg_documento_id = v_c.id order by dh desc limit 100) t;
  return private.fiscal_ctg_identidade(v_c) || jsonb_build_object(
    'danfe_impresso_em', v_c.danfe_impresso_em, 'danfe_impressoes', v_c.danfe_impressoes, 'via_arquivada', v_c.via_arquivada,
    'reimpressao_pendente', v_c.reimpressao_pendente, 'tentativas_transmissao', v_c.tentativas_transmissao,
    'protocolo', v_c.protocolo, 'c_stat', v_c.c_stat, 'x_motivo', v_c.x_motivo, 'dh_autorizacao', v_c.dh_autorizacao,
    'fora_de_prazo', v_c.fora_de_prazo, 'ultima_rejeicao', v_c.ultima_rejeicao, 'xml_sha256', v_c.xml_sha256, 'tem_xml', v_c.xml_assinado is not null,
    'qr_url', v_c.qr_url, 'descarte_motivo', v_c.descarte_motivo, 'tentativas', v_t);
end $function$

-- public.fiscal_contingencia_obter_xml(p_ctg_documento_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_obter_xml(p_ctg_documento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_xml_proc text;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para consultar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.status = 'autorizado' then
    select d.xml_conteudo into v_xml_proc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = v_empresa;
  end if;
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', v_c.status, 'chave_acesso', v_c.chave_acesso,
    'xml_emitido', v_c.xml_assinado, 'xml_sha256', v_c.xml_sha256, 'xml_autorizado', v_xml_proc, 'qr_url', v_c.qr_url,
    'protocolo', v_c.protocolo, 'dh_autorizacao', v_c.dh_autorizacao, 'x_just', v_c.x_just, 'em_contingencia', true);
end $function$

-- public.fiscal_contingencia_pendentes_listar(p_limite integer)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_pendentes_listar(p_limite integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_lim integer := least(greatest(coalesce(p_limite, 500), 1), 500);
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_itens jsonb; v_ativa boolean;
  v_cfg public.configuracoes_fiscais%rowtype; v_tp text;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para consultar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  v_tp := case when v_cfg.nfce_ambiente = 'producao' then '1' else '2' end;
  v_ativa := exists (select 1 from public.fiscal_contingencias k where k.empresa_id = v_empresa and k.tipo_documento = 'nfce' and k.tp_amb = v_tp and k.status = 'ativa');

  select coalesce(jsonb_agg(to_jsonb(u) order by u.ordem, u.data_hora), '[]'::jsonb) into v_itens from (
    -- (a) documentos que já têm número/chave de contingência (tpEmis=9) e ainda não foram autorizados
    select 1 as ordem, 'contingencia'::text as origem, c.id, c.documento_fiscal_id, c.venda_id, v.numero_venda, c.numero::text as numero, c.serie,
           c.chave_acesso, c.dh_emissao as data_hora, cli.nome as cliente_nome, v.cpf_nota, c.valor_total as valor, c.status,
           (c.danfe_impresso_em is not null) as emitida,
           case when c.danfe_impresso_em is not null then 'NFC-e emitida em contingência (DANFE impresso)'
                else 'Aguardando emissão fiscal (DANFE ainda não impresso — não está emitida)' end as rotulo,
           coalesce(
             case when c.status in ('rejeitado', 'denegado') then nullif(btrim(coalesce(c.c_stat, c.ultima_rejeicao ->> 'c_stat', '') || ' ' || coalesce(c.x_motivo, c.ultima_rejeicao ->> 'x_motivo', '')), '') end,
             (select nullif(btrim(t.resultado || coalesce(': ' || coalesce(t.x_motivo, t.detalhe ->> 'motivo'), '')), '')
                from public.fiscal_contingencia_tentativas t
               where t.empresa_id = c.empresa_id and t.ctg_documento_id = c.id and t.resultado not in ('sucesso', 'info')
               order by t.dh desc, t.id desc limit 1)) as erro,
           c.c_stat, c.x_motivo, c.tentativas_transmissao, c.ultima_tentativa_em, c.proxima_tentativa_em, c.tentativas_auto, c.prazo_transmissao,
           (c.prazo_transmissao < now() and c.status in ('danfe_impresso', 'transmitindo', 'resultado_desconhecido', 'rejeitado')) as vencido,
           c.danfe_impressoes, c.reimpressao_pendente, c.regeneracoes,
           case
             when c.status = 'preparando' then 'preparar'
             when c.status = 'preparado' and c.danfe_impresso_em is null then 'imprimir'
             when c.status = 'preparado' then 'reimprimir'
             when c.status = 'danfe_impresso' then 'transmitir'
             when c.status = 'transmitindo' and c.lease_expira > now() then 'aguardar'
             when c.status = 'transmitindo' then 'consultar'
             when c.status = 'resultado_desconhecido' then 'consultar'
             when c.status = 'rejeitado' then 'regenerar'
             else 'nenhuma' end as acao,
           -- transmissível agora (a transmissão em si revalida tudo no banco): impresso, ou desconhecido já liberado por evidência
           (c.status = 'danfe_impresso' and c.xml_assinado is not null
            or c.status = 'resultado_desconhecido' and (d.retorno_provedor #>> '{emissao_tentativa,situacao}') = 'liberada_para_reenvio'
            or c.status = 'preparado' and c.regeneracoes > 0 and c.danfe_impresso_em is not null) as transmissivel,
           (c.status in ('transmitindo', 'resultado_desconhecido') and (d.retorno_provedor #>> '{emissao_tentativa,situacao}') is distinct from 'liberada_para_reenvio') as exige_consulta
      from public.fiscal_contingencia_documentos c
      join public.documentos_fiscais d on d.id = c.documento_fiscal_id and d.empresa_id = c.empresa_id
      left join public.vendas v on v.id = c.venda_id and v.empresa_id = c.empresa_id
      left join public.clientes cli on cli.id = v.cliente_id and cli.empresa_id = v.empresa_id
     where c.empresa_id = v_empresa and c.status not in ('autorizado', 'descartado')
    union all
    -- (b) vendas cuja emissão NORMAL falhou por motivo técnico e ainda não têm contingência: NADA foi emitido
    select 2, 'emissao_normal_pendente', null::uuid, d.id, d.venda_id, v.numero_venda, d.numero, d.serie, null::text,
           coalesce(nullif(d.retorno_provedor #>> '{emissao_tentativa,desconhecida_em}', '')::timestamptz, d.atualizado_em), cli.nome, v.cpf_nota, d.valor,
           'aguardando_emissao_fiscal', false, 'Venda aguardando emissão fiscal (nenhuma NFC-e foi emitida)',
           nullif(btrim(coalesce(d.mensagem_rejeicao, '')), ''), d.c_stat, null::text, 0, null::timestamptz, null::timestamptz, 0, null::timestamptz, false, 0, false, 0,
           'consultar', false, true
      from public.documentos_fiscais d
      left join public.vendas v on v.id = d.venda_id and v.empresa_id = d.empresa_id
      left join public.clientes cli on cli.id = v.cliente_id and cli.empresa_id = v.empresa_id
     where d.empresa_id = v_empresa and d.tipo_documento = 'nfce' and d.status = 'processando'
       and private.fiscal_ctg_falha_tecnica(d.retorno_provedor -> 'emissao_tentativa') is not null
       and not exists (select 1 from public.fiscal_contingencia_documentos c where c.empresa_id = d.empresa_id and c.documento_fiscal_id = d.id and c.status <> 'descartado')
     limit v_lim) u;

  return jsonb_build_object('itens', v_itens, 'motor_apto', private.fiscal_ctg_motor_apto(), 'motor_ativo', v_par.motor_ativo,
    'ativacao_automatica', v_par.ativacao_automatica, 'retransmissao_automatica', v_par.retransmissao_automatica, 'modo_post', private.fiscal_ctg_modo_post(), 'contingencia_ativa', v_ativa, 'gerado_em', now());
end $function$

-- public.fiscal_contingencia_reconciliacao_gerar(p_contingencia_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_reconciliacao_gerar(p_contingencia_id uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_empresa uuid;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para a reconciliação fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  return private.fiscal_ctg_reconciliacao_gerar(v_empresa, p_contingencia_id);
end $function$

-- public.fiscal_contingencia_reconciliacao_listar(p_contingencia_id uuid, p_situacao text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_reconciliacao_listar(p_contingencia_id uuid DEFAULT NULL::uuid, p_situacao text DEFAULT 'pendente'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_empresa uuid;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para a reconciliação fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.criado_em desc) from (
    select r.id, r.contingencia_id, r.tipo, r.documento_fiscal_id, r.tp_amb, r.serie, r.numero_ini, r.numero_fim, r.acao_sugerida,
           r.situacao, r.resolucao, r.protocolo_evidencia, r.observacao, r.resolvido_em, r.criado_em, d.status as status_documento_fiscal
      from public.fiscal_contingencia_reconciliacao r
      left join public.documentos_fiscais d on d.id = r.documento_fiscal_id and d.empresa_id = r.empresa_id
     where r.empresa_id = v_empresa and (p_contingencia_id is null or r.contingencia_id = p_contingencia_id)
       and (p_situacao is null or r.situacao = p_situacao) limit 500) x), '[]'::jsonb);
end $function$

-- public.fiscal_contingencia_reconciliacao_resolver(p_id uuid, p_resolucao text, p_observacao text, p_protocolo text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_reconciliacao_resolver(p_id uuid, p_resolucao text, p_observacao text DEFAULT NULL::text, p_protocolo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_r public.fiscal_contingencia_reconciliacao%rowtype;
  v_status text;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para a reconciliação fiscal.' using errcode = '42501';
  end if;
  if p_resolucao is null or p_resolucao not in ('autorizada', 'cancelada', 'inutilizada', 'sem_acao') then raise exception 'Resolução inválida.'; end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_r from public.fiscal_contingencia_reconciliacao r where r.id = p_id and r.empresa_id = v_empresa for update;
  if not found then raise exception 'Pendência não encontrada.'; end if;
  if v_r.situacao = 'resolvida' then raise exception 'Esta pendência já foi resolvida.'; end if;
  if v_r.documento_fiscal_id is not null then
    select d.status into v_status from public.documentos_fiscais d where d.id = v_r.documento_fiscal_id and d.empresa_id = v_empresa;
  end if;
  if p_resolucao = 'autorizada' and v_status is distinct from 'autorizada' then
    raise exception 'EVIDÊNCIA INSUFICIENTE: o documento fiscal não está "autorizada" no ERP. Consulte a SEFAZ e concilie primeiro (fiscal-consultar-documento).';
  elsif p_resolucao = 'cancelada' and v_status is distinct from 'cancelada' then
    raise exception 'EVIDÊNCIA INSUFICIENTE: o documento fiscal não está "cancelada" no ERP.';
  elsif p_resolucao = 'inutilizada' and (p_protocolo is null or p_protocolo !~ '^[0-9]{10,20}$') then
    raise exception 'EVIDÊNCIA INSUFICIENTE: informe o protocolo da inutilização (comprovante da SEFAZ).';
  elsif p_resolucao = 'sem_acao' and char_length(btrim(coalesce(p_observacao, ''))) < 20 then
    raise exception 'Para "sem ação" descreva a justificativa (mínimo 20 caracteres).';
  end if;
  update public.fiscal_contingencia_reconciliacao
     set situacao = 'resolvida', resolucao = p_resolucao, protocolo_evidencia = nullif(p_protocolo, ''),
         observacao = left(nullif(btrim(coalesce(p_observacao, '')), ''), 500), resolvido_por = (select auth.uid()), resolvido_em = now()
   where id = v_r.id;
  perform private.fiscal_ctg_log(v_empresa, v_r.contingencia_id, null, 'reconciliacao', 'sucesso', 'manual', null, null, null, nullif(p_protocolo, ''),
    jsonb_build_object('pendencia', v_r.id, 'tipo', v_r.tipo, 'resolucao', p_resolucao, 'numero_ini', v_r.numero_ini, 'numero_fim', v_r.numero_fim), null);
  return jsonb_build_object('id', v_r.id, 'situacao', 'resolvida', 'resolucao', p_resolucao);
end $function$

-- public.fiscal_contingencia_regenerar(p_ctg_documento_id uuid, p_observacao text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_regenerar(p_ctg_documento_id uuid, p_observacao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para regenerar documentos fiscais.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.status <> 'rejeitado' then raise exception 'FISCAL_CTG_ESTADO: só é possível regenerar documento rejeitado (estado atual: %).', v_c.status; end if;
  if not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: motor não confirmado — a regeneração não pode ser feita agora.';
  end if;
  update public.fiscal_contingencia_documentos
     set status = 'preparando', regeneracoes = regeneracoes + 1, reimpressao_pendente = true
   where id = v_c.id;
  perform private.fiscal_ctg_log(v_empresa, v_c.contingencia_id, v_c.id, 'regeneracao', 'info', 'manual', null, v_c.c_stat, v_c.x_motivo, null,
    jsonb_build_object('fase', 'solicitada', 'observacao', left(coalesce(p_observacao, ''), 300)), null);
  return private.fiscal_ctg_identidade(v_c) || jsonb_build_object('status', 'preparando', 'regeneracoes', v_c.regeneracoes + 1,
    'aviso', 'Mesmo número, série, chave, dhEmi, valor, emitente e destinatário. Após nova autorização, reimprima o DANFE no mesmo tipo de papel.');
end $function$

-- public.fiscal_contingencia_registrar_falha_impressao(p_ctg_documento_id uuid, p_motivo text, p_dispositivo text, p_origem text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_registrar_falha_impressao(p_ctg_documento_id uuid, p_motivo text, p_dispositivo text DEFAULT NULL::text, p_origem text DEFAULT 'navegador'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_c public.fiscal_contingencia_documentos%rowtype;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para registrar a impressão do DANFE.' using errcode = '42501';
  end if;
  if p_origem is null or p_origem not in ('navegador', 'print_agent') then raise exception 'Origem de impressão inválida.'; end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = v_empresa for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  perform private.fiscal_ctg_log(v_empresa, v_c.contingencia_id, v_c.id, 'falha_impressao', 'impressao', p_origem, null, null,
    left(coalesce(p_motivo, 'falha de impressão'), 300), null, '{}'::jsonb, p_dispositivo);
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', v_c.status,
    'aviso', 'Falha registrada. A NFC-e NÃO foi marcada como emitida: reimprima o DANFE ou descarte o documento.');
end $function$

-- public.fiscal_contingencia_registrar_preparo(p_empresa_id uuid, p_ctg_documento_id uuid, p_xml text, p_identidade jsonb, p_qr_url text, p_motor text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_registrar_preparo(p_empresa_id uuid, p_ctg_documento_id uuid, p_xml text, p_identidade jsonb, p_qr_url text, p_motor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_x xml;
  ns constant text[] := array['n', 'http://www.portalfiscal.inf.br/nfe'];
  nsd constant text[] := array['d', 'http://www.w3.org/2000/09/xmldsig#'];
  v_cnpj text; v_dest text; v_vnf numeric; v_hash text; v_xml_hash text; v_dest_xml text; v_id_xml text;
begin
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.status <> 'preparando' then
    raise exception 'FISCAL_CTG_ESTADO: o documento está "%" e não aceita novo preparo (somente "preparando").', v_c.status;
  end if;
  if p_motor is distinct from v_c.motor or not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: motor "%" não confirmado/divergente.', p_motor;
  end if;
  if p_xml is null or char_length(p_xml) not between 500 and 600000 then
    raise exception 'FISCAL_CTG_XML_INVALIDO: XML ausente ou fora do tamanho esperado.';
  end if;
  begin
    v_x := p_xml::xml;
  exception when others then
    raise exception 'FISCAL_CTG_XML_INVALIDO: XML malformado.';
  end;
  -- ----- invariantes ESTRUTURAIS (não substituem a validação por schema XSD nem a verificação criptográfica) -----
  if (xpath('count(//n:infNFe)', v_x, array[ns]))[1]::text <> '1' then raise exception 'FISCAL_CTG_XML_INVALIDO: esperado exatamente um infNFe.'; end if;
  v_id_xml := (xpath('//n:infNFe/@Id', v_x, array[ns]))[1]::text;
  if v_id_xml is distinct from 'NFe' || v_c.chave_acesso then raise exception 'FISCAL_CTG_XML_INVALIDO: Id do infNFe diverge da chave de acesso congelada.'; end if;
  if (xpath('//n:ide/n:tpEmis/text()', v_x, array[ns]))[1]::text is distinct from '9' then raise exception 'FISCAL_CTG_XML_INVALIDO: tpEmis deve ser 9.'; end if;
  if (xpath('//n:ide/n:mod/text()', v_x, array[ns]))[1]::text is distinct from '65' then raise exception 'FISCAL_CTG_XML_INVALIDO: mod deve ser 65.'; end if;
  if (xpath('//n:ide/n:tpAmb/text()', v_x, array[ns]))[1]::text is distinct from v_c.tp_amb then raise exception 'FISCAL_CTG_XML_INVALIDO: tpAmb diverge.'; end if;
  if (xpath('//n:ide/n:nNF/text()', v_x, array[ns]))[1]::text is distinct from v_c.numero::text then raise exception 'FISCAL_CTG_XML_INVALIDO: nNF diverge do número reservado.'; end if;
  if coalesce(nullif((xpath('//n:ide/n:serie/text()', v_x, array[ns]))[1]::text, '')::int, -1) <> v_c.serie::int then raise exception 'FISCAL_CTG_XML_INVALIDO: série diverge.'; end if;
  if (xpath('//n:ide/n:cNF/text()', v_x, array[ns]))[1]::text is distinct from v_c.c_nf then raise exception 'FISCAL_CTG_XML_INVALIDO: cNF diverge.'; end if;
  if (xpath('//n:ide/n:cDV/text()', v_x, array[ns]))[1]::text is distinct from right(v_c.chave_acesso, 1) then raise exception 'FISCAL_CTG_XML_INVALIDO: cDV diverge.'; end if;
  if (xpath('//n:ide/n:cUF/text()', v_x, array[ns]))[1]::text is distinct from left(v_c.chave_acesso, 2) then raise exception 'FISCAL_CTG_XML_INVALIDO: cUF diverge.'; end if;
  if (xpath('//n:ide/n:dhEmi/text()', v_x, array[ns]))[1]::text is distinct from private.fiscal_ctg_dh_texto(v_c.dh_emissao) then raise exception 'FISCAL_CTG_XML_INVALIDO: dhEmi diverge do congelado.'; end if;
  if (xpath('//n:ide/n:dhCont/text()', v_x, array[ns]))[1]::text is distinct from private.fiscal_ctg_dh_texto(v_c.dh_cont) then raise exception 'FISCAL_CTG_XML_INVALIDO: dhCont ausente/diverge.'; end if;
  if (xpath('//n:ide/n:xJust/text()', v_x, array[ns]))[1]::text is distinct from v_c.x_just then raise exception 'FISCAL_CTG_XML_INVALIDO: xJust ausente/diverge.'; end if;
  v_cnpj := substr(v_c.chave_acesso, 7, 14);
  if (xpath('//n:emit/n:CNPJ/text()', v_x, array[ns]))[1]::text is distinct from v_cnpj then raise exception 'FISCAL_CTG_XML_INVALIDO: CNPJ do emitente diverge da chave.'; end if;
  v_vnf := nullif((xpath('//n:total/n:ICMSTot/n:vNF/text()', v_x, array[ns]))[1]::text, '')::numeric;
  if v_vnf is distinct from v_c.valor_total then raise exception 'FISCAL_CTG_XML_INVALIDO: vNF (%) diverge do valor da venda (%).', v_vnf, v_c.valor_total; end if;
  if (xpath('count(//d:Signature)', v_x, array[nsd]))[1]::text <> '1'
     or (xpath('//d:Signature/d:SignedInfo/d:Reference/@URI', v_x, array[nsd]))[1]::text is distinct from '#NFe' || v_c.chave_acesso then
    raise exception 'FISCAL_CTG_XML_INVALIDO: assinatura XML ausente ou referenciando outro Id (verificação ESTRUTURAL; a criptográfica é do motor).';
  end if;
  if p_qr_url is null or position(v_c.chave_acesso in p_qr_url) = 0 or p_qr_url !~ '^https?://' then
    raise exception 'FISCAL_CTG_QRCODE_INVALIDO: URL do QR Code ausente, sem a chave de acesso ou sem http(s).';
  end if;
  -- ----- identidade fiscal (art. 43 p.u.): destinatário/emitente/valor/datas/numeração não mudam entre geração e regeração -----
  v_dest := coalesce(p_identidade ->> 'dest_doc', '');
  if v_dest !~ '^([0-9]{11}|[0-9]{14})?$' or coalesce(p_identidade ->> 'cnpj_emit', '') is distinct from v_cnpj then
    raise exception 'FISCAL_CTG_IDENTIDADE: identidade (cnpj_emit/dest_doc) inválida ou diverge da chave.';
  end if;
  v_dest_xml := coalesce((xpath('//n:dest/n:CPF/text()', v_x, array[ns]))[1]::text, (xpath('//n:dest/n:CNPJ/text()', v_x, array[ns]))[1]::text, '');
  if v_dest_xml <> v_dest then raise exception 'FISCAL_CTG_IDENTIDADE: destinatário do XML diverge do informado.'; end if;
  v_hash := encode(sha256(convert_to(concat_ws('|', v_cnpj, v_dest, to_char(v_c.valor_total, 'FM999999999990.00'),
              private.fiscal_ctg_dh_texto(v_c.dh_emissao), v_c.numero, v_c.serie, v_c.tp_amb, v_c.chave_acesso), 'UTF8')), 'hex');
  if v_c.identidade_sha256 is not null and v_c.identidade_sha256 <> v_hash then
    raise exception 'FISCAL_CTG_IDENTIDADE: a regeneração alterou emitente/destinatário/valor/datas/numeração — proibido (art. 43 p.u.).';
  end if;
  v_xml_hash := encode(sha256(convert_to(p_xml, 'UTF8')), 'hex');

  update public.fiscal_contingencia_documentos
     set xml_assinado = p_xml, xml_sha256 = v_xml_hash, qr_url = left(p_qr_url, 2000), status = 'preparado',
         identidade = coalesce(identidade, jsonb_build_object('cnpj_emit', v_cnpj, 'dest_doc', v_dest)),
         identidade_sha256 = v_hash
   where id = v_c.id;
  perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, case when v_c.regeneracoes > 0 then 'regeneracao' else 'preparo' end,
    'sucesso', p_motor, null, null, null, null, jsonb_build_object('xml_sha256', v_xml_hash, 'regeneracoes', v_c.regeneracoes), null);
  return jsonb_build_object('ctg_documento_id', v_c.id, 'status', 'preparado', 'xml_sha256', v_xml_hash, 'chave_acesso', v_c.chave_acesso,
    'aviso', 'Preparado: a NFC-e SÓ é considerada emitida após a impressão do DANFE e ainda NÃO está autorizada.');
end $function$

-- public.fiscal_contingencia_status()
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_status()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_cfg public.configuracoes_fiscais%rowtype;
  v_tp text;
  v_ctg jsonb;
  v_cont jsonb;
  v_venc integer; v_prox timestamptz; v_rec integer;
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para consultar a contingência fiscal.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  v_tp := case when v_cfg.nfce_ambiente = 'producao' then '1' else '2' end;
  select to_jsonb(x) into v_ctg from (
    select k.id, k.tp_amb, k.uf, k.cenario, k.motivo_codigo, k.justificativa, k.dh_inicio, k.status
      from public.fiscal_contingencias k
     where k.empresa_id = v_empresa and k.tipo_documento = 'nfce' and k.tp_amb = v_tp and k.status = 'ativa') x;
  select coalesce(jsonb_object_agg(s.status, s.n), '{}'::jsonb) into v_cont from (
    select c.status, count(*) n from public.fiscal_contingencia_documentos c
     where c.empresa_id = v_empresa and c.status in ('preparando','preparado','danfe_impresso','transmitindo','resultado_desconhecido','rejeitado','denegado')
     group by c.status) s;
  select count(*) filter (where c.prazo_transmissao < now()), min(c.prazo_transmissao) into v_venc, v_prox
    from public.fiscal_contingencia_documentos c
   where c.empresa_id = v_empresa and c.status in ('danfe_impresso','transmitindo','resultado_desconhecido','rejeitado');
  select count(*) into v_rec from public.fiscal_contingencia_reconciliacao r where r.empresa_id = v_empresa and r.situacao = 'pendente';
  return jsonb_build_object(
    'ativa', v_ctg is not null, 'contingencia', v_ctg, 'tp_amb', v_tp,
    'uf', v_cfg.uf, 'uf_habilitada', upper(btrim(coalesce(v_cfg.uf, ''))) = any (v_par.ufs_habilitadas),
    'motor_ativo', v_par.motor_ativo, 'motor_apto', private.fiscal_ctg_motor_apto(), 'capacidades', v_par.capacidades,
    'bloquear_emissao_normal', v_par.bloquear_emissao_normal, 'prazo_modo', v_par.prazo_modo,
    'contagens', v_cont, 'vencidos', coalesce(v_venc, 0), 'proximo_prazo', v_prox, 'reconciliacao_pendente', v_rec);
end $function$

-- public.fiscal_contingencia_transmissao_iniciar(p_empresa_id uuid, p_ctg_documento_id uuid, p_motor text)
CREATE OR REPLACE FUNCTION public.fiscal_contingencia_transmissao_iniciar(p_empresa_id uuid, p_ctg_documento_id uuid, p_motor text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_tent jsonb; v_ret jsonb; v_token uuid := gen_random_uuid(); v_ini text; v_envio jsonb; v_sit text;
begin
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  select * into v_doc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = p_empresa_id for update;
  if p_motor is distinct from v_c.motor or not private.fiscal_ctg_motor_apto() then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: motor "%" não confirmado/divergente.', p_motor;
  end if;
  v_ret := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent := v_ret -> 'emissao_tentativa';
  v_sit := v_tent ->> 'situacao';

  if v_c.status = 'transmitindo' then
    if v_c.lease_expira > now() then
      raise exception 'FISCAL_CTG_EM_ANDAMENTO: já existe uma transmissão em andamento para este documento.';
    end if;
    -- lease vencido sem resultado: o envio PODE ter chegado à SEFAZ -> resultado desconhecido (nunca "não enviado").
    -- Devolve (não levanta exceção) para que a mudança de estado seja gravada.
    update public.fiscal_contingencia_documentos set status = 'resultado_desconhecido', lease_expira = null where id = v_c.id;
    update public.documentos_fiscais d set atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa,situacao}', '"desconhecida"') where d.id = v_doc.id;
    perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'transmissao', 'resultado_desconhecido', p_motor, null, null, null, null,
      jsonb_build_object('motivo', 'lease_expirado_sem_resultado'), null);
    return jsonb_build_object('bloqueado', true, 'codigo', 'FISCAL_CTG_RESULTADO_DESCONHECIDO',
      'mensagem', 'A transmissão anterior não devolveu resultado. Consulte a SEFAZ pela chave antes de reenviar.');
  end if;

  if not (v_c.status = 'danfe_impresso'
          or (v_c.status = 'preparado' and v_c.regeneracoes > 0 and v_c.danfe_impresso_em is not null)
          or v_c.status = 'resultado_desconhecido') then
    raise exception 'FISCAL_CTG_ESTADO: o documento está "%" e não pode ser transmitido (a NFC-e só é transmitida depois de emitida/impressa).', v_c.status;
  end if;
  if v_c.danfe_impresso_em is null then
    raise exception 'FISCAL_CTG_ESTADO: o DANFE ainda não foi impresso — a NFC-e em contingência não está emitida.';
  end if;
  if v_c.xml_assinado is null or encode(sha256(convert_to(v_c.xml_assinado, 'UTF8')), 'hex') <> v_c.xml_sha256 then
    raise exception 'FISCAL_CTG_XML_INVALIDO: XML ausente ou com hash divergente do registrado.';
  end if;
  if v_doc.status <> 'processando' then
    raise exception 'FISCAL_CTG_ESTADO: o documento fiscal está "%".', v_doc.status;
  end if;
  -- conciliação: resultado desconhecido só reenvia com liberação baseada em evidência (037) ou reenvio idempotente confirmado.
  if v_c.status = 'resultado_desconhecido'
     and v_sit is distinct from 'liberada_para_reenvio'
     and coalesce((v_par.capacidades ->> 'reenvio_idempotente')::boolean, false) is not true then
    raise exception 'FISCAL_CTG_CONCILIACAO_PENDENTE: o resultado do envio anterior é desconhecido — consulte a SEFAZ (fiscal-consultar-documento) e aguarde a liberação com evidência antes de reenviar.';
  end if;
  if v_sit not in ('em_curso', 'liberada_para_reenvio', 'finalizada', 'enviando', 'desconhecida') then
    raise exception 'FISCAL_CTG_ESTADO: marcador de tentativa inesperado (%).', coalesce(v_sit, 'nenhum');
  end if;
  if v_sit in ('enviando', 'desconhecida') and v_c.status <> 'resultado_desconhecido' then
    raise exception 'FISCAL_CTG_ESTADO: marcador "%" incompatível com o estado "%".', v_sit, v_c.status;
  end if;

  v_ini := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  v_envio := jsonb_build_object('n', v_c.tentativas_transmissao + 1, 'dhEmi', private.fiscal_ctg_dh_texto(v_c.dh_emissao),
                                'chave_prevista', v_c.chave_acesso, 'envio_iniciado_em', v_ini, 'modo', 'contingencia');
  update public.fiscal_contingencia_documentos
     set status = 'transmitindo', lease_token = v_token, lease_expira = now() + make_interval(secs => v_par.lease_transmissao_segundos),
         tentativas_transmissao = tentativas_transmissao + 1, ultima_tentativa_em = now()
   where id = v_c.id;
  v_tent := v_tent || jsonb_build_object('situacao', 'enviando', 'envio_iniciado_em', v_ini,
              'envios', coalesce(v_tent -> 'envios', '[]'::jsonb) || jsonb_build_array(v_envio),
              'tentativas', coalesce((v_tent ->> 'tentativas')::int, 0) + 1);
  update public.documentos_fiscais d set atualizado_em = now(), retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent)
   where d.id = v_doc.id and d.empresa_id = p_empresa_id;
  perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'transmissao', 'info', p_motor, null, null, null, null,
    jsonb_build_object('fase', 'inicio', 'tentativa', v_c.tentativas_transmissao + 1), null);
  return private.fiscal_ctg_identidade(v_c) || jsonb_build_object('lease_token', v_token, 'xml_assinado', v_c.xml_assinado,
    'xml_sha256', v_c.xml_sha256, 'tentativa', v_c.tentativas_transmissao + 1, 'fora_de_prazo', now() > v_c.prazo_transmissao);
end $function$

-- public.fiscal_corrigir_produtos_listar(p_busca text, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.fiscal_corrigir_produtos_listar(p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_info    jsonb;
  v_regime  text;
  v_busca   text := nullif(btrim(coalesce(p_busca, '')), '');
  v_like    text;
  v_limite  integer := least(greatest(coalesce(p_limite, 100), 1), 200);
  v_offset  integer := greatest(coalesce(p_offset, 0), 0);
  v_total   bigint;
  v_filtro  bigint;
  v_itens   jsonb;
begin
  if not private.perm('fiscal') then
    raise exception 'Você não tem permissão para acessar o módulo Fiscal.' using errcode = '42501';
  end if;

  v_info := private.fcp_regime_info(v_empresa);
  if (v_info ->> 'bloqueado')::boolean then
    return jsonb_build_object('bloqueado', true, 'motivo', v_info ->> 'motivo', 'mensagem', v_info ->> 'mensagem',
                              'regime', null, 'total_pendentes', null, 'total_filtrado', null,
                              'limite', v_limite, 'offset', v_offset, 'itens', '[]'::jsonb);
  end if;
  v_regime := v_info ->> 'regime';

  if v_busca is not null then
    v_like := '%' || replace(replace(replace(v_busca, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  -- Uma única passada pelos produtos da empresa: a regra de pendência (fcp_pendencias) é avaliada
  -- uma vez por produto; contagens e página saem do mesmo conjunto.
  with todos as materialized (
    select p.id, p.codigo, p.nome, p.gtin,
           private.fcp_pendencias(p.ncm, p.cfop, p.cst_csosn, p.origem_mercadoria, p.unidade_comercial, v_regime) as pend
      from public.produtos p
     where p.empresa_id = v_empresa and p.tipo_fiscal = 'produto' and p.ativo   -- [046:fiscal_listar]
  ),
  pendentes as materialized (
    select * from todos where cardinality(pend) > 0
  ),
  filtrados as materialized (
    select * from pendentes t
     where v_busca is null or t.nome ilike v_like or t.codigo ilike v_like or t.gtin ilike v_like
  ),
  pagina as (
    select * from filtrados order by nome, id limit v_limite offset v_offset
  )
  select (select count(*) from pendentes),
         (select count(*) from filtrados),
         coalesce(jsonb_agg(jsonb_build_object(
             'id', p.id, 'codigo', p.codigo, 'nome', p.nome,
             'ncm', p.ncm, 'cfop', p.cfop, 'cst_csosn', p.cst_csosn,
             'origem', p.origem_mercadoria, 'unidade', p.unidade_comercial,
             'estoque', p.quantidade_estoque,
             'unidade_sensivel', private.fcp_unidade_sensivel(v_empresa, p.id, p.vendavel_pacote,
                                   coalesce((to_jsonb(p) ->> 'venda_granel')::boolean, false)),
             'pendencias', to_jsonb(g.pend)) order by g.nome, g.id), '[]'::jsonb)
    into v_total, v_filtro, v_itens
    from pagina g
    join public.produtos p on p.id = g.id and p.empresa_id = v_empresa;

  return jsonb_build_object('bloqueado', false, 'regime', v_regime,
                            'total_pendentes', v_total, 'total_filtrado', v_filtro,
                            'limite', v_limite, 'offset', v_offset, 'itens', v_itens);
end;
$function$

-- public.fiscal_corrigir_produtos_salvar(p_alteracoes jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_corrigir_produtos_salvar(p_alteracoes jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_user     uuid := (select auth.uid());
  v_lote     uuid := gen_random_uuid();
  v_info     jsonb;
  v_regime   text;
  v_item     jsonb;
  v_res      jsonb := '[]'::jsonb;
  v_erros    jsonb;
  v_ok       integer := 0;
  v_sem      integer := 0;
  v_ko       integer := 0;
  v_vistos   uuid[] := '{}';
  v_p        public.produtos%rowtype;
  v_id       uuid;
  v_novo     jsonb;
  v_antes    jsonb;
  v_k        text;
  v_val      text;
  v_cur      text;
  v_ncm text; v_cfop text; v_cst text; v_ori text; v_uni text;
  v_ant_uni  text;
  v_pend     text[];
  v_confirma boolean;
  v_granel   boolean;
  v_sens     boolean;
  v_mudou    boolean;
  v_linhas   integer;
begin
  if v_user is null then
    raise exception 'Sessão expirada. Faça login novamente.' using errcode = '28000';
  end if;
  if not (private.perm('fiscal') and private.perm('produtos')) then
    raise exception 'Você precisa das permissões Fiscal e Produtos para salvar correções.' using errcode = '42501';
  end if;
  if p_alteracoes is null or jsonb_typeof(p_alteracoes) <> 'array' or jsonb_array_length(p_alteracoes) = 0 then
    raise exception 'Nenhuma alteração informada.';
  end if;
  if jsonb_array_length(p_alteracoes) > 500 then
    raise exception 'Envie no máximo 500 produtos por vez.';
  end if;

  v_info := private.fcp_regime_info(v_empresa);
  if (v_info ->> 'bloqueado')::boolean then
    raise exception '%', v_info ->> 'mensagem' using errcode = 'P0001';
  end if;
  v_regime := v_info ->> 'regime';

  -- nunca segurar uma venda: espera curta por bloqueio de linha
  perform set_config('lock_timeout', '3000', true);

  -- ordem estável por id evita travamento cruzado entre dois usuários
  for v_item in
    select e.value from jsonb_array_elements(p_alteracoes) as e(value) order by e.value ->> 'id'
  loop
    v_erros := '[]'::jsonb;
    v_id := null;
    begin   -- sub-transação: falha aqui desfaz só ESTE produto
      begin
        v_id := (v_item ->> 'id')::uuid;
      exception when others then
        v_erros := v_erros || jsonb_build_object('campo', 'produto', 'mensagem', 'Identificador de produto inválido.');
      end;
      v_novo  := coalesce(v_item -> 'novo', '{}'::jsonb);
      v_antes := coalesce(v_item -> 'antes', '{}'::jsonb);
      v_confirma := coalesce((v_item ->> 'confirmar_unidade')::boolean, false);

      if jsonb_typeof(v_novo) <> 'object' or jsonb_typeof(v_antes) <> 'object' or v_novo = '{}'::jsonb then
        v_erros := v_erros || jsonb_build_object('campo', 'produto', 'mensagem', 'Formato de alteração inválido.');
      end if;
      if v_id is not null then
        if v_id = any (v_vistos) then
          v_erros := v_erros || jsonb_build_object('campo', 'produto', 'mensagem', 'Produto repetido no mesmo envio.');
        end if;
        v_vistos := v_vistos || v_id;
      end if;

      if jsonb_array_length(v_erros) = 0 then
        select * into v_p from public.produtos
         where id = v_id and empresa_id = v_empresa and tipo_fiscal = 'produto' and ativo   -- [046:fiscal_salvar]
           for update;
        if not found then
          v_erros := v_erros || jsonb_build_object('campo', 'produto', 'mensagem', 'Produto não encontrado nesta empresa ou está inativo.');
        end if;
      end if;

      if jsonb_array_length(v_erros) = 0 then
        -- só os cinco campos fiscais; e o valor anterior de cada um é obrigatório (anti-sobrescrita)
        for v_k in select jsonb_object_keys(v_novo) loop
          if v_k not in ('ncm','cfop','cst_csosn','origem','unidade') then
            v_erros := v_erros || jsonb_build_object('campo', v_k, 'mensagem', 'Campo não pode ser alterado por esta ferramenta.');
          elsif not (v_antes ? v_k) then
            v_erros := v_erros || jsonb_build_object('campo', v_k, 'mensagem', 'Valor anterior não informado. Recarregue a lista.');
          else
            v_cur := case v_k when 'ncm' then v_p.ncm when 'cfop' then v_p.cfop when 'cst_csosn' then v_p.cst_csosn
                              when 'origem' then v_p.origem_mercadoria else v_p.unidade_comercial end;
            if coalesce(btrim(v_cur), '') is distinct from coalesce(btrim(v_antes ->> v_k), '') then
              v_erros := v_erros || jsonb_build_object('campo', v_k,
                'mensagem', 'Este produto foi alterado por outra pessoa. Recarregue a lista.');
            end if;
          end if;
        end loop;
      end if;

      if jsonb_array_length(v_erros) = 0 then
        v_ncm := v_p.ncm; v_cfop := v_p.cfop; v_cst := v_p.cst_csosn;
        v_ori := v_p.origem_mercadoria; v_uni := v_p.unidade_comercial;

        if v_novo ? 'ncm' then
          v_val := regexp_replace(coalesce(v_novo ->> 'ncm', ''), '[^0-9]', '', 'g');
          if not private.fcp_ncm_ok(v_val) then
            v_erros := v_erros || jsonb_build_object('campo', 'ncm',
              'mensagem', 'NCM deve ter 8 dígitos, com capítulo de 01 a 97 (exceto 77).');
          else v_ncm := v_val; end if;
        end if;

        if v_novo ? 'cfop' then
          v_val := regexp_replace(coalesce(v_novo ->> 'cfop', ''), '[^0-9]', '', 'g');
          if v_val !~ '^[0-9]{4}$' then
            v_erros := v_erros || jsonb_build_object('campo', 'cfop', 'mensagem', 'CFOP deve ter 4 dígitos.');
          elsif v_val ~ '^[123]' then
            v_erros := v_erros || jsonb_build_object('campo', 'cfop', 'mensagem', 'CFOP de entrada não serve para venda. Use um CFOP 5.xxx.');
          elsif not private.fcp_cfop_ok(v_val) then
            v_erros := v_erros || jsonb_build_object('campo', 'cfop', 'mensagem', 'A NFC-e aceita apenas operação interna: CFOP 5.xxx.');
          else v_cfop := v_val; end if;
        end if;

        if v_novo ? 'cst_csosn' then
          v_val := regexp_replace(coalesce(v_novo ->> 'cst_csosn', ''), '[^0-9]', '', 'g');
          if not private.fcp_cst_ok(v_val, v_regime) then
            v_erros := v_erros || jsonb_build_object('campo', 'cst_csosn',
              'mensagem', case when v_regime = 'csosn' then 'Esta empresa usa CSOSN (3 dígitos, ex.: 102, 500).'
                               when v_regime = 'qualquer' then 'Informe um CSOSN (3 dígitos, ex.: 102, 500) ou um CST (2 dígitos, ex.: 00, 60) válido.'
                               when v_val in ('02','15','53','61') then 'CST monofásico ('||v_val||') ainda não é suportado pelo emissor. Use outro CST ou trate no cadastro completo.'
                               else 'Esta empresa usa CST (2 dígitos, ex.: 00, 60).' end);
          else v_cst := v_val; end if;
        end if;

        if v_novo ? 'origem' then
          v_val := btrim(coalesce(v_novo ->> 'origem', ''));
          if v_val ~ '^[0-8]([^0-9].*)?$' then v_val := substr(v_val, 1, 1); end if;   -- aceita "0 - Nacional"
          if v_val !~ '^[0-8]$' then
            v_erros := v_erros || jsonb_build_object('campo', 'origem', 'mensagem', 'Origem deve ser um dígito de 0 a 8.');
          else v_ori := v_val; end if;
        end if;

        if v_novo ? 'unidade' then
          v_val := private.fcp_unidade_normalizar(v_novo ->> 'unidade');
          v_ant_uni := btrim(coalesce(v_p.unidade_comercial, ''));
          v_granel := coalesce((to_jsonb(v_p) ->> 'venda_granel')::boolean, false);

          if v_val !~ '^[^[:space:]]{1,6}$' then
            v_erros := v_erros || jsonb_build_object('campo', 'unidade', 'mensagem', 'Unidade deve ter de 1 a 6 caracteres, sem espaços.');
          elsif not private.fcp_unidade_padrao(v_val)
                and not exists (select 1 from public.produtos o
                                 where o.empresa_id = v_empresa and o.id <> v_p.id
                                   and upper(btrim(coalesce(o.unidade_comercial, ''))) = v_val) then
            v_erros := v_erros || jsonb_build_object('campo', 'unidade',
              'mensagem', 'Unidade fora da lista do cadastro de produtos. Escolha uma da lista.');
          elsif private.fcp_unidade_normalizar(v_ant_uni) is distinct from v_val then
            -- troca com mudança de significado: regras de proteção do estoque, pacotes e Bar
            v_sens := private.fcp_unidade_sensivel(v_empresa, v_p.id, v_p.vendavel_pacote, v_granel);
            if v_ant_uni = '' then
              -- nível A: não havia unidade (caso comum)
              if v_sens and not v_confirma then
                v_erros := v_erros || jsonb_build_object('campo', 'unidade',
                  'mensagem', 'Este produto participa de pacote, venda a granel ou receita do Bar. Confirme para definir a unidade.');
              else v_uni := v_val; end if;
            elsif v_sens then
              v_erros := v_erros || jsonb_build_object('campo', 'unidade',
                'mensagem', 'Produto com pacote, venda a granel ou receita do Bar: altere a unidade pelo cadastro do produto.');
            elsif not v_confirma then
              v_erros := v_erros || jsonb_build_object('campo', 'unidade',
                'mensagem', 'Troca de unidade já preenchida exige confirmação. Confira o estoque antes.');
            elsif v_ant_uni ~ '^[^[:space:]]{1,6}$' and v_p.quantidade_estoque <> 0 then
              -- nível C: unidade válida trocada por outra, com estoque
              v_erros := v_erros || jsonb_build_object('campo', 'unidade',
                'mensagem', 'O produto tem estoque e a unidade atual é válida. Zere o estoque ou altere pelo cadastro do produto.');
            elsif v_p.quantidade_estoque <> trunc(v_p.quantidade_estoque)
                  and v_val = any (array['UN','PAR','JG','KIT','CJ','DZ','MIL','CX','PCT','SC','FD','RL']) then
              -- nível B: unidade inválida, mas o estoque é fracionado e a nova unidade é inteira
              v_erros := v_erros || jsonb_build_object('campo', 'unidade',
                'mensagem', 'O estoque tem quantidade fracionada e esta unidade é inteira. Altere pelo cadastro do produto.');
            else v_uni := v_val; end if;
          else
            v_uni := v_val;   -- mesma unidade (só caixa alta/sinônimo): normaliza sem mudar o significado
          end if;
        end if;
      end if;

      if jsonb_array_length(v_erros) > 0 then
        raise exception 'validacao' using errcode = 'FCP01';
      end if;

      v_mudou := v_ncm is distinct from v_p.ncm or v_cfop is distinct from v_p.cfop
              or v_cst is distinct from v_p.cst_csosn or v_ori is distinct from v_p.origem_mercadoria
              or v_uni is distinct from v_p.unidade_comercial;

      if v_mudou then
        update public.produtos
           set ncm = v_ncm, cfop = v_cfop, cst_csosn = v_cst,
               origem_mercadoria = v_ori, unidade_comercial = v_uni
         where id = v_p.id and empresa_id = v_empresa;
        get diagnostics v_linhas = row_count;
        if v_linhas <> 1 then
          raise exception 'O produto não pôde ser atualizado.';
        end if;

        insert into public.fiscal_produto_historico
               (empresa_id, produto_id, usuario_id, campo, valor_anterior, valor_novo, lote)
        select v_empresa, v_p.id, v_user, x.campo, x.antes, x.depois, v_lote
          from (values
                 ('ncm',               v_p.ncm,               v_ncm),
                 ('cfop',              v_p.cfop,              v_cfop),
                 ('cst_csosn',         v_p.cst_csosn,         v_cst),
                 ('origem_mercadoria', v_p.origem_mercadoria, v_ori),
                 ('unidade_comercial', v_p.unidade_comercial, v_uni)
               ) as x(campo, antes, depois)
         where x.antes is distinct from x.depois;
        v_ok := v_ok + 1;
      else
        v_sem := v_sem + 1;
      end if;

      v_pend := private.fcp_pendencias(v_ncm, v_cfop, v_cst, v_ori, v_uni, v_regime);
      v_res := v_res || jsonb_build_object('id', v_p.id, 'ok', true, 'alterado', v_mudou,
                 'completo', cardinality(v_pend) = 0, 'pendencias', to_jsonb(v_pend),
                 'avisos', private.fcp_avisos(v_cfop, v_cst, v_regime), 'erros', '[]'::jsonb);
    exception
      when sqlstate 'FCP01' then
        v_ko := v_ko + 1;
        v_res := v_res || jsonb_build_object('id', v_id, 'ok', false, 'erros', v_erros);
      when lock_not_available then
        v_ko := v_ko + 1;
        v_res := v_res || jsonb_build_object('id', v_id, 'ok', false,
                   'erros', jsonb_build_array(jsonb_build_object('campo', 'produto',
                            'mensagem', 'Produto em uso por outra operação agora. Tente salvar de novo em instantes.')));
      when others then
        v_ko := v_ko + 1;
        v_res := v_res || jsonb_build_object('id', v_id, 'ok', false,
                   'erros', jsonb_build_array(jsonb_build_object('campo', 'produto',
                            'mensagem', 'Não foi possível salvar este produto: ' || sqlerrm)));
    end;
  end loop;

  return jsonb_build_object('lote', v_lote, 'salvos', v_ok, 'sem_alteracao', v_sem, 'com_erro', v_ko, 'resultados', v_res);
end;
$function$

-- public.fiscal_corrigir_produtos_sugestoes(p_campo text, p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.fiscal_corrigir_produtos_sugestoes(p_campo text, p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_info    jsonb;
  v_regime  text;
  v_campo   text := lower(btrim(coalesce(p_campo, '')));
  v_busca   text := nullif(btrim(coalesce(p_busca, '')), '');
  v_like    text;
  v_limite  integer := least(greatest(coalesce(p_limite, 30), 1), 100);
  v_res     jsonb;
begin
  if not private.perm('fiscal') then
    raise exception 'Você não tem permissão para acessar o módulo Fiscal.' using errcode = '42501';
  end if;
  if v_campo not in ('ncm', 'cfop', 'cst_csosn', 'origem', 'unidade') then
    raise exception 'Campo inválido para sugestões.';
  end if;
  v_info := private.fcp_regime_info(v_empresa);
  if (v_info ->> 'bloqueado')::boolean then
    raise exception '%', v_info ->> 'mensagem' using errcode = 'P0001';
  end if;
  v_regime := v_info ->> 'regime';
  if v_busca is not null then
    v_like := '%' || replace(replace(replace(v_busca, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;

  with
  usados as (
    select u.valor, count(*)::int as qtd
      from (
        select case v_campo
                 when 'ncm'       then btrim(p.ncm)
                 when 'cfop'      then btrim(p.cfop)
                 when 'cst_csosn' then btrim(p.cst_csosn)
                 when 'origem'    then btrim(p.origem_mercadoria)
                 when 'unidade'   then upper(btrim(p.unidade_comercial))
               end as valor
          from public.produtos p
         where p.empresa_id = v_empresa and p.tipo_fiscal = 'produto' and p.ativo   -- [046:fiscal_sugestoes]
      ) u
     where u.valor is not null
       and case v_campo
             when 'ncm'       then private.fcp_ncm_ok(u.valor)
             when 'cfop'      then private.fcp_cfop_ok(u.valor)
             when 'cst_csosn' then private.fcp_cst_ok(u.valor, v_regime)
             when 'origem'    then u.valor ~ '^[0-8]$'
             when 'unidade'   then u.valor ~ '^[^[:space:]]{1,6}$'
           end
     group by u.valor
  ),
  catalogo as (
    select c.valor, c.descricao from (values
      ('origem', '0', '0 - Nacional (exceto 3, 4, 5 e 8)'),
      ('origem', '1', '1 - Estrangeira, importação direta'),
      ('origem', '2', '2 - Estrangeira, adquirida no mercado interno'),
      ('origem', '3', '3 - Nacional, conteúdo de importação acima de 40% e até 70%'),
      ('origem', '4', '4 - Nacional, processos produtivos básicos'),
      ('origem', '5', '5 - Nacional, conteúdo de importação até 40%'),
      ('origem', '6', '6 - Estrangeira, importação direta, sem similar nacional'),
      ('origem', '7', '7 - Estrangeira, mercado interno, sem similar nacional'),
      ('origem', '8', '8 - Nacional, conteúdo de importação acima de 70%'),
      ('csosn', '101', '101 - Tributada com permissão de crédito'),
      ('csosn', '102', '102 - Tributada sem permissão de crédito'),
      ('csosn', '103', '103 - Isenção do ICMS para faixa de receita bruta'),
      ('csosn', '201', '201 - Com permissão de crédito e ST'),
      ('csosn', '202', '202 - Sem permissão de crédito e com ST'),
      ('csosn', '203', '203 - Isenção para faixa de receita bruta e com ST'),
      ('csosn', '300', '300 - Imune'),
      ('csosn', '400', '400 - Não tributada pelo Simples Nacional'),
      ('csosn', '500', '500 - ICMS cobrado anteriormente por ST ou antecipação'),
      ('csosn', '900', '900 - Outros'),
      ('cst', '00', '00 - Tributada integralmente'),
      ('cst', '10', '10 - Tributada e com cobrança de ICMS por ST'),
      ('cst', '20', '20 - Com redução de base de cálculo'),
      ('cst', '30', '30 - Isenta ou não tributada e com cobrança de ICMS por ST'),
      ('cst', '40', '40 - Isenta'),
      ('cst', '41', '41 - Não tributada'),
      ('cst', '50', '50 - Suspensão'),
      ('cst', '51', '51 - Diferimento'),
      ('cst', '60', '60 - ICMS cobrado anteriormente por ST'),
      ('cst', '70', '70 - Com redução de base e cobrança de ICMS por ST'),
      ('cst', '90', '90 - Outras'),
      ('cfop', '5101', '5101 - Venda de produção do estabelecimento'),
      ('cfop', '5102', '5102 - Venda de mercadoria adquirida ou recebida de terceiros'),
      ('cfop', '5401', '5401 - Venda de produção própria sujeita a ST (substituto)'),
      ('cfop', '5403', '5403 - Venda de mercadoria de terceiros sujeita a ST (substituto)'),
      ('cfop', '5405', '5405 - Venda de mercadoria de terceiros sujeita a ST (substituído)'),
      ('cfop', '5656', '5656 - Venda de combustível/lubrificante de terceiros a consumidor final'),
      ('unidade', 'UN', 'UN - Unidade'),     ('unidade', 'KG', 'KG - Quilograma'),
      ('unidade', 'G', 'G - Grama'),         ('unidade', 'L', 'L - Litro'),
      ('unidade', 'ML', 'ML - Mililitro'),   ('unidade', 'CX', 'CX - Caixa'),
      ('unidade', 'PCT', 'PCT - Pacote'),    ('unidade', 'SC', 'SC - Saco'),
      ('unidade', 'FD', 'FD - Fardo'),       ('unidade', 'MG', 'MG - Miligrama'),
      ('unidade', 'GL', 'GL - Galão'),       ('unidade', 'BD', 'BD - Balde'),
      ('unidade', 'GRF', 'GRF - Garrafa'),   ('unidade', 'FR', 'FR - Frasco'),
      ('unidade', 'TB', 'TB - Tubo'),        ('unidade', 'LT', 'LT - Lata'),
      ('unidade', 'AMP', 'AMP - Ampola'),    ('unidade', 'BIS', 'BIS - Bisnaga'),
      ('unidade', 'M', 'M - Metro'),         ('unidade', 'CM', 'CM - Centímetro'),
      ('unidade', 'MM', 'MM - Milímetro'),   ('unidade', 'M2', 'M2 - Metro quadrado'),
      ('unidade', 'M3', 'M3 - Metro cúbico'),('unidade', 'RL', 'RL - Rolo'),
      ('unidade', 'PAR', 'PAR - Par'),       ('unidade', 'JG', 'JG - Jogo'),
      ('unidade', 'KIT', 'KIT - Kit'),       ('unidade', 'CJ', 'CJ - Conjunto'),
      ('unidade', 'DZ', 'DZ - Dúzia'),       ('unidade', 'MIL', 'MIL - Milheiro')
    ) as c(campo, valor, descricao)
     where c.campo = case v_campo when 'cst_csosn' then v_regime else v_campo end
        or (v_campo = 'cst_csosn' and v_regime = 'qualquer' and c.campo in ('csosn', 'cst'))
  ),
  todos as (
    select u.valor, c.descricao, u.qtd, 1 as ord
      from usados u left join catalogo c on c.valor = u.valor
    union all
    select c.valor, c.descricao, 0, 2
      from catalogo c
     where not exists (select 1 from usados u where u.valor = c.valor)
  )
  select coalesce(jsonb_agg(jsonb_build_object(
           'valor', t.valor, 'descricao', t.descricao,
           'fonte', case t.ord when 1 then 'usado_em_produtos' else 'catalogo' end,
           'qtd', t.qtd) order by t.ord, t.qtd desc, t.valor), '[]'::jsonb)
    into v_res
    from (
      select * from todos
       where v_busca is null or valor ilike v_like or coalesce(descricao, '') ilike v_like
       order by ord, qtd desc, valor
       limit v_limite
    ) t;

  return jsonb_build_object('campo', v_campo, 'regime', v_regime, 'itens', v_res);
end;
$function$

-- public.fiscal_ctg_auto_aplicar_resultado(p_empresa_id uuid, p_ctg_documento_id uuid, p_lease_token uuid, p_resultado jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_ctg_auto_aplicar_resultado(p_empresa_id uuid, p_ctg_documento_id uuid, p_lease_token uuid, p_resultado jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_r jsonb; v_st text; v_seg integer; v_erro text;
begin
  select * into v_par from public.fiscal_contingencia_parametros;
  v_r := public.fiscal_contingencia_aplicar_resultado(p_empresa_id, p_ctg_documento_id, p_lease_token, 'transmissao', p_resultado);
  v_st := v_r ->> 'status';
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id;
  if v_st = 'autorizado' then
    update public.documentos_fiscais d
       set id_dfe = coalesce(nullif(left(p_resultado ->> 'id_dfe', 80), ''), d.id_dfe),
           xml_url = coalesce(nullif(left(p_resultado ->> 'xml_url', 2000), ''), d.xml_url),
           pdf_url = coalesce(nullif(left(p_resultado ->> 'pdf_url', 2000), ''), d.pdf_url)
     where d.id = v_c.documento_fiscal_id and d.empresa_id = p_empresa_id and d.status = 'autorizada';
    update public.fiscal_contingencia_documentos set proxima_tentativa_em = null, ultimo_erro = null where id = v_c.id;
  elsif v_st in ('rejeitado', 'denegado') then
    update public.fiscal_contingencia_documentos
       set proxima_tentativa_em = null, ultimo_erro = left(btrim(coalesce(c_stat, '') || ' ' || coalesce(x_motivo, '')), 300) where id = v_c.id;
  else
    -- preparando (nada saiu), resultado_desconhecido (consulta antes de reenviar) ou outro: agenda pelo backoff
    v_seg := private.fiscal_ctg_backoff(v_c.tentativas_auto);
    v_erro := left(coalesce(nullif(btrim(coalesce(p_resultado ->> 'c_stat', '') || ' ' || coalesce(p_resultado ->> 'x_motivo', '')), ''),
                            p_resultado ->> 'categoria', p_resultado ->> 'classe'), 300);
    update public.fiscal_contingencia_documentos
       set proxima_tentativa_em = now() + make_interval(secs => v_seg), ultimo_erro = v_erro where id = v_c.id;
  end if;
  return v_r;
end $function$

-- public.fiscal_ctg_auto_iniciar(p_empresa_id uuid, p_ctg_documento_id uuid, p_origem text)
CREATE OR REPLACE FUNCTION public.fiscal_ctg_auto_iniciar(p_empresa_id uuid, p_ctg_documento_id uuid, p_origem text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_q public.fiscal_requisicoes_originais%rowtype;
  v_ret jsonb; v_tent jsonb; v_sit text; v_token uuid := gen_random_uuid(); v_ini text; v_envio jsonb;
begin
  if p_origem is null or p_origem not in ('cron', 'usuario') then raise exception 'Origem inválida.'; end if;
  select * into v_par from public.fiscal_contingencia_parametros;
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  select * into v_doc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = p_empresa_id for update;
  if not private.fiscal_ctg_modo_post() or not private.fiscal_ctg_motor_apto() or v_c.motor <> 'dadosjah' then
    raise exception 'FISCAL_CTG_MOTOR_NAO_CONFIRMADO: a emissão tpEmis=9 pela Dados Jah (POST) não está confirmada neste sistema.';
  end if;
  if p_origem = 'cron' then
    if not v_par.retransmissao_automatica then raise exception 'FISCAL_CTG_AUTOMATICA_DESLIGADA: a retransmissão automática está desligada.'; end if;
    if v_c.tentativas_auto >= v_par.max_tentativas_auto then
      raise exception 'FISCAL_CTG_LIMITE_TENTATIVAS: limite de % tentativas automáticas atingido; a retransmissão passa a ser manual.', v_par.max_tentativas_auto;
    end if;
  end if;
  if v_c.xml_assinado is not null then
    raise exception 'FISCAL_CTG_ESTADO: este documento já tem XML assinado/impresso; use a transmissão do XML (nunca re-gerar).';
  end if;
  if v_c.status = 'transmitindo' then
    if v_c.lease_expira > now() then raise exception 'FISCAL_CTG_EM_ANDAMENTO: já existe uma transmissão em andamento para este documento.'; end if;
    update public.fiscal_contingencia_documentos set status = 'resultado_desconhecido', lease_expira = null where id = v_c.id;
    update public.documentos_fiscais d set atualizado_em = now(), retorno_provedor = jsonb_set(d.retorno_provedor, '{emissao_tentativa,situacao}', '"desconhecida"')
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'transmissao', 'resultado_desconhecido', 'dadosjah', null, null, null, null,
      jsonb_build_object('motivo', 'lease_expirado_sem_resultado'), null);
    return jsonb_build_object('bloqueado', true, 'codigo', 'FISCAL_CTG_RESULTADO_DESCONHECIDO',
      'mensagem', 'A tentativa anterior não devolveu resultado. Consulte a SEFAZ pela chave antes de reenviar.');
  end if;
  if v_c.status not in ('preparando', 'resultado_desconhecido') then
    raise exception 'FISCAL_CTG_ESTADO: o documento está "%" e não aceita envio por este caminho.', v_c.status;
  end if;
  if v_doc.status <> 'processando' then raise exception 'FISCAL_CTG_ESTADO: o documento fiscal está "%".', v_doc.status; end if;
  v_ret := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent := coalesce(v_ret -> 'emissao_tentativa', '{}'::jsonb);
  v_sit := v_tent ->> 'situacao';
  -- Resultado incerto NUNCA reenvia sem consulta + liberação com evidência (037); a SEFAZ também deduplica pela chave, mas não confiamos só nisso.
  if v_c.status = 'resultado_desconhecido' and v_sit is distinct from 'liberada_para_reenvio'
     and coalesce((v_par.capacidades ->> 'reenvio_idempotente')::boolean, false) is not true then
    raise exception 'FISCAL_CTG_CONCILIACAO_PENDENTE: o resultado do envio anterior é desconhecido — consulte a SEFAZ e aguarde a liberação com evidência antes de reenviar.';
  end if;
  if v_sit not in ('em_curso', 'liberada_para_reenvio', 'enviando', 'desconhecida') then
    raise exception 'FISCAL_CTG_ESTADO: marcador de tentativa inesperado (%).', coalesce(v_sit, 'nenhum');
  end if;
  if v_sit in ('enviando', 'desconhecida') and v_c.status <> 'resultado_desconhecido' then
    raise exception 'FISCAL_CTG_ESTADO: marcador "%" incompatível com o estado "%".', v_sit, v_c.status;
  end if;
  select * into v_q from public.fiscal_requisicoes_originais q
   where q.empresa_id = p_empresa_id and q.documento_fiscal_id = v_c.documento_fiscal_id and q.numero = v_c.numero and q.serie = v_c.serie and q.tp_amb = v_c.tp_amb
   order by q.criado_em desc limit 1;
  if not found then
    raise exception 'FISCAL_CTG_SEM_REQUISICAO: a requisição original desta NFC-e não foi preservada (emitida antes da Migration 44). Não é possível retransmitir automaticamente.';
  end if;

  v_ini := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
  v_envio := jsonb_build_object('n', v_c.tentativas_transmissao + 1, 'dhEmi', private.fiscal_ctg_dh_texto(v_c.dh_emissao),
                                'chave_prevista', v_c.chave_acesso, 'envio_iniciado_em', v_ini, 'modo', 'contingencia', 'via', 'post_tpemis9');
  update public.fiscal_contingencia_documentos
     set status = 'transmitindo', lease_token = v_token, lease_expira = now() + make_interval(secs => v_par.lease_transmissao_segundos),
         tentativas_transmissao = tentativas_transmissao + 1, tentativas_auto = tentativas_auto + case when p_origem = 'cron' then 1 else 0 end,
         ultima_tentativa_em = now(), requisicao_id = v_q.id
   where id = v_c.id;
  v_tent := v_tent || jsonb_build_object('situacao', 'enviando', 'envio_iniciado_em', v_ini,
              'envios', coalesce(v_tent -> 'envios', '[]'::jsonb) || jsonb_build_array(v_envio),
              'tentativas', coalesce((v_tent ->> 'tentativas')::int, 0) + 1);
  update public.documentos_fiscais d set atualizado_em = now(), retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent)
   where d.id = v_doc.id and d.empresa_id = p_empresa_id;
  perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'transmissao', 'info', 'dadosjah', null, null, null, null,
    jsonb_build_object('fase', 'inicio', 'via', 'post_tpemis9', 'origem', p_origem, 'tentativa', v_c.tentativas_transmissao + 1, 'requisicao_id', v_q.id), null);
  return private.fiscal_ctg_identidade(v_c) || jsonb_build_object('lease_token', v_token, 'requisicao', v_q.requisicao, 'requisicao_id', v_q.id,
    'tentativa', v_c.tentativas_transmissao + 1, 'fora_de_prazo', now() > v_c.prazo_transmissao,
    'cstat_indisponibilidade', to_jsonb(v_par.cstat_indisponibilidade));
end $function$

-- public.fiscal_ctg_auto_pendentes(p_limite integer)
CREATE OR REPLACE FUNCTION public.fiscal_ctg_auto_pendentes(p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_par public.fiscal_contingencia_parametros%rowtype;
  v_lim integer := least(greatest(coalesce(p_limite, 20), 1), 100);
  v_itens jsonb; r record;
begin
  select * into v_par from public.fiscal_contingencia_parametros;
  if not v_par.retransmissao_automatica or not private.fiscal_ctg_motor_apto() then
    return jsonb_build_object('ativo', false, 'itens', '[]'::jsonb);
  end if;
  -- lease vencido sem resultado: o envio PODE ter chegado à SEFAZ -> desconhecido (nunca "não enviado").
  for r in select c.id, c.empresa_id, c.contingencia_id, c.documento_fiscal_id
             from public.fiscal_contingencia_documentos c
            where c.status = 'transmitindo' and c.lease_expira <= now() for update skip locked loop
    update public.fiscal_contingencia_documentos set status = 'resultado_desconhecido', lease_expira = null where id = r.id;
    update public.documentos_fiscais d set atualizado_em = now(),
           retorno_provedor = jsonb_set(d.retorno_provedor, '{emissao_tentativa,situacao}', '"desconhecida"')
     where d.id = r.documento_fiscal_id and d.empresa_id = r.empresa_id and d.retorno_provedor #>> '{emissao_tentativa,situacao}' = 'enviando';
    perform private.fiscal_ctg_log(r.empresa_id, r.contingencia_id, r.id, 'transmissao', 'resultado_desconhecido', 'dadosjah', null, null, null, null,
      jsonb_build_object('motivo', 'lease_expirado_sem_resultado', 'origem', 'ciclo_automatico'), null);
  end loop;

  select coalesce(jsonb_agg(to_jsonb(u)), '[]'::jsonb) into v_itens from (
    select c.empresa_id, c.id as ctg_documento_id, c.documento_fiscal_id, c.status, c.tentativas_auto, c.tentativas_transmissao,
           case
             when c.status = 'resultado_desconhecido' and (d.retorno_provedor #>> '{emissao_tentativa,situacao}') is distinct from 'liberada_para_reenvio' then 'consultar'
             when c.xml_assinado is not null then 'transmitir_xml'
             else 'transmitir_post' end as acao
      from public.fiscal_contingencia_documentos c
      join public.documentos_fiscais d on d.id = c.documento_fiscal_id and d.empresa_id = c.empresa_id
     where c.status in ('preparando', 'danfe_impresso', 'resultado_desconhecido')
       and d.status = 'processando'
       and (c.proxima_tentativa_em is null or c.proxima_tentativa_em <= now())
       and c.tentativas_auto < v_par.max_tentativas_auto
       and (c.xml_assinado is not null
            or (private.fiscal_ctg_modo_post() and exists (
                  select 1 from public.fiscal_requisicoes_originais q
                   where q.empresa_id = c.empresa_id and q.documento_fiscal_id = c.documento_fiscal_id
                     and q.numero = c.numero and q.serie = c.serie and q.tp_amb = c.tp_amb)))
     order by c.prazo_transmissao, c.criado_em
     limit v_lim) u;
  return jsonb_build_object('ativo', true, 'itens', v_itens);
end $function$

-- public.fiscal_ctg_auto_pos_consulta(p_empresa_id uuid, p_ctg_documento_id uuid, p_resultado text)
CREATE OR REPLACE FUNCTION public.fiscal_ctg_auto_pos_consulta(p_empresa_id uuid, p_ctg_documento_id uuid, p_resultado text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_par public.fiscal_parametros_consulta%rowtype;
  v_c public.fiscal_contingencia_documentos%rowtype;
  v_doc public.documentos_fiscais%rowtype;
  v_av jsonb; v_ret jsonb; v_tent jsonb; v_ids jsonb; v_seg integer;
  v_quando text := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
begin
  select * into v_par from public.fiscal_parametros_consulta;
  select * into v_c from public.fiscal_contingencia_documentos c where c.id = p_ctg_documento_id and c.empresa_id = p_empresa_id for update;
  if not found then raise exception 'Documento de contingência não encontrado.'; end if;
  if v_c.status in ('autorizado', 'descartado', 'rejeitado', 'denegado') then
    return jsonb_build_object('status', v_c.status, 'liberada', false);
  end if;
  select * into v_doc from public.documentos_fiscais d where d.id = v_c.documento_fiscal_id and d.empresa_id = p_empresa_id for update;
  perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'consulta',
    case when p_resultado in ('autorizada_conciliada', 'autorizada') then 'sucesso'
         when p_resultado in ('nao_encontrada', 'em_processamento') then 'info' else 'resultado_desconhecido' end,
    'dadosjah', null, null, null, null, jsonb_build_object('resultado', p_resultado, 'origem', 'ciclo_automatico'), null);
  if v_c.status <> 'resultado_desconhecido' then
    return jsonb_build_object('status', v_c.status, 'liberada', false);
  end if;
  v_av := private.fiscal_liberacao_avaliar(p_empresa_id, v_doc.id);
  v_ret := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent := coalesce(v_ret -> 'emissao_tentativa', '{}'::jsonb);
  if (v_av ->> 'elegivel')::boolean is true and v_tent ->> 'situacao' in ('enviando', 'desconhecida') then
    select coalesce(jsonb_agg(c.id order by c.dh_consulta), '[]'::jsonb) into v_ids from public.fiscal_consultas_documento c
     where c.empresa_id = p_empresa_id and c.documento_fiscal_id = v_doc.id and c.classe = 'nao_encontrada';
    perform set_config('florest.fiscal_liberacao', v_doc.id::text, true);
    update public.documentos_fiscais d set atualizado_em = now(),
           retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object(
             'situacao', 'liberada_para_reenvio',
             'confirmacao', jsonb_build_object('tipo', 'evidencia_fiscal_automatica', 'consultas', v_ids, 'avaliacao', v_av - 'motivos',
                                               'por', null, 'em', v_quando, 'situacao_anterior', v_tent ->> 'situacao')))
     where d.id = v_doc.id and d.empresa_id = p_empresa_id;
    perform set_config('florest.fiscal_liberacao', '', true);
    insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, mensagem, payload)
    values (p_empresa_id, v_doc.id, 'liberacao_tentativa_desconhecida', 'processando',
            'Liberada para retransmissão automática com o MESMO número e a MESMA chave: consultas diretas na SEFAZ confirmam a ausência da nota.',
            jsonb_build_object('consultas', v_ids, 'em', v_quando, 'automatica', true, 'nNF', v_tent ->> 'nNF', 'serie', v_tent ->> 'serie'));
    update public.fiscal_contingencia_documentos set proxima_tentativa_em = now(), ultimo_erro = null where id = v_c.id;
    perform private.fiscal_ctg_log(p_empresa_id, v_c.contingencia_id, v_c.id, 'consulta', 'info', 'dadosjah', null, null, null, null,
      jsonb_build_object('liberada_para_reenvio', true, 'consultas', v_ids), null);
    return jsonb_build_object('status', v_c.status, 'liberada', true);
  end if;
  -- ainda sem evidência: nova consulta só depois do intervalo mínimo entre negativas (não gasta consultas à toa)
  v_seg := greatest(private.fiscal_ctg_backoff(v_c.tentativas_auto), v_par.intervalo_entre_negativas_segundos + 10);
  update public.fiscal_contingencia_documentos set proxima_tentativa_em = now() + make_interval(secs => v_seg) where id = v_c.id;
  return jsonb_build_object('status', v_c.status, 'liberada', false, 'motivos', v_av -> 'motivos', 'aguardar_ate', v_av ->> 'aguardar_ate');
end $function$

-- public.fiscal_documentos_pesquisar(p_numero_nota text, p_numero_venda text, p_valor numeric, p_status text, p_data_ini date, p_data_fim date, p_cliente text, p_cpf text, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.fiscal_documentos_pesquisar(p_numero_nota text DEFAULT NULL::text, p_numero_venda text DEFAULT NULL::text, p_valor numeric DEFAULT NULL::numeric, p_status text DEFAULT NULL::text, p_data_ini date DEFAULT NULL::date, p_data_fim date DEFAULT NULL::date, p_cliente text DEFAULT NULL::text, p_cpf text DEFAULT NULL::text, p_limite integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid;
  v_nota text := nullif(regexp_replace(coalesce(p_numero_nota, ''), '\D', '', 'g'), '');
  v_nvenda text := nullif(regexp_replace(coalesce(p_numero_venda, ''), '\D', '', 'g'), '');
  v_status text := nullif(btrim(coalesce(p_status, '')), '');
  v_cli text := nullif(btrim(coalesce(p_cliente, '')), '');
  v_cpf text := nullif(regexp_replace(coalesce(p_cpf, ''), '\D', '', 'g'), '');
  v_lim integer := least(greatest(coalesce(p_limite, 100), 1), 200);
  v_off integer := greatest(coalesce(p_offset, 0), 0);
  v_ids jsonb; v_total integer; v_sem jsonb := '[]'::jsonb;
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para consultar documentos fiscais.' using errcode = '42501';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  if coalesce(p_numero_nota, '') <> '' and v_nota is null then raise exception 'Número da nota fiscal inválido.'; end if;
  if coalesce(p_numero_venda, '') <> '' and v_nvenda is null then raise exception 'Número da venda inválido.'; end if;
  if coalesce(p_cpf, '') <> '' and v_cpf is null then raise exception 'CPF inválido.'; end if;
  if v_nota is not null and char_length(v_nota) > 12 then raise exception 'Número da nota fiscal inválido.'; end if;
  if v_nvenda is not null and char_length(v_nvenda) > 15 then raise exception 'Número da venda inválido.'; end if;
  if v_status is not null and char_length(v_status) > 30 then raise exception 'Status inválido.'; end if;
  if v_cli is not null and char_length(v_cli) > 120 then raise exception 'Nome do cliente muito longo.'; end if;
  if p_data_ini is not null and p_data_fim is not null and p_data_ini > p_data_fim then
    raise exception 'A data inicial não pode ser maior que a data final.';
  end if;
  if v_nota is null and v_nvenda is null and p_valor is null and v_status is null and p_data_ini is null and p_data_fim is null
     and v_cli is null and v_cpf is null then
    raise exception 'FISCAL_PESQUISA_SEM_FILTRO: informe ao menos um filtro para pesquisar.';
  end if;

  with base as (
    select d.id, d.created_at
      from public.documentos_fiscais d
      left join public.vendas v on v.id = d.venda_id and v.empresa_id = d.empresa_id
      left join public.clientes c on c.id = v.cliente_id and c.empresa_id = v.empresa_id
     where d.empresa_id = v_empresa
       and (v_nota is null or (d.numero is not null and ltrim(d.numero, '0') = ltrim(v_nota, '0')))
       and (v_nvenda is null or v.numero_venda = v_nvenda::bigint)
       and (p_valor is null or abs(coalesce(v.total, d.valor, 0) - p_valor) < 0.005)
       and (v_status is null or d.status = v_status)
       and (p_data_ini is null or (d.created_at at time zone 'America/Sao_Paulo')::date >= p_data_ini)
       and (p_data_fim is null or (d.created_at at time zone 'America/Sao_Paulo')::date <= p_data_fim)
       and (v_cli is null or c.nome ilike '%' || replace(replace(replace(v_cli, '\', '\\'), '%', '\%'), '_', '\_') || '%')
       and (v_cpf is null or regexp_replace(coalesce(v.cpf_nota, ''), '\D', '', 'g') like '%' || v_cpf || '%'))
  select (select count(*) from base),
         coalesce((select jsonb_agg(x.id order by x.created_at desc, x.id) from (select id, created_at from base order by created_at desc, id limit v_lim offset v_off) x), '[]'::jsonb)
    into v_total, v_ids;

  -- Venda pesquisada pelo número que ainda NÃO tem documento fiscal: continua possível abri-la (e emitir a nota).
  if v_nvenda is not null and v_nota is null and v_status is null then
    select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'numero_venda', v.numero_venda, 'total', v.total, 'cliente_nome', c.nome,
                                                 'criado_em', v.criado_em, 'cancelada', v.cancelada_em is not null)), '[]'::jsonb)
      into v_sem
      from public.vendas v
      left join public.clientes c on c.id = v.cliente_id and c.empresa_id = v.empresa_id
     where v.empresa_id = v_empresa and v.numero_venda = v_nvenda::bigint
       and not exists (select 1 from public.documentos_fiscais d where d.empresa_id = v.empresa_id and d.venda_id = v.id)
       and (p_valor is null or abs(coalesce(v.total, 0) - p_valor) < 0.005)
       and (p_data_ini is null or (v.criado_em at time zone 'America/Sao_Paulo')::date >= p_data_ini)
       and (p_data_fim is null or (v.criado_em at time zone 'America/Sao_Paulo')::date <= p_data_fim)
       and (v_cli is null or c.nome ilike '%' || replace(replace(replace(v_cli, '\', '\\'), '%', '\%'), '_', '\_') || '%')
       and (v_cpf is null or regexp_replace(coalesce(v.cpf_nota, ''), '\D', '', 'g') like '%' || v_cpf || '%');
  end if;

  return jsonb_build_object('total', v_total, 'ids', v_ids, 'vendas_sem_documento', v_sem, 'limite', v_lim, 'offset', v_off);
end $function$

-- public.fiscal_emissao_caixa_obter()
CREATE OR REPLACE FUNCTION public.fiscal_emissao_caixa_obter()
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  SELECT private.fiscal_emissao_caixa_ler();
$function$

-- public.fiscal_emitir_nota(p_venda_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_emitir_nota(p_venda_id uuid)
 RETURNS SETOF documentos_fiscais
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal','pdv']) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  return query select * from private.fiscal_emitir_nota(p_venda_id);
end;
$function$

-- public.fiscal_inicializar_contador(p_tipo_documento text, p_serie text, p_ultimo_numero integer)
CREATE OR REPLACE FUNCTION public.fiscal_inicializar_contador(p_tipo_documento text, p_serie text, p_ultimo_numero integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['configuracoes','fiscal']) then
    raise exception 'Você não tem permissão para configurar a numeração fiscal.' using errcode = '42501';
  end if;
  return private.fiscal_inicializar_contador(p_tipo_documento, p_serie, p_ultimo_numero);
end;
$function$

-- public.fiscal_liberacao_elegibilidade(p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_liberacao_elegibilidade(p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para esta consulta.' using errcode = '42501';
  end if;
  return private.fiscal_liberacao_avaliar(private.exigir_empresa_ativa(), p_documento_fiscal_id);
end $function$

-- public.fiscal_liberar_tentativa(p_documento_fiscal_id uuid, p_observacao text)
CREATE OR REPLACE FUNCTION public.fiscal_liberar_tentativa(p_documento_fiscal_id uuid, p_observacao text)
 RETURNS TABLE(o_numero integer, o_serie text, o_c_nf text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal']) then
    raise exception 'Você não tem permissão para liberar a reemissão de documentos fiscais.' using errcode = '42501';
  end if;
  return query select * from private.fiscal_liberar_tentativa(p_documento_fiscal_id, p_observacao);
end $function$

-- public.fiscal_nfe55_clientes_pesquisar(p_busca text)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_clientes_pesquisar(p_busca text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa();b text:=btrim(coalesce(p_busca,''));d text;result jsonb;
begin
 if not private.perm_alguma(array['fiscal']) then raise exception 'Permissão fiscal necessária.' using errcode='42501';end if;
 if char_length(b)<2 or char_length(b)>80 then raise exception 'Informe de 2 a 80 caracteres para pesquisar destinatários.';end if;
 d:=regexp_replace(b,'[^0-9]','','g');
 select coalesce(jsonb_agg(to_jsonb(c)),'[]'::jsonb) into result from (
  select cl.id,cl.empresa_id,cl.nome,cl.cpf,cl.logradouro,cl.numero,cl.bairro,cl.cidade,cl.uf,cl.cep,cl.inscricao_estadual,cl.codigo_ibge
  from public.clientes cl where cl.empresa_id=e and (strpos(lower(cl.nome),lower(b))>0 or (length(d)>=3 and strpos(regexp_replace(coalesce(cl.cpf,''),'[^0-9]','','g'),d)>0))
  order by cl.nome,cl.id limit 20
 ) c;
 return jsonb_build_object('empresa_id',e,'clientes',result,'limite',20);
end;$function$

-- public.fiscal_nfe55_contexto(p_venda_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_contexto(p_venda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa();s jsonb;c jsonb;i jsonb;
begin
 if not private.perm_alguma(array['fiscal']) then raise exception 'Permissão fiscal necessária.' using errcode='42501';end if;
 select jsonb_build_object('id',v.id,'empresa_id',v.empresa_id,'numero_venda',v.numero_venda,'total',v.total,'forma_pagamento',v.forma_pagamento,'cancelada_em',v.cancelada_em,'cliente',jsonb_build_object('nome',cl.nome,'cpf',cl.cpf,'logradouro',cl.logradouro,'numero',cl.numero,'bairro',cl.bairro,'cidade',cl.cidade,'uf',cl.uf,'cep',cl.cep)) into s
 from public.vendas v left join public.clientes cl on cl.id=v.cliente_id and cl.empresa_id=v.empresa_id where v.id=p_venda_id and v.empresa_id=e;
 if s is null then raise exception 'Venda não encontrada.';end if;
 select jsonb_build_object('cnpj',f.cnpj,'razao_social',f.razao_social,'nome_fantasia',f.nome_fantasia,'inscricao_estadual',f.inscricao_estadual,'crt',f.crt,'regime_tributario',f.regime_tributario,'nfe_serie',f.nfe_serie,'nfe_numeracao_confirmada_em',f.nfe_numeracao_confirmada_em,'endereco',f.endereco,'numero',f.numero,'bairro',f.bairro,'municipio',f.municipio,'codigo_ibge',f.codigo_ibge,'uf',f.uf,'cep',f.cep,'telefone',f.telefone,'emitente_registrado',f.emitente_registrado,'certificado_validade',f.certificado_validade) into c from public.configuracoes_fiscais f where f.empresa_id=e;
 select coalesce(jsonb_agg(jsonb_build_object('id',iv.id,'quantidade',iv.quantidade,'preco_unitario',iv.preco_unitario,'subtotal',iv.subtotal,'produto',jsonb_build_object('id',p.id,'codigo',p.codigo,'nome',p.nome,'gtin',p.gtin,'ncm',p.ncm,'cest',p.cest,'cfop',p.cfop,'unidade_comercial',p.unidade_comercial,'tipo_fiscal',p.tipo_fiscal,'origem_mercadoria',p.origem_mercadoria,'cst_csosn',p.cst_csosn,'cst_pis',p.cst_pis,'cst_cofins',p.cst_cofins,'aliquota_icms',p.aliquota_icms)) order by iv.id),'[]'::jsonb) into i from public.itens_venda iv join public.produtos p on p.id=iv.produto_id and p.empresa_id=iv.empresa_id where iv.venda_id=p_venda_id and iv.empresa_id=e;
 return jsonb_build_object('venda',s,'emitente',c,'itens',i);
end;$function$

-- public.fiscal_nfe55_credencial(p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_credencial(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.fiscal_credenciais;s text;
begin
 select * into r from public.fiscal_credenciais where empresa_id=p_empresa_id;
 if not found then raise exception 'Credencial fiscal não cadastrada.';end if;
 if r.dadosjah_token is not null and r.dadosjah_token_expires_at>now()+interval '2 minutes' then
  return jsonb_build_object('token',r.dadosjah_token);
 end if;
 select decrypted_secret into s from vault.decrypted_secrets where id=r.dadosjah_password_secret_id;
 if s is null or r.dadosjah_email is null then raise exception 'Credencial fiscal incompleta.';end if;
 return jsonb_build_object('email',r.dadosjah_email,'password',s);
end;$function$

-- public.fiscal_nfe55_numeracao_obter(p_serie text)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_numeracao_obter(p_serie text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa();c public.configuracoes_fiscais;s text;n bigint;
begin
 if not private.perm_alguma(array['configuracoes','fiscal']) then raise exception 'Permissão fiscal ou configurações necessária.' using errcode='42501';end if;
 select * into c from public.configuracoes_fiscais where empresa_id=e;
 if not found then raise exception 'Salve o cadastro fiscal desta empresa antes de configurar a NF-e.';end if;
 s:=coalesce(p_serie,c.nfe_serie);
 if s is null or s !~ '^[1-9][0-9]{0,2}$' then raise exception 'Série NF-e deve estar entre 1 e 999, sem zeros à esquerda.';end if;
 n:=private.nfe55_maior_numero(e,s);
 return jsonb_build_object('empresa_id',e,'serie',s,'ultimo_numero',n,'proximo_numero',case when n<999999999 then n+1 end,'confirmada',c.nfe_serie=s and c.nfe_numeracao_confirmada_em is not null,'confirmada_em',case when c.nfe_serie=s then c.nfe_numeracao_confirmada_em end,'serie_ativa',c.nfe_serie);
end;$function$

-- public.fiscal_nfe55_numeracao_salvar(p_serie text, p_ultimo_numero bigint, p_confirmado boolean)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_numeracao_salvar(p_serie text, p_ultimo_numero bigint, p_confirmado boolean)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa();c public.configuracoes_fiscais;n bigint;
begin
 if not private.perm_alguma(array['configuracoes']) then raise exception 'Somente responsável com permissão de configurações pode confirmar a numeração.' using errcode='42501';end if;
 if p_confirmado is distinct from true then raise exception 'Confira e confirme a numeração inicial da NF-e.';end if;
 if p_serie is null or p_serie !~ '^[1-9][0-9]{0,2}$' then raise exception 'Série NF-e deve estar entre 1 e 999, sem zeros à esquerda.';end if;
 if p_ultimo_numero is null or p_ultimo_numero<0 or p_ultimo_numero>999999998 then raise exception 'Último número deve estar entre 0 e 999999998.';end if;
 select * into c from public.configuracoes_fiscais where empresa_id=e for update;
 if not found then raise exception 'Salve o cadastro fiscal desta empresa antes de configurar a NF-e.';end if;
 -- Configuração e reserva travam a mesma linha antes de tocar no contador.
 perform 1 from public.contadores_fiscais where empresa_id=e and tipo_documento='nfe' and serie=p_serie for update;
 n:=private.nfe55_maior_numero(e,p_serie);
 if p_ultimo_numero<n then raise exception 'Não é permitido diminuir a sequência NF-e: há número emitido ou reservado maior (%). Recarregue a numeração.',n;end if;
 insert into public.contadores_fiscais(empresa_id,tipo_documento,serie,ultimo_numero)
 values(e,'nfe',p_serie,p_ultimo_numero)
 on conflict(empresa_id,tipo_documento,serie) do update
 set ultimo_numero=greatest(public.contadores_fiscais.ultimo_numero,excluded.ultimo_numero),atualizado_em=now();
 update public.configuracoes_fiscais set nfe_serie=p_serie,nfe_ultimo_numero=p_ultimo_numero,nfe_numeracao_confirmada_em=clock_timestamp(),nfe_numeracao_confirmada_por=auth.uid()
 where empresa_id=e;
 return public.fiscal_nfe55_numeracao_obter(p_serie);
end;$function$

-- public.fiscal_nfe55_reservar(p_venda_id uuid, p_snapshot jsonb, p_revisao jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_nfe55_reservar(p_venda_id uuid, p_snapshot jsonb, p_revisao jsonb)
 RETURNS fiscal_nfe55_emissoes
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa();n bigint;r public.fiscal_nfe55_emissoes;atual jsonb;c public.configuracoes_fiscais;
begin
 if not private.perm_alguma(array['fiscal']) then raise exception 'Permissão fiscal necessária.' using errcode='42501';end if;
 -- Mesmo lock da proteção NFC-e abaixo, em ambos os sentidos.
 perform pg_advisory_xact_lock(hashtextextended(e::text||p_venda_id::text,55));
 perform 1 from public.vendas where empresa_id=e and id=p_venda_id and cancelada_em is null for update;
 if not found then raise exception 'Venda indisponível ou cancelada.';end if;
 if exists(select 1 from public.fiscal_nfe55_emissoes where empresa_id=e and venda_id=p_venda_id) then raise exception 'Esta venda já tem uma tentativa NF-e. Consulte o resultado; não retransmita.';end if;
 if exists(select 1 from public.documentos_fiscais where empresa_id=e and venda_id=p_venda_id and tipo_documento in ('nfce','nfe') and status not in ('cancelada','rejeitada')) then raise exception 'Venda já vinculada a documento fiscal ativo.';end if;
 -- Rejeição não é prova de que outra tentativa remota inexiste: bloquear também identidade anterior.
 if exists(select 1 from public.documentos_fiscais where empresa_id=e and venda_id=p_venda_id and tipo_documento in ('nfce','nfe') and (numero is not null or chave_acesso is not null)) then raise exception 'Documento anterior numerado requer conciliação fiscal antes da NF-e.';end if;
 if octet_length(p_revisao::text)>300000 then raise exception 'Conferência excede o limite permitido.';end if;
 atual:=public.fiscal_nfe55_contexto(p_venda_id);
 if atual is distinct from p_snapshot then raise exception 'Venda ou cadastro mudou. Recarregue a conferência.';end if;
 select * into c from public.configuracoes_fiscais where empresa_id=e for update;
 if not found or c.nfe_numeracao_confirmada_em is null then raise exception 'Responsável deve conferir e salvar a numeração NF-e nas Configurações antes de emitir.';end if;
 -- Configuração pode ter mudado enquanto aguardava o lock.
 atual:=public.fiscal_nfe55_contexto(p_venda_id);
 if atual is distinct from p_snapshot then raise exception 'Venda ou configuração NF-e mudou. Recarregue a conferência.';end if;
 perform 1 from public.contadores_fiscais where empresa_id=e and tipo_documento='nfe' and serie=c.nfe_serie for update;
 if not found then raise exception 'Contador NF-e ausente. Confirme novamente a numeração nas Configurações.';end if;
 n:=private.nfe55_maior_numero(e,c.nfe_serie)+1;
 if n>999999999 then raise exception 'Numeração esgotada.';end if;
 update public.contadores_fiscais set ultimo_numero=n,atualizado_em=now() where empresa_id=e and tipo_documento='nfe' and serie=c.nfe_serie;
 update public.configuracoes_fiscais set nfe_ultimo_numero=n where empresa_id=e;
 insert into public.fiscal_nfe55_emissoes(empresa_id,venda_id,numero,serie,c_nf,usuario_id,snapshot,revisao)
 values(e,p_venda_id,n,c.nfe_serie,lpad(floor(random()*100000000)::bigint::text,8,'0'),auth.uid(),atual,p_revisao) returning * into r;
 return r;
end;$function$

-- public.fiscal_requisicao_original_salvar(p_empresa_id uuid, p_documento_fiscal_id uuid, p_numero integer, p_serie text, p_tp_amb text, p_chave_prevista text, p_requisicao jsonb)
CREATE OR REPLACE FUNCTION public.fiscal_requisicao_original_salvar(p_empresa_id uuid, p_documento_fiscal_id uuid, p_numero integer, p_serie text, p_tp_amb text, p_chave_prevista text, p_requisicao jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_doc public.documentos_fiscais%rowtype; v_id uuid; v_hash text; v_inf jsonb; v_vnf numeric;
begin
  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = p_empresa_id and d.tipo_documento = 'nfce';
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  if jsonb_typeof(p_requisicao) <> 'object' or jsonb_typeof(p_requisicao #> '{NFCe,0,infNF}') <> 'object' then
    raise exception 'FISCAL_REQ_INVALIDA: a requisição deve conter NFCe[0].infNF.';
  end if;
  v_inf := p_requisicao #> '{NFCe,0,infNF}';
  if (p_requisicao #>> '{NFCe,0,idExternal}') is distinct from v_doc.id::text then
    raise exception 'FISCAL_REQ_INVALIDA: idExternal diverge do documento fiscal.';
  end if;
  if (v_inf #>> '{ide,nNF}') is distinct from p_numero::text or (v_inf #>> '{ide,serie}') is distinct from p_serie
     or (v_inf #>> '{ide,tpAmb}') is distinct from p_tp_amb then
    raise exception 'FISCAL_REQ_INVALIDA: número/série/ambiente da requisição divergem dos informados.';
  end if;
  v_vnf := nullif(v_inf #>> '{total,ICMSTot,vNF}', '')::numeric;
  if v_vnf is null or abs(v_vnf - v_doc.valor) > 0.005 then
    raise exception 'FISCAL_REQ_INVALIDA: vNF da requisição (%) diverge do valor do documento (%).', v_vnf, v_doc.valor;
  end if;
  v_hash := encode(sha256(convert_to(p_requisicao::text, 'UTF8')), 'hex');
  insert into public.fiscal_requisicoes_originais (empresa_id, documento_fiscal_id, numero, serie, tp_amb, chave_prevista, requisicao, sha256)
  values (p_empresa_id, v_doc.id, p_numero, p_serie, p_tp_amb, p_chave_prevista, p_requisicao, v_hash)
  on conflict (empresa_id, documento_fiscal_id, sha256) do nothing
  returning id into v_id;
  if v_id is null then
    select r.id into v_id from public.fiscal_requisicoes_originais r
     where r.empresa_id = p_empresa_id and r.documento_fiscal_id = v_doc.id and r.sha256 = v_hash;
  end if;
  return v_id;
end $function$

-- public.fiscal_reservar_numero(p_tipo_documento text, p_serie text)
CREATE OR REPLACE FUNCTION public.fiscal_reservar_numero(p_tipo_documento text, p_serie text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  return private.fiscal_reservar_numero(p_tipo_documento, p_serie);
end;
$function$

-- public.fiscal_reservar_numero_documento(p_documento_fiscal_id uuid, p_serie text, p_c_nf text, p_tp_amb text)
CREATE OR REPLACE FUNCTION public.fiscal_reservar_numero_documento(p_documento_fiscal_id uuid, p_serie text, p_c_nf text, p_tp_amb text)
 RETURNS TABLE(o_numero integer, o_serie text, o_c_nf text, o_reaproveitado boolean, o_retorno jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal', 'pdv']) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  return query select * from private.fiscal_reservar_numero_documento(p_documento_fiscal_id, p_serie, p_c_nf, p_tp_amb);
end;
$function$

-- public.florest_aplicar_assinatura(p_empresa_id uuid, p_assinatura_id uuid, p_revisao bigint, p_status_conta text, p_vencimento date, p_motivo text, p_ator text)
CREATE OR REPLACE FUNCTION public.florest_aplicar_assinatura(p_empresa_id uuid, p_assinatura_id uuid, p_revisao bigint, p_status_conta text, p_vencimento date, p_motivo text DEFAULT NULL::text, p_ator text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp    public.empresas%rowtype;
  v_ator   text := left(nullif(btrim(coalesce(p_ator, '')), ''), 200);
  v_motivo text := left(nullif(btrim(coalesce(p_motivo, '')), ''), 500);
  v_novo   public.empresas%rowtype;
begin
  -- validação de entrada (antes de tocar em qualquer linha)
  if p_empresa_id is null or p_assinatura_id is null or p_revisao is null or p_revisao < 1 then
    raise exception 'FS001: empresa_id, assinatura_id e revisao (>= 1) são obrigatórios.' using errcode = 'FS001';
  end if;
  if p_status_conta is null or p_status_conta not in ('pendente','aprovado','bloqueado') then
    raise exception 'FS002: status_conta inválido (use pendente, aprovado ou bloqueado).' using errcode = 'FS002';
  end if;
  if p_status_conta = 'aprovado' and p_vencimento is null then
    raise exception 'FS003: vencimento é obrigatório para aprovar.' using errcode = 'FS003';
  end if;

  -- trava a empresa: dois comandos simultâneos são serializados
  select * into v_emp from public.empresas where id = p_empresa_id for update;
  if not found then
    raise exception 'FS004: empresa não encontrada.' using errcode = 'FS004';
  end if;

  -- proteção: nunca trocar a assinatura já vinculada (vale mesmo para revisão antiga)
  if v_emp.assinatura_id is not null and v_emp.assinatura_id <> p_assinatura_id then
    raise exception 'FS005: esta empresa já está vinculada a outra assinatura.' using errcode = 'FS005';
  end if;

  -- idempotência por revisão
  if p_revisao <= v_emp.florest_revisao then
    return jsonb_build_object(
      'ok', true, 'aplicado', false,
      'motivo', case when p_revisao = v_emp.florest_revisao then 'revisao_repetida' else 'revisao_antiga' end,
      'revisao_atual', v_emp.florest_revisao,
      'status_conta', v_emp.status_conta,
      'vencimento', v_emp.vencimento);
  end if;

  -- a assinatura não pode estar vinculada a OUTRA empresa
  if exists (select 1 from public.empresas o where o.assinatura_id = p_assinatura_id and o.id <> p_empresa_id) then
    raise exception 'FS006: esta assinatura já está vinculada a outra empresa.' using errcode = 'FS006';
  end if;

  -- aplica. bloqueado NÃO é enviado: o trigger private.empresas_regras o deriva de status_conta
  -- e carimba aprovado_em / bloqueado_em nas transições. Aqui ficam aprovado_por e bloqueado_motivo.
  update public.empresas
     set assinatura_id    = p_assinatura_id,
         status_conta     = p_status_conta,
         vencimento       = p_vencimento,
         florest_revisao  = p_revisao,
         florest_sync_em  = now(),
         aprovado_por     = case when p_status_conta = 'aprovado'  and v_emp.status_conta <> 'aprovado'
                                 then coalesce(v_ator, 'florest-sync') else aprovado_por end,
         bloqueado_motivo = case when p_status_conta = 'bloqueado' and v_emp.status_conta <> 'bloqueado'
                                 then coalesce(v_motivo, 'nao_informado') else bloqueado_motivo end
   where id = p_empresa_id
   returning * into v_novo;

  return jsonb_build_object(
    'ok', true, 'aplicado', true,
    'revisao_anterior', v_emp.florest_revisao,
    'revisao_atual', v_novo.florest_revisao,
    'status_conta', v_novo.status_conta,
    'bloqueado', v_novo.bloqueado,
    'vencimento', v_novo.vencimento);
end;
$function$

-- public.florest_auditar_senha(p_ator uuid, p_alvo uuid, p_resultado text)
CREATE OR REPLACE FUNCTION public.florest_auditar_senha(p_ator uuid, p_alvo uuid, p_resultado text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=public.florest_senha_preparar(p_ator,p_alvo);
begin
 insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,resultado)
 values(e,p_ator,p_ator,'senha_redefinida',p_alvo,left(p_resultado,40));
end $function$

-- public.florest_autorizacao_emitir(p_solicitante uuid, p_autorizador uuid, p_operacao text, p_alvo uuid, p_parametros jsonb)
CREATE OR REPLACE FUNCTION public.florest_autorizacao_emitir(p_solicitante uuid, p_autorizador uuid, p_operacao text, p_alvo uuid, p_parametros jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid; token uuid;
begin
 select p.empresa_id into e from public.perfis p join public.empresas em on em.id=p.empresa_id
 where p.id=p_solicitante and p.ativo and em.status_conta='aprovado' and not em.bloqueado;
 if e is null or not exists(select 1 from public.perfis where id=p_autorizador and empresa_id=e and ativo and papel='proprietario') then raise exception 'Autorização inválida.' using errcode='42501'; end if;
 if p_operacao not in ('bar_item_cancelar','bar_mesa_cancelar','bar_comanda_cancelar','bar_pedido_cancelar','gastronomia_cancelar','gastronomia_estornar') or p_alvo is null then raise exception 'Operação inválida.'; end if;
 if p_operacao like 'bar_%' and not exists(select 1 from public.empresa_modulos where empresa_id=e and modulo='bar' and ativo) then raise exception 'Módulo Bar não contratado.'; end if;
 if p_operacao like 'gastronomia_%' and not exists(select 1 from public.empresa_modulos where empresa_id=e and modulo='gastronomia' and ativo) then raise exception 'Módulo Gastronomia não contratado.'; end if;
 insert into private.florest_autorizacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,parametros)
 values(e,p_solicitante,p_autorizador,p_operacao,p_alvo,coalesce(p_parametros,'{}')) returning florest_autorizacoes.token into token;
 return token;
end $function$

-- public.florest_autorizacao_falha_registrar(p_chave text)
CREATE OR REPLACE FUNCTION public.florest_autorizacao_falha_registrar(p_chave text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 insert into private.florest_tentativas as t(chave) values(p_chave)
 on conflict(chave) do update set quantidade=case when t.inicio<now()-interval '10 minutes' then 1 else t.quantidade+1 end,
 inicio=case when t.inicio<now()-interval '10 minutes' then now() else t.inicio end;
end $function$

-- public.florest_autorizacao_limite(p_chave text)
CREATE OR REPLACE FUNCTION public.florest_autorizacao_limite(p_chave text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n integer;
begin
 select quantidade into n from private.florest_tentativas where chave=p_chave and inicio>=now()-interval '10 minutes';
 return coalesce(n,0)<5;
end $function$

-- public.florest_bar_cancelar(p_token uuid, p_operacao text, p_alvo uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.florest_bar_cancelar(p_token uuid, p_operacao text, p_alvo uuid, p_motivo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare a private.florest_autorizacoes; c public.bar_comandas; item public.bar_pedidos_itens; m uuid; r record; v_resultado jsonb; antes jsonb;
begin
 a:=private.florest_autorizacao_consumir(p_token,auth.uid(),p_operacao,p_alvo,jsonb_build_object('motivo',p_motivo));
 if a.resultado is not null then return a.resultado; end if;
 if a.consumida_em is not null and a.transacao<>txid_current() then raise exception 'Autorização já utilizada.'; end if;
 begin
  if p_operacao='bar_item_cancelar' then
   select * into item from public.bar_pedidos_itens where id=p_alvo and empresa_id=a.empresa_id;
   select * into c from public.bar_comandas where id=item.comanda_id and empresa_id=a.empresa_id;
  elsif p_operacao='bar_pedido_cancelar' then
   select co.* into c from public.bar_pedidos pe join public.bar_comandas co on co.id=pe.comanda_id and co.empresa_id=pe.empresa_id where pe.id=p_alvo and pe.empresa_id=a.empresa_id;
  elsif p_operacao='bar_comanda_cancelar' then select * into c from public.bar_comandas where id=p_alvo and empresa_id=a.empresa_id;
  elsif p_operacao='bar_mesa_cancelar' then select co.* into c from public.bar_mesas me join public.bar_comandas co on co.id=me.comanda_atual_id and co.empresa_id=me.empresa_id where me.id=p_alvo and me.empresa_id=a.empresa_id;
  else raise exception 'Operação inválida.'; end if;
  if c.id is null then raise exception 'Operação não encontrada.'; end if;
  perform 1 from public.bar_mesas where id=c.mesa_id and empresa_id=a.empresa_id for update;
  select * into c from public.bar_comandas where id=c.id and empresa_id=a.empresa_id for update;
  if c.status<>'aberta' then raise exception 'Comanda não está aberta.'; end if;
  if exists(select 1 from public.documentos_fiscais where empresa_id=a.empresa_id and venda_id=c.venda_id and status in ('processando','autorizada')) then raise exception 'Documento fiscal impede cancelamento operacional. Utilize o procedimento fiscal separado.'; end if;
  antes:=jsonb_build_object('mesa_id',c.mesa_id,'comanda_id',c.id,'itens',(select jsonb_agg(to_jsonb(i)) from public.bar_pedidos_itens i where i.comanda_id=c.id and i.empresa_id=a.empresa_id and not i.estornado and (p_operacao not in ('bar_item_cancelar','bar_pedido_cancelar') or i.id=p_alvo or i.pedido_id=p_alvo)));
  if p_operacao='bar_item_cancelar' then perform public.bar_pedido_item_cancelar(p_alvo,p_motivo);
  else
   if p_operacao in ('bar_mesa_cancelar','bar_comanda_cancelar') and exists(select 1 from public.bar_pagamentos where comanda_id=c.id and empresa_id=a.empresa_id) then raise exception 'Há histórico de pagamento; use o fluxo financeiro próprio.'; end if;
   if p_operacao in ('bar_mesa_cancelar','bar_comanda_cancelar') and exists(
    select 1 from public.bar_pedidos_itens i where i.comanda_id=c.id and i.empresa_id=a.empresa_id and not i.estornado
   ) then raise exception 'Cancele os itens da comanda antes de cancelar a mesa ou comanda.'; end if;
   for r in select id from public.bar_pedidos_itens where comanda_id=c.id and empresa_id=a.empresa_id and not estornado and p_operacao='bar_pedido_cancelar' and pedido_id=p_alvo order by id loop
    perform public.bar_pedido_item_cancelar(r.id,p_motivo);
   end loop;
   if p_operacao in ('bar_mesa_cancelar','bar_comanda_cancelar') then perform public.bar_mesa_cancelar(c.mesa_id,p_motivo); end if;
  end if;
  v_resultado:=jsonb_build_object('ok',true,'mesa_id',c.mesa_id,'comanda_id',c.id);
  insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
  values(a.empresa_id,auth.uid(),a.autorizador_id,p_operacao,p_alvo,p_motivo,antes,v_resultado,'sucesso');
 exception when others then
  v_resultado:=jsonb_build_object('ok',false,'mensagem',sqlerrm);
  insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,resultado)
  values(a.empresa_id,auth.uid(),a.autorizador_id,p_operacao,p_alvo,p_motivo,'erro: '||sqlerrm);
 end;
 update private.florest_autorizacoes set resultado=v_resultado where token=p_token;
 return v_resultado;
end $function$

-- public.florest_eh_admin()
CREATE OR REPLACE FUNCTION public.florest_eh_admin()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
    select exists (
        select 1
        from public.admins a
        where a.id = auth.uid()
    );
$function$

-- public.florest_listar_empresas(p_apos_atualizado timestamp with time zone, p_apos_id uuid, p_limite integer)
CREATE OR REPLACE FUNCTION public.florest_listar_empresas(p_apos_atualizado timestamp with time zone DEFAULT NULL::timestamp with time zone, p_apos_id uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 200)
 RETURNS TABLE(empresa_id uuid, nome text, status_conta text, bloqueado boolean, vencimento date, assinatura_id uuid, revisao bigint, criado_em timestamp with time zone, atualizado_em timestamp with time zone)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.id, e.nome, e.status_conta, e.bloqueado, e.vencimento, e.assinatura_id,
         e.florest_revisao, e.criado_em, e.atualizado_em
    from public.empresas e
   where p_apos_atualizado is null
      or (e.atualizado_em, e.id) > (p_apos_atualizado, coalesce(p_apos_id, '00000000-0000-0000-0000-000000000000'::uuid))
   order by e.atualizado_em, e.id
   limit least(greatest(coalesce(p_limite, 200), 1), 500);
$function$

-- public.florest_obter_empresa(p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.florest_obter_empresa(p_empresa_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  declare
    v_res jsonb;
  begin
    select jsonb_build_object(
             'versao', 1,
             'empresa_id', e.id,
             'nome', e.nome,
             'status_conta', e.status_conta,
             'bloqueado', e.bloqueado,
             'vencimento', e.vencimento,
             'assinatura_id', e.assinatura_id,
             'revisao', e.florest_revisao,
             'criado_em', e.criado_em,
             'responsavel', pf.nome,
             'email', u.email::text,
             'email_confirmado', (u.email_confirmed_at is not null),
             -- dados cadastrais (cadastros antigos: null)
             'razao_social', e.razao_social,
             'cnpj', e.cnpj,
             'telefone', e.telefone,
             'cep', e.cep,
             'logradouro', e.logradouro,
             'numero', e.numero,
             'complemento', e.complemento,
             'bairro', e.bairro,
             'cidade', e.cidade,
             'uf', e.uf)
      into v_res
      from public.empresas e
      left join lateral (select p.id, p.nome
                           from public.perfis p
                          where p.empresa_id = e.id
                          order by p.criado_em, p.id
                          limit 1) pf on true
      left join auth.users u on u.id = pf.id
     where e.id = p_empresa_id;
    return v_res;
  end;
  $function$

-- public.florest_outbox_concluir(p_id bigint, p_ok boolean, p_erro text)
CREATE OR REPLACE FUNCTION public.florest_outbox_concluir(p_id bigint, p_ok boolean, p_erro text DEFAULT NULL::text)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_o      public.florest_outbox%rowtype;
  v_espera integer;
begin
  select * into v_o from public.florest_outbox where id = p_id for update;
  if not found then
    raise exception 'FS007: evento do outbox não encontrado.' using errcode = 'FS007';
  end if;
  if v_o.status = 'enviado' then
    return 'enviado';                                  -- idempotente
  end if;

  if coalesce(p_ok, false) then
    update public.florest_outbox
       set status = 'enviado', enviado_em = now(), reservado_ate = null, ultimo_erro = null
     where id = p_id;
    return 'enviado';
  end if;

  if v_o.tentativas >= 20 then
    update public.florest_outbox
       set status = 'falhou', reservado_ate = null, ultimo_erro = left(p_erro, 500)
     where id = p_id;
    return 'falhou';
  end if;

  v_espera := (array[60, 300, 900, 3600, 21600])[least(greatest(v_o.tentativas, 1), 5)];
  update public.florest_outbox
     set status = 'pendente', reservado_ate = null, ultimo_erro = left(p_erro, 500),
         proxima_tentativa_em = now() + make_interval(secs => v_espera)
   where id = p_id;
  return 'pendente';
end;
$function$

-- public.florest_outbox_reenfileirar(p_event_id uuid)
CREATE OR REPLACE FUNCTION public.florest_outbox_reenfileirar(p_event_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.florest_outbox
     set status = 'pendente', tentativas = 0, proxima_tentativa_em = now(), reservado_ate = null
   where event_id = p_event_id and status in ('pendente','falhou');
  return found;
end;
$function$

-- public.florest_outbox_reservar(p_limite integer, p_lease_segundos integer, p_empresa_id uuid)
CREATE OR REPLACE FUNCTION public.florest_outbox_reservar(p_limite integer DEFAULT 10, p_lease_segundos integer DEFAULT 60, p_empresa_id uuid DEFAULT NULL::uuid)
 RETURNS TABLE(id bigint, event_id uuid, tipo text, empresa_id uuid, criado_em timestamp with time zone, tentativas integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
begin
  -- reserva vencida (despachador caiu) que já gastou as 20 tentativas: encerra como falhou
  update public.florest_outbox o
     set status = 'falhou', reservado_ate = null,
         ultimo_erro = coalesce(o.ultimo_erro, 'reserva expirada após 20 tentativas')
   where o.status = 'enviando' and o.reservado_ate <= now() and o.tentativas >= 20;

  return query
  with escolhidos as (
    select o.id
      from public.florest_outbox o
     where ((o.status = 'pendente'  and o.proxima_tentativa_em <= now())
         or (o.status = 'enviando'  and o.reservado_ate        <= now()))
       and (p_empresa_id is null or o.empresa_id = p_empresa_id)
     order by o.id
     limit least(greatest(coalesce(p_limite, 10), 1), 50)
     for update skip locked
  )
  update public.florest_outbox o
     set status        = 'enviando',
         reservado_ate = now() + make_interval(secs => least(greatest(coalesce(p_lease_segundos, 60), 10), 900)),
         tentativas    = o.tentativas + 1
    from escolhidos e
   where o.id = e.id
  returning o.id, o.event_id, o.tipo, o.empresa_id, o.criado_em, o.tentativas;
end;
$function$

-- public.florest_senha_preparar(p_ator uuid, p_alvo uuid)
CREATE OR REPLACE FUNCTION public.florest_senha_preparar(p_ator uuid, p_alvo uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid;
begin
 select p.empresa_id into e from public.perfis p join public.empresas em on em.id=p.empresa_id
 where p.id=p_ator and p.papel='proprietario' and p.ativo and em.status_conta='aprovado' and not em.bloqueado;
 if e is null or not exists(select 1 from public.perfis where id=p_alvo and empresa_id=e) then raise exception 'Operação não autorizada.' using errcode='42501'; end if;
 return e;
end $function$

-- public.florest_usuario_promover_novo(p_ator uuid, p_alvo uuid)
CREATE OR REPLACE FUNCTION public.florest_usuario_promover_novo(p_ator uuid, p_alvo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=public.florest_senha_preparar(p_ator,p_alvo); antes jsonb;
begin
 perform pg_advisory_xact_lock(hashtextextended(e::text,9481));
 select to_jsonb(p) into antes from public.perfis p where id=p_alvo and empresa_id=e for update;
 update public.perfis set papel='proprietario',tipo_acesso='erp' where id=p_alvo and empresa_id=e;
 insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,antes,depois,resultado)
 values(e,p_ator,p_ator,'proprietario_concedido',p_alvo,antes,jsonb_build_object('papel','proprietario'),'sucesso');
end $function$

-- public.florest_usuario_salvar(p_id uuid, p_nome text, p_ativo boolean, p_permissoes text[], p_usuario text, p_papel text)
CREATE OR REPLACE FUNCTION public.florest_usuario_salvar(p_id uuid, p_nome text, p_ativo boolean, p_permissoes text[], p_usuario text, p_papel text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); a public.perfis; t public.perfis; permiss text[]; tipo_original text;
begin
 perform pg_advisory_xact_lock(hashtextextended(e::text,9481));
 select * into a from public.perfis where id=auth.uid() and empresa_id=e;
 select * into t from public.perfis where id=p_id and empresa_id=e for update;
 if not found then raise exception 'Usuário não encontrado.'; end if;
 if a.papel<>'proprietario' then
  if p_papel is distinct from t.papel or t.papel='proprietario' then raise exception 'Somente proprietário pode alterar esse acesso.' using errcode='42501'; end if;
  perform public.usuarios_atualizar(p_id,p_nome,p_ativo,p_permissoes,p_usuario); return;
 end if;
 if p_papel not in ('funcionario','proprietario') or p_papel is null then raise exception 'Perfil inválido.'; end if;
 if length(btrim(p_nome)) not between 2 and 200 or p_nome is null then raise exception 'Nome inválido.'; end if;
 if p_usuario is not null and btrim(p_usuario)<>'' and lower(btrim(p_usuario)) !~ '^\S{2,60}$' then raise exception 'Usuário inválido.'; end if;
 permiss:=case when p_papel='proprietario' then t.permissoes else private.usuarios_normalizar_permissoes(coalesce(p_permissoes,'{}'),a.papel,a.permissoes) end;
 if t.papel='proprietario' and p_papel='funcionario' then
  select au.antes->>'tipo_acesso' into tipo_original from public.florest_auditoria_operacoes au
  where au.empresa_id=e and au.alvo_id=p_id and au.operacao='usuario_atualizado' and au.antes->>'papel'='funcionario' and au.depois->>'papel'='proprietario'
  order by au.criado_em desc,au.id desc limit 1;
  if tipo_original='garcom' then permiss:=t.permissoes; end if;
 end if;
 update public.perfis set nome=btrim(p_nome),ativo=p_ativo,papel=p_papel,permissoes=permiss,
  usuario=coalesce(nullif(lower(btrim(p_usuario)),''),usuario),
  tipo_acesso=case when p_papel='proprietario' then 'erp' when tipo_original='garcom' then 'garcom' else tipo_acesso end where id=p_id and empresa_id=e;
 insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,antes,depois,resultado)
 values(e,auth.uid(),auth.uid(),'usuario_atualizado',p_id,to_jsonb(t),(select to_jsonb(p) from public.perfis p where id=p_id),'sucesso');
end $function$

-- public.florest_usuarios_listar()
CREATE OR REPLACE FUNCTION public.florest_usuarios_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); r jsonb;
begin
 if not private.eh_proprietario() then raise exception 'Somente proprietário pode listar todos os acessos.'; end if;
 select coalesce(jsonb_agg(to_jsonb(x)),'[]') into r from (
 select p.id,p.nome,p.usuario,p.papel,p.ativo,p.permissoes,p.tipo_acesso,u.last_sign_in_at as ultimo_acesso
 from public.perfis p left join auth.users u on u.id=p.id where p.empresa_id=e order by (p.papel='proprietario') desc,p.nome,p.id) x;
 return r;
end $function$

-- public.florest_venda_corrigir(p_venda uuid, p_alteracoes jsonb, p_motivo text, p_idempotencia uuid)
CREATE OR REPLACE FUNCTION public.florest_venda_corrigir(p_venda uuid, p_alteracoes jsonb, p_motivo text, p_idempotencia uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; c public.bar_comandas; r record; x jsonb; f public.bar_pagamentos_formas; b public.bar_pedidos_itens; i public.itens_venda; anterior jsonb; q numeric; preco numeric; delta numeric; saldo record; auditoria public.florest_auditoria_operacoes; novo public.bar_produtos;
begin
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa: finalize esse atendimento antes de outra ação administrativa.'; END IF;
 perform private.bar_historico_exigir('bar_venda_editar');
 perform private.bar_historico_exigir('bar_historico_detalhar');
 if p_idempotencia is null or length(btrim(p_motivo))<3 or p_motivo is null then raise exception 'Informe motivo e chave da operação.'; end if;
 perform pg_advisory_xact_lock(hashtextextended(p_idempotencia::text,182));
 if p_alteracoes is null or jsonb_typeof(p_alteracoes)<>'object' then raise exception 'Alterações inválidas.'; end if;
 select * into auditoria from public.florest_auditoria_operacoes where id=p_idempotencia and empresa_id=e and operacao='venda_corrigida' and alvo_id=p_venda;
 if found then
  if auditoria.solicitante_id IS DISTINCT FROM auth.uid() THEN RAISE EXCEPTION 'Operação pertence a outro usuário.'; END IF;
  if auditoria.depois->'_alteracoes' is distinct from p_alteracoes or auditoria.motivo is distinct from p_motivo then raise exception 'Chave de idempotência reutilizada com conteúdo diferente.'; end if;
  return jsonb_build_object('ok',true,'repetida',true);
 end if;
 select * into c from public.bar_comandas where venda_id=p_venda and empresa_id=e;
 if c.id is null then raise exception 'Esta ferramenta corrige vendas do Bar.'; end if;
 perform 1 from public.bar_mesas where id=c.mesa_id for update;
 select * into c from public.bar_comandas where id=c.id and empresa_id=e for update;
 select * into v from public.vendas where id=p_venda and empresa_id=e for update;
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=e AND venda_id=p_venda AND ativa) THEN RAISE EXCEPTION 'Venda em reedição na mesa.'; END IF;
 if v.cancelada_em is not null then raise exception 'Venda cancelada é imutável.'; end if;
 if private.bar_historico_fiscal_bloqueado(p_venda,e) then raise exception 'Documento fiscal impede correção operacional. Utilize o procedimento fiscal separado.'; end if;
 if exists(select 1 from jsonb_object_keys(p_alteracoes) k where k not in ('pagamentos','itens','desconto','cliente_id')) then raise exception 'Campo de alteração não permitido.'; end if;
 perform private.bar_historico_financeiro_travar(p_venda,e);
 anterior:=public.florest_venda_detalhar(p_venda);
 for x in select * from jsonb_array_elements(coalesce(p_alteracoes->'pagamentos','[]')) loop
  select fo.* into f from public.bar_pagamentos_formas fo join public.bar_pagamentos pa on pa.id=fo.pagamento_id and pa.empresa_id=fo.empresa_id where fo.id=(x->>'id')::uuid and pa.venda_id=p_venda and fo.empresa_id=e and not pa.estornado for update of fo;
  if not found then raise exception 'Pagamento não encontrado.'; end if;
  if exists(select 1 from public.bar_pagamentos pa join public.caixas cx on cx.id=pa.caixa_id and cx.empresa_id=pa.empresa_id where pa.id=f.pagamento_id and cx.status<>'aberto') then raise exception 'Caixa encerrado: pagamento não pode ser reclassificado.'; end if;
  if x ? 'valor' and (x->>'valor')::numeric<>f.valor then raise exception 'Valor recebido não pode ser alterado por reclassificação.'; end if;
  if x ? 'forma_pagamento' and x->>'forma_pagamento' is distinct from f.forma_pagamento and x->>'forma_pagamento' not in ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito') then raise exception 'Forma inválida.'; end if;
  update public.bar_pagamentos_formas set forma_pagamento=coalesce(x->>'forma_pagamento',forma_pagamento),comprovante_referencia=case when x ? 'comprovante_referencia' then left(x->>'comprovante_referencia',200) else comprovante_referencia end where id=f.id;
 end loop;
 if p_alteracoes ? 'itens' or p_alteracoes ? 'desconto' then
  if c.status NOT IN ('aberta','fechada') or exists(select 1 from public.bar_pagamentos where comanda_id=c.id and empresa_id=e and not estornado) then raise exception 'Itens e valores só podem mudar sem pagamentos liquidados. Estorne primeiro os recebimentos pelo fluxo próprio.'; end if;
  if exists(select 1 from public.bar_pagamentos pa join public.caixas cx on cx.id=pa.caixa_id and cx.empresa_id=pa.empresa_id where pa.comanda_id=c.id and pa.empresa_id=e and cx.status<>'aberto') then raise exception 'Há vínculo com caixa encerrado; a correção financeira exige tratamento próprio.'; end if;
  for x in select * from jsonb_array_elements(coalesce(p_alteracoes->'itens','[]')) loop
   select * into i from public.itens_venda where id=(x->>'id')::bigint and venda_id=p_venda and empresa_id=e for update;
   if not found then raise exception 'Item não encontrado.'; end if;
   select * into b from public.bar_pedidos_itens where item_venda_id=i.id and empresa_id=e and not estornado for update;
   if not found then raise exception 'Item sem vínculo operacional seguro.'; end if;
   q:=coalesce((x->>'quantidade')::numeric,i.quantidade); preco:=coalesce((x->>'preco_unitario')::numeric,i.preco_unitario);
   if q<=0 or preco<0 or q::text in ('NaN','Infinity','-Infinity') or preco::text in ('NaN','Infinity','-Infinity') then raise exception 'Quantidade/preço inválidos. Para excluir, use cancelamento autorizado do item.'; end if;
   IF x ? 'bar_produto_id' AND (x->>'bar_produto_id')::uuid IS DISTINCT FROM b.bar_produto_id THEN
    SELECT * INTO novo FROM public.bar_produtos bp WHERE bp.id=(x->>'bar_produto_id')::uuid AND bp.empresa_id=e AND bp.tipo='simples' AND bp.ativo_cardapio;
    IF NOT FOUND OR EXISTS(SELECT 1 FROM public.bar_produto_grupos WHERE bar_produto_id=novo.id AND empresa_id=e)
     OR EXISTS(SELECT 1 FROM public.bar_produtos_componentes WHERE bar_produto_id=novo.id AND empresa_id=e)
    THEN RAISE EXCEPTION 'Substituição exige produto simples ativo; compostos mantêm sua receita original.'; END IF;
    PERFORM 1 FROM public.produtos WHERE empresa_id=e AND id IN
     (SELECT produto_id FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=b.id AND empresa_id=e AND NOT estornada UNION SELECT novo.produto_id) ORDER BY id FOR UPDATE;
    FOR r IN SELECT * FROM public.bar_pedidos_itens_baixas WHERE pedido_item_id=b.id AND empresa_id=e AND NOT estornada ORDER BY produto_id FOR UPDATE LOOP
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE id=r.produto_id AND empresa_id=e;
    END LOOP;
    UPDATE public.bar_pedidos_itens_baixas SET estornada=true WHERE pedido_item_id=b.id AND empresa_id=e AND NOT estornada;
    IF (SELECT quantidade_estoque FROM public.produtos WHERE id=novo.produto_id AND empresa_id=e)<q
     AND NOT coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false)
    THEN RAISE EXCEPTION 'Estoque insuficiente para a substituição.'; END IF;
    PERFORM private.produto_exigir_ativo(e,novo.produto_id);
    UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-q WHERE id=novo.produto_id AND empresa_id=e;
    INSERT INTO public.bar_pedidos_itens_baixas(empresa_id,pedido_item_id,produto_id,quantidade) VALUES(e,b.id,novo.produto_id,q);
    -- A substituição de um composto é bloqueada para não apagar suas escolhas históricas.
    IF EXISTS(SELECT 1 FROM public.bar_produtos WHERE id=b.bar_produto_id AND empresa_id=e AND tipo='composto')
     OR EXISTS(SELECT 1 FROM public.bar_pedidos_itens_escolhas WHERE pedido_item_id=b.id AND empresa_id=e) THEN RAISE EXCEPTION 'Composto: só quantidade e preço podem ser corrigidos; use Refazer para outra composição.'; END IF;
    UPDATE public.bar_pedidos_itens SET bar_produto_id=novo.id,produto_id=novo.produto_id,destino_operacional=novo.destino_operacional WHERE id=b.id AND empresa_id=e;
    UPDATE public.itens_venda SET produto_id=novo.produto_id WHERE id=i.id AND empresa_id=e;
   ELSE
   for r in select * from public.bar_pedidos_itens_baixas where pedido_item_id=b.id and empresa_id=e and not estornada order by produto_id for update loop
    delta:=round(r.quantidade*(q/b.quantidade-1),4);
    perform 1 from public.produtos where id=r.produto_id and empresa_id=e for update;
    if delta>0 and (select quantidade_estoque from public.produtos where id=r.produto_id)<delta and not coalesce((select permitir_venda_sem_estoque from public.configuracoes_empresa where empresa_id=e),false) then raise exception 'Estoque insuficiente.'; end if;
    IF delta>0 THEN PERFORM private.produto_exigir_ativo(e,r.produto_id); END IF;
    update public.produtos set quantidade_estoque=quantidade_estoque-delta where id=r.produto_id and empresa_id=e;
    update public.bar_pedidos_itens_baixas set quantidade=quantidade+delta where id=r.id;
   end loop;
   update public.bar_pedidos_itens_escolhas set quantidade=round(quantidade*q/b.quantidade,4) where pedido_item_id=b.id and empresa_id=e;
   END IF;
   update public.bar_pedidos_itens set quantidade=q,preco_unitario=preco where id=b.id;
   update public.itens_venda set quantidade=q,preco_unitario=preco where id=i.id;
  end loop;
  if p_alteracoes ? 'desconto' then
   if p_alteracoes->>'desconto' is null or (p_alteracoes->>'desconto')::numeric<0 or (p_alteracoes->>'desconto')::numeric::text in ('NaN','Infinity','-Infinity') then raise exception 'Desconto inválido.'; end if;
   update public.bar_comandas set desconto=(p_alteracoes->>'desconto')::numeric where id=c.id;
  end if;
  select * into saldo from private.bar_comanda_saldo_calcular(c.id,e);
  if saldo.total_final<0 then raise exception 'Total inválido.'; end if;
  update public.vendas set total=saldo.total_final where id=p_venda;
 end if;
 IF p_alteracoes ? 'cliente_id' THEN
  IF p_alteracoes->>'cliente_id' IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.clientes WHERE id=(p_alteracoes->>'cliente_id')::uuid AND empresa_id=e) THEN RAISE EXCEPTION 'Cliente inválido para esta empresa.'; END IF;
  IF p_alteracoes->>'cliente_id' IS NULL AND EXISTS(SELECT 1 FROM public.contas_receber WHERE venda_id=p_venda AND empresa_id=e AND status<>'cancelado') THEN RAISE EXCEPTION 'Nota a Prazo exige cliente.'; END IF;
  UPDATE public.vendas SET cliente_id=(p_alteracoes->>'cliente_id')::uuid WHERE id=p_venda AND empresa_id=e;
  UPDATE public.contas_receber SET cliente_id=(p_alteracoes->>'cliente_id')::uuid WHERE venda_id=p_venda AND empresa_id=e AND status='aberto';
 END IF;
 SELECT * INTO saldo FROM private.bar_comanda_saldo_calcular(c.id,e);
 IF EXISTS(SELECT 1 FROM public.contas_receber WHERE venda_id=p_venda AND empresa_id=e AND status='aberto') AND saldo.saldo<=0 THEN RAISE EXCEPTION 'Nota a Prazo deve manter saldo positivo.'; END IF;
 UPDATE public.contas_receber SET valor_original=saldo.saldo,saldo_aberto=saldo.saldo WHERE venda_id=p_venda AND empresa_id=e AND status='aberto';
 perform private.bar_venda_recalcular_forma_pagamento(p_venda,e);
 IF EXISTS(SELECT 1 FROM public.contas_receber WHERE venda_id=p_venda AND empresa_id=e AND status<>'cancelado') THEN
  UPDATE public.vendas SET forma_pagamento=CASE WHEN saldo.total_pago>0 THEN 'dividido' ELSE 'Nota a Prazo' END WHERE id=p_venda AND empresa_id=e;
 END IF;
 insert into public.florest_auditoria_operacoes(id,empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
 values(p_idempotencia,e,auth.uid(),auth.uid(),'venda_corrigida',p_venda,p_motivo,anterior,public.florest_venda_detalhar(p_venda)||jsonb_build_object('_alteracoes',p_alteracoes),'sucesso');
 return jsonb_build_object('ok',true);
end $function$

-- public.florest_venda_detalhar(p_venda uuid)
CREATE OR REPLACE FUNCTION public.florest_venda_detalhar(p_venda uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas;
begin
 perform private.bar_historico_exigir('bar_historico_detalhar');
 select * into v from public.vendas where id=p_venda and empresa_id=e and tipo='bar';
 if not found then raise exception 'Venda não encontrada.'; end if;
 return jsonb_build_object('venda',to_jsonb(v),
 'responsavel_nome',(select nome from public.perfis where id=v.criado_por and empresa_id=e),
 'comanda',(select to_jsonb(c)||jsonb_build_object('mesa_numero',m.numero) from public.bar_comandas c join public.bar_mesas m on m.id=c.mesa_id and m.empresa_id=c.empresa_id where c.venda_id=p_venda and c.empresa_id=e),
 'itens',(select jsonb_agg(to_jsonb(i)||jsonb_build_object('nome',p.nome)) from public.itens_venda i join public.produtos p on p.id=i.produto_id and p.empresa_id=i.empresa_id where i.venda_id=p_venda and i.empresa_id=e),
 'pagamentos',(select jsonb_agg(to_jsonb(f)||jsonb_build_object('pagamento_id',pa.id,'caixa_id',pa.caixa_id,'estornado',pa.estornado)) from public.bar_pagamentos pa join public.bar_pagamentos_formas f on f.pagamento_id=pa.id and f.empresa_id=pa.empresa_id where pa.venda_id=p_venda and pa.empresa_id=e),
 'cliente_nome',(select nome from public.clientes where id=v.cliente_id and empresa_id=e),
 'titulos',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from public.contas_receber t where t.venda_id=p_venda and t.empresa_id=e),
 'fiscal_bloqueado',private.bar_historico_fiscal_bloqueado(p_venda,e),
 'documentos',(select coalesce(jsonb_agg(jsonb_build_object('id',d.id,'tipo_documento',d.tipo_documento,'numero',d.numero,'serie',d.serie,'status',d.status,'chave_acesso',d.chave_acesso,'protocolo',d.protocolo)),'[]') from public.documentos_fiscais d where d.venda_id=p_venda and d.empresa_id=e),
 'recebimentos',(select jsonb_agg(to_jsonb(pa)) from public.bar_pagamentos pa where pa.venda_id=p_venda and pa.empresa_id=e));
end $function$

-- public.florest_vendas_pesquisar(p_numero bigint, p_limite integer)
CREATE OR REPLACE FUNCTION public.florest_vendas_pesquisar(p_numero bigint DEFAULT NULL::bigint, p_limite integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); r jsonb;
begin
 perform private.bar_historico_exigir('bar_historico_consultar');
 select coalesce(jsonb_agg(to_jsonb(x)),'[]') into r from (
 select v.id,v.numero_venda,v.tipo,v.total,v.criado_em,v.cancelada_em,m.numero as mesa_numero,c.id as comanda_id
 from public.vendas v left join public.bar_comandas c on c.venda_id=v.id and c.empresa_id=e left join public.bar_mesas m on m.id=c.mesa_id and m.empresa_id=e
 where v.empresa_id=e and v.tipo='bar' and (p_numero is null or v.numero_venda=p_numero) order by v.numero_venda desc limit least(greatest(p_limite,1),100)) x;
 return r;
end $function$

-- public.gastronomia_99food_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT private.gastronomia_99food_admin(p_acao,p_dados);
$function$

-- public.gastronomia_99food_operacao_admin(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_operacao_admin(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$SELECT private.gastronomia_99food_operacao_admin(p_empresa,p_acao,p_dados)$function$

-- public.gastronomia_99food_operacao_worker(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_operacao_worker(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$SELECT private.gastronomia_99food_operacao_worker(p_empresa,p_acao,p_dados)$function$

-- public.gastronomia_99food_sandbox_admin(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_sandbox_admin(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$SELECT private.gastronomia_99food_sandbox_admin(p_empresa,p_acao,p_dados)$function$

-- public.gastronomia_99food_sandbox_imprimir(p_empresa uuid, p_pedido text, p_normalizado jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_sandbox_imprimir(p_empresa uuid, p_pedido text, p_normalizado jsonb, p_chave uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$BEGIN PERFORM private.gastronomia_99food_sandbox_imprimir(p_empresa,p_pedido,p_normalizado,p_chave);RETURN true;END$function$

-- public.gastronomia_99food_sandbox_pedidos(p_empresa uuid, p_order_id text)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_sandbox_pedidos(p_empresa uuid, p_order_id text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
  SELECT private.gastronomia_99food_sandbox_pedidos(p_empresa,p_order_id);
$function$

-- public.gastronomia_99food_sandbox_worker(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_99food_sandbox_worker(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$SELECT private.gastronomia_99food_sandbox_worker(p_acao,p_dados)$function$

-- public.gastronomia_atualizacao(p_revisao text, p_catalogo_revisao text)
CREATE OR REPLACE FUNCTION public.gastronomia_atualizacao(p_revisao text DEFAULT NULL::text, p_catalogo_revisao text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_visualizar'); rev text; cat text; ctx jsonb;
BEGIN
 SELECT md5(coalesce(max(atualizado_em)::text,'')||':'||count(*)::text) INTO cat FROM public.produtos WHERE empresa_id=e;
 cat:=md5(cat||coalesce((SELECT to_jsonb(c)::text FROM public.gastronomia_configuracoes c WHERE empresa_id=e),'')
 ||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id)::text FROM private.gastronomia_produtos_operacionais x WHERE empresa_id=e),'')
 ||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id)::text FROM private.gastronomia_componentes_operacionais x WHERE empresa_id=e),'')
 ||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id)::text FROM private.gastronomia_grupos_operacionais x WHERE empresa_id=e),'')
 ||coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x.id)::text FROM private.gastronomia_opcoes_operacionais x WHERE empresa_id=e),''));
 rev:=md5(cat||coalesce((SELECT revisao::text FROM public.gastronomia_sinais WHERE empresa_id=e),'0')
 ||coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p.id)::text FROM public.perfis p WHERE empresa_id=e),'')
 ||auth.uid()::text||floor(extract(epoch FROM statement_timestamp())/30)::text);
 IF p_revisao=rev THEN RETURN jsonb_build_object('empresa_id',e,'revisao',rev,'catalogo_revisao',cat,'inalterado',true); END IF;
 ctx:=public.gastronomia_rpc('contexto',jsonb_build_object('sem_catalogo',p_catalogo_revisao=cat));
 RETURN ctx||jsonb_build_object('revisao',rev,'catalogo_revisao',cat,'catalogo_inalterado',coalesce(p_catalogo_revisao=cat,false));
END $function$

-- public.gastronomia_caixa_fechar(p_caixa_id uuid, p_valor_contado numeric)
CREATE OR REPLACE FUNCTION public.gastronomia_caixa_fechar(p_caixa_id uuid, p_valor_contado numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
 e uuid:=private.exigir_empresa_ativa();
 c public.caixas%rowtype;
 result jsonb;
 resumo jsonb;
 contado numeric;
 esperado numeric;
BEGIN
 IF NOT private.caixa_pode_operar('GASTRONOMIA') THEN
  RAISE EXCEPTION 'Sem permissão para fechar o caixa da Gastronomia.' USING ERRCODE='42501';
 END IF;
 IF p_valor_contado IS NULL OR p_valor_contado::text IN ('NaN','Infinity','-Infinity') OR p_valor_contado<0 OR p_valor_contado>99999999999.99 THEN
  RAISE EXCEPTION 'Informe um valor contado válido, zero ou maior.' USING ERRCODE='22023';
 END IF;
 SELECT * INTO c FROM public.caixas WHERE id=p_caixa_id AND empresa_id=e AND tipo_caixa='GASTRONOMIA' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Caixa da Gastronomia não encontrado.'; END IF;
 -- O fechamento original revalida permissões/status e calcula os valores sob o mesmo bloqueio.
 result:=public.caixa_fechar(c.id);
 resumo:=result->'resumo';
 contado:=round(p_valor_contado,2);
 esperado:=(resumo->>'saldo_dinheiro_esperado')::numeric;
 resumo:=resumo||jsonb_build_object('conferencia_dinheiro',jsonb_build_object('valor_contado',contado,'valor_esperado',esperado,'diferenca',contado-esperado));
 UPDATE public.caixas SET fechamento_resumo=resumo WHERE id=c.id AND empresa_id=e;
 RETURN result||jsonb_build_object('resumo',resumo);
END $function$

-- public.gastronomia_cardapio_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_cardapio_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar'); c jsonb; d jsonb:=coalesce(p_dados,'{}'); r record; b uuid; g jsonb; regras jsonb:='{}'; impressora uuid;
BEGIN
 INSERT INTO public.gastronomia_configuracoes(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
 PERFORM 1 FROM public.gastronomia_configuracoes WHERE empresa_id=e FOR UPDATE;
 SELECT coalesce(opcoes->'cardapio','{}') INTO c FROM public.gastronomia_configuracoes WHERE empresa_id=e;
 IF p_acao='obter' THEN
  RETURN jsonb_build_object('config',c,'links',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',l.id,'mesa_id',l.mesa_id,'mesa_numero',m.numero,'token',l.token,'ativo',l.ativo)),'[]') FROM private.gastronomia_links l LEFT JOIN public.gastronomia_mesas m ON m.id=l.mesa_id AND m.empresa_id=e WHERE l.empresa_id=e),'impressoras',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'nome',i.nome)),'[]') FROM public.impressoras i WHERE i.empresa_id=e AND i.ativa));
 ELSIF p_acao='salvar' THEN
  IF jsonb_typeof(d->'categorias')<>'array' OR jsonb_array_length(d->'categorias')>100 OR jsonb_typeof(d->'produtos')<>'array' OR jsonb_array_length(d->'produtos')>1500 OR octet_length(d::text)>180000 THEN RAISE EXCEPTION 'Cardápio excede os limites ou tem formato inválido.'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'categorias') x(id text,nome text,pai text) WHERE x.id IS NULL OR length(x.nome) NOT BETWEEN 1 AND 80 OR x.pai=x.id OR (x.pai IS NOT NULL AND NOT EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'categorias') p(id text,pai text) WHERE p.id=x.pai AND p.pai IS NULL))) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'categorias') x(id text) GROUP BY id HAVING count(*)>1) THEN RAISE EXCEPTION 'Categorias inválidas: use apenas categoria e subcategoria, sem duplicação.'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'produtos') x(id uuid,categoria text,foto text) WHERE NOT EXISTS(SELECT 1 FROM public.produtos p WHERE p.id=x.id AND p.empresa_id=e AND p.ativo) OR (x.categoria IS NOT NULL AND NOT EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'categorias') c(id text) WHERE c.id=x.categoria)) OR length(coalesce(x.foto,''))>2000 OR (coalesce(x.foto,'')<>'' AND x.foto !~ '^https://[^[:space:]]+$')) OR EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'produtos') x(id uuid) GROUP BY id HAVING count(*)>1) THEN RAISE EXCEPTION 'Produto, categoria ou foto inválidos para esta empresa.'; END IF;
  impressora:=(d->>'impressora_id')::uuid;
  IF impressora IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.impressoras WHERE empresa_id=e AND id=impressora AND ativa) THEN RAISE EXCEPTION 'Impressora de outra empresa ou inativa.'; END IF;
  c:=jsonb_build_object('ativo',coalesce((d->>'ativo')::boolean,false),'categorias',d->'categorias','produtos',d->'produtos','impressora_id',impressora,'regras_grupos',coalesce(c->'regras_grupos','{}'));
  UPDATE public.gastronomia_configuracoes SET opcoes=jsonb_set(opcoes,'{cardapio}',c) WHERE empresa_id=e;
 ELSIF p_acao='links' THEN
  INSERT INTO private.gastronomia_links(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
  INSERT INTO private.gastronomia_links(empresa_id,mesa_id) SELECT e,id FROM public.gastronomia_mesas WHERE empresa_id=e AND ativa ON CONFLICT DO NOTHING;
 ELSIF p_acao='composicao' THEN
  -- Reutiliza o cadastro existente. Destino operacional preservado, sem seletor por produto.
  SELECT * INTO r FROM private.gastronomia_produtos_operacionais WHERE produto_id=(d->>'produto_id')::uuid AND empresa_id=e;
  b:=public.gastronomia_produto_salvar(r.id,(d->>'produto_id')::uuid,d->>'tipo',coalesce(r.destino_operacional,'cozinha'),coalesce(r.ativo_cardapio,true),nullif(d->'componentes','null'::jsonb),nullif(d->'grupos','null'::jsonb));
  FOR g IN SELECT value FROM jsonb_array_elements(coalesce(nullif(d->'grupos','null'::jsonb),'[]')) LOOP
   IF coalesce((g->>'minimo')::int,(g->>'quantidade_escolhas')::int,1)<0 OR coalesce((g->>'minimo')::int,(g->>'quantidade_escolhas')::int,1)>coalesce((g->>'maximo')::int,(g->>'quantidade_escolhas')::int,1) OR coalesce((g->>'maximo')::int,(g->>'quantidade_escolhas')::int,1)>20 THEN RAISE EXCEPTION 'Limites de escolha inválidos.'; END IF;
   SELECT id INTO impressora FROM private.gastronomia_grupos_operacionais WHERE empresa_id=e AND bar_produto_id=b AND nome=btrim(g->>'nome');
   regras:=regras||jsonb_build_object(impressora::text,jsonb_build_object('minimo',coalesce((g->>'minimo')::int,(g->>'quantidade_escolhas')::int,1),'maximo',coalesce((g->>'maximo')::int,(g->>'quantidade_escolhas')::int,1)));
  END LOOP;
  UPDATE public.gastronomia_configuracoes SET opcoes=jsonb_set(opcoes,'{cardapio}',c||jsonb_build_object('regras_grupos',coalesce(c->'regras_grupos','{}')||regras)) WHERE empresa_id=e;
 ELSE RAISE EXCEPTION 'Ação de configuração inválida.'; END IF;
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN public.gastronomia_cardapio_admin('obter');
END $function$

-- public.gastronomia_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_cardapio_publico(p_acao text, p_token text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE l private.gastronomia_links; cfg public.gastronomia_configuracoes; c jsonb; d jsonb:=coalesce(p_dados,'{}'); pedido private.gastronomia_pedidos_publicos; a public.gastronomia_atendimentos; r jsonb; x jsonb; iid uuid; mid uuid; n int; segredo text; setores text[]; setor text; emp text; esperado numeric;
BEGIN
 IF length(coalesce(p_token,''))<>64 OR octet_length(d::text)>50000 THEN RAISE EXCEPTION 'Link ou solicitação inválida.' USING ERRCODE='42501'; END IF;
 SELECT * INTO l FROM private.gastronomia_links WHERE token=p_token AND ativo;
 IF l.id IS NULL OR NOT EXISTS(SELECT 1 FROM public.empresas e JOIN public.empresa_modulos m ON m.empresa_id=e.id WHERE e.id=l.empresa_id AND e.status_conta='aprovado' AND NOT e.bloqueado AND m.modulo='gastronomia' AND m.ativo) THEN RAISE EXCEPTION 'Cardápio indisponível.' USING ERRCODE='42501'; END IF;
 SELECT * INTO cfg FROM public.gastronomia_configuracoes WHERE empresa_id=l.empresa_id; c:=cfg.opcoes->'cardapio';
 IF NOT coalesce((c->>'ativo')::boolean,false) THEN RAISE EXCEPTION 'Cardápio indisponível.'; END IF;
 IF l.mesa_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.gastronomia_mesas WHERE id=l.mesa_id AND empresa_id=l.empresa_id AND ativa) THEN RAISE EXCEPTION 'Mesa indisponível.'; END IF;
 SELECT nome INTO emp FROM public.empresas WHERE id=l.empresa_id;
 IF p_acao='catalogo' THEN
  RETURN jsonb_build_object('nome',emp,'mesa',CASE WHEN l.mesa_id IS NOT NULL THEN (SELECT numero FROM public.gastronomia_mesas WHERE id=l.mesa_id AND empresa_id=l.empresa_id) END,'categorias',coalesce(c->'categorias','[]'),'taxa_entrega',cfg.taxa_entrega,'servico_percentual',coalesce((SELECT CASE WHEN g.servico_regra='percentual_v1' THEN g.servico_percentual ELSE 0 END FROM public.gastronomia_atendimentos g WHERE g.empresa_id=l.empresa_id AND g.mesa_id=l.mesa_id AND g.estado='aberto'),(cfg.opcoes->>'servico_percentual')::numeric,0),'entrega',coalesce((cfg.opcoes->>'entrega')::boolean,true),'retirada',coalesce((cfg.opcoes->>'retirada')::boolean,true),'produtos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',bp.id,'produto_id',p.id,'nome',p.nome,'preco',p.preco_venda,'categoria',m->>'categoria','foto',m->>'foto','ordem',m->'ordem','grupos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',g.id,'nome',g.nome,'minimo',coalesce((c#>>ARRAY['regras_grupos',g.id::text,'minimo'])::int,g.quantidade_escolhas),'maximo',coalesce((c#>>ARRAY['regras_grupos',g.id::text,'maximo'])::int,g.quantidade_escolhas),'opcoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('produto_id',p2.id,'nome',p2.nome) ORDER BY o.ordem),'[]') FROM private.gastronomia_opcoes_operacionais o JOIN public.produtos p2 ON p2.id=o.produto_id AND p2.empresa_id=l.empresa_id WHERE o.grupo_id=g.id AND o.empresa_id=l.empresa_id AND p2.ativo AND (p2.quantidade_estoque>0 OR coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=l.empresa_id),false)))) ORDER BY g.ordem),'[]') FROM private.gastronomia_grupos_operacionais g WHERE g.bar_produto_id=bp.id AND g.empresa_id=l.empresa_id)) ORDER BY coalesce((m->>'ordem')::int,0),p.nome),'[]') FROM jsonb_array_elements(coalesce(c->'produtos','[]')) m JOIN public.produtos p ON p.id=(m->>'id')::uuid AND p.empresa_id=l.empresa_id JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=p.id AND bp.empresa_id=l.empresa_id WHERE coalesce((m->>'ativo')::boolean,true) AND p.ativo AND bp.ativo_cardapio));
 ELSIF p_acao='acompanhar' THEN
  SELECT * INTO pedido FROM private.gastronomia_pedidos_publicos pp WHERE pp.empresa_id=l.empresa_id AND pp.link_id=l.id AND pp.chave=p_chave AND pp.segredo=d->>'segredo';
  IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não encontrado.' USING ERRCODE='42501'; END IF;
  SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=pedido.atendimento_id AND empresa_id=l.empresa_id;
  RETURN pedido.resultado||jsonb_build_object('estado',a.estado,'andamento',a.expedicao,'total_pedido',pedido.resultado->'total','pagamento_confirmado',CASE WHEN a.tipo='mesa' THEN NULL ELSE private.gastronomia_pago(a.id,l.empresa_id)>=private.gastronomia_total(a.id,l.empresa_id) END);
 ELSIF p_acao<>'confirmar' THEN RAISE EXCEPTION 'Ação pública inválida.'; END IF;
 IF p_chave IS NULL THEN RAISE EXCEPTION 'Identificador obrigatório.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(l.empresa_id::text||':cardapio:'||p_chave,0));
 SELECT * INTO pedido FROM private.gastronomia_pedidos_publicos WHERE empresa_id=l.empresa_id AND chave=p_chave;
 IF FOUND THEN IF pedido.link_id<>l.id OR pedido.dados<>d THEN RAISE EXCEPTION 'Identificador já utilizado com outro pedido.'; END IF; RETURN pedido.resultado; END IF;
 IF (SELECT count(*) FROM private.gastronomia_pedidos_publicos WHERE link_id=l.id AND criado_em>now()-interval '1 minute')>=30 THEN RAISE EXCEPTION 'Muitos pedidos. Aguarde um minuto.'; END IF;
 IF jsonb_typeof(d->'itens')<>'array' OR jsonb_array_length(d->'itens') NOT BETWEEN 1 AND 50 OR EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'itens') z(bar_produto_id uuid,quantidade numeric) WHERE z.quantidade IS NULL OR z.quantidade<=0 OR z.quantidade>100 OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements(c->'produtos') m JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=(m->>'id')::uuid AND bp.empresa_id=l.empresa_id WHERE bp.id=z.bar_produto_id AND coalesce((m->>'ativo')::boolean,true))) THEN RAISE EXCEPTION 'Produtos ou quantidades inválidos para este cardápio.'; END IF;
 IF l.mesa_id IS NULL AND (d->>'forma' IS NULL OR d->>'forma' NOT IN ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito')) THEN RAISE EXCEPTION 'Escolha a forma de pagamento.'; END IF;
 IF length(btrim(coalesce(d->>'nome','')))<2 OR length(coalesce(d->>'nome',''))>160 OR regexp_replace(coalesce(d->>'telefone',''),'\D','','g') !~ '^[0-9]{10,13}$' THEN RAISE EXCEPTION 'Informe nome e telefone válidos.'; END IF;
 IF l.mesa_id IS NULL THEN
  IF d->>'tipo' IS NULL OR d->>'tipo' NOT IN ('entrega','retirada') OR NOT coalesce((cfg.opcoes->>(d->>'tipo'))::boolean,true) THEN RAISE EXCEPTION 'Modalidade indisponível.'; END IF;
  IF regexp_replace(coalesce(d->>'telefone',''),'[^0-9]','','g') !~ '^(55)?[1-9][0-9][0-9]{8,9}$' THEN RAISE EXCEPTION 'Informe um telefone válido com DDD.'; END IF;
  IF d->>'tipo'='entrega' THEN
   IF jsonb_typeof(d->'rua') IS DISTINCT FROM 'string' OR length(btrim(coalesce(d->>'rua',''))) NOT BETWEEN 2 AND 200 THEN RAISE EXCEPTION 'Informe a rua ou avenida da entrega.'; END IF;
   IF jsonb_typeof(d->'numero_endereco') IS DISTINCT FROM 'string' OR length(btrim(coalesce(d->>'numero_endereco',''))) NOT BETWEEN 1 AND 20 OR btrim(d->>'numero_endereco') !~* '^([0-9]+[A-Za-z0-9 /.-]*|S[[:space:]]*/?[[:space:]]*N)$' THEN RAISE EXCEPTION 'Informe o número da entrega ou S/N quando não houver número.'; END IF;
   IF jsonb_typeof(d->'bairro') IS DISTINCT FROM 'string' OR length(btrim(coalesce(d->>'bairro',''))) NOT BETWEEN 2 AND 120 THEN RAISE EXCEPTION 'Informe o bairro da entrega.'; END IF;
   IF d->>'endereco' IS DISTINCT FROM btrim(d->>'rua')||', '||btrim(d->>'numero_endereco')||' — '||btrim(d->>'bairro') THEN RAISE EXCEPTION 'Confira rua, número e bairro da entrega.'; END IF;
  END IF;
 ELSE
  SELECT numero INTO n FROM public.gastronomia_mesas WHERE id=l.mesa_id AND empresa_id=l.empresa_id AND ativa FOR UPDATE;
  PERFORM pg_advisory_xact_lock(hashtextextended(l.empresa_id::text||':gastronomia:mesa:'||l.mesa_id,0));
  -- O token identifica exclusivamente a mesa da Gastronomia nesta empresa.
  SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=l.empresa_id AND mesa_id=l.mesa_id AND estado='aberto' FOR UPDATE;
  IF a.venda_id IS NOT NULL OR (a.id IS NOT NULL AND private.gastronomia_pago(a.id,l.empresa_id)>0) THEN RAISE EXCEPTION 'Mesa em fechamento. Solicite atendimento.'; END IF;
 END IF;
 IF a.id IS NULL THEN
  UPDATE public.gastronomia_configuracoes SET ultimo_numero=ultimo_numero+1 WHERE empresa_id=l.empresa_id RETURNING ultimo_numero INTO n;
  INSERT INTO public.gastronomia_atendimentos(empresa_id,numero,tipo,origem,mesa_id,cliente_nome,telefone,endereco,referencia,taxa_entrega,servico_regra,servico_percentual)
  VALUES(l.empresa_id,n,CASE WHEN l.mesa_id IS NULL THEN d->>'tipo' ELSE 'mesa' END,'site',l.mesa_id,btrim(d->>'nome'),d->>'telefone',left(d->>'endereco',500),left(d->>'referencia',300),CASE WHEN l.mesa_id IS NULL AND d->>'tipo'='entrega' THEN cfg.taxa_entrega ELSE 0 END,'percentual_v1',coalesce((cfg.opcoes->>'servico_percentual')::numeric,0)) RETURNING * INTO a;
 END IF;
 -- Trava os produtos antes de conferir preço e baixar, evitando troca de preço simultânea.
 PERFORM p.id FROM public.produtos p JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=p.id AND bp.empresa_id=l.empresa_id WHERE p.empresa_id=l.empresa_id AND bp.id IN (SELECT (z->>'bar_produto_id')::uuid FROM jsonb_array_elements(d->'itens') z) ORDER BY p.id FOR UPDATE OF p;
 IF EXISTS(SELECT 1 FROM jsonb_to_recordset(d->'itens') z(bar_produto_id uuid,preco numeric) JOIN private.gastronomia_produtos_operacionais bp ON bp.id=z.bar_produto_id AND bp.empresa_id=l.empresa_id JOIN public.produtos p ON p.id=bp.produto_id AND p.empresa_id=l.empresa_id WHERE z.preco IS DISTINCT FROM p.preco_venda) THEN RAISE EXCEPTION 'O preço mudou. Atualize o cardápio e revise o carrinho antes de confirmar.'; END IF;
 SELECT round(sum(z.quantidade*p.preco_venda),2) INTO esperado FROM jsonb_to_recordset(d->'itens') z(bar_produto_id uuid,quantidade numeric) JOIN private.gastronomia_produtos_operacionais bp ON bp.id=z.bar_produto_id AND bp.empresa_id=l.empresa_id JOIN public.produtos p ON p.id=bp.produto_id AND p.empresa_id=l.empresa_id;
 esperado:=esperado+round(esperado*coalesce(a.servico_percentual,0)/100,2)+CASE WHEN a.tipo='entrega' THEN a.taxa_entrega ELSE 0 END;
 IF (d->>'expected_total')::numeric IS DISTINCT FROM esperado THEN RAISE EXCEPTION 'O total ou a taxa mudou. Revise o carrinho antes de confirmar.'; END IF;
 r:=private.gastronomia_resolver(d->'itens',l.empresa_id);
 FOR x IN SELECT value FROM jsonb_array_elements(r) LOOP
  INSERT INTO public.gastronomia_itens(empresa_id,atendimento_id,produto_id,quantidade,preco_unitario,snapshot)
  VALUES(l.empresa_id,a.id,(x->>'produto_id')::uuid,(x->>'quantidade')::numeric,(x->>'preco_venda')::numeric,x||jsonb_build_object('lote',p_chave,'autor_publico',left(d->>'nome',160),'forma_escolhida',d->>'forma')) RETURNING id INTO iid;
  SELECT array_agg(DISTINCT dest) INTO setores FROM (SELECT x->>'destino_operacional' dest UNION SELECT el->>'destino_operacional' FROM jsonb_array_elements(x->'escolhas_resolvidas') el) z WHERE dest IN ('bar','cozinha');
  IF coalesce(array_length(setores,1),0)=0 THEN setores:=ARRAY['cozinha']; END IF;
  FOREACH setor IN ARRAY setores LOOP INSERT INTO public.gastronomia_preparo(empresa_id,item_id,setor) VALUES(l.empresa_id,iid,setor); END LOOP;
 END LOOP;
 PERFORM private.gastronomia_servico_atualizar(a.id,l.empresa_id);
 UPDATE public.gastronomia_atendimentos SET versao=versao+1,atualizado_em=now(),expedicao='pendente' WHERE id=a.id AND empresa_id=l.empresa_id;
 PERFORM private.gastronomia_imprimir(a.id,l.empresa_id,p_chave);
 segredo:=replace(gen_random_uuid()::text||gen_random_uuid()::text,'-','');
 x:=jsonb_build_object('numero',a.numero,'tipo',a.tipo,'segredo',segredo,'forma_escolhida',d->>'forma','pagamento_confirmado',false,'total',(SELECT round(sum((z->>'quantidade')::numeric*(z->>'preco_venda')::numeric),2)+round(round(sum((z->>'quantidade')::numeric*(z->>'preco_venda')::numeric),2)*coalesce(a.servico_percentual,0)/100,2) FROM jsonb_array_elements(r) z)+CASE WHEN a.tipo='entrega' THEN a.taxa_entrega ELSE 0 END);
 INSERT INTO private.gastronomia_pedidos_publicos(empresa_id,link_id,chave,dados,atendimento_id,segredo,resultado) VALUES(l.empresa_id,l.id,p_chave,d,a.id,segredo,x);
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,detalhes) VALUES(l.empresa_id,a.id,'cardapio_confirmar',jsonb_build_object('chave',p_chave,'forma_escolhida',d->>'forma','pagamento_confirmado',false));
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(l.empresa_id,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN x;
END $function$

-- public.gastronomia_central_artes(p_salvar jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_central_artes(p_salvar jsonb DEFAULT NULL::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar'); v jsonb; k text;
BEGIN
 IF p_salvar IS NOT NULL THEN
  IF jsonb_typeof(p_salvar)<>'object' OR octet_length(p_salvar::text)>4000000 THEN RAISE EXCEPTION 'Composição inválida ou imagem muito grande.'; END IF;
  IF coalesce((p_salvar->>'template')::int,-1) NOT BETWEEN 0 AND 5
  OR length(coalesce(p_salvar->>'name','')) NOT BETWEEN 1 AND 160 THEN RAISE EXCEPTION 'Escolha arte e nome válidos.'; END IF;
  FOREACH k IN ARRAY ARRAY['background','logo'] LOOP
   IF coalesce(p_salvar->>k,'')<>'' AND (p_salvar->>k !~ '^data:image/(png|jpeg);base64,[A-Za-z0-9+/=]+$' OR length(p_salvar->>k)>3500000) THEN RAISE EXCEPTION 'Imagem inválida: use PNG ou JPG.'; END IF;
  END LOOP;
  IF (p_salvar->>'template')::int=5 AND coalesce(p_salvar->>'background','')='' THEN RAISE EXCEPTION 'Envie a arte personalizada.'; END IF;
  FOREACH k IN ARRAY ARRAY['qrX','qrY','qrSize','tableX','tableY'] LOOP
   IF NOT p_salvar ? k OR (p_salvar->>k)::numeric NOT BETWEEN 0 AND 100 THEN RAISE EXCEPTION 'Posição da composição inválida.'; END IF;
  END LOOP;
  IF (p_salvar->>'qrSize')::numeric<30 OR (p_salvar->>'qrX')::numeric+(p_salvar->>'qrSize')::numeric>100 THEN RAISE EXCEPTION 'QR Code fora da composição ou pequeno demais.'; END IF;
  v:=jsonb_build_object('template',(p_salvar->>'template')::int,'name',p_salvar->>'name','background',coalesce(p_salvar->>'background',''),'logo',coalesce(p_salvar->>'logo',''),'qrX',(p_salvar->>'qrX')::numeric,'qrY',(p_salvar->>'qrY')::numeric,'qrSize',(p_salvar->>'qrSize')::numeric,'tableX',(p_salvar->>'tableX')::numeric,'tableY',(p_salvar->>'tableY')::numeric);
  IF coalesce(p_salvar->>'format','10 × 15 cm') NOT IN ('10 × 15 cm','A6','A4') OR coalesce(p_salvar->>'paper','A4') NOT IN ('10 × 15 cm','A6','A4') THEN RAISE EXCEPTION 'Formato de arte ou papel inválido.'; END IF;
  v:=v||jsonb_build_object('format',coalesce(p_salvar->>'format','10 × 15 cm'),'paper',coalesce(p_salvar->>'paper','A4'));
  INSERT INTO private.gastronomia_central_config(empresa_id,composicao) VALUES(e,v)
  ON CONFLICT(empresa_id) DO UPDATE SET composicao=excluded.composicao,atualizado_em=now();
 END IF;
 RETURN coalesce((SELECT composicao FROM private.gastronomia_central_config WHERE empresa_id=e),'{}'::jsonb);
END $function$

-- public.gastronomia_ferramentas(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_ferramentas(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid; d jsonb:=coalesce(p_dados,'{}'); alvo uuid; r jsonb; bp record;
 v_nome text; v_usuario text; pagina integer:=coalesce((d->>'pagina')::integer,0); compartilhado boolean;
 permiss text[]:=ARRAY['gastronomia_visualizar','gastronomia_mesas','gastronomia_pedidos'];
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Sessão expirada.' USING ERRCODE='28000'; END IF;
 IF octet_length(d::text)>50000 OR pagina<0 OR pagina>100000 THEN RAISE EXCEPTION 'Solicitação inválida.'; END IF;
 IF p_acao IN ('g_autorizar','g_listar','g_salvar','g_ativo') THEN
  e:=private.gastronomia_garcons_dono(auth.uid());
 ELSIF p_acao IN ('c_listar','c_salvar','c_ativo') THEN e:=private.gastronomia_exigir('gastronomia_configurar');
 ELSIF p_acao IN ('h_listar','h_detalhar') THEN e:=private.gastronomia_exigir('gastronomia_caixa');
 ELSE RAISE EXCEPTION 'Ação não permitida.'; END IF;
 IF d->>'empresa_esperada' IS NOT NULL AND d->>'empresa_esperada'<>e::text THEN RAISE EXCEPTION 'A empresa da sessão mudou.' USING ERRCODE='42501'; END IF;

 IF p_acao='g_autorizar' THEN RETURN jsonb_build_object('empresa_id',e);
 ELSIF p_acao='g_listar' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'usuario',p.usuario,'ativo',p.ativo,
   'editavel',p.permissoes<@permiss) ORDER BY lower(p.nome),p.id),'[]') INTO r
  FROM public.perfis p WHERE p.empresa_id=e AND p.tipo_acesso='garcom' AND p.papel='funcionario' AND p.permissoes@>permiss;
  RETURN jsonb_build_object('empresa_id',e,'itens',r);
 ELSIF p_acao IN ('g_salvar','g_ativo') THEN
  alvo:=(d->>'id')::uuid;
  PERFORM 1 FROM public.perfis p WHERE p.id=alvo AND p.empresa_id=e AND p.papel='funcionario' AND p.tipo_acesso='garcom'
   AND p.permissoes@>permiss AND p.permissoes<@permiss FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Garçom não encontrado ou cadastro compartilhado protegido.' USING ERRCODE='42501'; END IF;
  IF p_acao='g_salvar' THEN
   v_nome:=btrim(coalesce(d->>'nome',''));v_usuario:=lower(btrim(coalesce(d->>'usuario','')));
   IF length(v_nome) NOT BETWEEN 2 AND 200 OR v_usuario !~ '^\S{2,60}$' THEN RAISE EXCEPTION 'Nome ou usuário inválido.'; END IF;
   IF EXISTS(SELECT 1 FROM public.perfis p WHERE p.empresa_id=e AND lower(p.usuario)=v_usuario AND p.id<>alvo) THEN RAISE EXCEPTION 'Este usuário já existe nesta empresa.'; END IF;
   UPDATE public.perfis SET nome=v_nome,usuario=v_usuario WHERE id=alvo AND empresa_id=e;
  ELSE
   IF jsonb_typeof(d->'ativo') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Situação inválida.'; END IF;
   UPDATE public.perfis SET ativo=(d->>'ativo')::boolean WHERE id=alvo AND empresa_id=e;
  END IF;
  RETURN jsonb_build_object('ok',true,'id',alvo);
 ELSIF p_acao='c_listar' THEN
  SELECT coalesce(jsonb_agg(doc ORDER BY doc->>'nome'),'[]') INTO r FROM (
   SELECT to_jsonb(b)||jsonb_build_object('nome',p.nome,'preco',p.preco_venda,'fonte',CASE WHEN EXISTS(SELECT 1 FROM private.gastronomia_composicoes r WHERE r.empresa_id=e AND r.produto_id=p.id AND r.modulo='gastronomia') THEN 'gastronomia' ELSE 'legado' END,
    'publicado',EXISTS(SELECT 1 FROM public.gastronomia_configuracoes cfg CROSS JOIN LATERAL jsonb_array_elements(coalesce(cfg.opcoes#>'{cardapio,produtos}','[]')) x WHERE cfg.empresa_id=e AND x->>'id'=p.id::text AND coalesce((x->>'ativo')::boolean,true)),
    'componentes',(SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY c.ordem),'[]') FROM private.gastronomia_componentes_operacionais c WHERE c.empresa_id=e AND c.bar_produto_id=b.id),
    'grupos',(SELECT coalesce(jsonb_agg(to_jsonb(g)||jsonb_build_object('minimo',coalesce((SELECT (cfg.opcoes#>>ARRAY['cardapio','regras_grupos',g.id::text,'minimo'])::integer FROM public.gastronomia_configuracoes cfg WHERE cfg.empresa_id=e),g.quantidade_escolhas),'maximo',coalesce((SELECT (cfg.opcoes#>>ARRAY['cardapio','regras_grupos',g.id::text,'maximo'])::integer FROM public.gastronomia_configuracoes cfg WHERE cfg.empresa_id=e),g.quantidade_escolhas),'opcoes',(SELECT coalesce(jsonb_agg(to_jsonb(o) ORDER BY o.ordem),'[]') FROM private.gastronomia_opcoes_operacionais o WHERE o.empresa_id=e AND o.grupo_id=g.id)) ORDER BY g.ordem),'[]') FROM private.gastronomia_grupos_operacionais g WHERE g.empresa_id=e AND g.bar_produto_id=b.id)) doc
   FROM private.gastronomia_produtos_operacionais b JOIN public.produtos p ON p.id=b.produto_id AND p.empresa_id=e
   WHERE b.empresa_id=e AND b.tipo='composto' AND position(lower(left(coalesce(d->>'busca',''),100)) in lower(p.nome))>0
   ORDER BY lower(p.nome),b.id LIMIT 50 OFFSET pagina*50
  ) t;
  RETURN jsonb_build_object('empresa_id',e,'itens',r,'receitas_isoladas',true,'catalogo',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'preco_venda',p.preco_venda,'tipo',b.tipo,'bar_produto_id',b.id) ORDER BY p.nome,p.id),'[]') FROM public.produtos p JOIN private.gastronomia_produtos_operacionais b ON b.produto_id=p.id AND b.empresa_id=e WHERE p.empresa_id=e AND p.ativo),'pagina',pagina,'tem_mais',jsonb_array_length(r)=50);
 ELSIF p_acao IN ('c_salvar','c_ativo') THEN
  alvo:=(d->>'produto_id')::uuid;
  PERFORM 1 FROM public.produtos p WHERE p.id=alvo AND p.empresa_id=e FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Produto não encontrado nesta empresa.'; END IF;
  SELECT * INTO bp FROM private.gastronomia_produtos_operacionais b WHERE b.empresa_id=e AND b.produto_id=alvo;
  IF d->>'id' IS NOT NULL AND (bp.id IS NULL OR bp.id<>(d->>'id')::uuid) THEN RAISE EXCEPTION 'A configuração mudou. Reabra o produto.'; END IF;
  IF p_acao='c_salvar' AND bp.tipo='composto' AND d->>'id' IS NULL THEN RAISE EXCEPTION 'O produto já possui composição. Abra a edição pelo registro existente.'; END IF;
  IF p_acao='c_ativo' THEN
   IF bp.id IS NULL OR bp.tipo<>'composto' OR jsonb_typeof(d->'ativo') IS DISTINCT FROM 'boolean' THEN RAISE EXCEPTION 'Produto composto ou situação inválida.'; END IF;
   PERFORM public.gastronomia_produto_salvar(bp.id,alvo,'composto',bp.destino_operacional,(d->>'ativo')::boolean,
    CASE WHEN EXISTS(SELECT 1 FROM private.gastronomia_grupos_operacionais g WHERE g.empresa_id=e AND g.bar_produto_id=bp.id) THEN NULL ELSE (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.ordem),'[]') FROM private.gastronomia_componentes_operacionais x WHERE x.empresa_id=e AND x.bar_produto_id=bp.id) END,
    CASE WHEN EXISTS(SELECT 1 FROM private.gastronomia_grupos_operacionais g WHERE g.empresa_id=e AND g.bar_produto_id=bp.id) THEN (SELECT jsonb_agg(to_jsonb(g)||jsonb_build_object('opcoes',(SELECT jsonb_agg(to_jsonb(o) ORDER BY o.ordem) FROM private.gastronomia_opcoes_operacionais o WHERE o.empresa_id=e AND o.grupo_id=g.id)) ORDER BY g.ordem) FROM private.gastronomia_grupos_operacionais g WHERE g.empresa_id=e AND g.bar_produto_id=bp.id) ELSE NULL END);
   RETURN jsonb_build_object('ok',true,'id',bp.id);
  END IF;
  IF bp.tipo IS DISTINCT FROM 'composto' AND (EXISTS(SELECT 1 FROM private.gastronomia_componentes_operacionais c WHERE c.empresa_id=e AND c.componente_produto_id=alvo) OR EXISTS(SELECT 1 FROM private.gastronomia_opcoes_operacionais o WHERE o.empresa_id=e AND o.produto_id=alvo)) THEN RAISE EXCEPTION 'Este produto já é componente de outra receita. Não converter em composto.'; END IF;
  PERFORM public.gastronomia_cardapio_admin('composicao',jsonb_build_object('produto_id',alvo,'tipo','composto','componentes',d->'componentes','grupos',d->'grupos'));
  alvo:=bp.id;
  RETURN jsonb_build_object('ok',true,'id',alvo);
 ELSIF p_acao='h_listar' THEN
  IF nullif(d->>'inicio','')::date>nullif(d->>'fim','')::date THEN RAISE EXCEPTION 'Período inválido.'; END IF;
  SELECT coalesce(jsonb_agg(doc ORDER BY (doc->>'numero_venda')::bigint DESC),'[]') INTO r FROM (
   SELECT to_jsonb(v)||jsonb_build_object('atendimento_id',a.id,'mesa_numero',m.numero,'cliente_nome',a.cliente_nome,'canal',a.tipo,
    'situacao',CASE WHEN v.cancelada_em IS NOT NULL THEN 'Cancelada' WHEN a.estado='em_ajuste' THEN 'Em ajuste' WHEN a.estado='aberto' THEN 'Em aberto' ELSE 'Concluída' END) doc
   FROM public.vendas v JOIN public.gastronomia_atendimentos a ON a.venda_id=v.id AND a.empresa_id=e
   LEFT JOIN public.gastronomia_mesas m ON m.id=a.mesa_id AND m.empresa_id=e
   WHERE v.empresa_id=e AND v.tipo='gastronomia'
   AND (nullif(d->>'numero','') IS NULL OR v.numero_venda=(d->>'numero')::bigint)
   AND (nullif(d->>'mesa','') IS NULL OR m.numero=(d->>'mesa')::integer)
   AND position(lower(left(coalesce(d->>'cliente',''),100)) in lower(coalesce(a.cliente_nome,'')))>0
   AND (nullif(d->>'inicio','') IS NULL OR v.criado_em>=((d->>'inicio')::date::timestamp AT TIME ZONE 'America/Sao_Paulo'))
   AND (nullif(d->>'fim','') IS NULL OR v.criado_em<(((d->>'fim')::date+1)::timestamp AT TIME ZONE 'America/Sao_Paulo'))
   AND (coalesce(d->>'status','')='' OR d->>'status'=CASE WHEN v.cancelada_em IS NOT NULL THEN 'Cancelada' WHEN a.estado='em_ajuste' THEN 'Em ajuste' WHEN a.estado='aberto' THEN 'Em aberto' ELSE 'Concluída' END)
   ORDER BY v.numero_venda DESC LIMIT 50 OFFSET pagina*50
  ) t;
  RETURN jsonb_build_object('empresa_id',e,'itens',r,'pagina',pagina,'tem_mais',jsonb_array_length(r)=50);
 ELSIF p_acao='h_detalhar' THEN
  alvo:=(d->>'id')::uuid;
  SELECT jsonb_build_object('venda',to_jsonb(v),'atendimento',to_jsonb(a)||jsonb_build_object('mesa_numero',m.numero),
   'itens',(SELECT coalesce(jsonb_agg(to_jsonb(i)||jsonb_build_object('nome',p.nome) ORDER BY i.id),'[]') FROM public.itens_venda i LEFT JOIN public.produtos p ON p.id=i.produto_id AND p.empresa_id=e WHERE i.venda_id=v.id AND i.empresa_id=e),
   'pagamentos',(SELECT coalesce(jsonb_agg(to_jsonb(g) ORDER BY g.criado_em,g.id),'[]') FROM public.gastronomia_pagamentos g WHERE g.atendimento_id=a.id AND g.empresa_id=e)) INTO r
  FROM public.vendas v JOIN public.gastronomia_atendimentos a ON a.venda_id=v.id AND a.empresa_id=e LEFT JOIN public.gastronomia_mesas m ON m.id=a.mesa_id AND m.empresa_id=e
  WHERE v.id=alvo AND v.empresa_id=e AND v.tipo='gastronomia';
  IF r IS NULL THEN RAISE EXCEPTION 'Venda não encontrada nesta empresa.' USING ERRCODE='42501'; END IF;
  RETURN r;
 END IF;
 RAISE EXCEPTION 'Ação não permitida.';
END $function$

-- public.gastronomia_financeiro_resumo(p_de date, p_ate date)
CREATE OR REPLACE FUNCTION public.gastronomia_financeiro_resumo(p_de date DEFAULT NULL::date, p_ate date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa(); inicio timestamptz; fim timestamptz; canais jsonb; bruto numeric; estornos numeric; aberto numeric; BEGIN
 IF NOT private.perm_alguma(ARRAY['financeiro','relatorios']) THEN RAISE EXCEPTION 'Sem permissão financeira.' USING ERRCODE='42501'; END IF;
 IF NOT private.empresa_tem_modulo('gastronomia') AND NOT EXISTS(SELECT 1 FROM public.gastronomia_atendimentos WHERE empresa_id=e) THEN RAISE EXCEPTION 'Sem operação Gastronomia nesta empresa.' USING ERRCODE='42501'; END IF;
 IF p_de IS NULL OR p_ate IS NULL OR p_ate<p_de OR p_ate-p_de>366 THEN RAISE EXCEPTION 'Informe um período de até 366 dias.'; END IF;
 inicio:=p_de::timestamp AT TIME ZONE 'America/Sao_Paulo';fim:=(p_ate+1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
 SELECT coalesce(jsonb_agg(jsonb_build_object('canal',tipo,'recebido',recebido,'estornos',estornado,'liquido',recebido-estornado)),'[]'),coalesce(sum(recebido),0),coalesce(sum(estornado),0) INTO canais,bruto,estornos FROM (
  SELECT a.tipo,coalesce(sum(p.valor) FILTER(WHERE p.criado_em>=inicio AND p.criado_em<fim),0) recebido,coalesce(sum(p.valor) FILTER(WHERE p.estornado AND p.estornado_em>=inicio AND p.estornado_em<fim),0) estornado FROM public.gastronomia_pagamentos p JOIN public.gastronomia_atendimentos a ON a.empresa_id=e AND a.id=p.atendimento_id WHERE p.empresa_id=e AND ((p.criado_em>=inicio AND p.criado_em<fim) OR (p.estornado_em>=inicio AND p.estornado_em<fim)) GROUP BY a.tipo
 ) x;
 SELECT coalesce(sum(greatest(private.gastronomia_total(id,e)-private.gastronomia_pago(id,e),0)),0) INTO aberto FROM public.gastronomia_atendimentos WHERE empresa_id=e AND estado IN ('aberto','em_ajuste');
 RETURN jsonb_build_object('inicio',p_de,'fim',p_ate,'recebido',bruto,'estornos',estornos,'liquido',bruto-estornos,'a_receber_atual',aberto,'por_canal',canais);
END $function$

-- public.gastronomia_garcom_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_usuario text)
CREATE OR REPLACE FUNCTION public.gastronomia_garcom_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_usuario text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_garcons_dono(p_ator); v_nome text:=btrim(coalesce(p_nome,'')); v_usuario text:=lower(btrim(coalesce(p_usuario,'')));
BEGIN
 IF length(v_nome) NOT BETWEEN 2 AND 200 OR v_usuario !~ '^\S{2,60}$' THEN RAISE EXCEPTION 'Informe nome de 2 a 200 caracteres e usuário sem espaços de 2 a 60 caracteres.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia:garcons',0));
 IF NOT EXISTS(SELECT 1 FROM auth.users u WHERE u.id=p_user_id
  AND u.raw_app_meta_data->>'gastronomia_garcom_empresa'=e::text
  AND u.raw_app_meta_data->>'gastronomia_garcom_ator'=p_ator::text) THEN
  RAISE EXCEPTION 'Login não criado para este cadastro da Gastronomia.' USING ERRCODE='42501';
 END IF;
 IF EXISTS(SELECT 1 FROM public.perfis p WHERE p.id=p_user_id) THEN
  IF EXISTS(SELECT 1 FROM public.perfis p WHERE p.id=p_user_id AND p.empresa_id=e AND p.criado_por=p_ator AND p.tipo_acesso='garcom' AND p.usuario=v_usuario) THEN RETURN p_user_id; END IF;
  RAISE EXCEPTION 'Login já vinculado. Nenhum cadastro existente será transferido.';
 END IF;
 IF (SELECT count(*) FROM public.perfis p WHERE p.empresa_id=e AND p.papel='funcionario')>=50 THEN RAISE EXCEPTION 'Limite de 50 funcionários por empresa atingido.'; END IF;
 IF EXISTS(SELECT 1 FROM public.perfis p WHERE p.empresa_id=e AND lower(p.usuario)=v_usuario) THEN RAISE EXCEPTION 'Este usuário já existe nesta empresa.'; END IF;
 INSERT INTO public.perfis(id,empresa_id,nome,usuario,papel,permissoes,ativo,criado_por,tipo_acesso)
 VALUES(p_user_id,e,v_nome,v_usuario,'funcionario',ARRAY['gastronomia_visualizar','gastronomia_mesas','gastronomia_pedidos'],true,p_ator,'garcom');
 RETURN p_user_id;
END $function$

-- public.gastronomia_ifood_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.gastronomia_ifood_admin(p_acao,p_dados) $function$

-- public.gastronomia_ifood_catalogo_estado(p_empresa uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_catalogo_estado(p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar');BEGIN
 IF p_empresa IS DISTINCT FROM e THEN RAISE EXCEPTION 'Empresa inválida.' USING ERRCODE='42501';END IF;
 RETURN jsonb_build_object('empresa_id',e,'resumo',(SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') FROM (SELECT estado,count(*) total FROM private.gastronomia_ifood_catalogo WHERE empresa_id=e GROUP BY estado) z),'falhas',(SELECT coalesce(jsonb_agg(jsonb_build_object('produto',payload->>'nome','erro',erro)),'[]') FROM private.gastronomia_ifood_catalogo WHERE empresa_id=e AND estado='erro'),'avisos',(SELECT coalesce(jsonb_agg(jsonb_build_object('produto',payload->>'nome','aviso',remoto->>'aviso')),'[]') FROM private.gastronomia_ifood_catalogo WHERE empresa_id=e AND remoto->>'aviso' IS NOT NULL));END $function$

-- public.gastronomia_ifood_catalogo_repetir(p_empresa uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_catalogo_repetir(p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar');BEGIN
IF p_empresa IS DISTINCT FROM e THEN RAISE EXCEPTION 'Empresa inválida.' USING ERRCODE='42501';END IF;
UPDATE private.gastronomia_ifood_catalogo SET estado='pendente',erro=NULL,lease_ate=NULL,remoto=coalesce(remoto,'{}')-'verificar'-'verificacoes' WHERE empresa_id=e AND estado='erro';
RETURN public.gastronomia_ifood_catalogo_estado(e);END $function$

-- public.gastronomia_ifood_catalogo_worker(p_acao text, p_empresa uuid, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_catalogo_worker(p_acao text, p_empresa uuid, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r private.gastronomia_ifood_catalogo;lote jsonb;BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_config WHERE empresa_id=p_empresa AND habilitada AND ambiente='teste' AND empresa_id='773dfacb-c0e7-4bd9-8eb4-5208818b1848' AND merchant_id='9dc78f12-d874-4d66-a454-40268effa19d') THEN RETURN '[]';END IF;
 IF p_acao='reservar_lote' THEN
 WITH escolhidos AS (SELECT produto_id FROM private.gastronomia_ifood_catalogo WHERE empresa_id=p_empresa AND (estado='pendente' OR (estado='processando' AND lease_ate<now())) AND (proxima_tentativa IS NULL OR proxima_tentativa<=now()) ORDER BY atualizado_em LIMIT 100 FOR UPDATE SKIP LOCKED),reservados AS (UPDATE private.gastronomia_ifood_catalogo q SET estado='processando',tentativas=tentativas+1,lease_ate=now()+interval '90 seconds' FROM escolhidos x WHERE q.empresa_id=p_empresa AND q.produto_id=x.produto_id RETURNING q.*) SELECT coalesce(jsonb_agg(to_jsonb(reservados)),'[]') INTO lote FROM reservados;RETURN lote;
 ELSIF p_acao='resultados' THEN
 IF jsonb_typeof(p_dados->'itens')<>'array' OR jsonb_array_length(p_dados->'itens')>100 THEN RAISE EXCEPTION 'Resultados de lote inválidos.';END IF;
 PERFORM public.gastronomia_ifood_catalogo_worker('resultado',p_empresa,x) FROM jsonb_array_elements(p_dados->'itens') x;RETURN '{}';
 ELSIF p_acao='agendar' THEN
 IF EXISTS(SELECT 1 FROM public.gastronomia_configuracoes c CROSS JOIN LATERAL jsonb_array_elements(coalesce(c.opcoes#>'{cardapio,produtos}','[]')) p WHERE c.empresa_id=p_empresa AND coalesce(p->'ifood_horarios','[]')<>'[]') THEN
  PERFORM set_config('ifood.catalogo_disparado',p_empresa::text,true);PERFORM private.gastronomia_ifood_catalogo_enfileirar(p_empresa);
 END IF;RETURN '{}';
 ELSIF p_acao='listar' THEN RETURN (SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') FROM (SELECT produto_id FROM private.gastronomia_ifood_catalogo WHERE empresa_id=p_empresa AND (estado='pendente' OR (estado='processando' AND lease_ate<now())) AND (proxima_tentativa IS NULL OR proxima_tentativa<=now()) ORDER BY atualizado_em LIMIT 100) z);
 ELSIF p_acao='reservar' THEN
 UPDATE private.gastronomia_ifood_catalogo SET estado='processando',tentativas=tentativas+1,lease_ate=now()+interval '90 seconds' WHERE empresa_id=p_empresa AND produto_id=(p_dados->>'produto_id')::uuid AND (estado='pendente' OR (estado='processando' AND lease_ate<now())) AND (proxima_tentativa IS NULL OR proxima_tentativa<=now()) RETURNING * INTO r;RETURN CASE WHEN r.produto_id IS NULL THEN NULL ELSE to_jsonb(r) END;
 ELSIF p_acao='resultado' THEN
 UPDATE private.gastronomia_ifood_catalogo SET proxima_tentativa=CASE WHEN coalesce((p_dados->>'retry_ms')::numeric,0)>0 AND tentativas<5 THEN now()+least(300000,greatest(1000,(p_dados->>'retry_ms')::numeric))*interval '1 millisecond' END,estado=CASE WHEN coalesce((p_dados->>'retry_ms')::numeric,0)>0 AND tentativas<5 THEN 'pendente' WHEN coalesce((p_dados->>'aguardar')::boolean,false) THEN 'pendente' WHEN coalesce((p_dados->>'ok')::boolean,false) THEN 'publicado' ELSE 'erro' END,erro=left(p_dados->>'erro',500),remoto=p_dados->'remoto',lease_ate=NULL,processado_em=now() WHERE empresa_id=p_empresa AND produto_id=(p_dados->>'produto_id')::uuid AND hash=p_dados->>'hash' AND estado='processando';
 IF coalesce((p_dados->>'ok')::boolean,false) THEN
 FOR r IN SELECT * FROM private.gastronomia_ifood_catalogo WHERE empresa_id=p_empresa AND produto_id=(p_dados->>'produto_id')::uuid AND hash=p_dados->>'hash' LOOP
 INSERT INTO private.gastronomia_ifood_vinculos(empresa_id,tipo,codigo_externo,produto_id) VALUES(p_empresa,'produto','GS-'||r.produto_id::text,r.produto_id) ON CONFLICT(empresa_id,tipo,codigo_externo) DO UPDATE SET produto_id=excluded.produto_id,ativo=true;
 INSERT INTO private.gastronomia_ifood_vinculos(empresa_id,tipo,codigo_externo,produto_id) SELECT p_empresa,'adicional','GSO-'||(op->>'id'),(op->>'produto_id')::uuid FROM jsonb_array_elements(r.payload->'grupos') g CROSS JOIN LATERAL jsonb_array_elements(g->'opcoes') op ON CONFLICT(empresa_id,tipo,codigo_externo) DO UPDATE SET produto_id=excluded.produto_id,ativo=true;
 END LOOP;END IF;
 ELSE RAISE EXCEPTION 'Ação inválida.';END IF;RETURN '{}';END $function$

-- public.gastronomia_ifood_historico(p_empresa uuid, p_pedido uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_historico(p_empresa uuid, p_pedido uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_pedidos');p private.gastronomia_ifood_pedidos;evs jsonb;cmds jsonb;
BEGIN
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND pedido_id=p_pedido;
 IF p_empresa IS DISTINCT FROM e OR p.pedido_id IS NULL THEN RAISE EXCEPTION 'Pedido de outra empresa.' USING ERRCODE='42501';END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY ocorrido_em DESC),'[]') INTO evs FROM(SELECT evento_id,codigo,ocorrido_em,recebido_em,ack_em,estado,erro,coalesce(payload#>>'{metadata,CANCEL_ORIGIN}',payload#>>'{metadata,ORIGIN}',payload#>>'{metadata,additional_info,ORIGIN}') origem,coalesce(payload#>>'{metadata,CLIENT_ID}',payload#>>'{metadata,additional_info,CLIENT_ID}') aplicativo_origem,payload#>>'{metadata,CANCEL_CODE}' motivo_codigo,payload#>>'{metadata,CANCEL_REASON}' motivo FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND pedido_id=p_pedido ORDER BY ocorrido_em DESC LIMIT 100)t;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY criado_em DESC),'[]') INTO cmds FROM(SELECT id,acao,estado,criado_em,enviado_em,confirmado_em,status_http,erro,motivos_consultados_em,payload->>'cancellationCode' motivo_codigo,payload->>'reason' motivo FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p_pedido ORDER BY criado_em DESC LIMIT 100)t;
 RETURN jsonb_build_object('empresa_id',e,'merchant_id',p.merchant_id,'pedido_id',p_pedido,'numero',p.normalizado->>'numero','estado_ifood',p.estado_ifood,'consultado_em',clock_timestamp(),'eventos',evs,'comandos',cmds,
 'validacao',jsonb_build_object(
  'confirmacao_enviada',EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p_pedido AND acao='confirmar' AND estado IN ('enviado','confirmado')),
  'confirmacao_recebida',EXISTS(SELECT 1 FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND pedido_id=p_pedido AND codigo IN ('CONFIRMED','CFM') AND estado='processado' AND ack_em IS NOT NULL),
  'cancelamento_enviado_com_motivos',EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p_pedido AND acao='solicitar_cancelamento' AND estado IN ('enviado','confirmado') AND status_http=202 AND motivos_consultados_em IS NOT NULL),
  'cancelamento_restaurante_recebido',EXISTS(
  SELECT 1 FROM private.gastronomia_ifood_eventos ev
  WHERE ev.empresa_id=e AND ev.pedido_id=p_pedido AND ev.merchant_id=p.merchant_id
   AND ev.codigo IN ('CANCELLED','CAN') AND ev.estado='processado' AND ev.ack_em IS NOT NULL
   AND (coalesce(ev.payload#>>'{metadata,CANCEL_ORIGIN}','')='RESTAURANT'
     OR (coalesce(ev.payload#>>'{metadata,CANCEL_ORIGIN}','')<>'SCHEDULER'
       AND coalesce(ev.payload#>>'{metadata,ORIGIN}',ev.payload#>>'{metadata,additional_info,ORIGIN}','')='ORDER_API'))
   AND EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos cmd
    WHERE cmd.empresa_id=e AND cmd.pedido_id=p_pedido AND cmd.acao='solicitar_cancelamento'
     AND cmd.estado='confirmado' AND cmd.motivos_consultados_em IS NOT NULL
     AND cmd.confirmado_em=ev.ocorrido_em AND cmd.criado_em<=ev.ocorrido_em+interval '1 minute')
 ),
  'eventos_sem_ack',(SELECT count(*) FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND pedido_id=p_pedido AND ack_em IS NULL),
  'eventos_pendentes',(SELECT count(*) FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND pedido_id=p_pedido AND estado<>'processado')));
END $function$

-- public.gastronomia_ifood_homologacao_worker(p_acao text, p_empresa uuid, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_homologacao_worker(p_acao text, p_empresa uuid, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c private.gastronomia_ifood_config;t private.gastronomia_ifood_tokens;fingerprint text;access_token text;remaining numeric;r record;done int:=0;
BEGIN
 SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=p_empresa FOR UPDATE;
 IF c.empresa_id IS DISTINCT FROM '773dfacb-c0e7-4bd9-8eb4-5208818b1848'::uuid OR c.merchant_id IS DISTINCT FROM '9dc78f12-d874-4d66-a454-40268effa19d'::uuid OR c.ambiente<>'teste' OR c.credencial_id IS NULL THEN RAISE EXCEPTION 'Loja fora da liberação iFood.' USING ERRCODE='42501';END IF;
 PERFORM public.gastronomia_ifood_worker('config',p_empresa);
 IF p_acao IN ('token_obter','token_reservar','token_salvar','token_invalidar','token_liberar') THEN
  SELECT md5(decrypted_secret) INTO fingerprint FROM vault.decrypted_secrets WHERE id=c.credencial_id;
  INSERT INTO private.gastronomia_ifood_tokens(empresa_id) VALUES(p_empresa) ON CONFLICT DO NOTHING;
  SELECT * INTO t FROM private.gastronomia_ifood_tokens WHERE empresa_id=p_empresa FOR UPDATE;
  IF p_acao='token_obter' THEN
   IF t.credencial_hash=fingerprint AND t.expira_em>clock_timestamp() THEN SELECT decrypted_secret INTO access_token FROM vault.decrypted_secrets WHERE id=t.segredo_id;RETURN jsonb_build_object('accessToken',access_token,'expiresAt',extract(epoch FROM t.expira_em)*1000);END IF;RETURN NULL;
  ELSIF p_acao='token_reservar' THEN
   IF t.credencial_hash=fingerprint AND t.expira_em>clock_timestamp() THEN RETURN 'false';END IF;
   IF t.reserva_ate>clock_timestamp() THEN RETURN 'false';END IF;
   UPDATE private.gastronomia_ifood_tokens SET reserva_ate=clock_timestamp()+interval '30 seconds',credencial_hash=fingerprint,expira_em=NULL WHERE empresa_id=p_empresa;RETURN 'true';
  ELSIF p_acao='token_salvar' THEN
   IF t.credencial_hash IS DISTINCT FROM fingerprint OR t.reserva_ate IS NULL OR t.reserva_ate<clock_timestamp() THEN RAISE EXCEPTION 'Reserva do token expirada ou credencial alterada.';END IF;
   IF length(p_dados->>'accessToken') NOT BETWEEN 20 AND 20000 OR (p_dados->>'expiresAt')::numeric<=extract(epoch FROM clock_timestamp())*1000 OR (p_dados->>'expiresAt')::numeric>extract(epoch FROM clock_timestamp()+interval '7 days')*1000 THEN RAISE EXCEPTION 'Token ou validade inválidos.';END IF;
   IF t.segredo_id IS NULL THEN SELECT vault.create_secret(p_dados->>'accessToken','gastronomia_ifood_token_'||p_empresa::text) INTO t.segredo_id;ELSE PERFORM vault.update_secret(t.segredo_id,p_dados->>'accessToken');END IF;
   UPDATE private.gastronomia_ifood_tokens SET segredo_id=t.segredo_id,credencial_hash=fingerprint,expira_em=to_timestamp((p_dados->>'expiresAt')::numeric/1000),reserva_ate=NULL,atualizado_em=now() WHERE empresa_id=p_empresa;
  ELSIF p_acao='token_invalidar' THEN
   IF EXISTS(SELECT 1 FROM vault.decrypted_secrets WHERE id=t.segredo_id AND decrypted_secret=p_dados->>'accessToken') THEN UPDATE private.gastronomia_ifood_tokens SET expira_em=NULL,reserva_ate=NULL WHERE empresa_id=p_empresa;END IF;
  ELSE UPDATE private.gastronomia_ifood_tokens SET reserva_ate=NULL WHERE empresa_id=p_empresa;END IF;
 ELSIF p_acao='espera_poll' THEN
  IF NOT c.habilitada OR c.lease_ate>clock_timestamp() THEN RETURN '0';END IF;
  RETURN to_jsonb(greatest(0,ceil(extract(epoch FROM (c.proximo_poll-clock_timestamp()))*1000)));
 ELSIF p_acao='marcar_poll' THEN
  IF NOT c.habilitada THEN RAISE EXCEPTION 'Conexão pausada.';END IF;
  remaining:=greatest(0,ceil(extract(epoch FROM (c.ultimo_poll_enviado+interval '30 seconds'-clock_timestamp()))*1000));
  IF remaining>0 THEN RETURN to_jsonb(remaining);END IF;
  UPDATE private.gastronomia_ifood_config SET ultimo_poll_enviado=clock_timestamp(),proximo_poll=clock_timestamp()+interval '30 seconds' WHERE empresa_id=p_empresa;RETURN '0';
 ELSIF p_acao='concluir' THEN
  FOR r IN SELECT ip.pedido_id FROM private.gastronomia_ifood_pedidos ip JOIN public.gastronomia_atendimentos a ON a.id=ip.atendimento_id AND a.empresa_id=ip.empresa_id WHERE ip.empresa_id=p_empresa AND ip.estado_ifood='concluido' AND a.estado NOT IN ('finalizado','cancelado') ORDER BY ip.criado_em LIMIT 20 LOOP
   BEGIN IF private.gastronomia_ifood_encerrar(p_empresa,r.pedido_id) THEN done:=done+1;END IF;EXCEPTION WHEN OTHERS THEN UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Fechamento iFood pendente: '||left(SQLERRM,250) WHERE empresa_id=p_empresa AND pedido_id=r.pedido_id;END;
  END LOOP;RETURN jsonb_build_object('concluidos',done);
 ELSE RAISE EXCEPTION 'Operação iFood inválida.';END IF;RETURN '{}';
END $function$

-- public.gastronomia_ifood_receber(p_empresa uuid, p_pedido uuid, p_valor numeric, p_forma text, p_chave uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_receber(p_empresa uuid, p_pedido uuid, p_valor numeric, p_forma text, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_caixa');ip private.gastronomia_ifood_pedidos;a public.gastronomia_atendimentos;cx uuid;fee numeric;
BEGIN
 IF p_empresa IS DISTINCT FROM e OR p_chave IS NULL THEN RAISE EXCEPTION 'Empresa ou chave inválida.' USING ERRCODE='42501';END IF;
 PERFORM private.gastronomia_exigir('gastronomia_pedidos');
 SELECT * INTO ip FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND pedido_id=p_pedido FOR UPDATE;
 IF coalesce((ip.alteracao->>'requer_conciliacao')::boolean,false) THEN RAISE EXCEPTION 'Pedido alterado pelo iFood: concilie o saldo presencial antes de receber.';END IF; IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p_pedido AND acao='solicitar_cancelamento' AND estado IN ('pendente','enviado','incerto')) THEN RAISE EXCEPTION 'Cancelamento em andamento. Aguarde o resultado do iFood antes de receber.';END IF;
 IF ip.atendimento_id IS NULL OR ip.estado_ifood IN ('recebido','cancelado') THEN RAISE EXCEPTION 'Pedido indisponível para recebimento.';END IF;
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=e AND id=ip.atendimento_id AND origem='ifood' FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE id=p_chave AND empresa_id=e AND atendimento_id=a.id) THEN RETURN private.gastronomia_ifood_local(e,p_pedido);END IF;
 IF a.estado IN ('cancelado','finalizado') OR ip.a_cobrar_centavos<=0 OR p_valor IS DISTINCT FROM round(ip.a_cobrar_centavos::numeric/100,2) OR EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=e AND atendimento_id=a.id AND NOT estornado) THEN RAISE EXCEPTION 'Recebimento já registrado ou valor diferente do saldo presencial iFood.';END IF;
 IF p_forma NOT IN ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito') OR p_forma IS NULL THEN RAISE EXCEPTION 'Forma de recebimento inválida.';END IF;
 fee:=coalesce((ip.normalizado->>'taxas_offline')::numeric,0)/100;IF fee<0 OR fee>p_valor THEN RAISE EXCEPTION 'Confira as taxas presenciais do pedido.';END IF;
 cx:=private.caixa_exigir_aberto('GASTRONOMIA');
 INSERT INTO public.gastronomia_pagamentos(id,empresa_id,atendimento_id,caixa_id,forma,valor,criado_por,metadados) VALUES(p_chave,e,a.id,cx,p_forma,p_valor,auth.uid(),jsonb_build_object('ifood_pedido_id',p_pedido,'ifood_taxa_plataforma',fee,'confirmado_pelo_operador',true));
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,autor,detalhes) VALUES(e,a.id,'ifood_evento',auth.uid(),jsonb_build_object('acao','receber_presencial','valor',p_valor,'taxa_plataforma',fee,'pagamento_id',p_chave));
 PERFORM private.gastronomia_ifood_encerrar(e,p_pedido);
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN private.gastronomia_ifood_local(e,p_pedido);
END $function$

-- public.gastronomia_ifood_worker(p_acao text, p_empresa uuid, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_ifood_worker(p_acao text, p_empresa uuid DEFAULT NULL::uuid, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c private.gastronomia_ifood_config; x jsonb; p private.gastronomia_ifood_pedidos; ev private.gastronomia_ifood_eventos; out jsonb; cmd private.gastronomia_ifood_comandos;
BEGIN
 IF p_acao='listar' THEN RETURN (SELECT coalesce(jsonb_agg(empresa_id),'[]') FROM private.gastronomia_ifood_config WHERE habilitada AND ambiente='teste'); END IF;
 IF p_acao='cron_validar' THEN
  IF coalesce(p_dados->>'momento','') !~ '^[0-9]{10}$' THEN RETURN 'false'::jsonb; END IF;
  IF abs(extract(epoch FROM clock_timestamp())-(p_dados->>'momento')::bigint)>120 THEN RETURN 'false'::jsonb; END IF;
  RETURN to_jsonb(EXISTS(SELECT 1 FROM vault.decrypted_secrets WHERE name='gastronomia_ifood_cron' AND encode(extensions.hmac((p_dados->>'momento')||':'||(p_dados->>'corpo'),decrypted_secret,'sha256'),'hex')=p_dados->>'assinatura'));
 END IF;
 SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=p_empresa FOR UPDATE;
 IF c.credencial_id IS NULL OR c.merchant_id IS NULL THEN RAISE EXCEPTION 'Credenciais ou loja não configuradas.'; END IF;
 -- Liberação inicial somente para a empresa e loja de teste explicitamente autorizadas.
 IF c.ambiente<>'teste' OR c.empresa_id<>'773dfacb-c0e7-4bd9-8eb4-5208818b1848' OR c.merchant_id<>'9dc78f12-d874-4d66-a454-40268effa19d' THEN RAISE EXCEPTION 'Loja ainda não liberada para testes.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.empresas e JOIN public.empresa_modulos m ON m.empresa_id=e.id WHERE e.id=p_empresa AND e.status_conta='aprovado' AND NOT e.bloqueado AND m.modulo='gastronomia' AND m.ativo) THEN RAISE EXCEPTION 'Empresa ou módulo indisponível.'; END IF;
 IF p_acao='config' OR p_acao='reservar' THEN
  IF p_acao='reservar' THEN
   IF NOT c.habilitada OR c.proximo_poll>clock_timestamp() OR c.lease_ate>clock_timestamp() THEN RETURN NULL; END IF;
   UPDATE private.gastronomia_ifood_config SET lease_ate=clock_timestamp()+interval '90 seconds' WHERE empresa_id=p_empresa;
  END IF;
  RETURN jsonb_build_object('merchant_id',c.merchant_id,'habilitada',c.habilitada,'credenciais',(SELECT decrypted_secret::jsonb FROM vault.decrypted_secrets WHERE id=c.credencial_id),
   'vinculos',(SELECT coalesce(jsonb_agg(to_jsonb(v)),'[]') FROM private.gastronomia_ifood_vinculos v WHERE v.empresa_id=p_empresa));
 ELSIF p_acao='conectar' THEN
  UPDATE private.gastronomia_ifood_config SET habilitada=true,ultima_conexao=now(),ultimo_erro=NULL WHERE empresa_id=p_empresa;
 ELSIF p_acao='liberar' THEN
  UPDATE private.gastronomia_ifood_config SET lease_ate=NULL,ultimo_erro=p_dados->>'erro',
   proximo_poll=greatest(proximo_poll,clock_timestamp()+coalesce((p_dados->>'espera_ms')::numeric,0)*interval '1 millisecond') WHERE empresa_id=p_empresa;
 ELSIF p_acao='eventos' THEN
  IF NOT c.habilitada THEN RAISE EXCEPTION 'Conexão pausada.'; END IF;
  IF jsonb_typeof(p_dados->'eventos') IS DISTINCT FROM 'array' OR jsonb_array_length(p_dados->'eventos')>2000 THEN RAISE EXCEPTION 'Lote inválido.'; END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(p_dados->'eventos') LOOP
   IF (x->>'merchantId')::uuid IS DISTINCT FROM c.merchant_id THEN RAISE EXCEPTION 'Evento de outra loja.'; END IF;
   INSERT INTO private.gastronomia_ifood_eventos(empresa_id,merchant_id,evento_id,pedido_id,codigo,ocorrido_em,payload)
   VALUES(p_empresa,c.merchant_id,(x->>'id')::uuid,nullif(x->>'orderId','')::uuid,coalesce(x->>'fullCode',x->>'code'),(x->>'createdAt')::timestamptz,x) ON CONFLICT DO NOTHING;
  END LOOP;
  UPDATE private.gastronomia_ifood_config SET ultimo_poll=now(),ultimo_erro=NULL WHERE empresa_id=p_empresa;
 ELSIF p_acao='ack' THEN
  UPDATE private.gastronomia_ifood_eventos SET ack_em=now() WHERE empresa_id=p_empresa AND evento_id IN (SELECT value::text::uuid FROM jsonb_array_elements_text(p_dados->'ids'));
 ELSIF p_acao='revisar' THEN
  RETURN (SELECT coalesce(jsonb_agg(pedido_id),'[]') FROM (SELECT pedido_id FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_empresa AND atendimento_id IS NULL AND estado_ifood IN ('recebido','confirmado','em_preparo','pronto') AND jsonb_array_length(coalesce(normalizado->'avisos','[]'))>0 ORDER BY criado_em DESC LIMIT 5) z);
 ELSIF p_acao='acks_pendentes' THEN
  RETURN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',evento_id,'merchantId',merchant_id)),'[]') FROM (SELECT evento_id,merchant_id FROM private.gastronomia_ifood_eventos WHERE empresa_id=p_empresa AND ack_em IS NULL ORDER BY recebido_em LIMIT 2000) z);
 ELSIF p_acao='pendentes' THEN
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') FROM (SELECT evt_queue.*, (evt_queue.codigo IN ('ORDER_PATCHED','OPA') OR NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=p_empresa AND ip.merchant_id=evt_queue.merchant_id AND ip.pedido_id=evt_queue.pedido_id AND ip.normalizado<>'{}')) consultar_detalhe FROM private.gastronomia_ifood_eventos evt_queue WHERE empresa_id=p_empresa AND estado IN ('pendente','falha') AND tentativas<10 AND coalesce(proxima_tentativa,now())<=now() ORDER BY ocorrido_em,recebido_em LIMIT 30) z);
 ELSIF p_acao='pedido' THEN
  IF p_dados->>'evento_id' IS NOT NULL THEN PERFORM private.gastronomia_ifood_guardar_alteracao(p_empresa,(p_dados->>'evento_id')::uuid,p_dados->'normalizado');END IF;
  IF (p_dados#>>'{detalhe,merchant,id}')::uuid IS DISTINCT FROM c.merchant_id THEN RAISE EXCEPTION 'Pedido de outra loja.'; END IF;
  INSERT INTO private.gastronomia_ifood_pedidos(empresa_id,merchant_id,pedido_id,detalhe,normalizado,total_centavos,pago_online_centavos,a_cobrar_centavos)
  VALUES(p_empresa,c.merchant_id,(p_dados#>>'{detalhe,id}')::uuid,p_dados->'detalhe',p_dados->'normalizado',(p_dados#>>'{normalizado,total}')::bigint,(p_dados#>>'{normalizado,pago_online}')::bigint,(p_dados#>>'{normalizado,a_cobrar}')::bigint)
  ON CONFLICT(empresa_id,merchant_id,pedido_id) DO UPDATE SET detalhe=excluded.detalhe,normalizado=CASE WHEN gastronomia_ifood_pedidos.atendimento_id IS NULL THEN excluded.normalizado ELSE gastronomia_ifood_pedidos.normalizado END,atualizado_em=now();
 ELSIF p_acao='processar' THEN
  SELECT * INTO ev FROM private.gastronomia_ifood_eventos WHERE empresa_id=p_empresa AND evento_id=(p_dados->>'evento_id')::uuid FOR UPDATE;
  IF ev.estado='processado' THEN RETURN '{}'::jsonb; END IF;
  PERFORM private.gastronomia_ifood_evento(p_empresa,ev.evento_id);
  UPDATE private.gastronomia_ifood_eventos SET estado='processado',erro=NULL WHERE empresa_id=p_empresa AND evento_id=ev.evento_id;
 ELSIF p_acao='falha_evento' THEN
  UPDATE private.gastronomia_ifood_eventos SET estado='falha',erro=left(p_dados->>'erro',300),tentativas=tentativas+1,proxima_tentativa=now()+least(300,power(2,tentativas+1))*interval '1 second' WHERE empresa_id=p_empresa AND evento_id=(p_dados->>'evento_id')::uuid;
 ELSIF p_acao='comandos' THEN
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') FROM (SELECT * FROM private.gastronomia_ifood_comandos WHERE empresa_id=p_empresa AND estado='pendente' ORDER BY criado_em LIMIT 10) z);
 ELSIF p_acao='reservar_comando' THEN
  UPDATE private.gastronomia_ifood_comandos cmd_pendente SET estado='falha',erro='Pedido alterado pelo iFood: concilie os valores antes de prosseguir.' WHERE cmd_pendente.empresa_id=p_empresa AND cmd_pendente.id=(p_dados->>'id')::uuid AND cmd_pendente.estado='pendente' AND cmd_pendente.acao IN ('confirmar','preparar','pronto','despachar') AND EXISTS(SELECT 1 FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=p_empresa AND ip.pedido_id=cmd_pendente.pedido_id AND coalesce((ip.alteracao->>'requer_conciliacao')::boolean,false));
  UPDATE private.gastronomia_ifood_comandos q SET estado='falha',erro='Cancelamento em andamento. Aguarde o resultado do iFood.' WHERE q.empresa_id=p_empresa AND q.id=(p_dados->>'id')::uuid AND q.estado='pendente' AND q.acao IN ('confirmar','preparar','pronto','despachar') AND EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos c2 WHERE c2.empresa_id=p_empresa AND c2.pedido_id=q.pedido_id AND c2.acao='solicitar_cancelamento' AND c2.estado IN ('pendente','enviado','incerto'));
  UPDATE private.gastronomia_ifood_comandos q SET estado='falha',erro='Negociação expirada ou já resolvida pelo iFood.' WHERE q.empresa_id=p_empresa AND q.id=(p_dados->>'id')::uuid AND q.estado='pendente' AND q.acao IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') AND NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=p_empresa AND ip.pedido_id=q.pedido_id AND ip.negociacao->>'disputeId'=q.payload->>'disputeId' AND ip.negociacao->>'status' IS NULL AND (ip.negociacao->>'expiresAt')::timestamptz>clock_timestamp());
  IF NOT c.habilitada THEN RETURN NULL; END IF;
  UPDATE private.gastronomia_ifood_comandos SET estado='incerto',tentativas=tentativas+1 WHERE empresa_id=p_empresa AND id=(p_dados->>'id')::uuid AND estado='pendente' AND NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_pedidos pedido_cmd WHERE pedido_cmd.empresa_id=p_empresa AND pedido_cmd.pedido_id=gastronomia_ifood_comandos.pedido_id AND pedido_cmd.estado_ifood IN ('cancelado','concluido') AND gastronomia_ifood_comandos.acao NOT IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao')) RETURNING * INTO cmd;
  RETURN CASE WHEN cmd.id IS NULL THEN NULL ELSE to_jsonb(cmd) END;
 ELSIF p_acao='resultado_comando' THEN
  UPDATE private.gastronomia_ifood_comandos SET estado=p_dados->>'estado',erro=left(p_dados->>'erro',500),status_http=nullif((p_dados->>'status_http')::integer,0),enviado_em=CASE WHEN p_dados->>'estado'='enviado' THEN clock_timestamp() ELSE enviado_em END,motivos_consultados_em=coalesce((p_dados->>'motivos_consultados_em')::timestamptz,motivos_consultados_em) WHERE empresa_id=p_empresa AND id=(p_dados->>'id')::uuid AND estado='incerto' AND p_dados->>'estado' IN ('enviado','incerto','falha');
 ELSIF p_acao='conciliar_alteracoes' THEN
  FOR p IN SELECT * FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_empresa AND alteracao->>'solicitada'='true' ORDER BY atualizado_em LIMIT 5 LOOP
   BEGIN PERFORM private.gastronomia_ifood_conciliar(p_empresa,p.pedido_id);
   EXCEPTION WHEN OTHERS THEN UPDATE private.gastronomia_ifood_pedidos SET alteracao=alteracao||jsonb_build_object('solicitada',false,'erro',left(SQLERRM,400)) WHERE empresa_id=p_empresa AND pedido_id=p.pedido_id;END;
  END LOOP;
 ELSIF p_acao='agendados' THEN
  FOR p IN SELECT * FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_empresa AND estado_ifood IN ('confirmado','em_preparo','pronto') AND atendimento_id IS NULL AND normalizado<>'{}' AND coalesce((normalizado->>'inicio_preparo')::timestamptz,now())<=now() LOOP
   BEGIN PERFORM private.gastronomia_ifood_importar(p_empresa,p.pedido_id); EXCEPTION WHEN OTHERS THEN UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo=left(SQLERRM,300) WHERE empresa_id=p_empresa AND pedido_id=p.pedido_id; END;
  END LOOP;
 ELSE RAISE EXCEPTION 'Operação interna iFood inválida.'; END IF;
 RETURN jsonb_build_object('ok',true);
END $function$

-- public.gastronomia_pedidos_data(p_data date, p_empresa uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_pedidos_data(p_data date DEFAULT ((now() AT TIME ZONE 'America/Sao_Paulo'::text))::date, p_empresa uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_visualizar');inicio timestamptz;fim timestamptz;atds jsonb;inbox jsonb;
BEGIN
 IF p_empresa IS DISTINCT FROM e OR p_data IS NULL THEN RAISE EXCEPTION 'Empresa ou data inválida.' USING ERRCODE='42501';END IF;
 inicio:=p_data::timestamp AT TIME ZONE 'America/Sao_Paulo';fim:=(p_data+1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
 atds:=(SELECT coalesce(jsonb_agg(z.doc ORDER BY z.criado_em DESC),'[]') FROM (SELECT a.criado_em,to_jsonb(a)||jsonb_build_object('total',private.gastronomia_total(a.id,e),'itens',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',i.id,'produto_id',i.produto_id,'quantidade',i.quantidade,'cancelado',i.cancelado,'snapshot',i.snapshot) ORDER BY i.criado_em),'[]') FROM public.gastronomia_itens i WHERE i.empresa_id=e AND i.atendimento_id=a.id)) doc FROM public.gastronomia_atendimentos a WHERE a.empresa_id=e AND a.tipo<>'mesa' AND a.criado_em>=inicio AND a.criado_em<fim ORDER BY a.criado_em DESC LIMIT 1000) z);
 inbox:=jsonb_build_object('empresa_id',e,'conectado',coalesce((SELECT habilitada FROM private.gastronomia_ifood_config WHERE empresa_id=e),false),'falhas','[]'::jsonb,'pedidos',CASE WHEN private.perm('gastronomia_pedidos') THEN
 (SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.criado_em DESC),'[]') FROM (SELECT ip.pedido_id,ip.atendimento_id,ip.estado_ifood,ip.normalizado,ip.alteracao,private.gastronomia_ifood_cancelamento(e,ip.pedido_id) cancelamento,ip.logistica,private.gastronomia_ifood_dados(ip.detalhe) informacoes,private.gastronomia_ifood_local(e,ip.pedido_id) "local",ip.revisao_motivo,ip.negociacao,ip.criado_em,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('acao',ic.acao,'estado',ic.estado,'erro',ic.erro,'status_http',ic.status_http,'payload',jsonb_build_object('disputeId',ic.payload->>'disputeId'))),'[]') FROM private.gastronomia_ifood_comandos ic WHERE ic.empresa_id=e AND ic.pedido_id=ip.pedido_id) comandos
 FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=e AND ip.criado_em>=inicio AND ip.criado_em<fim ORDER BY ip.criado_em DESC LIMIT 1000) z) ELSE '[]'::jsonb END);
 RETURN jsonb_build_object('empresa_id',e,'data',p_data,'atendimentos',atds,'ifood',inbox,'limite',1000,'total',(SELECT count(*) FROM public.gastronomia_atendimentos a WHERE a.empresa_id=e AND a.tipo<>'mesa' AND a.criado_em>=inicio AND a.criado_em<fim)+(SELECT count(*) FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=e AND ip.criado_em>=inicio AND ip.criado_em<fim AND ip.atendimento_id IS NULL));
END $function$

-- public.gastronomia_produto_salvar(p_id uuid, p_produto_id uuid, p_tipo text, p_destino_operacional text, p_ativo_cardapio boolean, p_componentes jsonb, p_grupos jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_produto_salvar(p_id uuid, p_produto_id uuid, p_tipo text, p_destino_operacional text, p_ativo_cardapio boolean, p_componentes jsonb DEFAULT NULL::jsonb, p_grupos jsonb DEFAULT NULL::jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa    uuid := private.exigir_empresa_ativa();
  v_id         uuid;
  v_tipo       text := lower(btrim(coalesce(p_tipo, '')));
  v_destino    text := lower(btrim(coalesce(p_destino_operacional, '')));
  v_invalido   boolean;
  v_grupo      record;
  v_grupo_id   uuid;
  v_componentes_isolados jsonb; v_grupos_isolados jsonb; v_opcoes_isoladas jsonb;
begin
  if not private.empresa_tem_modulo('gastronomia') then
    raise exception 'Este recurso exige o módulo Gastronomia ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('gastronomia_configurar') then
    raise exception 'Você não tem permissão para configurar o cardápio do bar.' using errcode = '42501';
  end if;

  PERFORM 1 FROM public.gastronomia_configuracoes cfg WHERE cfg.empresa_id=v_empresa FOR UPDATE;
  PERFORM pg_advisory_xact_lock(hashtextextended(v_empresa::text||':gastronomia:composicao:'||p_produto_id::text,0));
  if v_tipo not in ('simples', 'composto') then
    raise exception 'Tipo de item do cardápio inválido.';
  end if;
  if p_produto_id is null or not exists (
       select 1 from public.produtos pr where pr.id = p_produto_id and pr.empresa_id = v_empresa
     ) then
    raise exception 'Produto do catálogo não encontrado.';
  end if;

  -- CORREÇÃO (revisão de segurança pré-produção): com o auto-provisionamento desta mesma migration
  -- (seção 6), TODO produto já nasce com uma linha em bar_produtos (tipo simples, sem_destino) — ou
  -- seja, ao contrário da Migration 016, quando o dono clica em "+ Criar produto composto" e escolhe
  -- um produto do catálogo, quase sempre JÁ existe uma linha bar_produtos para aquele produto_id
  -- (a auto-provisionada). O frontend, ao criar, sempre manda p_id = null (não sabe o id da linha
  -- auto-provisionada). Sem este ajuste, o bloco abaixo bloquearia TODA criação de composto com a
  -- mensagem "Este produto já está cadastrado no cardápio do bar" (e, se não bloqueasse, o INSERT
  -- mais abaixo ainda falharia por violar bar_produtos_empresa_produto_key, o unique(empresa_id,
  -- produto_id) da Migration 016). A correção resolve isto de forma transparente: se p_id não foi
  -- informado mas já existe uma linha para este produto_id (o caso normal, pós auto-provisionamento),
  -- passamos a EDITAR essa linha existente em vez de tentar inserir uma segunda — exatamente o que o
  -- dono espera ("converter este produto em composto"), sem exigir que o frontend descubra o id da
  -- linha auto-provisionada antes de chamar esta função.
  if p_id is null then
    select bp.id into p_id from private.gastronomia_produtos_operacionais bp
     where bp.empresa_id = v_empresa and bp.produto_id = p_produto_id;
  end if;

  if exists (
       select 1 from private.gastronomia_produtos_operacionais bp
        where bp.empresa_id = v_empresa and bp.produto_id = p_produto_id and bp.id <> coalesce(p_id, '00000000-0000-0000-0000-000000000000'::uuid)
     ) then
    raise exception 'Este produto já está cadastrado no cardápio do bar.';
  end if;

  if v_tipo = 'simples' then
    -- Item simples: destino é o que o dono escolheu (tela "Destino dos Produtos", individual ou
    -- em lote — ver bar_produtos_definir_destino_em_lote).
    if v_destino not in ('bar', 'cozinha', 'sem_destino') then
      raise exception 'Destino operacional inválido.';
    end if;
    if p_componentes is not null or p_grupos is not null then
      raise exception 'Um item simples não pode ter componentes nem grupos de escolha.';
    end if;
  else
    -- Item composto: destino NUNCA é fixo aqui (requisito #6) — é sempre determinado pelos
    -- produtos físicos efetivamente escolhidos no lançamento do pedido (ver bar_pedido_enviar).
    -- p_destino_operacional é ignorado de propósito para composto.
    v_destino := 'sem_destino';
    if (p_componentes is not null) = (p_grupos is not null) then
      raise exception 'Um item composto precisa de componentes (modelo antigo) OU de grupos de escolha (modelo novo) — nunca os dois, nem nenhum.';
    end if;

    if p_componentes is not null then
      -- Modelo antigo (Migration 016) — mantido tal e qual, só para edição de itens já existentes.
      if jsonb_typeof(p_componentes) <> 'array' or jsonb_array_length(p_componentes) = 0 then
        raise exception 'Um item composto precisa de pelo menos um componente.';
      end if;
      if jsonb_array_length(p_componentes) > 100 then
        raise exception 'Componentes demais em um único item (máximo 100).';
      end if;
      begin
        select exists (
          select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
           where x.componente_produto_id is null or x.quantidade is null or x.quantidade <= 0
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Componente inválido (produto e quantidade maior que zero são obrigatórios).';
      end if;
      if exists (
           select componente_produto_id
             from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            group by componente_produto_id having count(*) > 1
         ) then
        raise exception 'Um componente não pode aparecer duas vezes na mesma lista.';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            where x.componente_produto_id = p_produto_id
         ) then
        raise exception 'Um item composto não pode ter a si mesmo como componente.';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            where not exists (select 1 from public.produtos pr where pr.id = x.componente_produto_id and pr.empresa_id = v_empresa)
         ) then
        raise exception 'Um ou mais componentes não correspondem a produtos do catálogo desta empresa.';
      end if;
      -- CORREÇÃO (revisão de segurança pré-produção): um componente precisa ser sempre um produto
      -- FÍSICO (requisito #1/#3 — "produtos físicos já cadastrados"), nunca outro item composto. Sem
      -- esta checagem seria possível aninhar um composto dentro de outro (ex.: usar "Jantinha" como
      -- componente do "Combo Família"); o backend trataria esse componente como se fosse um produto
      -- de estoque simples e daria baixa direta em produtos.quantidade_estoque do composto aninhado
      -- (que normalmente não é controlado como estoque), em vez de expandir recursivamente a receita
      -- dele — corrompendo silenciosamente o estoque e os dois relatórios.
      if exists (
           select 1 from jsonb_to_recordset(p_componentes) as x(componente_produto_id uuid, quantidade numeric, baixar_estoque boolean, ordem integer)
            join private.gastronomia_produtos_operacionais bp2 on bp2.produto_id = x.componente_produto_id and bp2.empresa_id = v_empresa
           where bp2.tipo = 'composto'
         ) then
        raise exception 'Um componente precisa ser um produto físico simples — um item composto (ex.: outra Jantinha ou Combo) não pode ser componente de outro composto.';
      end if;
    else
      -- Modelo novo (requisito #5): p_grupos = array de
      --   { "nome": text, "quantidade_escolhas": int, "ordem": int,
      --     "opcoes": [ { "produto_id": uuid, "ordem": int }, ... ] }
      if jsonb_typeof(p_grupos) <> 'array' or jsonb_array_length(p_grupos) = 0 then
        raise exception 'Um produto composto precisa de pelo menos um grupo de escolha (ex.: "Escolha o espeto").';
      end if;
      if jsonb_array_length(p_grupos) > 20 then
        raise exception 'Grupos de escolha demais em um único produto composto (máximo 20).';
      end if;
      begin
        select exists (
          select 1 from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
           where g.nome is null or length(btrim(g.nome)) = 0
              or g.opcoes is null or jsonb_typeof(g.opcoes) <> 'array' or jsonb_array_length(g.opcoes) = 0
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Grupo de escolha inválido (nome e ao menos uma opção são obrigatórios).';
      end if;
      if exists (
           select 1 from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
            where coalesce(g.quantidade_escolhas, 1) < 1 or coalesce(g.quantidade_escolhas, 1) > jsonb_array_length(g.opcoes)
         ) then
        raise exception 'A quantidade de escolhas de um grupo não pode ser menor que 1 nem maior que o número de opções cadastradas nele.';
      end if;
      begin
        select exists (
          select 1
            from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
            cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
           where op.produto_id is null
              or op.produto_id = p_produto_id
              or not exists (select 1 from public.produtos pr where pr.id = op.produto_id and pr.empresa_id = v_empresa)
        ) into v_invalido;
      exception when others then
        v_invalido := true;
      end;
      if v_invalido then
        raise exception 'Uma ou mais opções de grupo são inválidas, não correspondem a produtos do catálogo desta empresa, ou referenciam o próprio produto composto.';
      end if;
      -- CORREÇÃO (revisão de segurança pré-produção): mesma proteção do modelo antigo de componentes,
      -- aplicada às opções de um grupo — uma opção precisa ser sempre um produto FÍSICO, nunca outro
      -- item composto (evita compostos aninhados e a corrupção de estoque/relatórios descrita acima).
      if exists (
           select 1
             from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
             cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
             join private.gastronomia_produtos_operacionais bp2 on bp2.produto_id = op.produto_id and bp2.empresa_id = v_empresa
            where bp2.tipo = 'composto'
         ) then
        raise exception 'Uma opção de grupo precisa ser um produto físico simples — um item composto (ex.: outra Jantinha ou Combo) não pode ser opção de escolha de outro composto.';
      end if;
      if exists (
           select 1
             from jsonb_to_recordset(p_grupos) as g(nome text, quantidade_escolhas integer, ordem integer, opcoes jsonb)
             cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid, ordem integer)
            group by g.nome, op.produto_id
           having count(*) > 1
         ) then
        raise exception 'Uma opção não pode aparecer duas vezes no mesmo grupo.';
      end if;
    end if;
  end if;

  if v_tipo = 'composto' then   -- [046:bar_produto_salvar]
    perform private.produtos_exigir_ativos(v_empresa, (
      select array_agg(z.pid) from (
        select x.componente_produto_id as pid
          from jsonb_to_recordset(coalesce(p_componentes, '[]'::jsonb)) as x(componente_produto_id uuid)
        union all
        select op.produto_id
          from jsonb_to_recordset(coalesce(p_grupos, '[]'::jsonb)) as g(opcoes jsonb)
          cross join lateral jsonb_to_recordset(g.opcoes) as op(produto_id uuid)) z));
  end if;
  -- Grava somente a receita da Gastronomia; os registros do Bar não são alterados.
  SELECT b.id INTO v_id FROM public.bar_produtos b WHERE b.empresa_id=v_empresa AND b.produto_id=p_produto_id AND b.id=p_id;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Produto-base da operação não encontrado. Atualize o cadastro antes de salvar.'; END IF;
  IF v_tipo='composto' AND (SELECT b.tipo FROM private.gastronomia_produtos_operacionais b WHERE b.empresa_id=v_empresa AND b.id=v_id)='simples'
   AND (EXISTS(SELECT 1 FROM private.gastronomia_componentes_operacionais c WHERE c.empresa_id=v_empresa AND c.componente_produto_id=p_produto_id)
   OR EXISTS(SELECT 1 FROM private.gastronomia_opcoes_operacionais o WHERE o.empresa_id=v_empresa AND o.produto_id=p_produto_id)) THEN
   RAISE EXCEPTION 'Produto já utilizado como componente de outra receita da Gastronomia. Não criar composição aninhada.';
  END IF;
  v_componentes_isolados:='[]'::jsonb;v_grupos_isolados:='[]'::jsonb;
  IF v_tipo='composto' AND p_componentes IS NOT NULL THEN
   SELECT coalesce(jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'componente_produto_id',x.componente_produto_id,'quantidade',x.quantidade,'baixar_estoque',coalesce(x.baixar_estoque,true),'ordem',coalesce(x.ordem,0)) ORDER BY coalesce(x.ordem,0)),'[]') INTO v_componentes_isolados
   FROM jsonb_to_recordset(p_componentes) x(componente_produto_id uuid,quantidade numeric,baixar_estoque boolean,ordem integer);
  ELSIF v_tipo='composto' AND p_grupos IS NOT NULL THEN
   FOR v_grupo IN SELECT g.nome,coalesce(g.quantidade_escolhas,1) quantidade_escolhas,coalesce(g.ordem,0) ordem,g.opcoes FROM jsonb_to_recordset(p_grupos) g(nome text,quantidade_escolhas integer,ordem integer,opcoes jsonb) ORDER BY coalesce(g.ordem,0) LOOP
    -- Conserva a identidade lógica do grupo para manter suas regras no Cardápio.
    SELECT g.id INTO v_grupo_id FROM private.gastronomia_grupos_operacionais g
     WHERE g.empresa_id=v_empresa AND g.bar_produto_id=v_id AND g.ordem=v_grupo.ordem
     ORDER BY (g.nome=btrim(v_grupo.nome)) DESC,g.id LIMIT 1;
    v_grupo_id:=coalesce(v_grupo_id,gen_random_uuid());
    SELECT coalesce(jsonb_agg(jsonb_build_object('id',gen_random_uuid(),'produto_id',o.produto_id,'ordem',coalesce(o.ordem,0)) ORDER BY coalesce(o.ordem,0)),'[]') INTO v_opcoes_isoladas FROM jsonb_to_recordset(v_grupo.opcoes) o(produto_id uuid,ordem integer);
    v_grupos_isolados:=v_grupos_isolados||jsonb_build_array(jsonb_build_object('id',v_grupo_id,'nome',btrim(v_grupo.nome),'quantidade_escolhas',v_grupo.quantidade_escolhas,'ordem',v_grupo.ordem,'opcoes',v_opcoes_isoladas));
   END LOOP;
  END IF;
  INSERT INTO private.gastronomia_composicoes(empresa_id,modulo,produto_id,tipo,destino_operacional,ativo_cardapio,componentes,grupos,atualizado_por)
  VALUES(v_empresa,'gastronomia',p_produto_id,v_tipo,v_destino,coalesce(p_ativo_cardapio,true),v_componentes_isolados,v_grupos_isolados,auth.uid())
  ON CONFLICT(empresa_id,modulo,produto_id) DO UPDATE SET tipo=excluded.tipo,destino_operacional=excluded.destino_operacional,ativo_cardapio=excluded.ativo_cardapio,componentes=excluded.componentes,grupos=excluded.grupos,atualizado_em=now(),atualizado_por=auth.uid();

  return v_id;
end;
$function$

-- public.gastronomia_rpc(p_acao text, p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_rpc(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_visualizar'); a public.gastronomia_atendimentos; item public.gastronomia_itens; pg public.gastronomia_pagamentos; req private.gastronomia_requisicoes; autorizacao private.florest_autorizacoes; alvo uuid; resultado jsonb; resolvido jsonb; x jsonb; y jsonb; setores text[]; setor text; iid uuid; cx uuid; n bigint; r record; total numeric; pago numeric; soma numeric; motivo text; permissao text; dados jsonb:=coalesce(p_dados,'{}'); cfg public.gastronomia_configuracoes; novo text;
BEGIN
 IF p_acao='produtos_buscar' THEN
  PERFORM private.gastronomia_exigir('gastronomia_pedidos');
  novo:=nullif(btrim(left(coalesce(dados->>'busca',''),80)),'');
  IF novo IS NULL THEN RETURN jsonb_build_object('itens','[]'::jsonb); END IF;
  -- Mesma semântica de pesquisa do PDV, sem exigir/licenciar o PDV a um operador Gastronomia.
  setor:=CASE WHEN length(novo)=1 THEN '' ELSE '%' END||replace(replace(replace(novo,'\','\\'),'%','\%'),'_','\_')||'%';
  RETURN jsonb_build_object('itens',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.exato DESC NULLS LAST,z.nome,z.id),'[]') FROM (SELECT p.id,p.nome,p.codigo,p.gtin,p.referencia,p.preco_venda,bp.id bar_produto_id,coalesce(p.codigo=novo OR p.gtin=novo OR p.referencia=novo,false) exato FROM public.produtos p JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=p.id AND bp.empresa_id=e WHERE p.empresa_id=e AND p.ativo AND bp.ativo_cardapio AND (p.nome ILIKE setor OR (length(novo)>1 AND (p.codigo ILIKE setor OR p.gtin ILIKE setor OR p.referencia ILIKE setor)) OR p.codigo=novo OR p.gtin=novo OR p.referencia=novo) ORDER BY (p.codigo=novo OR p.gtin=novo OR p.referencia=novo) DESC NULLS LAST,p.nome,p.id LIMIT 30) z));
 END IF;
 IF p_acao='mesa_consultar' THEN
  SELECT * INTO r FROM public.gastronomia_mesas WHERE empresa_id=e AND id=(dados->>'mesa_id')::uuid AND ativa;
  IF NOT FOUND THEN RAISE EXCEPTION 'Mesa não encontrada.' USING ERRCODE='42501'; END IF;
  SELECT g.id INTO alvo FROM public.gastronomia_atendimentos g WHERE g.empresa_id=e AND g.mesa_id=r.id AND g.estado='aberto';
  RETURN jsonb_build_object('mesa',to_jsonb(r),'atendimento',CASE WHEN alvo IS NOT NULL THEN public.gastronomia_rpc('atendimento_detalhe',jsonb_build_object('id',alvo))#>'{atendimentos,0}' ELSE NULL END);
 END IF;


 IF p_acao='caixa_detalhe' THEN
  PERFORM private.gastronomia_exigir('gastronomia_caixa');
  SELECT id INTO cx FROM public.caixas WHERE id=(dados->>'id')::uuid AND empresa_id=e AND tipo_caixa='GASTRONOMIA';
  IF cx IS NULL THEN RAISE EXCEPTION 'Caixa não encontrado.' USING ERRCODE='42501'; END IF;
  RETURN jsonb_build_object('caixa',(SELECT private.caixa_json(c) FROM public.caixas c WHERE c.id=cx AND c.empresa_id=e),'resumo',(SELECT private.gastronomia_caixa_calcular(c) FROM public.caixas c WHERE c.id=cx AND c.empresa_id=e),'movimentos',(SELECT coalesce(jsonb_agg(to_jsonb(p)||jsonb_build_object('canal',atd.tipo,'numero',atd.numero,'origem',atd.origem,'cliente_nome',atd.cliente_nome,'situacao_atendimento',atd.estado,'total_atendimento',private.gastronomia_total(atd.id,e),'mesa_numero',(SELECT numero FROM public.gastronomia_mesas WHERE id=atd.mesa_id AND empresa_id=e),'numero_venda',(SELECT numero_venda FROM public.vendas WHERE id=atd.venda_id AND empresa_id=e)) ORDER BY p.criado_em),'[]') FROM public.gastronomia_pagamentos p JOIN public.gastronomia_atendimentos atd ON atd.id=p.atendimento_id AND atd.empresa_id=e WHERE p.empresa_id=e AND p.caixa_id=cx));
 END IF;
 IF p_acao IN ('contexto','atendimento_detalhe') THEN
  RETURN jsonb_build_object('mesa_operacao_versao','mesas_20261025_v1','cardapio_versao','cardapio_20261025_v1','interface_versao','gastronomia_20261024_percentual_v1','empresa_id',e,'taxas',CASE WHEN private.perm('gastronomia_caixa') THEN public.taxas_pagamento_obter() ELSE NULL END,'permissoes',(SELECT jsonb_agg(p) FROM unnest(ARRAY['gastronomia_visualizar','gastronomia_mesas','gastronomia_pedidos','gastronomia_producao','gastronomia_expedicao','gastronomia_caixa','gastronomia_configurar','gastronomia_cancelar','gastronomia_estornar']) p WHERE private.perm(p)),
   'configuracao',(SELECT to_jsonb(c) FROM public.gastronomia_configuracoes c WHERE c.empresa_id=e),
   'mesas',(SELECT coalesce(jsonb_agg(to_jsonb(m) ORDER BY m.numero),'[]') FROM public.gastronomia_mesas m WHERE m.empresa_id=e AND m.ativa),
   'catalogo',CASE WHEN NOT coalesce((dados->>'sem_catalogo')::boolean,false) AND (private.perm('gastronomia_pedidos') OR private.perm('gastronomia_configurar')) THEN (SELECT coalesce(jsonb_agg((to_jsonb(p)-'quantidade_estoque'-'estoque_minimo'-'preco_custo')||jsonb_build_object('bar_produto_id',bp.id,'tipo',bp.tipo,'destino',bp.destino_operacional,'ativo_cardapio',bp.ativo_cardapio,'componentes',(SELECT coalesce(jsonb_agg(to_jsonb(c)),'[]') FROM private.gastronomia_componentes_operacionais c WHERE c.bar_produto_id=bp.id AND c.empresa_id=e),'grupos',(SELECT coalesce(jsonb_agg(to_jsonb(g)||jsonb_build_object('opcoes',(SELECT jsonb_agg(to_jsonb(o)||jsonb_build_object('nome',pr.nome,'disponivel',pr.ativo AND (pr.quantidade_estoque>0 OR coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false)))) FROM private.gastronomia_opcoes_operacionais o JOIN public.produtos pr ON pr.id=o.produto_id AND pr.empresa_id=e WHERE o.grupo_id=g.id AND o.empresa_id=e))),'[]') FROM private.gastronomia_grupos_operacionais g WHERE g.bar_produto_id=bp.id AND g.empresa_id=e)) ORDER BY p.nome),'[]') FROM public.produtos p LEFT JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=p.id AND bp.empresa_id=e WHERE p.empresa_id=e AND p.ativo) ELSE '[]'::jsonb END,
   'atendimentos',(SELECT coalesce(jsonb_agg(z.doc ORDER BY z.criado_em DESC),'[]') FROM (SELECT a1.criado_em,to_jsonb(a1)||jsonb_build_object('financeiro',private.gastronomia_financeiro_detalhe(a1.id,e),'numero_venda',(SELECT numero_venda FROM public.vendas WHERE id=a1.venda_id AND empresa_id=e),'impressao',private.gastronomia_impressao_estado(a1.id,e),'mesa_numero',(SELECT numero FROM public.gastronomia_mesas WHERE id=a1.mesa_id AND empresa_id=e),'total',private.gastronomia_total(a1.id,e),'pago',private.gastronomia_pago(a1.id,e),'itens',(SELECT coalesce(jsonb_agg(to_jsonb(i)||jsonb_build_object('autor_nome',(SELECT pf.nome FROM public.perfis pf WHERE pf.id=i.criado_por AND pf.empresa_id=e),'preparo',(SELECT coalesce(jsonb_agg(to_jsonb(pr)),'[]') FROM public.gastronomia_preparo pr WHERE pr.item_id=i.id AND pr.empresa_id=e)) ORDER BY i.criado_em),'[]') FROM public.gastronomia_itens i WHERE i.atendimento_id=a1.id AND i.empresa_id=e),'pagamentos',CASE WHEN private.perm('gastronomia_caixa') OR private.perm('gastronomia_estornar') THEN (SELECT coalesce(jsonb_agg(to_jsonb(p)),'[]') FROM public.gastronomia_pagamentos p WHERE p.atendimento_id=a1.id AND p.empresa_id=e) ELSE '[]'::jsonb END) doc FROM public.gastronomia_atendimentos a1 WHERE a1.empresa_id=e AND (p_acao='contexto' OR a1.id=(dados->>'id')::uuid) ORDER BY (a1.estado='aberto') DESC,a1.criado_em DESC LIMIT 500) z));
 END IF;
 permissao:=CASE p_acao WHEN 'mesa_lancar' THEN 'gastronomia_mesas' WHEN 'mesa_transferir' THEN CASE WHEN private.perm('gastronomia_mesas') THEN 'gastronomia_mesas' ELSE 'gastronomia_caixa' END WHEN 'mesa_relatorio' THEN CASE WHEN private.perm('gastronomia_mesas') THEN 'gastronomia_mesas' ELSE 'gastronomia_caixa' END WHEN 'configurar' THEN 'gastronomia_configurar' WHEN 'foto' THEN 'gastronomia_configurar' WHEN 'criar' THEN CASE WHEN dados->>'tipo'='mesa' THEN 'gastronomia_mesas' ELSE 'gastronomia_pedidos' END WHEN 'adicionar' THEN 'gastronomia_pedidos' WHEN 'preparo' THEN 'gastronomia_producao' WHEN 'expedicao' THEN 'gastronomia_expedicao' WHEN 'receber' THEN 'gastronomia_caixa' WHEN 'ajustar' THEN 'gastronomia_caixa' WHEN 'finalizar' THEN 'gastronomia_caixa' WHEN 'cancelar_item' THEN 'gastronomia_cancelar' WHEN 'cancelar' THEN 'gastronomia_cancelar' WHEN 'estornar' THEN 'gastronomia_estornar' WHEN 'reimprimir' THEN 'gastronomia_pedidos' WHEN 'editar' THEN 'gastronomia_pedidos' WHEN 'corrigir_item' THEN 'gastronomia_cancelar' WHEN 'pronto' THEN 'gastronomia_producao' ELSE NULL END;
 IF permissao IS NULL THEN RAISE EXCEPTION 'Ação inválida.'; END IF;
 PERFORM private.gastronomia_exigir(permissao);
 IF p_chave IS NULL THEN RAISE EXCEPTION 'Identificador da operação obrigatório.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia:'||p_chave,0));
 SELECT * INTO req FROM private.gastronomia_requisicoes WHERE empresa_id=e AND chave=p_chave;
 IF FOUND THEN IF req.acao<>p_acao OR req.dados<>dados THEN RAISE EXCEPTION 'Identificador já usado com outro conteúdo.'; END IF; RETURN req.resultado; END IF;
 IF p_acao='mesa_lancar' THEN
  SELECT * INTO r FROM public.gastronomia_mesas WHERE empresa_id=e AND id=(dados->>'mesa_id')::uuid AND ativa FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Mesa não encontrada.' USING ERRCODE='42501'; END IF;
  IF NOT pg_try_advisory_xact_lock(hashtextextended(e::text||':gastronomia:mesa:'||r.id,0)) THEN RAISE EXCEPTION 'Mesa sendo alterada por outro terminal. Atualize e confira.' USING ERRCODE='40001'; END IF;
  IF EXISTS(SELECT 1 FROM public.gastronomia_atendimentos g WHERE g.empresa_id=e AND g.mesa_id=r.id AND g.estado='aberto') THEN RAISE EXCEPTION 'A mesa foi aberta em outro terminal. Reabra a conta existente antes de lançar.' USING ERRCODE='40001'; END IF;
  x:=public.gastronomia_rpc('criar',jsonb_build_object('tipo','mesa','mesa_id',r.id),md5(p_chave::text||':criar')::uuid);
  resultado:=public.gastronomia_rpc('adicionar',jsonb_build_object('id',x->>'id','versao',x->'versao','itens',dados->'itens'),md5(p_chave::text||':adicionar')::uuid);
  alvo:=(resultado->>'id')::uuid;
 ELSIF p_acao='foto' THEN
  IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE id=(dados->>'produto_id')::uuid AND empresa_id=e AND ativo) THEN RAISE EXCEPTION 'Produto não encontrado.' USING ERRCODE='42501'; END IF;
  novo:=coalesce(dados->>'url','');
  IF length(novo)>2000 OR (novo<>'' AND novo !~ '^https://[^[:space:]]+$') THEN RAISE EXCEPTION 'Informe uma URL HTTPS válida para a foto.'; END IF;
  INSERT INTO public.gastronomia_configuracoes(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
  UPDATE public.gastronomia_configuracoes SET opcoes=jsonb_set(opcoes,'{fotos}',coalesce(opcoes->'fotos','{}')||jsonb_build_object(dados->>'produto_id',novo)) WHERE empresa_id=e;
  resultado:=jsonb_build_object('produto_id',dados->>'produto_id');
 ELSIF p_acao='configurar' THEN
  n:=(dados->>'mesas')::integer;
  IF n IS NULL OR n<0 OR n>500 OR coalesce((dados->>'taxa_entrega')::numeric,0)<0 THEN RAISE EXCEPTION 'Configuração inválida.'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia:config',0));
  IF EXISTS(SELECT 1 FROM public.gastronomia_atendimentos a1 JOIN public.gastronomia_mesas m ON m.id=a1.mesa_id AND m.empresa_id=e WHERE a1.empresa_id=e AND a1.estado='aberto' AND m.numero>n) THEN RAISE EXCEPTION 'Não é possível desativar mesa ocupada.'; END IF;
  INSERT INTO public.gastronomia_configuracoes(empresa_id,quantidade_mesas,taxa_entrega,imprimir) VALUES(e,n,coalesce((dados->>'taxa_entrega')::numeric,0),true) ON CONFLICT(empresa_id) DO UPDATE SET quantidade_mesas=excluded.quantidade_mesas,taxa_entrega=excluded.taxa_entrega,imprimir=excluded.imprimir;
  IF dados ? 'opcoes' THEN
   x:=dados->'opcoes';
   IF (x ? 'servico_percentual' AND ((x->>'servico_percentual')::numeric IS NULL OR (x->>'servico_percentual')::numeric<0 OR (x->>'servico_percentual')::numeric>100 OR (x->>'servico_percentual')::numeric<>round((x->>'servico_percentual')::numeric,4))) OR jsonb_typeof(x)<>'object' OR octet_length(x::text)>40000 OR coalesce((x->>'taxa_servico')::numeric,0)<0 OR coalesce((x->>'taxa_servico')::numeric,0)>=100000000000 THEN RAISE EXCEPTION 'Configuração complementar inválida.'; END IF;
   UPDATE public.gastronomia_configuracoes SET opcoes=opcoes||jsonb_build_object('servico_percentual',coalesce((x->>'servico_percentual')::numeric,(opcoes->>'servico_percentual')::numeric,0),'taxa_servico_legada',opcoes->'taxa_servico','horarios',left(x->>'horarios',2000),'entrega',coalesce((x->>'entrega')::boolean,true),'retirada',coalesce((x->>'retirada')::boolean,true),'fotos',coalesce(opcoes->'fotos','{}')) WHERE empresa_id=e;
  END IF;
  INSERT INTO public.gastronomia_mesas(empresa_id,numero) SELECT e,generate_series(1,n) ON CONFLICT(empresa_id,numero) DO UPDATE SET ativa=true;
  UPDATE public.gastronomia_mesas SET ativa=false WHERE empresa_id=e AND numero>n;
  resultado:=jsonb_build_object('mesas',n);
 ELSIF p_acao='criar' THEN
  IF dados->>'tipo' NOT IN ('mesa','entrega','retirada') OR dados->>'tipo' IS NULL THEN RAISE EXCEPTION 'Escolha o atendimento.'; END IF;
  IF dados->>'tipo'='mesa' THEN
   SELECT id INTO alvo FROM public.gastronomia_mesas WHERE id=(dados->>'mesa_id')::uuid AND empresa_id=e AND ativa FOR UPDATE;
   IF alvo IS NULL THEN RAISE EXCEPTION 'Mesa não encontrada.'; END IF;
   SELECT numero INTO n FROM public.gastronomia_mesas WHERE id=alvo AND empresa_id=e;
   PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia:mesa:'||alvo,0));
   -- Mesas do Bar com o mesmo número pertencem a outra operação.
  ELSE IF length(btrim(coalesce(dados->>'cliente_nome','')))=0 OR length(btrim(coalesce(dados->>'telefone','')))=0 THEN RAISE EXCEPTION 'Informe cliente e telefone.'; END IF; END IF;
  IF dados->>'tipo'='entrega' AND length(btrim(coalesce(dados->>'endereco','')))=0 THEN RAISE EXCEPTION 'Informe o endereço da entrega.'; END IF;
  IF dados->>'cliente_id' IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.clientes WHERE id=(dados->>'cliente_id')::uuid AND empresa_id=e) THEN RAISE EXCEPTION 'Cliente de outra empresa.' USING ERRCODE='42501'; END IF;
  INSERT INTO public.gastronomia_configuracoes(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
  UPDATE public.gastronomia_configuracoes SET ultimo_numero=ultimo_numero+1 WHERE empresa_id=e RETURNING * INTO cfg;
  INSERT INTO public.gastronomia_atendimentos(empresa_id,numero,tipo,origem,mesa_id,cliente_id,cliente_nome,telefone,endereco,referencia,taxa_entrega,criado_por)
  VALUES(e,cfg.ultimo_numero,dados->>'tipo',coalesce(dados->>'origem','manual'),alvo,(dados->>'cliente_id')::uuid,nullif(btrim(dados->>'cliente_nome'),''),dados->>'telefone',dados->>'endereco',dados->>'referencia',CASE WHEN dados->>'tipo'='entrega' THEN coalesce((dados->>'taxa_entrega')::numeric,cfg.taxa_entrega) ELSE 0 END,auth.uid()) RETURNING * INTO a;
  
  UPDATE public.gastronomia_atendimentos SET servico_regra='percentual_v1',servico_percentual=coalesce((cfg.opcoes->>'servico_percentual')::numeric,0),servico_base=0 WHERE id=a.id AND empresa_id=e;
  PERFORM private.gastronomia_servico_atualizar(a.id,e);
  alvo:=a.id; resultado:=jsonb_build_object('id',a.id,'numero',a.numero,'versao',a.versao);
 ELSE
  alvo:=(dados->>'id')::uuid;
  SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=alvo AND empresa_id=e FOR UPDATE;
  IF a.origem IN ('ifood','99food') AND p_acao IN ('receber','corrigir_item','cancelar_item','adicionar','corrigir_atendimento','ajustar','pronto','preparo','expedicao','cancelar') THEN RAISE EXCEPTION 'Use as ações do iFood na aba Pedidos para alterar este pedido.'; END IF;
  IF NOT FOUND THEN RAISE EXCEPTION 'Atendimento não encontrado.' USING ERRCODE='42501'; END IF;
  IF (dados->>'versao')::integer IS DISTINCT FROM a.versao THEN RAISE EXCEPTION 'Outro terminal alterou este atendimento. Atualize e confira.' USING ERRCODE='40001'; END IF;
  IF a.estado NOT IN ('aberto','em_ajuste') AND p_acao NOT IN ('estornar','reimprimir','mesa_relatorio') THEN RAISE EXCEPTION 'Atendimento já encerrado.'; END IF;
  IF p_acao IN ('cancelar_item','cancelar','estornar','corrigir_item') THEN
   motivo:=btrim(coalesce(dados->>'motivo','')); IF length(motivo)<3 THEN RAISE EXCEPTION 'Informe o motivo (mínimo 3 caracteres).'; END IF;
   autorizacao:=private.florest_autorizacao_consumir((dados->>'token')::uuid,auth.uid(),CASE WHEN p_acao='estornar' THEN 'gastronomia_estornar' ELSE 'gastronomia_cancelar' END,coalesce((dados->>'item_id')::uuid,(dados->>'pagamento_id')::uuid,alvo),jsonb_build_object('motivo',motivo));
   IF autorizacao.empresa_id IS DISTINCT FROM e OR autorizacao.transacao IS DISTINCT FROM txid_current() THEN RAISE EXCEPTION 'Autorização já utilizada.' USING ERRCODE='42501'; END IF;
   IF EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=e AND venda_id=a.venda_id AND status IN ('processando','autorizada')) THEN RAISE EXCEPTION 'Trate o documento fiscal antes de cancelar ou estornar.'; END IF;
  END IF;
  IF p_acao='mesa_transferir' THEN
   IF a.tipo<>'mesa' OR a.estado<>'aberto' THEN RAISE EXCEPTION 'A transferência exige uma mesa com conta aberta.'; END IF;
   IF (dados->>'mesa_destino_id')::uuid IS NULL OR (dados->>'mesa_destino_id')::uuid=a.mesa_id THEN RAISE EXCEPTION 'Selecione outra mesa disponível.'; END IF;
   -- Mesas físicas em ordem estável; recusar disputa sem esperar por travas em ordem inversa.
   FOR r IN SELECT m.id,m.numero FROM public.gastronomia_mesas m WHERE m.empresa_id=e AND m.id IN (a.mesa_id,(dados->>'mesa_destino_id')::uuid) ORDER BY m.numero FOR UPDATE NOWAIT LOOP
    IF NOT pg_try_advisory_xact_lock(hashtextextended(e::text||':gastronomia:mesa:'||r.id,0)) THEN RAISE EXCEPTION 'Mesa sendo alterada em outro terminal. Atualize e confira.' USING ERRCODE='40001'; END IF;
   END LOOP;
   SELECT jsonb_build_object('id',m.id,'numero',m.numero) INTO x FROM public.gastronomia_mesas m WHERE m.empresa_id=e AND m.id=a.mesa_id;
   SELECT jsonb_build_object('id',m.id,'numero',m.numero) INTO y FROM public.gastronomia_mesas m WHERE m.empresa_id=e AND m.id=(dados->>'mesa_destino_id')::uuid AND m.ativa;
   IF y IS NULL THEN RAISE EXCEPTION 'Mesa de destino indisponível.'; END IF;
   IF EXISTS(SELECT 1 FROM public.gastronomia_atendimentos g WHERE g.empresa_id=e AND g.mesa_id=(y->>'id')::uuid AND g.estado='aberto') THEN RAISE EXCEPTION 'A mesa de destino está ocupada. Não é permitido unir contas.'; END IF;
   UPDATE public.gastronomia_atendimentos SET mesa_id=(y->>'id')::uuid WHERE id=alvo AND empresa_id=e;
  ELSIF p_acao='mesa_relatorio' THEN
   x:=private.gastronomia_mesa_relatorio(alvo,e,p_chave);
  ELSIF p_acao='editar' THEN
   IF a.venda_id IS NOT NULL OR private.gastronomia_pago(alvo,e)>0 OR a.expedicao IN ('saiu_entrega','entregue','retirado') THEN RAISE EXCEPTION 'Pedido pago ou em entrega: trate os recebimentos e as restrições fiscais antes da correção.'; END IF;
   IF a.tipo<>'mesa' AND (length(btrim(coalesce(dados->>'cliente_nome','')))=0 OR length(btrim(coalesce(dados->>'telefone','')))=0) THEN RAISE EXCEPTION 'Informe cliente e telefone.'; END IF;
   IF a.tipo='entrega' AND length(btrim(coalesce(dados->>'endereco','')))=0 THEN RAISE EXCEPTION 'Informe o endereço.'; END IF;
   UPDATE public.gastronomia_atendimentos SET cliente_nome=left(btrim(dados->>'cliente_nome'),160),telefone=left(dados->>'telefone',40),endereco=left(dados->>'endereco',500),referencia=left(dados->>'referencia',300) WHERE id=alvo AND empresa_id=e;
  ELSIF p_acao='corrigir_item' THEN
   IF a.venda_id IS NOT NULL OR private.gastronomia_pago(alvo,e)>0 OR a.expedicao IN ('saiu_entrega','entregue','retirado') THEN RAISE EXCEPTION 'Estorne os recebimentos e trate a venda/fiscal antes de corrigir itens.'; END IF;
   SELECT * INTO item FROM public.gastronomia_itens WHERE id=(dados->>'item_id')::uuid AND atendimento_id=alvo AND empresa_id=e AND NOT cancelado FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'Item indisponível.'; END IF;
   total:=(dados->>'quantidade')::numeric;
   IF total IS NULL OR total<=0 OR total>=100000000 OR total<>round(total,4) THEN RAISE EXCEPTION 'Quantidade inválida.'; END IF;
   x:=item.snapshot;
   IF total<>item.quantidade THEN
    -- A base é imutável: nunca consultar a composição atual para devolver/repor o lançamento antigo.
    resolvido:=coalesce(item.snapshot->'correcao_base',jsonb_build_object('quantidade',item.quantidade,'baixas',item.snapshot->'baixas','escolhas_resolvidas',coalesce(item.snapshot->'escolhas_resolvidas','[]')));
    -- Um registro antigo com fração inferior à precisão do estoque não prova a baixa física.
    -- Não adivinhar essa quantidade nem recalcular a receita: exigir conciliação antes de corrigir.
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(resolvido->'baixas') b GROUP BY b->>'produto_baixa_id' HAVING sum((b->>'quantidade')::numeric)<>round(sum((b->>'quantidade')::numeric),4)) THEN RAISE EXCEPTION 'Baixa original com precisão superior ao estoque: concilie o registro físico antes de corrigir a quantidade.'; END IF;
    IF total>item.quantidade AND NOT EXISTS(SELECT 1 FROM public.produtos WHERE id=item.produto_id AND empresa_id=e AND ativo) THEN RAISE EXCEPTION 'Produto inativo: não é possível aumentar o consumo.'; END IF;
    y:='[]'::jsonb;
    FOR r IN
     SELECT b.produto,round(b.qtd*total/(resolvido->>'quantidade')::numeric,4) nova,round(coalesce(c.qtd,0),4) anterior
     FROM (SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) qtd FROM jsonb_array_elements(resolvido->'baixas') b GROUP BY 1) b
     LEFT JOIN (SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) qtd FROM jsonb_array_elements(item.snapshot->'baixas') b GROUP BY 1) c USING(produto)
     ORDER BY b.produto
    LOOP
     PERFORM 1 FROM public.produtos WHERE id=r.produto AND empresa_id=e FOR UPDATE;
     IF NOT FOUND THEN RAISE EXCEPTION 'Produto físico não encontrado.'; END IF;
     IF r.nova>r.anterior AND EXISTS(SELECT 1 FROM public.produtos WHERE id=r.produto AND empresa_id=e AND (NOT ativo OR (quantidade_estoque<r.nova-r.anterior AND NOT coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false)))) THEN RAISE EXCEPTION 'Componente indisponível para aumentar a quantidade.'; END IF;
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-(r.nova-r.anterior) WHERE id=r.produto AND empresa_id=e;
     y:=y||jsonb_build_array(jsonb_build_object('produto_baixa_id',r.produto,'quantidade',r.nova));
    END LOOP;
    x:=x||jsonb_build_object('quantidade',total,'correcao_base',resolvido,'baixas',y,'escolhas_resolvidas',(SELECT coalesce(jsonb_agg(b||jsonb_build_object('quantidade',round((b->>'quantidade')::numeric*total/(resolvido->>'quantidade')::numeric,4))),'[]') FROM jsonb_array_elements(resolvido->'escolhas_resolvidas') b));
    UPDATE public.gastronomia_preparo SET estado='novo',autor=auth.uid(),alterado_em=now() WHERE empresa_id=e AND item_id=item.id;
    UPDATE public.gastronomia_atendimentos SET expedicao='pendente' WHERE id=alvo AND empresa_id=e;
   END IF;
   UPDATE public.gastronomia_itens SET quantidade=total,snapshot=jsonb_set(x,'{observacao}',to_jsonb(left(coalesce(dados->>'observacao',item.snapshot->>'observacao',''),150))) WHERE id=item.id AND empresa_id=e;
  ELSIF p_acao='pronto' THEN
   IF NOT EXISTS(SELECT 1 FROM public.gastronomia_itens WHERE atendimento_id=alvo AND empresa_id=e AND NOT cancelado) THEN RAISE EXCEPTION 'Não há itens para preparar.'; END IF;
   UPDATE public.gastronomia_preparo pr SET estado='pronto',autor=auth.uid(),alterado_em=now() FROM public.gastronomia_itens i WHERE pr.item_id=i.id AND pr.empresa_id=e AND i.empresa_id=e AND i.atendimento_id=alvo AND NOT i.cancelado;
   UPDATE public.gastronomia_atendimentos SET expedicao=CASE WHEN tipo='retirada' THEN 'aguardando_retirada' WHEN tipo='entrega' THEN 'aguardando_despacho' ELSE expedicao END WHERE id=alvo AND empresa_id=e AND expedicao='pendente';
  ELSIF p_acao='adicionar' THEN

   IF a.expedicao IN ('saiu_entrega','entregue','retirado') THEN RAISE EXCEPTION 'O pedido já saiu da operação.'; END IF;
   resolvido:=private.gastronomia_resolver(dados->'itens',e);
   FOR x IN SELECT value FROM jsonb_array_elements(resolvido) LOOP
    INSERT INTO public.gastronomia_itens(empresa_id,atendimento_id,produto_id,quantidade,preco_unitario,snapshot,criado_por) VALUES(e,alvo,(x->>'produto_id')::uuid,(x->>'quantidade')::numeric,(x->>'preco_venda')::numeric,x||jsonb_build_object('lote',p_chave),auth.uid()) RETURNING id INTO iid;
    SELECT array_agg(DISTINCT dest) INTO setores FROM (SELECT x->>'destino_operacional' dest UNION SELECT el->>'destino_operacional' FROM jsonb_array_elements(x->'escolhas_resolvidas') el) z WHERE dest IN ('bar','cozinha');
    IF coalesce(array_length(setores,1),0)=0 THEN RAISE EXCEPTION 'Defina o destino de preparo do produto %.',x->>'produto_nome'; END IF;
    FOREACH setor IN ARRAY setores LOOP INSERT INTO public.gastronomia_preparo(empresa_id,item_id,setor) VALUES(e,iid,setor); END LOOP;
   END LOOP;
   UPDATE public.gastronomia_atendimentos SET expedicao='pendente' WHERE id=alvo AND empresa_id=e;
   PERFORM private.gastronomia_imprimir(alvo,e,p_chave);
  ELSIF p_acao='preparo' THEN
   SELECT i.* INTO item FROM public.gastronomia_itens i JOIN public.gastronomia_preparo pr ON pr.item_id=i.id AND pr.empresa_id=e WHERE pr.id=(dados->>'preparo_id')::uuid AND i.atendimento_id=alvo AND i.empresa_id=e AND NOT i.cancelado;
   IF NOT FOUND THEN RAISE EXCEPTION 'Item não disponível para preparo.'; END IF;
   novo:=dados->>'estado';
   UPDATE public.gastronomia_preparo SET estado=novo,autor=auth.uid(),alterado_em=now() WHERE id=(dados->>'preparo_id')::uuid AND empresa_id=e AND ((estado='novo' AND novo='em_preparo') OR (estado='em_preparo' AND novo='pronto'));
   IF NOT FOUND THEN RAISE EXCEPTION 'Transição de preparo inválida.'; END IF;
   IF NOT EXISTS(SELECT 1 FROM public.gastronomia_preparo pr JOIN public.gastronomia_itens i ON i.id=pr.item_id AND i.empresa_id=e WHERE i.atendimento_id=alvo AND pr.empresa_id=e AND NOT i.cancelado AND pr.estado<>'pronto') THEN UPDATE public.gastronomia_atendimentos SET expedicao=CASE WHEN tipo='retirada' THEN 'aguardando_retirada' WHEN tipo='entrega' THEN 'aguardando_despacho' ELSE expedicao END WHERE id=alvo AND empresa_id=e AND expedicao='pendente'; END IF;
  ELSIF p_acao='expedicao' THEN
   IF NOT EXISTS(SELECT 1 FROM public.gastronomia_itens WHERE atendimento_id=alvo AND empresa_id=e AND NOT cancelado) OR EXISTS(SELECT 1 FROM public.gastronomia_preparo pr JOIN public.gastronomia_itens i ON i.id=pr.item_id AND i.empresa_id=e WHERE i.atendimento_id=alvo AND pr.empresa_id=e AND NOT i.cancelado AND pr.estado<>'pronto') THEN RAISE EXCEPTION 'Ainda há itens em preparo.'; END IF;
   novo:=dados->>'estado';
   IF NOT ((a.tipo='mesa' AND a.expedicao='pendente' AND novo='entregue_mesa') OR (a.tipo='retirada' AND ((a.expedicao='pendente' AND novo='aguardando_retirada') OR (a.expedicao='aguardando_retirada' AND novo='retirado'))) OR (a.tipo='entrega' AND ((a.expedicao='pendente' AND novo='aguardando_despacho') OR (a.expedicao='aguardando_despacho' AND novo='saiu_entrega') OR (a.expedicao='saiu_entrega' AND novo='entregue')))) THEN RAISE EXCEPTION 'Transição de expedição inválida.'; END IF;
   IF novo='saiu_entrega' AND length(btrim(coalesce(dados->>'entregador',a.entregador,'')))=0 THEN RAISE EXCEPTION 'Informe o responsável pela entrega.'; END IF;
   UPDATE public.gastronomia_atendimentos SET expedicao=novo,entregador=coalesce(nullif(btrim(dados->>'entregador'),''),entregador) WHERE id=alvo AND empresa_id=e;
  ELSIF p_acao='ajustar' THEN
   IF dados ? 'servico_percentual' THEN
    total:=(dados->>'servico_percentual')::numeric;
    IF total IS NULL OR total<0 OR total>100 OR total<>round(total,4) THEN RAISE EXCEPTION 'Informe a taxa de serviço entre 0 e 100 por cento.'; END IF;
    IF a.venda_id IS NOT NULL OR private.gastronomia_pago(alvo,e)>0 THEN RAISE EXCEPTION 'Atendimento recebido ou consolidado: não alterar a regra de serviço.'; END IF;
    IF dados ? 'taxa_servico' THEN RAISE EXCEPTION 'Informe percentual ou ajuste legado em reais, nunca ambos.'; END IF;
    UPDATE public.gastronomia_atendimentos SET servico_regra='percentual_v1',servico_percentual=total WHERE id=alvo AND empresa_id=e;
   ELSIF a.servico_regra='percentual_v1' AND dados ? 'taxa_servico' THEN RAISE EXCEPTION 'Este atendimento usa serviço percentual. Atualize a interface antes de ajustar.';
   END IF;
   IF a.venda_id IS NOT NULL THEN RAISE EXCEPTION 'Venda consolidada: ajustes exigem o procedimento financeiro/fiscal.'; END IF;
   UPDATE public.gastronomia_atendimentos SET desconto=coalesce((dados->>'desconto')::numeric,desconto),acrescimo=coalesce((dados->>'acrescimo')::numeric,acrescimo),taxa_servico=coalesce((dados->>'taxa_servico')::numeric,taxa_servico),taxa_entrega=CASE WHEN tipo='entrega' THEN coalesce((dados->>'taxa_entrega')::numeric,taxa_entrega) ELSE 0 END WHERE id=alvo AND empresa_id=e;
   IF private.gastronomia_total(alvo,e)<private.gastronomia_pago(alvo,e) OR private.gastronomia_total(alvo,e)<0 THEN RAISE EXCEPTION 'Ajuste deixaria o total menor que o recebido.'; END IF;
  ELSIF p_acao='receber' THEN
   total:=private.gastronomia_total(alvo,e); pago:=private.gastronomia_pago(alvo,e);
   IF jsonb_typeof(dados->'formas') IS DISTINCT FROM 'array' OR jsonb_array_length(dados->'formas') NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'Informe de 1 a 10 pagamentos.'; END IF;
   SELECT sum((v->>'valor')::numeric) INTO soma FROM jsonb_array_elements(dados->'formas') v;
   IF soma IS NULL OR soma<=0 OR soma>total-pago THEN RAISE EXCEPTION 'Valor superior ao saldo ou inválido.'; END IF;
   cx:=private.caixa_exigir_aberto('GASTRONOMIA');
   FOR x IN SELECT value FROM jsonb_array_elements(dados->'formas') LOOP
    IF (x->>'valor')::numeric<>round((x->>'valor')::numeric,2) OR coalesce((x->>'valor')::numeric,0)<=0 THEN RAISE EXCEPTION 'Valor de pagamento inválido.'; END IF;
    INSERT INTO public.gastronomia_pagamentos(empresa_id,atendimento_id,caixa_id,forma,valor,criado_por,metadados) VALUES(e,alvo,cx,x->>'forma_pagamento',(x->>'valor')::numeric,auth.uid(),jsonb_build_object('taxas',x->'taxas'));
   END LOOP;
   PERFORM private.gastronomia_venda(alvo,e);
   IF a.tipo='mesa' AND private.gastronomia_total(alvo,e)>0 AND private.gastronomia_total(alvo,e)=private.gastronomia_pago(alvo,e) THEN
    UPDATE public.gastronomia_atendimentos SET estado='finalizado',finalizado_em=now() WHERE id=alvo AND empresa_id=e;
   END IF;
  ELSIF p_acao='estornar' THEN
   SELECT * INTO pg FROM public.gastronomia_pagamentos WHERE id=(dados->>'pagamento_id')::uuid AND atendimento_id=alvo AND empresa_id=e FOR UPDATE;
   IF NOT FOUND OR pg.estornado THEN RAISE EXCEPTION 'Pagamento indisponível para estorno.'; END IF;
   PERFORM 1 FROM public.caixas WHERE id=pg.caixa_id AND empresa_id=e AND status='aberto' FOR SHARE;
   IF NOT FOUND THEN RAISE EXCEPTION 'O caixa original já foi fechado. Estorno administrativo deve ser tratado separadamente.'; END IF;
   UPDATE public.gastronomia_pagamentos SET estornado=true,estornado_por=auth.uid(),estornado_em=now(),motivo=dados->>'motivo' WHERE id=pg.id AND empresa_id=e;
   -- Registro canônico permanece integral no razão e no evento; a projeção de pagamentos ativos é sincronizada.
   DELETE FROM public.vendas_pagamentos WHERE id=pg.id AND empresa_id=e;
   UPDATE private.taxas_pagamentos SET ativo=false WHERE empresa_id=e AND origem='pdv' AND pagamento_id=pg.id;
   FOR r IN SELECT DISTINCT data FROM private.taxas_pagamentos WHERE empresa_id=e AND origem='pdv' AND pagamento_id=pg.id LOOP PERFORM private.taxas_consolidar(e,r.data); END LOOP;
   UPDATE public.gastronomia_atendimentos SET estado=CASE WHEN estado='finalizado' THEN 'em_ajuste' ELSE estado END,finalizado_em=CASE WHEN estado='finalizado' THEN finalizado_em ELSE NULL END WHERE id=alvo AND empresa_id=e;
  ELSIF p_acao='cancelar_item' THEN
   SELECT * INTO item FROM public.gastronomia_itens WHERE id=(dados->>'item_id')::uuid AND atendimento_id=alvo AND empresa_id=e FOR UPDATE;
   IF NOT FOUND OR item.cancelado THEN RAISE EXCEPTION 'Item não disponível para cancelamento.'; END IF;
   IF item.item_venda_id IS NOT NULL AND private.gastronomia_pago(alvo,e)<>0 THEN RAISE EXCEPTION 'Estorne todos os pagamentos antes de cancelar item de venda consolidada.'; END IF;
   IF private.gastronomia_pago(alvo,e)>private.gastronomia_total(alvo,e)-round(item.quantidade*item.preco_unitario,2) THEN RAISE EXCEPTION 'Estorne os pagamentos excedentes antes de cancelar este item.'; END IF;
   FOR r IN SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) quantidade FROM jsonb_array_elements(item.snapshot->'baixas') b GROUP BY 1 ORDER BY 1 LOOP
    UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE id=r.produto AND empresa_id=e; IF NOT FOUND THEN RAISE EXCEPTION 'Produto físico não encontrado.'; END IF;
   END LOOP;
   UPDATE public.gastronomia_itens SET cancelado=true WHERE id=item.id AND empresa_id=e;
   IF item.item_venda_id IS NOT NULL THEN DELETE FROM public.itens_venda WHERE id=item.item_venda_id AND empresa_id=e AND venda_id=a.venda_id; END IF;
  ELSIF p_acao='cancelar' THEN
   IF EXISTS(SELECT 1 FROM public.gastronomia_itens WHERE atendimento_id=alvo AND empresa_id=e AND NOT cancelado) OR private.gastronomia_pago(alvo,e)<>0 THEN RAISE EXCEPTION 'Cancele os itens e estorne os pagamentos antes de cancelar o atendimento.'; END IF;
   UPDATE public.gastronomia_atendimentos SET estado='cancelado',finalizado_em=now() WHERE id=alvo AND empresa_id=e;
   IF a.venda_id IS NOT NULL THEN UPDATE public.vendas SET cancelada_em=now(),cancelada_por=auth.uid(),motivo_cancelamento=motivo WHERE id=a.venda_id AND empresa_id=e; END IF;
  ELSIF p_acao='finalizar' THEN
   IF private.gastronomia_total(alvo,e)<=0 OR private.gastronomia_total(alvo,e)<>private.gastronomia_pago(alvo,e) THEN RAISE EXCEPTION 'Quite o saldo antes de encerrar.'; END IF;
   IF a.tipo<>'mesa' AND ((a.tipo='entrega' AND a.expedicao NOT IN ('saiu_entrega','entregue')) OR (a.tipo='retirada' AND a.expedicao<>'retirado')) THEN RAISE EXCEPTION 'Falta confirmar a saída com entregador (entrega) ou a retirada (retirada), após marcar pronto.'; END IF;
   PERFORM private.gastronomia_venda(alvo,e);
   UPDATE public.gastronomia_atendimentos SET estado='finalizado',finalizado_em=now() WHERE id=alvo AND empresa_id=e;
  ELSIF p_acao='reimprimir' THEN PERFORM private.gastronomia_reimprimir(alvo,e,p_chave);
  END IF;
  IF p_acao IN ('adicionar','corrigir_item','cancelar_item','ajustar') THEN
   PERFORM private.gastronomia_servico_atualizar(alvo,e);
   IF private.gastronomia_total(alvo,e)<private.gastronomia_pago(alvo,e) THEN RAISE EXCEPTION 'A alteração deixaria o total menor que o recebido. Regularize os pagamentos antes.'; END IF;
  END IF;
  UPDATE public.gastronomia_atendimentos SET versao=versao+1,atualizado_em=now() WHERE id=alvo AND empresa_id=e RETURNING * INTO a;
  resultado:=jsonb_build_object('id',alvo,'versao',a.versao,'total',private.gastronomia_total(alvo,e),'pago',private.gastronomia_pago(alvo,e),'venda_id',a.venda_id,'estado',a.estado)||CASE WHEN p_acao='mesa_transferir' THEN jsonb_build_object('mesa_origem',x,'mesa_destino',y) WHEN p_acao='mesa_relatorio' THEN jsonb_build_object('relatorio',x) ELSE '{}'::jsonb END;
 END IF;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,autor,autorizador,detalhes) VALUES(e,alvo,p_acao,auth.uid(),autorizacao.autorizador_id,(dados-'token')||jsonb_build_object('resultado',resultado,'item_antes',to_jsonb(item),'pagamento_antes',to_jsonb(pg)));
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 INSERT INTO private.gastronomia_requisicoes(empresa_id,chave,acao,dados,resultado) VALUES(e,p_chave,p_acao,dados,resultado);
 RETURN resultado;
END $function$

-- public.gastronomia_vendas_canais(p_inicio date, p_fim date, p_origem text, p_empresa uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_vendas_canais(p_inicio date, p_fim date, p_origem text DEFAULT 'todos'::text, p_empresa uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_caixa');inicio timestamptz;fim timestamptz;rows jsonb;recebimentos jsonb;
BEGIN
 IF p_empresa IS DISTINCT FROM e OR p_inicio IS NULL OR p_fim IS NULL OR p_fim<p_inicio OR p_fim-p_inicio>92 OR p_origem NOT IN ('todos','ifood','99food','site') THEN RAISE EXCEPTION 'Empresa, origem ou período inválido (máximo 93 dias).';END IF;
 inicio:=p_inicio::timestamp AT TIME ZONE 'America/Sao_Paulo';fim:=(p_fim+1)::timestamp AT TIME ZONE 'America/Sao_Paulo';
 WITH pedidos AS (
 SELECT a.id,a.numero::text numero,a.origem,a.criado_em,a.estado,private.gastronomia_total(a.id,e) total,
 0::numeric online,0::numeric taxas,false teste
 FROM public.gastronomia_atendimentos a WHERE a.empresa_id=e AND a.tipo<>'mesa' AND a.origem<>'ifood' AND a.criado_em>=inicio AND a.criado_em<fim AND (p_origem='todos' OR a.origem=p_origem)
 UNION ALL
 SELECT ip.pedido_id,ip.normalizado->>'numero','ifood',ip.criado_em,ip.estado_ifood,ip.total_centavos/100.0,
 CASE WHEN ip.estado_ifood IN ('confirmado','em_preparo','pronto','despachado','concluido') THEN coalesce((ip.normalizado->>'pago_online_empresa')::numeric,ip.pago_online_centavos)/100 ELSE 0 END,
 coalesce((ip.normalizado->>'taxas_ifood')::numeric,0)/100,coalesce((ip.detalhe->>'isTest')::boolean,false)
 FROM private.gastronomia_ifood_pedidos ip WHERE ip.empresa_id=e AND ip.criado_em>=inicio AND ip.criado_em<fim AND p_origem IN ('todos','ifood')
 ) SELECT coalesce(jsonb_agg(to_jsonb(pedidos) ORDER BY criado_em DESC),'[]') INTO rows FROM pedidos;
 SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') INTO recebimentos FROM (
 SELECT a.origem,pg.forma,sum(pg.valor) valor,count(*) quantidade FROM public.gastronomia_pagamentos pg JOIN public.gastronomia_atendimentos a ON a.id=pg.atendimento_id AND a.empresa_id=e
 WHERE pg.empresa_id=e AND NOT pg.estornado AND pg.criado_em>=inicio AND pg.criado_em<fim AND (p_origem='todos' OR a.origem=p_origem) GROUP BY a.origem,pg.forma) z;
 RETURN jsonb_build_object('empresa_id',e,'inicio',p_inicio,'fim',p_fim,'pedidos',rows,'recebimentos',recebimentos,'repasse_bancario',NULL,'observacao','Vendas pela data de entrada do pedido; recebimentos presenciais pela data do pagamento. Pagamento online não comprova depósito bancário. Comissões, antecipações e ajustes dependem do extrato financeiro da plataforma.');
END $function$

-- public.gastronomia_whatsapp_estado(p_id uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_whatsapp_estado(p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_pedidos'); BEGIN
 RETURN (SELECT jsonb_build_object('estado',estado,'erro',erro,'provedor_id',provedor_id,'atualizado_em',atualizado_em) FROM private.gastronomia_whatsapp WHERE empresa_id=e AND atendimento_id=p_id);
END $function$

-- public.gastronomia_whatsapp_repetir(p_id uuid, p_chave uuid)
CREATE OR REPLACE FUNCTION public.gastronomia_whatsapp_repetir(p_id uuid, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_pedidos'); w private.gastronomia_whatsapp; req private.gastronomia_requisicoes; d jsonb:=jsonb_build_object('id',p_id); BEGIN
 IF p_chave IS NULL THEN RAISE EXCEPTION 'Identificador obrigatório.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia:'||p_chave,0));
 SELECT * INTO req FROM private.gastronomia_requisicoes WHERE empresa_id=e AND chave=p_chave;
 IF FOUND THEN IF req.acao<>'whatsapp_repetir' OR req.dados<>d THEN RAISE EXCEPTION 'Identificador reutilizado.'; END IF; RETURN req.resultado; END IF;
 SELECT * INTO w FROM private.gastronomia_whatsapp WHERE empresa_id=e AND atendimento_id=p_id FOR UPDATE;
 IF NOT FOUND OR w.estado<>'falha' THEN RAISE EXCEPTION 'Só falhas confirmadas podem ser reenviadas. Envios incertos exigem conferência no provedor.'; END IF;
 UPDATE private.gastronomia_whatsapp SET estado='pendente',provedor_id=NULL,erro=NULL,atualizado_em=now() WHERE id=w.id;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,autor,detalhes) VALUES(e,p_id,'whatsapp_repetir',auth.uid(),jsonb_build_object('falha_anterior',to_jsonb(w)));
 INSERT INTO private.gastronomia_requisicoes(empresa_id,chave,acao,dados,resultado) VALUES(e,p_chave,'whatsapp_repetir',d,'{"ok":true}');
 RETURN '{"ok":true}'::jsonb;
END $function$

-- public.gastronomia_whatsapp_worker(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION public.gastronomia_whatsapp_worker(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE w private.gastronomia_whatsapp; d jsonb:=coalesce(p_dados,'{}');
BEGIN
 IF p_acao='reservar' THEN
  -- Uma reserva expirada é INCERTA: não reenviar cegamente após timeout do provedor.
  UPDATE private.gastronomia_whatsapp SET estado='incerto',erro='Reserva expirada. Conferir no provedor antes de repetir.',atualizado_em=now() WHERE estado='processando' AND atualizado_em<now()-interval '5 minutes';
  SELECT * INTO w FROM private.gastronomia_whatsapp WHERE estado='pendente' ORDER BY criado_em FOR UPDATE SKIP LOCKED LIMIT 1;
  IF NOT FOUND THEN RETURN '{}'::jsonb; END IF;
  UPDATE private.gastronomia_whatsapp SET estado='processando',tentativas=tentativas+1,atualizado_em=now() WHERE id=w.id;
  RETURN to_jsonb(w);
 ELSIF p_acao='resultado' THEN
  IF d->>'estado' NOT IN ('aceita_provedor','falha','incerto') THEN RAISE EXCEPTION 'Resultado inválido.'; END IF;
  UPDATE private.gastronomia_whatsapp SET estado=d->>'estado',provedor_id=left(d->>'provedor_id',250),erro=left(d->>'erro',500),atualizado_em=now() WHERE id=(d->>'id')::uuid AND empresa_id=(d->>'empresa_id')::uuid AND estado='processando';
 ELSIF p_acao='webhook' THEN
  IF d->>'estado' NOT IN ('entregue','lida','falha') THEN RAISE EXCEPTION 'Evento inválido.'; END IF;
  UPDATE private.gastronomia_whatsapp SET estado=d->>'estado',erro=left(d->>'erro',500),atualizado_em=now() WHERE provedor_id=d->>'provedor_id' AND estado<>'lida';
 ELSE RAISE EXCEPTION 'Ação inválida.'; END IF; RETURN jsonb_build_object('ok',true);
END $function$

-- public.impressao_agente_desvincular(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_desvincular(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v record;
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, true);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;

  update public.impressao_agentes a
     set status = 'revogado', revogado_em = now(), revogado_motivo = 'desvinculado_pelo_agente',
         credencial_anterior_hash = null, credencial_anterior_valida_ate = null
   where a.id = v_v.r_agente_id;
  update public.impressao_estacoes e
     set ativa = false
   where e.empresa_id = v_v.r_empresa_id and e.id = v_v.r_estacao_id;

  perform private.impressao_evento_registrar(v_v.r_empresa_id, v_v.r_agente_id, v_v.r_estacao_id, 'agente_desvinculado', 'ok', null, p_ip);
  return jsonb_build_object('ok', true);
end;
$function$

-- public.impressao_agente_heartbeat(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_versao text, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_heartbeat(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_versao text DEFAULT NULL::text, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v       record;
  v_versao  text := private.impressao_texto_limpo(p_versao, 40);
  v_ip      inet := private.impressao_ip_origem(p_ip);
  v_gerada  timestamptz;
  v_est     public.impressao_estacoes%rowtype;
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, false);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;

  update public.impressao_agentes a
     set ultimo_contato_em = now(), ultimo_ip = v_ip, versao_agente = coalesce(v_versao, a.versao_agente)
   where a.id = v_v.r_agente_id
  returning a.credencial_gerada_em into v_gerada;

  update public.impressao_estacoes e
     set ultimo_contato_em = now(), versao_agente = coalesce(v_versao, e.versao_agente)
   where e.empresa_id = v_v.r_empresa_id and e.id = v_v.r_estacao_id
  returning e.* into v_est;

  return jsonb_build_object(
    'ok',                 true,
    'agente_id',          v_v.r_agente_id,
    'estacao_id',         v_v.r_estacao_id,
    'estacao_nome',       v_est.nome,
    'heartbeat_segundos', private.impressao_param('heartbeat_segundos'),
    'sincronizar_agora',  (v_est.ultima_sincronizacao_em is null
                           or (v_est.varredura_solicitada_em is not null
                               and v_est.varredura_solicitada_em > v_est.ultima_sincronizacao_em)),
    'renovar_credencial', v_gerada < now() - make_interval(days => private.impressao_param('credencial_validade_dias')),
    'usou_credencial_anterior', v_v.r_usou_anterior,
    'hora_servidor',      now());
end;
$function$

-- public.impressao_agente_job_concluir(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_job_id uuid, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_job_concluir(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_job_id uuid, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v   record;
  v_job public.impressao_jobs%rowtype;
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, false);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;
  if p_job_id is null then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos');
  end if;

  select j.* into v_job from public.impressao_jobs j
   where j.id = p_job_id and j.empresa_id = v_v.r_empresa_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'erro', 'job_inexistente');   -- inclui job de OUTRA empresa
  end if;
  if v_job.agente_id is distinct from v_v.r_agente_id then
    return jsonb_build_object('ok', false, 'erro', 'job_nao_reservado');
  end if;
  if v_job.status = 'impresso' then
    return jsonb_build_object('ok', true, 'status', 'impresso', 'ja_confirmado', true);
  end if;
  if v_job.status = 'cancelado' then
    return jsonb_build_object('ok', false, 'erro', 'job_cancelado');
  end if;

  -- 'processando' (normal) ou 'pendente'/'falhou' (confirmação tardia depois da reserva vencer): o papel JÁ saiu.
  update public.impressao_jobs j
     set status = 'impresso', impresso_em = now(),
         reservado_em = null, reserva_expira_em = null,
         erro_codigo = null, erro_mensagem = null
   where j.id = v_job.id and j.empresa_id = v_job.empresa_id;

  return jsonb_build_object('ok', true, 'status', 'impresso', 'ja_confirmado', false);
end;
$function$

-- public.impressao_agente_job_falhar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_job_id uuid, p_erro_codigo text, p_erro_mensagem text, p_definitivo boolean, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_job_falhar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_job_id uuid, p_erro_codigo text, p_erro_mensagem text, p_definitivo boolean DEFAULT false, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v     record;
  v_job   public.impressao_jobs%rowtype;
  v_cod   text := lower(btrim(coalesce(p_erro_codigo, '')));
  v_msg   text := private.impressao_texto_limpo(p_erro_mensagem, 300);
  v_final boolean;
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, false);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;
  if p_job_id is null then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos');
  end if;
  if v_cod !~ '^[a-z][a-z0-9_]{0,39}$' then
    v_cod := 'erro_impressao';
  end if;

  select j.* into v_job from public.impressao_jobs j
   where j.id = p_job_id and j.empresa_id = v_v.r_empresa_id for update;
  if not found then
    return jsonb_build_object('ok', false, 'erro', 'job_inexistente');
  end if;
  if v_job.agente_id is distinct from v_v.r_agente_id then
    return jsonb_build_object('ok', false, 'erro', 'job_nao_reservado');
  end if;
  if v_job.status = 'impresso' then
    return jsonb_build_object('ok', true, 'status', 'impresso', 'ja_confirmado', true);
  end if;
  if v_job.status <> 'processando' then
    return jsonb_build_object('ok', false, 'erro', 'job_nao_reservado');
  end if;

  v_final := coalesce(p_definitivo, false) or v_job.tentativas >= v_job.max_tentativas;

  update public.impressao_jobs j
     set status = case when v_final then 'falhou' else 'pendente' end,
         erro_codigo = v_cod,
         erro_mensagem = v_msg,
         proxima_tentativa_em = now() + private.impressao_job_backoff(v_job.tentativas),
         reservado_em = null, reserva_expira_em = null
   where j.id = v_job.id and j.empresa_id = v_job.empresa_id;

  return jsonb_build_object(
    'ok', true,
    'status', case when v_final then 'falhou' else 'pendente' end,
    'tentativas', v_job.tentativas,
    'max_tentativas', v_job.max_tentativas);
end;
$function$

-- public.impressao_agente_jobs_reservar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_limite integer, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_jobs_reservar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_limite integer DEFAULT 3, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v      record;
  v_lim    integer := least(greatest(coalesce(p_limite, 3), 1), private.impressao_job_param('lote_max'));
  v_jobs   jsonb;
  v_lease  integer := private.impressao_job_param('reserva_segundos');
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, false);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;

  perform private.impressao_job_reciclar(v_v.r_empresa_id);

  with candidatos as (
    select j.id, a.impressora_id
      from public.impressao_jobs j
      join lateral (
        SELECT j.empresa_id, (c.opcoes#>>'{cardapio,impressora_id}')::uuid impressora_id FROM public.gastronomia_configuracoes c WHERE c.empresa_id=j.empresa_id AND j.payload->>'gastronomia_impressora_propria'='true' AND j.payload ? 'gastronomia_atendimento_id'
        UNION ALL
        SELECT c.empresa_id,c.impressora_id FROM private.rotisseria_config c WHERE c.empresa_id=j.empresa_id AND j.payload->>'rotisseria_impressora_propria'='true'
        UNION ALL
        SELECT m.empresa_id,m.impressora_id FROM public.impressao_destino_impressora m WHERE m.empresa_id=j.empresa_id AND m.destino_codigo=j.destino_codigo AND coalesce(j.payload->>'rotisseria_impressora_propria','false')<>'true' AND NOT (coalesce(j.payload->>'gastronomia_impressora_propria','false')='true' AND j.payload ? 'gastronomia_atendimento_id')
      ) a ON true
      join public.impressoras i
        on i.empresa_id = a.empresa_id and i.id = a.impressora_id
     where j.empresa_id = v_v.r_empresa_id          -- empresa do AGENTE (do banco), nunca do cliente
       and i.estacao_id = v_v.r_estacao_id          -- só impressoras da estação deste agente
       and j.status = 'pendente'
       and j.proxima_tentativa_em <= now()
       and j.expira_em > now()
       and j.tentativas < j.max_tentativas
     order by j.criado_em, j.id
     limit v_lim
       for update of j skip locked
  ),
  reservados as (
    update public.impressao_jobs j
       set status = 'processando',
           tentativas = j.tentativas + 1,
           agente_id = v_v.r_agente_id,
           estacao_id = v_v.r_estacao_id,
           impressora_id = c.impressora_id,
           reservado_em = now(),
           reserva_expira_em = now() + make_interval(secs => v_lease)
      from candidatos c
     where j.id = c.id and j.empresa_id = v_v.r_empresa_id
    returning j.*
  )
  select coalesce(jsonb_agg(
           jsonb_build_object(
             'id',               r.id,
             'destino',          r.destino_codigo,
             'tipo',             r.tipo,
             'titulo',           r.titulo,
             'tentativa',        r.tentativas,
             'max_tentativas',   r.max_tentativas,
             'criado_em',        r.criado_em,
             'reserva_segundos', v_lease,
             'payload',          r.payload,
             'impressora', jsonb_build_object(
                'id',            i.id,
                'nome',          i.nome,
                'identificador', i.identificador_agente,
                'conexao',       i.conexao,
                'porta_windows', i.porta_windows)
           ) order by r.criado_em, r.id), '[]'::jsonb)
    into v_jobs
    from reservados r
    join public.impressoras i on i.empresa_id = r.empresa_id and i.id = r.impressora_id;

  return jsonb_build_object('ok', true, 'jobs', v_jobs, 'hora_servidor', now());
end;
$function$

-- public.impressao_agente_pareamento_verificar(p_codigo text)
CREATE OR REPLACE FUNCTION public.impressao_agente_pareamento_verificar(p_codigo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hash text := private.impressao_codigo_hash(p_codigo);
  v_p    record;
begin
  if v_hash is null then
    return jsonb_build_object('ok', false, 'erro', 'codigo_invalido');
  end if;

  select p.status, p.expira_em, p.nome_sugerido, p.estacao_alvo_id, p.empresa_id,
         e.nome as empresa_nome, ea.nome as estacao_nome
    into v_p
    from public.impressao_pareamentos p
    join public.empresas e on e.id = p.empresa_id
    left join public.impressao_estacoes ea on ea.empresa_id = p.empresa_id and ea.id = p.estacao_alvo_id
   where p.codigo_hash = v_hash;

  if not found then
    return jsonb_build_object('ok', false, 'erro', 'codigo_invalido');
  elsif v_p.status = 'usado' then
    return jsonb_build_object('ok', false, 'erro', 'codigo_usado');
  elsif v_p.status = 'cancelado' then
    return jsonb_build_object('ok', false, 'erro', 'codigo_cancelado');
  elsif v_p.status = 'expirado' or v_p.expira_em <= now() then
    return jsonb_build_object('ok', false, 'erro', 'codigo_expirado');
  elsif not private.impressao_empresa_ativa(v_p.empresa_id) then
    return jsonb_build_object('ok', false, 'erro', 'empresa_inativa');
  end if;

  return jsonb_build_object(
    'ok',                  true,
    'empresa_nome',        v_p.empresa_nome,
    'estacao_nome',        coalesce(v_p.estacao_nome, v_p.nome_sugerido),
    'reinstalacao',        v_p.estacao_alvo_id is not null,
    'expira_em',           v_p.expira_em);
end;
$function$

-- public.impressao_agente_parear(p_codigo text, p_credencial_hash text, p_instalacao text, p_nome_computador text, p_sistema text, p_versao text, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_parear(p_codigo text, p_credencial_hash text, p_instalacao text, p_nome_computador text DEFAULT NULL::text, p_sistema text DEFAULT NULL::text, p_versao text DEFAULT NULL::text, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hash_codigo text := private.impressao_codigo_hash(p_codigo);
  v_cred        text := lower(btrim(coalesce(p_credencial_hash, '')));
  v_inst        text := btrim(coalesce(p_instalacao, ''));
  v_nome_pc     text := private.impressao_texto_limpo(p_nome_computador, 100);
  v_so          text := private.impressao_texto_limpo(p_sistema, 80);
  v_versao      text := private.impressao_texto_limpo(p_versao, 40);
  v_ip          inet := private.impressao_ip_origem(p_ip);
  v_p           public.impressao_pareamentos%rowtype;
  v_est         public.impressao_estacoes%rowtype;
  v_est_id      uuid;
  v_est_nome    text;
  v_ag_ant      uuid;
  v_novo        uuid;
  v_ativas      integer;
  v_total       integer;
  v_reinstal    boolean := false;
begin
  if not private.impressao_hex_valido(v_cred) or not private.impressao_instalacao_valida(v_inst) then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos');
  end if;
  if v_hash_codigo is null then
    return jsonb_build_object('ok', false, 'erro', 'codigo_invalido');
  end if;

  perform private.impressao_limpeza_oportunista();

  -- trava a linha do código: dois pareamentos simultâneos com o MESMO código se serializam e o segundo
  -- enxerga status = 'usado' (uso único garantido pelo banco, não pela aplicação)
  select p.* into v_p from public.impressao_pareamentos p where p.codigo_hash = v_hash_codigo for update;
  if not found then
    return jsonb_build_object('ok', false, 'erro', 'codigo_invalido');
  end if;

  if v_p.status = 'usado' or v_p.status = 'cancelado' then
    perform private.impressao_evento_registrar(v_p.empresa_id, null, v_p.estacao_alvo_id, 'pareamento_recusado', 'recusado',
                                               'codigo_' || v_p.status, v_ip);
    return jsonb_build_object('ok', false, 'erro', 'codigo_' || v_p.status);
  end if;
  if v_p.status = 'expirado' or v_p.expira_em <= now() then
    if v_p.status = 'pendente' then
      update public.impressao_pareamentos p set status = 'expirado' where p.id = v_p.id;
    end if;
    perform private.impressao_evento_registrar(v_p.empresa_id, null, v_p.estacao_alvo_id, 'pareamento_recusado', 'recusado',
                                               'codigo_expirado', v_ip);
    return jsonb_build_object('ok', false, 'erro', 'codigo_expirado');
  end if;
  if not private.impressao_empresa_ativa(v_p.empresa_id) then
    perform private.impressao_evento_registrar(v_p.empresa_id, null, v_p.estacao_alvo_id, 'pareamento_recusado', 'recusado',
                                               'empresa_inativa', v_ip);
    return jsonb_build_object('ok', false, 'erro', 'empresa_inativa');
  end if;

  -- serializa a criação/reaproveitamento de estações da empresa (limites e unicidade da instalação)
  perform pg_advisory_xact_lock(hashtextextended('impressao_estacao:' || v_p.empresa_id::text, 0));

  begin
    -- estação: a escolhida pelo administrador (reinstalação/troca) ou a que já tem esta instalação
    if v_p.estacao_alvo_id is not null then
      v_est_id := v_p.estacao_alvo_id;
    else
      select e.id into v_est_id from public.impressao_estacoes e
       where e.empresa_id = v_p.empresa_id and e.identificador_instalacao = v_inst;
    end if;

    if v_est_id is not null then
      -- reaproveita a estação. Ordem canônica de locks: agente -> estação.
      select a.id into v_ag_ant from public.impressao_agentes a
       where a.empresa_id = v_p.empresa_id and a.estacao_id = v_est_id and a.status = 'ativo' for update;
      select e.* into v_est from public.impressao_estacoes e
       where e.empresa_id = v_p.empresa_id and e.id = v_est_id for update;
      if not found then
        return jsonb_build_object('ok', false, 'erro', 'conflito');
      end if;

      if v_est.identificador_instalacao <> v_inst
         and exists (select 1 from public.impressao_estacoes o
                      where o.empresa_id = v_p.empresa_id and o.identificador_instalacao = v_inst and o.id <> v_est_id) then
        perform private.impressao_evento_registrar(v_p.empresa_id, null, v_est_id, 'pareamento_recusado', 'recusado',
                                                   'instalacao_ja_vinculada', v_ip);
        return jsonb_build_object('ok', false, 'erro', 'instalacao_ja_vinculada');
      end if;

      if not v_est.ativa then
        select count(*) into v_ativas from public.impressao_estacoes e where e.empresa_id = v_p.empresa_id and e.ativa;
        if v_ativas >= private.impressao_param('estacoes_ativas_max') then
          perform private.impressao_evento_registrar(v_p.empresa_id, null, v_est_id, 'pareamento_recusado', 'recusado',
                                                     'limite_estacoes', v_ip);
          return jsonb_build_object('ok', false, 'erro', 'limite_estacoes');
        end if;
      end if;

      if v_ag_ant is not null then
        update public.impressao_agentes a
           set status = 'revogado', revogado_em = now(), revogado_motivo = 'substituido',
               credencial_anterior_hash = null, credencial_anterior_valida_ate = null
         where a.id = v_ag_ant;
        perform private.impressao_evento_registrar(v_p.empresa_id, v_ag_ant, v_est_id, 'agente_revogado', 'ok', 'substituido', v_ip);
      end if;

      update public.impressao_estacoes e
         set identificador_instalacao = v_inst,
             ativa                    = true,
             nome_computador          = coalesce(v_nome_pc, e.nome_computador),
             sistema_operacional      = coalesce(v_so, e.sistema_operacional),
             versao_agente            = coalesce(v_versao, e.versao_agente),
             ultimo_contato_em        = now(),
             varredura_solicitada_em  = now()
       where e.empresa_id = v_p.empresa_id and e.id = v_est_id;
      v_est_nome := v_est.nome;
      v_reinstal := true;
    else
      select count(*) filter (where e.ativa), count(*) into v_ativas, v_total
        from public.impressao_estacoes e where e.empresa_id = v_p.empresa_id;
      if v_ativas >= private.impressao_param('estacoes_ativas_max') or v_total >= private.impressao_param('estacoes_total_max') then
        perform private.impressao_evento_registrar(v_p.empresa_id, null, null, 'pareamento_recusado', 'recusado',
                                                   'limite_estacoes', v_ip);
        return jsonb_build_object('ok', false, 'erro', 'limite_estacoes');
      end if;

      v_est_nome := coalesce(v_p.nome_sugerido, private.impressao_texto_limpo(v_nome_pc, 80), 'Estação');   -- impressao_estacoes_nome_ck: 1..80
      insert into public.impressao_estacoes
        (empresa_id, nome, identificador_instalacao, versao_agente, ultimo_contato_em, ativa,
         nome_computador, sistema_operacional, varredura_solicitada_em)
      values
        (v_p.empresa_id, v_est_nome, v_inst, v_versao, now(), true, v_nome_pc, v_so, now())
      returning id into v_est_id;
    end if;

    insert into public.impressao_agentes
      (empresa_id, estacao_id, credencial_hash, ultimo_contato_em, ultimo_ip, versao_agente)
    values
      (v_p.empresa_id, v_est_id, v_cred, now(), v_ip, v_versao)
    returning id into v_novo;

    update public.impressao_pareamentos p
       set status = 'usado', usado_em = now(), usado_por_agente_id = v_novo
     where p.id = v_p.id;

    perform private.impressao_evento_registrar(v_p.empresa_id, v_novo, v_est_id, 'pareamento_ok', 'ok',
                                               case when v_reinstal then 'estacao_existente' else 'nova_estacao' end, v_ip);
  exception when unique_violation then
    -- corrida improvável (o lock por empresa já serializa): desfaz tudo deste bloco e informa
    return jsonb_build_object('ok', false, 'erro', 'conflito');
  end;

  return jsonb_build_object(
    'ok',                 true,
    'agente_id',          v_novo,
    'estacao_id',         v_est_id,
    'estacao_nome',       v_est_nome,
    'empresa_nome',       (select e.nome from public.empresas e where e.id = v_p.empresa_id),
    'reinstalacao',       v_reinstal,
    'heartbeat_segundos', private.impressao_param('heartbeat_segundos'),
    'sincronizar_agora',  true,
    'limites', jsonb_build_object(
        'impressoras_sync_max', private.impressao_param('impressoras_sync_max'),
        'payload_max_bytes',    private.impressao_param('payload_max_bytes')));
end;
$function$

-- public.impressao_agente_renovar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_nova_credencial_hash text, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_renovar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_nova_credencial_hash text, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v     record;
  v_nova  text := lower(btrim(coalesce(p_nova_credencial_hash, '')));
  v_atual text;
begin
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, false);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;
  if v_v.r_usou_anterior then
    return jsonb_build_object('ok', false, 'erro', 'credencial_invalida');
  end if;
  if not private.impressao_hex_valido(v_nova) then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos');
  end if;

  select a.credencial_hash into v_atual from public.impressao_agentes a where a.id = v_v.r_agente_id;
  if v_nova = v_atual then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos');
  end if;

  update public.impressao_agentes a
     set credencial_anterior_hash       = a.credencial_hash,
         credencial_anterior_valida_ate = now() + make_interval(secs => private.impressao_param('credencial_graca_segundos')),
         credencial_hash                = v_nova,
         credencial_gerada_em           = now()
   where a.id = v_v.r_agente_id;

  perform private.impressao_evento_registrar(v_v.r_empresa_id, v_v.r_agente_id, v_v.r_estacao_id, 'credencial_renovada', 'ok', null, p_ip);
  return jsonb_build_object('ok', true, 'graca_segundos', private.impressao_param('credencial_graca_segundos'));
end;
$function$

-- public.impressao_agente_sincronizar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_impressoras jsonb, p_versao text, p_nome_computador text, p_sistema text, p_ip inet)
CREATE OR REPLACE FUNCTION public.impressao_agente_sincronizar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_impressoras jsonb, p_versao text DEFAULT NULL::text, p_nome_computador text DEFAULT NULL::text, p_sistema text DEFAULT NULL::text, p_ip inet DEFAULT NULL::inet)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_v          record;
  v_versao     text := private.impressao_texto_limpo(p_versao, 40);
  v_nome_pc    text := private.impressao_texto_limpo(p_nome_computador, 100);
  v_so         text := private.impressao_texto_limpo(p_sistema, 80);
  v_ip         inet := private.impressao_ip_origem(p_ip);
  v_recebidas  integer;
  v_norm       jsonb;
  v_ids        text[];
  v_validas    integer;
  v_existentes integer;
  v_linhas     integer;
  v_novas      integer;
  v_alteradas  integer;
  v_desativadas integer;
  v_ativas     integer;
begin
  -- agente (trava) e estação (trava): ordem canônica agente -> estação; revogação concorrente é vista aqui
  select * into v_v from private.impressao_agente_validar(p_agente_id, p_credencial_hash, p_instalacao, p_ip, true);
  if not v_v.r_ok then
    return jsonb_build_object('ok', false, 'erro', v_v.r_erro);
  end if;

  if p_impressoras is null or jsonb_typeof(p_impressoras) <> 'array' then
    return jsonb_build_object('ok', false, 'erro', 'payload_invalido');
  end if;
  if octet_length(p_impressoras::text) > private.impressao_param('payload_max_bytes')
     or jsonb_array_length(p_impressoras) > private.impressao_param('impressoras_sync_max') then
    return jsonb_build_object('ok', false, 'erro', 'limite_excedido');
  end if;
  v_recebidas := jsonb_array_length(p_impressoras);

  -- normaliza/valida elemento a elemento no SERVIDOR (o agente não é confiável): textos limpos e limitados,
  -- conexao/status só no que a CHECK da 029 aceita (formato; senão os DEFAULT 'outro'/'desconhecido'), IP só se for unicast válido,
  -- porta só 1..65535. Elementos sem identificador são descartados; repetidos: vale o primeiro.
  select coalesce(jsonb_agg(jsonb_build_object(
                    'identificador', n.identificador, 'nome', n.nome, 'conexao', n.conexao, 'ip', host(n.ip),
                    'porta', n.porta, 'porta_windows', n.porta_windows, 'status', n.status) order by n.ord), '[]'::jsonb),
         coalesce(array_agg(n.identificador order by n.ord), '{}'::text[])
    into v_norm, v_ids
    from (
      select distinct on (b.identificador)
             b.ord, b.identificador,
             coalesce(private.impressao_texto_limpo(case when jsonb_typeof(b.val -> 'nome') = 'string' then b.val ->> 'nome' end, 160),
                      b.identificador) as nome,
             private.impressao_enum_normalizar(b.val -> 'conexao', 'outro') as conexao,
             case when jsonb_typeof(b.val -> 'ip') = 'string'
                       and private.impressao_ip_valido(private.impressao_inet_seguro(b.val ->> 'ip'))
                  then private.impressao_inet_seguro(b.val ->> 'ip') end as ip,
             case when jsonb_typeof(b.val -> 'porta') in ('number', 'string') then
                    case when (b.val ->> 'porta') ~ '^[0-9]{1,5}$' then
                      case when (b.val ->> 'porta')::integer between 1 and 65535 then (b.val ->> 'porta')::integer end
                    end
                  end as porta,
             case when jsonb_typeof(b.val -> 'porta_windows') = 'string'
                  then private.impressao_texto_limpo(b.val ->> 'porta_windows', 200) end as porta_windows,
             private.impressao_enum_normalizar(b.val -> 'status', 'desconhecido') as status
        from (
          select o.ord, o.val,
                 case when jsonb_typeof(o.val) = 'object' and jsonb_typeof(o.val -> 'identificador') = 'string'
                      then private.impressao_texto_limpo(o.val ->> 'identificador', 200) end as identificador
            from jsonb_array_elements(p_impressoras) with ordinality as o(val, ord)
        ) b
       where b.identificador is not null
       order by b.identificador, b.ord
    ) n;
  v_validas := coalesce(cardinality(v_ids), 0);

  -- lista não vazia mas sem NENHUM item válido = payload defeituoso: recusa (não desativa nada por engano)
  if v_recebidas > 0 and v_validas = 0 then
    return jsonb_build_object('ok', false, 'erro', 'payload_invalido');
  end if;

  select count(*) filter (where i.identificador_agente = any (v_ids)), count(*)
    into v_existentes, v_linhas
    from public.impressoras i
   where i.empresa_id = v_v.r_empresa_id and i.estacao_id = v_v.r_estacao_id;
  v_novas := v_validas - v_existentes;
  if v_linhas + v_novas > private.impressao_param('impressoras_estacao_max') then
    return jsonb_build_object('ok', false, 'erro', 'limite_impressoras_estacao');
  end if;

  -- upsert idempotente: só reescreve a linha se algo mudou, se estava inativa, ou se a última
  -- detecção tem mais de 10 minutos (evita reescrever tudo a cada sincronização)
  with up as (
    insert into public.impressoras as i
      (empresa_id, estacao_id, nome, identificador_agente, conexao, ip, porta, porta_windows, status, ultima_deteccao_em, ativa)
    select v_v.r_empresa_id, v_v.r_estacao_id, t.nome, t.identificador, t.conexao, t.ip, t.porta, t.porta_windows, t.status, now(), true
      from jsonb_to_recordset(v_norm) as t(identificador text, nome text, conexao text, ip inet, porta integer,
                                           porta_windows text, status text)
    on conflict (empresa_id, estacao_id, identificador_agente) do update
       set nome = excluded.nome, conexao = excluded.conexao, ip = excluded.ip, porta = excluded.porta,
           porta_windows = excluded.porta_windows, status = excluded.status,
           ultima_deteccao_em = now(), ativa = true
     where (i.nome, i.conexao, i.ip, i.porta, i.porta_windows, i.status, i.ativa)
           is distinct from (excluded.nome, excluded.conexao, excluded.ip, excluded.porta, excluded.porta_windows, excluded.status, true)
        or i.ultima_deteccao_em is null
        or i.ultima_deteccao_em < now() - interval '10 minutes'
    returning 1
  )
  select count(*) into v_alteradas from up;
  v_alteradas := greatest(v_alteradas - v_novas, 0);

  -- ausentes na lista: ficam inativas (não apagadas — atribuições de destino e histórico são preservados)
  update public.impressoras i
     set ativa = false
   where i.empresa_id = v_v.r_empresa_id and i.estacao_id = v_v.r_estacao_id
     and i.ativa and not (i.identificador_agente = any (v_ids));
  get diagnostics v_desativadas = row_count;

  select count(*) into v_ativas
    from public.impressoras i
   where i.empresa_id = v_v.r_empresa_id and i.estacao_id = v_v.r_estacao_id and i.ativa;

  update public.impressao_estacoes e
     set ultima_sincronizacao_em = now(),
         ultimo_contato_em       = now(),
         nome_computador         = coalesce(v_nome_pc, e.nome_computador),
         sistema_operacional     = coalesce(v_so, e.sistema_operacional),
         versao_agente           = coalesce(v_versao, e.versao_agente)
   where e.empresa_id = v_v.r_empresa_id and e.id = v_v.r_estacao_id;

  update public.impressao_agentes a
     set ultimo_contato_em = now(), ultimo_ip = v_ip, versao_agente = coalesce(v_versao, a.versao_agente)
   where a.id = v_v.r_agente_id;

  if v_novas > 0 or v_desativadas > 0 then
    perform private.impressao_evento_registrar(v_v.r_empresa_id, v_v.r_agente_id, v_v.r_estacao_id, 'impressoras_sincronizadas', 'ok',
                                               format('novas=%s desativadas=%s ativas=%s', v_novas, v_desativadas, v_ativas), v_ip);
  end if;

  return jsonb_build_object(
    'ok',          true,
    'recebidas',   v_recebidas,
    'validas',     v_validas,
    'rejeitadas',  v_recebidas - v_validas,
    'novas',       v_novas,
    'alteradas',   v_alteradas,
    'desativadas', v_desativadas,
    'ativas',      v_ativas);
end;
$function$

-- public.impressao_configuracao_obter()
CREATE OR REPLACE FUNCTION public.impressao_configuracao_obter()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_agente      jsonb;
  v_destinos    jsonb;
  v_impressoras jsonb;
begin
  if not (private.perm_alguma(array['configuracoes','bar_configurar']::text[]) OR (private.empresa_tem_modulo('gastronomia') AND private.perm('gastronomia_configurar'))) then
    raise exception 'Você não tem permissão para ver as configurações de impressoras.' using errcode = '42501';
  end if;

  select jsonb_build_object(
           'conectado',         coalesce(bool_or(e.ativa and e.ultimo_contato_em > now() - interval '5 minutes'), false),
           'estacoes_ativas',   count(*) filter (where e.ativa),
           'ultimo_contato_em', max(e.ultimo_contato_em) filter (where e.ativa)
         )
    into v_agente
    from public.impressao_estacoes e
   where e.empresa_id = v_empresa;

  select coalesce(jsonb_agg(
           jsonb_build_object(
             'codigo',               d.codigo,
             'rotulo',               d.rotulo,
             'modulo_exigido',       d.modulo_exigido,
             'permissao_configurar', d.permissao_configurar,
             'ordem',                d.ordem,
             'pode_alterar',         private.gastronomia_impressao_permissao(d.permissao_configurar,d.codigo),
             'impressora_id',        a.impressora_id,
             'impressora',           case when i.id is null then null else jsonb_build_object(
                                       'id',                 i.id,
                                       'nome',               i.nome,
                                       'conexao',            i.conexao,
                                       'ip',                 host(i.ip),
                                       'porta',              i.porta,
                                       'porta_windows',      i.porta_windows,
                                       'status',             i.status,
                                       'ultima_deteccao_em', i.ultima_deteccao_em,
                                       'ativa',              i.ativa and e.ativa,
                                       'estacao_id',         e.id,
                                       'estacao_nome',       e.nome
                                     ) end
           ) order by d.ordem, d.codigo
         ), '[]'::jsonb)
    into v_destinos
    from public.impressao_destinos d
    left join public.impressao_destino_impressora a
           on a.empresa_id = v_empresa and a.destino_codigo = d.codigo
    left join public.impressoras i
           on i.empresa_id = a.empresa_id and i.id = a.impressora_id
    left join public.impressao_estacoes e
           on e.empresa_id = i.empresa_id and e.id = i.estacao_id
   where d.ativo
     and private.gastronomia_impressao_modulo(d.modulo_exigido,d.codigo);

  select coalesce(jsonb_agg(
           jsonb_build_object(
             'id',                 i.id,
             'nome',               i.nome,
             'conexao',            i.conexao,
             'ip',                 host(i.ip),
             'porta',              i.porta,
             'porta_windows',      i.porta_windows,
             'status',             i.status,
             'ultima_deteccao_em', i.ultima_deteccao_em,
             'estacao_id',         e.id,
             'estacao_nome',       e.nome
           ) order by e.nome, i.nome, i.id
         ), '[]'::jsonb)
    into v_impressoras
    from public.impressoras i
    join public.impressao_estacoes e on e.empresa_id = i.empresa_id and e.id = i.estacao_id
   where i.empresa_id = v_empresa and i.ativa and e.ativa;

  return jsonb_build_object('agente', v_agente, 'destinos', v_destinos, 'impressoras', v_impressoras);
end;
$function$

-- public.impressao_destino_definir(p_destino text, p_impressora_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_destino_definir(p_destino text, p_impressora_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_codigo  text := lower(btrim(coalesce(p_destino, '')));
  v_dest    record;
  v_imp     uuid;
begin
  if not (private.perm_alguma(array['configuracoes','bar_configurar']::text[]) OR (private.empresa_tem_modulo('gastronomia') AND private.perm('gastronomia_configurar'))) then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if v_codigo = '' then
    raise exception 'Informe o destino da impressão.' using errcode = '22023';
  end if;
  if p_impressora_id is null then
    raise exception 'Informe a impressora. Para remover a impressora de um destino, use a opção de limpar.' using errcode = '22023';
  end if;

  select d.codigo, d.modulo_exigido, d.permissao_configurar
    into v_dest
    from public.impressao_destinos d
   where d.codigo = v_codigo and d.ativo;
  if not found then
    raise exception 'Destino de impressão inválido.' using errcode = '22023';
  end if;

  -- módulo comercial (BAR e COZINHA exigem empresa_tem_modulo('bar'))
  if not private.gastronomia_impressao_modulo(v_dest.modulo_exigido,v_dest.codigo) then
    raise exception 'O módulo % não está ativo para esta empresa.', v_dest.modulo_exigido using errcode = '42501';
  end if;
  -- permissão funcional do destino (CAIXA/ADICIONAL: configuracoes; BAR/COZINHA: bar_configurar)
  if not private.gastronomia_impressao_permissao(v_dest.permissao_configurar,v_dest.codigo) then
    raise exception 'Você não tem permissão para configurar esta impressora.' using errcode = '42501';
  end if;

  -- a impressora precisa ser DESTA empresa, estar ativa e em estação ativa (FOR SHARE: não muda no meio)
  select i.id
    into v_imp
    from public.impressoras i
    join public.impressao_estacoes e on e.empresa_id = i.empresa_id and e.id = i.estacao_id
   where i.id = p_impressora_id and i.empresa_id = v_empresa and i.ativa and e.ativa
     for share of i;
  if v_imp is null then
    raise exception 'Impressora não encontrada ou indisponível.' using errcode = '22023';
  end if;

  insert into public.impressao_destino_impressora as a (empresa_id, destino_codigo, impressora_id, atualizado_por)
  values (v_empresa, v_dest.codigo, v_imp, (select auth.uid()))
  on conflict (empresa_id, destino_codigo) do update
     set impressora_id  = excluded.impressora_id,
         atualizado_por = excluded.atualizado_por;

  return jsonb_build_object('destino', v_dest.codigo, 'impressora_id', v_imp);
end;
$function$

-- public.impressao_destino_limpar(p_destino text)
CREATE OR REPLACE FUNCTION public.impressao_destino_limpar(p_destino text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_codigo  text := lower(btrim(coalesce(p_destino, '')));
  v_dest    record;
  v_qtd     integer;
begin
  if not (private.perm_alguma(array['configuracoes','bar_configurar']::text[]) OR (private.empresa_tem_modulo('gastronomia') AND private.perm('gastronomia_configurar'))) then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if v_codigo = '' then
    raise exception 'Informe o destino da impressão.' using errcode = '22023';
  end if;

  -- limpar não exige destino "ativo" (permite desfazer atribuição de destino desativado depois)
  select d.codigo, d.modulo_exigido, d.permissao_configurar
    into v_dest
    from public.impressao_destinos d
   where d.codigo = v_codigo;
  if not found then
    raise exception 'Destino de impressão inválido.' using errcode = '22023';
  end if;

  if not private.gastronomia_impressao_modulo(v_dest.modulo_exigido,v_dest.codigo) then
    raise exception 'O módulo % não está ativo para esta empresa.', v_dest.modulo_exigido using errcode = '42501';
  end if;
  if not private.gastronomia_impressao_permissao(v_dest.permissao_configurar,v_dest.codigo) then
    raise exception 'Você não tem permissão para configurar esta impressora.' using errcode = '42501';
  end if;

  delete from public.impressao_destino_impressora a
   where a.empresa_id = v_empresa and a.destino_codigo = v_dest.codigo;
  get diagnostics v_qtd = row_count;

  return v_qtd > 0;
end;
$function$

-- public.impressao_estacao_renomear(p_estacao_id uuid, p_nome text)
CREATE OR REPLACE FUNCTION public.impressao_estacao_renomear(p_estacao_id uuid, p_nome text)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_nome    text := private.impressao_texto_limpo(p_nome, 80);
  v_qtd     integer;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if p_estacao_id is null then
    raise exception 'Informe a estação.' using errcode = '22023';
  end if;
  if v_nome is null then
    raise exception 'Informe o nome da estação.' using errcode = '22023';
  end if;

  update public.impressao_estacoes e
     set nome = v_nome
   where e.id = p_estacao_id and e.empresa_id = v_empresa;
  get diagnostics v_qtd = row_count;
  if v_qtd = 0 then
    raise exception 'Estação não encontrada.' using errcode = '22023';
  end if;
  return true;
end;
$function$

-- public.impressao_estacao_revogar(p_estacao_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_estacao_revogar(p_estacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_ag_ids   uuid[];
  v_revogados integer := 0;
  v_ja       boolean := false;
  v_ativa    boolean;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if p_estacao_id is null then
    raise exception 'Informe a estação.' using errcode = '22023';
  end if;
  if not exists (select 1 from public.impressao_estacoes e where e.id = p_estacao_id and e.empresa_id = v_empresa) then
    raise exception 'Estação não encontrada.' using errcode = '22023';
  end if;

  -- ordem canônica de locks: agente -> estação (igual às RPCs do agente: sem deadlock)
  select coalesce(array_agg(a.id), '{}') into v_ag_ids
    from (select x.id from public.impressao_agentes x
           where x.empresa_id = v_empresa and x.estacao_id = p_estacao_id and x.status = 'ativo'
           for update) a;

  select e.ativa into v_ativa
    from public.impressao_estacoes e
   where e.id = p_estacao_id and e.empresa_id = v_empresa
   for update;

  update public.impressao_agentes a
     set status = 'revogado', revogado_em = now(), revogado_por = (select auth.uid()), revogado_motivo = 'admin',
         credencial_anterior_hash = null, credencial_anterior_valida_ate = null
   where a.empresa_id = v_empresa and a.estacao_id = p_estacao_id and a.status = 'ativo';
  get diagnostics v_revogados = row_count;

  if v_ativa then
    update public.impressao_estacoes e set ativa = false where e.id = p_estacao_id and e.empresa_id = v_empresa;
  else
    v_ja := (v_revogados = 0);
  end if;

  if v_revogados > 0 or v_ativa then
    perform private.impressao_evento_registrar(v_empresa, case when cardinality(v_ag_ids) > 0 then v_ag_ids[1] end,
                                               p_estacao_id, 'agente_revogado', 'ok', 'admin', null, (select auth.uid()));
  end if;

  return jsonb_build_object('ok', true, 'estacao_id', p_estacao_id, 'agentes_revogados', v_revogados, 'ja_revogada', v_ja);
end;
$function$

-- public.impressao_estacoes_listar()
CREATE OR REPLACE FUNCTION public.impressao_estacoes_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa    uuid := private.exigir_empresa_ativa();
  v_estacoes   jsonb;
  v_pendentes  jsonb;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'id',                      e.id,
           'nome',                    e.nome,
           'nome_computador',         e.nome_computador,
           'sistema_operacional',     e.sistema_operacional,
           'versao_agente',           e.versao_agente,
           'ativa',                   e.ativa,
           'conectada',               (e.ativa and ag.status = 'ativo'
                                       and e.ultimo_contato_em > now() - make_interval(secs => private.impressao_param('agente_conectado_segundos'))),
           'agente_status',           coalesce(ag.status, 'sem_agente'),
           'agente_pareado_em',       ag.criado_em,
           'ultimo_contato_em',       e.ultimo_contato_em,
           'ultima_sincronizacao_em', e.ultima_sincronizacao_em,
           'varredura_pendente',      (e.varredura_solicitada_em is not null
                                       and (e.ultima_sincronizacao_em is null or e.varredura_solicitada_em > e.ultima_sincronizacao_em)),
           'impressoras_ativas',      (select count(*) from public.impressoras i
                                        where i.empresa_id = e.empresa_id and i.estacao_id = e.id and i.ativa)
         ) order by e.nome, e.id), '[]'::jsonb)
    into v_estacoes
    from public.impressao_estacoes e
    left join lateral (
      select a.status, a.criado_em
        from public.impressao_agentes a
       where a.empresa_id = e.empresa_id and a.estacao_id = e.id
       order by (a.status = 'ativo') desc, a.criado_em desc
       limit 1) ag on true
   where e.empresa_id = v_empresa;

  select coalesce(jsonb_agg(jsonb_build_object(
           'pareamento_id',   p.id,
           'criado_em',       p.criado_em,
           'expira_em',       p.expira_em,
           'nome_sugerido',   p.nome_sugerido,
           'estacao_alvo_id', p.estacao_alvo_id
         ) order by p.criado_em desc), '[]'::jsonb)
    into v_pendentes
    from public.impressao_pareamentos p
   where p.empresa_id = v_empresa and p.status = 'pendente' and p.expira_em > now();

  return jsonb_build_object(
    'estacoes',              v_estacoes,
    'pareamentos_pendentes', v_pendentes,
    'limites', jsonb_build_object(
       'estacoes_ativas_max',      private.impressao_param('estacoes_ativas_max'),
       'estacoes_total_max',       private.impressao_param('estacoes_total_max'),
       'pareamentos_pendentes_max', private.impressao_param('pareamentos_pendentes_max'),
       'codigo_validade_segundos', private.impressao_param('codigo_validade_segundos'),
       'heartbeat_segundos',       private.impressao_param('heartbeat_segundos')));
end;
$function$

-- public.impressao_job_reenfileirar(p_job_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_job_reenfileirar(p_job_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_job     public.impressao_jobs%rowtype;
begin
  if not private.perm_alguma(array['configuracoes', 'bar_configurar']::text[]) then
    raise exception 'Você não tem permissão para reenviar impressões.' using errcode = '42501';
  end if;
  select j.* into v_job from public.impressao_jobs j where j.id = p_job_id and j.empresa_id = v_empresa for update;
  if not found then
    raise exception 'Impressão não encontrada.';
  end if;
  if v_job.status <> 'falhou' then
    raise exception 'Só é possível reenviar impressões que falharam.';
  end if;
  update public.impressao_jobs j
     set status = 'pendente', tentativas = 0, proxima_tentativa_em = now(),
         expira_em = now() + make_interval(mins => private.impressao_job_param('validade_minutos')),
         erro_codigo = null, erro_mensagem = null
   where j.id = v_job.id and j.empresa_id = v_empresa;
  return jsonb_build_object('ok', true, 'job_id', v_job.id);
end;
$function$

-- public.impressao_limite_consumir(p_chave text, p_max integer, p_janela_segundos integer)
CREATE OR REPLACE FUNCTION public.impressao_limite_consumir(p_chave text, p_max integer, p_janela_segundos integer)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_inicio timestamptz;
  v_cont   integer;
begin
  if p_chave is null or length(p_chave) not between 1 and 200
     or p_max is null or p_max not between 1 and 100000
     or p_janela_segundos is null or p_janela_segundos not between 1 and 86400 then
    return jsonb_build_object('ok', false, 'erro', 'dados_invalidos', 'permitido', false);
  end if;

  insert into public.impressao_limites as l (chave, janela_inicio, contagem)
  values (p_chave, now(), 1)
  on conflict (chave) do update
     set janela_inicio = case when l.janela_inicio <= now() - make_interval(secs => p_janela_segundos)
                              then now() else l.janela_inicio end,
         contagem      = case when l.janela_inicio <= now() - make_interval(secs => p_janela_segundos)
                              then 1 else least(l.contagem + 1, 1000000) end
  returning l.janela_inicio, l.contagem into v_inicio, v_cont;

  -- limpeza oportunista (≈1% das chamadas)
  if random() < 0.01 then
    delete from public.impressao_limites l
     where l.chave in (select x.chave from public.impressao_limites x
                        where x.janela_inicio < now() - interval '1 day'
                        order by x.janela_inicio limit 500 for update skip locked);
  end if;

  return jsonb_build_object(
    'ok',                  true,
    'permitido',           v_cont <= p_max,
    'contagem',            v_cont,
    'restante',            greatest(p_max - v_cont, 0),
    'retry_apos_segundos', greatest(1, ceil(extract(epoch from (v_inicio + make_interval(secs => p_janela_segundos) - now())))::integer));
end;
$function$

-- public.impressao_pareamento_cancelar(p_pareamento_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_pareamento_cancelar(p_pareamento_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_qtd     integer;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if p_pareamento_id is null then
    raise exception 'Informe o código de pareamento.' using errcode = '22023';
  end if;

  update public.impressao_pareamentos p
     set status = 'cancelado'
   where p.id = p_pareamento_id and p.empresa_id = v_empresa and p.status = 'pendente';
  get diagnostics v_qtd = row_count;

  if v_qtd > 0 then
    perform private.impressao_evento_registrar(v_empresa, null, null, 'pareamento_cancelado', 'ok', null, null, (select auth.uid()));
  end if;
  return v_qtd > 0;
end;
$function$

-- public.impressao_pareamento_consultar(p_pareamento_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_pareamento_consultar(p_pareamento_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_res     jsonb;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if p_pareamento_id is null then
    raise exception 'Informe o código de pareamento.' using errcode = '22023';
  end if;

  select jsonb_build_object(
           'pareamento_id', p.id,
           'status',        case when p.status = 'pendente' and p.expira_em <= now() then 'expirado' else p.status end,
           'criado_em',     p.criado_em,
           'expira_em',     p.expira_em,
           'usado_em',      p.usado_em,
           'estacao_id',    ag.estacao_id,
           'estacao_nome',  e.nome)
    into v_res
    from public.impressao_pareamentos p
    left join public.impressao_agentes ag on ag.empresa_id = p.empresa_id and ag.id = p.usado_por_agente_id
    left join public.impressao_estacoes e on e.empresa_id = ag.empresa_id and e.id = ag.estacao_id
   where p.id = p_pareamento_id and p.empresa_id = v_empresa;

  if v_res is null then
    raise exception 'Código de pareamento não encontrado.' using errcode = '22023';
  end if;
  return v_res;
end;
$function$

-- public.impressao_pareamento_gerar(p_nome text, p_estacao_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_pareamento_gerar(p_nome text DEFAULT NULL::text, p_estacao_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_nome      text := private.impressao_texto_limpo(p_nome, 80);
  v_ativas    integer;
  v_total     integer;
  v_pendentes integer;
  v_codigo    text;
  v_id        uuid;
  v_expira    timestamptz;
  v_tentativa integer := 0;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;

  -- serializa por empresa: o teto de códigos pendentes não pode ser furado por duas chamadas simultâneas
  perform pg_advisory_xact_lock(hashtextextended('impressao_pareamento:' || v_empresa::text, 0));
  perform private.impressao_limpeza_oportunista();

  if p_estacao_id is not null then
    if not exists (select 1 from public.impressao_estacoes e where e.id = p_estacao_id and e.empresa_id = v_empresa) then
      raise exception 'Estação não encontrada.' using errcode = '22023';
    end if;
    v_nome := null;   -- estação existente mantém o próprio nome
  else
    select count(*) filter (where e.ativa), count(*) into v_ativas, v_total
      from public.impressao_estacoes e where e.empresa_id = v_empresa;
    if v_ativas >= private.impressao_param('estacoes_ativas_max') then
      raise exception 'Limite de % estações ativas atingido. Revogue uma estação que não é mais usada.',
        private.impressao_param('estacoes_ativas_max') using errcode = '54000';
    end if;
    if v_total >= private.impressao_param('estacoes_total_max') then
      raise exception 'Limite de % estações cadastradas atingido. Reaproveite uma estação existente.',
        private.impressao_param('estacoes_total_max') using errcode = '54000';
    end if;
  end if;

  select count(*) into v_pendentes
    from public.impressao_pareamentos p
   where p.empresa_id = v_empresa and p.status = 'pendente' and p.expira_em > now();
  if v_pendentes >= private.impressao_param('pareamentos_pendentes_max') then
    raise exception 'Já existem % códigos de pareamento aguardando uso. Cancele um ou aguarde expirar.',
      private.impressao_param('pareamentos_pendentes_max') using errcode = '54000';
  end if;

  v_expira := now() + make_interval(secs => private.impressao_param('codigo_validade_segundos'));
  loop
    v_tentativa := v_tentativa + 1;
    v_codigo := private.impressao_codigo_gerar();
    begin
      insert into public.impressao_pareamentos (empresa_id, codigo_hash, nome_sugerido, estacao_alvo_id, criado_por, expira_em)
      values (v_empresa, private.impressao_codigo_hash(v_codigo), v_nome, p_estacao_id, (select auth.uid()), v_expira)
      returning id into v_id;
      exit;
    exception when unique_violation then
      if v_tentativa >= 5 then
        raise exception 'Não foi possível gerar um código único. Tente novamente.' using errcode = '55000';
      end if;
    end;
  end loop;

  perform private.impressao_evento_registrar(v_empresa, null, p_estacao_id, 'pareamento_gerado', 'ok',
                                             case when p_estacao_id is null then 'nova_estacao' else 'estacao_existente' end,
                                             null, (select auth.uid()));

  return jsonb_build_object(
    'pareamento_id',     v_id,
    'codigo',            left(v_codigo, 4) || '-' || right(v_codigo, 4),
    'expira_em',         v_expira,
    'validade_segundos', private.impressao_param('codigo_validade_segundos'));
end;
$function$

-- public.impressao_recibo_bar_enfileirar(p_pagamento_id uuid, p_reimpressao boolean)
CREATE OR REPLACE FUNCTION public.impressao_recibo_bar_enfileirar(p_pagamento_id uuid, p_reimpressao boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_pg        public.bar_pagamentos%rowtype;
  v_mesa      integer;
  v_nome      text;
  v_itens     jsonb;
  v_pag       jsonb;
  v_s         record;
  v_subtotal  numeric;
  v_desc      numeric;
  v_acr       numeric;
  v_taxa      numeric;
  v_total     numeric;
  v_pago      numeric;
  v_saldo     numeric;
  v_leg_desc  numeric;
  v_leg_acr   numeric;
  v_leg_taxa  numeric;
  v_chave     text;
  v_id        uuid;
  v_cfg       boolean;
  v_n         integer;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm_alguma(array['bar_caixa', 'configuracoes']::text[]) then
    raise exception 'Você não tem permissão para imprimir recibos do bar.' using errcode = '42501';
  end if;
  select p.* into v_pg from public.bar_pagamentos p where p.id = p_pagamento_id and p.empresa_id = v_empresa;
  if not found then
    raise exception 'Pagamento não encontrado.';
  end if;
  if v_pg.estornado then
    raise exception 'Este pagamento foi estornado; não há recibo para imprimir.';
  end if;

  select coalesce(e.nome, '') into v_nome from public.empresas e where e.id = v_empresa;
  select m.numero into v_mesa
    from public.bar_comandas c join public.bar_mesas m on m.empresa_id = c.empresa_id and m.id = c.mesa_id
   where c.empresa_id = v_empresa and c.id = v_pg.comanda_id;

  -- Fonte única de verdade financeira da comanda (a mesma da tela da mesa).
  select * into v_s from private.bar_comanda_saldo_calcular(v_pg.comanda_id, v_empresa);

  -- Itens efetivamente consumidos: tudo que NÃO foi cancelado, agrupado por produto e preço unitário.
  select coalesce(jsonb_agg(jsonb_build_object(
           'quantidade', trim_scale(g.qtd), 'nome', g.nome,
           'preco_unitario', g.preco, 'subtotal', round(g.qtd * g.preco, 2))
           order by g.primeiro, g.nome), '[]'::jsonb)
    into v_itens
    from (select p.nome, bi.preco_unitario as preco, sum(bi.quantidade) as qtd, min(bi.criado_em) as primeiro
            from public.bar_pedidos_itens bi
            join public.produtos p on p.empresa_id = bi.empresa_id and p.id = bi.produto_id
           where bi.empresa_id = v_empresa and bi.comanda_id = v_pg.comanda_id and bi.estornado = false
           group by bi.produto_id, p.nome, bi.preco_unitario) g;

  -- Pagamentos válidos (não estornados) da comanda, somados por forma.
  select coalesce(jsonb_agg(jsonb_build_object('forma', x.forma, 'valor', x.valor) order by x.primeiro, x.forma), '[]'::jsonb)
    into v_pag
    from (select f.forma_pagamento as forma, sum(f.valor) as valor, min(f.criado_em) as primeiro
            from public.bar_pagamentos_formas f
            join public.bar_pagamentos bp on bp.empresa_id = f.empresa_id and bp.id = f.pagamento_id
           where f.empresa_id = v_empresa and bp.comanda_id = v_pg.comanda_id and bp.estornado = false
           group by f.forma_pagamento) x;

  -- Ajustes: os de nível de comanda + os já embutidos em pagamentos "estilo antigo" (itens marcados),
  -- exatamente a composição de private.bar_comanda_saldo_calcular.
  select coalesce(sum(bp.desconto), 0), coalesce(sum(bp.acrescimo), 0), coalesce(sum(bp.taxa_servico), 0)
    into v_leg_desc, v_leg_acr, v_leg_taxa
    from public.bar_pagamentos bp
   where bp.empresa_id = v_empresa and bp.comanda_id = v_pg.comanda_id and bp.estornado = false
     and exists (select 1 from public.bar_pedidos_itens bpi
                  where bpi.pagamento_id = bp.id and bpi.empresa_id = v_empresa);

  v_subtotal := v_s.total_itens_consumido;
  v_desc     := v_s.desconto + v_leg_desc;
  v_acr      := v_s.acrescimo + v_leg_acr;
  v_taxa     := v_s.taxa_servico + v_leg_taxa;
  v_total    := v_s.total_final;
  v_pago     := v_s.total_pago;
  v_saldo    := greatest(v_s.saldo, 0);
  -- Se a decomposição não fechar (dado antigo atípico), imprime só o total: nunca um recibo que não bate.
  if round(v_subtotal - v_desc + v_acr + v_taxa, 2) <> round(v_total, 2) then
    v_subtotal := v_total; v_desc := 0; v_acr := 0; v_taxa := 0;
  end if;

  v_chave := 'recibo_bar:' || v_pg.id::text;
  if coalesce(p_reimpressao, false) then
    select count(*) into v_n from public.impressao_jobs j
     where j.empresa_id = v_empresa and j.chave_unica like v_chave || '%';
    v_chave := v_chave || ':r' || (v_n + 1)::text;
  end if;

  select exists (select 1 from public.impressao_destino_impressora a
                  where a.empresa_id = v_empresa and a.destino_codigo = 'caixa') into v_cfg;

  v_id := private.impressao_job_criar(
    v_empresa, 'caixa', 'recibo', v_chave,
    'Recibo - Mesa ' || coalesce(v_mesa::text, '?'),
    jsonb_build_object('versao', 2, 'tipo', 'recibo', 'empresa', v_nome, 'setor', 'CAIXA',
                       'mesa', v_mesa,
                       'data_hora', to_char(v_pg.criado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
                       'itens', v_itens,
                       'subtotal', v_subtotal, 'desconto', v_desc, 'acrescimo', v_acr, 'taxa_servico', v_taxa,
                       'total', v_total,
                       'pagamentos', v_pag,
                       'total_pago', v_pago, 'saldo_restante', v_saldo, 'parcial', (v_saldo > 0)),
    auth.uid());

  return jsonb_build_object('ok', true, 'job_id', v_id, 'impressora_configurada', v_cfg);
end;
$function$

-- public.impressao_recibo_venda_enfileirar(p_venda_id uuid, p_reimpressao boolean)
CREATE OR REPLACE FUNCTION public.impressao_recibo_venda_enfileirar(p_venda_id uuid, p_reimpressao boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_venda   public.vendas%rowtype;
  v_nome    text;
  v_itens   jsonb;
  v_pag     jsonb;
  v_chave   text;
  v_id      uuid;
  v_cfg     boolean;
  v_n       integer;
begin
  if not private.perm_alguma(array['pdv', 'bar_caixa', 'configuracoes']::text[]) then
    raise exception 'Você não tem permissão para imprimir recibos.' using errcode = '42501';
  end if;
  select v.* into v_venda from public.vendas v where v.id = p_venda_id and v.empresa_id = v_empresa;
  if not found then
    raise exception 'Venda não encontrada.';
  end if;

  select coalesce(e.nome, '') into v_nome from public.empresas e where e.id = v_empresa;
  select coalesce(jsonb_agg(jsonb_build_object(
           'quantidade', trim_scale(iv.quantidade), 'nome', p.nome,
           'preco_unitario', iv.preco_unitario, 'subtotal', iv.subtotal) order by iv.id), '[]'::jsonb)
    into v_itens
    from public.itens_venda iv
    join public.produtos p on p.empresa_id = iv.empresa_id and p.id = iv.produto_id
   where iv.empresa_id = v_empresa and iv.venda_id = v_venda.id;

  select coalesce(jsonb_agg(jsonb_build_object('forma', vp.forma_pagamento, 'valor', vp.valor) order by vp.ordem), '[]'::jsonb)
    into v_pag
    from public.vendas_pagamentos vp where vp.empresa_id = v_empresa and vp.venda_id = v_venda.id;
  if jsonb_array_length(v_pag) = 0 then
    v_pag := jsonb_build_array(jsonb_build_object('forma', v_venda.forma_pagamento, 'valor', v_venda.total));
  end if;

  v_chave := 'recibo_venda:' || v_venda.id::text;
  if coalesce(p_reimpressao, false) then
    select count(*) into v_n from public.impressao_jobs j
     where j.empresa_id = v_empresa and j.chave_unica like v_chave || '%';
    v_chave := v_chave || ':r' || (v_n + 1)::text;
  end if;

  select exists (select 1 from public.impressao_destino_impressora a
                  where a.empresa_id = v_empresa and a.destino_codigo = 'caixa') into v_cfg;

  v_id := private.impressao_job_criar(
    v_empresa, 'caixa', 'recibo', v_chave,
    'Recibo - Venda ' || v_venda.numero_venda::text,
    jsonb_build_object('versao', 1, 'tipo', 'recibo', 'empresa', v_nome, 'setor', 'CAIXA',
                       'venda', v_venda.numero_venda,
                       'data_hora', to_char(v_venda.criado_em at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
                       'itens', v_itens, 'total', v_venda.total, 'pagamentos', v_pag),
    auth.uid());

  return jsonb_build_object('ok', true, 'job_id', v_id, 'impressora_configurada', v_cfg);
end;
$function$

-- public.impressao_relatorio_mesa_enfileirar(p_comanda_id uuid, p_desconto numeric, p_acrescimo numeric, p_taxa_servico numeric)
CREATE OR REPLACE FUNCTION public.impressao_relatorio_mesa_enfileirar(p_comanda_id uuid, p_desconto numeric DEFAULT NULL::numeric, p_acrescimo numeric DEFAULT NULL::numeric, p_taxa_servico numeric DEFAULT NULL::numeric)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c_versao_minima constant text := '1.2.0';
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_cmd       public.bar_comandas%rowtype;
  v_mesa      integer;
  v_nome      text;
  v_sal       record;
  v_itens     jsonb;
  v_linhas    integer;
  v_base      numeric;
  v_desc      numeric;
  v_acre      numeric;
  v_taxa      numeric;
  v_total     numeric;
  v_pago      numeric;
  v_falta     numeric;
  v_impressora uuid;
  v_estacao   uuid;
  v_versao    text;
  v_payload   jsonb;
  v_chave     text;
  v_id        uuid;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm_alguma(array['bar_mesas', 'bar_pedidos', 'bar_caixa', 'bar_configurar']::text[]) then
    raise exception 'Você não tem permissão para imprimir o relatório da mesa.' using errcode = '42501';
  end if;

  select c.* into v_cmd from public.bar_comandas c where c.id = p_comanda_id and c.empresa_id = v_empresa;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  if v_cmd.status <> 'aberta' then
    raise exception 'Esta mesa não está mais aberta; o relatório da mesa só pode ser impresso com a mesa aberta.';
  end if;

  -- ajustes digitados na tela e ainda nao gravados (opcionais): valores validos e nao negativos
  if coalesce(p_desconto, 0) < 0 or coalesce(p_acrescimo, 0) < 0 or coalesce(p_taxa_servico, 0) < 0 then
    raise exception 'Desconto, acréscimo e taxa de serviço não podem ser negativos.';
  end if;
  if coalesce(p_desconto, 0) > 9999999999 or coalesce(p_acrescimo, 0) > 9999999999 or coalesce(p_taxa_servico, 0) > 9999999999 then
    raise exception 'Valor de ajuste inválido.';
  end if;

  select m.numero into v_mesa from public.bar_mesas m where m.empresa_id = v_empresa and m.id = v_cmd.mesa_id;
  select coalesce(e.nome, '') into v_nome from public.empresas e where e.id = v_empresa;

  -- itens NAO estornados (cancelados ficam de fora): produtos simples iguais (mesmo produto, preco e observacao) sao somados;
  -- compostos (com escolhas) ficam em linhas proprias para manter as escolhas.
  with base as (
    select i.id, i.criado_em, i.produto_id, pr.nome, i.quantidade, i.preco_unitario,
           nullif(btrim(coalesce(i.observacao, '')), '') as obs,
           (select jsonb_agg(jsonb_build_object(
                     'quantidade', trim_scale(e.quantidade),
                     'nome',       e.produto_nome,
                     'grupo',      e.grupo_nome) order by e.grupo_nome, e.produto_nome)
              from public.bar_pedidos_itens_escolhas e
             where e.empresa_id = i.empresa_id and e.pedido_item_id = i.id) as filhos
      from public.bar_pedidos_itens i
      join public.produtos pr on pr.empresa_id = i.empresa_id and pr.id = i.produto_id
     where i.empresa_id = v_empresa and i.comanda_id = p_comanda_id and i.estornado = false
  ),
  linhas as (
    select min(b.criado_em) as o1, 0 as o2,
           sum(b.quantidade) as qtd, b.nome, b.preco_unitario, b.obs, null::jsonb as filhos
      from base b
     where b.filhos is null
     group by b.produto_id, b.nome, b.preco_unitario, b.obs
    union all
    select b.criado_em, 1, b.quantidade, b.nome, b.preco_unitario, b.obs, b.filhos
      from base b
     where b.filhos is not null
  )
  select coalesce(jsonb_agg(jsonb_strip_nulls(jsonb_build_object(
           'quantidade',     trim_scale(l.qtd),
           'nome',           l.nome,
           'observacao',     l.obs,
           'preco_unitario', l.preco_unitario,
           'subtotal',       round(l.qtd * l.preco_unitario, 2),
           'filhos',         l.filhos)) order by l.o1, l.o2, l.nome), '[]'::jsonb),
         count(*)::integer
    into v_itens, v_linhas
    from linhas l;

  if v_linhas = 0 then
    raise exception 'Esta mesa ainda não tem itens lançados para imprimir.';
  end if;
  if v_linhas > 200 then
    raise exception 'A mesa tem itens demais para um único relatório (% linhas; máximo 200).', v_linhas;
  end if;

  -- totais: MESMA fonte de verdade da tela (bar_comanda_saldo_calcular), trocando so os ajustes digitados e ainda nao gravados
  select * into v_sal from private.bar_comanda_saldo_calcular(p_comanda_id, v_empresa);
  v_base  := round(v_sal.total_pago_estilo_antigo + v_sal.itens_pendentes_subtotal, 2);
  v_desc  := round(coalesce(p_desconto,     v_sal.desconto),      2);
  v_acre  := round(coalesce(p_acrescimo,    v_sal.acrescimo),     2);
  v_taxa  := round(coalesce(p_taxa_servico, v_sal.taxa_servico),  2);
  if v_desc > v_base + v_acre + v_taxa then
    raise exception 'O desconto não pode ser maior que o total da mesa.';
  end if;
  v_total := round(v_base - v_desc + v_acre + v_taxa, 2);
  v_pago  := v_sal.total_pago;
  v_falta := greatest(round(v_total - v_pago, 2), 0);

  -- destino Caixa: precisa de impressora configurada
  select i.id, i.estacao_id into v_impressora, v_estacao
    from public.impressao_destino_impressora a
    join public.impressoras i on i.empresa_id = a.empresa_id and i.id = a.impressora_id
   where a.empresa_id = v_empresa and a.destino_codigo = 'caixa';
  if v_impressora is null then
    return jsonb_build_object('ok', false, 'motivo', 'sem_impressora',
      'mensagem', 'O destino Caixa não tem impressora configurada. Configure em Impressoras (Bar).');
  end if;

  -- compatibilidade: o tipo 'relatorio_mesa' so existe a partir do Florest Print Agent 1.2.0
  select coalesce(
           (select a.versao_agente from public.impressao_agentes a
             where a.empresa_id = v_empresa and a.estacao_id = v_estacao and a.status = 'ativo'
             order by a.ultimo_contato_em desc nulls last limit 1),
           (select s.versao_agente from public.impressao_estacoes s
             where s.empresa_id = v_empresa and s.id = v_estacao))
    into v_versao;
  if not private.impressao_versao_ge(v_versao, c_versao_minima) then
    return jsonb_build_object('ok', false, 'motivo', 'agente_desatualizado',
      'versao_agente', v_versao, 'versao_minima', c_versao_minima,
      'mensagem', 'O Florest Print Agent do computador da impressora do Caixa precisa ser atualizado para a versão '
                  || c_versao_minima || ' ou superior (versão atual: ' || coalesce(v_versao, 'desconhecida') || ').');
  end if;

  v_payload := jsonb_build_object(
    'versao',       1,
    'tipo',         'relatorio_mesa',
    'empresa',      v_nome,
    'setor',        'CAIXA',
    'mesa',         v_mesa,
    'data_hora',    to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI'),
    'itens',        v_itens,
    'subtotal',     v_base,
    'desconto',     v_desc,
    'acrescimo',    v_acre,
    'taxa_servico', v_taxa,
    'total',        v_total,
    'ja_pago',      v_pago,
    'falta_pagar',  v_falta);

  -- chave: cliques repetidos em ate 15 s com o MESMO conteudo viram um so papel; conteudo novo (item lancado) gera novo papel
  v_chave := 'relatorio_mesa:' || p_comanda_id::text || ':' || md5(v_payload::text) || ':' ||
             floor(extract(epoch from now()) / 15)::bigint::text;

  v_id := private.impressao_job_criar(
    v_empresa, 'caixa', 'relatorio_mesa', v_chave,
    'Relatório da Mesa ' || coalesce(v_mesa::text, '?'),
    v_payload, auth.uid());

  return jsonb_build_object('ok', true, 'job_id', v_id, 'impressora_configurada', true,
                            'mesa', v_mesa, 'total', v_total, 'linhas', v_linhas);
end;
$function$

-- public.impressao_teste_enfileirar(p_destino text)
CREATE OR REPLACE FUNCTION public.impressao_teste_enfileirar(p_destino text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_dest    public.impressao_destinos%rowtype;
  v_nome    text;
  v_cfg     boolean;
  v_id      uuid;
  v_rotulo  text;
begin
  select d.* into v_dest from public.impressao_destinos d where d.codigo = p_destino and d.ativo;
  if not found or (not private.gastronomia_impressao_modulo(v_dest.modulo_exigido,v_dest.codigo)) then
    raise exception 'Destino de impressão inválido.';
  end if;
  if not private.gastronomia_impressao_permissao(v_dest.permissao_configurar,v_dest.codigo) then
    raise exception 'Você não tem permissão para testar a impressora deste destino.' using errcode = '42501';
  end if;
  if (select count(*) from public.impressao_jobs j
       where j.empresa_id = v_empresa and j.tipo = 'teste' and j.status in ('pendente', 'processando'))
     >= private.impressao_job_param('testes_pendentes_max') then
    raise exception 'Já existem testes de impressão aguardando. Espere o agente imprimir ou expirar.';
  end if;

  select e.nome into v_nome from public.empresas e where e.id = v_empresa;
  v_rotulo := upper(v_dest.rotulo);
  select exists (select 1 from public.impressao_destino_impressora a
                  where a.empresa_id = v_empresa and a.destino_codigo = p_destino) into v_cfg;

  v_id := private.impressao_job_criar(
    v_empresa, p_destino, 'teste', 'teste:' || gen_random_uuid()::text,
    'Teste de impressão - ' || upper(p_destino),
    jsonb_build_object('versao', 1, 'tipo', 'teste', 'empresa', coalesce(v_nome, ''),
                       'setor', upper(p_destino), 'rotulo', v_rotulo,
                       'data_hora', to_char(now() at time zone 'America/Sao_Paulo', 'DD/MM/YYYY HH24:MI')),
    auth.uid());

  return jsonb_build_object('ok', true, 'job_id', v_id, 'impressora_configurada', v_cfg);
end;
$function$

-- public.impressao_varredura_solicitar(p_estacao_id uuid)
CREATE OR REPLACE FUNCTION public.impressao_varredura_solicitar(p_estacao_id uuid DEFAULT NULL::uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_qtd     integer;
begin
  if not private.perm('configuracoes') then
    raise exception 'Você não tem permissão para configurar impressoras.' using errcode = '42501';
  end if;
  if p_estacao_id is not null
     and not exists (select 1 from public.impressao_estacoes e where e.id = p_estacao_id and e.empresa_id = v_empresa) then
    raise exception 'Estação não encontrada.' using errcode = '22023';
  end if;

  -- trava as estações em ordem de id: duas varreduras simultâneas da mesma empresa não se bloqueiam em ciclo
  update public.impressao_estacoes e
     set varredura_solicitada_em = now()
   where e.id in (select x.id
                    from public.impressao_estacoes x
                   where x.empresa_id = v_empresa
                     and x.ativa
                     and (p_estacao_id is null or x.id = p_estacao_id)
                     and exists (select 1 from public.impressao_agentes a
                                  where a.empresa_id = x.empresa_id and a.estacao_id = x.id and a.status = 'ativo')
                   order by x.id
                     for update of x)
     and e.empresa_id = v_empresa;
  get diagnostics v_qtd = row_count;
  return v_qtd;
end;
$function$

-- public.maria_acao_pendente_atual()
CREATE OR REPLACE FUNCTION public.maria_acao_pendente_atual()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_emp uuid := private.exigir_empresa_ativa(); r record;
begin
  select a.id, a.tipo, a.resumo, a.reforcada, a.expira_em into r from public.maria_acoes_pendentes a
   where a.empresa_id = v_emp and a.user_id = auth.uid() and a.status = 'pendente' and a.expira_em > now()
   order by a.criado_em desc limit 1;
  if not found then return jsonb_build_object('pendente', false); end if;
  return jsonb_build_object('pendente', true, 'acao_id', r.id, 'tipo', r.tipo, 'resumo', r.resumo,
                            'reforcada', r.reforcada, 'expira_em', r.expira_em);
end $function$

-- public.maria_acao_preparar(p_tipo text, p_params jsonb, p_interacao_id uuid)
CREATE OR REPLACE FUNCTION public.maria_acao_preparar(p_tipo text, p_params jsonb, p_interacao_id uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp uuid; v_uid uuid := auth.uid(); v_cfg jsonb; v_bl text; v_n jsonb; v_ttl integer; v_id uuid;
  v_tipo text := lower(btrim(coalesce(p_tipo, ''))); v_ref boolean; v_exp timestamptz; r record;
begin
  perform private.maria_exigir_servidor();
  v_emp := private.exigir_empresa_ativa();
  v_cfg := private.maria_config_efetiva(v_emp);
  if not (v_cfg->>'ativa')::boolean then
    return jsonb_build_object('ok', false, 'codigo', 'desativada', 'mensagem', 'A MARIA não está ativa para a sua empresa. Entre em contato com a Florest Sistemas.'); end if;
  if not (v_cfg->>'permite_acoes')::boolean then
    return jsonb_build_object('ok', false, 'codigo', 'acoes_indisponiveis', 'mensagem', 'Seu plano atual da MARIA não inclui a realização de ações. Entre em contato com a Florest Sistemas.'); end if;
  if p_params is null or jsonb_typeof(p_params) <> 'object' or pg_column_size(p_params) > 12000 then
    return jsonb_build_object('ok', false, 'codigo', 'validacao', 'mensagem', 'Não consegui entender os dados da ação. Pode repetir?'); end if;

  v_bl := private.maria_acao_bloqueio(v_tipo);
  if v_bl = 'tipo_invalido' then
    return jsonb_build_object('ok', false, 'codigo', 'tipo_invalido', 'mensagem', 'Essa operação não pode ser feita pela MARIA.'); end if;
  if v_bl is not null then
    perform private.maria_auditar(v_emp, v_uid, 'negada', null, v_tipo, null, null, false,
      case v_bl when 'sem_modulo' then 'Módulo ausente' else 'Sem permissão' end, p_interacao_id);
    return jsonb_build_object('ok', false, 'codigo', v_bl, 'mensagem',
      case v_bl when 'sem_modulo' then 'Esse recurso depende do módulo correspondente.'
                else 'Seu usuário não possui permissão para realizar essa operação.' end);
  end if;

  v_n := private.maria_acao_normalizar(v_emp, v_tipo, p_params);
  if v_n ? 'erro' then return jsonb_build_object('ok', false, 'codigo', 'validacao', 'mensagem', v_n->>'erro'); end if;
  if v_n ? 'ambiguo' then
    return jsonb_build_object('ok', false, 'codigo', 'ambiguo', 'campo', v_n->>'campo', 'candidatos', v_n->'candidatos',
      'mensagem', 'Encontrei mais de uma opção. Pergunte ao usuário qual deseja, sem escolher por conta própria.'); end if;

  v_ref := coalesce((v_n->>'reforcada')::boolean, false) or coalesce((private.maria_acao_requisitos(v_tipo)->>'reforcada')::boolean, false);
  select acao_ttl_minutos into v_ttl from public.maria_config_global where id;
  v_exp := now() + make_interval(mins => v_ttl);

  -- Só existe UMA ação pendente por usuário: as anteriores são encerradas (e auditadas).
  for r in
    update public.maria_acoes_pendentes a set
        status = case when a.expira_em <= now() then 'expirada' else 'cancelada' end,
        decidido_em = now(), erro = case when a.expira_em <= now() then 'Expirada' else 'Substituída por uma nova ação' end
      where a.empresa_id = v_emp and a.user_id = v_uid and a.status = 'pendente'
      returning a.id, a.tipo, a.parametros, a.status as novo_status
  loop
    perform private.maria_auditar(v_emp, v_uid, case when r.novo_status = 'expirada' then 'expirada' else 'substituida' end,
                                  r.id, r.tipo, r.parametros, null, false, null, p_interacao_id);
  end loop;

  insert into public.maria_acoes_pendentes (empresa_id, user_id, tipo, parametros, resumo, reforcada, expira_em, interacao_id)
  values (v_emp, v_uid, v_tipo, v_n->'params', left(v_n->>'resumo', 1500), v_ref, v_exp, p_interacao_id)
  returning id into v_id;
  perform private.maria_auditar(v_emp, v_uid, 'preparada', v_id, v_tipo, v_n->'params', null, false, null, p_interacao_id);

  return jsonb_build_object('ok', true, 'acao_id', v_id, 'tipo', v_tipo, 'resumo', v_n->>'resumo', 'reforcada', v_ref,
                            'expira_em', v_exp, 'validade_minutos', v_ttl);
end $function$

-- public.maria_acao_responder(p_acao_id uuid, p_decisao text, p_texto text)
CREATE OR REPLACE FUNCTION public.maria_acao_responder(p_acao_id uuid DEFAULT NULL::uuid, p_decisao text DEFAULT NULL::text, p_texto text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp uuid; v_uid uuid := auth.uid(); v_cfg jsonb; a public.maria_acoes_pendentes%rowtype;
  v_dec text := lower(btrim(coalesce(p_decisao, ''))); v_res jsonb; v_msg text; v_st text; v_code text; v_ret jsonb;
begin
  perform private.maria_exigir_servidor();
  v_emp := private.exigir_empresa_ativa();
  v_cfg := private.maria_config_efetiva(v_emp);

  select * into a from public.maria_acoes_pendentes
   where empresa_id = v_emp and user_id = v_uid and status = 'pendente'
     and (p_acao_id is null or id = p_acao_id)
   order by criado_em desc limit 1 for update;
  if not found then
    if p_acao_id is not null then
      select status into v_st from public.maria_acoes_pendentes where id = p_acao_id and empresa_id = v_emp and user_id = v_uid;
      return jsonb_build_object('tipo', 'indisponivel', 'status', v_st,
        'mensagem', 'Essa ação não está mais pendente' || coalesce(' (' || v_st || ')', '') || '. Se ainda quiser, peça novamente.');
    end if;
    return jsonb_build_object('tipo', 'sem_pendencia');
  end if;

  if v_dec not in ('confirmar', 'cancelar') then
    v_dec := coalesce(private.maria_interpretar_resposta(p_texto), '');
    if v_dec = '' then return jsonb_build_object('tipo', 'nao_e_resposta', 'acao_id', a.id, 'resumo', a.resumo); end if;
  end if;

  if a.expira_em <= now() then
    update public.maria_acoes_pendentes set status = 'expirada', decidido_em = now(), erro = 'Expirada' where id = a.id;
    perform private.maria_auditar(v_emp, v_uid, 'expirada', a.id, a.tipo, a.parametros, null, false, null, a.interacao_id);
    return jsonb_build_object('tipo', 'expirada', 'mensagem', 'O prazo para confirmar essa ação terminou. Peça novamente se ainda quiser fazê-la.');
  end if;

  if v_dec = 'cancelar' then
    update public.maria_acoes_pendentes set status = 'cancelada', decidido_em = now() where id = a.id;
    perform private.maria_auditar(v_emp, v_uid, 'cancelada', a.id, a.tipo, a.parametros, null, false, null, a.interacao_id);
    return jsonb_build_object('tipo', 'cancelada', 'mensagem', 'Tudo bem, cancelei. Nada foi alterado.');
  end if;

  -- confirmar
  if not (v_cfg->>'ativa')::boolean or not (v_cfg->>'permite_acoes')::boolean then
    return jsonb_build_object('tipo', 'bloqueada', 'mensagem', 'A MARIA não está habilitada para realizar ações na sua empresa. Entre em contato com a Florest Sistemas.');
  end if;
  if a.reforcada and private.maria_norm(btrim(coalesce(p_texto, ''))) <> 'confirmo' then
    return jsonb_build_object('tipo', 'reforco_necessario', 'acao_id', a.id, 'resumo', a.resumo,
      'mensagem', 'Esta ação é sensível. Para continuar, digite exatamente CONFIRMO. Para desistir, responda "cancelar".');
  end if;

  perform private.maria_auditar(v_emp, v_uid, 'confirmada', a.id, a.tipo, a.parametros, null, true, null, a.interacao_id);
  begin
    v_res := private.maria_acao_executar(v_emp, v_uid, a.id, a.tipo, a.parametros);
    update public.maria_acoes_pendentes set status = 'executada', decidido_em = now(), resultado = v_res where id = a.id;
    perform private.maria_auditar(v_emp, v_uid, 'executada', a.id, a.tipo, a.parametros, v_res, true, null, a.interacao_id);
    return jsonb_build_object('tipo', 'executada', 'mensagem', v_res->>'mensagem', 'registro_id', v_res->>'registro_id');
  exception when others then
    v_code := sqlstate;
    v_msg := case
      when sqlerrm = 'MARIA_SEM_MODULO' or (v_code = '42501' and sqlerrm ilike '%módulo%') then 'Esse recurso depende do módulo correspondente.'
      when v_code = '42501' then 'Seu usuário não possui permissão para realizar essa operação.'
      when v_code = 'P0001' then left(sqlerrm, 300)
      when v_code = '23505' then 'Já existe um registro com esses dados.'
      when v_code in ('23514','22003','22007','22P02') then 'Algum dos valores informados é inválido.'
      else 'Não foi possível concluir a operação. Nada foi alterado.' end;
    update public.maria_acoes_pendentes set status = 'erro', decidido_em = now(), erro = left(v_msg, 500) where id = a.id;
    perform private.maria_auditar(v_emp, v_uid, 'falhou', a.id, a.tipo, a.parametros, null, true, v_msg || ' [' || v_code || ']', a.interacao_id);
    return jsonb_build_object('tipo', 'falhou', 'mensagem', v_msg);
  end;
end $function$

-- public.maria_auditoria_minha(p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_auditoria_minha(p_limite integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_emp uuid := private.exigir_empresa_ativa(); v_lim integer := private.maria_lim(p_limite, 30, 100);
begin
  if not exists (select 1 from public.perfis where id = auth.uid() and papel = 'proprietario' and ativo) then
    raise exception 'Apenas o proprietário da empresa pode ver a auditoria da MARIA.' using errcode = '42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(x)) from (
    select quando, user_id, evento, tipo, parametros, resultado, confirmada, erro from public.maria_auditoria
     where empresa_id = v_emp and evento <> 'config_admin' order by quando desc, id desc limit v_lim) x), '[]'::jsonb);
end $function$

-- public.maria_bar_analise(p_foco text, p_inicio date, p_fim date, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_bar_analise(p_foco text DEFAULT 'agora'::text, p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_foco text := lower(btrim(coalesce(p_foco,'agora')));
  v_lim integer := private.maria_lim(p_limite, 10, 30);
  p record; ts_i timestamptz; ts_f timestamptz; v_itens jsonb; t record; v_extra jsonb := '{}'::jsonb;
  c_op constant text[] := array['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_configurar'];
  c_pg constant text[] := array['bar_caixa','bar_configurar','bar_estornar_pagamento','financeiro','relatorios','dashboard'];
begin
  if v_foco not in ('agora','periodo','produtos','horarios','pagamentos','destino') then
    raise exception 'Foco inválido para o Bar.';
  end if;
  if v_foco in ('agora','produtos','destino') then perform private.maria_exigir(c_op, 'bar');
  else perform private.maria_exigir(c_pg, 'bar'); end if;
  select * into p from private.maria_periodo(p_inicio, p_fim);
  ts_i := p.o_ini::timestamp at time zone 'America/Sao_Paulo';
  ts_f := (p.o_fim + 1)::timestamp at time zone 'America/Sao_Paulo';

  if v_foco = 'agora' then
    select count(*) filter (where status = 'ocupada') as ocupadas, count(*) as total,
           coalesce(sum(pessoas_atual) filter (where status = 'ocupada'),0) as pessoas into t
      from public.bar_mesas where empresa_id = v_emp;
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select m.numero as mesa, m.pessoas_atual as pessoas, m.aberta_em,
             round(extract(epoch from (now() - m.aberta_em)) / 60) as minutos_aberta,
             coalesce((select sum(i.quantidade * i.preco_unitario) from public.bar_pedidos_itens i
                        where i.empresa_id = v_emp and i.comanda_id = m.comanda_atual_id and not i.estornado and i.pagamento_id is null),0) as consumo_em_aberto
        from public.bar_mesas m where m.empresa_id = v_emp and m.status = 'ocupada'
       order by m.numero limit 60) x;
    return jsonb_build_object('foco', v_foco, 'mesas_total', t.total, 'mesas_ocupadas', t.ocupadas, 'pessoas_no_bar', t.pessoas,
      'consumo_total_em_aberto', (select coalesce(sum((e->>'consumo_em_aberto')::numeric),0) from jsonb_array_elements(v_itens) e),
      'mesas', v_itens);

  elsif v_foco = 'periodo' then
    select count(*) as comandas, coalesce(sum(bp.total),0) as total, coalesce(sum(bp.pessoas_liberadas),0) as pessoas,
           coalesce(sum(bp.taxa_servico),0) as taxa, coalesce(sum(bp.desconto),0) as desconto, coalesce(sum(bp.acrescimo),0) as acrescimo into t
      from public.bar_pagamentos bp
     where bp.empresa_id = v_emp and not bp.estornado and bp.criado_em >= ts_i and bp.criado_em < ts_f;
    return jsonb_build_object('foco', v_foco, 'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim),
      'pagamentos_registrados', t.comandas, 'total_recebido', t.total, 'pessoas_atendidas', t.pessoas,
      'ticket_medio_por_pagamento', case when t.comandas > 0 then round(t.total / t.comandas, 2) end,
      'ticket_medio_por_pessoa', case when t.pessoas > 0 then round(t.total / t.pessoas, 2) end,
      'taxa_servico_total', t.taxa, 'descontos_total', t.desconto, 'acrescimos_total', t.acrescimo);

  elsif v_foco = 'produtos' then
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select pr.nome as produto, sum(i.quantidade) as quantidade, sum(i.quantidade * i.preco_unitario) as valor,
             max(i.destino_operacional) as destino
        from public.bar_pedidos_itens i join public.produtos pr on pr.id = i.produto_id and pr.empresa_id = i.empresa_id
       where i.empresa_id = v_emp and not i.estornado and i.criado_em >= ts_i and i.criado_em < ts_f
       group by pr.nome order by sum(i.quantidade * i.preco_unitario) desc, pr.nome limit v_lim) x;
    return jsonb_build_object('foco', v_foco, 'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim), 'produtos', v_itens);

  elsif v_foco = 'horarios' then
    select coalesce(jsonb_agg(to_jsonb(x) order by x.hora), '[]'::jsonb) into v_itens from (
      select extract(hour from bp.criado_em at time zone 'America/Sao_Paulo')::int as hora, count(*) as pagamentos,
             sum(bp.total) as total, sum(bp.pessoas_liberadas) as pessoas
        from public.bar_pagamentos bp
       where bp.empresa_id = v_emp and not bp.estornado and bp.criado_em >= ts_i and bp.criado_em < ts_f group by 1) x;
    return jsonb_build_object('foco', v_foco, 'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim), 'por_hora', v_itens);

  elsif v_foco = 'pagamentos' then
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select f.forma_pagamento, sum(f.valor) as total, count(*) as quantidade
        from public.bar_pagamentos_formas f join public.bar_pagamentos bp on bp.id = f.pagamento_id and bp.empresa_id = f.empresa_id
       where f.empresa_id = v_emp and not bp.estornado and bp.criado_em >= ts_i and bp.criado_em < ts_f
       group by f.forma_pagamento order by sum(f.valor) desc) x;
    return jsonb_build_object('foco', v_foco, 'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim), 'formas_de_pagamento', v_itens);

  else -- destino (cozinha x bar)
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select i.destino_operacional as destino, count(*) as itens, sum(i.quantidade * i.preco_unitario) as valor,
             coalesce(sum(i.quantidade * i.preco_unitario) filter (where i.pagamento_id is null),0) as ainda_em_aberto
        from public.bar_pedidos_itens i
       where i.empresa_id = v_emp and not i.estornado and i.criado_em >= ts_i and i.criado_em < ts_f
       group by i.destino_operacional order by 3 desc) x;
    return jsonb_build_object('foco', v_foco, 'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim), 'por_destino', v_itens);
  end if;
end $function$

-- public.maria_buscar_produto(p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_buscar_produto(p_busca text, p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_busca text;
  v_limite integer;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not (
    private.perm('produtos')
    or private.perm('estoque')
    or private.perm('pdv')
  ) then
    raise exception 'Usuário sem permissão para consultar produtos.';
  end if;

  v_busca := trim(coalesce(p_busca,''));

  if length(v_busca) < 2 then
    raise exception 'Informe pelo menos 2 caracteres para buscar.';
  end if;

  v_limite := greatest(1, least(coalesce(p_limite,10),50));

  select coalesce(
    jsonb_agg(to_jsonb(x)),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      id,
      codigo,
      nome,
      gtin,
      unidade_comercial,
      preco_venda,
      quantidade_estoque,
      estoque_minimo,
      categoria,
      tipo_fiscal,
      ncm,
      cest
    from public.produtos
    where empresa_id = v_empresa_id
      and (
        nome ilike '%' || v_busca || '%'
        or codigo ilike '%' || v_busca || '%'
        or gtin ilike '%' || v_busca || '%'
      )
    order by
      case
        when gtin = v_busca then 0
        when codigo = v_busca then 1
        when lower(nome) = lower(v_busca) then 2
        else 3
      end,
      nome
    limit v_limite
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_cliente_detalhe(p_cliente_id uuid, p_busca text, p_dias integer)
CREATE OR REPLACE FUNCTION public.maria_cliente_detalhe(p_cliente_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_dias integer DEFAULT 365)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_dias integer := least(greatest(coalesce(p_dias,365),1),1095);
  v_id uuid; v_cand jsonb; c public.clientes%rowtype;
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,365),1),1095));
  tot record; per record; v_top jsonb; v_ult jsonb; v_cr record; v_vend boolean;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  perform private.maria_exigir(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']);
  select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_cliente(v_emp, p_cliente_id, p_busca);
  if v_cand is not null then return jsonb_build_object('ambiguo', true, 'mensagem', 'Há mais de um cliente com esse nome. Pergunte ao usuário qual deles.', 'candidatos', v_cand); end if;
  if v_id is null then return jsonb_build_object('encontrado', false); end if;
  select * into c from public.clientes where id = v_id and empresa_id = v_emp;
  v_vend := private.perm_alguma(array['pdv','dashboard','financeiro','fiscal','relatorios']);

  if not v_vend then
    return jsonb_build_object('encontrado', true, 'cliente', jsonb_build_object('id', c.id, 'nome', c.nome, 'telefone', c.telefone,
      'email', c.email, 'cidade', c.cidade, 'uf', c.uf, 'cliente_desde', c.criado_em),
      'observacao', 'O usuário não tem permissão para ver o histórico de compras.');
  end if;

  select count(*) as compras, coalesce(sum(total),0) as total, min(criado_em) as primeira, max(criado_em) as ultima into tot
    from public.vendas where empresa_id = v_emp and cliente_id = v_id and cancelada_em is null;
  select count(*) as compras, coalesce(sum(total),0) as total into per
    from public.vendas where empresa_id = v_emp and cliente_id = v_id and cancelada_em is null and criado_em >= v_ts;

  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_top from (
    select p.nome as produto, sum(i.quantidade) as quantidade, sum(i.subtotal) as valor
      from public.itens_venda i join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
      join public.produtos p on p.id = i.produto_id and p.empresa_id = i.empresa_id
     where v.empresa_id = v_emp and v.cliente_id = v_id and v.cancelada_em is null and v.criado_em >= v_ts
     group by p.nome order by sum(i.subtotal) desc nulls last limit 5) x;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_ult from (
    select numero_venda, criado_em, total, forma_pagamento from public.vendas
     where empresa_id = v_emp and cliente_id = v_id and cancelada_em is null order by criado_em desc limit 5) x;

  select coalesce(sum(saldo_aberto),0) as aberto into v_cr from public.contas_receber
   where empresa_id = v_emp and cliente_id = v_id and status in ('aberto','parcialmente_pago') and cancelado_em is null;

  return jsonb_build_object('encontrado', true,
    'cliente', jsonb_build_object('id', c.id, 'nome', c.nome, 'telefone', c.telefone, 'email', c.email,
                                  'cidade', c.cidade, 'uf', c.uf, 'cliente_desde', c.criado_em),
    'historico_total', jsonb_build_object('compras', tot.compras, 'total_comprado', tot.total,
        'ticket_medio', case when tot.compras > 0 then round(tot.total / tot.compras, 2) end,
        'primeira_compra', tot.primeira, 'ultima_compra', tot.ultima,
        'dias_desde_ultima_compra', case when tot.ultima is not null then v_hoje - (tot.ultima at time zone 'America/Sao_Paulo')::date end),
    'periodo', jsonb_build_object('dias', v_dias, 'compras', per.compras, 'total', per.total,
        'ticket_medio', case when per.compras > 0 then round(per.total / per.compras, 2) end),
    'produtos_mais_comprados', v_top, 'ultimas_compras', v_ult,
    'contas_a_receber_em_aberto', v_cr.aberto);
end $function$

-- public.maria_clientes_buscar(p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_clientes_buscar(p_busca text, p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_pad text := private.maria_like(p_busca);
  v_dig text := regexp_replace(coalesce(p_busca,''), '\D', '', 'g');
  v_lim integer := private.maria_lim(p_limite, 10, 25);
  v_vend boolean; v_itens jsonb; v_n integer;
begin
  perform private.maria_exigir(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']);
  if length(btrim(coalesce(p_busca,''))) < 2 then raise exception 'Informe pelo menos 2 caracteres para buscar o cliente.'; end if;
  v_vend := private.perm_alguma(array['pdv','dashboard','financeiro','fiscal','relatorios']);

  select count(*) into v_n from public.clientes c
   where c.empresa_id = v_emp and (private.maria_norm(c.nome) like v_pad escape '\'
      or (length(v_dig) >= 4 and (regexp_replace(coalesce(c.telefone,''),'\D','','g') like '%'||v_dig||'%'
                                  or regexp_replace(coalesce(c.cpf,''),'\D','','g') = v_dig)));

  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
    select c.id, c.nome, c.telefone, c.cidade,
           case when v_vend then s.compras end as compras,
           case when v_vend then s.total end as total_comprado,
           case when v_vend then s.ultima end as ultima_compra
      from public.clientes c
      left join lateral (select count(*) as compras, coalesce(sum(v.total),0) as total, max(v.criado_em) as ultima
                           from public.vendas v where v.empresa_id = c.empresa_id and v.cliente_id = c.id and v.cancelada_em is null) s on v_vend
     where c.empresa_id = v_emp and (private.maria_norm(c.nome) like v_pad escape '\'
        or (length(v_dig) >= 4 and (regexp_replace(coalesce(c.telefone,''),'\D','','g') like '%'||v_dig||'%'
                                    or regexp_replace(coalesce(c.cpf,''),'\D','','g') = v_dig)))
     order by c.nome, c.id limit v_lim) x;

  return jsonb_build_object('total_encontrados', v_n, 'exibindo', jsonb_array_length(v_itens),
                            'ambiguo', v_n > 1, 'clientes', v_itens);
end $function$

-- public.maria_clientes_ranking(p_dias integer, p_limite integer, p_ordem text)
CREATE OR REPLACE FUNCTION public.maria_clientes_ranking(p_dias integer DEFAULT 90, p_limite integer DEFAULT 10, p_ordem text DEFAULT 'valor'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_dias integer := least(greatest(coalesce(p_dias,90),1),731);
  v_lim integer := private.maria_lim(p_limite, 10, 30);
  v_ord text := lower(btrim(coalesce(p_ordem,'valor')));
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,90),1),731));
  v_itens jsonb; v_sem numeric;
begin
  perform private.maria_exigir(array['pdv','dashboard','financeiro','fiscal','relatorios']);
  perform private.maria_exigir(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']);
  if v_ord not in ('valor','compras','ticket') then raise exception 'Ordenação inválida (use valor, compras ou ticket).'; end if;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
    select c.id, c.nome, count(*) as compras, sum(v.total) as total, round(sum(v.total) / count(*), 2) as ticket_medio,
           max(v.criado_em) as ultima_compra
      from public.vendas v join public.clientes c on c.id = v.cliente_id and c.empresa_id = v.empresa_id
     where v.empresa_id = v_emp and v.cancelada_em is null and v.criado_em >= v_ts
     group by c.id, c.nome
     order by case v_ord when 'valor' then sum(v.total) when 'compras' then count(*)::numeric else sum(v.total) / count(*) end desc, c.nome
     limit v_lim) x;
  select coalesce(sum(total),0) into v_sem from public.vendas
   where empresa_id = v_emp and cancelada_em is null and criado_em >= v_ts and cliente_id is null;
  return jsonb_build_object('dias', v_dias, 'ordenado_por', v_ord, 'clientes', v_itens,
                            'vendas_sem_cliente_identificado_total', v_sem);
end $function$

-- public.maria_clientes_situacao(p_tipo text, p_dias integer, p_min_compras integer, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_clientes_situacao(p_tipo text, p_dias integer DEFAULT 60, p_min_compras integer DEFAULT 2, p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_tipo text := lower(btrim(coalesce(p_tipo,'')));
  v_dias integer := least(greatest(coalesce(p_dias,60),1),1095);
  v_min integer := least(greatest(coalesce(p_min_compras,2),2),100);
  v_lim integer := private.maria_lim(p_limite, 20, 50);
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,60),1),1095));
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_itens jsonb; v_n integer;
begin
  perform private.maria_exigir(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']);
  if v_tipo not in ('inativos','novos','recorrentes','sem_compra') then
    raise exception 'Tipo inválido (use inativos, novos, recorrentes ou sem_compra).';
  end if;
  if v_tipo <> 'novos' then
    perform private.maria_exigir(array['pdv','dashboard','financeiro','fiscal','relatorios']);
  end if;

  if v_tipo = 'novos' then
    select count(*) into v_n from public.clientes where empresa_id = v_emp and criado_em >= v_ts;
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select id, nome, telefone, cidade, criado_em as cadastrado_em from public.clientes
       where empresa_id = v_emp and criado_em >= v_ts order by criado_em desc limit v_lim) x;
  elsif v_tipo = 'inativos' then
    with u as (select v.cliente_id, max(v.criado_em) as ultima, count(*) as compras, sum(v.total) as total
                 from public.vendas v where v.empresa_id = v_emp and v.cancelada_em is null and v.cliente_id is not null
                group by v.cliente_id having max(v.criado_em) < v_ts)
    select (select count(*) from u),
           coalesce((select jsonb_agg(to_jsonb(x)) from (
              select c.id, c.nome, c.telefone, u.compras, u.total as total_comprado, u.ultima as ultima_compra,
                     v_hoje - (u.ultima at time zone 'America/Sao_Paulo')::date as dias_sem_comprar
                from u join public.clientes c on c.id = u.cliente_id and c.empresa_id = v_emp
               order by u.total desc, c.nome limit v_lim) x), '[]'::jsonb)
      into v_n, v_itens;
  elsif v_tipo = 'recorrentes' then
    with u as (select v.cliente_id, count(*) as compras, sum(v.total) as total, max(v.criado_em) as ultima
                 from public.vendas v where v.empresa_id = v_emp and v.cancelada_em is null and v.cliente_id is not null and v.criado_em >= v_ts
                group by v.cliente_id having count(*) >= v_min)
    select (select count(*) from u),
           coalesce((select jsonb_agg(to_jsonb(x)) from (
              select c.id, c.nome, u.compras, u.total, round(u.total / u.compras, 2) as ticket_medio, u.ultima as ultima_compra
                from u join public.clientes c on c.id = u.cliente_id and c.empresa_id = v_emp
               order by u.compras desc, u.total desc limit v_lim) x), '[]'::jsonb)
      into v_n, v_itens;
  else -- sem_compra
    select count(*) into v_n from public.clientes c where c.empresa_id = v_emp
       and not exists (select 1 from public.vendas v where v.empresa_id = c.empresa_id and v.cliente_id = c.id and v.cancelada_em is null);
    select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
      select c.id, c.nome, c.telefone, c.criado_em as cadastrado_em from public.clientes c
       where c.empresa_id = v_emp
         and not exists (select 1 from public.vendas v where v.empresa_id = c.empresa_id and v.cliente_id = c.id and v.cancelada_em is null)
       order by c.criado_em desc limit v_lim) x;
  end if;
  return jsonb_build_object('tipo', v_tipo, 'dias', v_dias, 'total', v_n, 'exibindo', jsonb_array_length(v_itens), 'clientes', v_itens);
end $function$

-- public.maria_comparar_clientes(p_clientes text[], p_dias integer)
CREATE OR REPLACE FUNCTION public.maria_comparar_clientes(p_clientes text[], p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_dias integer := least(greatest(coalesce(p_dias,90),1),731);
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,90),1),731));
  v_nome text; v_id uuid; v_cand jsonb; v_res jsonb := '[]'::jsonb; s record; v_n integer := 0;
begin
  perform private.maria_exigir(array['pdv','dashboard','financeiro','fiscal','relatorios']);
  perform private.maria_exigir(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']);
  if p_clientes is null or array_length(p_clientes,1) is null then raise exception 'Informe os clientes a comparar.'; end if;
  if array_length(p_clientes,1) > 5 then raise exception 'Compare no máximo 5 clientes por vez.'; end if;
  foreach v_nome in array p_clientes loop
    v_n := v_n + 1;
    select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_cliente(v_emp, null, left(v_nome, 120));
    if v_cand is not null then
      v_res := v_res || jsonb_build_array(jsonb_build_object('pesquisado', left(v_nome,120), 'ambiguo', true, 'candidatos', v_cand));
    elsif v_id is null then
      v_res := v_res || jsonb_build_array(jsonb_build_object('pesquisado', left(v_nome,120), 'encontrado', false));
    else
      select c.nome, count(v.id) as compras, coalesce(sum(v.total),0) as total, max(v.criado_em) as ultima into s
        from public.clientes c left join public.vendas v on v.empresa_id = c.empresa_id and v.cliente_id = c.id
             and v.cancelada_em is null and v.criado_em >= v_ts
       where c.id = v_id and c.empresa_id = v_emp group by c.nome;
      v_res := v_res || jsonb_build_array(jsonb_build_object('pesquisado', left(v_nome,120), 'encontrado', true, 'id', v_id,
          'nome', s.nome, 'compras', s.compras, 'total', s.total,
          'ticket_medio', case when s.compras > 0 then round(s.total / s.compras, 2) end, 'ultima_compra', s.ultima));
    end if;
  end loop;
  return jsonb_build_object('dias', v_dias, 'clientes', v_res);
end $function$

-- public.maria_comparar_periodos(p_a_inicio date, p_a_fim date, p_b_inicio date, p_b_fim date)
CREATE OR REPLACE FUNCTION public.maria_comparar_periodos(p_a_inicio date DEFAULT NULL::date, p_a_fim date DEFAULT NULL::date, p_b_inicio date DEFAULT NULL::date, p_b_fim date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  a_ini date; a_fim date; b_ini date; b_fim date;
  va record; vb record; da numeric; db numeric;
begin
  perform private.maria_exigir(array['financeiro','relatorios']);
  if p_a_inicio is null and p_a_fim is null then
    a_ini := date_trunc('month', v_hoje)::date; a_fim := v_hoje;
  else select o_ini, o_fim into a_ini, a_fim from private.maria_periodo(p_a_inicio, p_a_fim); end if;
  if p_b_inicio is null and p_b_fim is null then
    -- mesmo recorte de dias do mês anterior (comparação justa)
    b_ini := (date_trunc('month', a_ini) - interval '1 month')::date;
    b_fim := least(b_ini + (a_fim - a_ini), (date_trunc('month', a_ini) - interval '1 day')::date);
  else select o_ini, o_fim into b_ini, b_fim from private.maria_periodo(p_b_inicio, p_b_fim); end if;

  select coalesce(sum(v.total),0) as total, count(*) as qtd into va from public.vendas v
   where v.empresa_id = v_emp and v.cancelada_em is null
     and v.criado_em >= a_ini::timestamp at time zone 'America/Sao_Paulo'
     and v.criado_em <  (a_fim + 1)::timestamp at time zone 'America/Sao_Paulo';
  select coalesce(sum(v.total),0) as total, count(*) as qtd into vb from public.vendas v
   where v.empresa_id = v_emp and v.cancelada_em is null
     and v.criado_em >= b_ini::timestamp at time zone 'America/Sao_Paulo'
     and v.criado_em <  (b_fim + 1)::timestamp at time zone 'America/Sao_Paulo';
  select coalesce(sum(valor),0) into da from public.despesas where empresa_id = v_emp and data between a_ini and a_fim;
  select coalesce(sum(valor),0) into db from public.despesas where empresa_id = v_emp and data between b_ini and b_fim;

  return jsonb_build_object(
    'periodo_a', jsonb_build_object('inicio', a_ini, 'fim', a_fim, 'vendas', va.total, 'quantidade_vendas', va.qtd,
        'despesas_cadastradas', da, 'resultado_operacional', va.total - da),
    'periodo_b', jsonb_build_object('inicio', b_ini, 'fim', b_fim, 'vendas', vb.total, 'quantidade_vendas', vb.qtd,
        'despesas_cadastradas', db, 'resultado_operacional', vb.total - db),
    'variacao_percentual_a_sobre_b', jsonb_build_object(
        'vendas', case when vb.total > 0 then round((va.total - vb.total) / vb.total * 100, 1) end,
        'despesas', case when db > 0 then round((da - db) / db * 100, 1) end,
        'resultado_operacional', case when (vb.total - db) <> 0 then round(((va.total - da) - (vb.total - db)) / abs(vb.total - db) * 100, 1) end),
    'observacao', 'Resultado operacional = vendas - despesas cadastradas; não é lucro líquido.');
end $function$

-- public.maria_comparar_produtos(p_produtos text[], p_dias integer)
CREATE OR REPLACE FUNCTION public.maria_comparar_produtos(p_produtos text[], p_dias integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Sem permissão para consultar vendas';
  end if;

  if p_produtos is null
     or coalesce(array_length(p_produtos, 1), 0) = 0 then
    raise exception 'Informe pelo menos um produto';
  end if;

  if array_length(p_produtos, 1) > 20 then
    raise exception 'Máximo de 20 produtos por comparação';
  end if;

  p_dias := greatest(1, least(coalesce(p_dias, 30), 3650));

  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
  into v_resultado
  from (
    select
      p.id as produto_id,
      p.nome as produto,
      coalesce(sum(iv.quantidade), 0) as quantidade_vendida,
      coalesce(sum(iv.subtotal), 0) as valor_vendido,
      count(distinct v.id) as vendas
    from public.produtos p
    left join public.itens_venda iv
      on iv.produto_id = p.id
     and iv.empresa_id = v_empresa_id
    left join public.vendas v
      on v.id = iv.venda_id
     and v.empresa_id = v_empresa_id
     and v.criado_em >= now() - make_interval(days => p_dias)
    where p.empresa_id = v_empresa_id
      and exists (
        select 1
        from unnest(p_produtos) termo
        where p.nome ilike '%' || trim(termo) || '%'
      )
    group by p.id, p.nome
    order by quantidade_vendida desc, valor_vendido desc
  ) x;

  return jsonb_build_object(
    'periodo_dias', p_dias,
    'produtos_pesquisados', to_jsonb(p_produtos),
    'resultados', v_resultado
  );
end;
$function$

-- public.maria_contas_pagar(p_dias_a_frente integer, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_contas_pagar(p_dias_a_frente integer DEFAULT 30, p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_dias integer := least(greatest(coalesce(p_dias_a_frente,30),1),365);
  v_lim integer := private.maria_lim(p_limite, 20, 50);
  v_venc jsonb; v_prox jsonb; t record;
begin
  perform private.maria_exigir(array['financeiro','relatorios']);
  select coalesce(sum(valor) filter (where vencimento < v_hoje),0) as venc_total,
         count(*) filter (where vencimento < v_hoje) as venc_qtd,
         coalesce(sum(valor) filter (where vencimento between v_hoje and v_hoje + v_dias),0) as prox_total,
         count(*) filter (where vencimento between v_hoje and v_hoje + v_dias) as prox_qtd,
         count(*) filter (where vencimento is null) as sem_venc_qtd,
         coalesce(sum(valor) filter (where vencimento is null),0) as sem_venc_total into t
    from public.despesas where empresa_id = v_emp and status <> 'pago';

  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_venc from (
    select d.id, d.descricao, d.categoria, d.valor, d.vencimento, v_hoje - d.vencimento as dias_em_atraso,
           coalesce(fo.nome_fantasia, fo.razao_social) as fornecedor
      from public.despesas d left join public.fornecedores fo on fo.id = d.fornecedor_id and fo.empresa_id = d.empresa_id
     where d.empresa_id = v_emp and d.status <> 'pago' and d.vencimento < v_hoje
     order by d.vencimento asc, d.id limit v_lim) x;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_prox from (
    select d.id, d.descricao, d.categoria, d.valor, d.vencimento, d.vencimento - v_hoje as dias_para_vencer,
           coalesce(fo.nome_fantasia, fo.razao_social) as fornecedor
      from public.despesas d left join public.fornecedores fo on fo.id = d.fornecedor_id and fo.empresa_id = d.empresa_id
     where d.empresa_id = v_emp and d.status <> 'pago' and d.vencimento between v_hoje and v_hoje + v_dias
     order by d.vencimento asc, d.id limit v_lim) x;

  return jsonb_build_object('hoje', v_hoje, 'janela_dias', v_dias,
    'vencidas', jsonb_build_object('total', t.venc_total, 'quantidade', t.venc_qtd, 'itens', v_venc),
    'a_vencer', jsonb_build_object('total', t.prox_total, 'quantidade', t.prox_qtd, 'itens', v_prox),
    'pendentes_sem_vencimento', jsonb_build_object('total', t.sem_venc_total, 'quantidade', t.sem_venc_qtd));
end $function$

-- public.maria_despesas_agrupadas(p_inicio date, p_fim date, p_agrupar text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_despesas_agrupadas(p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_agrupar text DEFAULT 'categoria'::text, p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  p record; v_ag text := lower(btrim(coalesce(p_agrupar,'categoria'))); v_lim integer := private.maria_lim(p_limite, 10, 30);
  v_tot numeric; v_grupos jsonb;
begin
  perform private.maria_exigir(array['financeiro','relatorios']);
  if v_ag not in ('categoria','fornecedor','mes') then raise exception 'Agrupamento inválido (use categoria, fornecedor ou mes).'; end if;
  select * into p from private.maria_periodo(p_inicio, p_fim);
  select coalesce(sum(valor),0) into v_tot from public.despesas where empresa_id = v_emp and data between p.o_ini and p.o_fim;

  select coalesce(jsonb_agg(to_jsonb(g) order by g.total desc), '[]'::jsonb) into v_grupos from (
    select case v_ag when 'categoria' then coalesce(nullif(btrim(d.categoria),''), 'Sem categoria')
                     when 'fornecedor' then coalesce(fo.nome_fantasia, fo.razao_social, 'Sem fornecedor')
                     else to_char(d.data, 'YYYY-MM') end as grupo,
           sum(d.valor) as total, count(*) as quantidade,
           sum(d.valor) filter (where d.status <> 'pago') as pendente,
           case when v_tot > 0 then round(sum(d.valor) / v_tot * 100, 1) end as percentual
      from public.despesas d
      left join public.fornecedores fo on fo.id = d.fornecedor_id and fo.empresa_id = d.empresa_id
     where d.empresa_id = v_emp and d.data between p.o_ini and p.o_fim
     group by 1 order by sum(d.valor) desc limit v_lim) g;

  return jsonb_build_object('periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim),
                            'agrupado_por', v_ag, 'total_despesas', v_tot, 'grupos', v_grupos);
end $function$

-- public.maria_despesas_listar(p_status text, p_inicio date, p_fim date, p_base_data text, p_categoria text, p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_despesas_listar(p_status text DEFAULT NULL::text, p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_base_data text DEFAULT 'data'::text, p_categoria text DEFAULT NULL::text, p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_ini date; v_fim date; v_lim integer := private.maria_lim(p_limite, 20, 50);
  v_st text := lower(btrim(coalesce(p_status,'')));
  v_base text := lower(btrim(coalesce(p_base_data,'data')));
  v_cat text := nullif(private.maria_like(p_categoria), '%%');
  v_bus text := nullif(private.maria_like(p_busca), '%%');
  v_tot numeric; v_qtd integer; v_itens jsonb; v_sem_datas boolean;
begin
  perform private.maria_exigir(array['financeiro','relatorios']);
  if v_st not in ('','pendente','pago','vencida') then raise exception 'Situação inválida (use pendente, pago ou vencida).'; end if;
  if v_base not in ('data','vencimento') then raise exception 'Base de data inválida.'; end if;
  v_sem_datas := p_inicio is null and p_fim is null and v_st in ('pendente','vencida');
  if not v_sem_datas then
    select o_ini, o_fim into v_ini, v_fim from private.maria_periodo(p_inicio, p_fim);
  end if;

  with f as (
    select d.*, coalesce(fo.nome_fantasia, fo.razao_social) as fornecedor
      from public.despesas d
      left join public.fornecedores fo on fo.id = d.fornecedor_id and fo.empresa_id = d.empresa_id
     where d.empresa_id = v_emp
       and (v_st = '' or (v_st = 'pago' and d.status = 'pago') or (v_st = 'pendente' and d.status <> 'pago')
            or (v_st = 'vencida' and d.status <> 'pago' and d.vencimento < v_hoje))
       and (v_sem_datas or (case when v_base = 'vencimento' then d.vencimento else d.data end) between v_ini and v_fim)
       and (v_cat is null or private.maria_norm(d.categoria) like v_cat escape '\')
       and (v_bus is null or private.maria_norm(d.descricao) like v_bus escape '\'
            or private.maria_norm(coalesce(fo.nome_fantasia, fo.razao_social)) like v_bus escape '\')
  )
  select coalesce(sum(valor),0), count(*),
         coalesce((select jsonb_agg(to_jsonb(x)) from (
            select id, descricao, categoria, valor, data, vencimento, status, pago_em, fornecedor,
                   case when status <> 'pago' and vencimento < v_hoje then v_hoje - vencimento end as dias_em_atraso
              from f order by case when v_st in ('pendente','vencida') then vencimento end asc nulls last, data desc, id
             limit v_lim) x), '[]'::jsonb)
    into v_tot, v_qtd, v_itens from f;

  return jsonb_build_object('filtro', jsonb_build_object('situacao', nullif(v_st,''), 'base_data', v_base,
                              'inicio', v_ini, 'fim', v_fim),
                            'total_valor', v_tot, 'quantidade', v_qtd, 'exibindo', least(v_qtd, v_lim), 'despesas', v_itens);
end $function$

-- public.maria_estoque_analise(p_foco text, p_dias integer, p_limite integer, p_cobertura_dias integer)
CREATE OR REPLACE FUNCTION public.maria_estoque_analise(p_foco text, p_dias integer DEFAULT 30, p_limite integer DEFAULT 15, p_cobertura_dias integer DEFAULT 15)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_foco text := lower(btrim(coalesce(p_foco,'')));
  v_dias integer := least(greatest(coalesce(p_dias,30),1),365);
  v_lim integer := private.maria_lim(p_limite, 15, 40);
  v_cob integer := least(greatest(coalesce(p_cobertura_dias,15),1),180);
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,30),1),365));
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_itens jsonb; v_total integer; v_extra jsonb := '{}'::jsonb; t record;
begin
  perform private.maria_exigir(array['produtos','estoque','notas_entrada','fiscal','dashboard','relatorios','bar_pedidos']);
  if v_foco = 'encalhados' then v_foco := 'sem_venda'; end if;
  if v_foco not in ('abaixo_minimo','excesso','sem_venda','giro_alto','giro_baixo','reposicao','promocao','valor_estoque','margem','lucro_bruto') then
    raise exception 'Foco inválido para análise de estoque.';
  end if;
  if v_foco not in ('abaixo_minimo','valor_estoque','margem') then
    perform private.maria_exigir(array['pdv','dashboard','financeiro','fiscal','relatorios']);
  end if;

  if v_foco = 'abaixo_minimo' then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.codigo, b.estoque, b.minimo, b.minimo - b.estoque as falta, count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b
       where b.minimo is not null and b.minimo > 0 and b.estoque < b.minimo
       order by (b.estoque / b.minimo) asc, b.nome limit v_lim) x;

  elsif v_foco = 'excesso' then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.codigo, b.estoque, b.vendido as vendido_no_periodo,
             round(b.estoque / (b.vendido / v_dias), 0) as cobertura_dias,
             round(b.estoque * coalesce(b.custo, b.preco), 2) as valor_parado, count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b
       where b.estoque > 0 and b.vendido > 0 and b.estoque / (b.vendido / v_dias) > 90
       order by b.estoque * coalesce(b.custo, b.preco) desc, b.nome limit v_lim) x;
    v_extra := jsonb_build_object('criterio', 'estoque que cobre mais de 90 dias no ritmo de venda do período');

  elsif v_foco in ('sem_venda','promocao') then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select f.*, (select max(v.criado_em) from public.itens_venda i join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
                    where i.produto_id = f.id and v.empresa_id = v_emp and v.cancelada_em is null) as ultima_venda
      from (select b.id, b.nome, b.codigo, b.estoque, b.preco as preco_venda,
                   round(b.estoque * coalesce(b.custo, b.preco), 2) as valor_parado,
                   case when b.custo > 0 and b.preco > 0 then round((b.preco - b.custo) / b.preco * 100, 1) end as margem_percentual,
                   case when b.vendido = 0 then 'sem venda no período' else 'estoque acima de 90 dias de venda' end as motivo,
                   count(*) over() as tg
              from private.maria_base_estoque(v_emp, v_ts) b
             where b.estoque > 0 and (b.vendido = 0 or (v_foco = 'promocao' and b.estoque / (b.vendido / v_dias) > 90))
             order by b.estoque * coalesce(b.custo, b.preco) desc, b.nome limit v_lim) f) x;
    -- dias sem vender (calculado depois da ordenação)
    select coalesce(jsonb_agg(e || jsonb_build_object('dias_sem_vender',
             case when (e->>'ultima_venda') is not null then v_hoje - ((e->>'ultima_venda')::timestamptz at time zone 'America/Sao_Paulo')::date end)), '[]')
      into v_itens from jsonb_array_elements(v_itens) e;

  elsif v_foco = 'giro_alto' then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.estoque, b.vendido as vendido_no_periodo, b.receita,
             round(b.vendido / greatest(b.estoque, 1), 2) as giro,
             case when b.vendido > 0 then round(b.estoque / (b.vendido / v_dias), 0) end as cobertura_dias, count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b where b.vendido > 0
       order by b.vendido / greatest(b.estoque, 1) desc, b.nome limit v_lim) x;

  elsif v_foco = 'giro_baixo' then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.estoque, b.vendido as vendido_no_periodo,
             round(b.vendido / b.estoque, 3) as giro, round(b.estoque / (b.vendido / v_dias), 0) as cobertura_dias, count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b where b.vendido > 0 and b.estoque > 0
       order by b.vendido / b.estoque asc, b.nome limit v_lim) x;

  elsif v_foco = 'reposicao' then
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.codigo, b.estoque, b.minimo, b.vendido as vendido_no_periodo,
             case when b.vendido > 0 then round(b.estoque / (b.vendido / v_dias), 1) end as cobertura_dias,
             greatest(ceil(b.vendido / v_dias * v_cob) - b.estoque,
                      case when b.minimo > 0 then b.minimo - b.estoque else 0 end, 0) as quantidade_sugerida,
             count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b
       where (b.vendido > 0 and b.estoque / (b.vendido / v_dias) < v_cob) or (b.minimo > 0 and b.estoque < b.minimo)
       order by case when b.vendido > 0 then b.estoque / (b.vendido / v_dias) else 0 end asc, b.nome limit v_lim) x;
    v_extra := jsonb_build_object('cobertura_alvo_dias', v_cob);

  elsif v_foco = 'valor_estoque' then
    select coalesce(sum(b.estoque * b.custo) filter (where b.custo is not null and b.estoque > 0),0) as custo_total,
           coalesce(sum(b.estoque * b.preco) filter (where b.estoque > 0),0) as venda_total,
           count(*) filter (where b.estoque > 0) as com_estoque,
           count(*) filter (where b.estoque > 0 and (b.custo is null or b.custo = 0)) as sem_custo into t
      from private.maria_base_estoque(v_emp, v_ts) b;
    v_extra := jsonb_build_object('valor_a_custo', t.custo_total, 'valor_a_preco_de_venda', t.venda_total,
                                  'produtos_com_estoque', t.com_estoque, 'produtos_sem_custo_cadastrado', t.sem_custo,
                                  'observacao', 'Valor a custo considera só produtos com preço de custo cadastrado.');
    select coalesce(jsonb_agg(to_jsonb(x)), '[]') into v_itens from (
      select b.id, b.nome, b.estoque, round(b.estoque * b.custo, 2) as valor_a_custo
        from private.maria_base_estoque(v_emp, v_ts) b where b.estoque > 0 and b.custo > 0
       order by b.estoque * b.custo desc limit v_lim) x;
    v_total := t.com_estoque;

  elsif v_foco = 'margem' then
    select count(*) filter (where b.custo > 0 and b.preco > 0) into v_total
      from private.maria_base_estoque(v_emp, v_ts) b;
    return jsonb_build_object('foco', v_foco, 'produtos_com_custo', v_total,
      'produtos_sem_custo_cadastrado', (select count(*) from private.maria_base_estoque(v_emp, v_ts) b where b.custo is null or b.custo = 0),
      'maiores_margens', coalesce((select jsonb_agg(to_jsonb(x)) from (
          select b.id, b.nome, b.preco as preco_venda, b.custo as preco_custo, round((b.preco - b.custo) / b.preco * 100, 1) as margem_percentual
            from private.maria_base_estoque(v_emp, v_ts) b where b.custo > 0 and b.preco > 0
           order by (b.preco - b.custo) / b.preco desc, b.nome limit v_lim) x), '[]'),
      'menores_margens', coalesce((select jsonb_agg(to_jsonb(x)) from (
          select b.id, b.nome, b.preco as preco_venda, b.custo as preco_custo, round((b.preco - b.custo) / b.preco * 100, 1) as margem_percentual
            from private.maria_base_estoque(v_emp, v_ts) b where b.custo > 0 and b.preco > 0
           order by (b.preco - b.custo) / b.preco asc, b.nome limit v_lim) x), '[]'),
      'observacao', 'Margem calculada só para produtos com preço de custo cadastrado.');

  else -- lucro_bruto
    select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'), coalesce(max(tg),0) into v_itens, v_total from (
      select b.id, b.nome, b.vendido as vendido_no_periodo, b.receita,
             round(b.receita - b.vendido * b.custo, 2) as lucro_bruto_estimado,
             case when b.receita > 0 then round((b.receita - b.vendido * b.custo) / b.receita * 100, 1) end as margem_percentual,
             count(*) over() as tg
        from private.maria_base_estoque(v_emp, v_ts) b where b.vendido > 0 and b.custo > 0
       order by b.receita - b.vendido * b.custo desc, b.nome limit v_lim) x;
    v_extra := jsonb_build_object('observacao', 'Lucro bruto estimado = receita - quantidade x preço de custo ATUAL; só produtos com custo cadastrado.');
  end if;

  return jsonb_build_object('foco', v_foco, 'dias', v_dias, 'total_encontrado', v_total,
                            'exibindo', jsonb_array_length(v_itens), 'itens', v_itens) || v_extra;
end $function$

-- public.maria_estoque_baixo(p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_estoque_baixo(p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_limite integer;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not (
    private.perm('estoque')
    or private.perm('produtos')
  ) then
    raise exception 'Usuário sem permissão para consultar estoque.';
  end if;

  v_limite := greatest(1, least(coalesce(p_limite,20),100));

  select coalesce(
    jsonb_agg(to_jsonb(x) order by x.quantidade_estoque asc),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      id,
      nome,
      codigo,
      gtin,
      quantidade_estoque,
      estoque_minimo,
      unidade_comercial
    from public.produtos
    where empresa_id = v_empresa_id
      and estoque_minimo is not null
      and quantidade_estoque <= estoque_minimo
    order by quantidade_estoque asc, nome
    limit v_limite
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_estoque_zerado(p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_estoque_zerado(p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_limite integer;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not (
    private.perm('estoque')
    or private.perm('produtos')
  ) then
    raise exception 'Usuário sem permissão para consultar estoque.';
  end if;

  v_limite := greatest(1, least(coalesce(p_limite,20),100));

  select coalesce(
    jsonb_agg(to_jsonb(x) order by x.nome),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      id,
      nome,
      codigo,
      gtin,
      quantidade_estoque,
      estoque_minimo,
      unidade_comercial
    from public.produtos
    where empresa_id = v_empresa_id
      and quantidade_estoque <= 0
    order by nome
    limit v_limite
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_financeiro_resumo(p_inicio date, p_fim date)
CREATE OR REPLACE FUNCTION public.maria_financeiro_resumo(p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  p record; ts_i timestamptz; ts_f timestamptz;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  vend record; desp record; cp record; cr record;
begin
  perform private.maria_exigir(array['financeiro','relatorios']);
  select * into p from private.maria_periodo(p_inicio, p_fim);
  ts_i := p.o_ini::timestamp at time zone 'America/Sao_Paulo';
  ts_f := (p.o_fim + 1)::timestamp at time zone 'America/Sao_Paulo';

  select coalesce(sum(v.total),0) as total, count(*) as qtd into vend
    from public.vendas v
   where v.empresa_id = v_emp and v.cancelada_em is null and v.criado_em >= ts_i and v.criado_em < ts_f;

  select coalesce(sum(d.valor),0) as total,
         coalesce(sum(d.valor) filter (where d.status = 'pago'),0) as pagas,
         coalesce(sum(d.valor) filter (where d.status <> 'pago'),0) as pendentes,
         count(*) as qtd into desp
    from public.despesas d
   where d.empresa_id = v_emp and d.data between p.o_ini and p.o_fim;

  select coalesce(sum(d.valor),0) as aberto,
         coalesce(sum(d.valor) filter (where d.vencimento < v_hoje),0) as vencidas_total,
         count(*) filter (where d.vencimento < v_hoje) as vencidas_qtd,
         coalesce(sum(d.valor) filter (where d.vencimento between v_hoje and v_hoje + 7),0) as prox7 into cp
    from public.despesas d
   where d.empresa_id = v_emp and d.status <> 'pago';

  select coalesce(sum(c.saldo_aberto),0) as aberto,
         coalesce(sum(c.saldo_aberto) filter (where c.vencimento < v_hoje),0) as vencido into cr
    from public.contas_receber c
   where c.empresa_id = v_emp and c.status in ('aberto','parcialmente_pago') and c.cancelado_em is null;

  return jsonb_build_object(
    'periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim),
    'vendas', jsonb_build_object('total', vend.total, 'quantidade', vend.qtd,
                                 'ticket_medio', case when vend.qtd > 0 then round(vend.total / vend.qtd, 2) else 0 end),
    'despesas_cadastradas', jsonb_build_object('total', desp.total, 'pagas', desp.pagas, 'pendentes', desp.pendentes, 'quantidade', desp.qtd),
    'resultado_operacional', vend.total - desp.total,
    'observacao', 'Resultado operacional considerando as despesas cadastradas no período (data da despesa). Não é lucro líquido: não inclui custo das mercadorias nem despesas não cadastradas.',
    'contas_a_pagar', jsonb_build_object('em_aberto_total', cp.aberto, 'vencidas_total', cp.vencidas_total,
                                         'vencidas_quantidade', cp.vencidas_qtd, 'vence_em_7_dias', cp.prox7),
    'contas_a_receber', jsonb_build_object('em_aberto_total', cr.aberto, 'vencido_total', cr.vencido)
  );
end $function$

-- public.maria_formas_pagamento_mes()
CREATE OR REPLACE FUNCTION public.maria_formas_pagamento_mes()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_inicio timestamptz;
  v_fim timestamptz;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  v_inicio :=
    date_trunc('month', now() at time zone 'America/Sao_Paulo')
    at time zone 'America/Sao_Paulo';

  v_fim := v_inicio + interval '1 month';

  select coalesce(
    jsonb_agg(
      jsonb_build_object(
        'forma_pagamento', forma_pagamento,
        'quantidade_vendas', quantidade,
        'total', round(total,2)
      )
      order by total desc
    ),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      forma_pagamento,
      count(*) as quantidade,
      sum(total) as total
    from public.vendas
    where empresa_id = v_empresa_id
      and criado_em >= v_inicio
      and criado_em < v_fim
    group by forma_pagamento
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_pagamento_por_semana(p_forma_pagamento text, p_semanas integer)
CREATE OR REPLACE FUNCTION public.maria_pagamento_por_semana(p_forma_pagamento text, p_semanas integer DEFAULT 7)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Sem permissão para consultar vendas';
  end if;

  if p_forma_pagamento is null
     or length(trim(p_forma_pagamento)) < 2 then
    raise exception 'Informe a forma de pagamento';
  end if;

  p_semanas := greatest(1, least(coalesce(p_semanas, 7), 52));

  with semanas as (
    select generate_series(
      date_trunc(
        'week',
        (now() at time zone 'America/Sao_Paulo')
      ) - make_interval(weeks => p_semanas - 1),
      date_trunc(
        'week',
        (now() at time zone 'America/Sao_Paulo')
      ),
      interval '1 week'
    )::date as inicio_semana
  ),
  dados as (
    select
      date_trunc(
        'week',
        (v.criado_em at time zone 'America/Sao_Paulo')
      )::date as inicio_semana,
      sum(v.total) as total,
      count(*) as vendas
    from public.vendas v
    where v.empresa_id = v_empresa_id
      and lower(trim(coalesce(v.forma_pagamento, ''))) =
          lower(trim(p_forma_pagamento))
      and (v.criado_em at time zone 'America/Sao_Paulo') >=
          date_trunc(
            'week',
            (now() at time zone 'America/Sao_Paulo')
          ) - make_interval(weeks => p_semanas - 1)
    group by 1
  )
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
  into v_resultado
  from (
    select
      s.inicio_semana,
      (s.inicio_semana + 6) as fim_semana,
      coalesce(d.total, 0) as total,
      coalesce(d.vendas, 0) as vendas
    from semanas s
    left join dados d
      on d.inicio_semana = s.inicio_semana
    order by s.inicio_semana
  ) x;

  return jsonb_build_object(
    'forma_pagamento', trim(p_forma_pagamento),
    'semanas', p_semanas,
    'resultados', v_resultado
  );
end;
$function$

-- public.maria_panorama(p_inicio date, p_fim date)
CREATE OR REPLACE FUNCTION public.maria_panorama(p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  p record; ts_i timestamptz; ts_f timestamptz;
  r jsonb := '{}'::jsonb; v_sec jsonb; t record;
  v_vendas boolean := private.perm_alguma(array['pdv','dashboard','financeiro','fiscal','relatorios']);
begin
  perform private.maria_exigir(null);
  select * into p from private.maria_periodo(p_inicio, p_fim);
  ts_i := p.o_ini::timestamp at time zone 'America/Sao_Paulo';
  ts_f := (p.o_fim + 1)::timestamp at time zone 'America/Sao_Paulo';
  r := jsonb_build_object('periodo', jsonb_build_object('inicio', p.o_ini, 'fim', p.o_fim));

  -- financeiro
  begin v_sec := public.maria_financeiro_resumo(p.o_ini, p.o_fim);
  exception when others then v_sec := jsonb_build_object('indisponivel', case when sqlerrm in ('MARIA_SEM_PERMISSAO','MARIA_SEM_MODULO') then 'sem_permissao' else 'erro' end); end;
  r := r || jsonb_build_object('financeiro', v_sec);

  -- produtos mais vendidos
  if v_vendas and private.perm_alguma(array['produtos','estoque','notas_entrada','fiscal','dashboard','relatorios','bar_pedidos']) then
    begin
      select jsonb_build_object('mais_vendidos', coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)) into v_sec from (
        select b.nome, b.vendido as quantidade, b.receita from private.maria_base_estoque(v_emp, ts_i) b
         where b.vendido > 0 order by b.receita desc limit 5) x;
      -- base_estoque filtra por ts_i (início); recorta o fim com consulta própria quando o fim não é hoje
      if p.o_fim < v_hoje then
        select jsonb_build_object('mais_vendidos', coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)) into v_sec from (
          select pr.nome, sum(i.quantidade) as quantidade, sum(coalesce(i.subtotal, i.quantidade * i.preco_unitario)) as receita
            from public.itens_venda i join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
            join public.produtos pr on pr.id = i.produto_id and pr.empresa_id = i.empresa_id
           where v.empresa_id = v_emp and v.cancelada_em is null and v.criado_em >= ts_i and v.criado_em < ts_f
           group by pr.nome order by 3 desc limit 5) x;
      end if;
    exception when others then v_sec := jsonb_build_object('indisponivel', 'erro'); end;
  else v_sec := jsonb_build_object('indisponivel', 'sem_permissao'); end if;
  r := r || jsonb_build_object('produtos', v_sec);

  -- estoque
  if private.perm_alguma(array['produtos','estoque','notas_entrada','fiscal','dashboard','relatorios','bar_pedidos']) then
    select count(*) filter (where p2.tipo_fiscal = 'produto' and p2.quantidade_estoque <= 0) as zerados,
           count(*) filter (where p2.tipo_fiscal = 'produto' and p2.estoque_minimo > 0 and p2.quantidade_estoque < p2.estoque_minimo) as abaixo_min,
           coalesce(sum(p2.quantidade_estoque * p2.preco_custo) filter (where p2.tipo_fiscal = 'produto' and p2.quantidade_estoque > 0 and p2.preco_custo is not null),0) as valor_custo
      into t from public.produtos p2 where p2.empresa_id = v_emp;
    v_sec := jsonb_build_object('zerados', t.zerados, 'abaixo_do_minimo', t.abaixo_min, 'valor_em_estoque_a_custo', t.valor_custo);
  else v_sec := jsonb_build_object('indisponivel', 'sem_permissao'); end if;
  r := r || jsonb_build_object('estoque', v_sec);

  -- clientes
  if private.perm_alguma(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']) and v_vendas then
    begin
      select jsonb_build_object(
        'clientes_que_compraram_no_periodo', (select count(distinct v.cliente_id) from public.vendas v
            where v.empresa_id = v_emp and v.cancelada_em is null and v.cliente_id is not null and v.criado_em >= ts_i and v.criado_em < ts_f),
        'novos_ultimos_30_dias', (select count(*) from public.clientes where empresa_id = v_emp and criado_em >= now() - interval '30 days'),
        'inativos_ha_60_dias_ou_mais', (select count(*) from (select 1 from public.vendas v where v.empresa_id = v_emp and v.cancelada_em is null
            and v.cliente_id is not null group by v.cliente_id having max(v.criado_em) < now() - interval '60 days') z),
        'melhores', coalesce((select jsonb_agg(to_jsonb(x)) from (
            select c.nome, count(*) as compras, sum(v.total) as total from public.vendas v
              join public.clientes c on c.id = v.cliente_id and c.empresa_id = v.empresa_id
             where v.empresa_id = v_emp and v.cancelada_em is null and v.criado_em >= ts_i and v.criado_em < ts_f
             group by c.nome order by sum(v.total) desc limit 3) x), '[]'::jsonb)) into v_sec;
    exception when others then v_sec := jsonb_build_object('indisponivel', 'erro'); end;
  else v_sec := jsonb_build_object('indisponivel', 'sem_permissao'); end if;
  r := r || jsonb_build_object('clientes', v_sec);

  -- PET (só se módulo + permissão)
  if private.empresa_tem_modulo('pet') and private.perm_alguma(array['agenda','pacotes','pets']) then
    begin
      select jsonb_build_object(
        'agendamentos_hoje', (select count(*) from public.agendamentos where empresa_id = v_emp and data = v_hoje and status = 'agendado'),
        'agendamentos_proximos_7_dias', (select count(*) from public.agendamentos where empresa_id = v_emp and data between v_hoje and v_hoje + 7 and status = 'agendado'),
        'pacotes_vencendo_em_15_dias', (select count(*) from public.pacotes_clientes where empresa_id = v_emp and sessoes_usadas < sessoes_totais
            and data_validade between v_hoje and v_hoje + 15)) into v_sec;
    exception when others then v_sec := jsonb_build_object('indisponivel', 'erro'); end;
    r := r || jsonb_build_object('pet', v_sec);
  end if;

  -- BAR (só se módulo + permissão)
  if private.empresa_tem_modulo('bar') and private.perm_alguma(array['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_configurar']) then
    begin
      select jsonb_build_object('mesas_ocupadas', count(*) filter (where status = 'ocupada'),
        'pessoas_no_bar', coalesce(sum(pessoas_atual) filter (where status = 'ocupada'),0)) into v_sec
        from public.bar_mesas where empresa_id = v_emp;
      if private.perm_alguma(array['bar_caixa','bar_configurar','bar_estornar_pagamento','financeiro','relatorios','dashboard']) then
        v_sec := v_sec || (select jsonb_build_object('bar_recebido_no_periodo', coalesce(sum(total),0), 'bar_pagamentos', count(*))
                             from public.bar_pagamentos where empresa_id = v_emp and not estornado and criado_em >= ts_i and criado_em < ts_f);
      end if;
    exception when others then v_sec := jsonb_build_object('indisponivel', 'erro'); end;
    r := r || jsonb_build_object('bar', v_sec);
  end if;

  return r;
end $function$

-- public.maria_pet_agenda(p_inicio date, p_fim date, p_status text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_pet_agenda(p_inicio date DEFAULT NULL::date, p_fim date DEFAULT NULL::date, p_status text DEFAULT NULL::text, p_limite integer DEFAULT 30)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_ini date; v_fim date; v_lim integer := private.maria_lim(p_limite, 30, 60);
  v_st text := lower(btrim(coalesce(p_status,'')));
  v_itens jsonb; v_cont jsonb;
begin
  perform private.maria_exigir(array['agenda'], 'pet');
  if v_st not in ('','agendado','concluido','cancelado') then raise exception 'Situação inválida (agendado, concluido ou cancelado).'; end if;
  if p_inicio is null and p_fim is null then v_ini := v_hoje; v_fim := v_hoje + 6;
  else select o_ini, o_fim into v_ini, v_fim from private.maria_periodo(p_inicio, p_fim); end if;

  select coalesce(jsonb_object_agg(status, n), '{}'::jsonb) into v_cont from (
    select a.status, count(*) as n from public.agendamentos a
     where a.empresa_id = v_emp and a.data between v_ini and v_fim group by a.status) c;
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb) into v_itens from (
    select a.id, a.data, to_char(a.horario, 'HH24:MI') as horario, a.servico, a.status,
           coalesce(c.nome, '(cadastro do cliente indisponível)') as cliente, pe.nome as pet, pe.especie, a.pacote_cliente_id is not null as usa_pacote
      from public.agendamentos a
      left join public.clientes c on c.id = a.cliente_id and c.empresa_id = a.empresa_id
      left join public.pets pe on pe.id = a.pet_id and pe.empresa_id = a.empresa_id
     where a.empresa_id = v_emp and a.data between v_ini and v_fim and (v_st = '' or a.status = v_st)
     order by a.data, a.horario, a.id limit v_lim) x;
  return jsonb_build_object('periodo', jsonb_build_object('inicio', v_ini, 'fim', v_fim), 'contagem_por_status', v_cont,
                            'agendamentos', v_itens);
end $function$

-- public.maria_pet_historico(p_pet_id uuid, p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_pet_historico(p_pet_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_pad text := private.maria_like(p_busca);
  v_lim integer := private.maria_lim(p_limite, 10, 30);
  v_ids uuid[]; v_clientes integer; v_res jsonb := '[]'::jsonb; v_id uuid; v_cand jsonb;
begin
  perform private.maria_exigir(array['pets','agenda','pacotes'], 'pet');
  if p_pet_id is not null then
    select array_agg(p.id) into v_ids from public.pets p where p.id = p_pet_id and p.empresa_id = v_emp;
  else
    if length(btrim(coalesce(p_busca,''))) < 2 then raise exception 'Informe o nome do pet ou do tutor.'; end if;
    select array_agg(p.id), count(distinct p.cliente_id) into v_ids, v_clientes
      from public.pets p left join public.clientes c on c.id = p.cliente_id and c.empresa_id = p.empresa_id
     where p.empresa_id = v_emp and p.ativo and (private.maria_norm(p.nome) like v_pad escape '\' or private.maria_norm(c.nome) like v_pad escape '\');
    if coalesce(array_length(v_ids,1),0) > 1 and v_clientes > 1 then
      select jsonb_agg(jsonb_build_object('id', p.id, 'pet', p.nome, 'especie', p.especie, 'tutor', c.nome)) into v_cand
        from (select * from public.pets where id = any(v_ids) order by nome limit 8) p
        left join public.clientes c on c.id = p.cliente_id and c.empresa_id = v_emp;
      return jsonb_build_object('ambiguo', true, 'mensagem', 'Há mais de um pet/tutor com esse nome. Pergunte ao usuário qual deles.', 'candidatos', v_cand);
    end if;
    if coalesce(array_length(v_ids,1),0) > 5 then v_ids := v_ids[1:5]; end if;
  end if;
  if v_ids is null then return jsonb_build_object('encontrado', false); end if;

  foreach v_id in array v_ids loop
    v_res := v_res || jsonb_build_array((
      select jsonb_build_object(
        'pet', jsonb_build_object('id', p.id, 'nome', p.nome, 'especie', p.especie, 'raca', p.raca, 'porte', p.porte,
                                  'nascimento', p.data_nascimento, 'observacoes', left(p.observacoes, 300)),
        'tutor', c.nome,
        'ultimas_visitas', coalesce((select jsonb_agg(to_jsonb(x)) from (
            select a.data, to_char(a.horario,'HH24:MI') as horario, a.servico, a.status from public.agendamentos a
             where a.empresa_id = v_emp and a.pet_id = p.id order by a.data desc, a.horario desc limit v_lim) x), '[]'::jsonb),
        'proximo_agendamento', (select to_jsonb(y) from (select a.data, to_char(a.horario,'HH24:MI') as horario, a.servico from public.agendamentos a
             where a.empresa_id = v_emp and a.pet_id = p.id and a.status = 'agendado' and a.data >= (now() at time zone 'America/Sao_Paulo')::date
             order by a.data, a.horario limit 1) y),
        'pacotes', coalesce((select jsonb_agg(to_jsonb(z)) from (
            select pc.descricao, pc.sessoes_totais, pc.sessoes_usadas, pc.data_validade from public.pacotes_clientes pc
             where pc.empresa_id = v_emp and pc.pet_id = p.id order by pc.criado_em desc limit 5) z), '[]'::jsonb))
      from public.pets p left join public.clientes c on c.id = p.cliente_id and c.empresa_id = p.empresa_id
     where p.id = v_id and p.empresa_id = v_emp));
  end loop;
  return jsonb_build_object('encontrado', true, 'pets', v_res);
end $function$

-- public.maria_pet_pacotes(p_busca text, p_situacao text, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_pet_pacotes(p_busca text DEFAULT NULL::text, p_situacao text DEFAULT 'ativos'::text, p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_sit text := lower(btrim(coalesce(p_situacao,'ativos')));
  v_pad text := nullif(private.maria_like(p_busca), '%%');
  v_lim integer := private.maria_lim(p_limite, 20, 50);
  v_itens jsonb; v_total integer;
begin
  perform private.maria_exigir(array['pacotes'], 'pet');
  if v_sit not in ('ativos','concluidos','vencidos','vencendo','todos') then
    raise exception 'Situação inválida (ativos, concluidos, vencidos, vencendo ou todos).';
  end if;
  select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'::jsonb), coalesce(max(tg),0) into v_itens, v_total from (
    select pc.id, pc.descricao, coalesce(c.nome, '(cadastro do cliente indisponível)') as cliente, pe.nome as pet,
           pc.sessoes_totais, pc.sessoes_usadas, pc.sessoes_totais - pc.sessoes_usadas as sessoes_restantes,
           pc.data_inicio, pc.data_validade,
           case when pc.data_validade is not null then pc.data_validade - v_hoje end as dias_para_vencer,
           (select max(u.usado_em) from public.pacote_usos u where u.pacote_id = pc.id and u.empresa_id = pc.empresa_id and not u.estornado) as ultimo_uso,
           coalesce((select jsonb_agg(jsonb_build_object('uso_id', u.id, 'sessao', u.numero_sessao, 'usado_em', u.usado_em, 'observacao', left(u.observacao, 80)))
                       from (select * from public.pacote_usos u2 where u2.pacote_id = pc.id and u2.empresa_id = pc.empresa_id and not u2.estornado
                              order by u2.usado_em desc limit 3) u), '[]'::jsonb) as usos_recentes,
           count(*) over() as tg
      from public.pacotes_clientes pc
      left join public.clientes c on c.id = pc.cliente_id and c.empresa_id = pc.empresa_id
      left join public.pets pe on pe.id = pc.pet_id and pe.empresa_id = pc.empresa_id
     where pc.empresa_id = v_emp
       and (v_pad is null or private.maria_norm(c.nome) like v_pad escape '\' or private.maria_norm(pe.nome) like v_pad escape '\'
            or private.maria_norm(pc.descricao) like v_pad escape '\')
       and (case v_sit
              when 'ativos' then pc.sessoes_usadas < pc.sessoes_totais and (pc.data_validade is null or pc.data_validade >= v_hoje)
              when 'concluidos' then pc.sessoes_usadas >= pc.sessoes_totais
              when 'vencidos' then pc.sessoes_usadas < pc.sessoes_totais and pc.data_validade < v_hoje
              when 'vencendo' then pc.sessoes_usadas < pc.sessoes_totais and pc.data_validade between v_hoje and v_hoje + 15
              else true end)
     order by pc.data_validade nulls last, pc.criado_em desc limit v_lim) x;
  return jsonb_build_object('situacao', v_sit, 'total', v_total, 'exibindo', jsonb_array_length(v_itens), 'pacotes', v_itens);
end $function$

-- public.maria_pet_retorno(p_dias integer, p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_pet_retorno(p_dias integer DEFAULT 30, p_limite integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_dias integer := least(greatest(coalesce(p_dias,30),1),730);
  v_lim integer := private.maria_lim(p_limite, 20, 50);
  v_itens jsonb; v_total integer;
begin
  perform private.maria_exigir(array['agenda','pets'], 'pet');
  select coalesce(jsonb_agg(to_jsonb(x) - 'tg'), '[]'::jsonb), coalesce(max(tg),0) into v_itens, v_total from (
    select pe.id as pet_id, pe.nome as pet, pe.especie, coalesce(c.nome, '(cadastro do cliente indisponível)') as tutor, c.telefone,
           u.ultima as ultima_visita, v_hoje - u.ultima as dias_sem_voltar, count(*) over() as tg
      from public.pets pe
      join (select a.pet_id, max(a.data) as ultima from public.agendamentos a
             where a.empresa_id = v_emp and a.status = 'concluido' group by a.pet_id) u on u.pet_id = pe.id
      left join public.clientes c on c.id = pe.cliente_id and c.empresa_id = pe.empresa_id
     where pe.empresa_id = v_emp and pe.ativo and u.ultima < v_hoje - v_dias
       and not exists (select 1 from public.agendamentos f where f.empresa_id = v_emp and f.pet_id = pe.id
                          and f.status = 'agendado' and f.data >= v_hoje)
     order by u.ultima asc limit v_lim) x;
  return jsonb_build_object('dias', v_dias, 'total', v_total, 'exibindo', jsonb_array_length(v_itens), 'pets', v_itens);
end $function$

-- public.maria_produto_detalhe(p_produto_id uuid, p_busca text, p_dias integer)
CREATE OR REPLACE FUNCTION public.maria_produto_detalhe(p_produto_id uuid DEFAULT NULL::uuid, p_busca text DEFAULT NULL::text, p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.maria_empresa();
  v_dias integer := least(greatest(coalesce(p_dias,90),1),365);
  v_ts timestamptz := now() - make_interval(days => least(greatest(coalesce(p_dias,90),1),365));
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_id uuid; v_cand jsonb; p public.produtos%rowtype; s_q numeric := 0; s_r numeric := 0; v_ult timestamptz; v_vend boolean;
begin
  perform private.maria_exigir(array['produtos','estoque','notas_entrada','fiscal','dashboard','relatorios','bar_pedidos']);
  select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_produto(v_emp, p_produto_id, p_busca);
  if v_cand is not null then return jsonb_build_object('ambiguo', true, 'mensagem', 'Há mais de um produto com esse nome. Pergunte ao usuário qual deles.', 'candidatos', v_cand); end if;
  if v_id is null then return jsonb_build_object('encontrado', false); end if;
  select * into p from public.produtos where id = v_id and empresa_id = v_emp;
  v_vend := private.perm_alguma(array['pdv','dashboard','financeiro','fiscal','relatorios']);

  if v_vend then
    select coalesce(sum(i.quantidade),0) as q, coalesce(sum(coalesce(i.subtotal, i.quantidade * i.preco_unitario)),0) as r into s_q, s_r
      from public.itens_venda i join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
     where v.empresa_id = v_emp and i.produto_id = v_id and v.cancelada_em is null and v.criado_em >= v_ts;
    select max(v.criado_em) into v_ult
      from public.itens_venda i join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
     where v.empresa_id = v_emp and i.produto_id = v_id and v.cancelada_em is null;
  end if;

  return jsonb_build_object('encontrado', true,
    'produto', jsonb_build_object('id', p.id, 'nome', p.nome, 'codigo', p.codigo, 'categoria', p.categoria, 'unidade', p.unidade_comercial,
        'tipo', p.tipo_fiscal, 'preco_venda', p.preco_venda, 'preco_custo', p.preco_custo,
        'margem_percentual', case when p.preco_custo > 0 and p.preco_venda > 0 then round((p.preco_venda - p.preco_custo) / p.preco_venda * 100, 1) end,
        'estoque', p.quantidade_estoque, 'estoque_minimo', p.estoque_minimo,
        'abaixo_do_minimo', coalesce(p.estoque_minimo > 0 and p.quantidade_estoque < p.estoque_minimo, false),
        'valor_em_estoque_a_custo', case when p.preco_custo is not null then round(p.quantidade_estoque * p.preco_custo, 2) end),
    'vendas', case when v_vend then jsonb_build_object('dias', v_dias, 'quantidade_vendida', s_q, 'receita', s_r,
        'media_diaria', round(s_q / v_dias, 2),
        'cobertura_estoque_dias', case when s_q > 0 then round(p.quantidade_estoque / (s_q / v_dias), 0) end,
        'ultima_venda', v_ult,
        'dias_desde_ultima_venda', case when v_ult is not null then v_hoje - (v_ult at time zone 'America/Sao_Paulo')::date end)
      else jsonb_build_object('indisponivel', 'sem_permissao') end);
end $function$

-- public.maria_produto_por_dia_semana(p_produto text, p_dias integer)
CREATE OR REPLACE FUNCTION public.maria_produto_por_dia_semana(p_produto text, p_dias integer DEFAULT 90)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Sem permissão para consultar vendas';
  end if;

  if p_produto is null or length(trim(p_produto)) < 2 then
    raise exception 'Informe o produto';
  end if;

  p_dias := greatest(1, least(coalesce(p_dias, 90), 3650));

  with dias as (
    select *
    from (
      values
        (1, 'Segunda-feira'),
        (2, 'Terça-feira'),
        (3, 'Quarta-feira'),
        (4, 'Quinta-feira'),
        (5, 'Sexta-feira'),
        (6, 'Sábado'),
        (0, 'Domingo')
    ) d(numero_dia, dia_semana)
  ),
  vendas_produto as (
    select
      extract(
        dow from (v.criado_em at time zone 'America/Sao_Paulo')
      )::integer as numero_dia,
      sum(iv.quantidade) as quantidade,
      sum(iv.subtotal) as valor,
      count(distinct v.id) as vendas
    from public.itens_venda iv
    join public.vendas v
      on v.id = iv.venda_id
     and v.empresa_id = v_empresa_id
    join public.produtos p
      on p.id = iv.produto_id
     and p.empresa_id = v_empresa_id
    where iv.empresa_id = v_empresa_id
      and p.nome ilike '%' || trim(p_produto) || '%'
      and v.criado_em >= now() - make_interval(days => p_dias)
    group by 1
  )
  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
  into v_resultado
  from (
    select
      d.numero_dia,
      d.dia_semana,
      coalesce(vp.quantidade, 0) as quantidade_vendida,
      coalesce(vp.valor, 0) as valor_vendido,
      coalesce(vp.vendas, 0) as vendas
    from dias d
    left join vendas_produto vp
      on vp.numero_dia = d.numero_dia
    order by d.numero_dia
  ) x;

  return jsonb_build_object(
    'produto_pesquisado', trim(p_produto),
    'periodo_dias', p_dias,
    'resultados', v_resultado
  );
end;
$function$

-- public.maria_produtos_mais_vendidos_mes(p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_produtos_mais_vendidos_mes(p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_inicio timestamptz;
  v_fim timestamptz;
  v_limite integer;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  v_limite := greatest(1, least(coalesce(p_limite,10),50));

  v_inicio :=
    date_trunc('month', now() at time zone 'America/Sao_Paulo')
    at time zone 'America/Sao_Paulo';

  v_fim := v_inicio + interval '1 month';

  select coalesce(
    jsonb_agg(to_jsonb(x) order by x.quantidade_vendida desc),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      p.id,
      p.nome,
      p.codigo,
      p.gtin,
      sum(i.quantidade) as quantidade_vendida,
      round(sum(i.subtotal),2) as total_vendido
    from public.itens_venda i
    join public.vendas v
      on v.id = i.venda_id
     and v.empresa_id = v_empresa_id
    join public.produtos p
      on p.id = i.produto_id
     and p.empresa_id = v_empresa_id
    where i.empresa_id = v_empresa_id
      and v.criado_em >= v_inicio
      and v.criado_em < v_fim
    group by p.id, p.nome, p.codigo, p.gtin
    order by sum(i.quantidade) desc
    limit v_limite
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_ranking_produtos(p_dias integer, p_limite integer, p_ordem text)
CREATE OR REPLACE FUNCTION public.maria_ranking_produtos(p_dias integer DEFAULT 30, p_limite integer DEFAULT 10, p_ordem text DEFAULT 'mais'::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Sem permissão para consultar vendas';
  end if;

  p_dias := greatest(1, least(coalesce(p_dias, 30), 3650));
  p_limite := greatest(1, least(coalesce(p_limite, 10), 100));

  if lower(coalesce(p_ordem, 'mais')) not in ('mais', 'menos') then
    p_ordem := 'mais';
  end if;

  select coalesce(jsonb_agg(to_jsonb(x)), '[]'::jsonb)
  into v_resultado
  from (
    select
      p.id as produto_id,
      p.nome as produto,
      coalesce(sum(iv.quantidade), 0) as quantidade_vendida,
      coalesce(sum(iv.subtotal), 0) as valor_vendido,
      count(distinct v.id) as vendas
    from public.itens_venda iv
    join public.vendas v
      on v.id = iv.venda_id
     and v.empresa_id = v_empresa_id
    join public.produtos p
      on p.id = iv.produto_id
     and p.empresa_id = v_empresa_id
    where iv.empresa_id = v_empresa_id
      and v.criado_em >= now() - make_interval(days => p_dias)
    group by p.id, p.nome
    order by
      case
        when lower(p_ordem) = 'menos'
        then coalesce(sum(iv.quantidade), 0)
      end asc nulls last,
      case
        when lower(p_ordem) = 'mais'
        then coalesce(sum(iv.quantidade), 0)
      end desc nulls last,
      p.nome
    limit p_limite
  ) x;

  return jsonb_build_object(
    'periodo_dias', p_dias,
    'ordem', lower(p_ordem),
    'resultados', v_resultado
  );
end;
$function$

-- public.maria_resumo_vendas_hoje()
CREATE OR REPLACE FUNCTION public.maria_resumo_vendas_hoje()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_total numeric := 0;
  v_quantidade bigint := 0;
  v_ticket_medio numeric := 0;
  v_inicio_dia timestamptz;
  v_fim_dia timestamptz;
begin
  v_empresa_id := private.empresa_id_ativa();

  if v_empresa_id is null then
    raise exception 'Empresa ativa não encontrada para o usuário.';
  end if;

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  -- Dia comercial no horário de Brasília
  v_inicio_dia :=
    date_trunc(
      'day',
      now() at time zone 'America/Sao_Paulo'
    ) at time zone 'America/Sao_Paulo';

  v_fim_dia := v_inicio_dia + interval '1 day';

  select
    coalesce(sum(v.total), 0),
    count(*)
  into
    v_total,
    v_quantidade
  from public.vendas v
  where v.empresa_id = v_empresa_id
    and v.criado_em >= v_inicio_dia
    and v.criado_em < v_fim_dia;

  if v_quantidade > 0 then
    v_ticket_medio := v_total / v_quantidade;
  end if;

  return jsonb_build_object(
    'total_vendido', round(v_total, 2),
    'quantidade_vendas', v_quantidade,
    'ticket_medio', round(v_ticket_medio, 2),
    'data', (now() at time zone 'America/Sao_Paulo')::date
  );
end;
$function$

-- public.maria_resumo_vendas_mes()
CREATE OR REPLACE FUNCTION public.maria_resumo_vendas_mes()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_total numeric := 0;
  v_quantidade bigint := 0;
  v_ticket numeric := 0;
  v_inicio timestamptz;
  v_fim timestamptz;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  v_inicio :=
    date_trunc('month', now() at time zone 'America/Sao_Paulo')
    at time zone 'America/Sao_Paulo';

  v_fim := v_inicio + interval '1 month';

  select coalesce(sum(total),0), count(*)
  into v_total, v_quantidade
  from public.vendas
  where empresa_id = v_empresa_id
    and criado_em >= v_inicio
    and criado_em < v_fim;

  if v_quantidade > 0 then
    v_ticket := v_total / v_quantidade;
  end if;

  return jsonb_build_object(
    'total_vendido', round(v_total,2),
    'quantidade_vendas', v_quantidade,
    'ticket_medio', round(v_ticket,2),
    'mes', to_char(
      now() at time zone 'America/Sao_Paulo',
      'YYYY-MM'
    )
  );
end;
$function$

-- public.maria_resumo_vendas_ontem()
CREATE OR REPLACE FUNCTION public.maria_resumo_vendas_ontem()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_total numeric := 0;
  v_quantidade bigint := 0;
  v_ticket numeric := 0;
  v_inicio timestamptz;
  v_fim timestamptz;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  v_fim :=
    date_trunc('day', now() at time zone 'America/Sao_Paulo')
    at time zone 'America/Sao_Paulo';

  v_inicio := v_fim - interval '1 day';

  select coalesce(sum(total),0), count(*)
  into v_total, v_quantidade
  from public.vendas
  where empresa_id = v_empresa_id
    and criado_em >= v_inicio
    and criado_em < v_fim;

  if v_quantidade > 0 then
    v_ticket := v_total / v_quantidade;
  end if;

  return jsonb_build_object(
    'total_vendido', round(v_total,2),
    'quantidade_vendas', v_quantidade,
    'ticket_medio', round(v_ticket,2)
  );
end;
$function$

-- public.maria_ultimas_vendas(p_limite integer)
CREATE OR REPLACE FUNCTION public.maria_ultimas_vendas(p_limite integer DEFAULT 10)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public', 'private'
AS $function$
declare
  v_empresa_id uuid;
  v_resultado jsonb;
  v_limite integer;
begin
  v_empresa_id := private.empresa_id_ativa();

  if not private.perm('pdv') then
    raise exception 'Usuário sem permissão para consultar vendas.';
  end if;

  v_limite := greatest(1, least(coalesce(p_limite,10),50));

  select coalesce(
    jsonb_agg(to_jsonb(x) order by x.criado_em desc),
    '[]'::jsonb
  )
  into v_resultado
  from (
    select
      numero_venda,
      total,
      forma_pagamento,
      criado_em
    from public.vendas
    where empresa_id = v_empresa_id
    order by criado_em desc
    limit v_limite
  ) x;

  return v_resultado;
end;
$function$

-- public.maria_uso_atual()
CREATE OR REPLACE FUNCTION public.maria_uso_atual()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp uuid := private.exigir_empresa_ativa();
  v_cfg jsonb := private.maria_config_efetiva(v_emp);
  v_mes date := private.maria_mes_ref();
  u public.maria_uso_mensal%rowtype;
  v_li integer := nullif(v_cfg->>'limite_interacoes_mes','')::integer;
  v_lt bigint  := nullif(v_cfg->>'limite_tokens_mes','')::bigint;
  v_lc numeric := nullif(v_cfg->>'limite_custo_usd_mes','')::numeric;
  v_pct numeric;
begin
  select * into u from public.maria_uso_mensal where empresa_id = v_emp and mes_ref = v_mes;
  v_pct := greatest(
     case when v_li > 0 then coalesce(u.interacoes,0)::numeric / v_li else 0 end,
     case when v_lt > 0 then coalesce(u.tokens_total,0)::numeric / v_lt else 0 end,
     case when v_lc > 0 then coalesce(u.custo_usd,0) / v_lc else 0 end);
  return jsonb_build_object(
    'ativa', (v_cfg->>'ativa')::boolean, 'plano', v_cfg->>'plano_nome',
    'interacoes', coalesce(u.interacoes,0), 'limite_interacoes', v_li,
    'tokens_total', coalesce(u.tokens_total,0), 'limite_tokens', v_lt,
    'percentual_usado', case when v_li is null and v_lt is null and v_lc is null then null else round(least(v_pct,9.99)*100, 1) end,
    'ultimo_uso', u.ultimo_uso);
end $function$

-- public.maria_uso_finalizar(p_interacao_id uuid, p_status text, p_operacao text, p_chamadas integer, p_tokens_entrada bigint, p_tokens_saida bigint, p_tokens_cached bigint, p_tokens_total bigint, p_modelo text, p_ferramentas text[], p_erro_codigo text)
CREATE OR REPLACE FUNCTION public.maria_uso_finalizar(p_interacao_id uuid, p_status text, p_operacao text, p_chamadas integer, p_tokens_entrada bigint, p_tokens_saida bigint, p_tokens_cached bigint, p_tokens_total bigint, p_modelo text, p_ferramentas text[], p_erro_codigo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp  uuid;
  v_uid  uuid := auth.uid();
  i      public.maria_interacoes%rowtype;
  v_preco public.maria_precos_modelo%rowtype;
  v_in bigint := greatest(coalesce(p_tokens_entrada,0),0);
  v_out bigint := greatest(coalesce(p_tokens_saida,0),0);
  v_cached bigint;
  v_total bigint;
  v_custo numeric;
  v_conta boolean;
  v_cham integer := greatest(coalesce(p_chamadas,0),0);
begin
  perform private.maria_exigir_servidor();
  v_emp := private.exigir_empresa_ativa();
  if p_status not in ('concluida','erro') then raise exception 'Status inválido.'; end if;

  select * into i from public.maria_interacoes
   where id = p_interacao_id and empresa_id = v_emp and user_id = v_uid for update;
  if not found then raise exception 'Interação não encontrada.'; end if;
  if i.status <> 'reservada' then
    return jsonb_build_object('ok', true, 'ja_finalizada', true, 'custo_usd', i.custo_usd);
  end if;

  v_cached := least(greatest(coalesce(p_tokens_cached,0),0), v_in);          -- cached é subconjunto do prompt
  v_total  := greatest(coalesce(p_tokens_total, v_in + v_out), v_in + v_out); -- nunca abaixo da soma
  v_preco  := private.maria_preco_vigente(p_modelo);
  v_custo  := private.maria_calcular_custo(v_in, v_cached, v_out, v_preco);
  -- conta como interação se houve ao menos uma chamada à IA ou se concluiu normalmente
  v_conta  := (p_status = 'concluida') or v_cham > 0;

  update public.maria_interacoes set
      status = p_status,
      operacao = case when p_operacao in ('consulta','acao_preparada','confirmacao') then p_operacao else 'consulta' end,
      chamadas_groq = v_cham, tokens_entrada = v_in, tokens_saida = v_out, tokens_cached = v_cached,
      tokens_total = v_total, custo_usd = v_custo, modelo = left(coalesce(p_modelo, modelo), 120),
      preco_id = v_preco.id, finalizado_em = now(),
      ferramentas = coalesce((select array_agg(left(f, 60)) from unnest(p_ferramentas[1:30]) f), '{}'),
      erro_codigo = left(p_erro_codigo, 60)
   where id = p_interacao_id;

  insert into public.maria_uso_mensal (empresa_id, mes_ref) values (v_emp, i.mes_ref) on conflict do nothing;
  update public.maria_uso_mensal set
      interacoes     = interacoes + case when v_conta then 1 else 0 end,
      chamadas_groq  = chamadas_groq + v_cham,
      tokens_entrada = tokens_entrada + v_in,
      tokens_saida   = tokens_saida + v_out,
      tokens_cached  = tokens_cached + v_cached,
      tokens_total   = tokens_total + v_total,
      custo_usd      = custo_usd + v_custo,
      ultimo_uso     = now(),
      atualizado_em  = now()
   where empresa_id = v_emp and mes_ref = i.mes_ref;

  return jsonb_build_object('ok', true, 'custo_usd', v_custo, 'tokens_total', v_total);
end $function$

-- public.maria_uso_iniciar(p_interacao_id uuid)
CREATE OR REPLACE FUNCTION public.maria_uso_iniciar(p_interacao_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp    uuid;
  v_uid    uuid := auth.uid();
  v_cfg    jsonb;
  v_mes    date := private.maria_mes_ref();
  v_uso    public.maria_uso_mensal%rowtype;
  v_glob   public.maria_config_global%rowtype;
  v_preco  public.maria_precos_modelo%rowtype;
  v_res_n  integer; v_res_tok bigint; v_res_custo numeric;
  v_reserva_tok bigint; v_reserva_custo numeric;
  v_lim_i  integer; v_lim_t bigint; v_lim_c numeric;
  v_motivo text;
  v_pend   jsonb;
begin
  perform private.maria_exigir_servidor();
  v_emp := private.exigir_empresa_ativa();
  if p_interacao_id is null then raise exception 'Identificador da interação é obrigatório.'; end if;

  select * into v_glob from public.maria_config_global where id;
  v_cfg := private.maria_config_efetiva(v_emp);
  v_preco := private.maria_preco_vigente(v_glob.modelo_padrao);
  v_reserva_tok := v_glob.reserva_tokens;
  -- reserva de custo: pior caso (tudo cobrado como saída) — conservadora e barata de calcular.
  v_reserva_custo := round(v_reserva_tok * v_preco.usd_milhao_saida / 1000000.0, 8);

  -- Linha do mês + trava (serializa o pré-check da empresa).
  insert into public.maria_uso_mensal (empresa_id, mes_ref) values (v_emp, v_mes) on conflict do nothing;
  select * into v_uso from public.maria_uso_mensal where empresa_id = v_emp and mes_ref = v_mes for update;

  -- Reservas vencidas = a Edge Function não conseguiu finalizar (queda, timeout, JWT expirado no meio).
  -- O consumo real é desconhecido, então são DEBITADAS (1 interação + tokens reservados) em vez de sumirem:
  -- ninguém consegue "uso grátis" interrompendo a requisição. Fica registrado como erro 'reserva_expirada'.
  with exp as (
    update public.maria_interacoes set status = 'erro', erro_codigo = 'reserva_expirada', finalizado_em = now(),
           tokens_total = tokens_reservados
     where empresa_id = v_emp and status = 'reservada'
       and criado_em <= now() - make_interval(secs => v_glob.reserva_ttl_segundos)
    returning mes_ref, tokens_reservados),
  ag as (select mes_ref, count(*) as n, sum(tokens_reservados) as t from exp group by mes_ref)
  update public.maria_uso_mensal u set interacoes = u.interacoes + ag.n, tokens_total = u.tokens_total + ag.t, atualizado_em = now()
    from ag where u.empresa_id = v_emp and u.mes_ref = ag.mes_ref;
  select * into v_uso from public.maria_uso_mensal where empresa_id = v_emp and mes_ref = v_mes;

  if not (v_cfg->>'ativa')::boolean then
    v_motivo := 'desativada';
  else
    select count(*), coalesce(sum(tokens_reservados),0), coalesce(sum(custo_reservado),0)
      into v_res_n, v_res_tok, v_res_custo
      from public.maria_interacoes
     where empresa_id = v_emp and status = 'reservada'
       and criado_em > now() - make_interval(secs => v_glob.reserva_ttl_segundos);

    v_lim_i := nullif(v_cfg->>'limite_interacoes_mes','')::integer;
    v_lim_t := nullif(v_cfg->>'limite_tokens_mes','')::bigint;
    v_lim_c := nullif(v_cfg->>'limite_custo_usd_mes','')::numeric;

    if v_lim_i is not null and v_uso.interacoes + v_res_n >= v_lim_i then v_motivo := 'limite_interacoes';
    elsif v_lim_t is not null and v_uso.tokens_total + v_res_tok >= v_lim_t then v_motivo := 'limite_tokens';
    elsif v_lim_c is not null and v_uso.custo_usd + v_res_custo >= v_lim_c then v_motivo := 'limite_custo';
    end if;
  end if;

  -- Anti-abuso: no máximo 3 consultas simultâneas por usuário (protege a chave compartilhada da Groq).
  if v_motivo is null and (select count(*) from public.maria_interacoes
        where empresa_id = v_emp and user_id = v_uid and status = 'reservada'
          and criado_em > now() - make_interval(secs => v_glob.reserva_ttl_segundos)) >= 3 then
    return jsonb_build_object('permitido', false, 'motivo', 'muitas_simultaneas',
      'mensagem', 'A MARIA está recebendo muitas consultas neste momento. Aguarde alguns segundos e tente novamente.');
  end if;

  if v_motivo is not null then
    insert into public.maria_interacoes (id, empresa_id, user_id, mes_ref, status, operacao, erro_codigo, finalizado_em)
    values (p_interacao_id, v_emp, v_uid, v_mes, 'bloqueada', 'bloqueio', v_motivo, now())
    on conflict (id) do nothing;
    update public.maria_uso_mensal set bloqueios = bloqueios + 1, atualizado_em = now()
     where empresa_id = v_emp and mes_ref = v_mes;
    return jsonb_build_object('permitido', false, 'motivo', v_motivo,
      'mensagem', case when v_motivo = 'desativada'
        then 'A MARIA não está ativa para a sua empresa. Entre em contato com a Florest Sistemas.'
        else 'Seu limite mensal da MARIA foi atingido. Entre em contato com a Florest Sistemas para continuar utilizando o recurso.' end);
  end if;

  insert into public.maria_interacoes (id, empresa_id, user_id, mes_ref, status, tokens_reservados, custo_reservado, modelo)
  values (p_interacao_id, v_emp, v_uid, v_mes, 'reservada', v_reserva_tok, v_reserva_custo, v_glob.modelo_padrao);

  select jsonb_build_object('id', a.id, 'tipo', a.tipo, 'resumo', a.resumo, 'reforcada', a.reforcada, 'expira_em', a.expira_em)
    into v_pend
    from public.maria_acoes_pendentes a
   where a.empresa_id = v_emp and a.user_id = v_uid and a.status = 'pendente' and a.expira_em > now();

  return jsonb_build_object(
    'permitido', true,
    'plano', v_cfg->>'plano',
    'modelo', v_glob.modelo_padrao,
    'consultoria', (v_cfg->>'permite_consultoria')::boolean,
    'acoes', (v_cfg->>'permite_acoes')::boolean,
    'modulos', jsonb_build_object('pet', private.empresa_tem_modulo('pet'), 'bar', private.empresa_tem_modulo('bar')),
    'permissoes', jsonb_build_object(
        'financeiro', private.perm_alguma(array['financeiro','relatorios']),
        'vendas',     private.perm_alguma(array['pdv','dashboard','financeiro','fiscal','relatorios']),
        'clientes',   private.perm_alguma(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios']),
        'produtos',   private.perm_alguma(array['produtos','estoque','notas_entrada','fiscal','dashboard','relatorios','bar_pedidos']),
        'pet',        private.perm_alguma(array['pets','agenda','pacotes']),
        'bar',        private.perm_alguma(array['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_portaria','bar_configurar'])),
    'acoes_permitidas', private.maria_acoes_permitidas(),
    'acao_pendente', v_pend
  );
end $function$

-- public.mesas_pagamento_produtos(p_modulo text, p_acao text, p_atendimento_id uuid, p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.mesas_pagamento_produtos(p_modulo text, p_acao text, p_atendimento_id uuid, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
 SET lock_timeout TO '5s'
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa(); c public.bar_comandas; a public.gastronomia_atendimentos;
 d private.mesas_pagamentos_produtos; s record; soma numeric; saldo numeric; recebidos numeric; itens jsonb; selecionados jsonb; pedido jsonb:=coalesce(p_dados,'{}');
 resultado jsonb; pag uuid; antes uuid[]; novo uuid[]; formas jsonb; total numeric; r record;
BEGIN
 IF p_modulo IS NULL OR p_acao IS NULL OR p_modulo NOT IN ('bar','gastronomia') OR p_acao NOT IN ('consultar','receber') THEN RAISE EXCEPTION 'Operação inválida.'; END IF;
 IF p_modulo='bar' THEN
  IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(ARRAY['bar_visualizar','bar_mesas','bar_caixa','bar_estornar_pagamento','bar_historico_detalhar']) THEN RAISE EXCEPTION 'Sem permissão no Bar.' USING ERRCODE='42501'; END IF;
  SELECT * INTO c FROM public.bar_comandas WHERE id=p_atendimento_id AND empresa_id=e;
  IF c.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.' USING ERRCODE='42501'; END IF;
 ELSE
  PERFORM private.gastronomia_exigir('gastronomia_visualizar');
  SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_atendimento_id AND empresa_id=e AND tipo='mesa';
  IF a.id IS NULL THEN RAISE EXCEPTION 'Somente atendimento de mesa desta empresa.' USING ERRCODE='42501'; END IF;
 END IF;
 IF p_acao='receber' THEN
  IF p_modulo='bar' AND NOT private.perm('bar_caixa') THEN RAISE EXCEPTION 'Sem permissão para receber no Bar.' USING ERRCODE='42501'; END IF;
  IF p_modulo='gastronomia' THEN PERFORM private.gastronomia_exigir('gastronomia_caixa'); END IF;
  IF p_chave IS NULL THEN RAISE EXCEPTION 'Chave da operação obrigatória.'; END IF;
  -- Serializa também o mesmo identificador em contas diferentes; sem movimentação parcial.
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':mesas-produtos:'||p_modulo||':'||p_chave::text,0));
  SELECT * INTO d FROM private.mesas_pagamentos_produtos WHERE empresa_id=e AND modulo=p_modulo AND chave=p_chave;
  IF FOUND THEN
   IF d.autor IS DISTINCT FROM auth.uid() OR d.atendimento_id IS DISTINCT FROM p_atendimento_id OR d.pedido IS DISTINCT FROM pedido THEN RAISE EXCEPTION 'Chave já usada com outro conteúdo ou operador.'; END IF;
   RETURN d.resultado;
  END IF;
  IF p_modulo='bar' THEN
   PERFORM 1 FROM public.bar_mesas WHERE id=c.mesa_id AND empresa_id=e FOR UPDATE NOWAIT;
   SELECT * INTO c FROM public.bar_comandas WHERE id=p_atendimento_id AND empresa_id=e FOR UPDATE NOWAIT;
   IF c.status<>'aberta' THEN RAISE EXCEPTION 'Comanda não está aberta.'; END IF;
   IF EXISTS(SELECT 1 FROM public.bar_pagamentos WHERE empresa_id=e AND idempotencia_key=p_chave) THEN RAISE EXCEPTION 'Chave já utilizada por outro recebimento.'; END IF;
  ELSE
   SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_atendimento_id AND empresa_id=e FOR UPDATE NOWAIT;
   IF a.tipo<>'mesa' OR a.estado NOT IN ('aberto','em_ajuste') THEN RAISE EXCEPTION 'Mesa indisponível para receber.'; END IF;
   IF pedido->>'id' IS DISTINCT FROM p_atendimento_id::text THEN RAISE EXCEPTION 'Atendimento da solicitação não corresponde à mesa.'; END IF;
   IF EXISTS(SELECT 1 FROM private.gastronomia_requisicoes WHERE empresa_id=e AND chave=p_chave) THEN RAISE EXCEPTION 'Chave já utilizada por outra operação.'; END IF;
  END IF;
 END IF;
 IF p_modulo='bar' THEN SELECT calc.total_final,calc.total_pago,calc.saldo INTO total,recebidos,saldo FROM private.bar_comanda_saldo_calcular(p_atendimento_id,e) calc;
 ELSE total:=private.gastronomia_total(p_atendimento_id,e);recebidos:=private.gastronomia_pago(p_atendimento_id,e);saldo:=total-recebidos; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.item_id),'[]') INTO itens FROM private.mesas_produtos_saldos(p_modulo,p_atendimento_id,e) x;
 IF p_acao='consultar' THEN
  RETURN jsonb_build_object('empresa_id',e,'modulo',p_modulo,'atendimento_id',p_atendimento_id,'saldo_financeiro',greatest(saldo,0),'total',total,
   'sem_discriminacao',recebidos-coalesce((SELECT sum(x.valor) FROM private.mesas_produtos_recebimentos(p_modulo,p_atendimento_id,e) x WHERE NOT x.estornado),0),
   'habilitado',NOT EXISTS(SELECT 1 FROM jsonb_array_elements(itens) x WHERE (x->>'legado')::boolean),
   'itens',itens,'recebimentos',(SELECT coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object('observacao',coalesce((SELECT mp.pedido->>'observacao' FROM private.mesas_pagamentos_produtos mp WHERE mp.empresa_id=e AND mp.modulo=p_modulo AND mp.atendimento_id=p_atendimento_id AND mp.pagamento_id=x.id LIMIT 1),''))),'[]') FROM private.mesas_produtos_recebimentos(p_modulo,p_atendimento_id,e) x));
 END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(itens) x WHERE (x->>'legado')::boolean) THEN RAISE EXCEPTION 'Conta com pagamento legado por itens: use o recebimento existente, sem conversão automática.'; END IF;
 selecionados:=pedido->'produtos_selecionados';
 IF jsonb_typeof(selecionados) IS DISTINCT FROM 'array' OR jsonb_array_length(selecionados) NOT BETWEEN 1 AND 200 THEN RAISE EXCEPTION 'Selecione de 1 a 200 lançamentos.'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric) WHERE x.item_id IS NULL OR x.valor IS NULL OR x.valor<=0 OR x.valor<>round(x.valor,2))
 OR (SELECT count(*) FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric))<>(SELECT count(DISTINCT x.item_id) FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric))
 THEN RAISE EXCEPTION 'Lançamentos repetidos ou valores inválidos.'; END IF;
 FOR r IN SELECT * FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric) LOOP
  SELECT x.* INTO s FROM jsonb_to_recordset(itens) x(item_id uuid,nome text,pendente numeric,cancelado boolean) WHERE x.item_id=r.item_id;
  IF NOT FOUND OR s.cancelado OR r.valor>s.pendente THEN RAISE EXCEPTION 'Lançamento indisponível ou valor superior ao saldo do produto. Atualize a mesa.' USING ERRCODE='40001'; END IF;
 END LOOP;
 SELECT sum(x.valor) INTO soma FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric);
 IF soma>saldo OR soma<=0 THEN RAISE EXCEPTION 'Valor superior ao saldo financeiro da mesa.'; END IF;
 formas:=pedido->'formas';
 IF jsonb_typeof(formas) IS DISTINCT FROM 'array' OR jsonb_array_length(formas) NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'Forma de pagamento inválida.'; END IF;
 IF EXISTS(SELECT 1 FROM jsonb_to_recordset(formas) x(valor numeric) WHERE x.valor IS NULL OR x.valor<=0 OR x.valor<>round(x.valor,2))
 OR (SELECT sum(x.valor) FROM jsonb_to_recordset(formas) x(valor numeric)) IS DISTINCT FROM soma THEN RAISE EXCEPTION 'A soma dos produtos deve ser exatamente igual ao recebimento.'; END IF;
 -- Uma linha informativa por lançamento; nenhum preço/quantidade original é alterado.
 SELECT jsonb_agg(jsonb_build_object('item_id',x.item_id,'nome',y->>'nome','valor',x.valor) ORDER BY x.item_id) INTO selecionados
 FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric) JOIN jsonb_array_elements(itens) y ON (y->>'item_id')::uuid=x.item_id;
 IF p_modulo='bar' THEN
  IF pedido->>'valor' IS NOT NULL AND (pedido->>'valor')::numeric IS DISTINCT FROM soma THEN RAISE EXCEPTION 'Valor recebido diverge da seleção.'; END IF;
  SELECT * INTO r FROM public.bar_comanda_pagar_valor(p_atendimento_id,soma,formas,p_chave,(pedido->>'desconto')::numeric,(pedido->>'acrescimo')::numeric,(pedido->>'taxa_servico')::numeric);
  pag:=r.pagamento_id;resultado:=jsonb_build_array(to_jsonb(r));
 ELSE
  IF jsonb_array_length(formas)<>1 THEN RAISE EXCEPTION 'Seleção de produtos utiliza uma forma por recebimento; o fluxo existente de outras operações permanece disponível.'; END IF;
  SELECT coalesce(array_agg(p.id),'{}') INTO antes FROM public.gastronomia_pagamentos p WHERE p.empresa_id=e AND p.atendimento_id=p_atendimento_id;
  resultado:=public.gastronomia_rpc('receber',pedido-'produtos_selecionados',p_chave);
  SELECT array_agg(p.id) INTO novo FROM public.gastronomia_pagamentos p WHERE p.empresa_id=e AND p.atendimento_id=p_atendimento_id AND NOT(p.id=ANY(antes));
  IF coalesce(array_length(novo,1),0)<>1 THEN RAISE EXCEPTION 'Não foi identificado um único recebimento; operação revertida.'; END IF;
  pag:=novo[1];
 END IF;
 IF (p_modulo='bar' AND NOT EXISTS(SELECT 1 FROM public.bar_pagamentos p WHERE p.id=pag AND p.empresa_id=e AND p.comanda_id=p_atendimento_id AND NOT p.estornado AND p.total=soma))
 OR (p_modulo='gastronomia' AND NOT EXISTS(SELECT 1 FROM public.gastronomia_pagamentos p WHERE p.id=pag AND p.empresa_id=e AND p.atendimento_id=p_atendimento_id AND NOT p.estornado AND p.valor=soma))
 THEN RAISE EXCEPTION 'Recebimento não corresponde à conta ou ao valor; discriminação recusada.'; END IF;
 -- Revalida também depois de ajustes do recebimento: erro desfaz o motor financeiro e seus efeitos.
 FOR r IN SELECT * FROM jsonb_to_recordset(selecionados) x(item_id uuid,valor numeric) LOOP
  SELECT x.* INTO s FROM private.mesas_produtos_saldos(p_modulo,p_atendimento_id,e) x WHERE x.item_id=r.item_id;
  IF NOT FOUND OR s.cancelado OR r.valor>s.pendente THEN RAISE EXCEPTION 'Ajustes da conta mudaram o saldo dos produtos; operação integralmente revertida.'; END IF;
 END LOOP;
 INSERT INTO private.mesas_pagamentos_produtos(empresa_id,modulo,atendimento_id,bar_pagamento_id,gastronomia_pagamento_id,chave,autor,pedido,resultado,valor,itens)
 VALUES(e,p_modulo,p_atendimento_id,CASE WHEN p_modulo='bar' THEN pag END,CASE WHEN p_modulo='gastronomia' THEN pag END,p_chave,auth.uid(),pedido,resultado,soma,selecionados);
 RETURN resultado;
END $function$

-- public.notas_entrada_confirmar(p_nota jsonb)
CREATE OR REPLACE FUNCTION public.notas_entrada_confirmar(p_nota jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm('notas_entrada') then
    raise exception 'Você não tem permissão para lançar notas de entrada.' using errcode = '42501';
  end if;
  return private.notas_entrada_confirmar(p_nota);
end;
$function$

-- public.notas_entrada_produtos_buscar(p_termo text, p_pagina integer, p_gtins text[])
CREATE OR REPLACE FUNCTION public.notas_entrada_produtos_buscar(p_termo text DEFAULT ''::text, p_pagina integer DEFAULT 0, p_gtins text[] DEFAULT NULL::text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.empresa_id_ativa(); term text:=btrim(coalesce(p_termo,'')); pattern text; prefix text; gtins text[]; size integer:=20; result jsonb;
BEGIN
 IF e IS NULL OR NOT private.perm('notas_entrada') THEN RAISE EXCEPTION 'Sem permissão para vincular itens de Notas de Entrada.' USING ERRCODE='42501'; END IF;
 IF p_pagina IS NULL OR p_pagina<0 OR length(term)>120 THEN RAISE EXCEPTION 'Pesquisa ou página inválida.'; END IF;
 IF p_gtins IS NOT NULL THEN
  IF cardinality(p_gtins)>100 OR EXISTS(SELECT 1 FROM unnest(p_gtins) g WHERE g IS NULL OR g !~ '^[0-9]{8,14}$') THEN RAISE EXCEPTION 'Lote de GTIN inválido (até 100).'; END IF;
  SELECT array_agg(DISTINCT nullif(ltrim(g,'0'),'')) INTO gtins FROM unnest(p_gtins) g; size:=100;
 ELSIF term='' THEN RETURN jsonb_build_object('versao','ne_20261026_v1','produtos','[]'::jsonb,'pagina',p_pagina,'tem_mais',false); END IF;
 pattern:='%'||replace(replace(replace(term,chr(92),chr(92)||chr(92)),'%',chr(92)||'%'),'_',chr(92)||'_')||'%';
 prefix:=substr(pattern,2);
 WITH hits AS MATERIALIZED (
  SELECT p.id,p.nome,p.codigo,p.gtin,p.unidade_comercial,p.quantidade_estoque,p.preco_venda,p.ativo,
    CASE WHEN nullif(ltrim(p.gtin,'0'),'')=nullif(ltrim(term,'0'),'') THEN 0 WHEN lower(p.codigo)=lower(term) THEN 1 WHEN p.nome ILIKE prefix THEN 2 ELSE 3 END AS prioridade
  FROM public.produtos p
  WHERE p.empresa_id=e AND CASE WHEN p_gtins IS NOT NULL THEN p.gtin IS NOT NULL AND nullif(ltrim(p.gtin,'0'),'')=ANY(gtins)
    ELSE p.ativo AND (p.nome ILIKE pattern OR p.codigo ILIKE prefix OR (p.gtin IS NOT NULL AND nullif(ltrim(p.gtin,'0'),'')=nullif(ltrim(term,'0'),''))) END
  ORDER BY prioridade,lower(p.nome),p.id LIMIT size+1 OFFSET CASE WHEN p_gtins IS NULL THEN p_pagina::bigint*size ELSE 0 END
 ), numbered AS (SELECT h.*,row_number() OVER(ORDER BY prioridade,lower(nome),id) AS rn FROM hits h)
 SELECT jsonb_build_object('versao','ne_20261026_v1','produtos',coalesce(jsonb_agg(to_jsonb(h)-'prioridade'-'rn' ORDER BY h.rn) FILTER(WHERE h.rn<=size),'[]'::jsonb),'pagina',p_pagina,'tem_mais',coalesce(max(h.rn)>size,false)) INTO result FROM numbered h;
 RETURN result;
END $function$

-- public.notas_entrada_produtos_vinculados(p_fornecedor uuid, p_codigos text[])
CREATE OR REPLACE FUNCTION public.notas_entrada_produtos_vinculados(p_fornecedor uuid, p_codigos text[])
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.empresa_id_ativa();result jsonb;
BEGIN
 IF e IS NULL OR NOT coalesce(private.perm('notas_entrada'),false) THEN RAISE EXCEPTION 'Sem permissão para vincular itens de Notas de Entrada.' USING ERRCODE='42501';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.fornecedores WHERE id=p_fornecedor AND empresa_id=e) THEN RAISE EXCEPTION 'Fornecedor não encontrado nesta empresa.' USING ERRCODE='42501';END IF;
 IF p_codigos IS NULL OR cardinality(p_codigos)>100 OR EXISTS(SELECT 1 FROM unnest(p_codigos) c WHERE c IS NULL OR length(c)>200 OR btrim(c)='') THEN RAISE EXCEPTION 'Lote de códigos do fornecedor inválido (até 100).';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('codigo_fornecedor',pf.codigo_produto_fornecedor,'produto',jsonb_build_object('id',p.id,'nome',p.nome,'codigo',p.codigo,'gtin',p.gtin,'unidade_comercial',p.unidade_comercial,'quantidade_estoque',p.quantidade_estoque,'preco_venda',p.preco_venda,'ativo',p.ativo)) ORDER BY pf.codigo_produto_fornecedor),'[]') INTO result
 FROM public.produto_fornecedor pf JOIN public.produtos p ON p.id=pf.produto_id AND p.empresa_id=e
 WHERE pf.empresa_id=e AND pf.fornecedor_id=p_fornecedor AND pf.codigo_produto_fornecedor=ANY(p_codigos);
 RETURN jsonb_build_object('versao','ne_vinculos_20261119_v1','vinculos',result);
END $function$

-- public.pdv_atalhos_listar()
CREATE OR REPLACE FUNCTION public.pdv_atalhos_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar o PDV.' using errcode = '42501';
  end if;
  return coalesce((
    select jsonb_agg(jsonb_build_object(
             'id', a.id,
             'nome', a.nome,
             'imagem', a.imagem,
             'produtos', coalesce((
                select jsonb_agg(jsonb_build_object('produto_id', ap.produto_id, 'imagem', ap.imagem)
                                 order by ap.ordem, ap.produto_id)
                  from public.pdv_atalhos_produtos ap
                 where ap.atalho_id = a.id and ap.empresa_id = a.empresa_id), '[]'::jsonb))
           order by a.ordem, a.criado_em, a.id)
      from public.pdv_atalhos a
     where a.empresa_id = v_empresa), '[]'::jsonb);
end;
$function$

-- public.pdv_atalhos_salvar(p_atalhos jsonb)
CREATE OR REPLACE FUNCTION public.pdv_atalhos_salvar(p_atalhos jsonb)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_uid     uuid := (select auth.uid());
  v_a       jsonb;
  v_p       jsonb;
  v_id      uuid;
  v_ordem   integer := 0;
  v_pord    integer;
  v_ids     uuid[] := '{}';
  v_pid     uuid;
  v_img     text;
begin
  if not exists (select 1 from public.perfis p
                  where p.id = v_uid and p.empresa_id = v_empresa and p.ativo and p.papel = 'proprietario') then
    raise exception 'Só o proprietário da empresa pode configurar os atalhos do PDV.' using errcode = '42501';
  end if;
  if p_atalhos is null or jsonb_typeof(p_atalhos) <> 'array' then
    raise exception 'Lista de atalhos inválida.';
  end if;
  if jsonb_array_length(p_atalhos) > 30 then
    raise exception 'No máximo 30 atalhos por empresa.';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('pdv_atalhos:' || v_empresa::text, 0));

  for v_a in select value from jsonb_array_elements(p_atalhos) loop
    begin
      v_id := (v_a->>'id')::uuid;
    exception when others then
      raise exception 'Atalho com identificador inválido.';
    end;
    if v_id = any (v_ids) then
      raise exception 'Atalho repetido na lista.';
    end if;
    if length(btrim(coalesce(v_a->>'nome', ''))) not between 1 and 40 then
      raise exception 'O nome do atalho deve ter de 1 a 40 caracteres.';
    end if;
    if jsonb_typeof(coalesce(v_a->'produtos', '[]'::jsonb)) <> 'array'
       or jsonb_array_length(coalesce(v_a->'produtos', '[]'::jsonb)) > 100 then
      raise exception 'No máximo 100 produtos por atalho.';
    end if;
    -- um id de atalho de OUTRA empresa nunca é sobrescrito
    if exists (select 1 from public.pdv_atalhos x where x.id = v_id and x.empresa_id <> v_empresa) then
      raise exception 'Atalho com identificador inválido.';
    end if;
    v_ids := v_ids || v_id;

    insert into public.pdv_atalhos as t (id, empresa_id, nome, imagem, ordem, atualizado_por)
    values (v_id, v_empresa, btrim(v_a->>'nome'), nullif(v_a->>'imagem', ''), v_ordem, v_uid)
    on conflict (id) do update
       set nome = excluded.nome, imagem = excluded.imagem, ordem = excluded.ordem,
           atualizado_por = excluded.atualizado_por
     where t.empresa_id = v_empresa;
    v_ordem := v_ordem + 1;

    delete from public.pdv_atalhos_produtos where atalho_id = v_id and empresa_id = v_empresa;
    v_pord := 0;
    for v_p in select value from jsonb_array_elements(coalesce(v_a->'produtos', '[]'::jsonb)) loop
      begin
        v_pid := (v_p->>'produto_id')::uuid;
      exception when others then
        continue;
      end;
      v_img := nullif(v_p->>'imagem', '');
      insert into public.pdv_atalhos_produtos (atalho_id, empresa_id, produto_id, ordem, imagem)
      select v_id, v_empresa, pr.id, v_pord, v_img
        from public.produtos pr
       where pr.id = v_pid and pr.empresa_id = v_empresa
      on conflict (atalho_id, produto_id) do nothing;
      v_pord := v_pord + 1;
    end loop;
  end loop;

  delete from public.pdv_atalhos where empresa_id = v_empresa and not (id = any (v_ids));
  return v_ordem;
end;
$function$

-- public.pdv_comanda_abrir(p_comanda_id uuid, p_cliente_id uuid)
CREATE OR REPLACE FUNCTION public.pdv_comanda_abrir(p_comanda_id uuid, p_cliente_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa      uuid := private.exigir_empresa_ativa();
  v_slot         public.pdv_comandas%rowtype;
  v_cliente_nome text;
  v_sessao       uuid;
  v_cli_atual    uuid;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;
  if p_comanda_id is null then
    raise exception 'Informe a comanda.';
  end if;
  if p_cliente_id is null then
    raise exception 'Informe o cliente: toda comanda precisa de um cliente cadastrado.';
  end if;

  -- trava a posição: dois "abrir" simultâneos nunca abrem duas sessões
  select * into v_slot
    from public.pdv_comandas c
   where c.id = p_comanda_id and c.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  if not v_slot.ativa then
    raise exception 'Esta comanda está desativada.';
  end if;

  select cl.nome into v_cliente_nome
    from public.clientes cl
   where cl.id = p_cliente_id and cl.empresa_id = v_empresa;
  if not found then
    raise exception 'Cliente não encontrado.';
  end if;

  if v_slot.sessao_atual_id is not null then
    select s.cliente_id into v_cli_atual
      from public.pdv_comandas_sessoes s
     where s.id = v_slot.sessao_atual_id and s.empresa_id = v_empresa;
    if v_cli_atual = p_cliente_id then
      -- repetição (duplo clique/reenvio) para o MESMO cliente: devolve a sessão que já existe
      return jsonb_build_object('sessao_id', v_slot.sessao_atual_id, 'comanda_id', v_slot.id, 'numero', v_slot.numero,
                                'cliente_id', p_cliente_id, 'cliente_nome', v_cliente_nome, 'repetida', true);
    end if;
    raise exception 'A comanda % já está aberta para outro cliente.', v_slot.numero;
  end if;

  insert into public.pdv_comandas_sessoes (empresa_id, comanda_id, cliente_id, aberta_por)
  values (v_empresa, v_slot.id, p_cliente_id, (select auth.uid()))
  returning id into v_sessao;

  update public.pdv_comandas
     set status = 'aberta', sessao_atual_id = v_sessao
   where id = v_slot.id and empresa_id = v_empresa;

  return jsonb_build_object('sessao_id', v_sessao, 'comanda_id', v_slot.id, 'numero', v_slot.numero,
                            'cliente_id', p_cliente_id, 'cliente_nome', v_cliente_nome, 'repetida', false);
end;
$function$

-- public.pdv_comanda_cancelar(p_sessao_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.pdv_comanda_cancelar(p_sessao_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_sessao  public.pdv_comandas_sessoes%rowtype;
  v_motivo  text := nullif(btrim(coalesce(p_motivo, '')), '');
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;
  if p_sessao_id is null then
    raise exception 'Informe a comanda.';
  end if;
  if v_motivo is not null and length(v_motivo) > 200 then
    raise exception 'Motivo longo demais (máximo 200 caracteres).';
  end if;

  select * into v_sessao
    from public.pdv_comandas_sessoes s
   where s.id = p_sessao_id and s.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  if v_sessao.status = 'cancelada' then
    return jsonb_build_object('sessao_id', v_sessao.id, 'ja_cancelada', true);
  end if;
  if v_sessao.status = 'finalizada' then
    raise exception 'Esta comanda já foi finalizada.';
  end if;
  if exists (select 1 from public.pdv_comandas_itens i
              where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo') then
    raise exception 'Cancele (remova) os itens da comanda antes de cancelá-la, para o estoque ser devolvido.';
  end if;

  update public.pdv_comandas_sessoes
     set status = 'cancelada', cancelada_em = now(), cancelada_por = (select auth.uid()), motivo_cancelamento = v_motivo
   where id = v_sessao.id and empresa_id = v_empresa;

  update public.pdv_comandas
     set status = 'livre', sessao_atual_id = null
   where id = v_sessao.comanda_id and empresa_id = v_empresa and sessao_atual_id = v_sessao.id;

  return jsonb_build_object('sessao_id', v_sessao.id, 'ja_cancelada', false);
end;
$function$

-- public.pdv_comanda_finalizar(p_sessao_id uuid, p_chave_idempotencia text, p_pagamentos jsonb, p_nota_prazo boolean, p_cpf_nota text)
CREATE OR REPLACE FUNCTION public.pdv_comanda_finalizar(p_sessao_id uuid, p_chave_idempotencia text, p_pagamentos jsonb DEFAULT NULL::jsonb, p_nota_prazo boolean DEFAULT false, p_cpf_nota text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa    uuid := private.exigir_empresa_ativa();
  v_chave      text := btrim(coalesce(p_chave_idempotencia, ''));
  v_prazo      boolean := coalesce(p_nota_prazo, false);
  v_sessao     public.pdv_comandas_sessoes%rowtype;
  v_cpf_nota   text;
  v_qtd_itens  integer;
  v_total      numeric(14,2);
  v_total_iv   numeric(14,2);
  v_qtd_pag    integer;
  v_qtd_formas integer;
  v_unica      text;
  v_soma       numeric;
  v_forma      text;
  v_numero     bigint;
  v_venda      uuid;
  v_iv         bigint;
  v_titulo     uuid;
  v_venc       date;
  v_caixa      uuid;
  r            record;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para registrar vendas.' using errcode = '42501';
  end if;
  if p_sessao_id is null then
    raise exception 'Informe a comanda.';
  end if;
  if length(v_chave) < 8 or length(v_chave) > 100 then
    raise exception 'Chave de finalização inválida (8 a 100 caracteres).';
  end if;

  -- trava a sessão: duplo clique/duas abas serializam aqui; a segunda chamada vê a comanda já finalizada
  select * into v_sessao
    from public.pdv_comandas_sessoes s
   where s.id = p_sessao_id and s.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  -- IDEMPOTÊNCIA: mesma chave numa comanda já finalizada devolve a MESMA venda/título (nada novo é criado)
  if v_sessao.status = 'finalizada' then
    if v_sessao.finalizacao_chave = v_chave then
      select v.numero_venda into v_numero from public.vendas v where v.id = v_sessao.venda_id and v.empresa_id = v_empresa;
      select cr.id, cr.vencimento into v_titulo, v_venc
        from public.contas_receber cr
       where cr.empresa_id = v_empresa and cr.venda_id = v_sessao.venda_id and cr.origem = 'nota_prazo';
      select v.forma_pagamento into v_forma from public.vendas v where v.id = v_sessao.venda_id and v.empresa_id = v_empresa;
      return jsonb_build_object('venda_id', v_sessao.venda_id, 'numero_venda', v_numero, 'total', v_sessao.total_final,
                                'forma_pagamento', v_forma, 'titulo_id', v_titulo, 'vencimento', v_venc, 'repetida', true);
    end if;
    raise exception 'Esta comanda já foi finalizada.';
  end if;
  if v_sessao.status = 'cancelada' then
    raise exception 'Esta comanda foi cancelada.';
  end if;

  -- Migration 032: finalizar (paga ou a prazo) é uma VENDA do PDV: exige Caixa PDV aberto. Fica depois do
  -- replay idempotente acima (repetir uma finalização já feita nunca falha por caixa fechado depois).
  v_caixa := private.caixa_exigir_aberto('PDV');

  -- a chave nunca pode ter sido usada por OUTRA comanda
  if exists (select 1 from public.pdv_comandas_sessoes s
              where s.empresa_id = v_empresa and s.finalizacao_chave = v_chave and s.id <> v_sessao.id) then
    raise exception 'Chave de finalização já utilizada em outra comanda. Gere uma nova chave.';
  end if;

  -- modo: OU pagamentos (venda paga) OU nota a prazo (título); nunca os dois, nunca nenhum
  if v_prazo then
    if p_pagamentos is not null and not (jsonb_typeof(p_pagamentos) = 'array' and jsonb_array_length(p_pagamentos) = 0) then
      raise exception 'Nota a Prazo não recebe pagamentos: o valor fica a receber.';
    end if;
  else
    if p_pagamentos is null then
      raise exception 'Informe os pagamentos da comanda ou finalize como Nota a Prazo.';
    end if;
  end if;

  -- CPF na nota (opcional) — mesma validação de registrar_venda
  v_cpf_nota := nullif(regexp_replace(coalesce(p_cpf_nota, ''), '[^0-9]', '', 'g'), '');
  if v_cpf_nota is not null and not private.cpf_valido(v_cpf_nota) then
    raise exception 'CPF informado na nota é inválido.';
  end if;

  -- itens ativos (o total vem dos subtotais gravados nos itens: preços já fixados no lançamento)
  select count(*)::integer, coalesce(sum(i.subtotal), 0)
    into v_qtd_itens, v_total
    from public.pdv_comandas_itens i
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo';
  if v_qtd_itens = 0 then
    raise exception 'A comanda não tem itens.';
  end if;
  if v_total <= 0 then
    raise exception 'A comanda não tem valor a cobrar (total zero).';
  end if;

  if v_prazo then
    v_forma := 'Nota a Prazo';
  else
    -- valida os pagamentos (mesma função da Migration 028) ANTES de criar qualquer coisa
    select count(*)::integer, count(distinct x.forma_pagamento)::integer, min(x.forma_pagamento), coalesce(sum(x.valor), 0)
      into v_qtd_pag, v_qtd_formas, v_unica, v_soma
      from private.venda_mista_validar_pagamentos(p_pagamentos) x;
    if round(v_soma * 100)::bigint <> round(v_total * 100)::bigint then
      raise exception 'A soma dos pagamentos (R$ %) não é igual ao total da comanda (R$ %).',
        replace(v_soma::text, '.', ','), replace(v_total::text, '.', ',');
    end if;
    v_forma := case when v_qtd_formas = 1 then v_unica else 'dividido' end;
  end if;

  -- numeração normal de vendas (a linha do contador serializa vendas simultâneas) — igual a registrar_venda
  insert into public.contadores_venda as c (empresa_id, ultimo_numero)
  values (v_empresa, 1)
  on conflict (empresa_id) do update set ultimo_numero = c.ultimo_numero + 1
  returning c.ultimo_numero into v_numero;

  insert into public.vendas (empresa_id, numero_venda, cliente_id, forma_pagamento, total, criado_por, cpf_nota, caixa_id)
  values (v_empresa, v_numero, v_sessao.cliente_id, v_forma, v_total, (select auth.uid()), v_cpf_nota, v_caixa)
  returning id into v_venda;

  -- itens_venda: um por item ativo, na ordem do lançamento. SEM tocar em produtos.quantidade_estoque
  -- (o estoque já foi baixado em cada lançamento).
  for r in
    select i.id, i.produto_id, i.quantidade, i.preco_unitario
      from public.pdv_comandas_itens i
     where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo'
     order by i.seq
  loop
    insert into public.itens_venda (empresa_id, venda_id, produto_id, quantidade, preco_unitario)
    values (v_empresa, v_venda, r.produto_id, r.quantidade, r.preco_unitario)
    returning id into v_iv;

    update public.pdv_comandas_itens set item_venda_id = v_iv where id = r.id and empresa_id = v_empresa;
  end loop;

  -- defesa: o total da venda tem que ser exatamente a soma dos itens gravados
  select coalesce(sum(iv.subtotal), 0) into v_total_iv
    from public.itens_venda iv where iv.empresa_id = v_empresa and iv.venda_id = v_venda;
  if round(v_total_iv * 100)::bigint <> round(v_total * 100)::bigint then
    raise exception 'Inconsistência no total da venda (itens R$ %, comanda R$ %). Nada foi gravado.', v_total_iv, v_total;
  end if;

  if v_prazo then
    -- venda SEM pagamento recebido + UM título; vencimento = último dia do mês da venda (fuso do negócio)
    v_venc := private.ultimo_dia_do_mes(private.pdv_hoje());
    insert into public.contas_receber (empresa_id, cliente_id, venda_id, origem, valor_original, saldo_aberto, vencimento, criado_por)
    values (v_empresa, v_sessao.cliente_id, v_venda, 'nota_prazo', v_total, v_total, v_venc, (select auth.uid()))
    returning id into v_titulo;
  else
    insert into public.vendas_pagamentos (empresa_id, venda_id, forma_pagamento, valor, ordem, criado_por, caixa_id)
    select v_empresa, v_venda, x.forma_pagamento, x.valor, x.ordem, (select auth.uid()), v_caixa
      from private.venda_mista_validar_pagamentos(p_pagamentos) x
     order by x.ordem;
  end if;

  perform private.taxas_registrar('pdv',p.id,p_pagamentos->(p.ordem-1)) from public.vendas_pagamentos p where p.empresa_id=v_empresa and p.venda_id=v_venda;

  update public.pdv_comandas_sessoes
     set status = 'finalizada', venda_id = v_venda, finalizada_em = now(), finalizada_por = (select auth.uid()),
         tipo_fechamento = case when v_prazo then 'nota_prazo' else 'pagamento' end,
         finalizacao_chave = v_chave, total_final = v_total
   where id = v_sessao.id and empresa_id = v_empresa;

  -- libera a posição para um novo cliente (histórico fica em pdv_comandas_sessoes/itens)
  update public.pdv_comandas
     set status = 'livre', sessao_atual_id = null
   where id = v_sessao.comanda_id and empresa_id = v_empresa and sessao_atual_id = v_sessao.id;

  return jsonb_build_object('venda_id', v_venda, 'numero_venda', v_numero, 'total', v_total,
                            'forma_pagamento', v_forma, 'titulo_id', v_titulo, 'vencimento', v_venc, 'repetida', false);
end;
$function$

-- public.pdv_comanda_item_adicionar(p_sessao_id uuid, p_produto_id uuid, p_quantidade numeric)
CREATE OR REPLACE FUNCTION public.pdv_comanda_item_adicionar(p_sessao_id uuid, p_produto_id uuid, p_quantidade numeric DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_qtd         numeric(14,4);
  v_sessao      public.pdv_comandas_sessoes%rowtype;
  v_ativos      integer;
  v_sem_estoque boolean;
  v_nome        text;
  v_estoque     numeric;
  v_preco       numeric(14,2);
  v_item        uuid;
  v_subtotal    numeric(14,2);
  v_total       numeric(14,2);
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;
  if p_sessao_id is null or p_produto_id is null then
    raise exception 'Informe a comanda e o produto.';
  end if;
  if p_quantidade is null or p_quantidade <= 0 or p_quantidade > 100000 then
    raise exception 'Quantidade inválida (precisa ser maior que zero).';
  end if;
  v_qtd := round(p_quantidade, 4);
  if v_qtd <= 0 then
    raise exception 'Quantidade inválida (precisa ser maior que zero).';
  end if;

  -- trava a sessão: serializa lançamentos, cancelamentos e finalização desta comanda
  select * into v_sessao
    from public.pdv_comandas_sessoes s
   where s.id = p_sessao_id and s.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;
  if v_sessao.status <> 'aberta' then
    raise exception 'Esta comanda não está aberta (já foi finalizada ou cancelada).';
  end if;

  select count(*)::integer into v_ativos
    from public.pdv_comandas_itens i
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo';
  if v_ativos >= 500 then
    raise exception 'Itens demais nesta comanda (máximo 500 lançamentos ativos).';
  end if;

  -- mesma regra de registrar_venda: configuração POR EMPRESA (sem linha = desligado)
  select coalesce((select c.permitir_venda_sem_estoque from public.configuracoes_empresa c where c.empresa_id = v_empresa), false)
    into v_sem_estoque;

  -- trava o produto (FOR UPDATE), confere estoque e dá baixa AGORA
  select p.nome, p.quantidade_estoque, p.preco_venda
    into v_nome, v_estoque, v_preco
    from public.produtos p
   where p.id = p_produto_id and p.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Produto não encontrado.';
  end if;
  perform private.produto_exigir_ativo(v_empresa, p_produto_id);   -- [046:pdv_comanda_item]
  if v_estoque < v_qtd and not v_sem_estoque then
    raise exception 'Estoque insuficiente para "%": disponível %, solicitado %.', v_nome, v_estoque, v_qtd;
  end if;

  update public.produtos
     set quantidade_estoque = quantidade_estoque - v_qtd
   where id = p_produto_id and empresa_id = v_empresa;

  -- snapshot do preço (servidor): mudar o preço do produto depois NÃO altera este item
  insert into public.pdv_comandas_itens (empresa_id, sessao_id, produto_id, quantidade, preco_unitario, criado_por)
  values (v_empresa, v_sessao.id, p_produto_id, v_qtd, v_preco, (select auth.uid()))
  returning id, subtotal into v_item, v_subtotal;

  select coalesce(sum(i.subtotal), 0) into v_total
    from public.pdv_comandas_itens i
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo';

  return jsonb_build_object('item_id', v_item, 'produto_id', p_produto_id, 'produto_nome', v_nome,
                            'quantidade', v_qtd, 'preco_unitario', v_preco, 'subtotal', v_subtotal,
                            'total_comanda', v_total);
end;
$function$

-- public.pdv_comanda_item_cancelar(p_item_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.pdv_comanda_item_cancelar(p_item_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_sessao_id uuid;
  v_sessao    public.pdv_comandas_sessoes%rowtype;
  v_item      public.pdv_comandas_itens%rowtype;
  v_motivo    text := nullif(btrim(coalesce(p_motivo, '')), '');
  v_total     numeric(14,2);
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;
  if p_item_id is null then
    raise exception 'Informe o item.';
  end if;
  if v_motivo is not null and length(v_motivo) > 200 then
    raise exception 'Motivo longo demais (máximo 200 caracteres).';
  end if;

  -- 1) descobre a sessão (sem travar) -> 2) trava a sessão -> 3) trava o item e relê o estado
  select i.sessao_id into v_sessao_id
    from public.pdv_comandas_itens i
   where i.id = p_item_id and i.empresa_id = v_empresa;
  if not found then
    raise exception 'Item não encontrado.';
  end if;

  select * into v_sessao
    from public.pdv_comandas_sessoes s
   where s.id = v_sessao_id and s.empresa_id = v_empresa
     for update;

  select * into v_item
    from public.pdv_comandas_itens i
   where i.id = p_item_id and i.empresa_id = v_empresa
     for update;

  -- já cancelado (duplo clique/reenvio): NÃO devolve estoque de novo
  if v_item.status = 'cancelado' then
    return jsonb_build_object('item_id', v_item.id, 'ja_cancelado', true, 'quantidade_devolvida', 0);
  end if;

  if v_sessao.status <> 'aberta' then
    raise exception 'Esta comanda já foi finalizada ou cancelada: o item não pode mais ser cancelado por aqui.';
  end if;

  -- devolve EXATAMENTE a quantidade deste item (produto travado, mesma ordem de travas do lançamento)
  perform 1
    from public.produtos p
   where p.id = v_item.produto_id and p.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Produto do item não encontrado.';
  end if;

  update public.produtos
     set quantidade_estoque = quantidade_estoque + v_item.quantidade
   where id = v_item.produto_id and empresa_id = v_empresa;

  update public.pdv_comandas_itens
     set status = 'cancelado', cancelado_em = now(), cancelado_por = (select auth.uid()), motivo_cancelamento = v_motivo
   where id = v_item.id and empresa_id = v_empresa and status = 'ativo';

  select coalesce(sum(i.subtotal), 0) into v_total
    from public.pdv_comandas_itens i
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo';

  return jsonb_build_object('item_id', v_item.id, 'ja_cancelado', false,
                            'quantidade_devolvida', v_item.quantidade, 'total_comanda', v_total);
end;
$function$

-- public.pdv_comanda_obter(p_comanda_id uuid)
CREATE OR REPLACE FUNCTION public.pdv_comanda_obter(p_comanda_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_slot    public.pdv_comandas%rowtype;
  v_sessao  public.pdv_comandas_sessoes%rowtype;
  v_nome    text;
  v_itens   jsonb;
  v_total   numeric(14,2);
  v_cancel  integer;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;
  if p_comanda_id is null then
    raise exception 'Informe a comanda.';
  end if;

  select * into v_slot from public.pdv_comandas c where c.id = p_comanda_id and c.empresa_id = v_empresa;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  if v_slot.sessao_atual_id is null then
    return jsonb_build_object('comanda_id', v_slot.id, 'numero', v_slot.numero, 'status', 'livre',
                              'sessao_id', null, 'cliente_id', null, 'cliente_nome', null,
                              'itens', '[]'::jsonb, 'total', 0, 'qtd_itens', 0);
  end if;

  select * into v_sessao from public.pdv_comandas_sessoes s where s.id = v_slot.sessao_atual_id and s.empresa_id = v_empresa;
  select cl.nome into v_nome from public.clientes cl where cl.id = v_sessao.cliente_id and cl.empresa_id = v_empresa;

  select coalesce(jsonb_agg(jsonb_build_object(
           'item_id',        i.id,
           'produto_id',     i.produto_id,
           'produto_nome',   p.nome,
           'quantidade',     i.quantidade,
           'preco_unitario', i.preco_unitario,
           'subtotal',       i.subtotal,
           'lancado_em',     i.criado_em
         ) order by i.seq), '[]'::jsonb),
         coalesce(sum(i.subtotal), 0)
    into v_itens, v_total
    from public.pdv_comandas_itens i
    join public.produtos p on p.empresa_id = i.empresa_id and p.id = i.produto_id
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'ativo';

  select count(*)::integer into v_cancel
    from public.pdv_comandas_itens i
   where i.empresa_id = v_empresa and i.sessao_id = v_sessao.id and i.status = 'cancelado';

  return jsonb_build_object(
    'comanda_id', v_slot.id, 'numero', v_slot.numero, 'status', v_slot.status,
    'sessao_id', v_sessao.id, 'cliente_id', v_sessao.cliente_id, 'cliente_nome', v_nome,
    'aberta_em', v_sessao.aberta_em, 'itens', v_itens, 'total', v_total,
    'qtd_itens', jsonb_array_length(v_itens), 'qtd_itens_cancelados', v_cancel);
end;
$function$

-- public.pdv_comandas_listar()
CREATE OR REPLACE FUNCTION public.pdv_comandas_listar()
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_res     jsonb;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar as comandas do PDV.' using errcode = '42501';
  end if;

  -- auto-cura: empresa sem nenhuma posição (ex.: restore com gatilhos desligados) recebe 1..10
  if not exists (select 1 from public.pdv_comandas c where c.empresa_id = v_empresa) then
    perform private.pdv_comandas_garantir_posicoes(v_empresa, 10);
  end if;

  select coalesce(jsonb_agg(jsonb_build_object(
           'comanda_id',   c.id,
           'numero',       c.numero,
           'status',       c.status,
           'sessao_id',    s.id,
           'cliente_id',   s.cliente_id,
           'cliente_nome', cl.nome,
           'aberta_em',    s.aberta_em,
           'qtd_itens',    coalesce(t.qtd, 0),
           'total',        coalesce(t.total, 0)
         ) order by c.numero), '[]'::jsonb)
    into v_res
    from public.pdv_comandas c
    left join public.pdv_comandas_sessoes s on s.empresa_id = c.empresa_id and s.id = c.sessao_atual_id
    left join public.clientes cl on cl.empresa_id = s.empresa_id and cl.id = s.cliente_id
    left join lateral (
      select count(*) as qtd, coalesce(sum(i.subtotal), 0) as total
        from public.pdv_comandas_itens i
       where i.empresa_id = s.empresa_id and i.sessao_id = s.id and i.status = 'ativo'
    ) t on true
   where c.empresa_id = v_empresa and c.ativa;

  return v_res;
end;
$function$

-- public.pdv_desktop_catalogo(p_recurso text, p_apos uuid, p_limite integer)
CREATE OR REPLACE FUNCTION public.pdv_desktop_catalogo(p_recurso text, p_apos uuid DEFAULT NULL::uuid, p_limite integer DEFAULT 500)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid := private.exigir_empresa_ativa(); r jsonb; lim integer := least(greatest(coalesce(p_limite,500),1),500);
begin
  if not private.perm('pdv') then raise exception 'Você não tem permissão para usar o PDV.' using errcode='42501'; end if;
  if p_recurso='produtos' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t.id),'[]'::jsonb) into r from
      (select p.id,p.nome,p.codigo,p.gtin,p.referencia,p.preco_venda,p.quantidade_estoque,p.unidade_comercial,p.venda_granel,
        p.vendavel_pacote,p.pacote_qtd,p.pacote_preco,p.tipo_fiscal
       from public.produtos p where p.empresa_id=e and p.ativo and (p_apos is null or p.id>p_apos) order by p.id limit lim) t;
  elsif p_recurso='clientes' then
    select coalesce(jsonb_agg(to_jsonb(t) order by t.id),'[]'::jsonb) into r from
      (select c.id,c.nome,c.cpf,c.telefone from public.clientes c where c.empresa_id=e
       and (p_apos is null or c.id>p_apos) order by c.id limit lim) t;
  else raise exception 'Recurso inválido'; end if;
  return jsonb_build_object('empresaId',e,'itens',r);
end $function$

-- public.pdv_desktop_contexto()
CREATE OR REPLACE FUNCTION public.pdv_desktop_contexto()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid := private.exigir_empresa_ativa(); r jsonb;
begin
  if not private.perm('pdv') then raise exception 'Você não tem permissão para usar o PDV.' using errcode='42501'; end if;
  select jsonb_build_object('empresaId',e,'userId',p.id,'operador',p.nome,'papel',p.papel,
    'empresa',em.nome,'cnpj',em.cnpj,'telefone',em.telefone,
    'permitirSemEstoque',coalesce(c.permitir_venda_sem_estoque,false)) into r
    from public.perfis p join public.empresas em on em.id=e
    left join public.configuracoes_empresa c on c.empresa_id=e where p.id=auth.uid();
  return r || jsonb_build_object('taxas_pagamento', public.taxas_pagamento_obter());
end $function$

-- public.pdv_desktop_sincronizar(p_id_local uuid, p_caixa_id uuid, p_pedido jsonb, p_criada_em timestamp with time zone)
CREATE OR REPLACE FUNCTION public.pdv_desktop_sincronizar(p_id_local uuid, p_caixa_id uuid, p_pedido jsonb, p_criada_em timestamp with time zone)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid := private.exigir_empresa_ativa(); anterior private.pdv_desktop_recebimentos%rowtype;
  v uuid; num bigint; atual uuid; liberacao private.pdv_desktop_recuperacao_liberacoes%rowtype; origem public.caixas%rowtype; recuperando boolean:=false;
begin
  if not private.perm('pdv') then raise exception 'Você não tem permissão para registrar vendas.' using errcode='42501'; end if;
  if p_id_local is null or p_caixa_id is null or p_criada_em is null or jsonb_typeof(p_pedido) is distinct from 'object' then
    raise exception 'Venda offline incompleta'; end if;
  perform pg_advisory_xact_lock(hashtextextended('pdv_desktop:'||e::text||':'||p_id_local::text,0));
  select * into anterior from private.pdv_desktop_recebimentos where empresa_id=e and id_local=p_id_local;
  if found then
    if anterior.usuario_id<>auth.uid() or anterior.pedido is distinct from p_pedido then
      raise exception 'Identificador pertence a outra venda ou operador.' using errcode='42501'; end if;
    return jsonb_build_object('empresaId',e,'idLocal',p_id_local,'idRemoto',anterior.venda_id,'numeroVenda',anterior.numero_venda,'repetida',true);
  end if;
  -- Não transfere silenciosamente vendas de um caixa fechado para outro caixa.
  atual := private.caixa_exigir_aberto('PDV');
  if atual<>p_caixa_id then
    select * into liberacao from private.pdv_desktop_recuperacao_liberacoes l
     where l.empresa_id=e and l.caixa_destino=atual and p_caixa_id=ANY(l.caixas_origem)
      and l.ativo and l.expira_em>clock_timestamp() and p_criada_em<=l.criada_ate for share;
    if liberacao.id is null then
      raise exception 'O caixa desta venda foi fechado ou substituído. A venda permanece pendente para conferência.' using errcode='CX003';
    end if;
    select * into origem from public.caixas where empresa_id=e and id=p_caixa_id and tipo_caixa='PDV' and status='fechado' for share;
    if origem.id is null or origem.fechado_em is null or p_criada_em<origem.aberto_em-interval '5 minutes' or p_criada_em>origem.fechado_em+interval '5 minutes' then
      raise exception 'A data da venda não corresponde ao caixa de origem autorizado.' using errcode='CX003';
    end if;
    if p_pedido->>'userId' is distinct from auth.uid()::text or p_pedido->>'caixaId' is distinct from p_caixa_id::text then
      raise exception 'A recuperação exige o operador e o caixa originais da venda.' using errcode='42501';
    end if;
    recuperando:=true;
  end if;
  if coalesce((p_pedido->>'prazo')::boolean,false) then
    select r.venda_id,r.numero_venda into v,num from public.registrar_venda_prazo(
      (p_pedido->>'clienteId')::uuid,p_pedido->'itens',p_id_local,p_pedido->>'cpf') r;
  else
    select r.venda_id,r.numero_venda into v,num from public.registrar_venda_mista(
      (p_pedido->>'clienteId')::uuid,p_pedido->'itens',p_pedido->'pagamentos',p_pedido->>'cpf') r;
  end if;
  if v is null then raise exception 'Servidor não confirmou a venda'; end if;
  insert into private.pdv_desktop_recebimentos(empresa_id,id_local,usuario_id,pedido,venda_id,numero_venda,criada_local_em)
    values(e,p_id_local,auth.uid(),p_pedido,v,num,p_criada_em);
  if recuperando then
    insert into private.pdv_desktop_recuperacao_auditoria(empresa_id,id_local,liberacao_id,usuario_id,caixa_origem,caixa_destino,criada_local_em,venda_id)
     values(e,p_id_local,liberacao.id,auth.uid(),p_caixa_id,atual,p_criada_em,v);
  end if;
  return jsonb_build_object('empresaId',e,'idLocal',p_id_local,'idRemoto',v,'numeroVenda',num,'repetida',false);
end $function$

-- public.pdv_historico_alterar(p_venda uuid, p_itens jsonb, p_pagamentos jsonb, p_cliente uuid, p_excluir boolean)
CREATE OR REPLACE FUNCTION public.pdv_historico_alterar(p_venda uuid, p_itens jsonb, p_pagamentos jsonb, p_cliente uuid, p_excluir boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; c public.caixas; x record; oldrow record; n_total numeric:=0; n_pago numeric:=0; n_forma text; n_distinct integer; antes jsonb; depois jsonb;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 select * into v from public.vendas where id=p_venda and empresa_id=e and tipo is null for update;
 if not found then raise exception 'Venda do PDV não encontrada'; end if;
 select * into c from public.caixas where id=v.caixa_id and empresa_id=e and tipo_caixa='PDV' for share;
 if c.id is null or c.status<>'aberto' or v.cancelada_em is not null then raise exception 'Venda não pode ser alterada: caixa fechado, inexistente ou venda cancelada'; end if;
 if exists(select 1 from public.documentos_fiscais d where d.empresa_id=e and d.venda_id=v.id and (d.status is distinct from 'cancelado' or d.chave_acesso is not null)) then raise exception 'Venda com documento fiscal não pode ser alterada'; end if;
 if exists(select 1 from public.contas_receber cr where cr.empresa_id=e and cr.venda_id=v.id) or v.pdv_prazo_chave is not null then raise exception 'Venda a prazo requer procedimento próprio'; end if;
 if exists(select 1 from public.itens_venda i where i.empresa_id=e and i.venda_id=v.id and i.pacote_cliente_id is not null) then raise exception 'Venda com pacote requer procedimento próprio'; end if;
 if exists(select 1 from private.taxas_pagamentos tp where tp.empresa_id=e and tp.venda_id=v.id) then raise exception 'Venda com taxas requer procedimento próprio'; end if;
 if not p_excluir and (p_itens is null or jsonb_typeof(p_itens)<>'array' or jsonb_array_length(p_itens)=0 or jsonb_array_length(p_itens)>500
 or p_pagamentos is null or jsonb_typeof(p_pagamentos)<>'array' or jsonb_array_length(p_pagamentos)=0 or jsonb_array_length(p_pagamentos)>20) then raise exception 'Itens ou pagamentos inválidos'; end if;
 if not p_excluir and p_cliente is not null and not exists(select 1 from public.clientes where empresa_id=e and id=p_cliente) then raise exception 'Cliente inválido'; end if;
 if not p_excluir and exists(select 1 from jsonb_to_recordset(p_itens) as i(produto_id uuid,quantidade numeric,preco_unitario numeric)
 where i.produto_id is null or i.quantidade is null or i.quantidade<=0 or i.quantidade>999999 or i.preco_unitario is null or i.preco_unitario<0 or i.preco_unitario>99999999) then raise exception 'Item inválido'; end if;
 if not p_excluir and exists(select 1 from jsonb_to_recordset(p_pagamentos) as p(forma_pagamento text,valor numeric)
 where p.forma_pagamento not in ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito') or p.valor is null or p.valor<=0 or p.valor>99999999) then raise exception 'Pagamento inválido'; end if;
 -- O bloqueio de produto é ordenado para evitar atualização simultânea de estoque.
 perform 1 from public.produtos p where p.empresa_id=e and p.id in (
 select i.produto_id from public.itens_venda i where i.empresa_id=e and i.venda_id=v.id
 union select i.produto_id from jsonb_to_recordset(case when p_excluir then '[]'::jsonb else p_itens end) as i(produto_id uuid))
 order by p.id for update;
 if not p_excluir and exists(select 1 from jsonb_to_recordset(p_itens) as i(produto_id uuid) where not exists(select 1 from public.produtos p where p.empresa_id=e and p.id=i.produto_id)) then raise exception 'Produto de outra empresa ou inexistente'; end if;
 antes:=public.pdv_historico_detalhar(p_venda);
 for oldrow in select produto_id,sum(quantidade) quantidade from public.itens_venda where empresa_id=e and venda_id=v.id group by produto_id loop
 update public.produtos set quantidade_estoque=quantidade_estoque+oldrow.quantidade where empresa_id=e and id=oldrow.produto_id;
 end loop;
 if p_excluir then
 update public.vendas set cancelada_em=now(),cancelada_por=auth.uid(),motivo_cancelamento='Exclusão pelo Histórico do PDV' where empresa_id=e and id=v.id;
 else
 for x in select i.produto_id,sum(round(i.quantidade,4)) quantidade from jsonb_to_recordset(p_itens) as i(produto_id uuid,quantidade numeric,preco_unitario numeric) group by i.produto_id order by i.produto_id loop
 if not coalesce((select permitir_venda_sem_estoque from public.configuracoes_empresa where empresa_id=e),false)
 and (select quantidade_estoque from public.produtos where empresa_id=e and id=x.produto_id)<x.quantidade then raise exception 'Estoque insuficiente'; end if;
 update public.produtos set quantidade_estoque=quantidade_estoque-x.quantidade where empresa_id=e and id=x.produto_id;
 end loop;
 delete from public.itens_venda where empresa_id=e and venda_id=v.id;
 insert into public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario)
 select e,v.id,i.produto_id,round(i.quantidade,4),round(i.preco_unitario,2) from jsonb_to_recordset(p_itens) as i(produto_id uuid,quantidade numeric,preco_unitario numeric);
 select coalesce(sum(subtotal),0) into n_total from public.itens_venda where empresa_id=e and venda_id=v.id;
 select coalesce(sum(p.valor),0),count(distinct p.forma_pagamento),min(p.forma_pagamento) into n_pago,n_distinct,n_forma from jsonb_to_recordset(p_pagamentos) as p(forma_pagamento text,valor numeric);
 if round(n_total,2)<>round(n_pago,2) then raise exception 'Pagamentos não conferem com o total'; end if;
 delete from public.vendas_pagamentos where empresa_id=e and venda_id=v.id;
 insert into public.vendas_pagamentos(empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,caixa_id)
 select e,v.id,p.valor_json->>'forma_pagamento',round((p.valor_json->>'valor')::numeric,2),p.ordem::integer,auth.uid(),v.caixa_id
 from jsonb_array_elements(p_pagamentos) with ordinality as p(valor_json,ordem);
 update public.vendas set total=n_total,cliente_id=p_cliente,forma_pagamento=case when n_distinct=1 then n_forma else 'dividido' end where empresa_id=e and id=v.id;
 end if;
 depois:=public.pdv_historico_detalhar(p_venda);
 insert into public.florest_auditoria_operacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,motivo,antes,depois,resultado)
 values(e,auth.uid(),auth.uid(),case when p_excluir then 'pdv_venda_excluida' else 'pdv_venda_editada' end,v.id,'Histórico PDV',antes,depois,'sucesso');
 return jsonb_build_object('ok',true,'venda_id',v.id,'excluida',p_excluir);
end $function$

-- public.pdv_historico_detalhar(p_venda uuid)
CREATE OR REPLACE FUNCTION public.pdv_historico_detalhar(p_venda uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; c public.caixas; editavel boolean;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 select * into v from public.vendas where id=p_venda and empresa_id=e and tipo is null;
 if not found then raise exception 'Venda não encontrada'; end if;
 select * into c from public.caixas where id=v.caixa_id and empresa_id=e and tipo_caixa='PDV';
 editavel:=v.cancelada_em is null and c.status='aberto'
 and not exists(select 1 from public.documentos_fiscais d where d.empresa_id=e and d.venda_id=v.id and (d.status is distinct from 'cancelado' or d.chave_acesso is not null))
 and not exists(select 1 from public.contas_receber cr where cr.empresa_id=e and cr.venda_id=v.id)
 and not exists(select 1 from public.itens_venda i where i.empresa_id=e and i.venda_id=v.id and i.pacote_cliente_id is not null)
 and not exists(select 1 from private.taxas_pagamentos tp where tp.empresa_id=e and tp.venda_id=v.id);
 return jsonb_build_object('venda',to_jsonb(v)||jsonb_build_object('origem',case when v.pdv_movel_caixa_id is null then 'PDV Principal' else 'PDV Móvel' end,'caixa_numero',(select numero from public.pdv_movel_caixas where id=v.pdv_movel_caixa_id and empresa_id=e),'operador_nome',(select nome from public.perfis where id=v.criado_por and empresa_id=e)),'editavel',editavel,
 'cliente_nome',(select nome from public.clientes where id=v.cliente_id and empresa_id=e),
 'itens',(select coalesce(jsonb_agg(to_jsonb(i)||jsonb_build_object('nome',p.nome) order by i.id),'[]'::jsonb) from public.itens_venda i join public.produtos p on p.id=i.produto_id and p.empresa_id=e where i.empresa_id=e and i.venda_id=v.id),
 'pagamentos',(select coalesce(jsonb_agg(to_jsonb(pa) order by pa.ordem),'[]'::jsonb) from public.vendas_pagamentos pa where pa.empresa_id=e and pa.venda_id=v.id));
end $function$

-- public.pdv_historico_listar(p_busca text, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.pdv_historico_listar(p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); r jsonb;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão para o PDV' using errcode='42501'; end if;
 select coalesce(jsonb_agg(to_jsonb(x) order by x.criado_em desc,x.numero_venda desc),'[]'::jsonb) into r from (
 select v.id,v.numero_venda,v.criado_em,v.total,v.forma_pagamento,v.cancelada_em,v.cliente_id,
 coalesce(cl.nome,'Consumidor') cliente_nome,c.status caixa_status,
 case when v.pdv_movel_caixa_id is null then 'PDV Principal' else 'PDV Móvel' end origem,
 coalesce(v.pdv_movel_caixa_id,v.caixa_id) caixa_id,coalesce(mc.numero,c.numero) caixa_numero,op.nome operador_nome,
 (v.cancelada_em is null and c.status='aberto' and c.tipo_caixa='PDV'
 and not exists(select 1 from public.documentos_fiscais d where d.empresa_id=e and d.venda_id=v.id and (d.status is distinct from 'cancelado' or d.chave_acesso is not null))
 and not exists(select 1 from public.contas_receber cr where cr.empresa_id=e and cr.venda_id=v.id)
 and not exists(select 1 from public.itens_venda i where i.empresa_id=e and i.venda_id=v.id and i.pacote_cliente_id is not null)
 and not exists(select 1 from private.taxas_pagamentos tp where tp.empresa_id=e and tp.venda_id=v.id)
 ) editavel
 from public.vendas v left join public.caixas c on c.id=v.caixa_id and c.empresa_id=e
 left join public.clientes cl on cl.id=v.cliente_id and cl.empresa_id=e
 left join public.pdv_movel_caixas mc on mc.id=v.pdv_movel_caixa_id and mc.empresa_id=e
 left join public.perfis op on op.id=v.criado_por and op.empresa_id=e
 where v.empresa_id=e and v.tipo is null and (p_busca is null or btrim(p_busca)='' or
 v.numero_venda::text ilike '%'||btrim(p_busca)||'%' or cl.nome ilike '%'||btrim(p_busca)||'%' or
 v.forma_pagamento ilike '%'||btrim(p_busca)||'%' or v.total::text ilike '%'||btrim(p_busca)||'%' or
 v.criado_em::date::text ilike '%'||btrim(p_busca)||'%')
 order by v.criado_em desc,v.numero_venda desc limit least(greatest(coalesce(p_limite,100),1),200) offset greatest(coalesce(p_offset,0),0)
 ) x;
 return r;
end $function$

-- public.pdv_movel_caixas_listar(p_dispositivo uuid, p_caixa uuid)
CREATE OR REPLACE FUNCTION public.pdv_movel_caixas_listar(p_dispositivo uuid, p_caixa uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); result jsonb;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 select coalesce(jsonb_agg(to_jsonb(t)||jsonb_build_object('resumo',case when t.status='fechado' then t.fechamento_resumo else private.pdv_movel_resumo(t.id) end) order by t.aberto_em desc),'[]') into result from (
 select * from public.pdv_movel_caixas where empresa_id=e and dispositivo_id=p_dispositivo and (p_caixa is null or id=p_caixa) and (aberto_por=auth.uid() or private.perm('financeiro')) order by aberto_em desc limit 100) t;
 return result;
end $function$

-- public.pdv_movel_contexto(p_dispositivo uuid)
CREATE OR REPLACE FUNCTION public.pdv_movel_contexto(p_dispositivo uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); c public.pdv_movel_caixas; fiscal boolean; taxas jsonb;
begin
 if not private.perm('pdv') or p_dispositivo is null then raise exception 'Sem permissão para o PDV Móvel' using errcode='42501'; end if;
 select * into c from public.pdv_movel_caixas where empresa_id=e and dispositivo_id=p_dispositivo and status='aberto';
 if found and c.aberto_por<>auth.uid() and not private.perm('financeiro') then raise exception 'O caixa deste celular pertence a outro operador.' using errcode='42501'; end if;
 select emite_nota_fiscal into fiscal from public.configuracoes_fiscais where empresa_id=e;
 taxas:=public.taxas_pagamento_obter();
 return jsonb_build_object('contract',1,'empresa_id',e,'usuario_id',auth.uid(),'dispositivo_id',p_dispositivo,'caixa',case when c.id is null then null else to_jsonb(c) end,'resumo',case when c.id is null then null else private.pdv_movel_resumo(c.id) end,
 'venda_habilitada',fiscal is false,'motivo',case when fiscal is false then null else 'A empresa utiliza emissão fiscal. A venda móvel aguarda integração com o fluxo fiscal existente; a configuração fiscal não será alterada.' end,'taxas',taxas);
end $function$

-- public.pdv_movel_operacao_consultar(p_dispositivo uuid, p_tipo text, p_chave uuid)
CREATE OR REPLACE FUNCTION public.pdv_movel_operacao_consultar(p_dispositivo uuid, p_tipo text, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); o private.pdv_movel_operacoes;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pdv_movel:'||e::text||':'||p_chave::text,0));
 select * into o from private.pdv_movel_operacoes where empresa_id=e and chave=p_chave;
 if found then
  if o.usuario_id<>auth.uid() or o.dispositivo_id<>p_dispositivo or o.tipo<>p_tipo then raise exception 'Operação de outro usuário ou dispositivo' using errcode='42501'; end if;
  return o.resposta;
 end if;
 return jsonb_build_object('state','absent','operationKey',p_chave,'companyId',e,'deviceId',p_dispositivo);
end $function$

-- public.pdv_movel_operar(p_dispositivo uuid, p_tipo text, p_chave uuid, p_pedido jsonb)
CREATE OR REPLACE FUNCTION public.pdv_movel_operar(p_dispositivo uuid, p_tipo text, p_chave uuid, p_pedido jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
 e uuid:=private.exigir_empresa_ativa(); uid uuid:=auth.uid(); o private.pdv_movel_operacoes; c public.pdv_movel_caixas;
 result jsonb; response jsonb; item jsonb; pay jsonb; items jsonb:='[]'; payments jsonb; cfg jsonb; fiscal boolean;
 produto public.produtos; quantidade numeric; desconto numeric; acrescimo numeric; preco numeric; total numeric; soma numeric;
 venda uuid; numero bigint; titulo uuid; prazo boolean; cliente uuid; valor numeric; forma text; resumo text; cfgid text; bandeira text;
begin
 if not private.perm('pdv') or p_dispositivo is null or p_chave is null or p_tipo not in ('sale','open-cash','close-cash') or p_pedido is null or jsonb_typeof(p_pedido)<>'object' then raise exception 'Operação não autorizada ou inválida' using errcode='42501'; end if;
 perform pg_advisory_xact_lock(hashtextextended('pdv_movel:'||e::text||':'||p_chave::text,0));
 select * into o from private.pdv_movel_operacoes where empresa_id=e and chave=p_chave;
 if found then
  if o.usuario_id<>uid or o.dispositivo_id<>p_dispositivo or o.tipo<>p_tipo or o.pedido<>p_pedido then raise exception 'Chave já usada com outros dados, usuário ou dispositivo' using errcode='42501'; end if;
  return o.resposta;
 end if;
 insert into private.pdv_movel_operacoes(empresa_id,chave,dispositivo_id,usuario_id,tipo,pedido) values(e,p_chave,p_dispositivo,uid,p_tipo,p_pedido);
 -- Financial work in a subtransaction: rejected requests persist only a rejection receipt.
 begin
  if p_tipo='open-cash' then
   perform pg_advisory_xact_lock(hashtextextended('pdv_movel_abertura:'||e::text,0));
   if exists(select 1 from public.pdv_movel_caixas where empresa_id=e and dispositivo_id=p_dispositivo and status='aberto') then raise exception 'Este celular já possui caixa aberto'; end if;
   valor:=(p_pedido->>'valor_inicial')::numeric;
   if valor is null or valor<0 or valor>99999999999.99 or valor<>round(valor,2) then raise exception 'Valor inicial inválido'; end if;
   insert into public.pdv_movel_caixas(empresa_id,dispositivo_id,dispositivo_nome,numero,aberto_por,aberto_por_nome,valor_inicial)
   select e,p_dispositivo,p_pedido->>'nome',coalesce(max(cx.numero),0)+1,uid,private.caixa_nome_usuario(),valor from public.pdv_movel_caixas cx where cx.empresa_id=e returning * into c;
   result:=jsonb_build_object('caixa',to_jsonb(c),'resumo',private.pdv_movel_resumo(c.id));
  else
   -- Exclusive lock serializes each sale/close in this device, without locking other cash sessions.
   select * into c from public.pdv_movel_caixas where empresa_id=e and id=(p_pedido->>'caixa_id')::uuid and dispositivo_id=p_dispositivo for update;
   if not found or (c.aberto_por<>uid and not private.perm('financeiro')) then raise exception 'Caixa de outro dispositivo ou operador' using errcode='42501'; end if;
   if c.status<>'aberto' then raise exception 'O caixa móvel já está fechado'; end if;
   if p_tipo='close-cash' then
    result:=private.pdv_movel_resumo(c.id);
    update public.pdv_movel_caixas set status='fechado',fechado_em=now(),fechado_por=uid,fechado_por_nome=private.caixa_nome_usuario(),fechamento_resumo=result where id=c.id returning * into c;
    result:=jsonb_build_object('caixa',to_jsonb(c),'resumo',result);
   else
    select emite_nota_fiscal into fiscal from public.configuracoes_fiscais where empresa_id=e;
    if fiscal is distinct from false then raise exception 'Venda móvel indisponível para empresa com emissão fiscal ativa ou configuração não confirmada; use o fluxo fiscal existente no ERP.'; end if;
    prazo:=coalesce((p_pedido->>'prazo')::boolean,false); cliente:=nullif(p_pedido->>'cliente_id','')::uuid;
    if jsonb_typeof(p_pedido->'itens')<>'array' or jsonb_array_length(p_pedido->'itens') not between 1 and 500 then raise exception 'Informe de 1 a 500 itens'; end if;
    -- Fixed product lock ordering, also shared with registrar_venda: price checks and stock are one transaction.
    perform p.id from public.produtos p where p.empresa_id=e and p.id in(select (x->>'produto_id')::uuid from jsonb_array_elements(p_pedido->'itens') x) order by p.id for update;
    for item in select * from jsonb_array_elements(p_pedido->'itens') loop
     select * into produto from public.produtos where empresa_id=e and id=(item->>'produto_id')::uuid;
     if not found or produto.ativo is distinct from true or not (produto.preco_venda between 0 and 99999999.99) then raise exception 'Produto não encontrado ou inativo'; end if;
     quantidade:=(item->>'quantidade')::numeric; desconto:=coalesce((item->>'desconto')::numeric,0); acrescimo:=coalesce((item->>'acrescimo')::numeric,0);
     if quantidade is null or not (quantidade between 0.001 and 9999999.999) or quantidade<>round(quantidade,3) or not (desconto between 0 and 99999999.99) or not (acrescimo between 0 and 99999999.99) or desconto<>round(desconto,2) or acrescimo<>round(acrescimo,2) or desconto>produto.preco_venda then raise exception 'Quantidade ou ajuste inválido'; end if;
     if (item->>'preco_base')::numeric is distinct from produto.preco_venda then raise exception 'Preço do produto mudou. Atualize o item antes de vender.'; end if;
     preco:=round(produto.preco_venda-desconto+acrescimo,2);
     items:=items||jsonb_build_array(jsonb_build_object('produto_id',produto.id,'quantidade',quantidade,'preco_unitario',preco));
    end loop;
    select coalesce(sum(round((x->>'quantidade')::numeric*(x->>'preco_unitario')::numeric,2)),0) into total from jsonb_array_elements(items) x;
    if total<=0 then raise exception 'Total deve ser positivo'; end if;
    payments:=p_pedido->'pagamentos';
    if prazo then
     if cliente is null or payments is null or payments<>'[]'::jsonb then raise exception 'Nota a prazo exige cliente cadastrado e nenhum recebimento'; end if;
     resumo:='Nota a Prazo';
    else
     select sum(x.valor),case when count(distinct x.forma_pagamento)=1 then min(x.forma_pagamento) else 'dividido' end into soma,resumo from private.venda_mista_validar_pagamentos(payments) x;
     if soma is null or round(soma,2)<>total then raise exception 'Soma dos pagamentos deve corresponder ao total'; end if;
    end if;
    select r.venda_id,r.numero_venda into venda,numero from public.registrar_venda(cliente,resumo,items,null) r;
    if venda is null then raise exception 'Venda não confirmada'; end if;
    update public.vendas set pdv_movel_caixa_id=c.id,pdv_movel_ajustes=p_pedido->'itens' where id=venda and empresa_id=e;
    select v.total into valor from public.vendas v where v.id=venda and v.empresa_id=e;
    if valor<>total then raise exception 'Total do servidor divergiu'; end if;
    if prazo then
     insert into public.contas_receber(empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por)
     values(e,cliente,venda,'nota_prazo',total,total,private.ultimo_dia_do_mes(private.pdv_hoje()),uid) returning id into titulo;
    else
     insert into public.vendas_pagamentos(empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,caixa_id)
     select e,venda,x.forma_pagamento,x.valor,x.ordem,uid,null from private.venda_mista_validar_pagamentos(payments) x order by x.ordem;
     cfg:=public.taxas_pagamento_obter();
     for pay in select * from jsonb_array_elements(payments) loop
      -- Require current fee configuration/band where applicable; never silently omit merchant fees.
      if cfg->>'id' is not null and (pay->'taxas'->>'config_id') is distinct from cfg->>'id' then raise exception 'Atualize a configuração de taxas antes de confirmar o pagamento'; end if;
     end loop;
     perform private.taxas_registrar('pdv',p.id,payments->(p.ordem-1)) from public.vendas_pagamentos p where p.empresa_id=e and p.venda_id=venda;
    end if;
    result:=jsonb_build_object('venda_id',venda,'numero_venda',numero,'total',total,'titulo_id',titulo,'caixa_id',c.id,'origem','PDV Móvel');
   end if;
  end if;
  response:=jsonb_build_object('state','confirmed','operationKey',p_chave,'companyId',e,'deviceId',p_dispositivo,'result',result);
 exception
  when serialization_failure or deadlock_detected then raise;
  when others then response:=jsonb_build_object('state','rejected','operationKey',p_chave,'companyId',e,'deviceId',p_dispositivo,'error',sqlerrm,'result',jsonb_build_object('message',sqlerrm));
 end;
 update private.pdv_movel_operacoes set resposta=response where empresa_id=e and chave=p_chave;
 return response;
end $function$

-- public.pdv_movel_venda_detalhar(p_venda uuid)
CREATE OR REPLACE FUNCTION public.pdv_movel_venda_detalhar(p_venda uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; result jsonb;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 select * into v from public.vendas where empresa_id=e and id=p_venda and tipo is null and (private.perm('financeiro') or (pdv_movel_caixa_id is not null and criado_por=auth.uid()));
 if not found then raise exception 'Venda não autorizada' using errcode='42501'; end if;
 result:=public.pdv_historico_detalhar(p_venda);
 return result||jsonb_build_object('editavel',false,'venda',(result->'venda')||jsonb_build_object('origem',case when v.pdv_movel_caixa_id is null then 'PDV Principal' else 'PDV Móvel' end,'caixa_id',coalesce(v.pdv_movel_caixa_id,v.caixa_id),'operador_nome',(select nome from public.perfis where id=v.criado_por and empresa_id=e)),
 'caixa_movel',(select to_jsonb(c) from public.pdv_movel_caixas c where c.id=v.pdv_movel_caixa_id and c.empresa_id=e),'titulo',(select jsonb_build_object('id',id,'vencimento',vencimento,'saldo_aberto',saldo_aberto) from public.contas_receber where empresa_id=e and venda_id=v.id));
end $function$

-- public.pdv_movel_vendas_listar(p_filtros jsonb, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.pdv_movel_vendas_listar(p_filtros jsonb DEFAULT '{}'::jsonb, p_limite integer DEFAULT 100, p_offset integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); result jsonb; de date:=nullif(p_filtros->>'inicio','')::date; ate date:=nullif(p_filtros->>'fim','')::date;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 if de>ate then raise exception 'Período inválido'; end if;
 select coalesce(jsonb_agg(to_jsonb(t) order by t.criado_em desc,t.numero_venda desc),'[]') into result from (
 select v.id,v.numero_venda,v.criado_em,v.total,v.cliente_id,coalesce(cl.nome,'Consumidor Padrão') cliente_nome,v.forma_pagamento,v.cancelada_em,
 case when v.pdv_movel_caixa_id is null then 'PDV Principal' else 'PDV Móvel' end origem,coalesce(v.pdv_movel_caixa_id,v.caixa_id) caixa_id,coalesce(mc.numero,pc.numero) caixa_numero,pr.nome operador_nome,v.criado_por operador_id
 from public.vendas v left join public.clientes cl on cl.empresa_id=e and cl.id=v.cliente_id
 left join public.pdv_movel_caixas mc on mc.empresa_id=e and mc.id=v.pdv_movel_caixa_id left join public.caixas pc on pc.empresa_id=e and pc.id=v.caixa_id left join public.perfis pr on pr.id=v.criado_por and pr.empresa_id=e
 where v.empresa_id=e and v.tipo is null and (private.perm('financeiro') or (v.pdv_movel_caixa_id is not null and v.criado_por=auth.uid()))
 and (de is null or v.criado_em>=(de::timestamp at time zone 'America/Sao_Paulo')) and (ate is null or v.criado_em<((ate+1)::timestamp at time zone 'America/Sao_Paulo'))
 and (nullif(p_filtros->>'numero','') is null or v.numero_venda::text=p_filtros->>'numero')
 and (nullif(p_filtros->>'caixa','') is null or coalesce(v.pdv_movel_caixa_id,v.caixa_id)::text=p_filtros->>'caixa' or coalesce(mc.numero,pc.numero)::text=p_filtros->>'caixa')
 and (nullif(p_filtros->>'operador','') is null or pr.nome ilike '%'||(p_filtros->>'operador')||'%')
 and (nullif(p_filtros->>'cliente','') is null or cl.nome ilike '%'||(p_filtros->>'cliente')||'%')
 order by v.criado_em desc,v.numero_venda desc limit least(greatest(p_limite,1),200) offset greatest(p_offset,0)) t;
 return result;
end $function$

-- public.pdv_produtos_buscar(p_busca text, p_limite integer, p_offset integer)
CREATE OR REPLACE FUNCTION public.pdv_produtos_buscar(p_busca text, p_limite integer DEFAULT 50, p_offset integer DEFAULT 0)
 RETURNS TABLE(id uuid, nome text, codigo text, gtin text, preco_venda numeric, quantidade_estoque numeric, unidade_comercial text, venda_granel boolean, total bigint)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_lim     integer := least(greatest(coalesce(p_limite, 50), 1), 100);
  v_off     integer := least(greatest(coalesce(p_offset, 0), 0), 100000);
  v_busca   text := nullif(btrim(coalesce(p_busca, '')), '');
  v_pad     text;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar o PDV.' using errcode = '42501';
  end if;
  if v_busca is null then
    return;
  end if;

  v_pad := '%' || replace(replace(replace(left(v_busca, 80), '\', '\\'), '%', '\%'), '_', '\_') || '%';

  return query
    select p.id, p.nome, p.codigo, p.gtin, p.preco_venda, p.quantidade_estoque, p.unidade_comercial,
           p.venda_granel,
           count(*) over () as total
      from public.produtos p
     where p.empresa_id = v_empresa and p.ativo   -- [046:pdv_buscar]
       and (p.nome ilike v_pad or p.codigo ilike v_pad or p.gtin ilike v_pad or p.referencia ilike v_pad)
     order by p.nome, p.id
     limit v_lim offset v_off;
end;
$function$

-- public.pdv_produtos_consultar(p_ids uuid[], p_gtins text[], p_codigo text, p_busca text, p_limite integer)
CREATE OR REPLACE FUNCTION public.pdv_produtos_consultar(p_ids uuid[] DEFAULT NULL::uuid[], p_gtins text[] DEFAULT NULL::text[], p_codigo text DEFAULT NULL::text, p_busca text DEFAULT NULL::text, p_limite integer DEFAULT 10)
 RETURNS TABLE(id uuid, nome text, codigo text, gtin text, preco_venda numeric, quantidade_estoque numeric, unidade_comercial text, venda_granel boolean)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_lim     integer := least(greatest(coalesce(p_limite, 10), 1), 50);
  v_busca   text := nullif(btrim(coalesce(p_busca, '')), '');
  v_pad     text;
begin
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para usar o PDV.' using errcode = '42501';
  end if;
  if p_ids is not null and cardinality(p_ids) > 100 then
    raise exception 'Muitos produtos na consulta.';
  end if;
  if p_gtins is not null and cardinality(p_gtins) > 20 then
    raise exception 'Muitos códigos de barras na consulta.';
  end if;
  if p_ids is not null then v_lim := 100; end if;
  if v_busca is not null then
    v_pad := '%' || replace(replace(replace(left(v_busca, 80), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  end if;
  if p_ids is null and p_gtins is null and nullif(p_codigo, '') is null and v_busca is null then
    return;
  end if;

  return query
    select p.id, p.nome, p.codigo, p.gtin, p.preco_venda, p.quantidade_estoque, p.unidade_comercial,
           p.venda_granel
      from public.produtos p
     where p.empresa_id = v_empresa and p.ativo   -- [046:pdv_consultar]
       and ( (p_ids is not null   and p.id = any (p_ids))
          or (p_gtins is not null and p.gtin = any (p_gtins))
          or (nullif(p_codigo, '') is not null and (p.codigo = p_codigo or p.referencia = p_codigo))
          or (v_busca is not null and (p.nome ilike v_pad or p.codigo ilike v_pad or p.gtin ilike v_pad or p.referencia ilike v_pad)) )
     order by p.nome, p.id
     limit v_lim;
end;
$function$

-- public.produto_inativacao_verificar(p_produto_id uuid)
CREATE OR REPLACE FUNCTION public.produto_inativacao_verificar(p_produto_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_prod    public.produtos%rowtype;
  v_pdv     integer;
  v_bar     integer;
  v_comp    jsonb;
  v_atalhos integer;
begin
  if not private.perm('produtos') then
    raise exception 'Você não tem permissão para inativar produtos.' using errcode = '42501';
  end if;
  select * into v_prod from public.produtos where id = p_produto_id and empresa_id = v_empresa;
  if not found then
    raise exception 'Produto não encontrado.';
  end if;

  select count(distinct i.sessao_id)::integer into v_pdv
    from public.pdv_comandas_itens i
    join public.pdv_comandas_sessoes s on s.id = i.sessao_id and s.empresa_id = v_empresa
   where i.empresa_id = v_empresa and i.produto_id = v_prod.id and i.status = 'ativo' and s.status = 'aberta';

  select count(distinct bi.comanda_id)::integer into v_bar
    from public.bar_pedidos_itens bi
    join public.bar_comandas c on c.id = bi.comanda_id and c.empresa_id = v_empresa
   where bi.empresa_id = v_empresa and bi.produto_id = v_prod.id and bi.estornado = false and c.status = 'aberta';

  select coalesce(jsonb_agg(x.nome order by x.nome), '[]'::jsonb) into v_comp
    from (select pr.nome
            from public.bar_produtos_componentes c
            join public.bar_produtos bp on bp.id = c.bar_produto_id and bp.empresa_id = v_empresa
            join public.produtos pr on pr.id = bp.produto_id and pr.empresa_id = v_empresa
           where c.empresa_id = v_empresa and c.componente_produto_id = v_prod.id
          union
          select pr.nome
            from public.bar_produto_grupo_opcoes o
            join public.bar_produto_grupos g on g.id = o.grupo_id and g.empresa_id = v_empresa
            join public.bar_produtos bp on bp.id = g.bar_produto_id and bp.empresa_id = v_empresa
            join public.produtos pr on pr.id = bp.produto_id and pr.empresa_id = v_empresa
           where o.empresa_id = v_empresa and o.produto_id = v_prod.id) x;

  select count(*)::integer into v_atalhos
    from public.pdv_atalhos_produtos a where a.empresa_id = v_empresa and a.produto_id = v_prod.id;

  return jsonb_build_object('produto_id', v_prod.id, 'nome', v_prod.nome, 'ativo', v_prod.ativo,
                            'estoque', v_prod.quantidade_estoque,
                            'comandas_pdv_abertas', v_pdv, 'comandas_bar_abertas', v_bar,
                            'compostos_que_usam', v_comp, 'atalhos_pdv', v_atalhos);
end;
$function$

-- public.produto_inativar(p_produto_id uuid, p_motivo text)
CREATE OR REPLACE FUNCTION public.produto_inativar(p_produto_id uuid, p_motivo text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_motivo  text := nullif(btrim(coalesce(p_motivo, ''), E' \t\r\n'), '');
  v_prod    public.produtos%rowtype;
  v_nome    text;
  v_bar     integer := 0;
begin
  if not private.perm('produtos') then
    raise exception 'Você não tem permissão para inativar produtos.' using errcode = '42501';
  end if;
  if p_produto_id is null then
    raise exception 'Informe o produto.';
  end if;
  if v_motivo is not null and length(v_motivo) > 300 then
    raise exception 'O motivo pode ter no máximo 300 caracteres.';
  end if;

  select * into v_prod from public.produtos where id = p_produto_id and empresa_id = v_empresa for update;
  if not found then
    raise exception 'Produto não encontrado.';
  end if;
  if not v_prod.ativo then
    return jsonb_build_object('ok', true, 'ja_inativo', true, 'produto_id', v_prod.id);
  end if;

  select coalesce(nullif(btrim(pf.nome), ''), 'Usuário') into v_nome from public.perfis pf where pf.id = auth.uid();

  update public.produtos
     set ativo = false, inativado_em = now(), inativado_por = auth.uid(), inativacao_motivo = v_motivo
   where id = v_prod.id and empresa_id = v_empresa;

  -- Some do cardápio do Bar / App Garçom; a reativação restaura exatamente o que estava.
  update public.bar_produtos set ativo_cardapio = false
   where empresa_id = v_empresa and produto_id = v_prod.id and ativo_cardapio = true;
  get diagnostics v_bar = row_count;

  insert into public.produtos_situacao_historico (empresa_id, produto_id, acao, motivo, usuario_id, usuario_nome, estoque_no_momento, detalhes)
  values (v_empresa, v_prod.id, 'inativado', v_motivo, auth.uid(), v_nome, v_prod.quantidade_estoque,
          jsonb_build_object('cardapio_bar_ocultado', v_bar > 0, 'produto_nome', v_prod.nome, 'produto_codigo', v_prod.codigo));

  return jsonb_build_object('ok', true, 'ja_inativo', false, 'produto_id', v_prod.id);
end;
$function$

-- public.produto_reativar(p_produto_id uuid)
CREATE OR REPLACE FUNCTION public.produto_reativar(p_produto_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_prod    public.produtos%rowtype;
  v_nome    text;
  v_ocultou boolean := false;
  v_bar     integer := 0;
begin
  if not private.perm('produtos') then
    raise exception 'Você não tem permissão para reativar produtos.' using errcode = '42501';
  end if;
  if p_produto_id is null then
    raise exception 'Informe o produto.';
  end if;

  select * into v_prod from public.produtos where id = p_produto_id and empresa_id = v_empresa for update;
  if not found then
    raise exception 'Produto não encontrado.';
  end if;
  if v_prod.ativo then
    return jsonb_build_object('ok', true, 'ja_ativo', true, 'produto_id', v_prod.id);
  end if;

  select coalesce(nullif(btrim(pf.nome), ''), 'Usuário') into v_nome from public.perfis pf where pf.id = auth.uid();

  update public.produtos
     set ativo = true, reativado_em = now(), reativado_por = auth.uid()
   where id = v_prod.id and empresa_id = v_empresa;

  -- Restaura o cardápio do Bar SE foi a inativação que o ocultou.
  select coalesce((h.detalhes ->> 'cardapio_bar_ocultado')::boolean, false) into v_ocultou
    from public.produtos_situacao_historico h
   where h.empresa_id = v_empresa and h.produto_id = v_prod.id and h.acao = 'inativado'
   order by h.criado_em desc, h.id desc limit 1;
  if coalesce(v_ocultou, false) then
    update public.bar_produtos set ativo_cardapio = true
     where empresa_id = v_empresa and produto_id = v_prod.id and ativo_cardapio = false;
    get diagnostics v_bar = row_count;
  end if;

  insert into public.produtos_situacao_historico (empresa_id, produto_id, acao, motivo, usuario_id, usuario_nome, estoque_no_momento, detalhes)
  values (v_empresa, v_prod.id, 'reativado', null, auth.uid(), v_nome, v_prod.quantidade_estoque,
          jsonb_build_object('cardapio_bar_restaurado', v_bar > 0, 'produto_nome', v_prod.nome, 'produto_codigo', v_prod.codigo));

  return jsonb_build_object('ok', true, 'ja_ativo', false, 'produto_id', v_prod.id);
end;
$function$

-- public.registrar_empresa(nome_empresa text, nome_responsavel text, email_empresa text, usuario_proprietario text)
CREATE OR REPLACE FUNCTION public.registrar_empresa(nome_empresa text, nome_responsavel text, email_empresa text DEFAULT NULL::text, usuario_proprietario text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := (select auth.uid());
  v_nome    text := btrim(coalesce(nome_empresa, ''));
  v_resp    text := btrim(coalesce(nome_responsavel, ''));
  v_email   text := nullif(lower(btrim(email_empresa)), '');
  v_usuario text := nullif(lower(btrim(usuario_proprietario)), '');
  v_empresa uuid;
begin
  if v_uid is null then
    raise exception 'Sessão inválida. Faça login novamente.' using errcode = '28000';
  end if;
  if length(v_nome) < 2 or length(v_nome) > 200 then
    raise exception 'Informe o nome da empresa (2 a 200 caracteres).';
  end if;
  if length(v_resp) < 2 or length(v_resp) > 200 then
    raise exception 'Informe o nome do responsável (2 a 200 caracteres).';
  end if;
  if exists (select 1 from public.perfis where id = v_uid) then
    raise exception 'Este usuário já possui uma empresa cadastrada.';
  end if;

  -- Fase 5 / Migration 026: email_empresa é opcional. NULL preserva o comportamento de hoje — uma
  -- empresa sem e-mail de login, que só pode entrar pelo login antigo (e-mail pessoal + senha).
  -- Quando informado: mesmo formato exigido pela Edge Function florest-login (EMAIL_RE) e mesma
  -- normalização (trim + minúsculas) do índice único empresas_email_ci_uk (Migration 021).
  if v_email is not null then
    if length(v_email) > 254 or v_email !~ '^[^\s@]{1,64}@[^\s@]{1,255}\.[^\s@]{2,}$' then
      raise exception 'Informe um e-mail da empresa válido.';
    end if;
    -- Checagem amigável; a garantia real contra duplicidade é o índice único empresas_email_ci_uk
    -- (Migration 021), inclusive contra uma corrida rara (dois cadastros simultâneos com o mesmo
    -- e-mail de empresa).
    if exists (select 1 from public.empresas e where lower(e.email) = v_email) then
      raise exception 'Este e-mail da empresa já está em uso. Escolha outro e-mail para o login da empresa.';
    end if;
  end if;

  -- Fase 5 / Migration 026: usuario_proprietario é opcional. NULL preserva o comportamento de
  -- hoje — um proprietário sem "usuario", que só pode entrar pelo login antigo. Quando informado:
  -- mesmo formato exigido por perfis_usuario_formato_ck (Migration 021). Nenhuma checagem de
  -- CONFLITO é necessária aqui (ao contrário de usuarios_vincular/bar_garcom_vincular): esta é uma
  -- empresa NOVA, v_empresa ainda nem existe neste ponto — por construção, não pode haver nenhum
  -- outro perfil com este empresa_id para colidir.
  if v_usuario is not null and v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres, ou deixe em branco.';
  end if;

  -- nasce pendente e bloqueada (padrões da tabela; o trigger private.empresas_regras reforça)
  insert into public.empresas (nome, status_conta, email)
  values (v_nome, 'pendente', v_email)
  returning id into v_empresa;

  -- papel/permissoes/ativo/tipo_acesso continuam vindo dos DEFAULTs da tabela perfis
  -- ('proprietario', '{}', true, 'erp') — inalterados por esta migration.
  insert into public.perfis (id, empresa_id, nome, usuario)
  values (v_uid, v_empresa, v_resp, v_usuario);

  return v_empresa;
end;
$function$

-- public.registrar_empresa_completa(p_dados jsonb)
CREATE OR REPLACE FUNCTION public.registrar_empresa_completa(p_dados jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  declare
    v_uid     uuid := (select auth.uid());
    v_in      jsonb;
    v_n       jsonb;
    v_empresa uuid;
  begin
    if v_uid is null then
      raise exception 'Sessão inválida. Faça login novamente.' using errcode = '28000';
    end if;
    if p_dados is null or jsonb_typeof(p_dados) <> 'object' or char_length(p_dados::text) > 4000
       or exists (select 1 from jsonb_object_keys(p_dados) k where k <> all (array['nome_fantasia','razao_social','cnpj','responsavel','telefone','cep','logradouro','numero','complemento','bairro','cidade','uf'])) then
      raise exception 'CE002: campos não permitidos no cadastro.' using errcode = 'CE002';
    end if;
    v_in := (p_dados - 'nome_fantasia') || jsonb_build_object('nome', p_dados -> 'nome_fantasia');
    v_n  := private.florest_normalizar_cadastro(v_in, 'estrito');            -- erro CE001 com o nome do campo

    if exists (select 1 from public.perfis where id = v_uid) then
      raise exception 'CE003: Este usuário já possui uma empresa cadastrada.' using errcode = 'CE003';
    end if;

    -- nasce pendente e bloqueada (padrões da tabela; private.empresas_regras reforça). O evento cadastro_criado é enfileirado pelo gatilho existente.
    insert into public.empresas (nome, status_conta, razao_social, cnpj, telefone, cep, logradouro, numero, complemento, bairro, cidade, uf)
    values (v_n ->> 'nome', 'pendente', v_n ->> 'razao_social', v_n ->> 'cnpj', v_n ->> 'telefone', v_n ->> 'cep', v_n ->> 'logradouro',
            v_n ->> 'numero', v_n ->> 'complemento', v_n ->> 'bairro', v_n ->> 'cidade', v_n ->> 'uf')
    returning id into v_empresa;

    insert into public.perfis (id, empresa_id, nome)
    values (v_uid, v_empresa, v_n ->> 'responsavel');

    return v_empresa;
  end;
  $function$

-- public.registrar_uso_pacote(p_pacote_id uuid, p_agendamento_id uuid, p_observacao text)
CREATE OR REPLACE FUNCTION public.registrar_uso_pacote(p_pacote_id uuid, p_agendamento_id uuid DEFAULT NULL::uuid, p_observacao text DEFAULT NULL::text)
 RETURNS TABLE(total_sessoes integer, usadas_sessoes integer, numero_sessao integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa     uuid := private.exigir_empresa_ativa();
  v_pacote      public.pacotes_clientes%rowtype;
  v_agendamento public.agendamentos%rowtype;
  v_numero      integer;
begin
  if not private.empresa_tem_modulo('pet') then
    raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('pacotes') then
    raise exception 'Você não tem permissão para usar sessões de pacote.' using errcode = '42501';
  end if;

  -- FOR UPDATE: mesma proteção contra consumo concorrente já usada em usar_sessao_pacote.
  select * into v_pacote from public.pacotes_clientes pc
   where pc.id = p_pacote_id and pc.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Pacote não encontrado.';
  end if;
  if v_pacote.sessoes_usadas >= v_pacote.sessoes_totais then
    raise exception 'Este pacote já está concluído.';
  end if;

  if p_agendamento_id is not null then
    select * into v_agendamento from public.agendamentos a
     where a.id = p_agendamento_id and a.empresa_id = v_empresa
       for update;
    if not found then
      raise exception 'Agendamento não encontrado.';
    end if;
    if v_agendamento.cliente_id <> v_pacote.cliente_id or v_agendamento.pet_id <> v_pacote.pet_id then
      raise exception 'O agendamento não corresponde ao cliente/pet deste pacote.';
    end if;
    -- Checagem amigável (mensagem clara); o índice único parcial abaixo é a trava real que
    -- impede, a nível de banco, o mesmo agendamento descontar duas sessões.
    if exists (
      select 1 from public.pacote_usos pu
       where pu.agendamento_id = p_agendamento_id and pu.estornado = false
    ) then
      raise exception 'Este agendamento já teve uma sessão registrada.';
    end if;
  end if;

  v_numero := v_pacote.sessoes_usadas + 1;

  update public.pacotes_clientes
     set sessoes_usadas = sessoes_usadas + 1
   where id = p_pacote_id and empresa_id = v_empresa;

  insert into public.pacote_usos (empresa_id, pacote_id, agendamento_id, observacao, numero_sessao)
  values (v_empresa, p_pacote_id, p_agendamento_id,
          nullif(btrim(coalesce(p_observacao, '')), ''), v_numero);

  return query
    select pc.sessoes_totais, pc.sessoes_usadas, v_numero
      from public.pacotes_clientes pc
     where pc.id = p_pacote_id and pc.empresa_id = v_empresa;
end;
$function$

-- public.registrar_venda(p_cliente_id uuid, p_forma_pagamento text, p_itens jsonb, p_cpf_nota text)
CREATE OR REPLACE FUNCTION public.registrar_venda(p_cliente_id uuid, p_forma_pagamento text, p_itens jsonb, p_cpf_nota text DEFAULT NULL::text)
 RETURNS TABLE(venda_id uuid, numero_venda bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  v_empresa      uuid := private.exigir_empresa_ativa();
  v_forma        text := btrim(coalesce(p_forma_pagamento, ''));
  v_venda        uuid;
  v_numero       bigint;
  v_invalido     boolean;
  v_tem_pacote   boolean;
  r              record;
  v_nome         text;
  v_estoque      numeric;
  v_sem_estoque  boolean;
  v_pacote       public.pacotes_clientes%rowtype;
  v_cpf_nota     text;  -- NOVO (Migration 025)
begin
  -- permissão de módulo (proprietário sempre pode; funcionário precisa de PDV) — inalterado
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para registrar vendas.' using errcode = '42501';
  end if;
  -- configuração POR EMPRESA (sem linha = desligado = comportamento antigo) — inalterado
  select coalesce((select c.permitir_venda_sem_estoque from public.configuracoes_empresa c where c.empresa_id = v_empresa), false)
    into v_sem_estoque;
  if v_forma = '' or length(v_forma) > 40 then
    raise exception 'Forma de pagamento inválida.';
  end if;
  if p_itens is null or jsonb_typeof(p_itens) <> 'array' or jsonb_array_length(p_itens) = 0 then
    raise exception 'A venda precisa ter pelo menos um item.';
  end if;
  if jsonb_array_length(p_itens) > 500 then
    raise exception 'Itens demais em uma única venda (máximo 500).';
  end if;
  if p_cliente_id is not null and not exists (
       select 1 from public.clientes c where c.id = p_cliente_id and c.empresa_id = v_empresa) then
    raise exception 'Cliente não encontrado.';
  end if;

  -- NOVO (Migration 025): "CPF na nota" — totalmente opcional. Normaliza para somente dígitos
  -- (string vazia/só pontuação vira NULL) e valida o dígito verificador no servidor, nunca
  -- confiando apenas na validação feita no navegador. Nenhum CPF informado = comportamento
  -- idêntico a antes desta migration.
  v_cpf_nota := nullif(regexp_replace(coalesce(p_cpf_nota, ''), '[[:space:]./-]', '', 'g'), '');
  if v_cpf_nota is not null and not private.cpf_cnpj_valido(v_cpf_nota) then
    raise exception 'CPF ou CNPJ informado na nota é inválido.';
  end if;

  -- valida os itens (tipos, quantidade > 0, preço >= 0) — inalterado; pacote_cliente_id,
  -- quando vier, é validado à parte mais abaixo, só quando presente
  begin
    select exists (
      select 1 from jsonb_to_recordset(p_itens) as x(produto_id uuid, quantidade numeric, preco_unitario numeric)
       where x.produto_id is null or x.quantidade is null or x.quantidade <= 0
          or x.preco_unitario is null or x.preco_unitario < 0
    ) into v_invalido;
  exception when others then
    v_invalido := true;
  end;
  if v_invalido then
    raise exception 'Item da venda inválido (produto, quantidade maior que zero e preço são obrigatórios).';
  end if;

  -- RAMO NOVO, OPCIONAL: só entra aqui se algum item trouxer pacote_cliente_id. Uma venda
  -- comum (nenhum item com pacote_cliente_id) nunca passa por este bloco — continua igual
  -- para QUALQUER empresa, com ou sem o módulo Pet.
  select exists (
    select 1 from jsonb_to_recordset(p_itens) as x(produto_id uuid, quantidade numeric, preco_unitario numeric, pacote_cliente_id uuid)
     where x.pacote_cliente_id is not null
  ) into v_tem_pacote;

  if v_tem_pacote then
    if not private.empresa_tem_modulo('pet') then
      raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
    end if;
    if not private.perm('pacotes') then
      raise exception 'Você não tem permissão para consumir sessões de pacote.' using errcode = '42501';
    end if;
  end if;

  -- trava os produtos (ordem fixa = sem deadlock), confere estoque e dá baixa — inalterado;
  -- itens ligados a pacote passam por aqui igual a qualquer outro item (o controle de estoque
  -- não muda de comportamento para eles)
  -- [046:registrar_venda] produto inativo não entra em venda nova (consumo de sessão de pacote já pago continua permitido)
  perform private.produtos_exigir_ativos(v_empresa, (
    select array_agg(x.produto_id)
      from jsonb_to_recordset(p_itens) as x(produto_id uuid, pacote_cliente_id uuid)
     where x.pacote_cliente_id is null));
  for r in
    select x.produto_id, sum(round(x.quantidade, 4)) as qtd
      from jsonb_to_recordset(p_itens) as x(produto_id uuid, quantidade numeric, preco_unitario numeric)
     group by x.produto_id
     order by x.produto_id
  loop
    select p.nome, p.quantidade_estoque into v_nome, v_estoque
      from public.produtos p
     where p.id = r.produto_id and p.empresa_id = v_empresa
       for update;
    if not found then
      raise exception 'Produto não encontrado.';
    end if;
    if v_estoque < r.qtd and not v_sem_estoque then
      raise exception 'Estoque insuficiente para "%": disponível %, solicitado %.', v_nome, v_estoque, r.qtd;
    end if;
    update public.produtos set quantidade_estoque = quantidade_estoque - r.qtd
     where id = r.produto_id and empresa_id = v_empresa;
  end loop;

  -- NOVO: consumo de sessão de pacote, um item por vez (permite redimir mais de uma sessão do
  -- mesmo pacote na mesma venda). Ordem fixa (por pacote_cliente_id) = sem deadlock, mesma
  -- lógica do loop de estoque acima. Cada item aqui:
  --   * precisa ter quantidade = 1 (uma sessão por linha, mesmo padrão de usar_sessao_pacote);
  --   * o produto do item precisa ser o mesmo produto do pacote;
  --   * não pode exceder sessoes_totais (checado sob FOR UPDATE: trava a mesma linha que
  --     usar_sessao_pacote trava, então as duas vias nunca estouram o pacote por concorrência);
  --   * fica registrado em pacote_usos, igual a usar_sessao_pacote.
  if v_tem_pacote then
    for r in
      select x.produto_id, x.quantidade, x.pacote_cliente_id
        from jsonb_to_recordset(p_itens) as x(produto_id uuid, quantidade numeric, preco_unitario numeric, pacote_cliente_id uuid)
       where x.pacote_cliente_id is not null
       order by x.pacote_cliente_id
    loop
      if round(r.quantidade, 4) <> 1 then
        raise exception 'Cada item de consumo de sessão de pacote deve ter quantidade igual a 1.';
      end if;

      select * into v_pacote from public.pacotes_clientes pc
       where pc.id = r.pacote_cliente_id and pc.empresa_id = v_empresa
         for update;
      if not found then
        raise exception 'Pacote não encontrado.';
      end if;
      if v_pacote.produto_id <> r.produto_id then
        raise exception 'O produto do item não corresponde ao produto do pacote informado.';
      end if;
      if v_pacote.sessoes_usadas >= v_pacote.sessoes_totais then
        raise exception 'Este pacote já está concluído.';
      end if;

      update public.pacotes_clientes
         set sessoes_usadas = sessoes_usadas + 1
       where id = r.pacote_cliente_id and empresa_id = v_empresa;

      insert into public.pacote_usos (empresa_id, pacote_id)
      values (v_empresa, r.pacote_cliente_id);
    end loop;
  end if;

  -- número sequencial por empresa (a linha do contador serializa vendas simultâneas) — inalterado
  insert into public.contadores_venda as c (empresa_id, ultimo_numero)
  values (v_empresa, 1)
  on conflict (empresa_id) do update set ultimo_numero = c.ultimo_numero + 1
  returning c.ultimo_numero into v_numero;

  -- NOVO (Migration 025): grava cpf_nota (já normalizado/validado acima, ou NULL) junto com a
  -- venda. Todas as demais colunas inalteradas.
  insert into public.vendas (empresa_id, numero_venda, cliente_id, forma_pagamento, total, criado_por, cpf_nota)
  values (v_empresa, v_numero, p_cliente_id, v_forma, 0, (select auth.uid()), v_cpf_nota)
  returning id into v_venda;

  -- item ligado a pacote nunca é cobrado de novo (preco_unitario forçado a 0): o valor já foi
  -- pago na compra do pacote (vender_pacote_produto). O total da venda soma o subtotal
  -- (gerado automaticamente), então esses itens naturalmente não somam nada ao total.
  insert into public.itens_venda (empresa_id, venda_id, produto_id, quantidade, preco_unitario, pacote_cliente_id)
  select v_empresa, v_venda, x.produto_id, round(x.quantidade, 4),
         case when x.pacote_cliente_id is not null then 0 else round(x.preco_unitario, 2) end,
         x.pacote_cliente_id
    from rows from (jsonb_to_recordset(p_itens) as (produto_id uuid, quantidade numeric, preco_unitario numeric, pacote_cliente_id uuid))
         with ordinality as x(produto_id, quantidade, preco_unitario, pacote_cliente_id, ordem)
   order by x.ordem;

  update public.vendas v
     set total = (select coalesce(sum(i.subtotal), 0) from public.itens_venda i where i.venda_id = v_venda)
   where v.id = v_venda;

  venda_id := v_venda;
  numero_venda := v_numero;
  return next;
end;
$function$

-- public.registrar_venda_mista(p_cliente_id uuid, p_itens jsonb, p_pagamentos jsonb, p_cpf_nota text)
CREATE OR REPLACE FUNCTION public.registrar_venda_mista(p_cliente_id uuid, p_itens jsonb, p_pagamentos jsonb, p_cpf_nota text DEFAULT NULL::text)
 RETURNS TABLE(venda_id uuid, numero_venda bigint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
declare
  -- empresa SEMPRE derivada do usuário autenticado — nenhum parâmetro de empresa existe
  v_empresa      uuid := private.exigir_empresa_ativa();
  v_qtd          integer;
  v_qtd_formas   integer;
  v_unica        text;
  v_soma         numeric;
  v_resumo       text;
  v_venda        uuid;
  v_numero       bigint;
  v_total        numeric;
  v_caixa        uuid;
begin
  -- mesma permissão de public.registrar_venda (proprietário sempre pode; funcionário precisa de PDV)
  if not private.perm('pdv') then
    raise exception 'Você não tem permissão para registrar vendas.' using errcode = '42501';
  end if;

  -- Migration 032: sem Caixa PDV aberto não há venda. Trava o caixa (FOR SHARE) até o fim da transação:
  -- o fechamento espera esta venda terminar; uma venda iniciada depois do fechamento é recusada.
  v_caixa := private.caixa_exigir_aberto('PDV');

  -- 1) valida os pagamentos ANTES de tocar em estoque/venda (falha rápida e barata)
  select count(*)::integer,
         count(distinct x.forma_pagamento)::integer,
         min(x.forma_pagamento),
         coalesce(sum(x.valor), 0)
    into v_qtd, v_qtd_formas, v_unica, v_soma
    from private.venda_mista_validar_pagamentos(p_pagamentos) x;

  -- 2) uma forma distinta -> o nome dela; duas ou mais formas distintas -> 'dividido'
  v_resumo := case when v_qtd_formas = 1 then v_unica else 'dividido' end;

  -- 3) cria a venda pela função EXISTENTE (estoque, pacotes, numeração, itens e total ficam 100%
  --    sob a lógica atual dela — inclusive a validação de itens, cliente e CPF da nota)
  select r.venda_id, r.numero_venda
    into v_venda, v_numero
    from public.registrar_venda(p_cliente_id, v_resumo, p_itens, p_cpf_nota) r;

  if v_venda is null then
    raise exception 'Não foi possível registrar a venda.';
  end if;

  -- 4) total REAL calculado pelo servidor (lido da própria venda recém-criada, da MESMA empresa)
  select v.total
    into v_total
    from public.vendas v
   where v.id = v_venda
     and v.empresa_id = v_empresa;
  if not found then
    raise exception 'Venda não encontrada após o registro.';
  end if;

  -- 5) soma dos pagamentos == total, comparados em CENTAVOS (inteiros); senão exceção = rollback
  --    de tudo (venda, itens, estoque, número da venda e pagamentos)
  if round(v_soma * 100)::bigint <> round(v_total * 100)::bigint then
    raise exception 'A soma dos pagamentos (R$ %) não é igual ao total da venda (R$ %).',
      replace(v_soma::text, '.', ','), replace(v_total::text, '.', ',');
  end if;

  -- 5b) Migration 032: vincula a venda ao Caixa PDV aberto (vínculo persistente, por FK — nunca por data)
  update public.vendas set caixa_id = v_caixa where id = v_venda and empresa_id = v_empresa;

  -- 6) grava os pagamentos: empresa_id e venda_id vêm do servidor (nunca do chamador); a FK
  --    composta (empresa_id, venda_id) reconfirma que a venda é desta empresa
  insert into public.vendas_pagamentos (empresa_id, venda_id, forma_pagamento, valor, ordem, criado_por, caixa_id)
  select v_empresa, v_venda, x.forma_pagamento, x.valor, x.ordem, (select auth.uid()), v_caixa
    from private.venda_mista_validar_pagamentos(p_pagamentos) x
   order by x.ordem;

  perform private.taxas_registrar('pdv',p.id,p_pagamentos->(p.ordem-1)) from public.vendas_pagamentos p where p.empresa_id=v_empresa and p.venda_id=v_venda;
  venda_id := v_venda;
  numero_venda := v_numero;
  return next;
end;
$function$

-- public.registrar_venda_prazo(p_cliente_id uuid, p_itens jsonb, p_chave_idempotencia uuid, p_cpf_nota text)
CREATE OR REPLACE FUNCTION public.registrar_venda_prazo(p_cliente_id uuid, p_itens jsonb, p_chave_idempotencia uuid, p_cpf_nota text DEFAULT NULL::text)
 RETURNS TABLE(venda_id uuid, numero_venda bigint, titulo_id uuid, total numeric, vencimento date, repetida boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa();
  v_pedido jsonb;
  v_venda public.vendas%rowtype;
  v_id uuid;
  v_numero bigint;
  v_caixa uuid;
  v_titulo uuid;
  v_vencimento date;
BEGIN
  IF NOT private.perm('pdv') THEN
    RAISE EXCEPTION 'Você não tem permissão para registrar vendas.' USING ERRCODE = '42501';
  END IF;
  IF p_cliente_id IS NULL THEN RAISE EXCEPTION 'Nota a Prazo exige um cliente cadastrado.'; END IF;
  IF p_chave_idempotencia IS NULL THEN RAISE EXCEPTION 'Informe a chave de idempotência da venda.'; END IF;
  v_pedido := jsonb_build_object('cliente_id', p_cliente_id, 'itens', p_itens,
    'cpf_nota', nullif(regexp_replace(coalesce(p_cpf_nota, ''), '[^0-9]', '', 'g'), ''));
  PERFORM pg_advisory_xact_lock(hashtextextended('pdv_prazo:' || v_empresa::text || ':' || p_chave_idempotencia::text, 0));

  SELECT * INTO v_venda FROM public.vendas v
    WHERE v.empresa_id = v_empresa AND v.pdv_prazo_chave = p_chave_idempotencia;
  IF FOUND THEN
    IF v_venda.pdv_prazo_pedido IS DISTINCT FROM v_pedido THEN
      RAISE EXCEPTION 'Esta chave já pertence a outra tentativa de venda. Não repita com dados diferentes.';
    END IF;
    SELECT cr.id, cr.vencimento INTO v_titulo, v_vencimento FROM public.contas_receber cr
      WHERE cr.empresa_id = v_empresa AND cr.venda_id = v_venda.id AND cr.origem = 'nota_prazo';
    IF NOT FOUND THEN RAISE EXCEPTION 'Título da venda não encontrado. Procure o responsável.'; END IF;
    RETURN QUERY SELECT v_venda.id, v_venda.numero_venda, v_titulo, v_venda.total::numeric, v_vencimento, true;
    RETURN;
  END IF;

  -- FOR SHARE mantido até o fim: o fechamento aguarda a transação da venda.
  v_caixa := private.caixa_exigir_aberto('PDV');
  -- Valida cliente, produtos, preços, CPF e estoque pela implementação existente.
  SELECT r.venda_id, r.numero_venda INTO v_id, v_numero
    FROM public.registrar_venda(p_cliente_id, 'Nota a Prazo', p_itens, p_cpf_nota) r;
  IF v_id IS NULL THEN RAISE EXCEPTION 'Não foi possível registrar a venda.'; END IF;
  UPDATE public.vendas v SET caixa_id = v_caixa, pdv_prazo_chave = p_chave_idempotencia,
    pdv_prazo_pedido = v_pedido
    WHERE v.id = v_id AND v.empresa_id = v_empresa RETURNING v.* INTO v_venda;
  IF NOT FOUND OR v_venda.total <= 0 THEN RAISE EXCEPTION 'Nota a Prazo exige valor maior que zero.'; END IF;

  v_vencimento := private.ultimo_dia_do_mes(private.pdv_hoje());
  -- A chave única existente (empresa_id, venda_id, origem) impede dois títulos.
  INSERT INTO public.contas_receber
    (empresa_id, cliente_id, venda_id, origem, valor_original, saldo_aberto, vencimento, criado_por)
  VALUES (v_empresa, p_cliente_id, v_id, 'nota_prazo', v_venda.total, v_venda.total,
    v_vencimento, (SELECT auth.uid())) RETURNING id INTO v_titulo;
  -- Não insere vendas_pagamentos: nenhum dinheiro foi recebido.
  RETURN QUERY SELECT v_id, v_numero, v_titulo, v_venda.total::numeric, v_vencimento, false;
END;
$function$

-- public.rotisseria_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid, p_ip text)
CREATE OR REPLACE FUNCTION public.rotisseria_cardapio_publico(p_acao text, p_token text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid, p_ip text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.rotisseria_cardapio_publico(p_acao,p_token,p_dados,p_chave,p_ip) $function$

-- public.rotisseria_rpc(p_acao text, p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION public.rotisseria_rpc(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.rotisseria_rpc(p_acao,p_dados,p_chave) $function$

-- public.taxas_pagamento_obter()
CREATE OR REPLACE FUNCTION public.taxas_pagamento_obter()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); r jsonb;
begin
 if not ((private.empresa_tem_modulo('gastronomia') and private.perm('gastronomia_caixa')) or private.perm('pdv') or private.perm('bar_caixa') or private.perm('financeiro')) then raise exception 'Sem permissão para consultar formas de pagamento.' using errcode='42501'; end if;
 select jsonb_build_object('id',v.id,'ativo',v.ativo,'regras',v.regras) into r from private.taxas_config c join private.taxas_versoes v on v.id=c.versao_id and v.empresa_id=c.empresa_id where c.empresa_id=e;
 return coalesce(r,'{"id":null,"ativo":false,"regras":[]}'::jsonb);
end $function$

-- public.taxas_pagamento_salvar(p_ativo boolean, p_regras jsonb)
CREATE OR REPLACE FUNCTION public.taxas_pagamento_salvar(p_ativo boolean, p_regras jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v uuid; item jsonb; f text; b text; p numeric; regras jsonb:='[]'; chaves text[]:='{}'; chave text;
begin
 if not private.perm('financeiro') then raise exception 'Sem permissão para configurar taxas no Financeiro.' using errcode='42501'; end if;
 if p_ativo is null or jsonb_typeof(p_regras) is distinct from 'array' or jsonb_array_length(p_regras)>13 then raise exception 'Configuração de taxas inválida'; end if;
 for item in select value from jsonb_array_elements(p_regras) loop
  f:=item->>'forma'; b:=nullif(item->>'bandeira','');
  if f not in ('Pix','Cartão de Débito','Cartão de Crédito') or f is null then raise exception 'Forma inválida'; end if;
  if (f='Pix' and b is not null) or (f<>'Pix' and (b is null or b not in ('Visa','Mastercard','Elo','American Express','Hipercard','Diners'))) then raise exception 'Bandeira inválida'; end if;
  if jsonb_typeof(item->'percentual') is distinct from 'number' then raise exception 'Informe a taxa percentual'; end if;
  p:=(item->>'percentual')::numeric;
  if p<0 or p>100 or p<>round(p,4) then raise exception 'Taxa deve estar entre 0 e 100, com até quatro casas'; end if;
  chave:=f||':'||coalesce(b,''); if chave=any(chaves) then raise exception 'Bandeira repetida'; end if; chaves:=array_append(chaves,chave);
  regras:=regras||jsonb_build_array(jsonb_build_object('forma',f,'bandeira',b,'percentual',p));
 end loop;
 perform pg_advisory_xact_lock(hashtextextended('taxas-config:'||e::text,0));
 insert into private.taxas_versoes(empresa_id,ativo,regras,criado_por) values(e,p_ativo,regras,auth.uid()) returning id into v;
 insert into private.taxas_config values(e,v) on conflict(empresa_id) do update set versao_id=excluded.versao_id;
 return public.taxas_pagamento_obter();
end $function$

-- public.usar_sessao_pacote(p_pacote_id uuid)
CREATE OR REPLACE FUNCTION public.usar_sessao_pacote(p_pacote_id uuid)
 RETURNS TABLE(total_sessoes integer, usadas_sessoes integer)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_pacote  public.pacotes_clientes%rowtype;
begin
  if not private.empresa_tem_modulo('pet') then
    raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('pacotes') then
    raise exception 'Você não tem permissão para usar sessões de pacote.' using errcode = '42501';
  end if;

  -- FOR UPDATE: trava a linha antes de checar sessoes_usadas, para que duas chamadas
  -- concorrentes na mesma sessão nunca passem as duas pelo limite (bug do PetGestor,
  -- Etapa 3/4: lá o SELECT não travava a linha antes do UPDATE).
  select * into v_pacote from public.pacotes_clientes pc
   where pc.id = p_pacote_id and pc.empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Pacote não encontrado.';
  end if;
  if v_pacote.sessoes_usadas >= v_pacote.sessoes_totais then
    raise exception 'Este pacote já está concluído.';
  end if;

  update public.pacotes_clientes
     set sessoes_usadas = sessoes_usadas + 1
   where id = p_pacote_id and empresa_id = v_empresa;

  insert into public.pacote_usos (empresa_id, pacote_id)
  values (v_empresa, p_pacote_id);

  return query
    select pc.sessoes_totais, pc.sessoes_usadas from public.pacotes_clientes pc
     where pc.id = p_pacote_id and pc.empresa_id = v_empresa;
end;
$function$

-- public.usuarios_atualizar(p_id uuid, p_nome text, p_ativo boolean, p_permissoes text[], p_usuario text)
CREATE OR REPLACE FUNCTION public.usuarios_atualizar(p_id uuid, p_nome text DEFAULT NULL::text, p_ativo boolean DEFAULT NULL::boolean, p_permissoes text[] DEFAULT NULL::text[], p_usuario text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid     uuid := (select auth.uid());
  v_a       record;
  v_nome    text;
  v_perm    text[];
  v_usuario text;
begin
  select * into v_a from private.usuarios_alvo(v_uid, p_id);
  if p_nome is not null then
    v_nome := btrim(p_nome);
    if length(v_nome) < 2 or length(v_nome) > 200 then
      raise exception 'Informe o nome do usuário (2 a 200 caracteres).';
    end if;
  end if;
  if p_permissoes is not null then
    v_perm := private.usuarios_normalizar_permissoes(p_permissoes, v_a.o_papel_ator, v_a.o_perm_ator);
  end if;
  -- Migration 027: "usuario" é opcional (default null) — um funcionário atualizado sem ele mantém
  -- exatamente o que já tinha (ou continua sem um, se nunca teve). String vazia depois do btrim
  -- também é tratada como "não informado" (mesmo idioma de registrar_empresa/Migration 026).
  if p_usuario is not null then
    v_usuario := nullif(lower(btrim(p_usuario)), '');
    if v_usuario is not null and v_usuario !~ '^\S{2,60}$' then
      raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres, ou deixe em branco.';
    end if;
    -- Checagem amigável; a garantia real é o índice único perfis_usuario_empresa_ci_uk (Migration
    -- 021) — exclui o próprio p_id da checagem de conflito, para o funcionário poder reenviar o
    -- usuario que já tem sem erro.
    if v_usuario is not null and exists (
      select 1 from public.perfis p
       where p.empresa_id = v_a.o_empresa and lower(p.usuario) = v_usuario and p.id <> p_id
    ) then
      raise exception 'Este nome de usuário já está em uso nesta empresa.';
    end if;
  end if;
  update public.perfis p
     set nome = coalesce(v_nome, p.nome),
         ativo = coalesce(p_ativo, p.ativo),
         permissoes = coalesce(v_perm, p.permissoes),
         usuario = coalesce(v_usuario, p.usuario)
   where p.id = p_id and p.empresa_id = v_a.o_empresa and p.papel = 'funcionario';
end;
$function$

-- public.usuarios_autorizar_alvo(p_ator uuid, p_alvo uuid)
CREATE OR REPLACE FUNCTION public.usuarios_autorizar_alvo(p_ator uuid, p_alvo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform private.usuarios_alvo(p_ator, p_alvo);
end;
$function$

-- public.usuarios_listar()
CREATE OR REPLACE FUNCTION public.usuarios_listar()
 RETURNS TABLE(id uuid, nome text, email text, papel text, ativo boolean, permissoes text[], criado_em timestamp with time zone, ultimo_acesso timestamp with time zone, usuario text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp uuid;
begin
  select a.o_empresa into v_emp from private.usuarios_ator((select auth.uid())) a;
  return query
    select p.id, p.nome, u.email::text, p.papel, p.ativo, p.permissoes, p.criado_em, u.last_sign_in_at, p.usuario
      from public.perfis p
      left join auth.users u on u.id = p.id
     where p.empresa_id = v_emp
       and p.tipo_acesso = 'erp'
     order by (p.papel = 'proprietario') desc, p.nome, p.id;
end;
$function$

-- public.usuarios_preparar_criacao(p_ator uuid, p_permissoes text[])
CREATE OR REPLACE FUNCTION public.usuarios_preparar_criacao(p_ator uuid, p_permissoes text[])
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_a record;
begin
  select * into v_a from private.usuarios_ator(p_ator);
  perform private.usuarios_normalizar_permissoes(p_permissoes, v_a.o_papel, v_a.o_permissoes);
  if (select count(*) from public.perfis p where p.empresa_id = v_a.o_empresa and p.papel = 'funcionario') >= 50 then
    raise exception 'Limite de 50 funcionários por empresa atingido.';
  end if;
end;
$function$

-- public.usuarios_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_permissoes text[], p_usuario text)
CREATE OR REPLACE FUNCTION public.usuarios_vincular(p_ator uuid, p_user_id uuid, p_nome text, p_permissoes text[], p_usuario text DEFAULT NULL::text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_a       record;
  v_nome    text := btrim(coalesce(p_nome, ''));
  v_usuario text := nullif(lower(btrim(p_usuario)), '');
  v_perm    text[];
begin
  select * into v_a from private.usuarios_ator(p_ator);
  v_perm := private.usuarios_normalizar_permissoes(p_permissoes, v_a.o_papel, v_a.o_permissoes);
  if length(v_nome) < 2 or length(v_nome) > 200 then
    raise exception 'Informe o nome do usuário (2 a 200 caracteres).';
  end if;
  -- Fase 5 / Migration 026: "usuario" é opcional (default null) — um funcionário ERP criado sem
  -- ele continua exatamente como hoje (só entra por e-mail pessoal + senha). Quando informado:
  -- mesmo formato exigido por perfis_usuario_formato_ck (Migration 021), mesma normalização
  -- (trim + minúsculas) já usada por bar_garcom_vincular (Migration 020/022).
  if v_usuario is not null and v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres, ou deixe em branco.';
  end if;
  if not exists (select 1 from auth.users u where u.id = p_user_id) then
    raise exception 'Usuário de autenticação não encontrado.';
  end if;
  if exists (select 1 from public.perfis p where p.id = p_user_id) then
    raise exception 'Este e-mail já está vinculado a uma empresa.';
  end if;
  if (select count(*) from public.perfis p where p.empresa_id = v_a.o_empresa and p.papel = 'funcionario') >= 50 then
    raise exception 'Limite de 50 funcionários por empresa atingido.';
  end if;
  -- Checagem amigável; a garantia real é o índice único perfis_usuario_empresa_ci_uk (Migration
  -- 021, não filtra por ativo, preserva identidade histórica) — mesmo padrão já usado por
  -- bar_garcom_vincular (Migration 020/022).
  if v_usuario is not null and exists (
    select 1 from public.perfis p
     where p.empresa_id = v_a.o_empresa and lower(p.usuario) = v_usuario
  ) then
    raise exception 'Este nome de usuário já está em uso nesta empresa.';
  end if;
  insert into public.perfis (id, empresa_id, nome, usuario, papel, permissoes, ativo, criado_por, tipo_acesso)
  values (p_user_id, v_a.o_empresa, v_nome, v_usuario, 'funcionario', v_perm, true, p_ator, 'erp');
  return p_user_id;
end;
$function$

-- public.vender_pacote_produto(p_cliente_id uuid, p_produto_id uuid, p_forma_pagamento text)
CREATE OR REPLACE FUNCTION public.vender_pacote_produto(p_cliente_id uuid, p_produto_id uuid, p_forma_pagamento text)
 RETURNS TABLE(venda_id uuid, numero_venda bigint, pacote_cliente_id uuid)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_forma   text := btrim(coalesce(p_forma_pagamento, ''));
  v_produto public.produtos%rowtype;
  v_venda   uuid;
  v_numero  bigint;
  v_pacote  uuid;
begin
  if not private.empresa_tem_modulo('pet') then
    raise exception 'Este recurso exige o módulo Pet ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.perm('pacotes') then
    raise exception 'Você não tem permissão para vender pacotes.' using errcode = '42501';
  end if;

  if v_forma = '' or length(v_forma) > 40 then
    raise exception 'Forma de pagamento inválida.';
  end if;
  if p_cliente_id is null or not exists (
       select 1 from public.clientes c where c.id = p_cliente_id and c.empresa_id = v_empresa) then
    raise exception 'Cliente não encontrado.';
  end if;

  select * into v_produto from public.produtos
   where id = p_produto_id and empresa_id = v_empresa and vendavel_pacote = true
     for update;
  if not found then
    raise exception 'Produto não encontrado ou não é vendável como pacote.';
  end if;
  perform private.produto_exigir_ativo(v_empresa, p_produto_id);   -- [046:vender_pacote]
  if v_produto.pacote_qtd is null or v_produto.pacote_qtd <= 0 then
    raise exception 'Este produto não tem uma quantidade de sessões configurada.';
  end if;
  if v_produto.pacote_preco is null or v_produto.pacote_preco < 0 then
    raise exception 'Este produto não tem um preço de pacote configurado.';
  end if;

  -- número sequencial por empresa: MESMO contador/mesma sequência de registrar_venda — venda
  -- comum e venda de pacote da mesma empresa saem do único public.contadores_venda, nunca de um
  -- contador separado. Operação atômica (insert...on conflict...returning), idêntica à de
  -- registrar_venda, então concorrência entre uma venda comum e uma venda de pacote na mesma
  -- empresa é serializada do mesmo jeito.
  insert into public.contadores_venda as c (empresa_id, ultimo_numero)
  values (v_empresa, 1)
  on conflict (empresa_id) do update set ultimo_numero = c.ultimo_numero + 1
  returning c.ultimo_numero into v_numero;

  -- total começa em 0 e é recalculado depois do item ser inserido (abaixo) — nunca gravado
  -- "de cabeça" aqui, mesmo padrão estrutural de registrar_venda.
  insert into public.vendas (empresa_id, numero_venda, cliente_id, forma_pagamento, total, tipo, criado_por)
  values (v_empresa, v_numero, p_cliente_id, v_forma, 0, 'pacote_novo', (select auth.uid()))
  returning id into v_venda;

  -- cria o pacote ANTES do item da venda (corrige o Conflito C5 do levantamento: o PetGestor
  -- criava o item sem nenhum vínculo com o pacote recém-comprado)
  insert into public.pacotes_clientes (empresa_id, cliente_id, produto_id, sessoes_totais, sessoes_usadas)
  values (v_empresa, p_cliente_id, p_produto_id, v_produto.pacote_qtd, 0)
  returning id into v_pacote;

  insert into public.itens_venda (empresa_id, venda_id, produto_id, quantidade, preco_unitario, pacote_cliente_id)
  values (v_empresa, v_venda, p_produto_id, 1, v_produto.pacote_preco, v_pacote);

  -- total derivado da soma dos itens (subtotal), exatamente como registrar_venda — não duplica
  -- a fonte de verdade do valor gravando pacote_preco diretamente em vendas.total.
  update public.vendas v
     set total = (select coalesce(sum(i.subtotal), 0) from public.itens_venda i where i.venda_id = v_venda)
   where v.id = v_venda;

  venda_id := v_venda;
  numero_venda := v_numero;
  pacote_cliente_id := v_pacote;
  return next;
end;
$function$

