-- Lançamentos: origem, modelo e situação aceitam várias opções no mesmo filtro.
-- Os parâmetros continuam texto; vários valores vêm separados por vírgula.

create or replace function private.lancamentos_lista(p_valor text)
returns text[]
language sql
immutable
set search_path = ''
as $$
  select case
    when nullif(btrim(coalesce(p_valor, '')), '') is null then null
    else array(
      select distinct btrim(x)
      from unnest(string_to_array(p_valor, ',')) as x
      where btrim(x) <> ''
    )
  end;
$$;

revoke all on function private.lancamentos_lista(text) from public, anon, authenticated;

create or replace function public.lancamentos_pesquisar(
  p_inicio date default null,
  p_fim date default null,
  p_busca text default null,
  p_movimento text default null,
  p_origem text default null,
  p_modelo text default null,
  p_situacao text default null,
  p_valor_min numeric default null,
  p_valor_max numeric default null,
  p_limite integer default 40,
  p_offset integer default 0
)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_inicio date := coalesce(p_inicio, (timezone('America/Sao_Paulo', now()))::date);
  v_fim date := coalesce(p_fim, (timezone('America/Sao_Paulo', now()))::date);
  v_busca text := nullif(btrim(coalesce(p_busca, '')), '');
  v_movimento text := nullif(btrim(coalesce(p_movimento, '')), '');
  v_origens text[] := private.lancamentos_lista(p_origem);
  v_modelos text[] := private.lancamentos_lista(p_modelo);
  v_situacoes text[] := private.lancamentos_lista(p_situacao);
  v_lim integer := least(greatest(coalesce(p_limite, 40), 1), 100);
  v_off integer := greatest(coalesce(p_offset, 0), 0);
  v_ini_ts timestamptz;
  v_fim_ts timestamptz;
  v_itens jsonb;
  v_total integer;
  v_resumo jsonb;
begin
  if auth.uid() is null then
    raise exception 'Sessão expirada.' using errcode = '28000';
  end if;
  if not (
    private.perm('notas_entrada') or private.perm('pdv') or private.perm('financeiro')
    or private.perm('fiscal') or private.perm('relatorios')
    or private.perm('bar_historico_consultar') or private.perm('gastronomia_caixa')
    or private.perm('rotisseria_caixa') or private.perm('express_caixa') or private.perm('pacotes')
  ) then
    raise exception 'Sem permissão para consultar lançamentos.' using errcode = '42501';
  end if;
  if v_fim < v_inicio then
    raise exception 'A data inicial não pode ser maior que a data final.';
  end if;
  if v_movimento is not null and v_movimento not in ('entrada', 'saida') then
    raise exception 'Tipo de movimentação inválido.';
  end if;

  v_ini_ts := (v_inicio::timestamp at time zone 'America/Sao_Paulo');
  v_fim_ts := ((v_fim + 1)::timestamp at time zone 'America/Sao_Paulo');

  with docs as (
    select distinct on (d.venda_id)
      d.venda_id, d.id, d.tipo_documento, d.status, d.numero, d.serie, d.chave_acesso
    from public.documentos_fiscais d
    where d.empresa_id = v_empresa
      and d.status is distinct from 'nao_emitida'
    order by d.venda_id,
      case d.status when 'autorizada' then 0 when 'processando' then 1 when 'cancelada' then 2 else 3 end,
      d.created_at desc
  ),
  saidas as (
    select
      'saida'::text as movimento,
      v.id,
      case
        when v.pdv_movel_caixa_id is not null then 'pdv_movel'
        when v.tipo = 'bar' then 'bar'
        when v.tipo = 'gastronomia' then 'gastronomia'
        when v.tipo = 'rotisseria' then 'rotisseria'
        when v.tipo = 'express' then 'express'
        when v.tipo = 'pacote_novo' then 'pacote'
        else 'pdv'
      end as origem,
      v.numero_venda::text as numero,
      v.criado_em as data_hora,
      coalesce(cl.nome, ga.cliente_nome, 'Consumidor') as pessoa,
      v.total as valor,
      case when v.cancelada_em is not null then 'Cancelada' else 'Concluída' end as situacao,
      case
        when docs.tipo_documento = 'nfe' then '55'
        when docs.tipo_documento = 'nfce' then '65'
        when docs.tipo_documento = 'nfse' then 'nfse'
        else 'sem_documento'
      end as modelo,
      docs.numero as numero_fiscal,
      docs.id as documento_id,
      docs.status as documento_status,
      docs.tipo_documento,
      v.forma_pagamento
    from public.vendas v
    left join public.clientes cl on cl.id = v.cliente_id and cl.empresa_id = v_empresa
    left join public.gastronomia_atendimentos ga on ga.venda_id = v.id and ga.empresa_id = v_empresa
    left join docs on docs.venda_id = v.id
    where v.empresa_id = v_empresa
      and v.criado_em >= v_ini_ts
      and v.criado_em < v_fim_ts
  ),
  entradas as (
    select
      'entrada'::text as movimento,
      n.id,
      case when n.origem = 'manual' then 'entrada_manual' else 'entrada_xml' end as origem,
      coalesce(n.numero, '—') as numero,
      coalesce(n.confirmado_em, n.criado_em, (n.data_entrada::timestamp at time zone 'America/Sao_Paulo')) as data_hora,
      coalesce(f.razao_social, n.fornecedor_manual_nome, 'Fornecedor não informado') as pessoa,
      n.valor_total as valor,
      case n.status
        when 'confirmada' then 'Entrada confirmada'
        when 'em_conferencia' then 'Em conferência'
        when 'cancelada' then 'Cancelada'
        else coalesce(n.status, '—')
      end as situacao,
      case
        when n.origem = 'manual' then 'entrada_manual'
        when n.chave_acesso is not null and length(n.chave_acesso) = 44 then substr(n.chave_acesso, 21, 2)
        else '55'
      end as modelo,
      n.numero as numero_fiscal,
      null::uuid as documento_id,
      n.status as documento_status,
      case when n.origem = 'manual' then null else 'nfe' end as tipo_documento,
      n.forma_pagamento
    from public.notas_entrada n
    left join public.fornecedores f on f.id = n.fornecedor_id and f.empresa_id = v_empresa
    where n.empresa_id = v_empresa
      and n.data_entrada >= v_inicio
      and n.data_entrada <= v_fim
  ),
  base as (
    select * from saidas
    union all
    select * from entradas
  ),
  filtrado as (
    select *
    from base b
    where private.lancamentos_pode_origem(b.origem)
      and (v_movimento is null or b.movimento = v_movimento)
      and (v_origens is null or b.origem = any(v_origens))
      and (v_modelos is null or b.modelo = any(v_modelos))
      and (v_situacoes is null or b.situacao = any(v_situacoes))
      and (p_valor_min is null or b.valor >= p_valor_min)
      and (p_valor_max is null or b.valor <= p_valor_max)
      and (
        v_busca is null
        or b.numero ilike '%' || v_busca || '%'
        or b.pessoa ilike '%' || v_busca || '%'
        or coalesce(b.numero_fiscal, '') ilike '%' || v_busca || '%'
        or b.valor::text ilike '%' || v_busca || '%'
        or coalesce(b.forma_pagamento, '') ilike '%' || v_busca || '%'
      )
  )
  select
    coalesce((select count(*) from filtrado), 0),
    coalesce((
      select jsonb_agg(to_jsonb(x) order by x.data_hora desc, x.numero desc)
      from (
        select * from filtrado
        order by data_hora desc, numero desc
        limit v_lim offset v_off
      ) x
    ), '[]'::jsonb),
    jsonb_build_object(
      'entradas', coalesce((select count(*) from filtrado where movimento = 'entrada'), 0),
      'saidas', coalesce((select count(*) from filtrado where movimento = 'saida'), 0),
      'total_entradas', coalesce((select sum(valor) from filtrado where movimento = 'entrada' and situacao is distinct from 'Cancelada'), 0),
      'total_saidas', coalesce((select sum(valor) from filtrado where movimento = 'saida' and situacao is distinct from 'Cancelada'), 0),
      'canceladas', coalesce((select count(*) from filtrado where situacao = 'Cancelada'), 0)
    )
  into v_total, v_itens, v_resumo;

  return jsonb_build_object(
    'total', v_total,
    'limite', v_lim,
    'offset', v_off,
    'resumo', v_resumo,
    'itens', v_itens
  );
end;
$$;
