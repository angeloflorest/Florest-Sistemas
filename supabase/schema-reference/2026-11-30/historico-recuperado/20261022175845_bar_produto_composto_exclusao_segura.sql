-- Fonte de instalação da RPC necessária para Excluir em Produtos Compostos.
-- Não altera registros existentes ao instalar. Aplicar antes de publicar a interface.
-- Exclusão lógica: mantém tipo, grupos, opções, componentes e todas as referências históricas.
create or replace function private.bar_produto_composto_excluir(
  p_id uuid,
  p_confirmar boolean default false,
  p_nome_confirmado text default null
) returns jsonb
language plpgsql security definer set search_path = ''
as $function$
declare
  v_empresa uuid;
  v_produto public.bar_produtos%rowtype;
  v_nome text;
  v_pedidos bigint;
  v_escolhas bigint;
  v_dependencias bigint;
begin
  if auth.uid() is null then
    raise exception 'Sessão expirada. Faça login novamente.' using errcode = '28000';
  end if;
  v_empresa := private.exigir_empresa_ativa();
  if not private.empresa_tem_modulo('bar') or not private.perm('bar_configurar') then
    raise exception 'Você não tem permissão para configurar produtos do Bar.' using errcode = '42501';
  end if;

  select bp.* into v_produto from public.bar_produtos bp
   where bp.id = p_id and bp.empresa_id = v_empresa and bp.tipo = 'composto'
   for update;
  if not found then
    raise exception 'Produto composto não encontrado nesta empresa.' using errcode = 'P0002';
  end if;
  select pr.nome into v_nome from public.produtos pr
   where pr.id = v_produto.produto_id and pr.empresa_id = v_empresa;
  if not found then raise exception 'Produto do catálogo não encontrado.'; end if;

  select count(*) into v_pedidos from public.bar_pedidos_itens i
   where i.empresa_id = v_empresa and i.bar_produto_id = p_id;
  select count(*) into v_escolhas from public.bar_pedidos_itens_escolhas e
   join public.bar_produto_grupos g on g.id = e.grupo_id and g.empresa_id = e.empresa_id
   where e.empresa_id = v_empresa and g.bar_produto_id = p_id;
  select
    (select count(*) from public.bar_produtos_componentes c
      where c.empresa_id = v_empresa and c.componente_produto_id = v_produto.produto_id and c.bar_produto_id <> p_id)
    + (select count(*) from public.bar_produto_grupo_opcoes o
       join public.bar_produto_grupos g on g.id = o.grupo_id and g.empresa_id = o.empresa_id
      where o.empresa_id = v_empresa and o.produto_id = v_produto.produto_id and g.bar_produto_id <> p_id)
    into v_dependencias;

  if p_confirmar is true then
    if p_nome_confirmado is distinct from v_nome then
      raise exception 'Confirme a exclusão com o nome atual do produto. Abra a confirmação novamente.';
    end if;
    update public.bar_produtos set ativo_cardapio = false
     where id = p_id and empresa_id = v_empresa and ativo_cardapio = true;
    v_produto.ativo_cardapio := false;
  end if;
  return jsonb_build_object(
    'id',p_id,'empresa_id',v_empresa,'produto_id',v_produto.produto_id,'nome',v_nome,
    'ativo_cardapio',v_produto.ativo_cardapio,'estrategia','desativacao',
    'pedidos_itens',v_pedidos,'escolhas_historicas',v_escolhas,'dependencias',v_dependencias
  );
end;
$function$;

create or replace function public.bar_produto_composto_excluir(
  p_id uuid,
  p_confirmar boolean default false,
  p_nome_confirmado text default null
) returns jsonb
language sql security invoker set search_path = ''
as $function$
  select private.bar_produto_composto_excluir(p_id,p_confirmar,p_nome_confirmado);
$function$;

revoke all on function private.bar_produto_composto_excluir(uuid,boolean,text) from public, anon;
revoke all on function public.bar_produto_composto_excluir(uuid,boolean,text) from public, anon;
grant execute on function private.bar_produto_composto_excluir(uuid,boolean,text) to authenticated;
grant execute on function public.bar_produto_composto_excluir(uuid,boolean,text) to authenticated;


