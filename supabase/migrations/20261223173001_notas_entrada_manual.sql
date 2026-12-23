-- Entrada interna de estoque, sem XML, dados fiscais ou lançamento financeiro.
set local lock_timeout = '5s';

alter table public.notas_entrada
  add column origem text not null default 'xml',
  add column fornecedor_manual_nome text,
  alter column fornecedor_id drop not null,
  alter column chave_acesso drop not null,
  alter column forma_pagamento drop not null,
  add constraint notas_entrada_origem_campos_check check (
    (origem = 'xml' and fornecedor_id is not null and chave_acesso is not null
      and forma_pagamento is not null and fornecedor_manual_nome is null)
    or
    (origem = 'manual' and chave_acesso is null and forma_pagamento is null
      and xml_conteudo is null and data_emissao is null and serie is null
      and valor_total = 0 and valor_produtos = 0 and valor_desconto = 0
      and valor_frete = 0 and valor_outras_despesas = 0
      and (fornecedor_manual_nome is null or length(fornecedor_manual_nome) between 1 and 160))
  );

create function private.notas_entrada_manual_confirmar(p_empresa uuid, p_id uuid, p_entrada jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.empresa_id_ativa();
  v_usuario uuid := auth.uid();
  v_numero text := nullif(btrim(p_entrada->>'numero'), '');
  v_fornecedor_nome text := nullif(btrim(p_entrada->>'fornecedor_nome'), '');
  v_fornecedor uuid;
  v_nota uuid;
  v_ant numeric;
  v_nova numeric;
  v_nome text;
  v_unidade text;
  v_itens jsonb := p_entrada->'itens';
  v_item record;
begin
  if v_usuario is null or v_empresa is null or p_empresa is distinct from v_empresa
     or not coalesce(private.perm('notas_entrada'), false) then
    raise exception 'Sem permissão para lançar entradas nesta empresa.' using errcode = '42501';
  end if;
  if p_id is null or jsonb_typeof(p_entrada) is distinct from 'object'
     or coalesce(length(v_numero),0) > 60 or coalesce(length(v_fornecedor_nome),0) > 160
     or jsonb_typeof(v_itens) is distinct from 'array' then
    raise exception 'Confira os dados da entrada manual.';
  end if;
  if jsonb_array_length(v_itens) not between 1 and 200 then
    raise exception 'Informe entre 1 e 200 produtos.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_itens) as i(d)
    where coalesce(i.d->>'produto_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(i.d->>'quantidade','') !~ '^[0-9]{1,10}([.][0-9]{1,4})?$'
  ) then
    raise exception 'Cada produto precisa de uma quantidade positiva, com até 4 casas decimais.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_itens) as i(d)
    group by (i.d->>'produto_id')::uuid
    having count(*) > 1 or min((i.d->>'quantidade')::numeric) <= 0
  ) then
    raise exception 'Informe uma quantidade positiva por produto, sem repetir o produto.';
  end if;

  if nullif(p_entrada->>'fornecedor_id','') is not null then
    select f.id, left(f.razao_social,160) into v_fornecedor, v_fornecedor_nome
      from public.fornecedores f
     where f.empresa_id = v_empresa and f.id = (p_entrada->>'fornecedor_id')::uuid
     for key share;
    if not found then
      raise exception 'Fornecedor não encontrado nesta empresa.';
    end if;
  end if;

  insert into public.notas_entrada
    (id, empresa_id, origem, fornecedor_id, fornecedor_manual_nome, numero, valor_total, status, criado_por, confirmado_em)
  values (p_id, v_empresa, 'manual', v_fornecedor, v_fornecedor_nome, v_numero, 0, 'confirmada', v_usuario, now())
  on conflict (id) do nothing returning id into v_nota;

  if v_nota is null then
    -- Repetir a confirmação após falha de conexão nunca soma o estoque duas vezes.
    if exists (
      select 1 from public.notas_entrada n
       where n.id = p_id and n.empresa_id = v_empresa and n.criado_por = v_usuario
         and n.origem = 'manual' and n.status = 'confirmada'
         and n.numero is not distinct from v_numero
         and n.fornecedor_id is not distinct from v_fornecedor
         and (v_fornecedor is not null or n.fornecedor_manual_nome is not distinct from v_fornecedor_nome)
    ) and (
      select count(*) from public.notas_entrada_itens x
       where x.empresa_id=v_empresa and x.nota_entrada_id=p_id
    ) = jsonb_array_length(v_itens) and not exists (
      select 1 from jsonb_array_elements(v_itens) i(d)
       where not exists (
         select 1 from public.notas_entrada_itens x where x.empresa_id=v_empresa and x.nota_entrada_id=p_id
           and x.produto_id=(i.d->>'produto_id')::uuid and x.quantidade=(i.d->>'quantidade')::numeric
       )
    ) then
      return p_id;
    end if;
    raise exception 'Esta confirmação já foi usada. Confira o histórico de entradas antes de lançar novamente.';
  end if;

  for v_item in
    select (i.d->>'produto_id')::uuid produto_id, (i.d->>'quantidade')::numeric quantidade
      from jsonb_array_elements(v_itens) i(d) order by 1
  loop
    select p.nome,p.unidade_comercial,p.quantidade_estoque
      into v_nome,v_unidade,v_ant
      from public.produtos p
     where p.empresa_id = v_empresa and p.id = v_item.produto_id and p.ativo and p.tipo_fiscal = 'produto'
     for update;
    if not found then
      raise exception 'Um dos itens não é um produto ativo desta empresa. Confira a lista.';
    end if;
    v_nova := v_ant + v_item.quantidade;
    if v_nova > 9999999999.9999 then
      raise exception 'A quantidade ultrapassa o limite de estoque para %.', v_nome;
    end if;
    update public.produtos set quantidade_estoque = v_nova
     where empresa_id = v_empresa and id = v_item.produto_id;
    insert into public.notas_entrada_itens
      (empresa_id,nota_entrada_id,produto_id,descricao,unidade_comercial,quantidade,
       quantidade_estoque_anterior,quantidade_estoque_nova)
    values (v_empresa,v_nota,v_item.produto_id,left(v_nome,500),v_unidade,v_item.quantidade,v_ant,v_nova);
  end loop;
  return v_nota;
end;
$$;

create function public.notas_entrada_manual_confirmar(p_empresa uuid, p_id uuid, p_entrada jsonb)
returns uuid
language sql
security invoker
set search_path = ''
as $$
  select private.notas_entrada_manual_confirmar(p_empresa,p_id,p_entrada);
$$;

revoke all on function private.notas_entrada_manual_confirmar(uuid,uuid,jsonb) from public, anon, authenticated;
revoke all on function public.notas_entrada_manual_confirmar(uuid,uuid,jsonb) from public, anon, authenticated;
grant execute on function private.notas_entrada_manual_confirmar(uuid,uuid,jsonb) to authenticated;
grant execute on function public.notas_entrada_manual_confirmar(uuid,uuid,jsonb) to authenticated;
