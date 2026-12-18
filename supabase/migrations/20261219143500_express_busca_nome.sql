do $mig$
declare def text; begin
select pg_get_functiondef(oid) into strict def from pg_proc where oid='public.express_rpc(text,jsonb,uuid)'::regprocedure and md5(prosrc)='e84360295076808b53753ebcb86b1d49';
if strpos(def,$src$ IF p_acao='catalogo' THEN$src$)=0 then raise exception 'Rever Express';end if;
execute replace(def,$src$ IF p_acao='catalogo' THEN$src$,$src$ IF p_acao='catalogo' AND p_dados->>'modo'='rapido' THEN
  WITH filtro AS (
   SELECT trim(regexp_replace(replace(replace(translate(lower(termo),'áàâãäéèêëíìîïóòôõöúùûüç','aaaaaeeeeiiiiooooouuuuc'),'esfiha','esfirra'),'esfira','esfirra'),'[^a-z0-9]+',' ','g')) AS texto
  ), itens AS (
   SELECT p.id,p.nome,p.unidade_comercial,p.preco_venda,p.quantidade_estoque,
    coalesce(c.tipo,'simples') tipo,coalesce(c.versao,0) versao,coalesce(c.ativo,true) express_ativo,c.quantidade_combo,
    trim(regexp_replace(replace(replace(translate(lower(p.nome),'áàâãäéèêëíìîïóòôõöúùûüç','aaaaaeeeeiiiiooooouuuuc'),'esfiha','esfirra'),'esfira','esfirra'),'[^a-z0-9]+',' ','g')) chave
   FROM public.produtos p LEFT JOIN private.express_produtos c ON c.empresa_id=p.empresa_id AND c.produto_id=p.id
   WHERE p.empresa_id=e AND p.ativo AND (coalesce(c.ativo,true) OR coalesce((p_dados->>'inativos')::boolean,false))
  ), achados AS (
   SELECT i.*,CASE WHEN texto='' THEN 6 
    WHEN chave=texto THEN 2 WHEN starts_with(chave,texto) THEN 3
    WHEN strpos(' '||chave,' '||texto)>0 THEN 4 ELSE 5 END prioridade
   FROM itens i CROSS JOIN filtro
   WHERE trim(termo)='' OR texto<>'' AND NOT EXISTS(SELECT FROM unnest(string_to_array(texto,' ')) w
      WHERE CASE WHEN length(w)<=2 THEN strpos(' '||chave,' '||w)=0 ELSE strpos(chave,w)=0 END)
  )
  SELECT jsonb_build_object('itens',coalesce(jsonb_agg(to_jsonb(x)-'chave'-'gtin'-'prioridade' ORDER BY prioridade,nome,id),'[]'::jsonb),'categorias','[]'::jsonb)
  INTO res FROM (SELECT * FROM achados ORDER BY prioridade,nome,id LIMIT 25 OFFSET offset_n) x;
  RETURN res;
 END IF;
 IF p_acao='catalogo' THEN$src$);
end $mig$;