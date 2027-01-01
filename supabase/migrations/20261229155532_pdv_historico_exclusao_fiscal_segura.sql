-- Cancelar venda é estorno lógico: preserva a venda e os documentos fiscais.
create or replace function private.pdv_historico_fiscal_cancelavel(p_empresa uuid,p_venda uuid)
returns boolean language sql stable security definer set search_path='' as $$
 select not exists (
   select 1 from public.documentos_fiscais d
   where d.empresa_id=p_empresa and d.venda_id=p_venda and (
     (d.tipo_documento='nfce' and d.status='nao_emitida'
      and d.numero is null and d.chave_acesso is null and d.protocolo is null
      and d.id_dfe is null and d.provedor_id is null
      and (d.retorno_provedor is null or d.retorno_provedor='{}'::jsonb)
      and not exists(select 1 from private.nfce_direta_documentos n where n.empresa_id=p_empresa and n.documento_id=d.id))
     or
     (d.tipo_documento='nfce' and d.status='cancelada'
      and private.fiscal_chave_valida(d.chave_acesso)
      and d.protocolo ~ '^[0-9]{15}([0-9]{2})?$'
      and coalesce(d.retorno_provedor#>>'{emissao_tentativa,situacao}','') not in ('enviando','desconhecida','denegada')
      and (coalesce(d.retorno_provedor->>'motor','')<>'conector_supabase'
       or exists(select 1 from private.nfce_direta_documentos n where n.empresa_id=p_empresa and n.documento_id=d.id and n.situacao='cancelada' and not n.cancelamento_pendente)))
   ) is not true
 );
$$;
revoke all on function private.pdv_historico_fiscal_cancelavel(uuid,uuid) from public,anon,authenticated;

CREATE OR REPLACE FUNCTION public.pdv_historico_alterar(p_venda uuid, p_itens jsonb, p_pagamentos jsonb, p_cliente uuid, p_excluir boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; c public.caixas; x record; oldrow record; n_total numeric:=0; n_pago numeric:=0; n_forma text; n_distinct integer; antes jsonb; depois jsonb;
begin
 if not private.perm('pdv') then raise exception 'Sem permissão' using errcode='42501'; end if;
 if p_excluir then perform 1 from public.documentos_fiscais d where d.empresa_id=e and d.venda_id=p_venda order by d.id for update; end if;
 select * into v from public.vendas where id=p_venda and empresa_id=e and tipo is null for update;
 if not found then raise exception 'Venda do PDV não encontrada'; end if;
 select * into c from public.caixas where id=v.caixa_id and empresa_id=e and tipo_caixa='PDV' for share;
 if c.id is null or c.status<>'aberto' or v.cancelada_em is not null then raise exception 'Venda não pode ser alterada: caixa fechado, inexistente ou venda cancelada'; end if;
 if p_excluir then
   if not private.pdv_historico_fiscal_cancelavel(e,v.id) then raise exception 'Cancele e concilie o cupom fiscal antes de cancelar esta venda.'; end if;
 else
   if exists(select 1 from public.documentos_fiscais d where d.empresa_id=e and d.venda_id=v.id and (d.status is distinct from 'cancelado' or d.chave_acesso is not null)) then raise exception 'Venda com documento fiscal não pode ser alterada'; end if;
 end if;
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
 update public.vendas set cancelada_em=now(),cancelada_por=auth.uid(),motivo_cancelamento='Cancelamento pelo Histórico do PDV' where empresa_id=e and id=v.id;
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
end $function$;

CREATE OR REPLACE FUNCTION public.pdv_historico_detalhar(p_venda uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); v public.vendas; c public.caixas; editavel boolean; cancelavel boolean;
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
 cancelavel:=v.cancelada_em is null and c.status='aberto' and c.tipo_caixa='PDV'
 and v.pdv_prazo_chave is null
 and private.pdv_historico_fiscal_cancelavel(e,v.id)
 and not exists(select 1 from public.contas_receber cr where cr.empresa_id=e and cr.venda_id=v.id)
 and not exists(select 1 from public.itens_venda i where i.empresa_id=e and i.venda_id=v.id and i.pacote_cliente_id is not null)
 and not exists(select 1 from private.taxas_pagamentos tp where tp.empresa_id=e and tp.venda_id=v.id);
 return jsonb_build_object('venda',to_jsonb(v)||jsonb_build_object('origem',case when v.pdv_movel_caixa_id is null then 'PDV Principal' else 'PDV Móvel' end,'caixa_numero',(select numero from public.pdv_movel_caixas where id=v.pdv_movel_caixa_id and empresa_id=e),'operador_nome',(select nome from public.perfis where id=v.criado_por and empresa_id=e)),'editavel',editavel,'cancelavel',cancelavel,
 'cliente_nome',(select nome from public.clientes where id=v.cliente_id and empresa_id=e),
 'itens',(select coalesce(jsonb_agg(to_jsonb(i)||jsonb_build_object('nome',p.nome) order by i.id),'[]'::jsonb) from public.itens_venda i join public.produtos p on p.id=i.produto_id and p.empresa_id=e where i.empresa_id=e and i.venda_id=v.id),
 'pagamentos',(select coalesce(jsonb_agg(to_jsonb(pa) order by pa.ordem),'[]'::jsonb) from public.vendas_pagamentos pa where pa.empresa_id=e and pa.venda_id=v.id));
end $function$;

