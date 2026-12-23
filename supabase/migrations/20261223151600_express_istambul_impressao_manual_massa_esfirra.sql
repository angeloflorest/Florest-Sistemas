-- Istambul Express: os comprovantes não fiscais são opcionais.
-- A massa preparada é um insumo por unidade, compartilhado pelos 11 sabores e pelo combo.
DO $migration$
DECLARE
 loja constant uuid := '370aaa34-ba87-4039-9b65-1998998019a0';
 massa constant uuid := '6e3ef7c1-4b49-4ad1-9d90-5c261fd349be';
 sabores constant uuid[] := ARRAY['c1c99831-150b-45a7-b599-2d751a79028c', 'a9ee92b4-14c2-413b-ba86-3df347684838', '6b7de91d-6d21-41ea-bdd8-06bc97e37b8d', 'b665c8ed-5adf-4b3a-9332-807b25d19528', 'a9497575-bffe-45d7-89fc-8ee6b8e861f0', '4e72051f-c2e7-4f9e-ac58-55efdd463501', '5d6db104-2ab9-4fe8-8fd0-30cd576fdcfb', 'bd876401-4e49-4ee2-97ae-be889ef37cb0', '3bb7645a-c10f-4ece-b3e7-4dffee283b1d', 'd1552079-4838-42da-b353-f93a184211c1', 'f6ef1fcf-66d9-43eb-8485-b13c03c9c41c']::uuid[];
 ingrediente constant jsonb := jsonb_build_object('produto_id',massa,'consumo',1,'minimo',1,'maximo',1,'padrao',1);
 definition text;
 total integer;
BEGIN
 IF EXISTS(SELECT FROM public.produtos WHERE empresa_id=loja AND lower(trim(nome))='esfirra') THEN RAISE EXCEPTION 'Já existe o cadastro Esfirra.'; END IF;
 PERFORM 1 FROM private.express_produtos WHERE empresa_id=loja AND produto_id=ANY(sabores) FOR UPDATE;
 SELECT count(*) INTO total FROM private.express_produtos c JOIN public.produtos p ON p.empresa_id=c.empresa_id AND p.id=c.produto_id WHERE c.empresa_id=loja AND c.produto_id=ANY(sabores) AND p.ativo AND p.unidade_comercial='UN' AND NOT p.venda_granel AND c.ativo AND c.tipo='simples' AND c.componentes='[]'::jsonb;
 IF total<>cardinality(sabores) THEN RAISE EXCEPTION 'Os cadastros dos sabores mudaram; revisar as fichas antes de aplicar.'; END IF;
 IF NOT EXISTS(SELECT FROM private.express_produtos c WHERE c.empresa_id=loja AND c.produto_id='ed5da815-570e-438e-bb33-4b18d2c602d1' AND c.tipo='combo' AND c.quantidade_combo=10 AND jsonb_array_length(c.componentes)=7 AND NOT EXISTS(SELECT FROM jsonb_array_elements(c.componentes) a WHERE NOT ((a->>'produto_id')::uuid=ANY(sabores)) OR (a->>'consumo')::numeric IS DISTINCT FROM 1)) THEN RAISE EXCEPTION 'O combo de esfirras mudou; revisar antes de aplicar.'; END IF;
 INSERT INTO public.produtos (id,empresa_id,nome,unidade_comercial,preco_venda,quantidade_estoque,categoria) VALUES (massa,loja,'Esfirra','UN',0,0,'Ingredientes');
 INSERT INTO private.express_produtos (empresa_id,produto_id,tipo,quantidade_combo,componentes,acrescimos,ativo) VALUES (loja,massa,'simples',1,'[]','[]',false);
 UPDATE private.express_produtos SET tipo='prato', componentes=jsonb_build_array(ingrediente), versao=versao+1 WHERE empresa_id=loja AND produto_id=ANY(sabores);
 -- O finalizador converte o consumo de um sabor que vier de um combo ou carrinho antigo para o insumo.
 -- Somente baixas novas são afetadas; estorno usa exatamente as baixas originais.
  SELECT pg_get_functiondef('private.express_operar(uuid,text,jsonb)'::regprocedure) INTO definition;
  IF length(definition)-length(replace(definition,$alteracao$ IF p_acao='imprimir' THEN
  lim:=$alteracao$,''))<>length($alteracao$ IF p_acao='imprimir' THEN
  lim:=$alteracao$) THEN RAISE EXCEPTION 'Definição Express inesperada: 1.'; END IF;
  EXECUTE replace(definition,$alteracao$ IF p_acao='imprimir' THEN
  lim:=$alteracao$,$alteracao$ IF p_acao='imprimir' THEN
  IF p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND p_dados->'impressao_manual' IS DISTINCT FROM 'true'::jsonb THEN
   RAISE EXCEPTION 'Na Istambul, atualize o Express e escolha Imprimir as duas vias.';
  END IF;
  lim:=$alteracao$);

  SELECT pg_get_functiondef('private.express_finalizar(uuid,jsonb)'::regprocedure) INTO definition;
  IF length(definition)-length(replace(definition,$alteracao$FOR r IN SELECT (b->>'produto_id')::uuid produto_id,sum$alteracao$,''))<>length($alteracao$FOR r IN SELECT (b->>'produto_id')::uuid produto_id,sum$alteracao$) THEN RAISE EXCEPTION 'Definição Express inesperada: 2.'; END IF;
  EXECUTE replace(definition,$alteracao$FOR r IN SELECT (b->>'produto_id')::uuid produto_id,sum$alteracao$,$alteracao$FOR r IN SELECT CASE WHEN p_empresa='370aaa34-ba87-4039-9b65-1998998019a0'::uuid AND (b->>'produto_id')::uuid IN ('c1c99831-150b-45a7-b599-2d751a79028c', 'a9ee92b4-14c2-413b-ba86-3df347684838', '6b7de91d-6d21-41ea-bdd8-06bc97e37b8d', 'b665c8ed-5adf-4b3a-9332-807b25d19528', 'a9497575-bffe-45d7-89fc-8ee6b8e861f0', '4e72051f-c2e7-4f9e-ac58-55efdd463501', '5d6db104-2ab9-4fe8-8fd0-30cd576fdcfb', 'bd876401-4e49-4ee2-97ae-be889ef37cb0', '3bb7645a-c10f-4ece-b3e7-4dffee283b1d', 'd1552079-4838-42da-b353-f93a184211c1', 'f6ef1fcf-66d9-43eb-8485-b13c03c9c41c') THEN '6e3ef7c1-4b49-4ad1-9d90-5c261fd349be'::uuid ELSE (b->>'produto_id')::uuid END produto_id,sum$alteracao$);

  SELECT pg_get_functiondef('private.express_item(uuid,jsonb)'::regprocedure) INTO definition;
  IF length(definition)-length(replace(definition,$alteracao$    linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',ap.nome,'quantidade',n,'tipo','componente'));$alteracao$,''))<>length($alteracao$    linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',ap.nome,'quantidade',n,'tipo','componente'));$alteracao$) THEN RAISE EXCEPTION 'Definição Express inesperada: 3.'; END IF;
  EXECUTE replace(definition,$alteracao$    linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',ap.nome,'quantidade',n,'tipo','componente'));$alteracao$,$alteracao$    IF p_empresa<>'370aaa34-ba87-4039-9b65-1998998019a0'::uuid OR pid<>'6e3ef7c1-4b49-4ad1-9d90-5c261fd349be'::uuid THEN
     linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',ap.nome,'quantidade',n,'tipo','componente'));
    END IF;$alteracao$);
END $migration$;
