set local lock_timeout='5s';
alter table public.notas_entrada drop constraint notas_entrada_origem_campos_check,
  add constraint notas_entrada_origem_campos_check check (
    (origem = 'xml' and fornecedor_id is not null and chave_acesso is not null
      and forma_pagamento is not null and fornecedor_manual_nome is null)
    or
    (origem = 'manual' and chave_acesso is null and forma_pagamento is null
      and xml_conteudo is null and data_emissao is null and serie is null
      and valor_total >= 0 and valor_produtos = valor_total and valor_desconto = 0
      and valor_frete = 0 and valor_outras_despesas = 0
      and (fornecedor_manual_nome is null or length(fornecedor_manual_nome) between 1 and 160))
  );

-- Entrada nova e título são atômicos. Para uma entrada existente p_entrada é null.
create function private.entrada_manual_titulo(p_empresa uuid,p_id uuid,p_entrada jsonb,p_financeiro jsonb)
returns uuid language plpgsql security definer set search_path='' as $$
declare
  e uuid := private.exigir_empresa_ativa();
  n public.notas_entrada%rowtype;
  valor_compra numeric := (p_financeiro->>'valor')::numeric;
  vence date := (p_financeiro->>'vencimento')::date;
  origem_cp text := p_financeiro->>'origem';
  lote uuid := gen_random_uuid();
  resumo text;
begin
  if auth.uid() is null or e is distinct from p_empresa or
    (private.perm('notas_entrada') and private.perm('financeiro')) is not true then
    raise exception 'Necessário acesso a Notas de Entrada e Financeiro.' using errcode='42501';
  end if;
  if private.empresa_tem_modulo('express') then
    origem_cp := 'EXPRESS';
  elsif origem_cp is null or not (origem_cp='PDV'
      or (origem_cp='BAR' and coalesce(private.empresa_tem_modulo('bar'),false))
      or (origem_cp='GASTRONOMIA' and coalesce(private.empresa_tem_modulo('gastronomia'),false))) then
    raise exception 'Escolha uma origem financeira disponível.';
  end if;
  if p_entrada is not null then
    perform private.notas_entrada_manual_confirmar(e,p_id,p_entrada);
  end if;
  select * into n from public.notas_entrada where empresa_id=e and id=p_id
    and origem='manual' and status='confirmada' for update;
  if not found then raise exception 'Entrada manual confirmada não encontrada.'; end if;
  if n.valor_total>0 or exists(select from public.despesas where empresa_id=e and nota_entrada_id=p_id) then
    if n.valor_total=valor_compra and exists(select from public.despesas where empresa_id=e and nota_entrada_id=p_id
      and valor=valor_compra and vencimento=vence and origem_caixa=origem_cp and cp_tipo='unica') then
      return p_id;
    end if;
    raise exception 'Entrada já vinculada. Confira Contas a Pagar.';
  end if;
  select min(descricao) into resumo from public.notas_entrada_itens where empresa_id=e and nota_entrada_id=p_id;
  perform public.contas_pagar_criar(jsonb_build_object(
    'descricao',left(concat_ws(' · ','Compra manual',n.numero,n.fornecedor_manual_nome,resumo),200),
    'tipo','unica','quantidade',1,'vencimento',vence,'valor',valor_compra,'origem',origem_cp,
    'observacoes','Entrada manual '||p_id),lote);
  update public.despesas set nota_entrada_id=p_id, fornecedor_id=n.fornecedor_id,categoria='Compra de mercadorias'
    where empresa_id=e and cp_lote=lote and status='pendente';
  if not found then raise exception 'Falha ao vincular título.'; end if;
  update public.notas_entrada set valor_total=valor_compra,valor_produtos=valor_compra where empresa_id=e and id=p_id;
  return p_id;
end;
$$;
create function public.entrada_manual_titulo(p_empresa uuid,p_id uuid,p_entrada jsonb,p_financeiro jsonb)
returns uuid language sql security invoker set search_path='' as $$
 select private.entrada_manual_titulo(p_empresa,p_id,p_entrada,p_financeiro);
$$;
revoke all on function private.entrada_manual_titulo(uuid,uuid,jsonb,jsonb),public.entrada_manual_titulo(uuid,uuid,jsonb,jsonb) from public,anon;
grant execute on function private.entrada_manual_titulo(uuid,uuid,jsonb,jsonb),public.entrada_manual_titulo(uuid,uuid,jsonb,jsonb) to authenticated;
