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
end $function$;
