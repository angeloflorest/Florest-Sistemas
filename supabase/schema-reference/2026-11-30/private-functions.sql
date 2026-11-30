-- private.admin_listar_rotisseria_modulos()
CREATE OR REPLACE FUNCTION private.admin_listar_rotisseria_modulos()
 RETURNS TABLE(empresa_id uuid, ativo boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF NOT public.florest_eh_admin() THEN RAISE EXCEPTION 'Acesso negado.' USING errcode='42501'; END IF;
 RETURN QUERY SELECT m.empresa_id,m.ativo FROM public.empresa_modulos m WHERE m.modulo='rotisseria';
END $function$

-- private.admin_validar_cadastro_documental(d jsonb)
CREATE OR REPLACE FUNCTION private.admin_validar_cadastro_documental(d jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE k text;v jsonb;keys text[]:=ARRAY['razao_social','cnpj','logradouro','numero','complemento','bairro','cidade','uf','cep','representante','cpf_representante','email_boleto','telefone','telefone_alternativo','inicio','primeiro_vencimento','dia_vencimento'];
BEGIN
 IF d IS NULL OR jsonb_typeof(d)<>'object' THEN RAISE EXCEPTION 'Dados documentais inválidos.';END IF;
 FOR k,v IN SELECT * FROM jsonb_each(d) LOOP
  IF NOT k=ANY(keys) OR jsonb_typeof(v)<>'string' OR length(v#>>'{}')>320 THEN RAISE EXCEPTION 'Campo documental inválido: %',k;END IF;
 END LOOP;
 IF coalesce(d->>'cnpj','')<>'' AND (d->>'cnpj')!~'^[0-9]{14}$' THEN RAISE EXCEPTION 'Informe CNPJ com 14 dígitos.';END IF;
 IF coalesce(d->>'cpf_representante','')<>'' AND (d->>'cpf_representante')!~'^[0-9]{11}$' THEN RAISE EXCEPTION 'Informe CPF com 11 dígitos.';END IF;
 IF coalesce(d->>'cep','')<>'' AND (d->>'cep')!~'^[0-9]{8}$' THEN RAISE EXCEPTION 'Informe CEP com 8 dígitos.';END IF;
 IF coalesce(d->>'uf','')<>'' AND (d->>'uf')!~'^[A-Z]{2}$' THEN RAISE EXCEPTION 'Informe UF com duas letras.';END IF;
 IF coalesce(d->>'dia_vencimento','')<>'' THEN
  IF (d->>'dia_vencimento')!~'^[0-9]{1,2}$' THEN RAISE EXCEPTION 'Dia de vencimento inválido.';END IF;
  IF (d->>'dia_vencimento')::int NOT BETWEEN 1 AND 31 THEN RAISE EXCEPTION 'Informe vencimento entre 1 e 31.';END IF;
 END IF;
 FOREACH k IN ARRAY ARRAY['inicio','primeiro_vencimento'] LOOP
  IF coalesce(d->>k,'')<>'' THEN
   IF (d->>k)!~'^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'Data inválida.';END IF;
   PERFORM (d->>k)::date;
  END IF;
 END LOOP;
 RETURN d;
END $function$

-- private.agendamento_valida_pacote()
CREATE OR REPLACE FUNCTION private.agendamento_valida_pacote()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
declare
  v_pacote public.pacotes_clientes%rowtype;
begin
  if new.pacote_cliente_id is not null then
    select * into v_pacote from public.pacotes_clientes pc
     where pc.id = new.pacote_cliente_id and pc.empresa_id = new.empresa_id;
    if not found then
      raise exception 'O pacote informado não existe nesta empresa.' using errcode = '23514';
    end if;
    if v_pacote.cliente_id <> new.cliente_id then
      raise exception 'O pacote informado pertence a outro cliente.' using errcode = '23514';
    end if;
    if v_pacote.pet_id is null or v_pacote.pet_id <> new.pet_id then
      raise exception 'O pacote informado não está vinculado a este pet.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$

-- private.bar_cardapio_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.bar_cardapio_admin(p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid;c private.bar_cardapio_config;r private.bar_cardapio_pedidos;v jsonb;com uuid;linhas jsonb;res record;
BEGIN
 e:=private.bar_historico_exigir(CASE WHEN p_acao IN ('config','salvar_config','produto') THEN 'bar_configurar' WHEN p_acao='finalizar' OR (p_acao='listar' AND private.perm('bar_caixa')) THEN 'bar_caixa' ELSE 'bar_pedidos' END);
 IF p_acao IN ('config','salvar_config','produto') THEN
  INSERT INTO private.bar_cardapio_config(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
  IF p_acao='salvar_config' THEN
   UPDATE private.bar_cardapio_config SET ativo=coalesce((p_dados->>'ativo')::boolean,false),titulo=btrim(coalesce(p_dados->>'titulo','')),descricao=btrim(coalesce(p_dados->>'descricao','')),cor=p_dados->>'cor',fundo=p_dados->>'fundo',layout=p_dados->>'layout' WHERE empresa_id=e;
  ELSIF p_acao='produto' THEN
   IF NOT EXISTS(SELECT 1 FROM public.bar_produtos WHERE id=(p_dados->>'id')::uuid AND empresa_id=e) THEN RAISE EXCEPTION 'Produto não encontrado.';END IF;
   INSERT INTO private.bar_cardapio_produtos(empresa_id,bar_produto_id,disponivel,descricao,categoria,foto) VALUES(e,(p_dados->>'id')::uuid,coalesce((p_dados->>'disponivel')::boolean,false),coalesce(p_dados->>'descricao',''),coalesce(p_dados->>'categoria',''),coalesce(p_dados->>'foto',''))
   ON CONFLICT(empresa_id,bar_produto_id) DO UPDATE SET disponivel=excluded.disponivel,descricao=excluded.descricao,categoria=excluded.categoria,foto=excluded.foto;
  END IF;
  SELECT * INTO c FROM private.bar_cardapio_config WHERE empresa_id=e;
  RETURN to_jsonb(c)-'empresa_id'-'ultimo_numero'||jsonb_build_object('produtos',private.bar_cardapio_catalogo(e,coalesce((p_dados->>'pagina')::int,0),coalesce(p_dados->>'busca',''),true));
 END IF;
 IF p_acao='listar' THEN
  RETURN jsonb_build_object('pedidos',coalesce((SELECT jsonb_agg(to_jsonb(x)-'segredo'-'chave'-'empresa_id') FROM (
   SELECT p.* FROM private.bar_cardapio_pedidos p WHERE p.empresa_id=e AND
   CASE WHEN coalesce((p_dados->>'historico')::boolean,false) THEN p.estado IN ('finalizado','cancelado') ELSE p.estado NOT IN ('finalizado','cancelado') END
   ORDER BY p.criado_em DESC LIMIT 51 OFFSET greatest(0,coalesce((p_dados->>'pagina')::int,0))*50)x),'[]'::jsonb));
 END IF;
 SELECT * INTO r FROM private.bar_cardapio_pedidos WHERE id=(p_dados->>'id')::uuid AND empresa_id=e FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não encontrado.';END IF;
 IF p_acao='aceitar' THEN
  IF r.estado='recebido' THEN
   v:=private.bar_cardapio_validar(e,r.itens);
   IF v->'itens' IS DISTINCT FROM r.itens THEN RAISE EXCEPTION 'O cadastro dos produtos mudou. Confira o pedido antes de aceitar.';END IF;
   INSERT INTO public.bar_comandas(empresa_id,mesa_id,criado_por) VALUES(e,NULL,auth.uid()) RETURNING id INTO com;
   UPDATE private.bar_cardapio_pedidos SET comanda_id=com WHERE id=r.id;
   SELECT jsonb_agg(jsonb_build_object('bar_produto_id',x->'bar_produto_id','quantidade',x->'quantidade','observacao',concat_ws(E'\n','Pedido '||r.numero||' · '||(r.dados->>'nome'),upper(r.dados->>'modalidade')||' · '||(r.dados->>'telefone'),'Endereço: '||(r.dados->>'endereco'),nullif(r.dados->>'observacao',''),nullif(x->>'observacao','')),'escolhas',x->'escolhas')) INTO linhas FROM jsonb_array_elements(r.itens)x;
   PERFORM public.bar_pedido_enviar(com,linhas,r.chave);
   UPDATE private.bar_cardapio_pedidos SET estado='preparando',atualizado_em=now() WHERE id=r.id;
  ELSIF r.estado IN ('cancelado','finalizado') THEN RAISE EXCEPTION 'Este pedido já foi encerrado.';
  END IF;
 ELSIF p_acao='estado' THEN
  IF NOT ((r.estado='preparando' AND p_dados->>'estado'='pronto') OR (r.estado='pronto' AND p_dados->>'estado'='saiu' AND r.dados->>'modalidade'='entrega')) THEN RAISE EXCEPTION 'Transição inválida. Atualize a lista.';END IF;
  UPDATE private.bar_cardapio_pedidos SET estado=p_dados->>'estado',atualizado_em=now() WHERE id=r.id;
 ELSIF p_acao='cancelar' THEN
  IF r.estado<>'recebido' THEN RAISE EXCEPTION 'Só pedidos ainda não aceitos podem ser recusados nesta tela.';END IF;
  UPDATE private.bar_cardapio_pedidos SET estado='cancelado',atualizado_em=now() WHERE id=r.id;
 ELSIF p_acao='finalizar' THEN
  IF r.estado='finalizado' THEN
   RETURN (SELECT jsonb_build_object('venda_id',b.venda_id,'numero_venda',v.numero_venda,'repetido',true) FROM public.bar_comandas b JOIN public.vendas v ON v.id=b.venda_id AND v.empresa_id=e WHERE b.id=r.comanda_id AND b.empresa_id=e);
  END IF;
  IF r.comanda_id IS NULL OR r.estado='cancelado' THEN RAISE EXCEPTION 'Aceite o pedido antes de finalizar.';END IF;
  IF (p_dados->>'total')::numeric IS DISTINCT FROM r.total THEN RAISE EXCEPTION 'Confira o total do pedido.';END IF;
  IF coalesce(p_dados->>'forma','') NOT IN ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito') THEN RAISE EXCEPTION 'Selecione a forma de pagamento.';END IF;
  v:=coalesce(p_dados->'formas',jsonb_build_array(jsonb_build_object('forma_pagamento',p_dados->>'forma','valor',r.total)));
  IF jsonb_typeof(v)<>'array' OR jsonb_array_length(v)<>1 OR v->0->>'forma_pagamento' IS DISTINCT FROM p_dados->>'forma' OR (v->0->>'valor')::numeric IS DISTINCT FROM r.total THEN RAISE EXCEPTION 'Pagamento incompatível com o total do pedido.';END IF;
  SELECT * INTO res FROM private.bar_cardapio_pagar_valor(r.comanda_id,r.total,v,r.chave,NULL,NULL,NULL);
  IF NOT res.mesa_liberada OR res.venda_id IS NULL THEN RAISE EXCEPTION 'Pedido não quitado. Confira o recebimento.';END IF;
  UPDATE private.bar_cardapio_pedidos SET estado='finalizado',atualizado_em=now() WHERE id=r.id;
  RETURN jsonb_build_object('venda_id',res.venda_id,'numero_venda',res.numero_venda);
 ELSE RAISE EXCEPTION 'Operação inválida.';END IF;
 RETURN jsonb_build_object('ok',true);
END $function$

-- private.bar_cardapio_catalogo(e uuid, pagina integer, busca text, administrativo boolean)
CREATE OR REPLACE FUNCTION private.bar_cardapio_catalogo(e uuid, pagina integer DEFAULT 0, busca text DEFAULT ''::text, administrativo boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT coalesce(jsonb_agg(x.item ORDER BY x.nome,x.id),'[]'::jsonb) FROM (
 SELECT p.nome,b.id,jsonb_build_object('id',b.id,'nome',p.nome,'preco',round(p.preco_venda,2),'unidade',coalesce(p.unidade_comercial,'UN'),
 'disponivel',coalesce(m.disponivel,false),'descricao',coalesce(m.descricao,''),'categoria',coalesce(m.categoria,''),'foto',coalesce(m.foto,''),
 'grupos',coalesce((SELECT jsonb_agg(jsonb_build_object('id',g.id,'nome',g.nome,'quantidade',g.quantidade_escolhas,'opcoes',
 (SELECT coalesce(jsonb_agg(jsonb_build_object('id',p2.id,'nome',p2.nome) ORDER BY o.ordem,p2.nome),'[]'::jsonb)
 FROM public.bar_produto_grupo_opcoes o JOIN public.produtos p2 ON p2.id=o.produto_id AND p2.empresa_id=e AND p2.ativo
 JOIN public.bar_produtos b2 ON b2.produto_id=p2.id AND b2.empresa_id=e AND b2.destino_operacional<>'sem_destino'
 WHERE o.grupo_id=g.id AND o.empresa_id=e)) ORDER BY g.ordem,g.id)
 FROM public.bar_produto_grupos g WHERE g.bar_produto_id=b.id AND g.empresa_id=e),'[]'::jsonb)) item
 FROM public.bar_produtos b JOIN public.produtos p ON p.id=b.produto_id AND p.empresa_id=e
 LEFT JOIN private.bar_cardapio_produtos m ON m.empresa_id=e AND m.bar_produto_id=b.id
 WHERE b.empresa_id=e AND p.ativo AND b.ativo_cardapio AND p.preco_venda>0
 AND (administrativo OR m.disponivel) AND p.nome ILIKE '%'||left(busca,80)||'%'
 ORDER BY p.nome,b.id LIMIT 21 OFFSET greatest(0,least(pagina,10000))*20
 ) x
$function$

-- private.bar_cardapio_pagar_valor(p_comanda_id uuid, p_valor numeric, p_formas jsonb, p_idempotencia uuid, p_desconto numeric, p_acrescimo numeric, p_taxa_servico numeric)
CREATE OR REPLACE FUNCTION private.bar_cardapio_pagar_valor(p_comanda_id uuid, p_valor numeric, p_formas jsonb, p_idempotencia uuid, p_desconto numeric DEFAULT NULL::numeric, p_acrescimo numeric DEFAULT NULL::numeric, p_taxa_servico numeric DEFAULT NULL::numeric)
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

  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  IF v_comanda.mesa_id IS NOT NULL OR NOT EXISTS(SELECT 1 FROM private.bar_cardapio_pedidos dp WHERE dp.empresa_id=v_empresa AND dp.comanda_id=p_comanda_id) THEN RAISE EXCEPTION 'Pedido digital não encontrado.';END IF;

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
    update public.bar_comandas bc set status='fechada',fechada_em=now() where bc.id=p_comanda_id and bc.empresa_id=v_empresa;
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

-- private.bar_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid, p_ip text)
CREATE OR REPLACE FUNCTION private.bar_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid, p_ip text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c private.bar_cardapio_config;r private.bar_cardapio_pedidos;v jsonb;num bigint;hits int;
BEGIN
 IF p_token !~ '^[a-f0-9]{64}$' OR p_ip !~ '^[a-f0-9]{64}$' OR p_acao NOT IN ('catalogo','confirmar','acompanhar') OR octet_length(p_dados::text)>55000 THEN RAISE EXCEPTION 'Solicitação inválida.';END IF;
 SELECT cfg.* INTO c FROM private.bar_cardapio_config cfg JOIN public.empresas e ON e.id=cfg.empresa_id AND e.status_conta='aprovado' AND NOT e.bloqueado
 JOIN public.empresa_modulos m ON m.empresa_id=e.id AND m.modulo='bar' AND m.ativo WHERE cfg.token=p_token;
 IF NOT FOUND THEN RAISE EXCEPTION 'Cardápio indisponível.';END IF;
 INSERT INTO private.bar_cardapio_limites AS l(empresa_id,ip,acao,minuto) VALUES(c.empresa_id,p_ip,p_acao,date_trunc('minute',now()))
 ON CONFLICT(empresa_id,ip,acao,minuto) DO UPDATE SET quantidade=l.quantidade+1 RETURNING quantidade INTO hits;
 IF hits>(CASE WHEN p_acao='confirmar' THEN 10 ELSE 90 END) THEN RAISE EXCEPTION 'Muitas solicitações. Aguarde um minuto.';END IF;
 DELETE FROM private.bar_cardapio_limites WHERE empresa_id=c.empresa_id AND minuto<now()-interval '2 hours';
 IF p_acao='acompanhar' THEN
  SELECT * INTO r FROM private.bar_cardapio_pedidos WHERE empresa_id=c.empresa_id AND chave=p_chave AND segredo=p_dados->>'segredo';
  IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não encontrado.';END IF;
  RETURN jsonb_build_object('numero',r.numero,'estado',r.estado,'total',r.total);
 END IF;
 IF p_acao='catalogo' THEN
  IF NOT c.ativo THEN RAISE EXCEPTION 'Pedidos pelo cardápio estão pausados.';END IF;
  RETURN jsonb_build_object('nome',coalesce(nullif(c.titulo,''),(SELECT nome FROM public.empresas WHERE id=c.empresa_id)),'descricao',c.descricao,'cor',c.cor,'fundo',c.fundo,'layout',c.layout,
  'produtos',private.bar_cardapio_catalogo(c.empresa_id,coalesce((p_dados->>'pagina')::int,0),coalesce(p_dados->>'busca','')));
 END IF;
 IF p_chave IS NULL THEN RAISE EXCEPTION 'Identificador do pedido obrigatório.';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(c.empresa_id::text||':bar:publico:'||p_chave,0));
 SELECT * INTO r FROM private.bar_cardapio_pedidos WHERE empresa_id=c.empresa_id AND chave=p_chave;
 IF FOUND THEN
  IF r.dados IS DISTINCT FROM (p_dados-'itens'-'total') THEN RAISE EXCEPTION 'Reenvio alterado.';END IF;
  -- Compara a solicitação original inteira para recuperar o mesmo pedido com segurança.
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(r.itens) WITH ORDINALITY x(item,n) FULL JOIN jsonb_array_elements(p_dados->'itens') WITH ORDINALITY y(item,n) USING(n)
   WHERE x.item->'bar_produto_id' IS DISTINCT FROM y.item->'bar_produto_id' OR x.item->'quantidade' IS DISTINCT FROM y.item->'quantidade' OR x.item->'preco' IS DISTINCT FROM y.item->'preco'
   OR coalesce(x.item->>'observacao','') IS DISTINCT FROM coalesce(y.item->>'observacao','') OR x.item->'escolhas' IS DISTINCT FROM coalesce(y.item->'escolhas','[]'::jsonb)) THEN RAISE EXCEPTION 'Reenvio alterado.';END IF;
  RETURN jsonb_build_object('numero',r.numero,'estado',r.estado,'total',r.total,'segredo',r.segredo,'repetido',true);
 END IF;
 IF NOT c.ativo THEN RAISE EXCEPTION 'Pedidos pelo cardápio estão pausados.';END IF;
 IF length(btrim(coalesce(p_dados->>'nome',''))) NOT BETWEEN 2 AND 100 OR regexp_replace(coalesce(p_dados->>'telefone',''),'[^0-9]','','g') !~ '^[1-9][0-9]{9,12}$' THEN RAISE EXCEPTION 'Informe nome e telefone com DDD.';END IF;
 IF coalesce(p_dados->>'modalidade','') NOT IN ('entrega','retirada') OR length(btrim(coalesce(p_dados->>'endereco',''))) NOT BETWEEN 5 AND 500 OR length(coalesce(p_dados->>'observacao',''))>500 THEN RAISE EXCEPTION 'Escolha entrega ou retirada e informe seu endereço completo.';END IF;
 v:=private.bar_cardapio_validar(c.empresa_id,p_dados->'itens');
 IF (p_dados->>'total')::numeric IS DISTINCT FROM (v->>'total')::numeric THEN RAISE EXCEPTION 'O total mudou. Confira seu pedido.';END IF;
 UPDATE private.bar_cardapio_config SET ultimo_numero=ultimo_numero+1 WHERE empresa_id=c.empresa_id RETURNING ultimo_numero INTO num;
 INSERT INTO private.bar_cardapio_pedidos(empresa_id,numero,chave,dados,itens,total) VALUES(c.empresa_id,num,p_chave,p_dados-'itens'-'total',v->'itens',(v->>'total')::numeric) RETURNING * INTO r;
 RETURN jsonb_build_object('numero',r.numero,'estado',r.estado,'total',r.total,'segredo',r.segredo);
END $function$

-- private.bar_cardapio_validar(e uuid, entrada jsonb)
CREATE OR REPLACE FUNCTION private.bar_cardapio_validar(e uuid, entrada jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i jsonb;b record;g record;es jsonb;linhas jsonb:='[]';q numeric;total numeric:=0;subtotal numeric;
BEGIN
 IF jsonb_typeof(entrada) IS DISTINCT FROM 'array' OR jsonb_array_length(entrada) NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'Escolha de 1 a 30 itens.';END IF;
 FOR i IN SELECT value FROM jsonb_array_elements(entrada) LOOP
  SELECT bp.*,p.nome,p.preco_venda,p.unidade_comercial INTO b FROM public.bar_produtos bp
  JOIN public.produtos p ON p.id=bp.produto_id AND p.empresa_id=e AND p.ativo
  JOIN private.bar_cardapio_produtos m ON m.empresa_id=e AND m.bar_produto_id=bp.id AND m.disponivel
  WHERE bp.id=(i->>'bar_produto_id')::uuid AND bp.empresa_id=e AND bp.ativo_cardapio AND p.preco_venda>0;
  IF NOT FOUND THEN RAISE EXCEPTION 'Produto indisponível neste cardápio. Atualize o pedido.';END IF;
  q:=(i->>'quantidade')::numeric;
  IF q IS NULL OR q::text IN ('NaN','Infinity','-Infinity') OR q NOT BETWEEN .0001 AND 99 OR q<>round(q,4)
  OR (upper(coalesce(b.unidade_comercial,'UN')) NOT IN ('KG','G','LT','L','M') AND q<>trunc(q)) THEN RAISE EXCEPTION 'Quantidade inválida.';END IF;
  IF length(coalesce(i->>'observacao',''))>300 OR (i->>'preco')::numeric IS DISTINCT FROM round(b.preco_venda,2) THEN RAISE EXCEPTION 'O preço mudou ou a observação é muito longa. Atualize o cardápio.';END IF;
  es:=coalesce(i->'escolhas','[]'::jsonb);
  IF jsonb_typeof(es)<>'array' OR jsonb_array_length(es)>50 THEN RAISE EXCEPTION 'Escolhas inválidas.';END IF;
  FOR g IN SELECT * FROM public.bar_produto_grupos WHERE empresa_id=e AND bar_produto_id=b.id LOOP
   IF (SELECT count(*) FROM jsonb_array_elements(es) x WHERE x->>'grupo_id'=g.id::text)<>g.quantidade_escolhas THEN RAISE EXCEPTION 'Confira as escolhas de %.',g.nome;END IF;
  END LOOP;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(es) x WHERE NOT EXISTS(
   SELECT 1 FROM public.bar_produto_grupos gr JOIN public.bar_produto_grupo_opcoes op ON op.grupo_id=gr.id AND op.empresa_id=e
   JOIN public.produtos p ON p.id=op.produto_id AND p.empresa_id=e AND p.ativo
   JOIN public.bar_produtos bp ON bp.produto_id=p.id AND bp.empresa_id=e AND bp.destino_operacional<>'sem_destino'
   WHERE gr.id=(x->>'grupo_id')::uuid AND gr.empresa_id=e AND gr.bar_produto_id=b.id AND op.produto_id=(x->>'produto_id')::uuid)) THEN RAISE EXCEPTION 'Escolha indisponível neste produto.';END IF;
  subtotal:=round(q*round(b.preco_venda,2),2);IF subtotal<=0 THEN RAISE EXCEPTION 'Quantidade muito pequena.';END IF;total:=total+q*round(b.preco_venda,2);
  linhas:=linhas||jsonb_build_array(jsonb_build_object('bar_produto_id',b.id,'nome',b.nome,'quantidade',q,'preco',round(b.preco_venda,2),'subtotal',subtotal,'observacao',coalesce(i->>'observacao',''),'escolhas',es,
   'escolhas_nomes',coalesce((SELECT jsonb_agg(p.nome) FROM jsonb_array_elements(es) x JOIN public.produtos p ON p.id=(x->>'produto_id')::uuid AND p.empresa_id=e),'[]'::jsonb)));
 END LOOP;
 total:=round(total,2);
 IF total<=0 OR total>999999 THEN RAISE EXCEPTION 'Total inválido.';END IF;
 RETURN jsonb_build_object('itens',linhas,'total',total);
END $function$

-- private.bar_comanda_finalizar_venda(p_comanda_id uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_comanda_finalizar_venda(p_comanda_id uuid, p_empresa uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_comanda    public.bar_comandas%rowtype;
  v_venda      uuid;
  v_numero     integer;
  v_item       record;
  v_item_venda bigint;
  v_saldo      record;
begin
 IF EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=p_empresa AND comanda_id=p_comanda_id AND ativa) THEN
 PERFORM private.bar_reabertura_guardar(p_comanda_id,p_empresa); RETURN private.bar_reabertura_sincronizar(p_comanda_id,p_empresa); END IF;
  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = p_empresa
     for update;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  -- REVISÃO 3 (016) preservada: pega-ou-cria a ÚNICA venda desta comanda.
  if v_comanda.venda_id is null then
    insert into public.contadores_venda as c (empresa_id, ultimo_numero)
    values (p_empresa, 1)
    on conflict (empresa_id) do update set ultimo_numero = c.ultimo_numero + 1
    returning c.ultimo_numero into v_numero;

    insert into public.vendas (empresa_id, numero_venda, cliente_id, forma_pagamento, total, tipo, criado_por)
    values (p_empresa, v_numero, null, 'dividido', 0, 'bar', auth.uid())
    returning id into v_venda;

    update public.bar_comandas set venda_id = v_venda where id = v_comanda.id and empresa_id = p_empresa;
  else
    v_venda := v_comanda.venda_id;
  end if;

  -- Faturamento (snapshot em itens_venda) de todo item não estornado ainda sem item_venda_id —
  -- nunca duplica um item já faturado por um pagamento estilo antigo anterior, ou por uma
  -- finalização anterior desta mesma comanda (reabertura por estorno seguida de nova quitação).
  for v_item in
    select bpi.id, bpi.produto_id, bpi.quantidade, bpi.preco_unitario
      from public.bar_pedidos_itens bpi
     where bpi.comanda_id = p_comanda_id and bpi.empresa_id = p_empresa
       and bpi.estornado = false and bpi.item_venda_id is null
     order by bpi.id
  loop
    insert into public.itens_venda (empresa_id, venda_id, produto_id, quantidade, preco_unitario)
    values (p_empresa, v_venda, v_item.produto_id, v_item.quantidade, v_item.preco_unitario)
    returning id into v_item_venda;

    update public.bar_pedidos_itens set item_venda_id = v_item_venda
     where id = v_item.id and empresa_id = p_empresa;
  end loop;

  -- Religa à venda todo pagamento desta comanda que ainda estivesse sem venda_id (pagamentos
  -- estilo novo, inclusive os já estornados antes desta quitação — mantém o histórico completo).
  update public.bar_pagamentos set venda_id = v_venda
   where comanda_id = p_comanda_id and empresa_id = p_empresa and venda_id is null;

  -- vendas.total = TOTAL FINAL da comanda no instante da quitação — igual, por construção
  -- (saldo = 0), ao total efetivamente pago, mesmo com pagamentos estilo antigo e novo
  -- misturados na mesma comanda.
  select * into v_saldo from private.bar_comanda_saldo_calcular(p_comanda_id, p_empresa);
  update public.vendas set total = v_saldo.total_final where id = v_venda and empresa_id = p_empresa;

  perform private.bar_venda_recalcular_forma_pagamento(v_venda, p_empresa);

  return v_venda;
end;
$function$

-- private.bar_comanda_saldo_calcular(p_comanda_id uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_comanda_saldo_calcular(p_comanda_id uuid, p_empresa uuid)
 RETURNS TABLE(total_itens_consumido numeric, itens_pendentes_subtotal numeric, itens_em_aberto integer, desconto numeric, acrescimo numeric, taxa_servico numeric, total_pago_estilo_antigo numeric, total_pago_estilo_novo numeric, total_pago numeric, total_final numeric, saldo numeric)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_comanda public.bar_comandas%rowtype;
begin
  select * into v_comanda from public.bar_comandas
   where id = p_comanda_id and empresa_id = p_empresa;
  if not found then
    raise exception 'Comanda não encontrada.';
  end if;

  -- Total consumido (informativo): TODOS os itens não estornados, pagos ou não, a preço cheio —
  -- é o número que a tela mostra como "TOTAL CONSUMIDO" bruto antes de qualquer ajuste.
  select coalesce(sum(bpi.quantidade * bpi.preco_unitario), 0)
    into total_itens_consumido
    from public.bar_pedidos_itens bpi
   where bpi.comanda_id = p_comanda_id and bpi.empresa_id = p_empresa
     and bpi.estornado = false;

  -- Itens ainda NÃO vinculados a nenhum pagamento estilo antigo — é sobre este subtotal que os
  -- ajustes de nível de comanda (desconto/acréscimo/taxa) e o pagamento monetário atuam.
  select coalesce(sum(bpi.quantidade * bpi.preco_unitario), 0), count(*)
    into itens_pendentes_subtotal, itens_em_aberto
    from public.bar_pedidos_itens bpi
   where bpi.comanda_id = p_comanda_id and bpi.empresa_id = p_empresa
     and bpi.estornado = false and bpi.pagamento_id is null;

  desconto := coalesce(v_comanda.desconto, 0);
  acrescimo := coalesce(v_comanda.acrescimo, 0);
  taxa_servico := coalesce(v_comanda.taxa_servico, 0);

  -- Pagamentos "estilo antigo" (016): têm ao menos um bar_pedidos_itens vinculado via
  -- pagamento_id. O valor deles já está definitivamente assentado (incluindo qualquer
  -- desconto/acréscimo/taxa daquele pagamento específico) e nunca é recalculado aqui — os itens
  -- que cobrem já saíram de itens_pendentes_subtotal acima.
  select coalesce(sum(bp.total), 0) into total_pago_estilo_antigo
    from public.bar_pagamentos bp
   where bp.comanda_id = p_comanda_id and bp.empresa_id = p_empresa
     and bp.estornado = false
     and exists (
       select 1 from public.bar_pedidos_itens bpi
        where bpi.pagamento_id = bp.id and bpi.empresa_id = p_empresa
     );

  -- Pagamentos "estilo novo" (018): lançamentos puramente monetários, nunca vinculados a item
  -- nenhum — é sobre eles que desconto/acréscimo/taxa (nível comanda) e o saldo em aberto atuam.
  select coalesce(sum(bp.total), 0) into total_pago_estilo_novo
    from public.bar_pagamentos bp
   where bp.comanda_id = p_comanda_id and bp.empresa_id = p_empresa
     and bp.estornado = false
     and not exists (
       select 1 from public.bar_pedidos_itens bpi
        where bpi.pagamento_id = bp.id and bpi.empresa_id = p_empresa
     );

  total_pago := round(total_pago_estilo_antigo + total_pago_estilo_novo, 2);

  -- TOTAL FINAL = o que já está definitivamente assentado (pagamentos estilo antigo, com seus
  -- próprios ajustes já embutidos) + o restante pendente, ajustado pelos ajustes de nível de
  -- comanda. Por construção, quando o saldo chega a zero, total_final == total_pago sempre —
  -- mesmo numa comanda que misturou os dois estilos.
  total_final := round(total_pago_estilo_antigo + itens_pendentes_subtotal - desconto + acrescimo + taxa_servico, 2);
  saldo := round(total_final - total_pago, 2);
  if saldo < 0 and saldo > -0.01 then
    saldo := 0;
  end if;

  total_itens_consumido := round(total_itens_consumido, 2);
  itens_pendentes_subtotal := round(itens_pendentes_subtotal, 2);
  total_pago_estilo_antigo := round(total_pago_estilo_antigo, 2);
  total_pago_estilo_novo := round(total_pago_estilo_novo, 2);
  return next;
end;
$function$

-- private.bar_encerrar_reaberturas_quitadas_ao_fechar_caixa()
CREATE OR REPLACE FUNCTION private.bar_encerrar_reaberturas_quitadas_ao_fechar_caixa()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r record; saldo record;
BEGIN
 IF NEW.tipo_caixa IS DISTINCT FROM 'BAR' OR NEW.status IS DISTINCT FROM 'fechado' OR OLD.status IS NOT DISTINCT FROM 'fechado' THEN RETURN NEW; END IF;
 FOR r IN
 SELECT re.comanda_id,re.mesa_id,re.venda_id,c.empresa_id
 FROM private.bar_reaberturas re
 JOIN public.bar_comandas c ON c.id=re.comanda_id AND c.empresa_id=re.empresa_id
 JOIN public.bar_mesas m ON m.id=re.mesa_id AND m.empresa_id=re.empresa_id
 WHERE re.empresa_id=NEW.empresa_id AND re.caixa_id=NEW.id AND re.ativa
 AND c.status='aberta' AND c.venda_id=re.venda_id AND m.status='ocupada' AND m.comanda_atual_id=c.id
 ORDER BY re.comanda_id FOR UPDATE OF re,c,m
 LOOP
  SELECT * INTO saldo FROM private.bar_comanda_saldo_calcular(r.comanda_id,r.empresa_id);
  IF abs(saldo.saldo)<=0.01
   AND EXISTS (SELECT 1 FROM public.vendas v WHERE v.id=r.venda_id AND v.empresa_id=r.empresa_id AND v.tipo='bar' AND v.cancelada_em IS NULL AND abs(v.total-saldo.total_final)<=0.01)
  THEN
   UPDATE public.bar_comandas SET status='fechada',fechada_em=now() WHERE id=r.comanda_id AND empresa_id=r.empresa_id;
   UPDATE public.bar_mesas SET status='livre',comanda_atual_id=NULL,aberta_em=NULL,pessoas_atual=0 WHERE id=r.mesa_id AND empresa_id=r.empresa_id AND comanda_atual_id=r.comanda_id;
   UPDATE private.bar_reaberturas SET ativa=false WHERE empresa_id=r.empresa_id AND comanda_id=r.comanda_id AND ativa;
   INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,detalhes)
   VALUES(r.empresa_id,'mesa_fechada',r.mesa_id,r.comanda_id,jsonb_build_object('motivo','Reabertura quitada encerrada ao fechar caixa original','venda_preservada',r.venda_id));
  END IF;
 END LOOP;
 RETURN NEW;
END $function$

-- private.bar_garcom_permissoes_padrao()
CREATE OR REPLACE FUNCTION private.bar_garcom_permissoes_padrao()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select array['bar_visualizar','bar_mesas','bar_pedidos']::text[]
$function$

-- private.bar_garcons_ator(p_ator uuid, OUT o_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_garcons_ator(p_ator uuid, OUT o_empresa uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_papel  text;
  v_perm   text[];
  v_ativo  boolean;
  v_status text;
  v_bloq   boolean;
begin
  if p_ator is null then
    raise exception 'Sessão expirada. Faça login novamente.'
      using errcode = '28000';
  end if;

  select
    p.empresa_id,
    p.papel,
    p.permissoes,
    p.ativo,
    e.status_conta,
    e.bloqueado
  into
    o_empresa,
    v_papel,
    v_perm,
    v_ativo,
    v_status,
    v_bloq
  from public.perfis p
  join public.empresas e on e.id = p.empresa_id
  where p.id = p_ator;

  if o_empresa is null then
    raise exception 'Usuário sem empresa vinculada.'
      using errcode = '42501';
  end if;

  if v_status <> 'aprovado' or v_bloq then
    raise exception 'Seu acesso está bloqueado. Entre em contato com seu revendedor.'
      using errcode = '42501';
  end if;

  if not v_ativo then
    raise exception 'Seu usuário está desativado. Fale com o administrador da empresa.'
      using errcode = '42501';
  end if;

  -- Verifica diretamente a empresa do proprietário recebido em p_ator.
  -- Não usa empresa_tem_modulo(), pois esta depende de auth.uid().
  if not exists (
    select 1
    from public.empresa_modulos m
    where m.empresa_id = o_empresa
      and m.modulo = 'bar'
      and m.ativo = true
  ) then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.'
      using errcode = '42501';
  end if;

  if v_papel <> 'proprietario' then
    raise exception 'Você não tem permissão para gerenciar garçons.'
      using errcode = '42501';
  end if;
end;
$function$

-- private.bar_historico_exigir(p_permissao text)
CREATE OR REPLACE FUNCTION private.bar_historico_exigir(p_permissao text)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa();
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm(p_permissao)
 OR NOT EXISTS(SELECT 1 FROM public.perfis WHERE id=auth.uid() AND empresa_id=e AND tipo_acesso='erp')
 THEN RAISE EXCEPTION 'Sem permissão para esta operação do histórico do Bar.' USING errcode='42501'; END IF;
 RETURN e;
END $function$

-- private.bar_historico_financeiro_travar(p_venda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_historico_financeiro_travar(p_venda uuid, p_empresa uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 PERFORM 1 FROM public.caixas cx WHERE cx.empresa_id=p_empresa AND (cx.id IN
 (SELECT caixa_id FROM public.bar_pagamentos WHERE venda_id=p_venda AND empresa_id=p_empresa)
 OR cx.id=(SELECT caixa_id FROM public.vendas WHERE id=p_venda AND empresa_id=p_empresa)) ORDER BY cx.id FOR SHARE;
 IF EXISTS(SELECT 1 FROM public.bar_pagamentos pa LEFT JOIN public.caixas cx ON cx.id=pa.caixa_id AND cx.empresa_id=pa.empresa_id
 WHERE pa.venda_id=p_venda AND pa.empresa_id=p_empresa AND (cx.status IS DISTINCT FROM 'aberto'))
 OR EXISTS(SELECT 1 FROM public.vendas v JOIN public.caixas cx ON cx.id=v.caixa_id AND cx.empresa_id=v.empresa_id WHERE v.id=p_venda AND v.empresa_id=p_empresa AND cx.status<>'aberto')
 THEN RAISE EXCEPTION 'Caixa encerrado ou movimento legado sem caixa: exige conciliação própria.'; END IF;
 PERFORM 1 FROM public.bar_pagamentos WHERE venda_id=p_venda AND empresa_id=p_empresa ORDER BY id FOR UPDATE;
 PERFORM 1 FROM public.contas_receber WHERE venda_id=p_venda AND empresa_id=p_empresa ORDER BY id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.contas_receber t WHERE t.venda_id=p_venda AND t.empresa_id=p_empresa
 AND (t.status<>'aberto' OR t.saldo_aberto<>t.valor_original OR EXISTS(SELECT 1 FROM public.contas_receber_recebimentos_titulos b WHERE b.titulo_id=t.id AND b.empresa_id=p_empresa)))
 THEN RAISE EXCEPTION 'Título já recebido, quitado ou cancelado: exige conciliação financeira própria.'; END IF;
END $function$

-- private.bar_historico_fiscal_bloqueado(p_venda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_historico_fiscal_bloqueado(p_venda uuid, p_empresa uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=p_empresa AND venda_id=p_venda
 AND (status NOT IN ('nao_emitida','rejeitada','cancelada') OR protocolo IS NOT NULL OR chave_acesso IS NOT NULL))
 OR EXISTS(SELECT 1 FROM public.fiscal_contingencia_documentos WHERE empresa_id=p_empresa AND venda_id=p_venda
 AND status<>'descartado')
$function$

-- private.bar_historico_trava_fiscal()
CREATE OR REPLACE FUNCTION private.bar_historico_trava_fiscal()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v public.vendas; f jsonb;
BEGIN
 SELECT * INTO v FROM public.vendas WHERE id=new.venda_id AND empresa_id=new.empresa_id FOR UPDATE;
 IF v.tipo='bar' AND v.cancelada_em IS NOT NULL THEN
  RAISE EXCEPTION 'Venda do Bar cancelada: documento fiscal deve seguir o procedimento fiscal próprio.';
 END IF;
 IF v.tipo='bar' AND new.status='processando' THEN
  f:=public.bar_fiscal_saldo(new.venda_id,new.empresa_id);
  IF f->>'status'<>'fechada' OR (f->>'em_edicao')::boolean OR (f->>'saldo')::numeric<>0 THEN
   RAISE EXCEPTION 'Conclua os ajustes e quite a mesa antes de iniciar a emissão fiscal.';
  END IF;
 END IF;
 RETURN new;
END $function$

-- private.bar_mesa_abrir_interna(p_mesa_id uuid, p_pessoas integer)
CREATE OR REPLACE FUNCTION private.bar_mesa_abrir_interna(p_mesa_id uuid, p_pessoas integer DEFAULT 0)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_mesa    public.bar_mesas%rowtype;
  v_comanda uuid;
  v_pessoas integer := coalesce(p_pessoas, 0);
begin
  if v_pessoas < 0 or v_pessoas > 200 then
    raise exception 'Quantidade de pessoas inválida.';
  end if;

  select * into v_mesa from public.bar_mesas
   where id = p_mesa_id and empresa_id = v_empresa
     for update;
  if not found then
    raise exception 'Mesa não encontrada.';
  end if;
  if v_mesa.status = 'fechada' then
    raise exception 'Esta mesa está fora de serviço.';
  end if;
  if v_mesa.status <> 'livre' then
    raise exception 'Esta mesa já está ocupada.';
  end if;

  insert into public.bar_comandas (empresa_id, mesa_id, criado_por)
  values (v_empresa, p_mesa_id, auth.uid())
  returning id into v_comanda;

  update public.bar_mesas
     set status = 'ocupada', comanda_atual_id = v_comanda, pessoas_atual = v_pessoas, aberta_em = now()
   where id = p_mesa_id and empresa_id = v_empresa;

  if v_pessoas > 0 then
    insert into public.bar_movimentos_pessoas (empresa_id, mesa_id, comanda_id, tipo, quantidade, criado_por)
    values (v_empresa, p_mesa_id, v_comanda, 'entrada', v_pessoas, auth.uid());
  end if;

  insert into public.bar_eventos (empresa_id, tipo, mesa_id, comanda_id, criado_por, detalhes)
  values (v_empresa, 'mesa_aberta', p_mesa_id, v_comanda, auth.uid(), jsonb_build_object('pessoas', v_pessoas));

  return v_comanda;
end;
$function$

-- private.bar_produto_componente_valida()
CREATE OR REPLACE FUNCTION private.bar_produto_componente_valida()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_tipo         text;
  v_produto_pai  uuid;
begin
  select bp.tipo, bp.produto_id into v_tipo, v_produto_pai
    from public.bar_produtos bp
   where bp.id = new.bar_produto_id and bp.empresa_id = new.empresa_id;
  if v_tipo is null then
    raise exception 'Item de cardápio do bar não encontrado para este componente.';
  end if;
  if v_tipo <> 'composto' then
    raise exception 'Só é possível cadastrar componentes para um item de cardápio do tipo composto.';
  end if;
  if v_produto_pai = new.componente_produto_id then
    raise exception 'Um item composto não pode ter a si mesmo como componente.';
  end if;
  return new;
end;
$function$

-- private.bar_produto_composto_excluir(p_id uuid, p_confirmar boolean, p_nome_confirmado text)
CREATE OR REPLACE FUNCTION private.bar_produto_composto_excluir(p_id uuid, p_confirmar boolean DEFAULT false, p_nome_confirmado text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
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
$function$

-- private.bar_produtos_auto_provisionar()
CREATE OR REPLACE FUNCTION private.bar_produtos_auto_provisionar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.bar_produtos (empresa_id, produto_id, tipo, destino_operacional, ativo_cardapio)
  values (new.empresa_id, new.id, 'simples', 'sem_destino', true)
  on conflict (empresa_id, produto_id) do nothing;
  return new;
end;
$function$

-- private.bar_reabertura_caixa_original(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_reabertura_caixa_original(p_comanda uuid, p_empresa uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE original uuid; quantidade bigint; ausentes bigint;
BEGIN
 SELECT v.caixa_id INTO original FROM public.bar_comandas c
 JOIN public.vendas v ON v.id=c.venda_id AND v.empresa_id=c.empresa_id
 WHERE c.id=p_comanda AND c.empresa_id=p_empresa AND v.tipo='bar';
 IF NOT FOUND THEN RAISE EXCEPTION 'Venda/comanda original não encontrada.' USING ERRCODE='42501'; END IF;
 -- Nunca trocar um caixa informado, mesmo fechado, por outro atualmente aberto.
 IF original IS NOT NULL THEN RETURN original; END IF;
 SELECT count(DISTINCT pa.caixa_id),count(*) FILTER(WHERE pa.caixa_id IS NULL),min(pa.caixa_id::text)::uuid
 INTO quantidade,ausentes,original FROM public.bar_pagamentos pa
 WHERE pa.empresa_id=p_empresa AND pa.comanda_id=p_comanda;
 -- Inclui recebimentos estornados: continuam parte da origem histórica.
 IF quantidade<>1 OR ausentes<>0 OR original IS NULL THEN
  RAISE EXCEPTION 'Não foi possível comprovar um único caixa original nos recebimentos. Conciliação necessária.' USING ERRCODE='CX001';
 END IF;
 RETURN original;
END $function$

-- private.bar_reabertura_guardar(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_reabertura_guardar(p_comanda uuid, p_empresa uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE r private.bar_reaberturas; c public.bar_comandas; m public.bar_mesas;
BEGIN
 SELECT * INTO r FROM private.bar_reaberturas WHERE empresa_id=p_empresa AND comanda_id=p_comanda AND ativa;
 IF NOT FOUND THEN RETURN false; END IF;
 PERFORM private.bar_historico_exigir('bar_venda_editar');
 IF NOT pg_try_advisory_xact_lock(hashtextextended(p_empresa::text||':bar:reabrir:'||p_comanda::text,0)) THEN RAISE EXCEPTION 'Conta em edição em outro terminal. Atualize e tente novamente.' USING ERRCODE='40001'; END IF;
 SELECT * INTO m FROM public.bar_mesas WHERE id=r.mesa_id AND empresa_id=p_empresa FOR UPDATE NOWAIT;
 SELECT * INTO c FROM public.bar_comandas WHERE id=p_comanda AND empresa_id=p_empresa FOR UPDATE NOWAIT;
 IF m.status<>'ocupada' OR m.comanda_atual_id IS DISTINCT FROM c.id OR c.status<>'aberta' OR c.venda_id IS DISTINCT FROM r.venda_id OR c.mesa_id IS DISTINCT FROM r.mesa_id
 THEN RAISE EXCEPTION 'A mesa não pertence mais à reabertura. Atualize os dados.'; END IF;
 PERFORM private.bar_reabertura_validar(p_comanda,p_empresa);
 RETURN true;
END $function$

-- private.bar_reabertura_sincronizar(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_reabertura_sincronizar(p_comanda uuid, p_empresa uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c public.bar_comandas; i public.bar_pedidos_itens; iv bigint; s record;
BEGIN
 SELECT * INTO c FROM public.bar_comandas WHERE id=p_comanda AND empresa_id=p_empresa;
 IF NOT EXISTS(SELECT 1 FROM private.bar_reaberturas WHERE empresa_id=p_empresa AND comanda_id=c.id AND ativa) THEN RETURN c.venda_id; END IF;
 FOR i IN SELECT * FROM public.bar_pedidos_itens WHERE comanda_id=c.id AND empresa_id=p_empresa ORDER BY id FOR UPDATE LOOP
  IF i.item_venda_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.itens_venda WHERE id=i.item_venda_id AND empresa_id=p_empresa AND venda_id=c.venda_id AND produto_id=i.produto_id) THEN RAISE EXCEPTION 'Vínculo de item de venda inconsistente.'; END IF;
  IF i.estornado THEN
   -- Só o snapshot comercial do item cancelado. Registro operacional/baixas/auditoria permanecem.
   DELETE FROM public.itens_venda WHERE id=i.item_venda_id AND empresa_id=p_empresa AND venda_id=c.venda_id;
   UPDATE public.bar_pedidos_itens SET item_venda_id=NULL WHERE id=i.id AND empresa_id=p_empresa;
  ELSIF i.item_venda_id IS NULL THEN
   INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) VALUES(p_empresa,c.venda_id,i.produto_id,i.quantidade,i.preco_unitario) RETURNING id INTO iv;
   UPDATE public.bar_pedidos_itens SET item_venda_id=iv WHERE id=i.id AND empresa_id=p_empresa;
  ELSE
   UPDATE public.itens_venda SET quantidade=i.quantidade,preco_unitario=i.preco_unitario WHERE id=i.item_venda_id AND empresa_id=p_empresa AND venda_id=c.venda_id;
  END IF;
 END LOOP;
 UPDATE public.bar_pagamentos SET venda_id=c.venda_id WHERE comanda_id=c.id AND empresa_id=p_empresa AND venda_id IS NULL;
 SELECT * INTO s FROM private.bar_comanda_saldo_calcular(c.id,p_empresa);
 IF s.saldo < -0.01 THEN RAISE EXCEPTION 'Pagamentos superam o novo total. Estorne um recebimento antes de reduzir produtos.'; END IF;
 UPDATE public.vendas SET total=s.total_final WHERE id=c.venda_id AND empresa_id=p_empresa;
 -- Somente o rascunho nunca enviado acompanha o total comercial corrigido.
 UPDATE public.documentos_fiscais SET valor=s.total_final,atualizado_em=now() WHERE venda_id=c.venda_id AND empresa_id=p_empresa AND tipo_documento='nfce' AND status='nao_emitida' AND numero IS NULL AND chave_acesso IS NULL AND protocolo IS NULL AND id_dfe IS NULL AND xml_conteudo IS NULL AND xml_url IS NULL AND pdf_conteudo IS NULL AND pdf_url IS NULL AND coalesce(retorno_provedor,'{}'::jsonb)='{}'::jsonb;
 PERFORM private.bar_venda_recalcular_forma_pagamento(c.venda_id,p_empresa);
 UPDATE private.bar_reaberturas SET versao=versao+1 WHERE empresa_id=p_empresa AND comanda_id=c.id;
 RETURN c.venda_id;
END $function$

-- private.bar_reabertura_snapshot(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_reabertura_snapshot(p_comanda uuid, p_empresa uuid)
 RETURNS jsonb
 LANGUAGE sql
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('comanda',to_jsonb(c),'venda',(SELECT to_jsonb(v) FROM public.vendas v WHERE v.id=c.venda_id AND v.empresa_id=p_empresa),
 'itens',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY id),'[]') FROM public.bar_pedidos_itens i WHERE i.comanda_id=c.id AND i.empresa_id=p_empresa),
 'baixas',(SELECT coalesce(jsonb_agg(to_jsonb(b) ORDER BY b.id),'[]') FROM public.bar_pedidos_itens_baixas b JOIN public.bar_pedidos_itens i ON i.id=b.pedido_item_id AND i.empresa_id=b.empresa_id WHERE i.comanda_id=c.id AND i.empresa_id=p_empresa),
 'itens_venda',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY id),'[]') FROM public.itens_venda i WHERE i.venda_id=c.venda_id AND i.empresa_id=p_empresa),
 'pagamentos',(SELECT coalesce(jsonb_agg(to_jsonb(p) ORDER BY id),'[]') FROM public.bar_pagamentos p WHERE p.comanda_id=c.id AND p.empresa_id=p_empresa),
 'formas',(SELECT coalesce(jsonb_agg(to_jsonb(f) ORDER BY f.id),'[]') FROM public.bar_pagamentos_formas f JOIN public.bar_pagamentos p ON p.id=f.pagamento_id AND p.empresa_id=f.empresa_id WHERE p.comanda_id=c.id AND p.empresa_id=p_empresa),
 'escolhas',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id),'[]') FROM public.bar_pedidos_itens_escolhas x JOIN public.bar_pedidos_itens i ON i.id=x.pedido_item_id AND i.empresa_id=x.empresa_id WHERE i.comanda_id=c.id AND i.empresa_id=p_empresa))
 FROM public.bar_comandas c WHERE c.id=p_comanda AND c.empresa_id=p_empresa
$function$

-- private.bar_reabertura_validar(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_reabertura_validar(p_comanda uuid, p_empresa uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE c public.bar_comandas; v public.vendas; cx public.caixas;
BEGIN
 SELECT * INTO c FROM public.bar_comandas WHERE id=p_comanda AND empresa_id=p_empresa;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.'; END IF;
 SELECT * INTO v FROM public.vendas WHERE id=c.venda_id AND empresa_id=p_empresa FOR UPDATE;
 IF v.id IS NULL OR v.tipo IS DISTINCT FROM 'bar' OR v.cancelada_em IS NOT NULL THEN RAISE EXCEPTION 'Venda do Bar inconsistente ou cancelada.'; END IF;
 SELECT * INTO cx FROM public.caixas WHERE id=private.bar_reabertura_caixa_original(c.id,p_empresa) AND empresa_id=p_empresa FOR SHARE;
 IF cx.id IS NULL OR cx.tipo_caixa<>'BAR' OR cx.status<>'aberto' THEN RAISE EXCEPTION 'O caixa original da venda deve continuar aberto.' USING ERRCODE='CX001'; END IF;
 IF NOT private.caixa_bar_pode_acessar(p_empresa,cx.aberto_por) THEN RAISE EXCEPTION 'Sem permissão para operar o caixa original desta venda.' USING ERRCODE='42501'; END IF;
 IF EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=p_empresa AND venda_id=v.id AND NOT (tipo_documento='nfce' AND status='nao_emitida' AND numero IS NULL AND chave_acesso IS NULL AND protocolo IS NULL AND id_dfe IS NULL AND xml_conteudo IS NULL AND xml_url IS NULL AND pdf_conteudo IS NULL AND pdf_url IS NULL AND coalesce(retorno_provedor,'{}'::jsonb)='{}'::jsonb))
 OR EXISTS(SELECT 1 FROM public.fiscal_contingencia_documentos WHERE empresa_id=p_empresa AND venda_id=v.id)
 THEN RAISE EXCEPTION 'Documento fiscal emitido, enviado ou com identidade reservada impede esta edição.'; END IF;
 PERFORM 1 FROM public.bar_pagamentos WHERE empresa_id=p_empresa AND comanda_id=c.id ORDER BY id FOR UPDATE;
 IF EXISTS(SELECT 1 FROM public.bar_pagamentos pa WHERE pa.empresa_id=p_empresa AND pa.comanda_id=c.id AND (pa.caixa_id IS DISTINCT FROM cx.id OR (pa.venda_id IS DISTINCT FROM v.id AND NOT (pa.venda_id IS NULL AND EXISTS(SELECT 1 FROM private.bar_reaberturas re WHERE re.empresa_id=p_empresa AND re.comanda_id=c.id AND re.ativa AND pa.criado_em>=re.aberto_em)))))
 OR EXISTS(SELECT 1 FROM public.bar_pagamentos WHERE empresa_id=p_empresa AND venda_id=v.id AND comanda_id<>c.id)
 THEN RAISE EXCEPTION 'Pagamentos fora do caixa ou da comanda original: conciliação necessária.'; END IF;
 IF EXISTS(SELECT 1 FROM public.bar_pagamentos pa WHERE pa.empresa_id=p_empresa AND pa.comanda_id=c.id AND NOT pa.estornado AND (pa.total IS DISTINCT FROM (SELECT sum(f.valor) FROM public.bar_pagamentos_formas f WHERE f.empresa_id=p_empresa AND f.pagamento_id=pa.id)
 OR EXISTS(SELECT 1 FROM public.bar_pagamentos_formas f WHERE f.empresa_id=p_empresa AND f.pagamento_id=pa.id AND (f.valor<=0 OR length(btrim(f.forma_pagamento))=0))))
 THEN RAISE EXCEPTION 'Formas e total do recebimento não conferem: conciliação necessária.'; END IF;
 IF EXISTS(SELECT 1 FROM public.contas_receber WHERE empresa_id=p_empresa AND venda_id=v.id)
 OR EXISTS(SELECT 1 FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=v.id)
 THEN RAISE EXCEPTION 'Venda com título ou pagamento externo ao Bar: conciliação necessária.'; END IF;
 -- Modelo antigo atribui descontos e pagamentos aos itens. Não converter silenciosamente.
 IF EXISTS(SELECT 1 FROM public.bar_pedidos_itens WHERE empresa_id=p_empresa AND comanda_id=c.id AND pagamento_id IS NOT NULL)
 THEN RAISE EXCEPTION 'Pagamento legado vinculado a itens: reabertura exige conciliação específica, sem conversão automática.'; END IF;
END $function$

-- private.bar_travar_mesa_da_comanda(p_comanda uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.bar_travar_mesa_da_comanda(p_comanda uuid, p_empresa uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE alvo uuid; atual uuid;
BEGIN
 SELECT mesa_id INTO alvo FROM public.bar_comandas WHERE id=p_comanda AND empresa_id=p_empresa;
 IF NOT FOUND OR alvo IS NULL THEN RETURN; END IF;
 PERFORM 1 FROM public.bar_mesas WHERE id=alvo AND empresa_id=p_empresa FOR UPDATE;
 SELECT mesa_id INTO atual FROM public.bar_comandas WHERE id=p_comanda AND empresa_id=p_empresa;
 IF atual IS DISTINCT FROM alvo THEN
  RAISE EXCEPTION 'A mesa mudou durante a operação. Atualize e tente novamente.' USING ERRCODE='40001';
 END IF;
END $function$

-- private.bar_venda_recalcular_forma_pagamento(p_venda_id uuid, p_empresa_id uuid)
CREATE OR REPLACE FUNCTION private.bar_venda_recalcular_forma_pagamento(p_venda_id uuid, p_empresa_id uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_qtd_formas  integer;
  v_forma_unica text;
begin
  select count(distinct bpf.forma_pagamento), min(bpf.forma_pagamento)
    into v_qtd_formas, v_forma_unica
    from public.bar_pagamentos_formas bpf
    join public.bar_pagamentos bp
      on bp.id = bpf.pagamento_id and bp.empresa_id = bpf.empresa_id
   where bp.venda_id = p_venda_id
     and bp.empresa_id = p_empresa_id
     and bp.estornado = false;

  if v_qtd_formas = 1 then
    update public.vendas set forma_pagamento = v_forma_unica
     where id = p_venda_id and empresa_id = p_empresa_id;
  elsif v_qtd_formas > 1 then
    update public.vendas set forma_pagamento = 'dividido'
     where id = p_venda_id and empresa_id = p_empresa_id;
  end if;
  -- v_qtd_formas = 0 (todos os pagamentos desta venda foram estornados): não mexe em
  -- forma_pagamento de propósito — vendas.total já está em 0 neste caso (bar_pagamento_estornar
  -- decrementa exatamente o valor de cada pagamento estornado), então o campo fica "congelado" no
  -- último valor válido, sem nenhum efeito prático em relatórios (uma venda com total=0 não conta
  -- em nenhuma soma de faturamento visível).
end;
$function$

-- private.caixa_bar_pode_acessar(p_empresa uuid, p_aberto_por uuid)
CREATE OR REPLACE FUNCTION private.caixa_bar_pode_acessar(p_empresa uuid, p_aberto_por uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select coalesce(
    p_empresa = (select private.empresa_id_ativa())
    and (select private.empresa_tem_modulo('bar'))
    and ((select private.eh_proprietario())
      or ((select private.perm('bar_caixa')) and p_aberto_por = (select auth.uid()))),
    false);
$function$

-- private.caixa_calcular(p_caixa caixas)
CREATE OR REPLACE FUNCTION private.caixa_calcular(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_formas      jsonb;
  v_cp_total numeric := 0; v_cp_dinheiro numeric := 0; v_cp_qtd integer := 0; v_cp_formas jsonb; v_cp_itens jsonb;
  v_recebido    numeric(14,2) := 0;
  v_dinheiro    numeric(14,2) := 0;
  v_qtd_oper    integer := 0;
  v_prazo_qtd   integer := 0;
  v_prazo_total numeric(14,2) := 0;
  v_canc_qtd    integer := 0;
  v_canc_total  numeric(14,2) := 0;
  v_est_qtd     integer := 0;
  v_est_total   numeric(14,2) := 0;
  v_suprimentos numeric(14,2) := 0;   -- reservado (suprimento ainda não implementado)
  v_cr_total numeric(14,2) := 0;
  v_cr_qtd integer := 0;
  v_sangrias    numeric(14,2) := 0;   -- reservado (sangria ainda não implementada)
begin
 if p_caixa.tipo_caixa='ROTISSERIA' then return private.rotisseria_caixa_resumo(p_caixa); end if;
 if p_caixa.tipo_caixa='GASTRONOMIA' then return private.gastronomia_caixa_calcular(p_caixa); end if;

  -- por forma de pagamento: as 5 conhecidas sempre (Outros só no PDV) + qualquer outro nome presente
  with base(forma, ord) as (
    values ('Dinheiro', 1), ('Pix', 2), ('Cartão de Débito', 3), ('Cartão de Crédito', 4), ('Outros', 5)
  ), mov as (
    select vp.forma_pagamento as forma_raw, vp.valor
      from public.vendas_pagamentos vp
      join public.vendas v on v.empresa_id = vp.empresa_id and v.id = vp.venda_id
     where p_caixa.tipo_caixa = 'PDV'
       and vp.empresa_id = p_caixa.empresa_id and vp.caixa_id = p_caixa.id
       and v.cancelada_em is null
    union all
    select f.forma_pagamento, f.valor
      from public.bar_pagamentos_formas f
      join public.bar_pagamentos p on p.empresa_id = f.empresa_id and p.id = f.pagamento_id
     where p_caixa.tipo_caixa = 'BAR'
       and p.empresa_id = p_caixa.empresa_id and p.caixa_id = p_caixa.id
       and not p.estornado
    union all
    select f.forma_pagamento, f.valor
      from public.contas_receber_recebimentos_formas f
      join public.contas_receber_recebimentos r on r.id=f.recebimento_id and r.empresa_id=f.empresa_id
     where r.empresa_id=p_caixa.empresa_id and r.caixa_id=p_caixa.id
  ), norm as (
    select coalesce((select b.forma from base b where lower(b.forma) = lower(btrim(m.forma_raw))), btrim(m.forma_raw)) as forma,
           m.valor
      from mov m
  ), agg as (
    select n.forma, sum(n.valor) as total, count(*) as qtd from norm n group by n.forma
  ), todas as (
    select coalesce(b.forma, a.forma) as forma, coalesce(b.ord, 99) as ord,
           coalesce(a.total, 0) as total, coalesce(a.qtd, 0) as qtd
      from base b
      full join agg a on a.forma = b.forma
     where b.forma is null or p_caixa.tipo_caixa = 'PDV' or b.forma <> 'Outros' or a.forma is not null
  )
  select coalesce(jsonb_agg(jsonb_build_object('forma', t.forma, 'total', t.total, 'qtd', t.qtd)
                            order by t.ord, t.forma), '[]'::jsonb),
         coalesce(sum(t.total), 0),
         coalesce(sum(t.total) filter (where t.forma = 'Dinheiro'), 0)
    into v_formas, v_recebido, v_dinheiro
    from todas t;

  if p_caixa.tipo_caixa = 'PDV' then
    select count(*) filter (where v.cancelada_em is null),
           count(*) filter (where v.cancelada_em is null and v.forma_pagamento = 'Nota a Prazo'),
           coalesce(sum(v.total) filter (where v.cancelada_em is null and v.forma_pagamento = 'Nota a Prazo'), 0),
           count(*) filter (where v.cancelada_em is not null),
           coalesce(sum(v.total) filter (where v.cancelada_em is not null), 0)
      into v_qtd_oper, v_prazo_qtd, v_prazo_total, v_canc_qtd, v_canc_total
      from public.vendas v
     where v.empresa_id = p_caixa.empresa_id and v.caixa_id = p_caixa.id;
  else
    select count(*) filter (where not p.estornado),
           count(*) filter (where p.estornado),
           coalesce(sum(p.total) filter (where p.estornado), 0)
      into v_qtd_oper, v_est_qtd, v_est_total
      from public.bar_pagamentos p
     where p.empresa_id = p_caixa.empresa_id and p.caixa_id = p_caixa.id;
  end if;

  select count(*),coalesce(sum(r.valor_total),0) into v_cr_qtd,v_cr_total
    from public.contas_receber_recebimentos r where r.empresa_id=p_caixa.empresa_id and r.caixa_id=p_caixa.id;
  if p_caixa.tipo_caixa='BAR' then
    select count(*),coalesce(sum(v.total),0) into v_prazo_qtd,v_prazo_total
      from public.vendas v where v.empresa_id=p_caixa.empresa_id and v.caixa_id=p_caixa.id
        and v.forma_pagamento='Nota a Prazo' and v.cancelada_em is null;
  end if;
  -- Saídas separadas das entradas: só Dinheiro reduz o saldo físico.
  SELECT count(*),coalesce(sum(p.valor),0) INTO v_cp_qtd,v_cp_total
    FROM public.despesas_pagamentos p WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id;
  SELECT coalesce(sum(f.valor) FILTER (WHERE f.forma_pagamento='Dinheiro'),0) INTO v_cp_dinheiro
    FROM public.despesas_pagamentos_formas f JOIN public.despesas_pagamentos p ON p.empresa_id=f.empresa_id AND p.id=f.pagamento_id
    WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id;
  SELECT coalesce(jsonb_agg(jsonb_build_object('forma',x.forma_pagamento,'qtd',x.qtd,'total',x.total) ORDER BY x.forma_pagamento),'[]'::jsonb)
    INTO v_cp_formas FROM (SELECT f.forma_pagamento,count(*) qtd,sum(f.valor) total
      FROM public.despesas_pagamentos_formas f JOIN public.despesas_pagamentos p ON p.empresa_id=f.empresa_id AND p.id=f.pagamento_id
      WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id GROUP BY f.forma_pagamento) x;
  -- Despesas efetivamente pagas neste caixa, discriminadas por descrição.
  SELECT coalesce(jsonb_agg(jsonb_build_object('descricao', x.descricao, 'valor', x.valor)
      ORDER BY x.descricao), '[]'::jsonb) INTO v_cp_itens
  FROM (
    SELECT d.descricao, sum(p.valor) AS valor
    FROM public.despesas_pagamentos p
    JOIN public.despesas d ON d.empresa_id=p.empresa_id AND d.id=p.despesa_id
    WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id
    GROUP BY d.descricao
  ) x;
  return jsonb_build_object(
    'saidas_contas_pagar',jsonb_build_object('qtd',v_cp_qtd,'total',v_cp_total,'dinheiro',v_cp_dinheiro,'por_forma',v_cp_formas,'itens',v_cp_itens),
    'saldo_apos_despesas',v_recebido-v_cp_total,
    'tipo_caixa', p_caixa.tipo_caixa,
    'valor_inicial', p_caixa.valor_inicial,
    'por_forma', v_formas,
    'total_recebido', v_recebido,
    'qtd_operacoes', v_qtd_oper + v_cr_qtd,
    'vendas_recebidas', v_recebido - v_cr_total,
    'recebimentos_titulos', jsonb_build_object('qtd',v_cr_qtd,'total',v_cr_total),
    'a_prazo', jsonb_build_object('qtd', v_prazo_qtd, 'total', v_prazo_total),
    'canceladas', jsonb_build_object('qtd', v_canc_qtd, 'total', v_canc_total),
    'estornos', jsonb_build_object('qtd', v_est_qtd, 'total', v_est_total),
    'dinheiro', v_dinheiro,
    'suprimentos', v_suprimentos,
    'sangrias', v_sangrias,
    'saldo_dinheiro_esperado', p_caixa.valor_inicial + v_dinheiro + v_suprimentos - v_sangrias - v_cp_dinheiro
  );
end;
$function$

-- private.caixa_exigir_aberto(p_tipo text)
CREATE OR REPLACE FUNCTION private.caixa_exigir_aberto(p_tipo text)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_tipo    text := upper(btrim(coalesce(p_tipo, '')));
  v_caixa   uuid;
begin
  -- Receber pagamentos não concede acesso ao resumo ou ao fechamento do caixa.
  -- As RPCs de pagamento mantêm suas próprias permissões e validações existentes.
  if v_tipo = 'BAR' and not private.caixa_pode_operar(v_tipo) then
    raise exception 'Você não tem permissão para registrar pagamentos no bar.' using errcode = '42501';
  end if;
  select c.id into v_caixa
    from public.caixas c
   where c.empresa_id = v_empresa and c.tipo_caixa = v_tipo and c.status = 'aberto'
     for share;
  if v_caixa is null then
    if v_tipo = 'BAR' then
      raise exception 'O Caixa do Bar está fechado. Abra o caixa para receber este pagamento.' using errcode = 'CX001';
    end if;
    if v_tipo = 'GASTRONOMIA' then
      raise exception 'O Caixa da Gastronomia está fechado. Abra o caixa para continuar.' using errcode = 'CX001';
    end if;
    raise exception 'Não existe Caixa PDV aberto. Abra o caixa para continuar.' using errcode = 'CX001';
  end if;
  return v_caixa;
end;
$function$

-- private.caixa_json(p_caixa caixas)
CREATE OR REPLACE FUNCTION private.caixa_json(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'id', p_caixa.id,
    'empresa_id', p_caixa.empresa_id,
    'tipo_caixa', p_caixa.tipo_caixa,
    'numero', p_caixa.numero,
    'status', p_caixa.status,
    'aberto_em', p_caixa.aberto_em,
    'aberto_por', p_caixa.aberto_por,
    'aberto_por_nome', p_caixa.aberto_por_nome,
    'valor_inicial', p_caixa.valor_inicial,
    'fechado_em', p_caixa.fechado_em,
    'fechado_por', p_caixa.fechado_por,
    'fechado_por_nome', p_caixa.fechado_por_nome
  );
$function$

-- private.caixa_nome_usuario()
CREATE OR REPLACE FUNCTION private.caixa_nome_usuario()
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(
    (select nullif(btrim(p.nome), '') from public.perfis p where p.id = (select auth.uid())),
    (select u.email::text from auth.users u where u.id = (select auth.uid())),
    'Usuário'
  );
$function$

-- private.caixa_pode_operar(p_tipo text)
CREATE OR REPLACE FUNCTION private.caixa_pode_operar(p_tipo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case upper(btrim(coalesce(p_tipo, '')))
    when 'ROTISSERIA' then private.empresa_tem_modulo('rotisseria') and private.perm('rotisseria_caixa')
    when 'PDV' then private.perm('pdv')
    when 'GASTRONOMIA' then private.empresa_tem_modulo('gastronomia') and private.perm('gastronomia_caixa')
    when 'BAR' then private.empresa_tem_modulo('bar') and private.perm('bar_caixa')
    else false
  end;
$function$

-- private.caixa_pode_ver(p_tipo text)
CREATE OR REPLACE FUNCTION private.caixa_pode_ver(p_tipo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select private.caixa_pode_operar(p_tipo)
      or case upper(btrim(coalesce(p_tipo, '')))
           when 'PDV' then private.perm_alguma(array['relatorios','financeiro','dashboard']::text[])
           when 'BAR' then false -- BAR exige caixa_pode_operar; relatórios não concedem acesso a caixas alheios.
           else false
         end;
$function$

-- private.caixa_tipo_validar(p_tipo text)
CREATE OR REPLACE FUNCTION private.caixa_tipo_validar(p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text := upper(btrim(coalesce(p_tipo, '')));
begin
  if v not in ('PDV', 'BAR', 'GASTRONOMIA', 'ROTISSERIA') then
    raise exception 'Tipo de caixa inválido (use PDV, BAR ou GASTRONOMIA).';
  end if;
  return v;
end;
$function$

-- private.caixa_vinculo_validar()
CREATE OR REPLACE FUNCTION private.caixa_vinculo_validar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_caixa public.caixas%rowtype;
  v_tipo text := tg_argv[0];
begin
  IF tg_table_name='vendas' AND to_jsonb(new)->>'tipo'='bar' THEN v_tipo:='BAR'; END IF;
  IF tg_table_name='vendas' AND to_jsonb(new)->>'tipo'='rotisseria' THEN v_tipo:='ROTISSERIA'; END IF;
  IF tg_table_name='vendas_pagamentos' AND EXISTS(SELECT 1 FROM public.vendas v WHERE v.id=(to_jsonb(new)->>'venda_id')::uuid AND v.empresa_id=new.empresa_id AND v.tipo='rotisseria') THEN v_tipo:='ROTISSERIA'; END IF;
  if tg_op = 'UPDATE' then
    if old.caixa_id is not null and new.caixa_id is distinct from old.caixa_id then
      raise exception 'O vínculo do movimento com o caixa não pode ser alterado.';
    end if;
    if new.caixa_id is not distinct from old.caixa_id then
      return new;
    end if;
  end if;

  -- o pagamento de uma venda do PDV acompanha SEMPRE o caixa da venda (inclusive "sem caixa" nas antigas)
  if tg_op = 'INSERT' and tg_argv[1] = 'venda' then
    if not exists (select 1 from public.vendas v
                    where v.empresa_id = new.empresa_id and v.id = new.venda_id
                      and v.caixa_id is not distinct from new.caixa_id) then
      raise exception 'O pagamento precisa estar no mesmo caixa da venda.';
    end if;
  end if;

  if new.caixa_id is null then
    return new;
  end if;

  select * into v_caixa
    from public.caixas c
   where c.id = new.caixa_id and c.empresa_id = new.empresa_id
     for share;
  if not found then
    raise exception 'Caixa não encontrado para esta empresa.';
  end if;
  if v_caixa.tipo_caixa <> v_tipo then
    raise exception 'Caixa de tipo incompatível: este movimento só pode ser ligado a um Caixa %.', v_tipo;
  end if;
  if v_caixa.status <> 'aberto' then
    raise exception 'O caixa informado já está fechado.' using errcode = 'CX001';
  end if;

  return new;
end;
$function$

-- private.caixas_proteger()
CREATE OR REPLACE FUNCTION private.caixas_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    if old.status = 'fechado' then
      raise exception 'Um caixa fechado não pode ser alterado nem reaberto.' using errcode = 'CX003';
    end if;
    if new.id is distinct from old.id or new.empresa_id is distinct from old.empresa_id
       or new.tipo_caixa is distinct from old.tipo_caixa or new.numero is distinct from old.numero
       or new.aberto_em is distinct from old.aberto_em or new.aberto_por is distinct from old.aberto_por
       or new.aberto_por_nome is distinct from old.aberto_por_nome or new.valor_inicial is distinct from old.valor_inicial then
      raise exception 'Os dados de abertura do caixa não podem ser alterados.';
    end if;
  end if;
  return new;
end;
$function$

-- private.contas_receber_tipo_caixa(p_titulo uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.contas_receber_tipo_caixa(p_titulo uuid, p_empresa uuid)
 RETURNS text
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  SELECT CASE WHEN count(DISTINCT origem.tipo) = 1 THEN min(origem.tipo) END
  FROM public.contas_receber cr
  JOIN public.vendas v ON v.id = cr.venda_id AND v.empresa_id = cr.empresa_id
  LEFT JOIN public.caixas cx ON cx.id = v.caixa_id AND cx.empresa_id = v.empresa_id
  CROSS JOIN LATERAL unnest(ARRAY[
    CASE WHEN v.pdv_prazo_chave IS NOT NULL OR EXISTS (
      SELECT 1 FROM public.pdv_comandas_sessoes s WHERE s.venda_id = v.id AND s.empresa_id = p_empresa
    ) THEN 'PDV'::text END,
    CASE WHEN v.tipo = 'bar' OR EXISTS (
      SELECT 1 FROM public.bar_comandas b WHERE b.venda_id = v.id AND b.empresa_id = p_empresa
    ) THEN 'BAR'::text END,
    CASE WHEN v.tipo='rotisseria' THEN 'ROTISSERIA'::text END,
    CASE WHEN cx.tipo_caixa IN ('PDV','BAR') THEN cx.tipo_caixa END
  ]) AS origem(tipo)
  WHERE cr.id = p_titulo AND cr.empresa_id = p_empresa;
$function$

-- private.cp_proteger_despesa()
CREATE OR REPLACE FUNCTION private.cp_proteger_despesa()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
  IF current_user IN ('anon','authenticated') THEN
    IF TG_OP='INSERT' THEN
      IF NEW.status<>'pendente' OR NEW.pago_em IS NOT NULL OR NEW.origem_caixa IS NOT NULL
        OR NEW.cp_tipo IS NOT NULL OR NEW.cp_lote IS NOT NULL OR NEW.cp_parcela IS NOT NULL
        OR NEW.cp_quantidade IS NOT NULL OR NEW.cp_solicitacao IS NOT NULL THEN
        RAISE EXCEPTION 'Cadastre e pague contas pelas operações do Financeiro.' USING ERRCODE='42501';
      END IF;
    ELSE
      IF OLD.cp_lote IS NOT NULL OR OLD.origem_caixa IS NOT NULL OR EXISTS (
        SELECT 1 FROM public.despesas_pagamentos p WHERE p.empresa_id=OLD.empresa_id AND p.despesa_id=OLD.id
      ) THEN RAISE EXCEPTION 'Conta protegida: use as operações do Financeiro.' USING ERRCODE='42501'; END IF;
      IF TG_OP='UPDATE' AND (NEW.status IS DISTINCT FROM OLD.status OR NEW.pago_em IS DISTINCT FROM OLD.pago_em
        OR NEW.valor IS DISTINCT FROM OLD.valor
        OR NEW.empresa_id IS DISTINCT FROM OLD.empresa_id OR NEW.id IS DISTINCT FROM OLD.id
        OR NEW.origem_caixa IS DISTINCT FROM OLD.origem_caixa OR NEW.cp_tipo IS DISTINCT FROM OLD.cp_tipo
        OR NEW.cp_lote IS DISTINCT FROM OLD.cp_lote OR NEW.cp_parcela IS DISTINCT FROM OLD.cp_parcela
        OR NEW.cp_quantidade IS DISTINCT FROM OLD.cp_quantidade OR NEW.cp_solicitacao IS DISTINCT FROM OLD.cp_solicitacao) THEN
        RAISE EXCEPTION 'Não altere diretamente o pagamento ou a origem da conta.' USING ERRCODE='42501';
      END IF;
    END IF;
  END IF;
  IF TG_OP='DELETE' THEN RETURN OLD; END IF;
  RETURN NEW;
END;
$function$

-- private.cpf_cnpj_valido(p_documento text)
CREATE OR REPLACE FUNCTION private.cpf_cnpj_valido(p_documento text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE
  d text := regexp_replace(coalesce(p_documento, ''), '[[:space:]./-]', '', 'g');
  pesos1 integer[] := ARRAY[5,4,3,2,9,8,7,6,5,4,3,2];
  pesos2 integer[] := ARRAY[6,5,4,3,2,9,8,7,6,5,4,3,2];
  soma integer := 0;
  resto integer;
  i integer;
BEGIN
  IF d ~ '^[0-9]{11}$' THEN RETURN private.cpf_valido(d); END IF;
  IF d !~ '^[0-9]{14}$' OR d ~ '^([0-9])\1{13}$' THEN RETURN false; END IF;
  FOR i IN 1..12 LOOP soma := soma + substr(d, i, 1)::integer * pesos1[i]; END LOOP;
  resto := soma % 11;
  IF substr(d, 13, 1)::integer <> (CASE WHEN resto < 2 THEN 0 ELSE 11-resto END) THEN RETURN false; END IF;
  soma := 0;
  FOR i IN 1..13 LOOP soma := soma + substr(d, i, 1)::integer * pesos2[i]; END LOOP;
  resto := soma % 11;
  RETURN substr(d, 14, 1)::integer = (CASE WHEN resto < 2 THEN 0 ELSE 11-resto END);
END;
$function$

-- private.cpf_valido(p_cpf text)
CREATE OR REPLACE FUNCTION private.cpf_valido(p_cpf text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_cpf   text := regexp_replace(coalesce(p_cpf, ''), '[^0-9]', '', 'g');
  v_soma  integer;
  v_resto integer;
  v_dv1   integer;
  v_dv2   integer;
  i       integer;
begin
  if length(v_cpf) <> 11 then
    return false;
  end if;

  -- Sequências com os 11 dígitos iguais (000.000.000-00, 111.111.111-11, ...) passam pela conta
  -- de dígito verificador matematicamente, mas nunca são CPFs reais — rejeitadas explicitamente.
  if v_cpf ~ '^(\d)\1{10}$' then
    return false;
  end if;

  v_soma := 0;
  for i in 1..9 loop
    v_soma := v_soma + substr(v_cpf, i, 1)::integer * (11 - i);
  end loop;
  v_resto := v_soma % 11;
  v_dv1 := case when v_resto < 2 then 0 else 11 - v_resto end;
  if v_dv1 <> substr(v_cpf, 10, 1)::integer then
    return false;
  end if;

  v_soma := 0;
  for i in 1..10 loop
    v_soma := v_soma + substr(v_cpf, i, 1)::integer * (12 - i);
  end loop;
  v_resto := v_soma % 11;
  v_dv2 := case when v_resto < 2 then 0 else 11 - v_resto end;
  if v_dv2 <> substr(v_cpf, 11, 1)::integer then
    return false;
  end if;

  return true;
end;
$function$

-- private.eh_proprietario()
CREATE OR REPLACE FUNCTION private.eh_proprietario()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((select p.ativo and p.papel = 'proprietario' from public.perfis p where p.id = (select auth.uid())), false);
$function$

-- private.empresa_id_ativa()
CREATE OR REPLACE FUNCTION private.empresa_id_ativa()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select e.id
    from public.perfis p
    join public.empresas e on e.id = p.empresa_id
   where p.id = (select auth.uid())
     and p.ativo
     and e.status_conta = 'aprovado'
     and e.bloqueado = false;
$function$

-- private.empresa_id_do_usuario()
CREATE OR REPLACE FUNCTION private.empresa_id_do_usuario()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$

  select p.empresa_id from public.perfis p where p.id = (select auth.uid());

$function$

-- private.empresa_tem_modulo(p_modulo text)
CREATE OR REPLACE FUNCTION private.empresa_tem_modulo(p_modulo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select true
      from public.empresa_modulos m
     where m.empresa_id = private.empresa_id_ativa()
       and m.modulo = lower(btrim(coalesce(p_modulo, '')))
       and m.ativo
  ), false);
$function$

-- private.empresas_regras()
CREATE OR REPLACE FUNCTION private.empresas_regras()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$

begin

  new.bloqueado := (new.status_conta <> 'aprovado');

  if tg_op = 'INSERT' then

    if new.status_conta = 'aprovado'  then new.aprovado_em  := coalesce(new.aprovado_em, now());  end if;

    if new.status_conta = 'bloqueado' then new.bloqueado_em := coalesce(new.bloqueado_em, now()); end if;

  else

    if new.status_conta = 'aprovado' and old.status_conta <> 'aprovado'

       and new.aprovado_em is not distinct from old.aprovado_em then

      new.aprovado_em := now();

    end if;

    if new.status_conta = 'bloqueado' and old.status_conta <> 'bloqueado'

       and new.bloqueado_em is not distinct from old.bloqueado_em then

      new.bloqueado_em := now();

    end if;

  end if;

  return new;

end;

$function$

-- private.exigir_empresa_ativa()
CREATE OR REPLACE FUNCTION private.exigir_empresa_ativa()
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_uid    uuid := (select auth.uid());
  v_emp    uuid;
  v_status text;
  v_bloq   boolean;
  v_ativo  boolean;
begin
  if v_uid is null then
    raise exception 'Sessão expirada. Faça login novamente.' using errcode = '28000';
  end if;
  select e.id, e.status_conta, e.bloqueado, p.ativo into v_emp, v_status, v_bloq, v_ativo
    from public.perfis p join public.empresas e on e.id = p.empresa_id
   where p.id = v_uid;
  if v_emp is null then
    raise exception 'Usuário sem empresa vinculada.' using errcode = '42501';
  end if;
  if v_status = 'pendente' then
    raise exception 'Sua conta ainda está em análise.' using errcode = '42501';
  end if;
  if v_status <> 'aprovado' or v_bloq then
    raise exception 'Seu acesso está bloqueado. Entre em contato com seu revendedor.' using errcode = '42501';
  end if;
  if not v_ativo then
    raise exception 'Seu usuário está desativado. Fale com o administrador da empresa.' using errcode = '42501';
  end if;
  return v_emp;
end;
$function$

-- private.fcp_avisos(p_cfop text, p_cst_csosn text, p_regime text)
CREATE OR REPLACE FUNCTION private.fcp_avisos(p_cfop text, p_cst_csosn text, p_regime text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select coalesce(jsonb_agg(a), '[]'::jsonb) from (
    select jsonb_build_object('campo', 'cst_csosn',
             'mensagem', 'CFOP 5405 (ST, substituído) costuma combinar com '
                         || case p_regime when 'csosn' then 'CSOSN 500' when 'qualquer' then 'CSOSN 500 ou CST 60' else 'CST 60' end
                         || '. Confirme com o contador.') as a
     where btrim(coalesce(p_cfop, '')) = '5405'
       and not (btrim(coalesce(p_cst_csosn, '')) = any (case p_regime when 'csosn' then array['500']
                                                                      when 'qualquer' then array['500','60']
                                                                      else array['60'] end))
    union all
    select jsonb_build_object('campo', 'cfop',
             'mensagem', case p_regime when 'csosn' then 'CSOSN 500' when 'qualquer' then 'CSOSN 500 ou CST 60' else 'CST 60' end
                         || ' (ICMS cobrado antes por ST) costuma combinar com CFOP 5405. Confirme com o contador.')
     where btrim(coalesce(p_cst_csosn, '')) = any (case p_regime when 'csosn' then array['500']
                                                                 when 'qualquer' then array['500','60']
                                                                 else array['60'] end)
       and btrim(coalesce(p_cfop, '')) <> '5405'
    union all
    select jsonb_build_object('campo', 'cst_csosn',
             'mensagem', 'O regime tributário desta empresa não está definido em Fiscal › Configurações: o CST/CSOSN não pôde ser conferido com o regime. Confirme com o contador.')
     where p_regime = 'qualquer' and btrim(coalesce(p_cst_csosn, '')) <> ''
  ) t
$function$

-- private.fcp_cfop_ok(p text)
CREATE OR REPLACE FUNCTION private.fcp_cfop_ok(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ select btrim(coalesce(p, '')) ~ '^5[1-9][0-9]{2}$' $function$

-- private.fcp_cst_ok(p text, p_regime text)
CREATE OR REPLACE FUNCTION private.fcp_cst_ok(p text, p_regime text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case p_regime
           when 'csosn'   then btrim(coalesce(p, '')) = any (array['101','102','103','201','202','203','300','400','500','900'])
           when 'cst'     then btrim(coalesce(p, '')) = any (array['00','10','20','30','40','41','50','51','60','70','90'])
           when 'qualquer' then btrim(coalesce(p, '')) = any (array['101','102','103','201','202','203','300','400','500','900',
                                                                   '00','10','20','30','40','41','50','51','60','70','90'])
           else false
         end
$function$

-- private.fcp_ncm_ok(p text)
CREATE OR REPLACE FUNCTION private.fcp_ncm_ok(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select btrim(coalesce(p, '')) ~ '^[0-9]{8}$'
     and btrim(p) <> '00000000'
     and substr(btrim(p), 1, 2) between '01' and '97'
     and substr(btrim(p), 1, 2) <> '77'
$function$

-- private.fcp_pendencias(p_ncm text, p_cfop text, p_cst_csosn text, p_origem text, p_unidade text, p_regime text)
CREATE OR REPLACE FUNCTION private.fcp_pendencias(p_ncm text, p_cfop text, p_cst_csosn text, p_origem text, p_unidade text, p_regime text)
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  -- Regra IDÊNTICA a fcp_ncm_ok / fcp_cfop_ok / fcp_cst_ok, por extenso de propósito (desempenho). Autoteste no fim.
  select array_remove(array[
    case when btrim(coalesce(p_ncm, '')) ~ '^[0-9]{8}$'
              and btrim(p_ncm) <> '00000000'
              and substr(btrim(p_ncm), 1, 2) between '01' and '97'
              and substr(btrim(p_ncm), 1, 2) <> '77'
         then null else 'ncm' end,
    case when btrim(coalesce(p_cfop, '')) ~ '^5[1-9][0-9]{2}$' then null else 'cfop' end,
    case when ((p_regime = 'csosn' or p_regime = 'qualquer')
                 and btrim(coalesce(p_cst_csosn, '')) = any (array['101','102','103','201','202','203','300','400','500','900']))
           or ((p_regime = 'cst' or p_regime = 'qualquer')
                 and btrim(coalesce(p_cst_csosn, '')) = any (array['00','10','20','30','40','41','50','51','60','70','90']))
         then null else 'cst_csosn' end,
    case when btrim(coalesce(p_origem, '')) ~ '^[0-8]$' then null else 'origem' end,
    case when btrim(coalesce(p_unidade, '')) ~ '^[^[:space:]]{1,6}$' then null else 'unidade' end
  ], null)
$function$

-- private.fcp_regime_info(p_empresa uuid)
CREATE OR REPLACE FUNCTION private.fcp_regime_info(p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_crt text; v_existe boolean;
begin
  select true, btrim(coalesce(c.crt, '')) into v_existe, v_crt
    from public.configuracoes_fiscais c
   where c.empresa_id = p_empresa;

  if v_crt = '1' then
    return jsonb_build_object('bloqueado', false, 'regime', 'csosn', 'crt', v_crt);
  elsif v_crt = '3' then
    return jsonb_build_object('bloqueado', false, 'regime', 'cst', 'crt', v_crt);
  end if;
  return jsonb_build_object('bloqueado', false, 'regime', 'qualquer', 'crt', nullif(v_crt, ''),
    'motivo', case when v_existe is distinct from true then 'sem_configuracao_fiscal'
                   when v_crt = '' then 'crt_vazio'
                   when v_crt = '2' then 'crt_2_a_confirmar'
                   else 'crt_nao_suportado' end);
end;
$function$

-- private.fcp_unidade_normalizar(p text)
CREATE OR REPLACE FUNCTION private.fcp_unidade_normalizar(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case upper(btrim(coalesce(p, '')))
           when 'UNID' then 'UN'   when 'UNIDADE' then 'UN'  when 'UND' then 'UN'  when 'UNIDADES' then 'UN'
           when 'CAIXA' then 'CX'  when 'CAIXAS' then 'CX'   when 'CXA' then 'CX'
           when 'FARDO' then 'FD'  when 'FARDOS' then 'FD'   when 'FDO' then 'FD'
           when 'PACOTE' then 'PCT' when 'PACOTES' then 'PCT'
           when 'LITRO' then 'L'   when 'LITROS' then 'L'
           when 'QUILO' then 'KG'  when 'QUILOS' then 'KG'   when 'KILO' then 'KG'
           else upper(btrim(coalesce(p, '')))
         end
$function$

-- private.fcp_unidade_padrao(p text)
CREATE OR REPLACE FUNCTION private.fcp_unidade_padrao(p text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select p = any (array['UN','KG','G','L','ML','CX','PCT','SC','FD','MG','GL','BD','GRF','FR','TB','LT','AMP','BIS',
                        'M','CM','MM','M2','M3','RL','PAR','JG','KIT','CJ','DZ','MIL'])
$function$

-- private.fcp_unidade_sensivel(p_empresa uuid, p_produto uuid, p_pacote boolean, p_granel boolean)
CREATE OR REPLACE FUNCTION private.fcp_unidade_sensivel(p_empresa uuid, p_produto uuid, p_pacote boolean, p_granel boolean)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(p_pacote, false) or coalesce(p_granel, false)
      or exists (select 1 from public.bar_produtos_componentes c
                  where c.empresa_id = p_empresa and c.componente_produto_id = p_produto)
      or exists (select 1 from public.bar_produto_grupo_opcoes o
                  where o.empresa_id = p_empresa and o.produto_id = p_produto)
      or exists (select 1 from public.pacotes_clientes k
                  where k.empresa_id = p_empresa and k.produto_id = p_produto)
$function$

-- private.fiscal_bloquear_desbloqueio()
CREATE OR REPLACE FUNCTION private.fiscal_bloquear_desbloqueio()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  v_old text := old.retorno_provedor #>> '{emissao_tentativa,situacao}';
  v_new text := new.retorno_provedor #>> '{emissao_tentativa,situacao}';
  v_autorizado boolean := coalesce(current_setting('florest.fiscal_liberacao', true), '') = new.id::text;
  v_pend_old boolean := v_old in ('enviando', 'desconhecida', 'denegada');
  v_pend_new boolean := v_new in ('enviando', 'desconhecida', 'denegada');
  v_marca text[] := array['nNF', 'serie', 'cNF', 'tpAmb'];
  m text;
begin
  -- (i) Depois do envio, a identidade fiscal da tentativa é imutável.
  if v_old in ('enviando', 'desconhecida', 'denegada', 'liberada_para_reenvio') and v_new is distinct from 'finalizada' then
    foreach m in array v_marca loop
      if (old.retorno_provedor #>> array['emissao_tentativa', m]) is distinct from (new.retorno_provedor #>> array['emissao_tentativa', m]) then
        raise exception 'FISCAL_IDENTIDADE_IMUTAVEL: % da tentativa do documento % não pode mudar depois do envio.', m, new.id using errcode = 'P0001';
      end if;
    end loop;
    if old.numero is distinct from new.numero or old.serie is distinct from new.serie then
      raise exception 'FISCAL_IDENTIDADE_IMUTAVEL: número/série do documento % não podem mudar depois do envio.', new.id using errcode = 'P0001';
    end if;
  end if;
  -- (ii) Sair de enviando/desconhecida/denegada para liberada_para_reenvio/em_curso (ou apagar o marcador) só pela liberação com evidência.
  if v_pend_old and not v_autorizado and (v_new is null or v_new in ('liberada_para_reenvio', 'em_curso')) then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: o marcador da tentativa do documento % (situação %) não pode ser reaberto sem a liberação com evidência fiscal (fiscal_liberar_tentativa).', new.id, v_old using errcode = 'P0001';
  end if;
  if v_old = 'liberada_para_reenvio' and v_new = 'liberada_para_reenvio' and old.retorno_provedor is distinct from new.retorno_provedor and not v_autorizado
     and (old.retorno_provedor #> '{emissao_tentativa,confirmacao}') is distinct from (new.retorno_provedor #> '{emissao_tentativa,confirmacao}') then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: a confirmação de liberação do documento % não pode ser editada.', new.id using errcode = 'P0001';
  end if;
  if v_old is distinct from 'liberada_para_reenvio' and v_new = 'liberada_para_reenvio' and not v_autorizado then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: o marcador liberada_para_reenvio só pode ser gravado por fiscal_liberar_tentativa (documento %).', new.id using errcode = 'P0001';
  end if;
  -- (iii) Voltar para nao_emitida/rejeitada com tentativa pendente (regra da Migration 36). A liberação autorizada passa.
  if old.status = 'processando' and new.status in ('nao_emitida', 'rejeitada') and v_pend_new then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: o documento fiscal % tem uma tentativa de emissão com situação % e não pode voltar para "%" sem evidência fiscal (Migration 37).',
      new.id, v_new, new.status using errcode = 'P0001';
  end if;
  if old.status = 'processando' and new.status = 'nao_emitida' and v_pend_old and not v_autorizado then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: o documento fiscal % (tentativa %) só volta para "nao_emitida" pela liberação com evidência fiscal.', new.id, v_old using errcode = 'P0001';
  end if;
  -- (iv) Nenhum caminho declara uma NFC-e "autorizada" sem prova (chave com DV válido + protocolo).
  if new.status = 'autorizada' and old.status is distinct from 'autorizada' and v_old is not null
     and (not private.fiscal_chave_valida(new.chave_acesso) or nullif(btrim(coalesce(new.protocolo, '')), '') is null) then
    raise exception 'FISCAL_AUTORIZACAO_SEM_PROVA: o documento % não pode ser marcado como autorizado sem chave de acesso válida e protocolo.', new.id using errcode = 'P0001';
  end if;
  return new;
end $function$

-- private.fiscal_chave_dv(p_base text)
CREATE OR REPLACE FUNCTION private.fiscal_chave_dv(p_base text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare i integer; soma integer := 0; peso integer := 2; resto integer;
begin
  if p_base is null or p_base !~ '^[0-9]{43}$' then return null; end if;
  for i in reverse 43..1 loop
    soma := soma + substr(p_base, i, 1)::integer * peso;
    peso := case when peso = 9 then 2 else peso + 1 end;
  end loop;
  resto := soma % 11;
  return case when resto in (0, 1) then '0' else (11 - resto)::text end;
end $function$

-- private.fiscal_chave_valida(p_chave text)
CREATE OR REPLACE FUNCTION private.fiscal_chave_valida(p_chave text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select p_chave ~ '^[0-9]{44}$' and private.fiscal_chave_dv(left(p_chave, 43)) = right(p_chave, 1);
$function$

-- private.fiscal_config_nova_empresa()
CREATE OR REPLACE FUNCTION private.fiscal_config_nova_empresa()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
  INSERT INTO public.configuracoes_fiscais(empresa_id) VALUES (NEW.id)
  ON CONFLICT (empresa_id) DO NOTHING;
  RETURN NEW;
END $function$

-- private.fiscal_consulta_iniciar(p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION private.fiscal_consulta_iniciar(p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_doc     public.documentos_fiscais%rowtype;
  v_par     public.fiscal_parametros_consulta%rowtype;
  v_cfg     public.configuracoes_fiscais%rowtype;
  v_tent    jsonb;
  v_envios  jsonb;
  v_token   uuid := gen_random_uuid();
  v_hoje    integer;
  v_chaves  jsonb;
  v_xml_pend boolean;
begin
  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = v_empresa and d.tipo_documento = 'nfce';
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  v_xml_pend := v_doc.status = 'autorizada' and v_doc.xml_conteudo is null and v_doc.xml_url is null;
  if not (v_doc.status = 'processando' or v_xml_pend) then
    raise exception 'FISCAL_CONSULTA_DESNECESSARIA: o documento está "%" e não precisa de consulta.', v_doc.status;
  end if;
  select * into v_par from public.fiscal_parametros_consulta;
  select count(*) into v_hoje from public.fiscal_consultas_documento
   where empresa_id = v_empresa and documento_fiscal_id = v_doc.id and dh_consulta > now() - interval '24 hours';
  if v_hoje >= v_par.max_consultas_por_documento_dia then
    raise exception 'FISCAL_CONSULTA_LIMITE: limite de % consultas por documento em 24 horas atingido (cada consulta pode gerar cobrança). Acione o suporte.', v_par.max_consultas_por_documento_dia;
  end if;
  -- lease atômico: uma consulta por documento por vez
  insert into public.fiscal_consulta_locks (documento_fiscal_id, empresa_id, token, expira_em, usuario_id)
  values (v_doc.id, v_empresa, v_token, now() + make_interval(secs => v_par.lease_segundos), auth.uid())
  on conflict (documento_fiscal_id) do update
     set token = excluded.token, expira_em = excluded.expira_em, usuario_id = excluded.usuario_id, empresa_id = excluded.empresa_id
   where public.fiscal_consulta_locks.expira_em < now();
  if not exists (select 1 from public.fiscal_consulta_locks l where l.documento_fiscal_id = v_doc.id and l.token = v_token) then
    raise exception 'FISCAL_CONSULTA_EM_ANDAMENTO: já existe uma consulta em andamento para este documento. Aguarde alguns segundos.';
  end if;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  v_tent   := case when jsonb_typeof(v_doc.retorno_provedor -> 'emissao_tentativa') = 'object' then v_doc.retorno_provedor -> 'emissao_tentativa' else '{}'::jsonb end;
  v_envios := case when jsonb_typeof(v_tent -> 'envios') = 'array' then v_tent -> 'envios' else '[]'::jsonb end;
  select coalesce(jsonb_agg(distinct e ->> 'chave_prevista'), '[]'::jsonb) into v_chaves
    from jsonb_array_elements(v_envios) e where private.fiscal_chave_valida(e ->> 'chave_prevista');
  return jsonb_build_object(
    'lock_token', v_token,
    'empresa_id', v_empresa,
    'documento_fiscal_id', v_doc.id,
    'status', v_doc.status,
    'numero', v_doc.numero, 'serie', v_doc.serie,
    'cNF', v_tent ->> 'cNF',
    'tp_amb', coalesce(v_tent ->> 'tpAmb', v_doc.tp_ambiente),
    'situacao_marcador', v_tent ->> 'situacao',
    'categoria_ultima_falha', v_tent ->> 'categoria',
    'envio_iniciado_em', v_tent ->> 'envio_iniciado_em',
    'envios', v_envios,
    'chaves_candidatas', v_chaves,
    'chave_registrada', v_doc.chave_acesso,
    'protocolo', v_doc.protocolo,
    'id_dfe', v_doc.id_dfe,
    'xml_pendente', v_xml_pend,
    'cnpj_emitente', regexp_replace(coalesce(v_cfg.cnpj, ''), '\D', '', 'g'),
    'uf', v_cfg.uf,
    'parametros', jsonb_build_object(
      'aceitar_rejeicao_dadosjah', v_par.aceitar_rejeicao_dadosjah,
      'chave_prevista_validada', v_par.chave_prevista_validada));
end $function$

-- private.fiscal_consulta_iniciar_emp(p_empresa uuid, p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION private.fiscal_consulta_iniciar_emp(p_empresa uuid, p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := p_empresa;
  v_doc     public.documentos_fiscais%rowtype;
  v_par     public.fiscal_parametros_consulta%rowtype;
  v_cfg     public.configuracoes_fiscais%rowtype;
  v_tent    jsonb;
  v_envios  jsonb;
  v_token   uuid := gen_random_uuid();
  v_hoje    integer;
  v_chaves  jsonb;
  v_xml_pend boolean;
begin
  select * into v_doc from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id and d.empresa_id = v_empresa and d.tipo_documento = 'nfce';
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  v_xml_pend := v_doc.status = 'autorizada' and v_doc.xml_conteudo is null and v_doc.xml_url is null;
  if not (v_doc.status = 'processando' or v_xml_pend) then
    raise exception 'FISCAL_CONSULTA_DESNECESSARIA: o documento está "%" e não precisa de consulta.', v_doc.status;
  end if;
  select * into v_par from public.fiscal_parametros_consulta;
  select count(*) into v_hoje from public.fiscal_consultas_documento
   where empresa_id = v_empresa and documento_fiscal_id = v_doc.id and dh_consulta > now() - interval '24 hours';
  if v_hoje >= v_par.max_consultas_por_documento_dia then
    raise exception 'FISCAL_CONSULTA_LIMITE: limite de % consultas por documento em 24 horas atingido (cada consulta pode gerar cobrança). Acione o suporte.', v_par.max_consultas_por_documento_dia;
  end if;
  -- lease atômico: uma consulta por documento por vez
  insert into public.fiscal_consulta_locks (documento_fiscal_id, empresa_id, token, expira_em, usuario_id)
  values (v_doc.id, v_empresa, v_token, now() + make_interval(secs => v_par.lease_segundos), null)
  on conflict (documento_fiscal_id) do update
     set token = excluded.token, expira_em = excluded.expira_em, usuario_id = excluded.usuario_id, empresa_id = excluded.empresa_id
   where public.fiscal_consulta_locks.expira_em < now();
  if not exists (select 1 from public.fiscal_consulta_locks l where l.documento_fiscal_id = v_doc.id and l.token = v_token) then
    raise exception 'FISCAL_CONSULTA_EM_ANDAMENTO: já existe uma consulta em andamento para este documento. Aguarde alguns segundos.';
  end if;
  select * into v_cfg from public.configuracoes_fiscais c where c.empresa_id = v_empresa;
  v_tent   := case when jsonb_typeof(v_doc.retorno_provedor -> 'emissao_tentativa') = 'object' then v_doc.retorno_provedor -> 'emissao_tentativa' else '{}'::jsonb end;
  v_envios := case when jsonb_typeof(v_tent -> 'envios') = 'array' then v_tent -> 'envios' else '[]'::jsonb end;
  select coalesce(jsonb_agg(distinct e ->> 'chave_prevista'), '[]'::jsonb) into v_chaves
    from jsonb_array_elements(v_envios) e where private.fiscal_chave_valida(e ->> 'chave_prevista');
  return jsonb_build_object(
    'lock_token', v_token,
    'empresa_id', v_empresa,
    'documento_fiscal_id', v_doc.id,
    'status', v_doc.status,
    'numero', v_doc.numero, 'serie', v_doc.serie,
    'cNF', v_tent ->> 'cNF',
    'tp_amb', coalesce(v_tent ->> 'tpAmb', v_doc.tp_ambiente),
    'situacao_marcador', v_tent ->> 'situacao',
    'categoria_ultima_falha', v_tent ->> 'categoria',
    'envio_iniciado_em', v_tent ->> 'envio_iniciado_em',
    'envios', v_envios,
    'chaves_candidatas', v_chaves,
    'chave_registrada', v_doc.chave_acesso,
    'protocolo', v_doc.protocolo,
    'id_dfe', v_doc.id_dfe,
    'xml_pendente', v_xml_pend,
    'cnpj_emitente', regexp_replace(coalesce(v_cfg.cnpj, ''), '\D', '', 'g'),
    'uf', v_cfg.uf,
    'parametros', jsonb_build_object(
      'aceitar_rejeicao_dadosjah', v_par.aceitar_rejeicao_dadosjah,
      'chave_prevista_validada', v_par.chave_prevista_validada));
end $function$

-- private.fiscal_consultas_append_only()
CREATE OR REPLACE FUNCTION private.fiscal_consultas_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'FISCAL_CONSULTA_IMUTAVEL: o histórico de consultas fiscais não pode ser alterado.' using errcode = 'P0001';
  end if;
  -- DELETE só é aceito quando vem em cascata (exclusão da empresa/documento): trigger aninhado (profundidade > 1).
  if pg_trigger_depth() <= 1 then
    raise exception 'FISCAL_CONSULTA_IMUTAVEL: o histórico de consultas fiscais não pode ser apagado.' using errcode = 'P0001';
  end if;
  return old;
end $function$

-- private.fiscal_ctg_auto_encerrar()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_auto_encerrar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ctg public.fiscal_contingencias%rowtype; v_rec integer;
begin
  select * into v_ctg from public.fiscal_contingencias k where k.id = new.contingencia_id and k.empresa_id = new.empresa_id for update;
  if not found or v_ctg.status <> 'ativa' or not v_ctg.automatica then return new; end if;
  if not (select p.encerrar_automatica from public.fiscal_contingencia_parametros p) then return new; end if;
  if exists (select 1 from public.fiscal_contingencia_documentos c
              where c.empresa_id = new.empresa_id and c.contingencia_id = new.contingencia_id and c.status not in ('autorizado', 'descartado')) then
    return new;
  end if;
  update public.fiscal_contingencias set status = 'encerrada', dh_fim = now(), encerrada_por = null,
         obs_encerramento = 'Encerramento automatico: todas as NFC-e do episodio foram autorizadas pela SEFAZ.'
   where id = v_ctg.id;
  v_rec := private.fiscal_ctg_reconciliacao_gerar(new.empresa_id, v_ctg.id);
  perform private.fiscal_ctg_log(new.empresa_id, v_ctg.id, null, 'encerramento', 'sucesso', 'dadosjah', null, null, null, null,
    jsonb_build_object('automatico', true, 'reconciliacao_gerada', v_rec), null);
  return new;
end $function$

-- private.fiscal_ctg_backoff(p_tentativas integer)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_backoff(p_tentativas integer)
 RETURNS integer
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select least(p.backoff_max_segundos::numeric, p.backoff_base_segundos * power(2, least(greatest(coalesce(p_tentativas, 1) - 1, 0), 12)))::integer
  from public.fiscal_contingencia_parametros p;
$function$

-- private.fiscal_ctg_cuf(p_uf text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_cuf(p_uf text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case upper(btrim(coalesce(p_uf, ''))) when 'MG' then '31' else null end;
$function$

-- private.fiscal_ctg_dh_texto(p_ts timestamp with time zone)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_dh_texto(p_ts timestamp with time zone)
 RETURNS text
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select to_char(p_ts at time zone 'America/Sao_Paulo', 'YYYY-MM-DD"T"HH24:MI:SS')
         || case when o < interval '0' then '-' else '+' end
         || to_char((abs(extract(epoch from o))::int) / 3600, 'FM00') || ':'
         || to_char(((abs(extract(epoch from o))::int) % 3600) / 60, 'FM00')
    from (select (p_ts at time zone 'America/Sao_Paulo') - (p_ts at time zone 'UTC') as o) z;
$function$

-- private.fiscal_ctg_doc_protege()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_doc_protege()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'DELETE' then
    if pg_trigger_depth() <= 1 then
      raise exception 'FISCAL_CTG_IMUTAVEL: documento em contingência não pode ser apagado (a numeração está consumida).' using errcode = 'P0001';
    end if;
    return old;
  end if;
  if tg_op = 'INSERT' then
    if not private.fiscal_chave_valida(new.chave_acesso) then
      raise exception 'FISCAL_CTG_CHAVE_INVALIDA: chave de acesso com dígito verificador inválido.' using errcode = 'P0001';
    end if;
    if new.status <> 'preparando' then
      raise exception 'FISCAL_CTG_ESTADO: documento em contingência nasce em "preparando".' using errcode = 'P0001';
    end if;
    return new;
  end if;
  if new.empresa_id is distinct from old.empresa_id or new.contingencia_id is distinct from old.contingencia_id
     or new.documento_fiscal_id is distinct from old.documento_fiscal_id or new.venda_id is distinct from old.venda_id
     or new.tp_amb is distinct from old.tp_amb or new.serie is distinct from old.serie or new.numero is distinct from old.numero
     or new.c_nf is distinct from old.c_nf or new.chave_acesso is distinct from old.chave_acesso
     or new.dh_emissao is distinct from old.dh_emissao or new.dh_cont is distinct from old.dh_cont
     or new.x_just is distinct from old.x_just or new.valor_total is distinct from old.valor_total
     or new.prazo_transmissao is distinct from old.prazo_transmissao or new.motor is distinct from old.motor then
    raise exception 'FISCAL_CTG_IMUTAVEL: número, série, chave, cNF, dhEmi, dhCont, xJust, valor e prazo do documento % não podem mudar.', old.id using errcode = 'P0001';
  end if;
  if old.identidade_sha256 is not null and new.identidade_sha256 is distinct from old.identidade_sha256 then
    raise exception 'FISCAL_CTG_IMUTAVEL: a identidade fiscal (emitente, destinatário, valores, datas) do documento % não pode mudar (art. 43 p.u.).', old.id using errcode = 'P0001';
  end if;
  if new.status is distinct from old.status and not private.fiscal_ctg_transicao_ok(old.status, new.status) then
    raise exception 'FISCAL_CTG_ESTADO: transição % -> % não é permitida para o documento %.', old.status, new.status, old.id using errcode = 'P0001';
  end if;
  if old.danfe_impresso_em is not null and new.danfe_impresso_em is distinct from old.danfe_impresso_em then
    raise exception 'FISCAL_CTG_IMUTAVEL: a data da primeira impressão do DANFE não pode mudar.' using errcode = 'P0001';
  end if;
  if old.xml_assinado is not null and new.xml_assinado is distinct from old.xml_assinado and new.status <> 'preparado' then
    raise exception 'FISCAL_CTG_IMUTAVEL: o XML só pode ser substituído numa regeneração (art. 43 p.u.).' using errcode = 'P0001';
  end if;
  new.atualizado_em := now();
  return new;
end $function$

-- private.fiscal_ctg_falha_tecnica(p_tent jsonb)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_falha_tecnica(p_tent jsonb)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case
    when jsonb_typeof(p_tent) is distinct from 'object' then null
    when p_tent ->> 'situacao' not in ('desconhecida', 'liberada_para_reenvio') then null
    when p_tent ->> 'categoria' = 'falha_transporte' then 'falha_comunicacao_provedor'
    when p_tent ->> 'categoria' = 'falha_http' and (p_tent ->> 'desfecho_codigo' = 'http_5xx' or p_tent ->> 'indicio' = 'rede') then 'falha_comunicacao_provedor'
    when p_tent ->> 'categoria' = 'servico' then 'indisponibilidade_sefaz'
    else null end;
$function$

-- private.fiscal_ctg_guard_reserva(p_empresa uuid, p_doc uuid, p_tp_amb text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_guard_reserva(p_empresa uuid, p_doc uuid, p_tp_amb text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if exists (select 1 from public.fiscal_contingencia_documentos c
              where c.empresa_id = p_empresa and c.documento_fiscal_id = p_doc and c.status <> 'descartado') then
    raise exception 'FISCAL_DOC_EM_CONTINGENCIA: esta NFC-e está em contingência offline (tpEmis=9) e NÃO pode ser emitida pelo caminho normal. Use a tela Fiscal > Notas em contingência.'
      using errcode = 'P0001';
  end if;
  if coalesce(current_setting('florest.fiscal_ctg_reserva', true), '') = p_doc::text then
    return;
  end if;
  if (select p.bloquear_emissao_normal from public.fiscal_contingencia_parametros p)
     and exists (select 1 from public.fiscal_contingencias k
                  where k.empresa_id = p_empresa and k.tipo_documento = 'nfce' and k.tp_amb = p_tp_amb and k.status = 'ativa') then
    raise exception 'FISCAL_CONTINGENCIA_ATIVA: há contingência offline de NFC-e ATIVA para este ambiente. A emissão normal está suspensa: emita em contingência ou encerre a contingência em Fiscal > Notas em contingência quando o problema técnico cessar.'
      using errcode = 'P0001';
  end if;
end $function$

-- private.fiscal_ctg_identidade(p_d fiscal_contingencia_documentos)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_identidade(p_d fiscal_contingencia_documentos)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select jsonb_build_object(
    'ctg_documento_id', p_d.id, 'contingencia_id', p_d.contingencia_id, 'documento_fiscal_id', p_d.documento_fiscal_id,
    'status', p_d.status, 'tpEmis', '9', 'tpAmb', p_d.tp_amb, 'mod', '65', 'serie', p_d.serie, 'nNF', p_d.numero, 'cNF', p_d.c_nf,
    'chave_acesso', p_d.chave_acesso, 'dhEmi', private.fiscal_ctg_dh_texto(p_d.dh_emissao), 'dhCont', private.fiscal_ctg_dh_texto(p_d.dh_cont),
    'xJust', p_d.x_just, 'vNF', p_d.valor_total, 'prazo_transmissao', p_d.prazo_transmissao, 'motor', p_d.motor,
    'regeneracoes', p_d.regeneracoes);
$function$

-- private.fiscal_ctg_log(p_empresa uuid, p_ctg uuid, p_doc uuid, p_tipo text, p_resultado text, p_motor text, p_http integer, p_cstat text, p_xmotivo text, p_nprot text, p_detalhe jsonb, p_dispositivo text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_log(p_empresa uuid, p_ctg uuid, p_doc uuid, p_tipo text, p_resultado text, p_motor text, p_http integer, p_cstat text, p_xmotivo text, p_nprot text, p_detalhe jsonb, p_dispositivo text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.fiscal_contingencia_tentativas
    (empresa_id, contingencia_id, ctg_documento_id, tipo, resultado, motor, http_status, c_stat, x_motivo, n_prot, detalhe, usuario_id, dispositivo)
  values (p_empresa, p_ctg, p_doc, p_tipo, p_resultado, p_motor, p_http, nullif(p_cstat, ''), left(p_xmotivo, 300),
          nullif(p_nprot, ''), coalesce(p_detalhe, '{}'::jsonb), (select auth.uid()), left(p_dispositivo, 80));
end $function$

-- private.fiscal_ctg_modo_post()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_modo_post()
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p.motor_ativo = 'dadosjah' and coalesce((p.capacidades ->> 'emissao_post_tpemis9')::boolean, false)
  from public.fiscal_contingencia_parametros p;
$function$

-- private.fiscal_ctg_montar_chave(p_cuf text, p_aamm text, p_cnpj text, p_serie integer, p_nnf integer, p_cnf text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_montar_chave(p_cuf text, p_aamm text, p_cnpj text, p_serie integer, p_nnf integer, p_cnf text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v_base text;
begin
  if p_cuf !~ '^[0-9]{2}$' or p_aamm !~ '^[0-9]{4}$' or p_cnpj !~ '^[0-9]{14}$' or p_serie not between 0 and 999
     or p_nnf not between 1 and 999999999 or p_cnf !~ '^[0-9]{8}$' then
    raise exception 'Parâmetros inválidos para montar a chave de acesso.';
  end if;
  v_base := p_cuf || p_aamm || p_cnpj || '65' || lpad(p_serie::text, 3, '0') || lpad(p_nnf::text, 9, '0') || '9' || p_cnf;
  return v_base || private.fiscal_chave_dv(v_base);
end $function$

-- private.fiscal_ctg_motor_apto()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_motor_apto()
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select case p.motor_ativo
    when 'dadosjah' then coalesce(
        ((p.capacidades ->> 'tpemis9_xml')::boolean and (p.capacidades ->> 'assinatura')::boolean
         and (p.capacidades ->> 'qr_v3_offline')::boolean and (p.capacidades ->> 'transmissao_xml_assinado')::boolean
         and (p.capacidades ->> 'consulta_chave')::boolean)
        or ((p.capacidades ->> 'emissao_post_tpemis9')::boolean and (p.capacidades ->> 'consulta_chave')::boolean), false)
    when 'local'    then coalesce((p.capacidades ->> 'tpemis9_xml')::boolean and (p.capacidades ->> 'assinatura')::boolean
                         and (p.capacidades ->> 'qr_v3_offline')::boolean and (p.capacidades ->> 'transmissao_xml_assinado')::boolean
                         and (p.capacidades ->> 'consulta_chave')::boolean, false)
    else false end
  from public.fiscal_contingencia_parametros p;
$function$

-- private.fiscal_ctg_parametros_historico()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_parametros_historico()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  new.atualizado_em := now();
  insert into public.fiscal_contingencia_parametros_historico (antes, depois) values (to_jsonb(old), to_jsonb(new));
  return new;
end $function$

-- private.fiscal_ctg_prazo(p_ts timestamp with time zone, p_uf text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_prazo(p_ts timestamp with time zone, p_uf text)
 RETURNS timestamp with time zone
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_modo text; v_d date; v_i integer := 0;
begin
  select prazo_modo into v_modo from public.fiscal_contingencia_parametros;
  if v_modo = '24_horas' then return p_ts + interval '24 hours'; end if;
  v_d := (p_ts at time zone 'America/Sao_Paulo')::date;
  loop
    v_d := v_d + 1;
    v_i := v_i + 1;
    exit when v_i > 20 or (extract(isodow from v_d) < 6
      and not exists (select 1 from public.fiscal_dias_nao_uteis n where n.data = v_d and n.uf in (upper(coalesce(p_uf, '')), 'BR')));
  end loop;
  return ((v_d + 1)::timestamp - interval '1 second') at time zone 'America/Sao_Paulo';
end $function$

-- private.fiscal_ctg_reconciliacao_gerar(p_empresa uuid, p_ctg uuid)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_reconciliacao_gerar(p_empresa uuid, p_ctg uuid)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_ctg public.fiscal_contingencias%rowtype; n1 integer := 0; n2 integer := 0; n3 integer := 0;
begin
  select * into v_ctg from public.fiscal_contingencias k where k.id = p_ctg and k.empresa_id = p_empresa;
  if not found then raise exception 'Contingência não encontrada.'; end if;

  -- (art. 44) notas normais enviadas e SEM resposta conclusiva: consultar antes de qualquer outra providência.
  insert into public.fiscal_contingencia_reconciliacao (empresa_id, contingencia_id, tipo, documento_fiscal_id, tp_amb, serie, numero_ini, numero_fim, acao_sugerida)
  select p_empresa, p_ctg, 'nota_normal_sem_retorno', d.id, v_ctg.tp_amb, d.serie, d.numero::int, d.numero::int, 'consultar'
    from public.documentos_fiscais d
   where d.empresa_id = p_empresa and d.tipo_documento = 'nfce' and d.status = 'processando'
     and (d.retorno_provedor #>> '{emissao_tentativa,situacao}') in ('enviando', 'desconhecida')
     and (d.retorno_provedor #>> '{emissao_tentativa,tpAmb}') = v_ctg.tp_amb
     and coalesce(d.retorno_provedor #>> '{emissao_tentativa,modo}', '') <> 'contingencia'
     and d.numero ~ '^[0-9]{1,9}$' and d.serie ~ '^[0-9]{1,3}$'
  on conflict do nothing;
  get diagnostics n1 = row_count;

  -- (art. 41) números consumidos por documento de contingência NUNCA impresso: candidatos a inutilização.
  insert into public.fiscal_contingencia_reconciliacao (empresa_id, contingencia_id, tipo, documento_fiscal_id, tp_amb, serie, numero_ini, numero_fim, acao_sugerida)
  select p_empresa, p_ctg, 'numero_descartado', c.documento_fiscal_id, c.tp_amb, c.serie, c.numero, c.numero, 'inutilizar_art41'
    from public.fiscal_contingencia_documentos c
   where c.empresa_id = p_empresa and c.contingencia_id = p_ctg and c.status = 'descartado' and c.danfe_impresso_em is null
  on conflict do nothing;
  get diagnostics n2 = row_count;

  -- lacunas de numeração dentro da faixa usada no episódio (somente numeração SEM nenhum documento no ERP).
  with rng as (
    select c.serie, c.tp_amb, min(c.numero) mn, max(c.numero) mx
      from public.fiscal_contingencia_documentos c
     where c.empresa_id = p_empresa and c.contingencia_id = p_ctg group by c.serie, c.tp_amb
    having max(c.numero) - min(c.numero) <= 20000),
  nums as (select r.serie, r.tp_amb, g.n from rng r cross join lateral generate_series(r.mn, r.mx) g(n)),
  falt as (
    select n.serie, n.tp_amb, n.n from nums n
     where not exists (
       select 1 from public.documentos_fiscais d
        where d.empresa_id = p_empresa and d.tipo_documento = 'nfce' and d.serie = n.serie and d.numero = n.n::text
          and d.status in ('processando', 'autorizada', 'nao_emitida', 'cancelada')
          and coalesce(d.tp_ambiente, d.retorno_provedor #>> '{emissao_tentativa,tpAmb}', '') in (n.tp_amb, ''))
       and not exists (select 1 from public.fiscal_contingencia_documentos c2
                        where c2.empresa_id = p_empresa and c2.serie = n.serie and c2.numero = n.n and c2.tp_amb = n.tp_amb)),
  isl as (select f.*, f.n - row_number() over (partition by f.serie, f.tp_amb order by f.n) as grp from falt f)
  insert into public.fiscal_contingencia_reconciliacao (empresa_id, contingencia_id, tipo, tp_amb, serie, numero_ini, numero_fim, acao_sugerida)
  select p_empresa, p_ctg, 'lacuna_numeracao', i.tp_amb, i.serie, min(i.n), max(i.n), 'inutilizar_art41'
    from isl i group by i.serie, i.tp_amb, i.grp
  on conflict do nothing;
  get diagnostics n3 = row_count;

  if n1 + n2 + n3 > 0 then
    perform private.fiscal_ctg_log(p_empresa, p_ctg, null, 'reconciliacao', 'info', 'manual', null, null, null, null,
      jsonb_build_object('notas_sem_retorno', n1, 'numeros_descartados', n2, 'lacunas', n3), null);
  end if;
  return n1 + n2 + n3;
end $function$

-- private.fiscal_ctg_sync_documento()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_sync_documento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_c public.fiscal_contingencia_documentos%rowtype;
begin
  select * into v_c from public.fiscal_contingencia_documentos c
   where c.empresa_id = new.empresa_id and c.documento_fiscal_id = new.id and c.status in ('resultado_desconhecido', 'danfe_impresso', 'transmitindo');
  if not found then return new; end if;
  if new.chave_acesso is distinct from v_c.chave_acesso or new.protocolo is null or new.protocolo !~ '^[0-9]{10,20}$' then
    perform private.fiscal_ctg_log(new.empresa_id, v_c.contingencia_id, v_c.id, 'consulta', 'resultado_desconhecido', 'manual', null, null, null, null,
      jsonb_build_object('divergencia', 'documento autorizado com chave/protocolo que nao conferem com a chave congelada da contingencia'), null);
    return new;
  end if;
  update public.fiscal_contingencia_documentos
     set status = 'autorizado', protocolo = new.protocolo,
         c_stat = case when new.c_stat ~ '^[0-9]{1,4}$' then new.c_stat else c_stat end,
         dh_autorizacao = coalesce(new.dh_recebimento, now()), lease_token = null, lease_expira = null,
         fora_de_prazo = (now() > prazo_transmissao) or coalesce(new.c_stat = '150', false)
   where id = v_c.id;
  perform private.fiscal_ctg_log(new.empresa_id, v_c.contingencia_id, v_c.id, 'consulta', 'sucesso', 'manual', null, new.c_stat, null, new.protocolo,
    jsonb_build_object('origem', 'documento_fiscal_autorizado_por_conciliacao'), null);
  return new;
end $function$

-- private.fiscal_ctg_tentativas_append_only()
CREATE OR REPLACE FUNCTION private.fiscal_ctg_tentativas_append_only()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'FISCAL_CTG_IMUTAVEL: o histórico de tentativas não pode ser alterado.' using errcode = 'P0001';
  end if;
  if pg_trigger_depth() <= 1 then
    raise exception 'FISCAL_CTG_IMUTAVEL: o histórico de tentativas não pode ser apagado.' using errcode = 'P0001';
  end if;
  return old;
end $function$

-- private.fiscal_ctg_transicao_ok(p_de text, p_para text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_transicao_ok(p_de text, p_para text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select (p_de, p_para) in (
    ('preparando', 'preparado'), ('preparando', 'descartado'), ('preparando', 'transmitindo'),
    ('preparado', 'danfe_impresso'), ('preparado', 'descartado'), ('preparado', 'transmitindo'),
    ('danfe_impresso', 'transmitindo'), ('danfe_impresso', 'autorizado'), ('danfe_impresso', 'rejeitado'), ('danfe_impresso', 'denegado'),
    ('transmitindo', 'autorizado'), ('transmitindo', 'rejeitado'), ('transmitindo', 'denegado'),
    ('transmitindo', 'resultado_desconhecido'), ('transmitindo', 'danfe_impresso'), ('transmitindo', 'preparado'),
    ('transmitindo', 'preparando'),
    ('resultado_desconhecido', 'transmitindo'), ('resultado_desconhecido', 'autorizado'),
    ('resultado_desconhecido', 'rejeitado'), ('resultado_desconhecido', 'denegado'),
    ('rejeitado', 'preparando'));
$function$

-- private.fiscal_ctg_xjust_valida(p_x text)
CREATE OR REPLACE FUNCTION private.fiscal_ctg_xjust_valida(p_x text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select p_x is not null
     and char_length(p_x) between 15 and 256
     and p_x = btrim(p_x)
     and p_x !~ '\s{2,}'
     and p_x !~ '[^ -~ -ÿ]'
     and p_x !~ '[<>&"'']';
$function$

-- private.fiscal_emissao_caixa_ler()
CREATE OR REPLACE FUNCTION private.fiscal_emissao_caixa_ler()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid; habilitada boolean;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Autenticação necessária.' USING ERRCODE='42501'; END IF;
  e := private.empresa_id_ativa();
  IF e IS NULL OR NOT private.perm_alguma(ARRAY['configuracoes','fiscal','pdv','bar_caixa','gastronomia_caixa']) THEN
    RAISE EXCEPTION 'Sem permissão para consultar a configuração fiscal do caixa.' USING ERRCODE='42501';
  END IF;
  SELECT c.emite_nota_fiscal INTO habilitada FROM public.configuracoes_fiscais c WHERE c.empresa_id=e;
  RETURN jsonb_build_object('empresa_id',e,'emite_nota_fiscal',coalesce(habilitada,true));
END $function$

-- private.fiscal_emitir_nota(p_venda_id uuid)
CREATE OR REPLACE FUNCTION private.fiscal_emitir_nota(p_venda_id uuid)
 RETURNS SETOF documentos_fiscais
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare

  v_empresa uuid := private.exigir_empresa_ativa();

  v_tem_prod boolean;

  v_tem_serv boolean;

  v_val_prod numeric;

  v_val_serv numeric;

begin

  perform 1 from public.vendas v where v.id = p_venda_id and v.empresa_id = v_empresa;

  if not found then

    raise exception 'Venda não encontrada.';

  end if;

  select coalesce(bool_or(p.tipo_fiscal <> 'servico'), false), coalesce(bool_or(p.tipo_fiscal = 'servico'), false),

         coalesce(sum(i.subtotal) filter (where p.tipo_fiscal <> 'servico'), 0),

         coalesce(sum(i.subtotal) filter (where p.tipo_fiscal = 'servico'), 0)

    into v_tem_prod, v_tem_serv, v_val_prod, v_val_serv

    from public.itens_venda i

    join public.produtos p on p.id = i.produto_id and p.empresa_id = i.empresa_id

   where i.venda_id = p_venda_id and i.empresa_id = v_empresa;

  if v_tem_prod then

    insert into public.documentos_fiscais (empresa_id, venda_id, tipo_documento, valor)

    values (v_empresa, p_venda_id, 'nfce', v_val_prod)

    on conflict (venda_id, tipo_documento) where status not in ('cancelada', 'rejeitada') do nothing;

  end if;

  if v_tem_serv then

    insert into public.documentos_fiscais (empresa_id, venda_id, tipo_documento, valor)

    values (v_empresa, p_venda_id, 'nfse', v_val_serv)

    on conflict (venda_id, tipo_documento) where status not in ('cancelada', 'rejeitada') do nothing;

  end if;

  return query

    select d.* from public.documentos_fiscais d

     where d.venda_id = p_venda_id and d.empresa_id = v_empresa

     order by d.created_at, d.id;

end;

$function$

-- private.fiscal_inicializar_contador(p_tipo_documento text, p_serie text, p_ultimo_numero integer)
CREATE OR REPLACE FUNCTION private.fiscal_inicializar_contador(p_tipo_documento text, p_serie text, p_ultimo_numero integer)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$

declare

  v_empresa uuid := private.exigir_empresa_ativa();

  v_serie   text := btrim(coalesce(p_serie, ''));

  v_result  integer;

begin

  if p_tipo_documento is null or p_tipo_documento not in ('nfce', 'nfse', 'nfe') then

    raise exception 'Tipo de documento fiscal inválido.';

  end if;

  if v_serie = '' then

    raise exception 'Informe a série.';

  end if;

  if p_ultimo_numero is null or p_ultimo_numero < 0 then

    raise exception 'Informe um número válido.';

  end if;

  insert into public.contadores_fiscais as c (empresa_id, tipo_documento, serie, ultimo_numero)

  values (v_empresa, p_tipo_documento, v_serie, p_ultimo_numero)

  on conflict (empresa_id, tipo_documento, serie)

  do update set ultimo_numero = greatest(c.ultimo_numero, excluded.ultimo_numero), atualizado_em = now()

  returning c.ultimo_numero into v_result;

  return v_result;

end;

$function$

-- private.fiscal_liberacao_avaliar(p_empresa uuid, p_documento_fiscal_id uuid)
CREATE OR REPLACE FUNCTION private.fiscal_liberacao_avaliar(p_empresa uuid, p_documento_fiscal_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_doc public.documentos_fiscais%rowtype; v_par public.fiscal_parametros_consulta%rowtype;
  v_tent jsonb; v_envios jsonb; v_motivos text[] := '{}'; v_chave text; v_ult_envio timestamptz; v_ini timestamptz;
  v_ok_chaves integer := 0; v_total_chaves integer := 0; v_n integer; v_ultimo timestamptz; r record; v_aguardar timestamptz;
begin
  select * into v_doc from public.documentos_fiscais d where d.id = p_documento_fiscal_id and d.empresa_id = p_empresa and d.tipo_documento = 'nfce';
  if not found then return jsonb_build_object('elegivel', false, 'motivos', jsonb_build_array('documento_nao_encontrado')); end if;
  select * into v_par from public.fiscal_parametros_consulta;
  v_tent   := case when jsonb_typeof(v_doc.retorno_provedor -> 'emissao_tentativa') = 'object' then v_doc.retorno_provedor -> 'emissao_tentativa' else '{}'::jsonb end;
  v_envios := case when jsonb_typeof(v_tent -> 'envios') = 'array' then v_tent -> 'envios' else '[]'::jsonb end;

  if v_doc.status <> 'processando' then v_motivos := array_append(v_motivos, 'documento_nao_esta_bloqueado'::text); end if;
  if v_tent ->> 'situacao' = 'denegada' then v_motivos := array_append(v_motivos, 'denegada_nunca_libera'::text);
  elsif v_tent ->> 'situacao' not in ('enviando', 'desconhecida') or v_tent ->> 'situacao' is null then v_motivos := array_append(v_motivos, 'situacao_do_marcador_nao_liberavel'::text); end if;
  if v_doc.chave_acesso is not null or v_doc.protocolo is not null or v_doc.id_dfe is not null then v_motivos := array_append(v_motivos, 'documento_tem_chave_protocolo_ou_id_dfe'::text); end if;
  if not v_par.chave_prevista_validada then v_motivos := array_append(v_motivos, 'chave_prevista_nao_validada_com_a_dados_jah'::text); end if;
  if jsonb_array_length(v_envios) = 0 then v_motivos := array_append(v_motivos, 'tentativa_sem_chave_prevista_registrada'::text); end if;
  if exists (select 1 from jsonb_array_elements(v_envios) e where not private.fiscal_chave_valida(e ->> 'chave_prevista')) then
    v_motivos := array_append(v_motivos, 'envio_sem_chave_prevista_valida'::text);
  end if;
  if exists (select 1 from public.fiscal_consultas_documento c where c.empresa_id = p_empresa and c.documento_fiscal_id = v_doc.id
              and c.classe in ('autorizada', 'cancelada', 'denegada')) then
    v_motivos := array_append(v_motivos, 'consulta_encontrou_a_nota'::text);
  end if;
  select max((e ->> 'envio_iniciado_em')::timestamptz) into v_ult_envio from jsonb_array_elements(v_envios) e;
  if v_ult_envio is null then v_motivos := array_append(v_motivos, 'sem_data_de_envio'::text); end if;
  if v_ult_envio is not null and exists (select 1 from public.fiscal_consultas_documento c where c.empresa_id = p_empresa
       and c.documento_fiscal_id = v_doc.id and c.classe = 'em_processamento' and c.dh_consulta >= v_ult_envio) then
    v_motivos := array_append(v_motivos, 'consulta_indica_processamento_em_andamento'::text);
  end if;

  if v_ult_envio is not null then
    v_ini := v_ult_envio + make_interval(secs => v_par.janela_minima_segundos);
    if now() < v_ini then v_motivos := array_append(v_motivos, 'janela_minima_nao_decorrida'::text); v_aguardar := v_ini; end if;
    for v_chave in select distinct e ->> 'chave_prevista' from jsonb_array_elements(v_envios) e where private.fiscal_chave_valida(e ->> 'chave_prevista') loop
      v_total_chaves := v_total_chaves + 1; v_n := 0; v_ultimo := null;
      for r in select c.dh_consulta from public.fiscal_consultas_documento c
                where c.empresa_id = p_empresa and c.documento_fiscal_id = v_doc.id and c.classe = 'nao_encontrada'
                  and c.origem = 'sefaz_direta' and c.c_stat = '217' and c.chave_consultada = v_chave
                  and c.tp_amb = coalesce(v_tent ->> 'tpAmb', v_doc.tp_ambiente) and c.dh_consulta >= v_ini
                order by c.dh_consulta loop
        if v_ultimo is null or r.dh_consulta >= v_ultimo + make_interval(secs => v_par.intervalo_entre_negativas_segundos) then
          v_n := v_n + 1; v_ultimo := r.dh_consulta;
        end if;
      end loop;
      if v_n >= v_par.negativas_minimas then v_ok_chaves := v_ok_chaves + 1; end if;
    end loop;
    if v_total_chaves = 0 or v_ok_chaves < v_total_chaves then v_motivos := array_append(v_motivos, 'consultas_negativas_insuficientes'::text); end if;
  end if;
  return jsonb_build_object('elegivel', cardinality(v_motivos) = 0, 'motivos', to_jsonb(v_motivos),
    'chaves_total', v_total_chaves, 'chaves_com_evidencia', v_ok_chaves,
    'negativas_exigidas', v_par.negativas_minimas, 'aguardar_ate', v_aguardar);
end $function$

-- private.fiscal_liberar_tentativa(p_documento_fiscal_id uuid, p_observacao text)
CREATE OR REPLACE FUNCTION private.fiscal_liberar_tentativa(p_documento_fiscal_id uuid, p_observacao text)
 RETURNS TABLE(o_numero integer, o_serie text, o_c_nf text)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa(); v_obs text := btrim(coalesce(p_observacao, ''));
  v_doc public.documentos_fiscais%rowtype; v_tent jsonb; v_ret jsonb; v_av jsonb; v_ids jsonb;
  v_quando text := to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"');
begin
  if char_length(v_obs) < 20 then raise exception 'Descreva o motivo da liberação — mínimo de 20 caracteres (a justificativa não substitui a evidência fiscal).'; end if;
  select * into v_doc from public.documentos_fiscais d where d.id = p_documento_fiscal_id and d.empresa_id = v_empresa and d.tipo_documento = 'nfce' for update;
  if not found then raise exception 'Documento fiscal não encontrado.'; end if;
  v_av := private.fiscal_liberacao_avaliar(v_empresa, v_doc.id);
  if (v_av ->> 'elegivel')::boolean is not true then
    raise exception 'FISCAL_LIBERACAO_SEM_EVIDENCIA: reenvio não permitido. Motivos: %', (select string_agg(m, ', ') from jsonb_array_elements_text(v_av -> 'motivos') m);
  end if;
  v_ret  := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent := v_ret -> 'emissao_tentativa';
  select coalesce(jsonb_agg(c.id order by c.dh_consulta), '[]'::jsonb) into v_ids from public.fiscal_consultas_documento c
   where c.empresa_id = v_empresa and c.documento_fiscal_id = v_doc.id and c.classe = 'nao_encontrada';
  perform set_config('florest.fiscal_liberacao', v_doc.id::text, true);
  update public.documentos_fiscais d set status = 'nao_emitida', mensagem_rejeicao = null, atualizado_em = now(),
         retorno_provedor = jsonb_set(v_ret, '{emissao_tentativa}', v_tent || jsonb_build_object(
           'situacao', 'liberada_para_reenvio',
           'confirmacao', jsonb_build_object('tipo', 'evidencia_fiscal', 'consultas', v_ids, 'avaliacao', v_av - 'motivos', 'justificativa', v_obs,
                                             'por', auth.uid(), 'em', v_quando, 'situacao_anterior', v_tent ->> 'situacao')))
   where d.id = v_doc.id and d.empresa_id = v_empresa;
  perform set_config('florest.fiscal_liberacao', '', true);
  insert into public.documentos_fiscais_eventos (empresa_id, documento_fiscal_id, tipo_evento, status, mensagem, payload)
  values (v_empresa, v_doc.id, 'liberacao_tentativa_desconhecida', 'nao_emitida',
          'Liberada para reenvio com o MESMO número: consultas diretas na SEFAZ confirmam a ausência da nota.',
          jsonb_build_object('consultas', v_ids, 'justificativa', v_obs, 'por', auth.uid(), 'em', v_quando, 'nNF', v_tent ->> 'nNF', 'serie', v_tent ->> 'serie'));
  return query select (v_tent ->> 'nNF')::integer, v_tent ->> 'serie', v_tent ->> 'cNF';
end $function$

-- private.fiscal_parametros_historico()
CREATE OR REPLACE FUNCTION private.fiscal_parametros_historico()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  new.atualizado_em := now();
  insert into public.fiscal_parametros_consulta_historico (antes, depois) values (to_jsonb(old), to_jsonb(new));
  return new;
end $function$

-- private.fiscal_req_orig_imutavel()
CREATE OR REPLACE FUNCTION private.fiscal_req_orig_imutavel()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if tg_op = 'UPDATE' then
    raise exception 'FISCAL_REQ_IMUTAVEL: a requisição original preservada não pode ser alterada.' using errcode = 'P0001';
  end if;
  if pg_trigger_depth() <= 1 then
    raise exception 'FISCAL_REQ_IMUTAVEL: a requisição original preservada não pode ser apagada.' using errcode = 'P0001';
  end if;
  return old;
end $function$

-- private.fiscal_reservar_numero(p_tipo_documento text, p_serie text)
CREATE OR REPLACE FUNCTION private.fiscal_reservar_numero(p_tipo_documento text, p_serie text)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_serie   text := btrim(coalesce(p_serie, ''));
  v_numero  integer;
begin
  if p_tipo_documento is null or p_tipo_documento not in ('nfce', 'nfse', 'nfe') then
    raise exception 'Tipo de documento fiscal inválido.';
  end if;

  if v_serie = '' then
    raise exception 'Informe a série.';
  end if;

  -- Atômico: o índice único (empresa_id, tipo_documento, serie) é quem garante que duas
  -- chamadas concorrentes nunca leem/gravam o mesmo ultimo_numero — mesma técnica já em uso em
  -- public.contadores_venda (registrar_venda/vender_pacote_produto, Migration 5).
  insert into public.contadores_fiscais as c (empresa_id, tipo_documento, serie, ultimo_numero)
  values (v_empresa, p_tipo_documento, v_serie, 1)
  on conflict (empresa_id, tipo_documento, serie)
  do update set ultimo_numero = c.ultimo_numero + 1, atualizado_em = now()
  returning c.ultimo_numero into v_numero;

  return v_numero;
end;
$function$

-- private.fiscal_reservar_numero_documento(p_documento_fiscal_id uuid, p_serie text, p_c_nf text, p_tp_amb text)
CREATE OR REPLACE FUNCTION private.fiscal_reservar_numero_documento(p_documento_fiscal_id uuid, p_serie text, p_c_nf text, p_tp_amb text)
 RETURNS TABLE(o_numero integer, o_serie text, o_c_nf text, o_reaproveitado boolean, o_retorno jsonb)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa  uuid := private.exigir_empresa_ativa();
  v_serie    text := btrim(coalesce(p_serie, ''));
  v_doc      public.documentos_fiscais%rowtype;
  v_tent     jsonb;
  v_retorno  jsonb;
  v_numero   integer;
begin
  if v_serie = '' then
    raise exception 'Informe a série.';
  end if;
  if p_c_nf is null or p_c_nf !~ '^[0-9]{8}$' then
    raise exception 'cNF inválido (esperado: 8 dígitos).';
  end if;
  if p_tp_amb is null or p_tp_amb not in ('1', '2') then
    raise exception 'Ambiente (tpAmb) inválido.';
  end if;

  -- Trava a linha: duas chamadas concorrentes para o mesmo documento se serializam aqui.
  -- Sempre filtrado pela empresa ATIVA do usuário (nunca por parâmetro): documento de outra empresa = "não encontrado".
  select * into v_doc
    from public.documentos_fiscais d
   where d.id = p_documento_fiscal_id
     and d.empresa_id = v_empresa
     and d.tipo_documento = 'nfce'
   for update;
  if not found then
    raise exception 'Documento fiscal não encontrado.';
  end if;
  if v_doc.status <> 'processando' then
    raise exception 'O documento fiscal não está em processamento.';
  end if;

  -- Migration 41: contingência offline. Documento em contingência nunca segue o caminho normal; com contingência ativa
  -- a emissão normal é suspensa (exceto a reserva feita por fiscal_contingencia_iniciar_documento).
  perform private.fiscal_ctg_guard_reserva(v_empresa, v_doc.id, p_tp_amb);

  v_retorno := case when jsonb_typeof(v_doc.retorno_provedor) = 'object' then v_doc.retorno_provedor else '{}'::jsonb end;
  v_tent    := v_retorno -> 'emissao_tentativa';

  -- (2a) Tentativa anterior com envio possivelmente realizado e SEM confirmação de consulta: RECUSA.
  -- Reaproveitar nNF/série/cNF não é autorização para reenviar: é preciso consultar a SEFAZ e confirmar
  -- (evidência fiscal, Migration 037) antes. Também não gasta um número novo para "fugir" da pendência.
  if jsonb_typeof(v_tent) = 'object' and v_tent ->> 'situacao' in ('enviando', 'desconhecida', 'denegada') then
    raise exception 'FISCAL_TENTATIVA_PENDENTE: a tentativa anterior desta NFC-e (nº %, série %) tem situação % — consulte a SEFAZ (fiscal-consultar-documento) e aguarde a evidência fiscal antes de qualquer reenvio.',
      coalesce(v_tent ->> 'nNF', '?'), coalesce(v_tent ->> 'serie', '?'), v_tent ->> 'situacao'
      using errcode = 'P0001';
  end if;

  -- (2b) Reaproveita SOMENTE tentativa que nunca foi enviada (em_curso) ou cuja consulta foi confirmada
  -- (liberada_para_reenvio), do mesmo ambiente e com número/série/cNF coerentes com o documento.
  if jsonb_typeof(v_tent) = 'object'
     and v_tent ->> 'situacao' in ('em_curso', 'liberada_para_reenvio')
     and v_tent ->> 'tpAmb' = p_tp_amb
     and v_tent ->> 'nNF'   ~ '^[0-9]+$'
     and btrim(coalesce(v_tent ->> 'serie', '')) <> ''
     and v_tent ->> 'cNF'   ~ '^[0-9]{8}$'
     and v_doc.numero = v_tent ->> 'nNF'
     and v_doc.serie  = v_tent ->> 'serie'
  then
    v_retorno := jsonb_set(v_retorno, '{emissao_tentativa}',
                   v_tent || jsonb_build_object(
                     'situacao',    'em_curso',
                     'tentativas',  coalesce((v_tent ->> 'tentativas')::integer, 1) + 1,
                     'retomada_em', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')));
    update public.documentos_fiscais d
       set retorno_provedor = v_retorno, atualizado_em = now()
     where d.id = v_doc.id and d.empresa_id = v_empresa;

    return query select (v_tent ->> 'nNF')::integer, v_tent ->> 'serie', v_tent ->> 'cNF', true, v_retorno;
    return;
  end if;

  -- (3) Tentativa nova: reserva pelo MESMO caminho de sempre e grava tudo na mesma transação.
  v_numero := private.fiscal_reservar_numero('nfce', v_serie);

  v_retorno := v_retorno || jsonb_build_object('emissao_tentativa', jsonb_build_object(
                 'nNF',        v_numero,
                 'serie',      v_serie,
                 'cNF',        p_c_nf,
                 'tpAmb',      p_tp_amb,
                 'situacao',   'em_curso',
                 'tentativas', 1,
                 'iniciada_em', to_char(now() at time zone 'utc', 'YYYY-MM-DD"T"HH24:MI:SS"Z"')));

  update public.documentos_fiscais d
     set numero = v_numero::text, serie = v_serie, retorno_provedor = v_retorno, atualizado_em = now()
   where d.id = v_doc.id and d.empresa_id = v_empresa;

  return query select v_numero, v_serie, p_c_nf, false, v_retorno;
end;
$function$

-- private.florest_auditoria_imutavel()
CREATE OR REPLACE FUNCTION private.florest_auditoria_imutavel()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin raise exception 'Histórico administrativo não pode ser alterado nem excluído.'; end $function$

-- private.florest_autorizacao_consumir(p_token uuid, p_ator uuid, p_operacao text, p_alvo uuid, p_parametros jsonb)
CREATE OR REPLACE FUNCTION private.florest_autorizacao_consumir(p_token uuid, p_ator uuid, p_operacao text, p_alvo uuid, p_parametros jsonb)
 RETURNS private.florest_autorizacoes
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t private.florest_autorizacoes;
begin
 select * into t from private.florest_autorizacoes where token=p_token for update;
 if not found or t.solicitante_id<>p_ator or t.operacao<>p_operacao or t.alvo_id<>p_alvo or t.parametros<>coalesce(p_parametros,'{}') then raise exception 'Autorização não corresponde à operação.' using errcode='42501'; end if;
 if t.consumida_em is not null then return t; end if;
 if t.expira_em<clock_timestamp() or not exists(select 1 from public.perfis p join public.empresas em on em.id=p.empresa_id where p.id=t.autorizador_id and p.empresa_id=t.empresa_id and p.ativo and p.papel='proprietario' and em.status_conta='aprovado' and not em.bloqueado)
 or not exists(select 1 from public.perfis where id=p_ator and empresa_id=t.empresa_id and ativo) then raise exception 'Autorização expirada ou revogada.' using errcode='42501'; end if;
 update private.florest_autorizacoes set consumida_em=now(),transacao=txid_current() where token=p_token returning * into t;
 return t;
end $function$

-- private.florest_cancelamento_exigir(p_operacao text, p_alvo uuid)
CREATE OR REPLACE FUNCTION private.florest_cancelamento_exigir(p_operacao text, p_alvo uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if not exists(select 1 from private.florest_autorizacoes a where a.solicitante_id=auth.uid() and a.empresa_id=private.empresa_id_ativa() and a.transacao=txid_current() and a.consumida_em is not null
 and ((a.operacao=p_operacao and a.alvo_id=p_alvo) or (p_operacao='bar_mesa_cancelar' and a.operacao='bar_comanda_cancelar' and exists(select 1 from public.bar_comandas where id=a.alvo_id and mesa_id=p_alvo and empresa_id=a.empresa_id)) or (p_operacao='bar_item_cancelar' and (
  (a.operacao='bar_pedido_cancelar' and exists(select 1 from public.bar_pedidos_itens where id=p_alvo and pedido_id=a.alvo_id and empresa_id=a.empresa_id)) or
  (a.operacao in ('bar_mesa_cancelar','bar_comanda_cancelar') and exists(select 1 from public.bar_pedidos_itens i join public.bar_comandas c on c.id=i.comanda_id and c.empresa_id=i.empresa_id where i.id=p_alvo and i.empresa_id=a.empresa_id and (c.id=a.alvo_id or c.mesa_id=a.alvo_id)))
 )))) then raise exception 'Exige autorização individual de proprietário para esta operação.' using errcode='42501'; end if;
end $function$

-- private.florest_cnpj_valido(p_cnpj text)
CREATE OR REPLACE FUNCTION private.florest_cnpj_valido(p_cnpj text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  declare
    d  text := regexp_replace(coalesce(p_cnpj, ''), '\D', '', 'g');
    w1 int[] := array[5,4,3,2,9,8,7,6,5,4,3,2];
    w2 int[] := array[6,5,4,3,2,9,8,7,6,5,4,3,2];
    s  int;
    r  int;
    i  int;
  begin
    if length(d) <> 14 or d ~ '^(\d)\1{13}$' then return false; end if;
    s := 0;
    for i in 1..12 loop s := s + substr(d, i, 1)::int * w1[i]; end loop;
    r := s % 11; r := case when r < 2 then 0 else 11 - r end;
    if r <> substr(d, 13, 1)::int then return false; end if;
    s := 0;
    for i in 1..13 loop s := s + substr(d, i, 1)::int * w2[i]; end loop;
    r := s % 11; r := case when r < 2 then 0 else 11 - r end;
    return r = substr(d, 14, 1)::int;
  end;
  $function$

-- private.florest_empresas_outbox()
CREATE OR REPLACE FUNCTION private.florest_empresas_outbox()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into public.florest_outbox (tipo, empresa_id)
  values ('cadastro_criado', new.id)
  on conflict (empresa_id) where tipo = 'cadastro_criado' do nothing;
  return new;
end;
$function$

-- private.florest_normalizar_cadastro(p_dados jsonb, p_modo text)
CREATE OR REPLACE FUNCTION private.florest_normalizar_cadastro(p_dados jsonb, p_modo text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
  declare
    v_estrito boolean := (p_modo = 'estrito');
    v_tol     boolean := (p_modo = 'tolerante');
    v_ufs     text[]  := array['AC','AL','AP','AM','BA','CE','DF','ES','GO','MA','MT','MS','MG','PA','PB','PR','PE','PI','RJ','RN','RS','RO','RR','SC','SP','SE','TO'];
    v_out     jsonb   := '{}'::jsonb;
    rec       record;
    c         text;
    r         text;
    d         text;
    ok        boolean;
  begin
    if p_modo is null or p_modo not in ('estrito','parcial','tolerante') then
      raise exception 'CE000: modo inválido.' using errcode = 'CE000';
    end if;
    if p_dados is null or jsonb_typeof(p_dados) <> 'object' then
      if v_tol then return v_out; end if;
      raise exception 'CE001: dados inválidos.' using errcode = 'CE001';
    end if;

    -- campos de texto livre
    for rec in
      select * from (values
        ('nome',         2, 200, true),
        ('razao_social', 2, 200, true),
        ('responsavel',  2, 200, true),
        ('logradouro',   2, 200, true),
        ('numero',       1,  20, true),
        ('complemento',  1, 100, false),
        ('bairro',       2, 100, true),
        ('cidade',       2, 100, true)
      ) as t(k, mn, mx, obr)
    loop
      c := rec.k; r := null; ok := true;
      if p_dados ? c and jsonb_typeof(p_dados -> c) <> 'null' then
        if jsonb_typeof(p_dados -> c) <> 'string' then
          ok := false;
        else
          r := regexp_replace(btrim(p_dados ->> c), '\s+', ' ', 'g');
          if r = '' then
            r := null;
          elsif r ~ '[[:cntrl:]]' or char_length(r) < rec.mn or char_length(r) > rec.mx then
            ok := false;
          end if;
        end if;
      end if;
      if not ok then
        if v_tol then r := null; else raise exception 'CE001: dado inválido ou ausente: %', c using errcode = 'CE001'; end if;
      end if;
      if r is null and v_estrito and rec.obr then
        raise exception 'CE001: dado inválido ou ausente: %', c using errcode = 'CE001';
      end if;
      if r is not null then v_out := v_out || jsonb_build_object(c, r); end if;
    end loop;

    -- campos com formato: cnpj, telefone, cep, uf
    foreach c in array array['cnpj','telefone','cep','uf'] loop
      r := null; ok := true;
      if p_dados ? c and jsonb_typeof(p_dados -> c) <> 'null' then
        if jsonb_typeof(p_dados -> c) <> 'string' then
          ok := false;
        else
          r := btrim(p_dados ->> c);
          if r = '' then
            r := null;
          elsif c = 'uf' then
            r := upper(r);
            ok := (r = any (v_ufs));
          else
            d := regexp_replace(r, '\D', '', 'g');
            if c = 'telefone' and length(d) in (12, 13) and left(d, 2) = '55' then d := substr(d, 3); end if;
            r := d;
            if c = 'cnpj' then
              ok := private.florest_cnpj_valido(d);
            elsif c = 'telefone' then
              ok := (d ~ '^[1-9][1-9]\d{8,9}$');
            else
              ok := (d ~ '^\d{8}$' and d <> '00000000');
            end if;
          end if;
        end if;
      end if;
      if not ok then
        if v_tol then r := null; else raise exception 'CE001: dado inválido ou ausente: %', c using errcode = 'CE001'; end if;
      end if;
      if r is null and v_estrito then
        raise exception 'CE001: dado inválido ou ausente: %', c using errcode = 'CE001';
      end if;
      if r is not null then v_out := v_out || jsonb_build_object(c, r); end if;
    end loop;

    return v_out;
  end;
  $function$

-- private.florest_perfil_guardar()
CREATE OR REPLACE FUNCTION private.florest_perfil_guardar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid; ator uuid:=auth.uid();
begin
 e:=case when tg_op='INSERT' then new.empresa_id else old.empresa_id end;
 -- Serialização de promoções/desativações concorrentes na mesma empresa.
 perform pg_advisory_xact_lock(hashtextextended(e::text,9481));
 -- A escrita no mutex também detecta concorrência em REPEATABLE READ/SERIALIZABLE.
 insert into private.florest_proprietarios_mutex as m(empresa_id) values(e) on conflict(empresa_id) do update set revisao=m.revisao+1;
 if tg_op='UPDATE' and (new.empresa_id is distinct from old.empresa_id or new.id is distinct from old.id) then
  raise exception 'Identidade do perfil não pode ser transferida.' using errcode='42501';
 end if;
 if tg_op='DELETE' or (tg_op='UPDATE' and old.papel='proprietario' and old.ativo and (new.papel<>'proprietario' or not new.ativo)) then
  if old.papel='proprietario' and old.ativo and not exists(select 1 from public.perfis where empresa_id=e and papel='proprietario' and ativo and id<>old.id) then
   raise exception 'A empresa precisa manter pelo menos um proprietário ativo.' using errcode='42501';
  end if;
 end if;
 if tg_op<>'DELETE' and new.papel='proprietario' then
  new.tipo_acesso:='erp';
 end if;
 if tg_op='UPDATE' and new.papel is distinct from old.papel and ator is not null and not exists(
  select 1 from public.perfis where id=ator and empresa_id=e and papel='proprietario' and ativo
 ) then raise exception 'Somente proprietário pode alterar o perfil Proprietário.' using errcode='42501'; end if;
 if tg_op='DELETE' then return old; end if; return new;
end $function$

-- private.gastronomia_99food_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar'); c private.gastronomia_99food_config;
 d jsonb:=coalesce(p_dados,'{}'); v integer; external_code text; product uuid; kind text;
BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Autenticação necessária.' USING ERRCODE='42501'; END IF;
 IF (d->>'empresa_esperada')::uuid IS DISTINCT FROM e THEN
  RAISE EXCEPTION 'A empresa da sessão mudou. Atualize a tela.' USING ERRCODE='42501';
 END IF;
 IF p_acao NOT IN ('obter','salvar','vincular') OR p_acao IS NULL THEN RAISE EXCEPTION 'Operação 99Food indisponível nesta preparação.'; END IF;
 IF p_acao<>'obter' THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia_99food',0));
  SELECT * INTO c FROM private.gastronomia_99food_config WHERE empresa_id=e FOR UPDATE;
  v:=coalesce(c.versao,0);
  IF (d->>'versao')::integer IS DISTINCT FROM v THEN RAISE EXCEPTION 'A preparação foi alterada em outro terminal. Atualize antes de salvar.'; END IF;
  IF p_acao='salvar' THEN
   IF coalesce(d->>'ambiente','') NOT IN ('teste','producao') OR length(coalesce(d->>'nome_loja',''))>120 THEN RAISE EXCEPTION 'Confira o ambiente e o nome da loja.'; END IF;
   INSERT INTO private.gastronomia_99food_config(empresa_id,shop_id,app_shop_id,nome_loja,ambiente,sincronizar_cardapio,atualizado_por)
    VALUES(e,nullif(btrim(d->>'shop_id'),''),coalesce(nullif(btrim(d->>'app_shop_id'),''),e::text),btrim(coalesce(d->>'nome_loja','')),d->>'ambiente',coalesce((d->>'sincronizar_cardapio')::boolean,false),auth.uid())
    ON CONFLICT(empresa_id) DO UPDATE SET shop_id=excluded.shop_id,app_shop_id=excluded.app_shop_id,sincronizar_cardapio=excluded.sincronizar_cardapio,nome_loja=excluded.nome_loja,ambiente=excluded.ambiente,versao=gastronomia_99food_config.versao+1,atualizado_em=now(),atualizado_por=auth.uid();
  ELSE
   external_code:=btrim(coalesce(d->>'codigo_externo','')); kind:=d->>'tipo'; product:=(d->>'produto_id')::uuid;
   IF length(external_code) NOT BETWEEN 1 AND 100 OR kind IS NULL OR kind NOT IN ('produto','adicional') THEN RAISE EXCEPTION 'Informe o código e o tipo do vínculo.'; END IF;
   IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE id=product AND empresa_id=e AND ativo) THEN RAISE EXCEPTION 'Selecione um produto ativo desta empresa.'; END IF;
   INSERT INTO private.gastronomia_99food_config(empresa_id,app_shop_id,atualizado_por) VALUES(e,e::text,auth.uid()) ON CONFLICT(empresa_id) DO UPDATE SET versao=gastronomia_99food_config.versao+1,atualizado_em=now(),atualizado_por=auth.uid();
   INSERT INTO private.gastronomia_99food_vinculos(empresa_id,tipo,codigo_externo,produto_id,ativo)
    VALUES(e,kind,external_code,product,coalesce((d->>'ativo')::boolean,true))
    ON CONFLICT(empresa_id,tipo,codigo_externo) DO UPDATE SET produto_id=excluded.produto_id,ativo=excluded.ativo,atualizado_em=now();
  END IF;
 END IF;
 SELECT * INTO c FROM private.gastronomia_99food_config WHERE empresa_id=e;
 RETURN jsonb_build_object('empresa_id',e,'estado','preparacao','conectado',false,'versao',coalesce(c.versao,0),
  'config',jsonb_build_object('shop_id',c.shop_id,'app_shop_id',coalesce(c.app_shop_id,e::text),'sincronizar_cardapio',coalesce(c.sincronizar_cardapio,false),'nome_loja',coalesce(c.nome_loja,''),'ambiente',coalesce(c.ambiente,'teste')),
  'vinculos',(SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',m.tipo,'codigo_externo',m.codigo_externo,'produto_id',m.produto_id,'ativo',m.ativo,'nome',p.nome) ORDER BY m.tipo,m.codigo_externo),'[]') FROM private.gastronomia_99food_vinculos m JOIN public.produtos p ON p.id=m.produto_id AND p.empresa_id=m.empresa_id WHERE m.empresa_id=e));
END $function$

-- private.gastronomia_99food_consolidar(e uuid, pedido text)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_consolidar(e uuid, pedido text)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p private.gastronomia_99food_operacao_pedidos; a public.gastronomia_atendimentos;v uuid;rec record;
BEGIN
 SELECT * INTO p FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=e AND order_id=pedido FOR UPDATE;
 IF p.atendimento_id IS NULL THEN RETURN; END IF;
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=e AND id=p.atendimento_id FOR UPDATE;
 IF p.status_99food>=900 THEN
  IF a.venda_id IS NOT NULL OR EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=e AND atendimento_id=a.id AND NOT estornado) THEN UPDATE private.gastronomia_99food_operacao_pedidos SET revisao_motivo='Cancelamento após recebimento/venda: concilie estorno e documento fiscal.' WHERE empresa_id=e AND order_id=pedido;RETURN;END IF;
  IF NOT EXISTS(SELECT 1 FROM public.gastronomia_preparo z JOIN public.gastronomia_itens i ON i.id=z.item_id AND i.empresa_id=e WHERE i.atendimento_id=a.id AND z.estado<>'pendente') THEN
   FOR rec IN SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) quantidade FROM public.gastronomia_itens i CROSS JOIN LATERAL jsonb_array_elements(i.snapshot->'baixas') b WHERE i.empresa_id=e AND i.atendimento_id=a.id AND NOT i.cancelado GROUP BY 1 ORDER BY 1 LOOP UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+rec.quantidade WHERE empresa_id=e AND id=rec.produto;END LOOP;
  END IF;
  UPDATE public.gastronomia_itens SET cancelado=true WHERE empresa_id=e AND atendimento_id=a.id;
  UPDATE private.gastronomia_99food_creditos SET ativo=false WHERE empresa_id=e AND order_id=pedido;
  UPDATE public.gastronomia_atendimentos SET estado='cancelado',finalizado_em=now(),versao=versao+1 WHERE empresa_id=e AND id=a.id;
 ELSIF p.status_99food=600 THEN
  IF p.revisao_motivo LIKE 'Pedido alterado%' OR jsonb_array_length(coalesce(p.normalizado->'avisos','[]'))>0 OR coalesce((p.normalizado->>'aguardando_valor_presencial')::boolean,false) OR a.venda_id IS NOT NULL THEN RETURN;END IF;
  IF private.gastronomia_pago(a.id,e)<>private.gastronomia_total(a.id,e) THEN UPDATE private.gastronomia_99food_operacao_pedidos SET revisao_motivo='Concluído na 99Food; registre o recebimento presencial ou confira os valores.' WHERE empresa_id=e AND order_id=pedido;RETURN;END IF;
  v:=private.gastronomia_venda(a.id,e);IF v IS NULL THEN RETURN;END IF;
  UPDATE public.gastronomia_atendimentos SET estado='finalizado',finalizado_em=coalesce(finalizado_em,now()),versao=versao+1 WHERE empresa_id=e AND id=a.id;
 ELSE
  UPDATE public.gastronomia_atendimentos SET expedicao=CASE WHEN p.status_99food IN (400,500) THEN 'saiu_entrega' WHEN p.pronto THEN CASE WHEN tipo='entrega' THEN 'aguardando_despacho' ELSE 'aguardando_retirada' END ELSE expedicao END WHERE empresa_id=e AND id=a.id;
 END IF;
 IF p.pronto OR p.status_99food IN (400,500,600) THEN UPDATE public.gastronomia_preparo z SET estado='pronto',alterado_em=now() FROM public.gastronomia_itens i WHERE z.item_id=i.id AND z.empresa_id=e AND i.empresa_id=e AND i.atendimento_id=a.id AND NOT i.cancelado;END IF;
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
END $function$

-- private.gastronomia_99food_importar(e uuid, pedido text)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_importar(e uuid, pedido text)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p private.gastronomia_99food_operacao_pedidos;c private.gastronomia_99food_conexoes;n jsonb;dados jsonb;resolvido jsonb;x jsonb;i jsonb;ord int:=0;atendimento uuid;iid uuid;num bigint;subtotal numeric:=0;delta numeric;dest text;
BEGIN
 SELECT * INTO c FROM private.gastronomia_99food_conexoes WHERE empresa_id=e;
 SELECT * INTO p FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=e AND order_id=pedido FOR UPDATE;
 IF p.atendimento_id IS NOT NULL THEN RETURN p.atendimento_id; END IF;
 IF c.ambiente<>'producao' OR NOT c.habilitada OR p.status_99food NOT IN (200,400,500,600) THEN RETURN NULL; END IF;
 IF jsonb_array_length(coalesce(p.normalizado->'avisos','[]'))>0 THEN RAISE EXCEPTION 'Confira produtos, descontos ou cancelamentos parciais antes de importar.'; END IF;
 n:=private.gastronomia_99food_vincular_normalizado(e,p.normalizado);
 dados:=private.gastronomia_99food_payload(e,n);resolvido:=private.gastronomia_resolver(dados,e);
 UPDATE public.gastronomia_configuracoes SET ultimo_numero=ultimo_numero+1 WHERE empresa_id=e RETURNING ultimo_numero INTO num;
 IF num IS NULL THEN RAISE EXCEPTION 'Configure a Gastronomia desta empresa.'; END IF;
 INSERT INTO public.gastronomia_atendimentos(empresa_id,numero,tipo,origem,cliente_nome,telefone,endereco,referencia,servico_regra,servico_percentual)
 VALUES(e,num,n->>'tipo','99food',left(coalesce(nullif(btrim(n->>'cliente'),''),'Cliente 99Food'),160),left(coalesce(nullif(btrim(n->>'telefone'),''),'Contato pela 99Food'),100),left(coalesce(nullif(btrim(concat_ws(' · ',n->>'endereco',n->>'complemento')),''),'Endereço disponível na 99Food'),500),left(n->>'referencia',300),'percentual_v1',0) RETURNING public.gastronomia_atendimentos.id INTO atendimento;
 FOR x IN SELECT value FROM jsonb_array_elements(resolvido) LOOP
  i:=dados->ord;ord:=ord+1;
  x:=x||jsonb_build_object('lote',pedido,'autor_publico','99Food','99food_pedido_id',pedido,'preco_venda',round((i->>'ifood_total')::numeric/(i->>'quantidade')::numeric,2));
  INSERT INTO public.gastronomia_itens(empresa_id,atendimento_id,produto_id,quantidade,preco_unitario,snapshot) VALUES(e,atendimento,(x->>'produto_id')::uuid,(x->>'quantidade')::numeric,(x->>'preco_venda')::numeric,x) RETURNING public.gastronomia_itens.id INTO iid;
  subtotal:=subtotal+round((x->>'quantidade')::numeric*(x->>'preco_venda')::numeric,2);
  FOR dest IN SELECT DISTINCT z FROM(SELECT x->>'destino_operacional' z UNION SELECT v->>'destino_operacional' FROM jsonb_array_elements(x->'escolhas_resolvidas') v)t WHERE z IN ('bar','cozinha') LOOP INSERT INTO public.gastronomia_preparo(empresa_id,item_id,setor) VALUES(e,iid,dest);END LOOP;
 END LOOP;
 delta:=(n->>'total')::numeric/100-subtotal;
 UPDATE public.gastronomia_atendimentos SET desconto=greatest(-delta,0),acrescimo=greatest(delta,0) WHERE empresa_id=e AND public.gastronomia_atendimentos.id=atendimento;
 UPDATE private.gastronomia_99food_operacao_pedidos SET atendimento_id=atendimento,importado_em=now(),normalizado=n,revisao_motivo=NULL WHERE empresa_id=e AND order_id=pedido;
 INSERT INTO private.gastronomia_99food_creditos(empresa_id,order_id,valor_centavos) VALUES(e,pedido,(n->>'pago_online')::bigint) ON CONFLICT(empresa_id,order_id) DO NOTHING;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,detalhes) VALUES(e,atendimento,'99food_importar',jsonb_build_object('pedido_id',pedido));
 PERFORM private.gastronomia_99food_imprimir(e,pedido);
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN atendimento;
END $function$

-- private.gastronomia_99food_impressao_pronta(e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_impressao_pronta(e uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT EXISTS(SELECT 1 FROM public.gastronomia_configuracoes c JOIN public.impressoras p ON p.id::text=c.opcoes#>>'{cardapio,impressora_id}' AND p.empresa_id=c.empresa_id AND p.ativa JOIN public.impressao_agentes a ON a.empresa_id=p.empresa_id AND a.estacao_id=p.estacao_id AND a.status='ativo' WHERE c.empresa_id=e AND c.imprimir)
$function$

-- private.gastronomia_99food_imprimir(e uuid, pedido text, reimprimir boolean, chave uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_imprimir(e uuid, pedido text, reimprimir boolean DEFAULT false, chave uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p private.gastronomia_99food_operacao_pedidos;n jsonb;item jsonb;addon jsonb;itens jsonb:='[]';filhos jsonb;via text;emp text;key text;
BEGIN
 SELECT * INTO p FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=e AND order_id=pedido FOR UPDATE;
 IF p.normalizado IS NULL OR p.status_99food<200 OR p.status_99food>=900 OR (p.impresso_em IS NOT NULL AND NOT reimprimir) THEN RETURN; END IF;
 IF NOT private.gastronomia_99food_impressao_pronta(e) THEN IF reimprimir THEN RAISE EXCEPTION 'Selecione a impressora da Gastronomia e conecte o Print Agent.';END IF;UPDATE private.gastronomia_99food_operacao_pedidos SET revisao_motivo='Impressora da Gastronomia ou Print Agent não configurados.' WHERE empresa_id=e AND order_id=pedido;RETURN;END IF;
 IF NOT coalesce((SELECT imprimir FROM public.gastronomia_configuracoes WHERE empresa_id=e),false) THEN RETURN; END IF;
 n:=p.normalizado;SELECT nome INTO emp FROM public.empresas WHERE id=e;
 FOR item IN SELECT value FROM jsonb_array_elements(n->'itens') LOOP
  filhos:='[]';FOR addon IN SELECT value FROM jsonb_array_elements(item->'adicionais') LOOP filhos:=filhos||jsonb_build_array(jsonb_build_object('nome',addon->>'nome','quantidade',addon->'quantidade'));END LOOP;
  itens:=itens||jsonb_build_array(jsonb_build_object('nome',item->>'nome','quantidade',item->'quantidade','preco_unitario',round((item->>'total')::numeric/100/(item->>'quantidade')::numeric,2),'subtotal',(item->>'total')::numeric/100,'observacao',item->>'observacao','filhos',filhos));
 END LOOP;
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','99FOOD #'||coalesce(p.order_index::text,'')||' — ID '||pedido),jsonb_build_object('nome',concat_ws(' · ',n->>'cliente',n->>'telefone',n->>'endereco',n->>'complemento',n->>'referencia')),jsonb_build_object('nome','Observação: '||coalesce(n->>'observacao','')));
 -- Linhas de preço separadas, sem descontar o cupom duas vezes.
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','Itens: R$ '||to_char((n#>>'{precos,itens}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Desconto dos itens: R$ '||to_char((n#>>'{precos,desconto_itens}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Entrega: R$ '||to_char((n#>>'{precos,entrega}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Taxa de serviço: R$ '||to_char((n#>>'{precos,servico}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Total cliente: R$ '||coalesce(to_char((n#>>'{precos,total_cliente}')::numeric/100,'FM999999990.00'),'não informado pela 99Food')),jsonb_build_object('nome','Total informado para a loja: R$ '||to_char((n#>>'{precos,total_loja}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Pago/repasse pela plataforma: R$ '||to_char((n->>'pago_online')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','A conferir presencialmente: R$ '||to_char((n->>'a_cobrar')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','PEDIDO NÃO FISCAL — recebimento presencial depende da confirmação do caixa'));
 FOR item IN SELECT jsonb_build_object('nome',v.rotulo||': R$ '||to_char((n#>>ARRAY['precos',v.campo])::numeric/100,'FM999999990.00')) FROM (VALUES ('desconto_entrega','Desconto de entrega'),('entrega_original','Entrega antes dos descontos'),('pedido_minimo','Taxa de pedido mínimo'),('complemento_minimo','Complemento de pedido mínimo'),('gorjeta','Gorjeta'),('cupom','Cupom (já incluído nos descontos)'),('subsidio_loja','Promoção custeada pela loja'),('reembolso','Reembolso'),('cancelamento_parcial','Cancelamento parcial'))v(campo,rotulo) WHERE coalesce((n#>>ARRAY['precos',v.campo])::numeric,0)>0 LOOP itens:=itens||jsonb_build_array(item);END LOOP;
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','Canal de pagamento 99Food: '||coalesce(n->>'pay_channel','não informado')));
 FOREACH via IN ARRAY ARRAY['COZINHA','CONFERÊNCIA CAIXA'] LOOP
  key:='gastronomia:99food:'||pedido||':'||via||CASE WHEN reimprimir THEN ':'||chave::text ELSE '' END;
  PERFORM private.impressao_job_criar(e,'caixa','pedido_bar',key,(CASE WHEN reimprimir THEN 'REIMPRESSÃO · ' ELSE '' END)||'99FOOD '||via||' #'||p.order_index,
   jsonb_build_object('gastronomia_atendimento_id',p.atendimento_id,'gastronomia_impressora_propria',true,'versao',1,'tipo','pedido_bar','empresa',emp||' — 99FOOD #'||p.order_index,'setor',via,'data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',itens),auth.uid());
 END LOOP;
 UPDATE private.gastronomia_99food_operacao_pedidos SET impresso_em=coalesce(impresso_em,now()) WHERE empresa_id=e AND order_id=pedido;
END $function$

-- private.gastronomia_99food_operacao_admin(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_operacao_admin(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.empresa_id_ativa();d jsonb:=coalesce(p_dados,'{}');o private.gastronomia_99food_operacao_pedidos;c private.gastronomia_99food_conexoes;cmd private.gastronomia_99food_operacao_comandos;cx uuid;fee numeric;amount numeric;
BEGIN
 IF auth.uid() IS NULL OR e IS DISTINCT FROM p_empresa THEN RAISE EXCEPTION 'Empresa da sessão mudou.' USING ERRCODE='42501';END IF;
 IF p_acao IN ('estado','desconectar') THEN PERFORM private.gastronomia_exigir('gastronomia_configurar');ELSE PERFORM private.gastronomia_exigir('gastronomia_pedidos');END IF;
 SELECT * INTO c FROM private.gastronomia_99food_conexoes WHERE empresa_id=e;
 IF p_acao='estado' THEN RETURN jsonb_build_object('empresa_id',e,'configurada',c.empresa_id IS NOT NULL,'habilitada',coalesce(c.habilitada,false),'app_id',c.app_id,'app_shop_id',c.app_shop_id,'shop_id',c.shop_id,'ambiente',c.ambiente,'nome_loja',c.nome_loja,'token_valido',c.auth_token IS NOT NULL AND c.token_expira_em>now(),'erro',coalesce(c.token_erro,c.ultimo_erro),'usuario',auth.uid());
 ELSIF p_acao='desconectar' THEN UPDATE private.gastronomia_99food_conexoes SET habilitada=false,atualizado_por=auth.uid(),atualizado_em=now() WHERE empresa_id=e;RETURN 'true';
 ELSIF p_acao='pedidos' THEN RETURN(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY recebido_em DESC),'[]') FROM(
  SELECT p.order_id,p.order_index,p.recebido_em,p.estado,p.status_99food,p.pronto,p.detalhe,p.normalizado,p.atendimento_id,p.ultimo_erro,p.revisao_motivo,c.ambiente,
   (SELECT coalesce(jsonb_agg(to_jsonb(j)),'[]') FROM(SELECT status,erro_mensagem erro,impresso_em FROM public.impressao_jobs WHERE empresa_id=e AND chave_unica LIKE 'gastronomia:99food:'||p.order_id||':%' ORDER BY criado_em DESC LIMIT 10)j) impressao,
   (SELECT coalesce(jsonb_agg(to_jsonb(q) ORDER BY criado_em DESC),'[]') FROM(SELECT id,acao,estado,criado_em,erro,request_id FROM private.gastronomia_99food_operacao_comandos WHERE empresa_id=e AND order_id=p.order_id ORDER BY criado_em DESC LIMIT 20)q) comandos,
   (SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',ev.tipo,'recebido_em',ev.recebido_em,'erro',ev.erro,'dados',CASE WHEN tipo IN ('orderCancelApply','orderRefundApply') THEN ev.payload->'data' END) ORDER BY recebido_em DESC),'[]') FROM(SELECT * FROM private.gastronomia_99food_operacao_eventos WHERE empresa_id=e AND order_id=p.order_id ORDER BY recebido_em DESC LIMIT 20)ev) eventos,
   EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=e AND atendimento_id=p.atendimento_id AND NOT estornado) recebimento_confirmado
  FROM private.gastronomia_99food_operacao_pedidos p WHERE empresa_id=e AND (d->>'data' IS NULL OR (coalesce(to_timestamp((p.detalhe->>'create_time')::double precision),p.recebido_em) AT TIME ZONE 'America/Sao_Paulo')::date=(d->>'data')::date) ORDER BY recebido_em DESC LIMIT 500)t);
 END IF;
 SELECT * INTO o FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=e AND order_id=d->>'order_id' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pedido desta empresa não encontrado.';END IF;
 IF p_acao='reimprimir' THEN IF (d->>'chave') IS NULL THEN RAISE EXCEPTION 'Chave obrigatória.';END IF;PERFORM private.gastronomia_99food_imprimir(e,o.order_id,true,(d->>'chave')::uuid);RETURN 'true';END IF;
 IF p_acao='receber' THEN
  PERFORM private.gastronomia_exigir('gastronomia_caixa');
  IF o.atendimento_id IS NULL OR c.ambiente<>'producao' OR o.status_99food>=900 OR d->>'confirmado' IS DISTINCT FROM 'true' OR coalesce((o.normalizado->>'aguardando_valor_presencial')::boolean,true) THEN RAISE EXCEPTION 'Recebimento indisponível.';END IF;
  IF EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE id=(d->>'chave')::uuid AND empresa_id=e AND atendimento_id=o.atendimento_id) THEN RETURN 'true';END IF;
  IF EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=e AND atendimento_id=o.atendimento_id AND NOT estornado) THEN RAISE EXCEPTION 'Recebimento já registrado.';END IF;
  amount:=(o.normalizado->>'a_cobrar')::numeric/100;fee:=(o.normalizado->>'taxa_presencial_plataforma')::numeric/100;
  IF amount<=0 OR (d->>'valor')::numeric IS DISTINCT FROM amount OR d->>'forma' IS NULL OR d->>'forma' NOT IN ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito') THEN RAISE EXCEPTION 'Confira valor e forma do recebimento.';END IF;
  IF fee<0 OR fee>amount THEN RAISE EXCEPTION 'Taxas presenciais inválidas.';END IF;
  cx:=private.caixa_exigir_aberto('GASTRONOMIA');
  INSERT INTO public.gastronomia_pagamentos(id,empresa_id,atendimento_id,caixa_id,forma,valor,criado_por,metadados) VALUES((d->>'chave')::uuid,e,o.atendimento_id,cx,d->>'forma',amount,auth.uid(),jsonb_build_object('99food_pedido_id',o.order_id,'99food_taxa_plataforma',fee,'confirmado_pelo_operador',true));
  IF o.detalhe->>'delivery_type'='1' AND o.detalhe->>'pay_type'='2' THEN INSERT INTO private.gastronomia_99food_operacao_comandos(empresa_id,order_id,chave,acao,criado_por) VALUES(e,o.order_id,(d->>'chave')::uuid,'confirmar_dinheiro',auth.uid());END IF;
  PERFORM private.gastronomia_99food_consolidar(e,o.order_id);RETURN 'true';
 END IF;
 IF p_acao NOT IN ('confirmar','pronto','despachar','entregue','retirada','concluir','cancelar','responder_cancelamento','responder_reembolso') OR p_acao IS NULL THEN RAISE EXCEPTION 'Ação inválida.';END IF;
 IF NOT c.habilitada THEN RAISE EXCEPTION 'Conecte a loja primeiro.';END IF;
 IF p_acao IN ('cancelar','responder_cancelamento','responder_reembolso') THEN PERFORM private.gastronomia_exigir('gastronomia_cancelar');END IF;
 SELECT * INTO cmd FROM private.gastronomia_99food_operacao_comandos WHERE empresa_id=e AND chave=(d->>'chave')::uuid;
 IF FOUND THEN IF cmd.order_id<>o.order_id OR cmd.acao<>p_acao OR cmd.criado_por<>auth.uid() OR cmd.payload<>coalesce(d->'payload','{}') THEN RAISE EXCEPTION 'Chave reutilizada.';END IF;RETURN jsonb_build_object('id',cmd.id,'estado',cmd.estado);END IF;
 IF o.status_99food>=600 AND p_acao<>'responder_reembolso' THEN RAISE EXCEPTION 'Pedido encerrado.';END IF;
 IF length(coalesce(d->'payload','{}')::text)>8000 THEN RAISE EXCEPTION 'Dados excessivos.';END IF;
 IF p_acao IN ('responder_cancelamento','responder_reembolso') AND EXISTS(SELECT 1 FROM private.gastronomia_99food_operacao_comandos WHERE empresa_id=e AND order_id=o.order_id AND acao=p_acao AND payload->>'apply_id'=d#>>'{payload,apply_id}' AND estado IN ('confirmado','enviado','incerto')) THEN RAISE EXCEPTION 'Solicitação já respondida ou aguardando retorno.';END IF;
 INSERT INTO private.gastronomia_99food_operacao_comandos(empresa_id,order_id,chave,acao,payload,criado_por) VALUES(e,o.order_id,(d->>'chave')::uuid,p_acao,coalesce(d->'payload','{}'),auth.uid()) RETURNING * INTO cmd;
 RETURN jsonb_build_object('id',cmd.id,'estado',cmd.estado);
END $function$

-- private.gastronomia_99food_operacao_worker(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_operacao_worker(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c private.gastronomia_99food_conexoes;d jsonb:=coalesce(p_dados,'{}');x jsonb;o private.gastronomia_99food_operacao_pedidos;lease uuid;sid uuid;n integer;
BEGIN
 IF p_acao='listar' THEN RETURN(SELECT coalesce(jsonb_agg(t.empresa_id),'[]') FROM (SELECT empresa_id FROM private.gastronomia_99food_conexoes WHERE habilitada ORDER BY ultima_execucao NULLS FIRST,empresa_id LIMIT 1)t);END IF;
 IF p_acao='resolver' THEN RETURN(SELECT jsonb_build_object('empresa_id',conn.empresa_id,'segredo',s.decrypted_secret) FROM private.gastronomia_99food_conexoes conn JOIN vault.decrypted_secrets s ON s.id=conn.segredo_id WHERE app_id=d->>'app_id' AND app_shop_id=d->>'app_shop_id' AND habilitada);END IF;
 IF p_acao='configurar' THEN
  IF coalesce(d->>'app_id','') !~ '^[1-9][0-9]{0,18}$' OR coalesce(d->>'shop_id','') !~ '^[1-9][0-9]{0,18}$' OR length(coalesce(d->>'app_shop_id','')) NOT BETWEEN 1 AND 100 OR length(coalesce(d->>'segredo','')) NOT BETWEEN 16 AND 256 THEN RAISE EXCEPTION 'Confira as credenciais e os identificadores.';END IF;
  IF d->>'app_id'='5764607791191296200' THEN RAISE EXCEPTION 'O aplicativo atual de homologação permanece na conexão de teste. Informe o aplicativo de produção.';END IF;
  SELECT * INTO c FROM private.gastronomia_99food_conexoes WHERE empresa_id=p_empresa FOR UPDATE;
  IF c.habilitada THEN RAISE EXCEPTION 'Desconecte antes de alterar as credenciais.';END IF;
  SELECT vault.create_secret(d->>'segredo') INTO sid;
  INSERT INTO private.gastronomia_99food_conexoes(empresa_id,app_id,app_shop_id,shop_id,segredo_id,atualizado_por) VALUES(p_empresa,d->>'app_id',d->>'app_shop_id',d->>'shop_id',sid,(d->>'usuario')::uuid)
   ON CONFLICT(empresa_id) DO UPDATE SET app_id=excluded.app_id,app_shop_id=excluded.app_shop_id,shop_id=excluded.shop_id,segredo_id=excluded.segredo_id,auth_token=NULL,token_expira_em=NULL,token_erro=NULL,atualizado_em=now(),atualizado_por=excluded.atualizado_por;
  IF c.segredo_id IS NOT NULL THEN DELETE FROM vault.secrets WHERE id=c.segredo_id;END IF;
  RETURN 'true';
 END IF;
 SELECT * INTO c FROM private.gastronomia_99food_conexoes WHERE empresa_id=p_empresa;
 IF NOT FOUND THEN RETURN 'null';END IF;
 IF p_acao='config' THEN RETURN to_jsonb(c)-'auth_token'-'segredo_id'||jsonb_build_object('segredo',(SELECT decrypted_secret FROM vault.decrypted_secrets WHERE id=c.segredo_id));
 ELSIF p_acao='conectar' THEN UPDATE private.gastronomia_99food_conexoes SET habilitada=true,nome_loja=left(d->>'nome_loja',120),ultimo_erro=NULL WHERE empresa_id=p_empresa;RETURN 'true';
 ELSIF p_acao='reservar' THEN lease:=gen_random_uuid();UPDATE private.gastronomia_99food_conexoes SET worker_reserva=lease,worker_ate=now()+interval '90 seconds',worker_proxima=now()+interval '10 seconds' WHERE empresa_id=p_empresa AND habilitada AND (worker_ate IS NULL OR worker_ate<now()) AND (worker_proxima IS NULL OR worker_proxima<=now());IF NOT FOUND THEN RETURN 'null';END IF;RETURN to_jsonb(lease);
 ELSIF p_acao='liberar' THEN UPDATE private.gastronomia_99food_conexoes SET worker_reserva=NULL,worker_ate=NULL,ultima_execucao=now(),ultimo_erro=nullif(left(d->>'erro',500),'') WHERE empresa_id=p_empresa AND worker_reserva=(d->>'reserva')::uuid;RETURN 'true';
 ELSIF p_acao='token' THEN RETURN jsonb_build_object('token',c.auth_token,'expira_em',c.token_expira_em);
 ELSIF p_acao='token_reservar' THEN UPDATE private.gastronomia_99food_conexoes SET token_consultar_apos=now()+interval '30 seconds' WHERE empresa_id=p_empresa AND token_consultar_apos<=now();RETURN to_jsonb(FOUND);
 ELSIF p_acao='token_renovar' THEN UPDATE private.gastronomia_99food_conexoes SET token_renovar_apos=now()+interval '2 minutes' WHERE empresa_id=p_empresa AND token_renovar_apos<=now();RETURN to_jsonb(FOUND);
 ELSIF p_acao='token_salvar' THEN IF length(coalesce(d->>'token','')) NOT BETWEEN 1 AND 4096 OR (d->>'expira_em')::timestamptz<=now() THEN RAISE EXCEPTION 'Token inválido.';END IF;UPDATE private.gastronomia_99food_conexoes SET auth_token=d->>'token',token_expira_em=(d->>'expira_em')::timestamptz,ultima_autenticacao=now(),token_erro=NULL WHERE empresa_id=p_empresa;RETURN 'true';
 ELSIF p_acao='token_erro' THEN UPDATE private.gastronomia_99food_conexoes SET token_erro=left(d->>'erro',500),auth_token=NULL,token_expira_em=NULL WHERE empresa_id=p_empresa;RETURN 'true';
 ELSIF p_acao='evento' THEN
  x:=d->'payload';IF x->>'app_id' IS DISTINCT FROM c.app_id OR x->>'app_shop_id' IS DISTINCT FROM c.app_shop_id OR coalesce(x->>'type','')='' OR (x#>>'{data,order_info,shop,shop_id}' IS NOT NULL AND x#>>'{data,order_info,shop,shop_id}'<>c.shop_id) THEN RAISE EXCEPTION 'Vínculo inválido.';END IF;
  IF coalesce(d->>'order_id','')<>'' AND (d->>'order_id') !~ '^[1-9][0-9]{0,18}$' THEN RAISE EXCEPTION 'Pedido inválido.';END IF;
  INSERT INTO private.gastronomia_99food_operacao_eventos(empresa_id,id,tipo,order_id,payload,processado_em) VALUES(p_empresa,d->>'id',x->>'type',nullif(d->>'order_id',''),x,CASE WHEN coalesce(d->>'order_id','')='' THEN now() END) ON CONFLICT DO NOTHING;
  IF coalesce(d->>'order_id','')<>'' THEN INSERT INTO private.gastronomia_99food_operacao_pedidos(empresa_id,order_id,detalhe) VALUES(p_empresa,d->>'order_id',x#>'{data,order_info}') ON CONFLICT DO NOTHING;IF x->>'type'='orderReady' THEN UPDATE private.gastronomia_99food_operacao_pedidos SET pronto=true WHERE empresa_id=p_empresa AND order_id=d->>'order_id';END IF;END IF;
  RETURN 'true';
 ELSIF p_acao='fila' THEN RETURN jsonb_build_object('eventos',(SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]') FROM(SELECT id,order_id,tipo FROM private.gastronomia_99food_operacao_eventos WHERE empresa_id=p_empresa AND processado_em IS NULL AND tentar_apos<=now() AND tentativas<10 ORDER BY recebido_em LIMIT 3)t),'comando',(SELECT to_jsonb(t) FROM(SELECT id,order_id,acao,payload,estado FROM private.gastronomia_99food_operacao_comandos WHERE empresa_id=p_empresa AND estado IN ('pendente','enviando','enviado','incerto') ORDER BY CASE WHEN estado='pendente' THEN 0 ELSE 1 END,atualizado_em LIMIT 1)t),'reconciliar',(SELECT coalesce(jsonb_agg(order_id),'[]') FROM(SELECT order_id FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=p_empresa AND (ultima_consulta IS NULL OR ultima_consulta<now()-interval '2 minutes') AND recebido_em>now()-interval '3 days' AND (status_99food IS NULL OR status_99food<600 OR (status_99food=600 AND atendimento_id IS NULL)) ORDER BY ultima_consulta NULLS FIRST LIMIT 1)t));
 ELSIF p_acao='evento_resultado' THEN UPDATE private.gastronomia_99food_operacao_eventos SET tentativas=tentativas+1,erro=nullif(left(d->>'erro',500),''),processado_em=CASE WHEN coalesce(d->>'erro','')='' THEN now() END,tentar_apos=now()+least(interval '15 minutes',interval '30 seconds'*power(2,least(tentativas,5))) WHERE empresa_id=p_empresa AND id=d->>'id';RETURN 'true';
 ELSIF p_acao='pedido' THEN SELECT * INTO o FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=p_empresa AND order_id=d->>'order_id';RETURN to_jsonb(o)||jsonb_build_object('recebimento_confirmado',EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=p_empresa AND atendimento_id=o.atendimento_id AND NOT estornado),'solicitacoes',(SELECT coalesce(jsonb_agg((payload->'data')||jsonb_build_object('tipo',tipo)),'[]') FROM private.gastronomia_99food_operacao_eventos WHERE empresa_id=p_empresa AND order_id=o.order_id AND tipo IN ('orderCancelApply','orderRefundApply')));
 ELSIF p_acao='detalhe' THEN
  x:=d->'detalhe';n:=(x->>'status')::int;IF x->>'order_id' IS DISTINCT FROM d->>'order_id' OR coalesce(x#>>'{shop,shop_id}',x->>'shop_id') IS DISTINCT FROM c.shop_id OR d#>>'{normalizado,order_id}' IS DISTINCT FROM d->>'order_id' THEN RAISE EXCEPTION 'Detalhes divergentes.';END IF;
  SELECT * INTO o FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=p_empresa AND order_id=d->>'order_id' FOR UPDATE;
  IF (o.status_99food=600 OR o.status_99food>=900) AND n<600 THEN RETURN to_jsonb(o);END IF;
  IF o.atendimento_id IS NOT NULL AND ((o.detalhe->'order_items' IS DISTINCT FROM x->'order_items') OR ((o.detalhe->'price')-'shop_paid_money' IS DISTINCT FROM (x->'price')-'shop_paid_money') OR o.detalhe->>'pay_type' IS DISTINCT FROM x->>'pay_type') THEN UPDATE private.gastronomia_99food_operacao_pedidos SET revisao_motivo='Pedido alterado após importação: concilie itens e valores antes de fechar a venda.' WHERE empresa_id=p_empresa AND order_id=d->>'order_id';END IF;
  UPDATE private.gastronomia_99food_operacao_pedidos SET detalhe=x,normalizado=d->'normalizado',status_99food=n,order_index=(x->>'order_index')::int,estado=CASE WHEN n>=600 THEN 'encerrado' WHEN n>=200 THEN 'aceito' ELSE 'recebido' END,ultima_consulta=now(),atualizado_em=now(),ultimo_erro=NULL WHERE empresa_id=p_empresa AND order_id=d->>'order_id';
  BEGIN PERFORM private.gastronomia_99food_importar(p_empresa,d->>'order_id');EXCEPTION WHEN OTHERS THEN UPDATE private.gastronomia_99food_operacao_pedidos SET revisao_motivo=left(SQLERRM,500) WHERE empresa_id=p_empresa AND order_id=d->>'order_id';END;
  IF o.atendimento_id IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=p_empresa AND atendimento_id=o.atendimento_id AND NOT estornado) THEN UPDATE private.gastronomia_99food_creditos SET valor_centavos=(d#>>'{normalizado,pago_online}')::bigint WHERE empresa_id=p_empresa AND order_id=d->>'order_id';END IF;
  PERFORM private.gastronomia_99food_imprimir(p_empresa,d->>'order_id');PERFORM private.gastronomia_99food_consolidar(p_empresa,d->>'order_id');
  RETURN(SELECT to_jsonb(t) FROM private.gastronomia_99food_operacao_pedidos t WHERE empresa_id=p_empresa AND order_id=d->>'order_id');
 ELSIF p_acao='pedido_erro' THEN UPDATE private.gastronomia_99food_operacao_pedidos SET ultimo_erro=left(d->>'erro',500),ultima_consulta=now() WHERE empresa_id=p_empresa AND order_id=d->>'order_id';RETURN 'true';
 ELSIF p_acao='comando_resultado' THEN UPDATE private.gastronomia_99food_operacao_comandos SET estado=d->>'estado',erro=nullif(left(d->>'erro',500),''),request_id=coalesce(nullif(d->>'request_id',''),request_id),atualizado_em=now() WHERE empresa_id=p_empresa AND id=(d->>'id')::uuid;RETURN 'true';
 END IF;
 RAISE EXCEPTION 'Ação interna inválida.';
END $function$

-- private.gastronomia_99food_payload(p_e uuid, p_normal jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_payload(p_e uuid, p_normal jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i jsonb; result jsonb:='[]';BEGIN
 FOR i IN SELECT value FROM jsonb_array_elements(p_normal->'itens') LOOP
  result:=result||private.gastronomia_ifood_no_payload(p_e,i,(i->>'total')::numeric/100);
 END LOOP;RETURN result;
END $function$

-- private.gastronomia_99food_producao_disparar()
CREATE OR REPLACE FUNCTION private.gastronomia_99food_producao_disparar()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE instante text:=floor(extract(epoch FROM clock_timestamp()))::bigint::text;corpo text:=jsonb_build_object('acao','worker')::text;assinatura text;req bigint;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.gastronomia_99food_conexoes WHERE habilitada) THEN RETURN NULL;END IF;
 SELECT encode(extensions.hmac(instante||'.'||corpo,worker_segredo,'sha256'),'hex') INTO assinatura FROM private.gastronomia_99food_sandbox_runtime WHERE id;
 SELECT net.http_post(url:='https://etulhyboogqhyyevpnlo.supabase.co/functions/v1/gastronomia-99food',body:=corpo::jsonb,headers:=jsonb_build_object('Content-Type','application/json','x-99food-momento',instante,'x-99food-assinatura',assinatura),timeout_milliseconds:=55000) INTO req;
 RETURN req;
END $function$

-- private.gastronomia_99food_proteger()
CREATE OR REPLACE FUNCTION private.gastronomia_99food_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF auth.uid() IS NOT NULL AND (NEW.cliente_nome IS DISTINCT FROM OLD.cliente_nome OR NEW.tipo IS DISTINCT FROM OLD.tipo OR NEW.desconto IS DISTINCT FROM OLD.desconto OR NEW.acrescimo IS DISTINCT FROM OLD.acrescimo OR NEW.taxa_entrega IS DISTINCT FROM OLD.taxa_entrega OR NEW.expedicao IS DISTINCT FROM OLD.expedicao OR NEW.estado='cancelado') THEN RAISE EXCEPTION 'Use as ações da 99Food na aba Pedidos.';END IF;RETURN NEW;
END $function$

-- private.gastronomia_99food_sandbox_admin(p_empresa uuid, p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_sandbox_admin(p_empresa uuid, p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE empresa uuid:=private.empresa_id_ativa(); d jsonb:=coalesce(p_dados,'{}'); o public.gastronomia_99food_sandbox_recebimentos; cmd private.gastronomia_99food_sandbox_comandos;
BEGIN
 IF auth.uid() IS NULL OR empresa IS DISTINCT FROM p_empresa OR empresa IS DISTINCT FROM '773dfacb-c0e7-4bd9-8eb4-5208818b1848'::uuid THEN RAISE EXCEPTION 'Empresa indisponível.' USING ERRCODE='42501'; END IF;
 PERFORM private.gastronomia_exigir('gastronomia_pedidos');
 IF p_acao='estado' THEN
  RETURN(SELECT jsonb_build_object('ambiente','teste','token_valido',auth_token IS NOT NULL AND token_expira_em>now(),'token_expira_em',token_expira_em,'erro',coalesce(token_erro,ultimo_erro),'ultima_execucao',ultima_execucao,'ultima_autenticacao',ultima_autenticacao) FROM private.gastronomia_99food_sandbox_runtime WHERE id);
 END IF;
 IF p_acao NOT IN ('confirmar','pronto','despachar','entregue','retirada','concluir','cancelar','responder_cancelamento','responder_reembolso') OR p_acao IS NULL THEN RAISE EXCEPTION 'Ação inválida.'; END IF;
 IF d->>'chave' IS NULL THEN RAISE EXCEPTION 'Chave obrigatória.'; END IF;
 IF p_acao IN ('cancelar','responder_cancelamento','responder_reembolso') THEN PERFORM private.gastronomia_exigir('gastronomia_cancelar'); END IF;
 SELECT * INTO o FROM public.gastronomia_99food_sandbox_recebimentos WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Pedido desta loja não encontrado.'; END IF;
 SELECT * INTO cmd FROM private.gastronomia_99food_sandbox_comandos WHERE chave=(d->>'chave')::uuid;
 IF FOUND THEN IF cmd.order_id<>o.order_id OR cmd.acao<>p_acao OR cmd.criado_por<>auth.uid() OR cmd.payload<>coalesce(d->'payload','{}') THEN RAISE EXCEPTION 'Chave reutilizada com dados diferentes.'; END IF;RETURN jsonb_build_object('id',cmd.id,'estado',cmd.estado); END IF;
 IF p_acao IN ('responder_cancelamento','responder_reembolso') AND EXISTS(SELECT 1 FROM private.gastronomia_99food_sandbox_comandos WHERE order_id=o.order_id AND acao=p_acao AND payload->>'apply_id'=d#>>'{payload,apply_id}' AND estado IN ('enviado','confirmado','incerto')) THEN RAISE EXCEPTION 'Esta solicitação já foi respondida ou aguarda confirmação.'; END IF;
 IF EXISTS(SELECT 1 FROM private.gastronomia_99food_sandbox_comandos WHERE order_id=o.order_id AND estado IN ('pendente','enviando','enviado','incerto')) THEN RAISE EXCEPTION 'Existe uma operação pendente. Consulte o estado antes de repetir.'; END IF;
 IF (o.status_99food>=900 OR o.status_99food=600) AND p_acao<>'responder_reembolso' THEN RAISE EXCEPTION 'Pedido encerrado na 99Food.'; END IF;
 IF length(coalesce(d->'payload','{}')::text)>8000 THEN RAISE EXCEPTION 'Dados excessivos.'; END IF;
 INSERT INTO private.gastronomia_99food_sandbox_comandos(chave,order_id,acao,payload,criado_por) VALUES((d->>'chave')::uuid,o.order_id,p_acao,coalesce(d->'payload','{}'),auth.uid()) RETURNING * INTO cmd;
 RETURN jsonb_build_object('id',cmd.id,'estado',cmd.estado);
END $function$

-- private.gastronomia_99food_sandbox_disparar()
CREATE OR REPLACE FUNCTION private.gastronomia_99food_sandbox_disparar()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE instante text:=floor(extract(epoch FROM clock_timestamp()))::bigint::text; corpo text:=jsonb_build_object('acao','worker')::text; assinatura text; req bigint;
BEGIN
 SELECT encode(extensions.hmac(instante||'.'||corpo,worker_segredo,'sha256'),'hex') INTO assinatura FROM private.gastronomia_99food_sandbox_runtime WHERE id;
 SELECT net.http_post(url:='https://etulhyboogqhyyevpnlo.supabase.co/functions/v1/gastronomia-99food-sandbox-aceite',body:=corpo::jsonb,headers:=jsonb_build_object('Content-Type','application/json','x-99food-momento',instante,'x-99food-assinatura',assinatura),timeout_milliseconds:=55000) INTO req;
 RETURN req;
END $function$

-- private.gastronomia_99food_sandbox_imprimir(e uuid, pedido text, p_normalizado jsonb, chave uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_sandbox_imprimir(e uuid, pedido text, p_normalizado jsonb, chave uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p public.gastronomia_99food_sandbox_recebimentos;n jsonb;reimprimir boolean:=true;item jsonb;addon jsonb;itens jsonb:='[]';filhos jsonb;via text;emp text;key text;
BEGIN
 SELECT * INTO p FROM public.gastronomia_99food_sandbox_recebimentos WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=pedido FOR UPDATE;
 IF e<>'773dfacb-c0e7-4bd9-8eb4-5208818b1848'::uuid OR p.order_id IS NULL OR p_normalizado->>'order_id' IS DISTINCT FROM pedido OR NOT private.gastronomia_99food_impressao_pronta(e) THEN RAISE EXCEPTION 'Selecione a impressora da Gastronomia e conecte o Print Agent.';END IF;
 n:=p_normalizado;SELECT nome INTO emp FROM public.empresas WHERE id=e;
 FOR item IN SELECT value FROM jsonb_array_elements(n->'itens') LOOP
  filhos:='[]';FOR addon IN SELECT value FROM jsonb_array_elements(item->'adicionais') LOOP filhos:=filhos||jsonb_build_array(jsonb_build_object('nome',addon->>'nome','quantidade',addon->'quantidade'));END LOOP;
  itens:=itens||jsonb_build_array(jsonb_build_object('nome',item->>'nome','quantidade',item->'quantidade','preco_unitario',round((item->>'total')::numeric/100/(item->>'quantidade')::numeric,2),'subtotal',(item->>'total')::numeric/100,'observacao',item->>'observacao','filhos',filhos));
 END LOOP;
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','99FOOD #'||coalesce(p.order_index::text,'')||' — ID '||pedido),jsonb_build_object('nome',concat_ws(' · ',n->>'cliente',n->>'telefone',n->>'endereco',n->>'complemento',n->>'referencia')),jsonb_build_object('nome','Observação: '||coalesce(n->>'observacao','')));
 -- Linhas de preço separadas, sem descontar o cupom duas vezes.
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','Itens: R$ '||to_char((n#>>'{precos,itens}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Desconto dos itens: R$ '||to_char((n#>>'{precos,desconto_itens}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Entrega: R$ '||to_char((n#>>'{precos,entrega}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Taxa de serviço: R$ '||to_char((n#>>'{precos,servico}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Total cliente: R$ '||coalesce(to_char((n#>>'{precos,total_cliente}')::numeric/100,'FM999999990.00'),'não informado pela 99Food')),jsonb_build_object('nome','Total informado para a loja: R$ '||to_char((n#>>'{precos,total_loja}')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','Pago/repasse pela plataforma: R$ '||to_char((n->>'pago_online')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','A conferir presencialmente: R$ '||to_char((n->>'a_cobrar')::numeric/100,'FM999999990.00')),jsonb_build_object('nome','PEDIDO NÃO FISCAL — recebimento presencial depende da confirmação do caixa'));
 FOR item IN SELECT jsonb_build_object('nome',v.rotulo||': R$ '||to_char((n#>>ARRAY['precos',v.campo])::numeric/100,'FM999999990.00')) FROM (VALUES ('desconto_entrega','Desconto de entrega'),('entrega_original','Entrega antes dos descontos'),('pedido_minimo','Taxa de pedido mínimo'),('complemento_minimo','Complemento de pedido mínimo'),('gorjeta','Gorjeta'),('cupom','Cupom (já incluído nos descontos)'),('subsidio_loja','Promoção custeada pela loja'),('reembolso','Reembolso'),('cancelamento_parcial','Cancelamento parcial'))v(campo,rotulo) WHERE coalesce((n#>>ARRAY['precos',v.campo])::numeric,0)>0 LOOP itens:=itens||jsonb_build_array(item);END LOOP;
 itens:=itens||jsonb_build_array(jsonb_build_object('nome','Canal de pagamento 99Food: '||coalesce(n->>'pay_channel','não informado')));
 FOREACH via IN ARRAY ARRAY['COZINHA','CONFERÊNCIA CAIXA'] LOOP
  key:='gastronomia:99food:teste:'||pedido||':'||via||CASE WHEN reimprimir THEN ':'||chave::text ELSE '' END;
  PERFORM private.impressao_job_criar(e,'caixa','pedido_bar',key,(CASE WHEN reimprimir THEN 'REIMPRESSÃO · ' ELSE '' END)||'99FOOD TESTE '||via||' #'||p.order_index,
   jsonb_build_object('gastronomia_atendimento_id',NULL,'gastronomia_impressora_propria',true,'versao',1,'tipo','pedido_bar','empresa',emp||' — 99FOOD TESTE #'||p.order_index,'setor',via,'data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',itens),auth.uid());
 END LOOP;
END $function$

-- private.gastronomia_99food_sandbox_pedidos(p_empresa uuid, p_order_id text)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_sandbox_pedidos(p_empresa uuid, p_order_id text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE empresa uuid:=private.empresa_id_ativa();
BEGIN
 IF auth.uid() IS NULL OR empresa IS DISTINCT FROM p_empresa OR empresa IS DISTINCT FROM '773dfacb-c0e7-4bd9-8eb4-5208818b1848'::uuid THEN RETURN '[]'; END IF;
 PERFORM private.gastronomia_exigir('gastronomia_pedidos');
 RETURN(SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY recebido_em DESC),'[]') FROM(
  SELECT p.order_id,p.order_index,p.recebido_em,p.estado,p.status_99food,p.pronto,p.detalhe,p.ultima_consulta,p.ultimo_erro,
   (SELECT coalesce(jsonb_agg(to_jsonb(c) ORDER BY criado_em DESC),'[]') FROM(SELECT id,acao,estado,criado_em,atualizado_em,erro,request_id FROM private.gastronomia_99food_sandbox_comandos WHERE order_id=p.order_id ORDER BY criado_em DESC LIMIT 20)c) comandos,
   (SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',ev.tipo,'recebido_em',ev.recebido_em,'erro',ev.erro,'dados',CASE WHEN ev.tipo IN ('orderCancelApply','orderRefundApply') THEN ev.payload->'data' END) ORDER BY ev.recebido_em DESC),'[]') FROM(SELECT * FROM private.gastronomia_99food_sandbox_eventos WHERE order_id=p.order_id ORDER BY recebido_em DESC LIMIT 20)ev) eventos
  FROM public.gastronomia_99food_sandbox_recebimentos p WHERE p.app_shop_id='florest-gastronomia-teste-01' AND (p_order_id IS NULL OR p.order_id=p_order_id) ORDER BY p.recebido_em DESC LIMIT 30)t);
END $function$

-- private.gastronomia_99food_sandbox_worker(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_sandbox_worker(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE r private.gastronomia_99food_sandbox_runtime; d jsonb:=coalesce(p_dados,'{}');
 o public.gastronomia_99food_sandbox_recebimentos; x jsonb; lease uuid; n integer;
BEGIN
 IF p_acao='validar_cron' THEN
  SELECT * INTO r FROM private.gastronomia_99food_sandbox_runtime WHERE id;
  IF coalesce(d->>'momento','') !~ '^[0-9]{10}$' OR abs(extract(epoch FROM clock_timestamp())-(d->>'momento')::numeric)>90 THEN RETURN 'false'; END IF;
  RETURN to_jsonb(encode(extensions.hmac((d->>'momento')||'.'||(d->>'corpo'),r.worker_segredo,'sha256'),'hex')=coalesce(d->>'assinatura',''));
 ELSIF p_acao='reservar' THEN
  lease:=gen_random_uuid();
  UPDATE private.gastronomia_99food_sandbox_runtime SET worker_reserva=lease,worker_ate=now()+interval '90 seconds',worker_proxima=now()+interval '10 seconds'
   WHERE id AND (worker_ate IS NULL OR worker_ate<now()) AND (worker_proxima IS NULL OR worker_proxima<=now());
  IF NOT FOUND THEN RETURN 'null'; END IF;
  RETURN to_jsonb(lease);
 ELSIF p_acao='liberar' THEN
  UPDATE private.gastronomia_99food_sandbox_runtime SET worker_reserva=NULL,worker_ate=NULL,ultima_execucao=now(),ultimo_erro=nullif(left(d->>'erro',500),'') WHERE id AND worker_reserva=(d->>'reserva')::uuid;
  RETURN 'true';
 ELSIF p_acao='token' THEN
  SELECT * INTO r FROM private.gastronomia_99food_sandbox_runtime WHERE id;
  RETURN jsonb_build_object('token',r.auth_token,'expira_em',r.token_expira_em,'consultar_apos',r.token_consultar_apos,'renovar_apos',r.token_renovar_apos);
 ELSIF p_acao='token_reservar' THEN
  UPDATE private.gastronomia_99food_sandbox_runtime SET token_consultar_apos=now()+interval '30 seconds' WHERE id AND token_consultar_apos<=now();
  RETURN to_jsonb(FOUND);
 ELSIF p_acao='token_renovar' THEN
  UPDATE private.gastronomia_99food_sandbox_runtime SET token_renovar_apos=now()+interval '2 minutes' WHERE id AND token_renovar_apos<=now();
  RETURN to_jsonb(FOUND);
 ELSIF p_acao='token_salvar' THEN
  IF length(coalesce(d->>'token','')) NOT BETWEEN 1 AND 4096 OR (d->>'expira_em')::timestamptz<=now() THEN RAISE EXCEPTION 'Token inválido.'; END IF;
  UPDATE private.gastronomia_99food_sandbox_runtime SET auth_token=d->>'token',token_expira_em=(d->>'expira_em')::timestamptz,ultima_autenticacao=now(),token_erro=NULL WHERE id;
  RETURN 'true';
 ELSIF p_acao='token_erro' THEN
  UPDATE private.gastronomia_99food_sandbox_runtime SET token_erro=left(d->>'erro',500),auth_token=NULL,token_expira_em=NULL WHERE id;
  RETURN 'true';
 ELSIF p_acao='evento' THEN
  -- O endpoint já verificou assinatura e vínculo. O RPC também limita a loja de teste.
  x:=d->'payload';
  IF x->>'app_id'<>'5764607791191296200' OR x->>'app_shop_id'<>'florest-gastronomia-teste-01' OR coalesce(x->>'type','')='' THEN RAISE EXCEPTION 'Evento de outra loja.'; END IF;
  IF x#>>'{data,order_info,shop,shop_id}' IS NOT NULL AND x#>>'{data,order_info,shop,shop_id}'<>'5764619883330929453' THEN RAISE EXCEPTION 'Loja divergente.'; END IF;
  IF coalesce(d->>'order_id','')<>'' AND (d->>'order_id') !~ '^[1-9][0-9]{0,18}$' THEN RAISE EXCEPTION 'Pedido inválido.'; END IF;
  INSERT INTO private.gastronomia_99food_sandbox_eventos(id,tipo,order_id,payload,processado_em)
   VALUES(d->>'id',x->>'type',nullif(d->>'order_id',''),x,CASE WHEN coalesce(d->>'order_id','')='' THEN now() END) ON CONFLICT DO NOTHING;
  IF coalesce(d->>'order_id','')<>'' THEN
   INSERT INTO public.gastronomia_99food_sandbox_recebimentos(app_shop_id,order_id,order_index,detalhe,status_99food)
    VALUES('florest-gastronomia-teste-01',d->>'order_id',CASE WHEN (x#>>'{data,order_info,order_index}') ~ '^[0-9]{1,9}$' THEN (x#>>'{data,order_info,order_index}')::integer END,
     CASE WHEN x->>'type'='orderNew' THEN x#>'{data,order_info}' END,CASE WHEN x->>'type'='orderNew' THEN 100 END)
    ON CONFLICT DO NOTHING;
   IF x->>'type'='orderReady' THEN UPDATE public.gastronomia_99food_sandbox_recebimentos SET pronto=true WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id'; END IF;
  END IF;
  RETURN 'true';
 ELSIF p_acao='fila' THEN
  -- No máximo quatro consultas por execução; abaixo do limite de 10/10s da API.
  RETURN jsonb_build_object('eventos',(SELECT coalesce(jsonb_agg(to_jsonb(t)),'[]') FROM(SELECT id,order_id,tipo FROM private.gastronomia_99food_sandbox_eventos WHERE processado_em IS NULL AND tentar_apos<=now() AND tentativas<10 ORDER BY recebido_em LIMIT 3)t),
   'comando',(SELECT to_jsonb(t) FROM(SELECT id,order_id,acao,payload,estado,atualizado_em FROM private.gastronomia_99food_sandbox_comandos WHERE estado IN ('pendente','enviando','enviado','incerto') ORDER BY CASE WHEN estado='pendente' THEN 0 ELSE 1 END,atualizado_em LIMIT 1)t),
   'reconciliar',(SELECT coalesce(jsonb_agg(order_id),'[]') FROM(SELECT order_id FROM public.gastronomia_99food_sandbox_recebimentos WHERE app_shop_id='florest-gastronomia-teste-01' AND (ultima_consulta IS NULL OR ultima_consulta<now()-interval '2 minutes') AND coalesce(ultimo_erro,'') NOT LIKE '%12004%' AND recebido_em>now()-interval '3 days' AND (status_99food IS NULL OR status_99food NOT IN (600,901,902,903,921,922,923,941,942,943,944,945,946,961,971,981)) ORDER BY ultima_consulta NULLS FIRST LIMIT 1)t));
 ELSIF p_acao='evento_resultado' THEN
  UPDATE private.gastronomia_99food_sandbox_eventos SET tentativas=tentativas+1,erro=nullif(left(d->>'erro',500),''),processado_em=CASE WHEN coalesce(d->>'erro','')='' THEN now() END,tentar_apos=now()+least(interval '15 minutes',interval '30 seconds'*power(2,least(tentativas,5))) WHERE id=d->>'id';
  RETURN 'true';
 ELSIF p_acao='pedido' THEN
  SELECT * INTO o FROM public.gastronomia_99food_sandbox_recebimentos WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id';
  RETURN to_jsonb(o)||jsonb_build_object('solicitacoes',(SELECT coalesce(jsonb_agg((payload->'data')||jsonb_build_object('tipo',tipo,'recebido_em',recebido_em)),'[]') FROM private.gastronomia_99food_sandbox_eventos WHERE order_id=o.order_id AND tipo IN ('orderCancelApply','orderRefundApply')));
 ELSIF p_acao='detalhe' THEN
  x:=d->'detalhe';n:=(x->>'status')::integer;
  IF x->>'order_id' IS DISTINCT FROM d->>'order_id' OR coalesce(x#>>'{shop,shop_id}',x->>'shop_id') IS DISTINCT FROM '5764619883330929453' OR n IS NULL THEN RAISE EXCEPTION 'Detalhe de outra loja.'; END IF;
  SELECT * INTO o FROM public.gastronomia_99food_sandbox_recebimentos WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id' FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Pedido não recebido.'; END IF;
  -- Não reabrir pedido terminal com uma consulta atrasada.
  IF (o.status_99food=600 OR o.status_99food>=900) AND n<600 THEN RETURN to_jsonb(o); END IF;
  UPDATE public.gastronomia_99food_sandbox_recebimentos SET detalhe=x,status_99food=n,order_index=coalesce((x->>'order_index')::integer,order_index),
    estado=CASE WHEN n>=900 OR n=600 THEN 'encerrado' WHEN n>=200 THEN 'aceito' ELSE 'recebido' END,ultima_consulta=now(),atualizado_em=now(),ultimo_erro=NULL
   WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id' RETURNING * INTO o;
  RETURN to_jsonb(o);
 ELSIF p_acao='pedido_erro' THEN
  UPDATE public.gastronomia_99food_sandbox_recebimentos SET ultimo_erro=left(d->>'erro',500),ultima_consulta=now() WHERE app_shop_id='florest-gastronomia-teste-01' AND order_id=d->>'order_id'; RETURN 'true';
 ELSIF p_acao='comando_resultado' THEN
  UPDATE private.gastronomia_99food_sandbox_comandos SET estado=d->>'estado',erro=nullif(left(d->>'erro',500),''),request_id=coalesce(nullif(d->>'request_id',''),request_id),atualizado_em=now() WHERE id=(d->>'id')::uuid;
  RETURN 'true';
 END IF;
 RAISE EXCEPTION 'Operação interna inválida.';
END $function$

-- private.gastronomia_99food_vincular_normalizado(e uuid, n jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_99food_vincular_normalizado(e uuid, n jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE item jsonb;addon jsonb;product uuid;items jsonb:='[]';addons jsonb;
BEGIN
 FOR item IN SELECT value FROM jsonb_array_elements(n->'itens') LOOP
  SELECT produto_id INTO product FROM private.gastronomia_99food_vinculos WHERE empresa_id=e AND tipo='produto' AND codigo_externo=item->>'codigo_externo' AND ativo;
  IF product IS NULL THEN RAISE EXCEPTION 'Vincule o produto 99Food % (%).',item->>'nome',item->>'codigo_externo'; END IF;
  item:=item||jsonb_build_object('produto_id',product);addons:='[]';
  FOR addon IN SELECT value FROM jsonb_array_elements(item->'adicionais') LOOP
   SELECT produto_id INTO product FROM private.gastronomia_99food_vinculos WHERE empresa_id=e AND tipo='adicional' AND codigo_externo=addon->>'codigo_externo' AND ativo;
   IF product IS NULL THEN RAISE EXCEPTION 'Vincule o complemento 99Food % (%).',addon->>'nome',addon->>'codigo_externo'; END IF;
   addons:=addons||jsonb_build_array(addon||jsonb_build_object('produto_id',product));
  END LOOP;
  items:=items||jsonb_build_array(item||jsonb_build_object('adicionais',addons));
 END LOOP;
 RETURN n||jsonb_build_object('itens',items);
END $function$

-- private.gastronomia_caixa_calcular(p_caixa caixas)
CREATE OR REPLACE FUNCTION private.gastronomia_caixa_calcular(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE formas jsonb; recebido numeric; dinheiro numeric; despesas numeric; despesas_dinheiro numeric; canais jsonb; aberto numeric; BEGIN IF p_caixa.status='fechado' AND p_caixa.fechamento_resumo IS NOT NULL THEN RETURN p_caixa.fechamento_resumo; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('forma',f,'total',v)),'[]'),coalesce(sum(v),0),coalesce(sum(v) FILTER(WHERE f='Dinheiro'),0) INTO formas,recebido,dinheiro FROM (SELECT forma f,sum(valor) v FROM public.gastronomia_pagamentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND NOT estornado GROUP BY forma) x;
 SELECT coalesce(sum(p.valor),0) INTO despesas FROM public.despesas_pagamentos p WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id;
 SELECT coalesce(sum(f.valor),0) INTO despesas_dinheiro FROM public.despesas_pagamentos p JOIN public.despesas_pagamentos_formas f ON f.empresa_id=p.empresa_id AND f.pagamento_id=p.id WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id AND f.forma_pagamento='Dinheiro';
 SELECT coalesce(jsonb_agg(jsonb_build_object('canal',tipo,'recebido',v)),'[]') INTO canais FROM (SELECT a.tipo,sum(p.valor) v FROM public.gastronomia_pagamentos p JOIN public.gastronomia_atendimentos a ON a.empresa_id=p.empresa_id AND a.id=p.atendimento_id WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id AND NOT p.estornado GROUP BY a.tipo) x;
 SELECT coalesce(sum(greatest(private.gastronomia_total(a.id,a.empresa_id)-private.gastronomia_pago(a.id,a.empresa_id),0)),0) INTO aberto FROM public.gastronomia_atendimentos a WHERE a.empresa_id=p_caixa.empresa_id AND a.estado IN ('aberto','em_ajuste');
 RETURN jsonb_build_object('tipo_caixa','GASTRONOMIA','valor_inicial',p_caixa.valor_inicial,'por_forma',formas,'total_recebido',recebido,'por_canal',canais,'a_receber_operacao',aberto,'saidas_contas_pagar',jsonb_build_object('total',despesas,'dinheiro',despesas_dinheiro),'saldo_apos_despesas',recebido-despesas,'saldo_dinheiro_esperado',p_caixa.valor_inicial+dinheiro-despesas_dinheiro);
END $function$

-- private.gastronomia_consumidor_confirmado()
CREATE OR REPLACE FUNCTION private.gastronomia_consumidor_confirmado()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_telefone text:=private.gastronomia_telefone_canonico(NEW.dados->>'telefone'); cliente uuid; qtd int;
BEGIN
 -- O link, a empresa e a mesa já foram validados pelo RPC; conferir o vínculo novamente.
 IF NOT EXISTS(SELECT 1 FROM private.gastronomia_links l JOIN public.gastronomia_atendimentos a ON a.id=NEW.atendimento_id AND a.empresa_id=l.empresa_id WHERE l.id=NEW.link_id AND l.empresa_id=NEW.empresa_id AND l.mesa_id IS NOT DISTINCT FROM a.mesa_id) THEN RAISE EXCEPTION 'Vínculo de empresa ou mesa inválido.' USING ERRCODE='42501'; END IF;
 IF v_telefone !~ '^[1-9][0-9]{9,10}$' OR length(btrim(coalesce(NEW.dados->>'nome','')))<2 THEN RAISE EXCEPTION 'Informe nome e telefone com DDD válidos.'; END IF;
 -- Serializa cadastros concorrentes pelo mesmo telefone na mesma empresa.
 PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||':consumidor:'||v_telefone,0));
 SELECT c.id INTO cliente FROM public.clientes c WHERE c.empresa_id=NEW.empresa_id AND private.gastronomia_telefone_canonico(c.telefone)=v_telefone ORDER BY c.criado_em,c.id LIMIT 1;
 IF cliente IS NULL THEN
  -- Limite adicional de novos cadastros. Mesmo pedido repetido não dispara o trigger novamente.
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||':consumidor:limite',0));
  SELECT count(*) INTO qtd FROM private.gastronomia_pedidos_publicos p WHERE p.empresa_id=NEW.empresa_id AND p.consumidor_id IS NOT NULL AND p.criado_em>now()-interval '1 minute';
  IF qtd>=60 THEN RAISE EXCEPTION 'Limite temporário de cadastros. Aguarde ou chame o atendimento.'; END IF;
  INSERT INTO public.clientes(empresa_id,nome,telefone) VALUES(NEW.empresa_id,btrim(NEW.dados->>'nome'),v_telefone) RETURNING id INTO cliente;
 END IF;
 UPDATE private.gastronomia_pedidos_publicos SET consumidor_id=cliente WHERE empresa_id=NEW.empresa_id AND chave=NEW.chave;
 -- Mesa compartilhada: manter o primeiro responsável; o consumidor de cada pedido fica separado.
 UPDATE public.gastronomia_atendimentos SET cliente_id=cliente WHERE id=NEW.atendimento_id AND empresa_id=NEW.empresa_id AND cliente_id IS NULL;
 UPDATE public.gastronomia_itens SET snapshot=snapshot||jsonb_build_object('consumidor_id',cliente)
 WHERE empresa_id=NEW.empresa_id AND atendimento_id=NEW.atendimento_id AND snapshot->>'lote'=NEW.chave::text;
 RETURN NEW;
END $function$

-- private.gastronomia_duas_vias(p_id uuid, p_e uuid, p_lote uuid, p_reimpressao boolean)
CREATE OR REPLACE FUNCTION private.gastronomia_duas_vias(p_id uuid, p_e uuid, p_lote uuid, p_reimpressao boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a public.gastronomia_atendimentos; itens jsonb; emp text; via text; job uuid;
BEGIN
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_id AND empresa_id=p_e;
 IF a.origem='99food' THEN
  PERFORM private.gastronomia_99food_imprimir(p_e,(SELECT order_id FROM private.gastronomia_99food_operacao_pedidos WHERE empresa_id=p_e AND atendimento_id=p_id),p_reimpressao,p_lote);RETURN;
 END IF;
 IF a.origem='ifood' THEN PERFORM private.gastronomia_ifood_imprimir(p_id,p_e,p_lote,p_reimpressao);RETURN;END IF;
 SELECT nome INTO emp FROM public.empresas WHERE id=p_e;
 SELECT jsonb_agg(jsonb_build_object('nome',i.snapshot->>'produto_nome','quantidade',i.quantidade,'preco_unitario',i.preco_unitario,'subtotal',round(i.quantidade*i.preco_unitario,2),'observacao',i.snapshot->>'observacao','filhos',(SELECT coalesce(jsonb_agg(jsonb_build_object('nome',c->>'produto_nome','quantidade',c->'quantidade','grupo',c->>'grupo_nome')),'[]') FROM jsonb_array_elements(i.snapshot->'escolhas_resolvidas') c)) ORDER BY i.criado_em,i.id) INTO itens FROM public.gastronomia_itens i WHERE i.empresa_id=p_e AND i.atendimento_id=p_id AND NOT i.cancelado AND (p_reimpressao OR i.snapshot->>'lote'=p_lote::text);
 IF itens IS NULL THEN RETURN; END IF;
 FOREACH via IN ARRAY ARRAY['COZINHA','CONFERÊNCIA CAIXA'] LOOP
  job:=private.impressao_job_criar(p_e,'caixa','pedido_bar','gastronomia:duas:'||p_lote||':'||via,(CASE WHEN p_reimpressao THEN 'REIMPRESSÃO · ' ELSE '' END)||via||' #'||a.numero,
   jsonb_build_object('gastronomia_atendimento_id',p_id,'gastronomia_impressora_propria',true,'versao',1,'tipo','pedido_bar','empresa',emp||' — '||upper(a.tipo)||' #'||a.numero,'setor',(CASE WHEN p_reimpressao THEN 'REIMPRESSÃO · ' ELSE '' END)||via,'mesa',(SELECT numero FROM public.gastronomia_mesas WHERE empresa_id=p_e AND id=a.mesa_id),'data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',itens||jsonb_build_array(jsonb_build_object('nome',concat_ws(' · ',a.cliente_nome,a.telefone,a.endereco,a.referencia)),jsonb_build_object('nome','PEDIDO NÃO FISCAL — pagamento somente após confirmação do caixa'))),auth.uid());
 END LOOP;
END $function$

-- private.gastronomia_exigir(p_perm text)
CREATE OR REPLACE FUNCTION private.gastronomia_exigir(p_perm text)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$DECLARE e uuid:=private.exigir_empresa_ativa(); BEGIN IF NOT private.empresa_tem_modulo('gastronomia') OR NOT private.perm('gastronomia_visualizar') OR NOT private.perm(p_perm) THEN RAISE EXCEPTION 'Módulo Gastronomia ou permissão indisponível.' USING ERRCODE='42501'; END IF; RETURN e; END $function$

-- private.gastronomia_financeiro_detalhe(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_financeiro_detalhe(p_id uuid, p_e uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('subtotal',round(coalesce((SELECT sum(i.quantidade*i.preco_unitario) FROM public.gastronomia_itens i WHERE i.empresa_id=p_e AND i.atendimento_id=a.id AND NOT i.cancelado),0),2),
 'desconto',a.desconto,'acrescimo',a.acrescimo,'entrega',CASE WHEN a.tipo='entrega' THEN a.taxa_entrega ELSE 0 END,
 'servico',jsonb_build_object('regra',a.servico_regra,'percentual',a.servico_percentual,'base',a.servico_base,'valor',a.taxa_servico),
 'total',private.gastronomia_total(a.id,p_e),'recebido',private.gastronomia_pago(a.id,p_e),'saldo',greatest(private.gastronomia_total(a.id,p_e)-private.gastronomia_pago(a.id,p_e),0))
 FROM public.gastronomia_atendimentos a WHERE a.id=p_id AND a.empresa_id=p_e
$function$

-- private.gastronomia_foto_pode_inserir(p_nome text)
CREATE OR REPLACE FUNCTION private.gastronomia_foto_pode_inserir(p_nome text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar');
BEGIN
 RETURN split_part(p_nome,'/',1)=e::text
  AND EXISTS(SELECT 1 FROM public.produtos p WHERE p.empresa_id=e AND p.id::text=split_part(p_nome,'/',2) AND p.ativo);
END $function$

-- private.gastronomia_garcons_dono(p_ator uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_garcons_dono(p_ator uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid;
BEGIN
 SELECT p.empresa_id INTO e FROM public.perfis p JOIN public.empresas em ON em.id=p.empresa_id
 WHERE p.id=p_ator AND p.ativo AND p.papel='proprietario'
 AND em.status_conta='aprovado' AND NOT em.bloqueado
 AND EXISTS(SELECT 1 FROM public.empresa_modulos m WHERE m.empresa_id=p.empresa_id AND m.modulo='gastronomia' AND m.ativo);
 IF e IS NULL THEN RAISE EXCEPTION 'Somente o proprietário ativo da Gastronomia pode gerenciar garçons.' USING ERRCODE='42501'; END IF;
 RETURN e;
END $function$

-- private.gastronomia_ifood_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_admin(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir(CASE WHEN p_acao IN ('comando','pedidos') THEN 'gastronomia_pedidos' ELSE 'gastronomia_configurar' END); c private.gastronomia_ifood_config;
 d jsonb:=coalesce(p_dados,'{}'); result jsonb; secret_id uuid; p private.gastronomia_ifood_pedidos; cmd uuid; ac text;
BEGIN
 IF (d->>'empresa_esperada')::uuid IS DISTINCT FROM e THEN RAISE EXCEPTION 'A empresa da sessão mudou.' USING ERRCODE='42501'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia_ifood',0));
 SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=e FOR UPDATE;
 IF p_acao='pedidos' THEN RETURN private.gastronomia_ifood_painel(e); END IF;
 IF p_acao IN ('obter','salvar','vincular') THEN
  IF p_acao='salvar' AND c.habilitada AND ((d->>'merchant_id')::uuid IS DISTINCT FROM c.merchant_id OR d->>'ambiente' IS DISTINCT FROM c.ambiente) THEN RAISE EXCEPTION 'Pause a conexão antes de alterar a loja.'; END IF;
  result:=private.gastronomia_ifood_preparacao(p_acao,d);
 ELSIF p_acao='credenciais' THEN
  IF c.empresa_id IS NULL OR c.merchant_id IS NULL THEN RAISE EXCEPTION 'Salve primeiro a loja.'; END IF;
  IF c.habilitada THEN RAISE EXCEPTION 'Pause a conexão antes de alterar as credenciais.'; END IF;
  IF coalesce(length(d->>'clientSecret'),0)<20 OR NOT coalesce(d->>'clientId','') ~* '^[a-f0-9-]{36}$' THEN RAISE EXCEPTION 'Confira as credenciais do aplicativo.'; END IF;
  IF c.credencial_id IS NULL THEN
   SELECT vault.create_secret(jsonb_build_object('clientId',d->>'clientId','clientSecret',d->>'clientSecret')::text,'gastronomia_ifood_'||e) INTO secret_id;
  ELSE
   secret_id:=c.credencial_id;
   PERFORM vault.update_secret(secret_id,jsonb_build_object('clientId',d->>'clientId','clientSecret',d->>'clientSecret')::text);
  END IF;
  UPDATE private.gastronomia_ifood_config SET credencial_id=secret_id,ultimo_erro=NULL,versao=versao+1,atualizado_por=auth.uid(),atualizado_em=now() WHERE empresa_id=e;
 ELSIF p_acao='conciliar_alteracao' THEN
  PERFORM private.gastronomia_exigir('gastronomia_pedidos');PERFORM private.gastronomia_exigir('gastronomia_cancelar');
  SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND pedido_id=(d->>'pedido_id')::uuid FOR UPDATE;
  IF p.pedido_id IS NULL OR p.alteracao->>'evento_id' IS DISTINCT FROM d->>'evento_id' OR NOT coalesce((p.alteracao->>'requer_conciliacao')::boolean,false) OR d->>'confirmado' IS DISTINCT FROM 'true' THEN RAISE EXCEPTION 'Alteração ausente, atualizada ou ainda não conferida.';END IF;
  IF NOT c.habilitada THEN RAISE EXCEPTION 'Conexão pausada.';END IF;
  UPDATE private.gastronomia_ifood_pedidos SET alteracao=alteracao||jsonb_build_object('solicitada',true,'solicitada_por',auth.uid(),'solicitada_em',clock_timestamp(),'erro',NULL) WHERE empresa_id=e AND pedido_id=p.pedido_id;
 ELSIF p_acao='reprocessar' THEN
  UPDATE private.gastronomia_ifood_eventos SET estado='pendente',tentativas=0,proxima_tentativa=NULL WHERE empresa_id=e AND pedido_id=(d->>'pedido_id')::uuid AND estado='falha';
 ELSIF p_acao='pausar' THEN
  UPDATE private.gastronomia_ifood_config SET habilitada=false,versao=versao+1 WHERE empresa_id=e;
 ELSIF p_acao='comando' THEN
  PERFORM private.gastronomia_exigir('gastronomia_pedidos');
  IF NOT coalesce(c.habilitada,false) THEN RAISE EXCEPTION 'Conexão pausada.'; END IF;
  SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND merchant_id=c.merchant_id AND pedido_id=(d->>'pedido_id')::uuid FOR UPDATE;
  IF p.pedido_id IS NULL THEN RAISE EXCEPTION 'Pedido não encontrado nesta empresa.' USING ERRCODE='42501'; END IF;
  ac:=d->>'acao';
  IF ac IN ('confirmar','preparar','pronto','despachar') AND EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p.pedido_id AND acao='solicitar_cancelamento' AND estado IN ('pendente','enviado','incerto')) THEN RAISE EXCEPTION 'Cancelamento em andamento. Aguarde o resultado do iFood.';END IF;
  IF ac IN ('confirmar','preparar','pronto','despachar') AND coalesce((p.alteracao->>'requer_conciliacao')::boolean,false) THEN RAISE EXCEPTION 'Pedido alterado pelo iFood. Concilie os valores antes de continuar.';END IF;
 
  IF ac NOT IN ('confirmar','preparar','pronto','despachar','solicitar_cancelamento','aceitar_negociacao','recusar_negociacao','alternativa_negociacao') OR ac IS NULL THEN RAISE EXCEPTION 'Comando inválido.'; END IF;
  IF ac IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') THEN
   PERFORM private.gastronomia_exigir('gastronomia_cancelar');
   IF p.negociacao->>'disputeId' IS NULL OR coalesce((p.negociacao->>'expiresAt')::timestamptz,now()-interval '1 second')<=now() THEN RAISE EXCEPTION 'Negociação ausente ou expirada.'; END IF;
   IF d#>>'{payload,disputeId}' IS DISTINCT FROM p.negociacao->>'disputeId' THEN RAISE EXCEPTION 'Negociação de outro pedido.'; END IF;
   PERFORM private.gastronomia_ifood_resposta(p.negociacao,ac,d->'payload');
   IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos c WHERE c.empresa_id=e AND c.pedido_id=p.pedido_id AND c.acao IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') AND c.payload->>'disputeId'=p.negociacao->>'disputeId' AND c.estado IN ('pendente','enviado','incerto','confirmado')) THEN RAISE EXCEPTION 'Resposta já registrada para esta disputa. Aguarde o iFood.';END IF;

  END IF;
  IF p.estado_ifood IN ('cancelado','concluido') AND ac NOT IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') THEN RAISE EXCEPTION 'Pedido encerrado no iFood.'; END IF;
  IF (ac='confirmar' AND p.estado_ifood<>'recebido') OR (ac='preparar' AND p.estado_ifood<>'confirmado') OR (ac='pronto' AND p.estado_ifood NOT IN ('confirmado','em_preparo')) THEN RAISE EXCEPTION 'Aguarde a etapa anterior do pedido no iFood.'; END IF;
  IF ac='confirmar' THEN
   IF p.normalizado='{}' OR jsonb_array_length(coalesce(p.normalizado->'avisos','[]'))>0 THEN RAISE EXCEPTION 'Revise os vínculos e valores do pedido antes de confirmar.'; END IF;
   PERFORM private.gastronomia_ifood_validar_itens(e,p.normalizado);
  END IF;
  IF ac IN ('preparar','pronto','despachar') AND p.atendimento_id IS NULL THEN RAISE EXCEPTION 'Aguarde a confirmação e importação do pedido.'; END IF;
  IF ac='preparar' AND coalesce((p.normalizado->>'agendado')::boolean,false) AND (p.normalizado->>'inicio_preparo')::timestamptz>now() THEN RAISE EXCEPTION 'Aguarde o horário de preparo agendado.'; END IF;
  IF ac='despachar' AND (p.normalizado->>'tipo'<>'DELIVERY' OR p.normalizado->>'entrega_por'<>'MERCHANT' OR p.estado_ifood<>'pronto') THEN RAISE EXCEPTION 'Despacho exige pedido pronto com entrega própria.'; END IF;
  IF ac='solicitar_cancelamento' THEN
   PERFORM private.gastronomia_exigir('gastronomia_cancelar');
   IF length(coalesce(d#>>'{payload,cancellationCode}',''))=0 OR length(coalesce(d#>>'{payload,reason}',''))=0 THEN RAISE EXCEPTION 'Selecione o motivo de cancelamento consultado no iFood.'; END IF;
  END IF;
  -- Um comando incerto não é reenviado. Reconciliar por eventos antes de nova tentativa.
  IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p.pedido_id AND acao=ac AND estado IN ('pendente','enviado','incerto','confirmado') AND (ac NOT IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') OR payload->>'disputeId'=d#>>'{payload,disputeId}')) THEN RETURN jsonb_build_object('empresa_id',e,'mensagem','Comando já registrado; aguarde a confirmação do iFood.'); END IF;
  INSERT INTO private.gastronomia_ifood_comandos(empresa_id,pedido_id,chave,acao,payload)
  VALUES(e,p.pedido_id,(d->>'chave')::uuid,ac,coalesce(d->'payload','{}')) RETURNING id INTO cmd;
 ELSE RAISE EXCEPTION 'Ação iFood inválida.'; END IF;
 IF p_acao='comando' THEN RETURN private.gastronomia_ifood_painel(e); END IF;
 SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=e;
 IF result IS NULL THEN result:=private.gastronomia_ifood_preparacao('obter',jsonb_build_object('empresa_esperada',e)); END IF;
 RETURN result||jsonb_build_object('conectado',coalesce(c.habilitada,false),'credenciais_configuradas',c.credencial_id IS NOT NULL,
  'ultimo_poll',c.ultimo_poll,'ultimo_erro',c.ultimo_erro,'ultima_conexao',c.ultima_conexao,
  'pedidos',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.criado_em DESC),'[]') FROM (
   SELECT pedido_id,estado_ifood,atendimento_id,normalizado,revisao_motivo,negociacao,criado_em,
    (SELECT coalesce(jsonb_agg(jsonb_build_object('acao',acao,'estado',estado,'criado_em',criado_em)),'[]') FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=p1.pedido_id) comandos
   FROM private.gastronomia_ifood_pedidos p1 WHERE empresa_id=e ORDER BY criado_em DESC LIMIT 100) z));
END $function$

-- private.gastronomia_ifood_cancelamento(e uuid, pedido uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_cancelamento(e uuid, pedido uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('origem',coalesce(payload#>>'{metadata,CANCEL_ORIGIN}',payload#>>'{metadata,ORIGIN}'),'codigo',coalesce(payload#>>'{metadata,CANCEL_CODE}',payload#>>'{metadata,reason_code}'),'motivo',coalesce(payload#>>'{metadata,CANCEL_REASON}',payload#>>'{metadata,CANCEL_CODE_DESCRIPTION}',payload#>>'{metadata,details}'),'ocorrido_em',ocorrido_em) FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND pedido_id=pedido AND codigo IN ('CANCELLED','CAN') AND estado='processado' ORDER BY ocorrido_em DESC LIMIT 1
$function$

-- private.gastronomia_ifood_catalogo_config_trigger()
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_catalogo_config_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF (OLD.opcoes->'cardapio') IS DISTINCT FROM (NEW.opcoes->'cardapio') THEN PERFORM private.gastronomia_ifood_catalogo_enfileirar(NEW.empresa_id);END IF;RETURN NEW;END $function$

-- private.gastronomia_ifood_catalogo_disparar(e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_catalogo_disparar(e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE segredo text;momento text;corpo jsonb;assinatura text;BEGIN
 IF e<>'773dfacb-c0e7-4bd9-8eb4-5208818b1848' OR NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_config WHERE empresa_id=e AND habilitada AND ambiente='teste' AND merchant_id='9dc78f12-d874-4d66-a454-40268effa19d') OR NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_catalogo WHERE empresa_id=e AND estado='pendente') OR current_setting('ifood.catalogo_disparado',true)=e::text THEN RETURN;END IF;
 SELECT decrypted_secret INTO segredo FROM vault.decrypted_secrets WHERE name='gastronomia_ifood_cron';IF segredo IS NULL THEN RETURN;END IF;
 PERFORM set_config('ifood.catalogo_disparado',e::text,true);
 corpo:=jsonb_build_object('acao','cron','catalogo_empresa',e);momento:=floor(extract(epoch FROM clock_timestamp()))::bigint::text;assinatura:=encode(extensions.hmac(momento||':'||corpo::text,segredo,'sha256'),'hex');
 PERFORM net.http_post(url:='https://etulhyboogqhyyevpnlo.supabase.co/functions/v1/gastronomia-ifood',headers:=jsonb_build_object('Content-Type','application/json','x-ifood-worker',assinatura,'x-ifood-momento',momento),body:=corpo,timeout_milliseconds:=90000);
END $function$

-- private.gastronomia_ifood_catalogo_enfileirar(p_empresa uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_catalogo_enfileirar(p_empresa uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE c jsonb;r record;doc jsonb;grp jsonb;cat text;catname text;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_config WHERE empresa_id=p_empresa AND habilitada AND ambiente='teste' AND empresa_id='773dfacb-c0e7-4bd9-8eb4-5208818b1848' AND merchant_id='9dc78f12-d874-4d66-a454-40268effa19d') THEN RETURN;END IF;
 SELECT opcoes->'cardapio' INTO c FROM public.gastronomia_configuracoes WHERE empresa_id=p_empresa;
 FOR r IN SELECT p.*,m.value menu,bp.id operacional_id FROM public.produtos p
 LEFT JOIN LATERAL (SELECT value FROM jsonb_array_elements(coalesce(c->'produtos','[]')) WHERE value->>'id'=p.id::text LIMIT 1) m ON true
 LEFT JOIN private.gastronomia_produtos_operacionais bp ON bp.produto_id=p.id AND bp.empresa_id=p_empresa
 WHERE p.empresa_id=p_empresa AND coalesce(p.codigo,'') NOT LIKE 'IFTEST-%' AND (coalesce((m.value->>'ativo')::boolean,false) OR EXISTS(SELECT 1 FROM private.gastronomia_ifood_catalogo q WHERE q.empresa_id=p_empresa AND q.produto_id=p.id)) LOOP
 cat:=coalesce(r.menu->>'categoria','sem-categoria');
 SELECT coalesce((SELECT parent.value->>'nome' FROM jsonb_array_elements(coalesce(c->'categorias','[]')) parent WHERE parent.value->>'id'=x.value->>'pai')||' / ','')||(x.value->>'nome') INTO catname FROM jsonb_array_elements(coalesce(c->'categorias','[]')) x WHERE x.value->>'id'=cat;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',g.id,'nome',g.nome,'minimo',coalesce((c#>>ARRAY['regras_grupos',g.id::text,'minimo'])::int,g.quantidade_escolhas),'maximo',coalesce((c#>>ARRAY['regras_grupos',g.id::text,'maximo'])::int,g.quantidade_escolhas),'opcoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',o.id,'produto_id',p.id,'nome',p.nome,'ativo',p.ativo) ORDER BY o.ordem),'[]') FROM private.gastronomia_opcoes_operacionais o JOIN public.produtos p ON p.id=o.produto_id AND p.empresa_id=p_empresa WHERE o.empresa_id=p_empresa AND o.grupo_id=g.id)) ORDER BY g.ordem),'[]') INTO grp FROM private.gastronomia_grupos_operacionais g WHERE g.empresa_id=p_empresa AND g.bar_produto_id=r.operacional_id;
 doc:=jsonb_build_object('id',r.id,'nome',r.nome,'descricao',coalesce(r.menu->>'descricao',''),'contextos',coalesce(r.menu->'ifood_contextos','[]'),'preco',r.preco_venda,'foto',coalesce(r.menu->>'foto',''),'ativo',r.ativo AND coalesce((r.menu->>'ativo')::boolean,false) AND private.gastronomia_ifood_disponivel(r.menu->'ifood_horarios',clock_timestamp()),'categoria',cat,'categoria_nome',coalesce(catname,'Cardápio'),'grupos',grp);
 INSERT INTO private.gastronomia_ifood_catalogo(empresa_id,produto_id,item_id,payload,hash) VALUES(p_empresa,r.id,overlay(overlay(md5('florest-ifood-item:'||p_empresa::text||':'||r.id::text) placing '5' from 13 for 1) placing 'a' from 17 for 1)::uuid,doc,md5(doc::text))
 ON CONFLICT(empresa_id,produto_id) DO UPDATE SET payload=excluded.payload,hash=excluded.hash,estado='pendente',tentativas=0,proxima_tentativa=NULL,erro=NULL,atualizado_em=now(),lease_ate=NULL WHERE gastronomia_ifood_catalogo.hash<>excluded.hash;
 END LOOP; PERFORM private.gastronomia_ifood_catalogo_disparar(p_empresa);
END $function$

-- private.gastronomia_ifood_catalogo_produto_trigger()
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_catalogo_produto_trigger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN
 IF (OLD.nome,OLD.preco_venda,OLD.ativo) IS DISTINCT FROM (NEW.nome,NEW.preco_venda,NEW.ativo) THEN PERFORM private.gastronomia_ifood_catalogo_enfileirar(NEW.empresa_id);END IF;RETURN NEW;END $function$

-- private.gastronomia_ifood_conciliar(e uuid, pedido uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_conciliar(e uuid, pedido uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p private.gastronomia_ifood_pedidos;a public.gastronomia_atendimentos;n jsonb;dados jsonb;resolvido jsonb;i jsonb;x jsonb;r record;iid uuid;ord int:=0;idx int;subtotal numeric:=0;dif numeric;dest text;ator uuid;
BEGIN
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND pedido_id=pedido FOR UPDATE;
 IF NOT coalesce((p.alteracao->>'solicitada')::boolean,false) THEN RETURN;END IF;
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=e AND id=p.atendimento_id AND origem='ifood' FOR UPDATE;
 IF a.id IS NULL OR p.estado_ifood<>'confirmado' OR a.estado IN ('cancelado','finalizado') OR a.venda_id IS NOT NULL OR EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=e AND atendimento_id=a.id AND NOT estornado) OR EXISTS(SELECT 1 FROM public.gastronomia_preparo pr JOIN public.gastronomia_itens it ON it.id=pr.item_id AND it.empresa_id=e WHERE pr.empresa_id=e AND it.atendimento_id=a.id AND NOT it.cancelado AND pr.estado<>'novo') THEN RAISE EXCEPTION 'Conciliação automática indisponível: há preparo, recebimento, venda ou encerramento. Revise o financeiro e o estoque sem desfazer movimentações reais.';END IF;
 IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_comandos WHERE empresa_id=e AND pedido_id=pedido AND estado IN ('pendente','enviado','incerto')) THEN RAISE EXCEPTION 'Aguarde a conclusão dos comandos deste pedido antes de conciliar.';END IF;
 n:=p.alteracao->'atual';ator:=(p.alteracao->>'solicitada_por')::uuid;
 IF n->>'id' IS DISTINCT FROM pedido::text OR n->>'merchant_id' IS DISTINCT FROM p.merchant_id::text OR jsonb_array_length(coalesce(n->'avisos','[]'))>0 THEN RAISE EXCEPTION 'Confira os vínculos e valores da alteração antes de conciliar.';END IF;
 -- Desfaz somente as reservas de itens ainda não preparados e aplica o detalhe atual atomicamente.
 FOR r IN SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) quantidade FROM public.gastronomia_itens it CROSS JOIN LATERAL jsonb_array_elements(it.snapshot->'baixas') b WHERE it.empresa_id=e AND it.atendimento_id=a.id AND NOT it.cancelado GROUP BY 1 ORDER BY 1 LOOP
  UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=e AND id=r.produto;
 END LOOP;
 dados:=private.gastronomia_ifood_payload(e,n);resolvido:=private.gastronomia_resolver(dados,e);
 UPDATE public.gastronomia_itens SET cancelado=true WHERE empresa_id=e AND atendimento_id=a.id AND NOT cancelado;
 FOR x IN SELECT value FROM jsonb_array_elements(resolvido) LOOP
  i:=dados->ord;ord:=ord+1;
  x:=x||jsonb_build_object('ifood_observacao',i->>'observacao','lote',p.alteracao->>'evento_id','autor_publico','iFood','ifood_pedido_id',pedido,'preco_venda',round((i->>'ifood_total')::numeric/(i->>'quantidade')::numeric,2));
  INSERT INTO public.gastronomia_itens(empresa_id,atendimento_id,produto_id,quantidade,preco_unitario,snapshot) VALUES(e,a.id,(x->>'produto_id')::uuid,(x->>'quantidade')::numeric,(x->>'preco_venda')::numeric,x) RETURNING id INTO iid;
  subtotal:=subtotal+round((x->>'quantidade')::numeric*(x->>'preco_venda')::numeric,2);
  FOR dest IN SELECT DISTINCT z FROM (SELECT x->>'destino_operacional' z UNION SELECT v->>'destino_operacional' FROM jsonb_array_elements(x->'escolhas_resolvidas') v) s WHERE z IN ('bar','cozinha') LOOP
   INSERT INTO public.gastronomia_preparo(empresa_id,item_id,setor) VALUES(e,iid,dest);
  END LOOP;
 END LOOP;
 UPDATE public.gastronomia_atendimentos SET taxa_entrega=CASE WHEN tipo='entrega' THEN coalesce((p.detalhe#>>'{total,deliveryFee}')::numeric,0) ELSE 0 END WHERE empresa_id=e AND id=a.id;
 SELECT (n->>'total_empresa')::numeric/100-subtotal-taxa_entrega INTO dif FROM public.gastronomia_atendimentos WHERE empresa_id=e AND id=a.id;
 UPDATE public.gastronomia_atendimentos SET desconto=greatest(-dif,0),acrescimo=greatest(dif,0),versao=versao+1 WHERE empresa_id=e AND id=a.id;
 UPDATE private.gastronomia_ifood_pagamentos SET ativo=false WHERE empresa_id=e AND pedido_id=pedido;
 SELECT coalesce(max(indice),0)+1 INTO idx FROM private.gastronomia_ifood_pagamentos WHERE empresa_id=e AND pedido_id=pedido;
 FOR i IN SELECT value FROM jsonb_array_elements(n->'pagamentos') LOOP
  IF (i->>'valor')::bigint>0 THEN INSERT INTO private.gastronomia_ifood_pagamentos(empresa_id,merchant_id,pedido_id,indice,tipo,forma,valor_centavos,bandeira,valor_empresa_centavos) VALUES(e,p.merchant_id,pedido,idx,i->>'tipo',i->>'forma',(i->>'valor')::bigint,i->>'bandeira',(i->>'valor_empresa')::bigint);END IF;idx:=idx+1;
 END LOOP;
 UPDATE private.gastronomia_ifood_pedidos SET normalizado=n,total_centavos=(n->>'total')::bigint,pago_online_centavos=(n->>'pago_online')::bigint,a_cobrar_centavos=(n->>'a_cobrar')::bigint,alteracao=alteracao||jsonb_build_object('requer_conciliacao',false,'solicitada',false,'erro',NULL,'conciliado_em',clock_timestamp(),'conciliado_por',ator),revisao_motivo=NULL,atualizado_em=now() WHERE empresa_id=e AND pedido_id=pedido;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,autor,detalhes) VALUES(e,a.id,'ifood_evento',ator,jsonb_build_object('acao','conciliar_alteracao','pedido_id',pedido,'evento_id',p.alteracao->>'evento_id','anterior',p.normalizado,'atual',n));
 PERFORM private.gastronomia_ifood_imprimir(a.id,e,(p.alteracao->>'evento_id')::uuid,true);
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
END $function$

-- private.gastronomia_ifood_dados(d jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_dados(d jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
SELECT jsonb_build_object('endereco',left(coalesce(nullif(d#>>'{delivery,deliveryAddress,formattedAddress}',''),concat_ws(', ',d#>>'{delivery,deliveryAddress,streetName}',d#>>'{delivery,deliveryAddress,streetNumber}')),350),'bairro',d#>>'{delivery,deliveryAddress,neighborhood}','cidade',d#>>'{delivery,deliveryAddress,city}','uf',d#>>'{delivery,deliveryAddress,state}','cep',d#>>'{delivery,deliveryAddress,postalCode}','complemento',d#>>'{delivery,deliveryAddress,complement}','referencia',d#>>'{delivery,deliveryAddress,reference}','instrucoes',left(coalesce(d#>>'{delivery,observations}',d#>>'{takeout,observations}',d->>'extraInfo',''),1024),'observacoes',left(d->>'observations',1024),'codigo_coleta',d#>>'{delivery,pickupCode}','telefone',d#>>'{customer,phone,number}','localizador',d#>>'{customer,phone,localizer}','documento',coalesce(d#>>'{customer,documentNumber}',d#>>'{customer,taxPayerIdentificationNumber}',d#>>'{additionalInfo,taxPayerIdentificationNumber}'),'pagamentos',coalesce(d#>'{payments,methods}','[]'),'beneficios',coalesce(d->'benefits','[]'))
$function$

-- private.gastronomia_ifood_disponivel(regras jsonb, momento timestamp with time zone)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_disponivel(regras jsonb, momento timestamp with time zone)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
DECLARE r jsonb;dia int:=extract(dow FROM momento AT TIME ZONE 'America/Sao_Paulo');data_local date:=(momento AT TIME ZONE 'America/Sao_Paulo')::date;hora text:=to_char(momento AT TIME ZONE 'America/Sao_Paulo','HH24:MI');aberto boolean:=false;BEGIN
 IF regras IS NULL OR regras='[]' THEN RETURN true;END IF;
 IF jsonb_typeof(regras)<>'array' OR jsonb_array_length(regras)>30 THEN RAISE EXCEPTION 'Horários iFood inválidos.';END IF;
 FOR r IN SELECT value FROM jsonb_array_elements(regras) LOOP
  IF jsonb_typeof(r->'dias') IS DISTINCT FROM 'array' OR jsonb_array_length(r->'dias') NOT BETWEEN 1 AND 7 OR EXISTS(SELECT 1 FROM jsonb_array_elements_text(r->'dias') d WHERE d !~ '^[0-6]$') OR coalesce(r->>'inicio','')!~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' OR coalesce(r->>'fim','')!~ '^([01][0-9]|2[0-3]):[0-5][0-9]$' OR r->>'inicio'>=r->>'fim' THEN RAISE EXCEPTION 'Revise dias e horários do cardápio iFood.';END IF;
  IF r->>'de' IS NOT NULL AND r->>'ate' IS NOT NULL AND (r->>'de')::date>(r->>'ate')::date THEN RAISE EXCEPTION 'Período de datas iFood inválido.';END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements_text(r->'dias') d WHERE d::int=dia) AND hora>=r->>'inicio' AND hora<=r->>'fim' AND (r->>'de' IS NULL OR data_local>=(r->>'de')::date) AND (r->>'ate' IS NULL OR data_local<=(r->>'ate')::date) THEN aberto:=true;END IF;
 END LOOP;RETURN aberto;
END $function$

-- private.gastronomia_ifood_encerrar(p_empresa uuid, p_pedido uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_encerrar(p_empresa uuid, p_pedido uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE ip private.gastronomia_ifood_pedidos;a public.gastronomia_atendimentos;v uuid;total numeric;pago numeric;
BEGIN
 IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_empresa AND pedido_id=p_pedido AND coalesce((alteracao->>'requer_conciliacao')::boolean,false)) THEN RETURN false;END IF;
 SELECT * INTO ip FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_empresa AND pedido_id=p_pedido FOR UPDATE;
 IF ip.estado_ifood<>'concluido' OR ip.atendimento_id IS NULL THEN RETURN false;END IF;
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=p_empresa AND id=ip.atendimento_id AND origem='ifood' FOR UPDATE;
 IF a.id IS NULL OR a.estado='cancelado' THEN RETURN false;END IF;
 IF a.estado='finalizado' AND a.venda_id IS NOT NULL THEN RETURN true;END IF;
 IF ip.negociacao->>'status' IN ('ACCEPTED','ALTERNATIVE_REPLIED') AND (ip.negociacao->>'action' IS NULL OR ip.negociacao->>'action' IN ('PARTIAL_CANCELLATION','PROPOSED_AMOUNT_REFUND') OR ip.negociacao#>>'{selectedDisputeAlternative,type}' IN ('REFUND','BENEFIT')) THEN
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Conciliação de cancelamento parcial ou reembolso necessária antes de fechar a venda.' WHERE empresa_id=p_empresa AND pedido_id=p_pedido;RETURN false;
 END IF;
 total:=private.gastronomia_total(a.id,p_empresa);pago:=private.gastronomia_pago(a.id,p_empresa);
 IF total<=0 OR total<>pago THEN
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Pedido concluído no iFood. Registre o recebimento presencial ou confira a diferença de valores antes do fechamento.' WHERE empresa_id=p_empresa AND pedido_id=p_pedido;RETURN false;
 END IF;
 v:=private.gastronomia_venda(a.id,p_empresa);IF v IS NULL THEN RAISE EXCEPTION 'Venda iFood não confirmada.';END IF;
 UPDATE public.gastronomia_atendimentos SET estado='finalizado',finalizado_em=coalesce(finalizado_em,ip.ultimo_evento_em,now()),versao=versao+1,atualizado_em=now() WHERE empresa_id=p_empresa AND id=a.id;
 UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo=CASE WHEN revisao_motivo LIKE 'Pedido concluído no iFood.%' OR revisao_motivo LIKE '%DELIVERY_DROP_CODE_REQUESTED%' THEN NULL ELSE revisao_motivo END WHERE empresa_id=p_empresa AND pedido_id=p_pedido;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,detalhes) VALUES(p_empresa,a.id,'ifood_evento',jsonb_build_object('acao','concluir','pedido_id',p_pedido,'venda_id',v));
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_empresa,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN true;
END $function$

-- private.gastronomia_ifood_evento(p_e uuid, p_evento uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_evento(p_e uuid, p_evento uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE ev private.gastronomia_ifood_eventos; p private.gastronomia_ifood_pedidos; novo text; a uuid; r record;
BEGIN
 SELECT * INTO ev FROM private.gastronomia_ifood_eventos WHERE empresa_id=p_e AND evento_id=p_evento;
 IF ev.pedido_id IS NULL THEN RETURN; END IF;
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_e AND merchant_id=ev.merchant_id AND pedido_id=ev.pedido_id FOR UPDATE;
 IF p.pedido_id IS NULL THEN RAISE EXCEPTION 'Detalhes do pedido ainda não recebidos.'; END IF;
 IF ev.codigo IN ('HANDSHAKE_DISPUTE','HSD') THEN
  IF p.negociacao->>'disputeId'=coalesce(ev.payload#>>'{metadata,disputeId}',ev.payload#>>'{metadata,id}') AND p.negociacao->>'status' IS NOT NULL THEN
   UPDATE private.gastronomia_ifood_pedidos SET negociacao=private.gastronomia_ifood_negociacao(ev.payload->'metadata')||p.negociacao WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;RETURN;
  END IF;
  IF coalesce((p.negociacao->>'_evento_em')::timestamptz,(p.negociacao->>'createdAt')::timestamptz)>ev.ocorrido_em THEN RETURN;END IF;

  UPDATE private.gastronomia_ifood_pedidos SET negociacao=private.gastronomia_ifood_negociacao(ev.payload->'metadata')||jsonb_build_object('_evento_em',ev.ocorrido_em),revisao_motivo='Negociação pendente: responda antes do prazo no iFood.' WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;RETURN;
 ELSIF ev.codigo IN ('HANDSHAKE_SETTLEMENT','HSS') THEN
  UPDATE private.gastronomia_ifood_comandos SET estado='confirmado' WHERE empresa_id=p_e AND pedido_id=p.pedido_id AND acao IN ('aceitar_negociacao','recusar_negociacao','alternativa_negociacao') AND payload->>'disputeId'=ev.payload#>>'{metadata,disputeId}';
  UPDATE private.gastronomia_ifood_pedidos SET negociacao=coalesce(negociacao,'{}')||private.gastronomia_ifood_negociacao(ev.payload->'metadata'),revisao_motivo='Confira o resultado da negociação no iFood.' WHERE empresa_id=p_e AND pedido_id=ev.pedido_id AND (negociacao->>'disputeId' IS NULL OR negociacao->>'disputeId'=ev.payload#>>'{metadata,disputeId}');RETURN;
 END IF;
 
 IF ev.codigo IN ('ASSIGN_DRIVER','ADR','GOING_TO_ORIGIN','GTO','ARRIVED_AT_ORIGIN','AAO','COLLECTED','CLT','ARRIVED_AT_DESTINATION','AAD','DELIVERY_RETURNING_TO_ORIGIN','DRGO','DELIVERY_RETURNED_TO_ORIGIN','DRDO','DELIVERY_DROP_CODE_REQUESTED') THEN
  UPDATE private.gastronomia_ifood_pedidos SET logistica=jsonb_build_object('codigo',ev.codigo,'ocorrido_em',ev.ocorrido_em) WHERE empresa_id=p_e AND pedido_id=ev.pedido_id AND (logistica IS NULL OR (logistica->>'ocorrido_em')::timestamptz<=ev.ocorrido_em);

  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo=CASE WHEN revisao_motivo LIKE '%DELIVERY_DROP_CODE_REQUESTED%' THEN NULL ELSE revisao_motivo END WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;RETURN;
 END IF;
 
 IF ev.codigo IN ('CANCELLATION_REQUESTED','CAR') THEN
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Cancelamento solicitado — aguardando a decisão do iFood.' WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;RETURN;
 ELSIF ev.codigo IN ('CANCELLATION_REQUEST_FAILED','CARF') THEN
  UPDATE private.gastronomia_ifood_comandos SET estado='falha',erro='iFood recusou o cancelamento: '||left(coalesce(ev.payload#>>'{metadata,reason}',ev.payload#>>'{metadata,details}','confira o histórico do pedido'),250) WHERE empresa_id=p_e AND pedido_id=ev.pedido_id AND acao='solicitar_cancelamento' AND estado IN ('pendente','enviado','incerto');
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='iFood recusou o cancelamento. Confira o motivo e acompanhe o pedido: '||left(coalesce(ev.payload#>>'{metadata,reason}',ev.payload#>>'{metadata,details}','consulte o iFood'),200) WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;RETURN;
 END IF;
 IF ev.codigo IN ('ORDER_PATCHED','OPA') THEN
  IF (p.alteracao->>'ocorrido_em')::timestamptz>ev.ocorrido_em THEN RETURN;END IF;
  IF p.alteracao->>'evento_id' IS DISTINCT FROM ev.evento_id::text THEN RAISE EXCEPTION 'Consulte os detalhes atualizados antes de processar a alteração.';END IF;
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo=CASE WHEN atendimento_id IS NOT NULL THEN 'Alteração parcial recebida do iFood. Concilie itens, pagamentos e eventual documento fiscal antes do fechamento.' ELSE NULL END WHERE empresa_id=p_e AND pedido_id=p.pedido_id;
  INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
  RETURN;
 END IF;
 IF ev.codigo IN ('DELIVERY_ADDRESS_CHANGE_REQUESTED','DAR') THEN
  IF jsonb_typeof(ev.payload#>'{metadata,address}') IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'Mudança de endereço sem endereço válido.';END IF;
  IF EXISTS(SELECT 1 FROM private.gastronomia_ifood_eventos newer WHERE newer.empresa_id=p_e AND newer.pedido_id=p.pedido_id AND newer.codigo IN ('DELIVERY_ADDRESS_CHANGE_REQUESTED','DAR') AND newer.estado='processado' AND newer.ocorrido_em>ev.ocorrido_em) THEN RETURN;END IF;
  UPDATE private.gastronomia_ifood_pedidos SET detalhe=jsonb_set(jsonb_set(detalhe,'{delivery}',coalesce(detalhe->'delivery','{}')),'{delivery,deliveryAddress}',ev.payload#>'{metadata,address}'),revisao_motivo='Endereço atualizado pelo iFood. Avise a expedição e o entregador.' WHERE empresa_id=p_e AND pedido_id=p.pedido_id;
  IF p.atendimento_id IS NOT NULL THEN UPDATE public.gastronomia_atendimentos SET endereco=left(concat_ws(', ',ev.payload#>>'{metadata,address,streetName}',ev.payload#>>'{metadata,address,streetNumber}',ev.payload#>>'{metadata,address,neighborhood}',ev.payload#>>'{metadata,address,city}'),500),referencia=left(ev.payload#>>'{metadata,address,reference}',300),versao=versao+1 WHERE empresa_id=p_e AND id=p.atendimento_id;END IF;
  INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;RETURN;
 ELSIF ev.codigo IN ('RECOMMENDED_PREPARATION_START','RPS','DELIVERY_GROUP_ASSOCIATED','DGAC') THEN
  -- Eventos informativos não alteram nem regridem o estado operacional.
  RETURN;
 END IF;
 novo:=CASE ev.codigo WHEN 'PLACED' THEN 'recebido' WHEN 'PLC' THEN 'recebido' WHEN 'CONFIRMED' THEN 'confirmado' WHEN 'CFM' THEN 'confirmado' WHEN 'PREPARATION_STARTED' THEN 'em_preparo' WHEN 'PRS' THEN 'em_preparo' WHEN 'SEPARATION_STARTED' THEN 'em_preparo' WHEN 'SPS' THEN 'em_preparo' WHEN 'READY_TO_PICKUP' THEN 'pronto' WHEN 'RTP' THEN 'pronto' WHEN 'SEPARATION_ENDED' THEN 'pronto' WHEN 'SPE' THEN 'pronto' WHEN 'DISPATCHED' THEN 'despachado' WHEN 'DSP' THEN 'despachado' WHEN 'CONCLUDED' THEN 'concluido' WHEN 'CON' THEN 'concluido' WHEN 'CANCELLED' THEN 'cancelado' WHEN 'CAN' THEN 'cancelado' END;
 IF novo IS NULL THEN
  UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Evento iFood requer conferência: '||ev.codigo WHERE empresa_id=p_e AND pedido_id=ev.pedido_id; RETURN;
 END IF;
 IF p.ultimo_evento_em>ev.ocorrido_em OR p.estado_ifood='cancelado' OR (p.estado_ifood='concluido' AND novo<>'cancelado') THEN RETURN; END IF;
 IF novo<>'cancelado' AND array_position(ARRAY['recebido','confirmado','em_preparo','pronto','despachado','concluido'],novo)<array_position(ARRAY['recebido','confirmado','em_preparo','pronto','despachado','concluido'],p.estado_ifood) THEN RETURN; END IF;
 UPDATE private.gastronomia_ifood_pedidos SET estado_ifood=novo,revisao_motivo=CASE WHEN novo IN ('cancelado','concluido') AND revisao_motivo='Cancelamento solicitado — aguardando a decisão do iFood.' THEN NULL ELSE revisao_motivo END,ultimo_evento_em=ev.ocorrido_em,atualizado_em=now() WHERE empresa_id=p_e AND pedido_id=ev.pedido_id;
 UPDATE private.gastronomia_ifood_comandos SET estado='confirmado',confirmado_em=ev.ocorrido_em WHERE empresa_id=p_e AND pedido_id=p.pedido_id AND criado_em<=ev.ocorrido_em+interval '1 minute' AND estado IN ('enviado','incerto') AND (novo<>'cancelado' OR (coalesce(ev.payload#>>'{metadata,CANCEL_ORIGIN}','')='RESTAURANT' OR (coalesce(ev.payload#>>'{metadata,CANCEL_ORIGIN}','')<>'SCHEDULER' AND coalesce(ev.payload#>>'{metadata,ORIGIN}',ev.payload#>>'{metadata,additional_info,ORIGIN}','')='ORDER_API'))) AND acao=CASE novo WHEN 'confirmado' THEN 'confirmar' WHEN 'em_preparo' THEN 'preparar' WHEN 'pronto' THEN 'pronto' WHEN 'despachado' THEN 'despachar' WHEN 'cancelado' THEN 'solicitar_cancelamento' END;
 IF novo IN ('confirmado','em_preparo','pronto','despachado','concluido') AND p.atendimento_id IS NULL THEN
  BEGIN a:=private.gastronomia_ifood_importar(p_e,p.pedido_id);
  EXCEPTION WHEN OTHERS THEN UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Status recebido do iFood; importação local pendente: '||left(SQLERRM,220) WHERE empresa_id=p_e AND pedido_id=p.pedido_id;END;
 ELSE a:=p.atendimento_id; END IF;
 IF a IS NULL THEN INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;RETURN;END IF;
 IF novo IN ('em_preparo','pronto','despachado','concluido') THEN
  UPDATE public.gastronomia_preparo z SET estado=CASE WHEN novo='em_preparo' THEN 'em_preparo' ELSE 'pronto' END,alterado_em=now() FROM public.gastronomia_itens i WHERE z.item_id=i.id AND z.empresa_id=p_e AND i.empresa_id=p_e AND i.atendimento_id=a AND NOT i.cancelado;
 END IF;
 IF novo IN ('pronto','despachado','concluido') THEN
  UPDATE public.gastronomia_atendimentos SET expedicao=CASE WHEN novo='pronto' THEN CASE WHEN tipo='entrega' THEN 'aguardando_despacho' ELSE 'aguardando_retirada' END WHEN novo='despachado' THEN 'saiu_entrega' ELSE CASE WHEN tipo='entrega' THEN 'entregue' ELSE 'retirado' END END,versao=versao+1 WHERE empresa_id=p_e AND id=a;
 END IF;
 IF novo='cancelado' THEN
  -- Dinheiro realmente recebido e documentos fiscais exigem conciliação explícita.
  IF EXISTS(SELECT 1 FROM public.gastronomia_pagamentos WHERE empresa_id=p_e AND atendimento_id=a AND NOT estornado) OR EXISTS(SELECT 1 FROM public.gastronomia_atendimentos WHERE id=a AND venda_id IS NOT NULL) THEN
   UPDATE private.gastronomia_ifood_pedidos SET revisao_motivo='Cancelado no iFood: concilie recebimentos e eventual documento fiscal antes do encerramento local.' WHERE empresa_id=p_e AND pedido_id=p.pedido_id;
   RETURN;
  END IF;
  IF p.estado_ifood IN ('recebido','confirmado') THEN
   FOR r IN SELECT (b->>'produto_baixa_id')::uuid produto,sum((b->>'quantidade')::numeric) quantidade FROM public.gastronomia_itens i CROSS JOIN LATERAL jsonb_array_elements(i.snapshot->'baixas') b WHERE i.empresa_id=p_e AND i.atendimento_id=a AND NOT i.cancelado GROUP BY 1 ORDER BY 1 LOOP
    UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=p_e AND id=r.produto;
   END LOOP;
  END IF;
  UPDATE public.gastronomia_itens SET cancelado=true WHERE empresa_id=p_e AND atendimento_id=a;
  UPDATE private.gastronomia_ifood_pagamentos SET ativo=false WHERE empresa_id=p_e AND pedido_id=p.pedido_id;
  UPDATE public.gastronomia_atendimentos SET estado='cancelado',finalizado_em=now(),versao=versao+1 WHERE empresa_id=p_e AND id=a;
 END IF;
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
END $function$

-- private.gastronomia_ifood_guardar_alteracao(e uuid, event_id uuid, n jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_guardar_alteracao(e uuid, event_id uuid, n jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE ev private.gastronomia_ifood_eventos;p private.gastronomia_ifood_pedidos;
BEGIN
 SELECT * INTO ev FROM private.gastronomia_ifood_eventos WHERE empresa_id=e AND evento_id=event_id AND codigo IN ('ORDER_PATCHED','OPA');
 IF ev.evento_id IS NULL THEN RETURN;END IF;
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=e AND pedido_id=ev.pedido_id AND merchant_id=ev.merchant_id FOR UPDATE;
 IF p.pedido_id IS NULL OR n->>'id' IS DISTINCT FROM p.pedido_id::text OR n->>'merchant_id' IS DISTINCT FROM p.merchant_id::text THEN RAISE EXCEPTION 'Alteração de outro pedido ou loja.';END IF;
 IF p.alteracao->>'evento_id'=event_id::text OR (p.alteracao->>'ocorrido_em')::timestamptz>ev.ocorrido_em THEN RETURN;END IF;
 UPDATE private.gastronomia_ifood_pedidos SET alteracao=jsonb_build_object('evento_id',event_id,'ocorrido_em',ev.ocorrido_em,'anterior',CASE WHEN coalesce((p.alteracao->>'requer_conciliacao')::boolean,false) THEN p.alteracao->'anterior' ELSE p.normalizado END,'atual',n,'requer_conciliacao',p.atendimento_id IS NOT NULL),
 total_centavos=CASE WHEN p.atendimento_id IS NULL THEN (n->>'total')::bigint ELSE total_centavos END,
 pago_online_centavos=CASE WHEN p.atendimento_id IS NULL THEN (n->>'pago_online')::bigint ELSE pago_online_centavos END,
 a_cobrar_centavos=CASE WHEN p.atendimento_id IS NULL THEN (n->>'a_cobrar')::bigint ELSE a_cobrar_centavos END WHERE empresa_id=e AND pedido_id=p.pedido_id;
END $function$

-- private.gastronomia_ifood_importar(p_e uuid, p_pedido uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_importar(p_e uuid, p_pedido uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE p private.gastronomia_ifood_pedidos; a uuid; n bigint; i jsonb; x jsonb; dados jsonb; resolvido jsonb; iid uuid; ord int:=0; subtotal numeric:=0; diferenca numeric; dest text; cliente jsonb; addr jsonb;
BEGIN
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_e AND pedido_id=p_pedido FOR UPDATE;
 IF p.atendimento_id IS NOT NULL THEN RETURN p.atendimento_id; END IF;
 IF p.estado_ifood NOT IN ('confirmado','em_preparo','pronto','despachado','concluido') THEN RAISE EXCEPTION 'Aguarde a confirmação do iFood.'; END IF;
 IF coalesce((p.normalizado->>'inicio_preparo')::timestamptz,now())>now() THEN RETURN NULL; END IF;
 PERFORM private.gastronomia_ifood_validar_itens(p_e,p.normalizado);
 dados:=private.gastronomia_ifood_payload(p_e,p.normalizado); resolvido:=private.gastronomia_resolver(dados,p_e);
 cliente:=p.detalhe->'customer';addr:=p.detalhe#>'{delivery,deliveryAddress}';
 UPDATE public.gastronomia_configuracoes SET ultimo_numero=ultimo_numero+1 WHERE empresa_id=p_e RETURNING ultimo_numero INTO n;
 IF n IS NULL THEN RAISE EXCEPTION 'Configure a Gastronomia desta empresa.'; END IF;
 INSERT INTO public.gastronomia_atendimentos(empresa_id,numero,tipo,origem,cliente_nome,telefone,endereco,referencia,servico_regra,servico_percentual)
 VALUES(p_e,n,CASE WHEN p.normalizado->>'tipo'='DELIVERY' THEN 'entrega' ELSE 'retirada' END,'ifood',coalesce(nullif(cliente->>'name',''),'Cliente iFood'),coalesce(nullif(cliente#>>'{phone,number}',''),'Contato pelo iFood'),
 coalesce(nullif(concat_ws(', ',addr->>'streetName',addr->>'streetNumber',addr->>'neighborhood',addr->>'city'),'') ,'Endereço no iFood'),left(addr->>'reference',300),'percentual_v1',0) RETURNING id INTO a;
 FOR x IN SELECT value FROM jsonb_array_elements(resolvido) LOOP
  i:=dados->ord;ord:=ord+1;
  x:=x||jsonb_build_object('ifood_observacao',i->>'observacao','lote',p.pedido_id,'autor_publico','iFood','ifood_pedido_id',p.pedido_id,'preco_venda',round((i->>'ifood_total')::numeric/(i->>'quantidade')::numeric,2));
  INSERT INTO public.gastronomia_itens(empresa_id,atendimento_id,produto_id,quantidade,preco_unitario,snapshot)
  VALUES(p_e,a,(x->>'produto_id')::uuid,(x->>'quantidade')::numeric,(x->>'preco_venda')::numeric,x) RETURNING id INTO iid;
  subtotal:=subtotal+round((x->>'quantidade')::numeric*(x->>'preco_venda')::numeric,2);
  FOR dest IN SELECT DISTINCT z FROM (SELECT x->>'destino_operacional' z UNION SELECT v->>'destino_operacional' FROM jsonb_array_elements(x->'escolhas_resolvidas') v) s WHERE z IN ('bar','cozinha') LOOP
   INSERT INTO public.gastronomia_preparo(empresa_id,item_id,setor) VALUES(p_e,iid,dest);
  END LOOP;
 END LOOP;
 diferenca:=coalesce((p.normalizado->>'total_empresa')::numeric/100,p.total_centavos::numeric/100)-subtotal;
 UPDATE public.gastronomia_atendimentos SET taxa_entrega=CASE WHEN tipo='entrega' THEN coalesce((p.detalhe#>>'{total,deliveryFee}')::numeric,0) ELSE 0 END WHERE id=a;
 SELECT coalesce((p.normalizado->>'total_empresa')::numeric/100,p.total_centavos::numeric/100)-subtotal-taxa_entrega INTO diferenca FROM public.gastronomia_atendimentos WHERE id=a;
 UPDATE public.gastronomia_atendimentos SET desconto=greatest(-diferenca,0),acrescimo=greatest(diferenca,0) WHERE id=a;
 UPDATE private.gastronomia_ifood_pedidos SET atendimento_id=a,importado_em=now(),revisao_motivo=NULL WHERE empresa_id=p_e AND pedido_id=p_pedido;
 FOR i IN SELECT value FROM jsonb_array_elements(p.normalizado->'pagamentos') LOOP
  IF (i->>'valor')::bigint>0 THEN
   INSERT INTO private.gastronomia_ifood_pagamentos(empresa_id,merchant_id,pedido_id,indice,tipo,forma,valor_centavos,bandeira,valor_empresa_centavos)
   VALUES(p_e,p.merchant_id,p_pedido,ord,i->>'tipo',i->>'forma',(i->>'valor')::bigint,i->>'bandeira',coalesce((i->>'valor_empresa')::bigint,(i->>'valor')::bigint)) ON CONFLICT DO NOTHING;
  END IF;ord:=ord+1;
 END LOOP;
 INSERT INTO public.gastronomia_eventos(empresa_id,atendimento_id,tipo,detalhes) VALUES(p_e,a,'ifood_importar',jsonb_build_object('pedido_id',p_pedido));
 PERFORM private.gastronomia_imprimir(a,p_e,p.pedido_id);
 UPDATE private.gastronomia_ifood_pedidos SET impresso_em=now() WHERE empresa_id=p_e AND pedido_id=p_pedido;
 INSERT INTO public.gastronomia_sinais(empresa_id,revisao) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.gastronomia_sinais.revisao+1;
 RETURN a;
END $function$

-- private.gastronomia_ifood_imprimir(p_id uuid, p_e uuid, p_lote uuid, p_reimpressao boolean)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_imprimir(p_id uuid, p_e uuid, p_lote uuid, p_reimpressao boolean)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a public.gastronomia_atendimentos; p private.gastronomia_ifood_pedidos; itens jsonb; via text; emp text;
BEGIN
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE empresa_id=p_e AND id=p_id AND origem='ifood';
 SELECT * INTO p FROM private.gastronomia_ifood_pedidos WHERE empresa_id=p_e AND atendimento_id=p_id;
 IF a.id IS NULL OR p.estado_ifood IN ('recebido','cancelado') THEN RETURN; END IF;
 SELECT nome INTO emp FROM public.empresas WHERE id=p_e;
 SELECT jsonb_agg(jsonb_build_object('nome',i.snapshot->>'produto_nome','quantidade',i.quantidade,'preco_unitario',i.preco_unitario,'subtotal',round(i.quantidade*i.preco_unitario,2),'observacao',coalesce(i.snapshot->>'ifood_observacao',i.snapshot->>'observacao'),'filhos',(SELECT coalesce(jsonb_agg(jsonb_build_object('nome',v->>'produto_nome','quantidade',v->'quantidade','grupo',v->>'grupo_nome')),'[]') FROM jsonb_array_elements(i.snapshot->'escolhas_resolvidas') v)) ORDER BY i.criado_em,i.id) INTO itens FROM public.gastronomia_itens i WHERE i.empresa_id=p_e AND i.atendimento_id=p_id AND NOT i.cancelado;
 IF itens IS NULL THEN RETURN; END IF;
 FOREACH via IN ARRAY ARRAY['COZINHA','CONFERÊNCIA CAIXA'] LOOP
  PERFORM private.impressao_job_criar(p_e,'caixa','pedido_bar','gastronomia:ifood:'||p_lote||':'||via,(CASE WHEN p_reimpressao THEN 'REIMPRESSÃO · ' ELSE '' END)||'IFOOD '||via||' #'||a.numero,
  jsonb_build_object('gastronomia_atendimento_id',p_id,'gastronomia_impressora_propria',true,'versao',1,'tipo','pedido_bar','empresa',emp||' — IFOOD #'||coalesce(p.normalizado->>'numero',a.numero::text),'setor',via,'data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',itens||private.gastronomia_ifood_linhas(p.detalhe,via)||jsonb_build_array(
   jsonb_build_object('nome','Cliente: '||coalesce(a.cliente_nome,'Cliente iFood')),
   jsonb_build_object('nome','Pago no iFood: R$ '||to_char(p.pago_online_centavos::numeric/100,'FM999999990.00')),
   jsonb_build_object('nome','A cobrar na entrega/retirada: R$ '||to_char(p.a_cobrar_centavos::numeric/100,'FM999999990.00')),
   jsonb_build_object('nome','Taxas do iFood (fora da venda): R$ '||to_char(coalesce((p.normalizado->>'taxas_ifood')::numeric,0)/100,'FM999999990.00')),
   jsonb_build_object('nome','Valor da empresa: R$ '||to_char(coalesce((p.normalizado->>'total_empresa')::numeric,p.total_centavos)/100,'FM999999990.00')),
   jsonb_build_object('nome','PEDIDO NÃO FISCAL — valores online não são dinheiro na gaveta'))),auth.uid());
 END LOOP;
END $function$

-- private.gastronomia_ifood_linhas(d jsonb, via text)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_linhas(d jsonb, via text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
WITH info AS (SELECT private.gastronomia_ifood_dados(d) i),lines AS (
SELECT 1 ordem,'Endereço: '||concat_ws(' · ',nullif(i->>'endereco',''),nullif(i->>'bairro',''),nullif(i->>'cidade',''),nullif(i->>'uf','')) texto FROM info WHERE coalesce(i->>'endereco','')<>''
UNION ALL SELECT 2,'Complemento: '||(i->>'complemento') FROM info WHERE coalesce(i->>'complemento','')<>''
UNION ALL SELECT 3,'Referência: '||(i->>'referencia') FROM info WHERE coalesce(i->>'referencia','')<>''
UNION ALL SELECT 4,'Instruções: '||(i->>'instrucoes') FROM info WHERE coalesce(i->>'instrucoes','')<>''
UNION ALL SELECT 5,'Código de coleta: '||(i->>'codigo_coleta') FROM info WHERE coalesce(i->>'codigo_coleta','')<>''
UNION ALL SELECT 6,'Contato iFood: '||concat_ws(' · ',i->>'telefone',i->>'localizador') FROM info WHERE coalesce(i->>'telefone','')<>''
UNION ALL SELECT 7,'CPF/CNPJ informado para documento fiscal: '||(i->>'documento') FROM info WHERE via LIKE '%CAIXA%' AND coalesce(i->>'documento','')<>''
UNION ALL SELECT 8,CASE WHEN m->>'type'='ONLINE' THEN 'Pago online: ' ELSE 'Cobrar presencialmente: ' END||concat_ws(' · ',m->>'method',m#>>'{card,brand}','R$ '||coalesce(m->>'value','0'),CASE WHEN coalesce((m#>>'{cash,changeFor}')::numeric,0)>0 THEN 'Troco para R$ '||(m#>>'{cash,changeFor}') END) FROM info CROSS JOIN LATERAL jsonb_array_elements(i->'pagamentos') m
UNION ALL SELECT 9,'Cupom — '||(s->>'name')||': R$ '||(s->>'value') FROM info CROSS JOIN LATERAL jsonb_array_elements(i->'beneficios') b CROSS JOIN LATERAL jsonb_array_elements(coalesce(b->'sponsorshipValues','[]')) s WHERE coalesce((s->>'value')::numeric,0)>0
) SELECT coalesce(jsonb_agg(jsonb_build_object('nome',regexp_replace(texto,'[[:cntrl:]]',' ','g')) ORDER BY ordem),'[]') FROM lines
$function$

-- private.gastronomia_ifood_local(e uuid, pedido uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_local(e uuid, pedido uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
SELECT jsonb_build_object('saldo',greatest(0,private.gastronomia_total(a.id,e)-private.gastronomia_pago(a.id,e)),'estado',a.estado,'atendimento_id',a.id,'venda_id',a.venda_id,'recebido_presencial',(SELECT coalesce(sum(pg.valor),0) FROM public.gastronomia_pagamentos pg WHERE pg.empresa_id=e AND pg.atendimento_id=a.id AND NOT pg.estornado),'impressao',(SELECT coalesce(jsonb_agg(jsonb_build_object('status',j.status,'erro',j.erro_mensagem,'impresso_em',j.impresso_em)),'[]') FROM public.impressao_jobs j WHERE j.empresa_id=e AND j.chave_unica LIKE 'gastronomia:ifood:'||pedido::text||':%'))
FROM private.gastronomia_ifood_pedidos ip JOIN public.gastronomia_atendimentos a ON a.id=ip.atendimento_id AND a.empresa_id=e WHERE ip.empresa_id=e AND ip.pedido_id=pedido
$function$

-- private.gastronomia_ifood_negociacao(d jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_negociacao(d jsonb)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 SELECT d||jsonb_build_object('disputeId',coalesce(d->>'disputeId',d->>'id'),'acceptCancellationReasons',coalesce(d->'acceptCancellationReasons',d#>'{metadata,acceptCancellationReasons}','[]'))
$function$

-- private.gastronomia_ifood_no_payload(p_e uuid, p_no jsonb, p_total numeric, p_emitir boolean, p_nivel integer)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_no_payload(p_e uuid, p_no jsonb, p_total numeric, p_emitir boolean DEFAULT true, p_nivel integer DEFAULT 1)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE bp record; op record; child jsonb; escolhas jsonb:='[]'; extras jsonb:='[]'; itens jsonb:='[]'; q numeric; k int;
BEGIN
 IF p_nivel>3 THEN RAISE EXCEPTION 'Complemento além do terceiro nível.'; END IF;
 SELECT * INTO bp FROM private.gastronomia_produtos_operacionais WHERE empresa_id=p_e AND produto_id=(p_no->>'produto_id')::uuid AND ativo_cardapio;
 IF bp.id IS NULL THEN RAISE EXCEPTION 'Vincule % ao cardápio da Gastronomia desta empresa.',p_no->>'nome'; END IF;
 FOR child IN SELECT value FROM jsonb_array_elements(coalesce(p_no->'adicionais','[]')) LOOP
  SELECT count(*) qtd,min(g.id::text)::uuid grupo INTO op FROM private.gastronomia_grupos_operacionais g JOIN private.gastronomia_opcoes_operacionais z ON z.grupo_id=g.id AND z.empresa_id=p_e WHERE g.empresa_id=p_e AND g.bar_produto_id=bp.id AND z.produto_id=(child->>'produto_id')::uuid;
  IF op.qtd>1 THEN RAISE EXCEPTION 'Vínculo ambíguo do adicional %.',child->>'nome'; END IF;
  IF op.qtd=1 THEN
   q:=(child->>'quantidade')::numeric/(p_no->>'quantidade')::numeric;
   IF q<>trunc(q) OR q<=0 OR q>100 THEN RAISE EXCEPTION 'Revise a quantidade do adicional %.',child->>'nome'; END IF;
   FOR k IN 1..q::int LOOP escolhas:=escolhas||jsonb_build_array(jsonb_build_object('grupo_id',op.grupo,'produto_id',child->>'produto_id')); END LOOP;
   IF EXISTS(SELECT 1 FROM private.gastronomia_produtos_operacionais WHERE empresa_id=p_e AND produto_id=(child->>'produto_id')::uuid AND tipo<>'simples') THEN RAISE EXCEPTION 'Escolha composta exige revisão da receita: %.',child->>'nome'; END IF;
   extras:=extras||private.gastronomia_ifood_no_payload(p_e,child,0,false,p_nivel+1);
  ELSE
   extras:=extras||private.gastronomia_ifood_no_payload(p_e,child,0,true,p_nivel+1);
  END IF;
 END LOOP;
 IF p_emitir THEN
  IF round(round(p_total/(p_no->>'quantidade')::numeric,2)*(p_no->>'quantidade')::numeric,2)<>p_total THEN RAISE EXCEPTION 'Preço fracionado exige revisão.'; END IF;
  itens:=jsonb_build_array(jsonb_build_object('bar_produto_id',bp.id,'quantidade',(p_no->>'quantidade')::numeric,'observacao',concat_ws(' · ',p_no->>'observacao',CASE WHEN p_nivel>1 THEN 'Complemento iFood: '||(p_no->>'nome') END),'escolhas',escolhas,'ifood_total',p_total));
 END IF;
 RETURN itens||extras;
END $function$

-- private.gastronomia_ifood_painel(p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_painel(p_e uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('empresa_id',p_e,'conectado',coalesce((SELECT habilitada FROM private.gastronomia_ifood_config WHERE empresa_id=p_e),false),
 'falhas',(SELECT coalesce(jsonb_agg(to_jsonb(z)),'[]') FROM (SELECT pedido_id,codigo,erro,tentativas FROM private.gastronomia_ifood_eventos WHERE empresa_id=p_e AND estado='falha' ORDER BY recebido_em DESC LIMIT 20) z),
 'pedidos',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.criado_em DESC),'[]') FROM (
 SELECT p.pedido_id,p.atendimento_id,p.estado_ifood,p.normalizado,p.alteracao,private.gastronomia_ifood_cancelamento(p_e,p.pedido_id) cancelamento,p.logistica,private.gastronomia_ifood_dados(p.detalhe) informacoes,private.gastronomia_ifood_local(p_e,p.pedido_id) "local",p.revisao_motivo,p.negociacao,p.criado_em,
 (SELECT coalesce(jsonb_agg(jsonb_build_object('acao',acao,'estado',estado,'erro',erro,'status_http',status_http,'payload',jsonb_build_object('disputeId',payload->>'disputeId'))),'[]') FROM private.gastronomia_ifood_comandos WHERE empresa_id=p_e AND pedido_id=p.pedido_id) comandos,
 (SELECT string_agg(erro,'; ') FROM private.gastronomia_ifood_eventos WHERE empresa_id=p_e AND pedido_id=p.pedido_id AND estado='falha') erro
 FROM private.gastronomia_ifood_pedidos p WHERE empresa_id=p_e ORDER BY criado_em DESC LIMIT 100) z))
$function$

-- private.gastronomia_ifood_payload(p_e uuid, p_normal jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_payload(p_e uuid, p_normal jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE i jsonb; result jsonb:='[]';BEGIN
 FOR i IN SELECT value FROM jsonb_array_elements(p_normal->'itens') LOOP
  result:=result||private.gastronomia_ifood_no_payload(p_e,i,(i->>'total')::numeric/100);
 END LOOP;RETURN result;
END $function$

-- private.gastronomia_ifood_preparacao(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_preparacao(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.gastronomia_exigir('gastronomia_configurar'); c private.gastronomia_ifood_config;
 d jsonb:=coalesce(p_dados,'{}'); v integer; external_code text; product uuid; kind text;
BEGIN
 IF (d->>'empresa_esperada')::uuid IS DISTINCT FROM e THEN
  RAISE EXCEPTION 'A empresa da sessão mudou. Atualize a tela.' USING ERRCODE='42501';
 END IF;
 IF p_acao NOT IN ('obter','salvar','vincular') OR p_acao IS NULL THEN RAISE EXCEPTION 'Operação iFood indisponível nesta preparação.'; END IF;
 IF p_acao<>'obter' THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':gastronomia_ifood',0));
  SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=e FOR UPDATE;
  v:=coalesce(c.versao,0);
  IF (d->>'versao')::integer IS DISTINCT FROM v THEN RAISE EXCEPTION 'A preparação foi alterada em outro terminal. Atualize antes de salvar.'; END IF;
  IF p_acao='salvar' THEN
   IF coalesce(d->>'ambiente','') NOT IN ('teste','producao') OR length(coalesce(d->>'nome_loja',''))>120 THEN RAISE EXCEPTION 'Confira o ambiente e o nome da loja.'; END IF;
   INSERT INTO private.gastronomia_ifood_config(empresa_id,merchant_id,nome_loja,ambiente,atualizado_por)
    VALUES(e,nullif(d->>'merchant_id','')::uuid,btrim(coalesce(d->>'nome_loja','')),d->>'ambiente',auth.uid())
    ON CONFLICT(empresa_id) DO UPDATE SET merchant_id=excluded.merchant_id,nome_loja=excluded.nome_loja,ambiente=excluded.ambiente,versao=gastronomia_ifood_config.versao+1,atualizado_em=now(),atualizado_por=auth.uid();
  ELSE
   external_code:=btrim(coalesce(d->>'codigo_externo','')); kind:=d->>'tipo'; product:=(d->>'produto_id')::uuid;
   IF length(external_code) NOT BETWEEN 1 AND 100 OR kind IS NULL OR kind NOT IN ('produto','adicional') THEN RAISE EXCEPTION 'Informe o código e o tipo do vínculo.'; END IF;
   IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE id=product AND empresa_id=e AND ativo) THEN RAISE EXCEPTION 'Selecione um produto ativo desta empresa.'; END IF;
   INSERT INTO private.gastronomia_ifood_config(empresa_id,atualizado_por) VALUES(e,auth.uid()) ON CONFLICT(empresa_id) DO UPDATE SET versao=gastronomia_ifood_config.versao+1,atualizado_em=now(),atualizado_por=auth.uid();
   INSERT INTO private.gastronomia_ifood_vinculos(empresa_id,tipo,codigo_externo,produto_id,ativo)
    VALUES(e,kind,external_code,product,coalesce((d->>'ativo')::boolean,true))
    ON CONFLICT(empresa_id,tipo,codigo_externo) DO UPDATE SET produto_id=excluded.produto_id,ativo=excluded.ativo,atualizado_em=now();
  END IF;
 END IF;
 SELECT * INTO c FROM private.gastronomia_ifood_config WHERE empresa_id=e;
 RETURN jsonb_build_object('empresa_id',e,'estado','preparacao','conectado',false,'versao',coalesce(c.versao,0),
  'config',jsonb_build_object('merchant_id',c.merchant_id,'nome_loja',coalesce(c.nome_loja,''),'ambiente',coalesce(c.ambiente,'teste')),
  'vinculos',(SELECT coalesce(jsonb_agg(jsonb_build_object('tipo',m.tipo,'codigo_externo',m.codigo_externo,'produto_id',m.produto_id,'ativo',m.ativo,'nome',p.nome) ORDER BY m.tipo,m.codigo_externo),'[]') FROM private.gastronomia_ifood_vinculos m JOIN public.produtos p ON p.id=m.produto_id AND p.empresa_id=m.empresa_id WHERE m.empresa_id=e));
END $function$

-- private.gastronomia_ifood_proteger()
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF OLD.origem='ifood' AND auth.uid() IS NOT NULL AND (NEW.cliente_nome IS DISTINCT FROM OLD.cliente_nome OR NEW.tipo IS DISTINCT FROM OLD.tipo OR NEW.desconto IS DISTINCT FROM OLD.desconto OR NEW.acrescimo IS DISTINCT FROM OLD.acrescimo OR NEW.taxa_entrega IS DISTINCT FROM OLD.taxa_entrega OR NEW.expedicao IS DISTINCT FROM OLD.expedicao OR NEW.estado='cancelado') THEN
  RAISE EXCEPTION 'Use as ações do iFood para alterar este pedido.';
 END IF;RETURN NEW;
END $function$

-- private.gastronomia_ifood_resposta(n jsonb, acao text, p jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_resposta(n jsonb, acao text, p jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE alt jsonb; reason jsonb; val numeric;BEGIN

 IF acao='recusar_negociacao' AND NOT coalesce(p->>'reason'=ANY(ARRAY['HIGH_STORE_DEMAND','UNKNOWN_ISSUE','CUSTOMER_SATISFACTION','INVENTORY_CHECK','SYSTEM_ISSUE','WRONG_ORDER','PRODUCT_QUALITY','LATE_DELIVERY','CUSTOMER_REQUEST']),false) THEN
  RAISE EXCEPTION 'Selecione um motivo de recusa válido do iFood.';
 END IF;
 IF n->>'status' IS NOT NULL THEN RAISE EXCEPTION 'Disputa já respondida.';END IF;
 IF length(coalesce(p->>'detailReason',''))>250 THEN RAISE EXCEPTION 'Detalhe limitado a 250 caracteres.';END IF;
 IF acao='alternativa_negociacao' THEN
  SELECT a INTO alt FROM jsonb_array_elements(coalesce(n->'alternatives','[]')) a WHERE a->>'type'=p->>'type' LIMIT 1;
  IF alt IS NULL OR p->>'type' NOT IN ('REFUND','BENEFIT','ADDITIONAL_TIME') THEN RAISE EXCEPTION 'Alternativa não oferecida pelo iFood.';END IF;
  IF p->>'type' IN ('REFUND','BENEFIT') THEN
   val:=(p#>>'{metadata,amount,value}')::numeric;
   IF val IS NULL OR val<=0 OR val<>trunc(val) OR p#>>'{metadata,amount,currency}'<>'BRL' OR val>coalesce((alt#>>'{metadata,maxAmount,value}')::numeric,0) THEN RAISE EXCEPTION 'Valor fora da oferta iFood (centavos).';END IF;
  ELSE
   IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(coalesce(alt#>'{metadata,allowedsAdditionalTimeInMinutes}',alt#>'{metadata,additionalTimeInMinutes}','[]')) a WHERE a=p#>>'{metadata,additionalTimeInMinutes}') OR NOT EXISTS(SELECT 1 FROM jsonb_array_elements_text(coalesce(alt#>'{metadata,allowedsAdditionalTimeReasons}',alt#>'{metadata,reasons}','[]')) a WHERE a=p#>>'{metadata,reason}') THEN RAISE EXCEPTION 'Prazo ou motivo não oferecido pelo iFood.';END IF;
  END IF;
 ELSE
  IF acao='recusar_negociacao' AND length(trim(coalesce(p->>'reason','')))=0 THEN RAISE EXCEPTION 'Informe o motivo da resposta.';END IF;
  IF acao='aceitar_negociacao' AND jsonb_array_length(coalesce(n->'acceptCancellationReasons','[]'))>0 AND NOT EXISTS(SELECT 1 FROM jsonb_array_elements(n->'acceptCancellationReasons') r WHERE coalesce(r->>'code',r->>'reason',r#>>'{}')=p->>'reason') THEN RAISE EXCEPTION 'Selecione um motivo oferecido pelo iFood.';END IF;
 END IF;
END $function$

-- private.gastronomia_ifood_tick()
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_tick()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE segredo text;momento text;corpo jsonb:='{"acao":"cron"}'::jsonb;assinatura text;
BEGIN
 IF NOT EXISTS(SELECT 1 FROM private.gastronomia_ifood_config WHERE habilitada AND ambiente='teste') THEN RETURN; END IF;
 SELECT decrypted_secret INTO segredo FROM vault.decrypted_secrets WHERE name='gastronomia_ifood_cron';
 momento:=floor(extract(epoch FROM clock_timestamp()))::bigint::text;
 assinatura:=encode(extensions.hmac(momento||':'||corpo::text,segredo,'sha256'),'hex');
 PERFORM net.http_post(url:='https://etulhyboogqhyyevpnlo.supabase.co/functions/v1/gastronomia-ifood',headers:=jsonb_build_object('Content-Type','application/json','x-ifood-worker',assinatura,'x-ifood-momento',momento),body:=corpo,timeout_milliseconds:=90000);
END $function$

-- private.gastronomia_ifood_validar_itens(p_e uuid, p_normal jsonb)
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_validar_itens(p_e uuid, p_normal jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE itens jsonb;
BEGIN
 IF jsonb_array_length(coalesce(p_normal->'avisos','[]'))<>0 THEN RAISE EXCEPTION 'Pedido exige revisão de produtos ou valores.'; END IF;
 itens:=private.gastronomia_ifood_payload(p_e,p_normal);
 -- O resolver valida receita, escolhas e estoque. A subtransação sempre desfaz as baixas deste ensaio.
 BEGIN
  PERFORM private.gastronomia_resolver(itens,p_e);
  RAISE EXCEPTION USING ERRCODE='PIF01',MESSAGE='Validação concluída sem persistir baixas';
 EXCEPTION WHEN SQLSTATE 'PIF01' THEN NULL; END;
END $function$

-- private.gastronomia_ifood_whatsapp_guard()
CREATE OR REPLACE FUNCTION private.gastronomia_ifood_whatsapp_guard()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN IF EXISTS(SELECT 1 FROM public.gastronomia_atendimentos WHERE empresa_id=NEW.empresa_id AND id=NEW.atendimento_id AND origem='ifood') THEN RETURN NULL;END IF;RETURN NEW;END $function$

-- private.gastronomia_impressao_estado(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_impressao_estado(p_id uuid, p_e uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
SELECT jsonb_build_object('situacao',CASE WHEN count(*)=0 THEN 'aguardando' WHEN bool_or(j.status IN ('falhou','cancelado')) THEN 'falha' WHEN bool_and(j.status='impresso') THEN 'confirmada_agente' ELSE 'enviada' END,'jobs',coalesce(jsonb_agg(jsonb_build_object('id',j.id,'via',j.payload->>'setor','status',j.status,'erro',j.erro_mensagem,'confirmado_em',j.impresso_em) ORDER BY j.criado_em),'[]')) FROM public.impressao_jobs j WHERE j.empresa_id=p_e AND j.payload->>'gastronomia_atendimento_id'=p_id::text;
$function$

-- private.gastronomia_impressao_modulo(p_modulo text, p_codigo text)
CREATE OR REPLACE FUNCTION private.gastronomia_impressao_modulo(p_modulo text, p_codigo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$SELECT p_modulo IS NULL OR private.empresa_tem_modulo(p_modulo) OR(p_modulo='bar' AND p_codigo IN ('bar','cozinha') AND private.empresa_tem_modulo('gastronomia'))$function$

-- private.gastronomia_impressao_permissao(p_permissao text, p_codigo text)
CREATE OR REPLACE FUNCTION private.gastronomia_impressao_permissao(p_permissao text, p_codigo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$SELECT private.perm(p_permissao) OR(p_codigo IN ('bar','cozinha') AND private.empresa_tem_modulo('gastronomia') AND private.perm('gastronomia_configurar'))$function$

-- private.gastronomia_imprimir(p_id uuid, p_e uuid, p_lote uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_imprimir(p_id uuid, p_e uuid, p_lote uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.gastronomia_duas_vias(p_id,p_e,p_lote,false) $function$

-- private.gastronomia_mesa_fisica_guardar()
CREATE OR REPLACE FUNCTION private.gastronomia_mesa_fisica_guardar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN
 IF NEW.status='ocupada' AND OLD.status IS DISTINCT FROM NEW.status THEN
  PERFORM pg_advisory_xact_lock(hashtextextended(NEW.empresa_id::text||':bar:mesa:'||NEW.id,0));
  -- Ocupação independente: o vínculo do Bar usa empresa_id, mesa_id e comanda_atual_id.
 END IF; RETURN NEW; END $function$

-- private.gastronomia_mesa_relatorio(p_id uuid, p_empresa uuid, p_chave uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_mesa_relatorio(p_id uuid, p_empresa uuid, p_chave uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a public.gastronomia_atendimentos; f jsonb; itens jsonb; pagamentos jsonb; versao text; estacao uuid; numero integer; job uuid; nome text; linha record; BEGIN
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_id AND empresa_id=p_empresa;
 IF a.id IS NULL OR a.tipo<>'mesa' THEN RAISE EXCEPTION 'Atendimento de mesa não encontrado.'; END IF;
 SELECT m.numero INTO numero FROM public.gastronomia_mesas m WHERE m.id=a.mesa_id AND m.empresa_id=p_empresa;
 SELECT e.nome INTO nome FROM public.empresas e WHERE e.id=p_empresa;
 SELECT i.estacao_id INTO estacao FROM public.gastronomia_configuracoes c JOIN public.impressoras i ON i.id=(c.opcoes#>>'{cardapio,impressora_id}')::uuid AND i.empresa_id=p_empresa WHERE c.empresa_id=p_empresa;
 IF estacao IS NULL THEN RAISE EXCEPTION 'Configure a impressora do destino Caixa para imprimir o relatório da mesa.'; END IF;
 SELECT coalesce((SELECT ag.versao_agente FROM public.impressao_agentes ag WHERE ag.empresa_id=p_empresa AND ag.estacao_id=estacao AND ag.status='ativo' ORDER BY ag.ultimo_contato_em DESC NULLS LAST LIMIT 1),(SELECT s.versao_agente FROM public.impressao_estacoes s WHERE s.empresa_id=p_empresa AND s.id=estacao)) INTO versao;
 IF NOT private.impressao_versao_ge(versao,'1.2.0') THEN RAISE EXCEPTION 'O relatório exige Florest Print Agent 1.2.0 ou superior no Caixa.'; END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('nome',i.snapshot->>'produto_nome','quantidade',i.quantidade,'preco_unitario',i.preco_unitario,'subtotal',round(i.quantidade*i.preco_unitario,2),'observacao',i.snapshot->>'observacao','filhos',(SELECT coalesce(jsonb_agg(jsonb_build_object('nome',c->>'produto_nome','quantidade',c->'quantidade','grupo',c->>'grupo_nome')),'[]') FROM jsonb_array_elements(i.snapshot->'escolhas_resolvidas') c)) ORDER BY i.criado_em,i.id),'[]') INTO itens FROM public.gastronomia_itens i WHERE i.empresa_id=p_empresa AND i.atendimento_id=p_id AND NOT i.cancelado;
 IF jsonb_array_length(itens)=0 THEN RAISE EXCEPTION 'A mesa ainda não tem consumo para imprimir.'; END IF;
 f:=private.gastronomia_financeiro_detalhe(p_id,p_empresa);
 -- Linhas informativas só do papel, sem quantidade ou preço; não são produtos nem lançamentos.
 IF f#>>'{servico,regra}'='percentual_v1' THEN itens:=itens||jsonb_build_array(jsonb_build_object('nome','Regra de serviço: '||replace(trim_scale((f#>>'{servico,percentual}')::numeric)::text,'.',',')||'% sobre R$ '||replace(to_char((f#>>'{servico,base}')::numeric,'FM999999999990.00'),'.',',')));
 ELSE itens:=itens||jsonb_build_array(jsonb_build_object('nome','Serviço: ajuste legado em reais')); END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('forma',p.forma,'valor',p.valor) ORDER BY p.criado_em),'[]') INTO pagamentos FROM public.gastronomia_pagamentos p WHERE p.empresa_id=p_empresa AND p.atendimento_id=p_id AND NOT p.estornado;
 FOR linha IN SELECT p.forma,p.valor FROM public.gastronomia_pagamentos p WHERE p.empresa_id=p_empresa AND p.atendimento_id=p_id AND NOT p.estornado ORDER BY p.criado_em LOOP
  itens:=itens||jsonb_build_array(jsonb_build_object('nome','Recebido: '||linha.forma||' — R$ '||replace(to_char(linha.valor,'FM999999999990.00'),'.',',')));
 END LOOP;
 IF jsonb_array_length(itens)>200 THEN RAISE EXCEPTION 'O relatório excedeu o limite de 200 linhas do Print Agent.'; END IF;
 job:=private.impressao_job_criar(p_empresa,'caixa','relatorio_mesa','gastronomia:relatorio_mesa:'||p_chave,'Relatório da Mesa '||numero,jsonb_build_object('versao',1,'tipo','relatorio_mesa','empresa',nome,'setor','CAIXA','mesa',numero,'data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',itens,'subtotal',f->'subtotal','desconto',f->'desconto','acrescimo',f->'acrescimo','taxa_servico',f#>'{servico,valor}','total',f->'total','ja_pago',f->'recebido','falta_pagar',f->'saldo','pagamentos',pagamentos,'gastronomia_atendimento_id',p_id,'gastronomia_impressora_propria',true),auth.uid());
 RETURN jsonb_build_object('ok',true,'job_id',job,'mesa_numero',numero,'tipo','relatorio_mesa');
END $function$

-- private.gastronomia_pago(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_pago(p_id uuid, p_e uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT coalesce((SELECT sum(valor-CASE WHEN a.origem='ifood' THEN coalesce((pg.metadados->>'ifood_taxa_plataforma')::numeric,0) WHEN a.origem='99food' THEN coalesce((pg.metadados->>'99food_taxa_plataforma')::numeric,0) ELSE 0 END) FROM public.gastronomia_pagamentos pg JOIN public.gastronomia_atendimentos a ON a.id=pg.atendimento_id AND a.empresa_id=pg.empresa_id WHERE pg.atendimento_id=p_id AND pg.empresa_id=p_e AND NOT pg.estornado),0)
 +coalesce((SELECT sum(coalesce(ip.valor_empresa_centavos,ip.valor_centavos))::numeric/100 FROM private.gastronomia_ifood_pagamentos ip JOIN private.gastronomia_ifood_pedidos p ON p.empresa_id=ip.empresa_id AND p.pedido_id=ip.pedido_id WHERE p.empresa_id=p_e AND p.atendimento_id=p_id AND ip.tipo='ONLINE' AND ip.ativo AND p.estado_ifood<>'cancelado'),0)
 +coalesce((SELECT sum(c.valor_centavos)::numeric/100 FROM private.gastronomia_99food_creditos c JOIN private.gastronomia_99food_operacao_pedidos p ON p.empresa_id=c.empresa_id AND p.order_id=c.order_id WHERE p.empresa_id=p_e AND p.atendimento_id=p_id AND c.ativo AND p.status_99food<900),0)
$function$

-- private.gastronomia_reimprimir(p_id uuid, p_e uuid, p_lote uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_reimprimir(p_id uuid, p_e uuid, p_lote uuid)
 RETURNS void
 LANGUAGE sql
 SET search_path TO ''
AS $function$ SELECT private.gastronomia_duas_vias(p_id,p_e,p_lote,true) $function$

-- private.gastronomia_resolver(p_itens jsonb, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_resolver(p_itens jsonb, p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$ DECLARE v_empresa uuid:=p_empresa; v_sem_estoque boolean; v_invalido boolean; r record; v_nome text; v_estoque numeric; v_result jsonb; BEGIN
 DROP TABLE IF EXISTS pg_temp._gas_itens_pedido,pg_temp._gas_escolhas_por_item,pg_temp._gas_baixas_por_item;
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
  create temporary table _gas_itens_pedido on commit drop as
  select x.ordem, x.bar_produto_id, round(x.quantidade, 4) as quantidade,
         nullif(btrim(coalesce(x.observacao, '')), '') as observacao, x.escolhas,
         bp.produto_id, bp.tipo, CASE WHEN bp.destino_operacional='sem_destino' THEN 'cozinha' ELSE bp.destino_operacional END destino_operacional, bp.ativo_cardapio,
         p.preco_venda, p.nome as produto_nome,
         exists (select 1 from private.gastronomia_grupos_operacionais g where g.bar_produto_id = bp.id and g.empresa_id = v_empresa) as usa_grupos
    from rows from (jsonb_to_recordset(p_itens) as (bar_produto_id uuid, quantidade numeric, observacao text, escolhas jsonb))
         with ordinality as x(bar_produto_id, quantidade, observacao, escolhas, ordem)
    left join private.gastronomia_produtos_operacionais bp on bp.id = x.bar_produto_id and bp.empresa_id = v_empresa
    left join public.produtos p on p.id = bp.produto_id and p.empresa_id = v_empresa;

  if exists (select 1 from _gas_itens_pedido where produto_id is null) then
    raise exception 'Um ou mais itens do pedido não correspondem a produtos do cardápio do bar desta empresa.';
  end if;
  perform private.produtos_exigir_ativos(v_empresa, (select array_agg(ip.produto_id) from _gas_itens_pedido ip));   -- [046:bar_enviar_item]
  if exists (select 1 from _gas_itens_pedido where ativo_cardapio = false) then
    raise exception 'Um ou mais itens do pedido estão desativados no cardápio do bar.';
  end if;

  -- Valida e resolve as ESCOLHAS de cada item composto do modelo novo (requisitos #4/#5/#6):
  -- confere que a quantidade de escolhas bate com o configurado por grupo, que cada produto
  -- escolhido é opção válida daquele grupo, e BLOQUEIA o pedido inteiro se qualquer produto físico
  -- escolhido ainda estiver com destino "Não definido" (nunca lança "escondido" no destino errado).
  create temporary table _gas_escolhas_por_item (
    ordem integer, grupo_id uuid, grupo_nome text, produto_id uuid, produto_nome text,
    destino_operacional text, quantidade numeric(12,4)
  ) on commit drop;

  for r in select * from _gas_itens_pedido where tipo = 'composto' and usa_grupos loop
    IF r.escolhas IS NULL OR jsonb_typeof(r.escolhas)<>'array' THEN r.escolhas:='[]'::jsonb; END IF;
    IF EXISTS(SELECT 1 FROM private.gastronomia_grupos_operacionais g WHERE g.bar_produto_id=r.bar_produto_id AND g.empresa_id=v_empresa AND (SELECT count(*) FROM jsonb_to_recordset(r.escolhas) e(grupo_id uuid,produto_id uuid) WHERE e.grupo_id=g.id) NOT BETWEEN coalesce((SELECT opcoes#>>ARRAY['cardapio','regras_grupos',g.id::text,'minimo'] FROM public.gastronomia_configuracoes WHERE empresa_id=v_empresa)::int,g.quantidade_escolhas) AND coalesce((SELECT opcoes#>>ARRAY['cardapio','regras_grupos',g.id::text,'maximo'] FROM public.gastronomia_configuracoes WHERE empresa_id=v_empresa)::int,g.quantidade_escolhas)) THEN RAISE EXCEPTION 'Preencha as escolhas obrigatórias e respeite os limites dos grupos de %.',r.produto_nome; END IF;
    if exists (
      select 1 from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
       where not exists (
               select 1 from private.gastronomia_grupos_operacionais g where g.id = e.grupo_id and g.bar_produto_id = r.bar_produto_id and g.empresa_id = v_empresa
             )
          or not exists (
               select 1 from private.gastronomia_opcoes_operacionais o
                where o.grupo_id = e.grupo_id and o.produto_id = e.produto_id and o.empresa_id = v_empresa
             )
    ) then
      raise exception 'O item "%" tem uma escolha inválida (grupo ou produto não configurado para este item).', r.produto_nome;
    end if;

    insert into _gas_escolhas_por_item (ordem, grupo_id, grupo_nome, produto_id, produto_nome, destino_operacional, quantidade)
    select r.ordem, e.grupo_id, g.nome, e.produto_id, pr.nome, CASE WHEN bpe.destino_operacional='sem_destino' THEN 'cozinha' ELSE bpe.destino_operacional END,
           (r.quantidade * count(*))::numeric(12,4) as quantidade
      from jsonb_to_recordset(r.escolhas) as e(grupo_id uuid, produto_id uuid)
      join private.gastronomia_grupos_operacionais g on g.id = e.grupo_id and g.empresa_id = v_empresa
      join public.produtos pr on pr.id = e.produto_id and pr.empresa_id = v_empresa
      join private.gastronomia_produtos_operacionais bpe on bpe.produto_id = e.produto_id and bpe.empresa_id = v_empresa
     group by r.ordem, e.grupo_id, e.produto_id, g.nome, pr.nome, bpe.destino_operacional;
  end loop;

  -- Baixa de estoque POR ITEM: simples (o próprio produto); composto modelo ANTIGO (componentes
  -- marcados baixar_estoque, idêntico à Migration 016); composto modelo NOVO (exatamente os
  -- produtos físicos escolhidos, já resolvidos acima em _gas_escolhas_por_item).
  create temporary table _gas_baixas_por_item on commit drop as
  select ip.ordem, ip.produto_id as produto_baixa_id, ip.quantidade as quantidade
    from _gas_itens_pedido ip
   where ip.tipo = 'simples'
  union all
  select ip.ordem, c.componente_produto_id as produto_baixa_id, (ip.quantidade * c.quantidade)::numeric as quantidade
    from _gas_itens_pedido ip
    join private.gastronomia_componentes_operacionais c on c.bar_produto_id = ip.bar_produto_id and c.empresa_id = v_empresa
   where ip.tipo = 'composto' and ip.usa_grupos = false and c.baixar_estoque = true
  union all
  select e.ordem, e.produto_id as produto_baixa_id, e.quantidade
    from _gas_escolhas_por_item e;

  -- Trava e baixa o estoque núcleo, um produto por vez, em ordem fixa (evita deadlock), pelo TOTAL
  -- agregado deste pedido — mesmo padrão de public.registrar_venda e da Migration 016.
  for r in
    select produto_baixa_id as produto_id, sum(quantidade) as qtd
      from _gas_baixas_por_item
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


 SELECT jsonb_agg(to_jsonb(i)||jsonb_build_object('baixas',coalesce((select jsonb_agg(to_jsonb(b)) from _gas_baixas_por_item b where b.ordem=i.ordem),'[]'::jsonb),'escolhas_resolvidas',coalesce((select jsonb_agg(to_jsonb(e)) from _gas_escolhas_por_item e where e.ordem=i.ordem),'[]'::jsonb)) ORDER BY i.ordem) INTO v_result FROM _gas_itens_pedido i; RETURN v_result; END $function$

-- private.gastronomia_servico_atualizar(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_servico_atualizar(p_id uuid, p_e uuid)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a public.gastronomia_atendimentos; subtotal numeric; BEGIN
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_id AND empresa_id=p_e FOR UPDATE;
 -- Valores históricos e vendas consolidadas permanecem com os valores já aplicados.
 IF a.id IS NULL OR a.servico_regra<>'percentual_v1' OR a.venda_id IS NOT NULL OR a.estado<>'aberto' THEN RETURN; END IF;
 SELECT round(coalesce(sum(quantidade*preco_unitario),0),2) INTO subtotal FROM public.gastronomia_itens WHERE atendimento_id=p_id AND empresa_id=p_e AND NOT cancelado;
 UPDATE public.gastronomia_atendimentos SET servico_base=subtotal,taxa_servico=round(subtotal*servico_percentual/100,2) WHERE id=p_id AND empresa_id=p_e;
END $function$

-- private.gastronomia_telefone_canonico(p_telefone text)
CREATE OR REPLACE FUNCTION private.gastronomia_telefone_canonico(p_telefone text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
 SELECT CASE WHEN length(t) IN (12,13) AND left(t,2)='55' THEN substr(t,3) ELSE t END
 FROM (SELECT regexp_replace(coalesce(p_telefone,''),'[^0-9]','','g') t) s
$function$

-- private.gastronomia_total(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_total(p_id uuid, p_e uuid)
 RETURNS numeric
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$ SELECT round(coalesce((SELECT sum(i.quantidade*i.preco_unitario) FROM public.gastronomia_itens i WHERE i.atendimento_id=a.id AND i.empresa_id=p_e AND NOT i.cancelado),0)+a.taxa_entrega+a.taxa_servico+a.acrescimo-a.desconto,2) FROM public.gastronomia_atendimentos a WHERE a.id=p_id AND a.empresa_id=p_e $function$

-- private.gastronomia_venda(p_id uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.gastronomia_venda(p_id uuid, p_e uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a public.gastronomia_atendimentos; n bigint; r record; iv bigint; v uuid; total numeric; BEGIN
 SELECT * INTO a FROM public.gastronomia_atendimentos WHERE id=p_id AND empresa_id=p_e FOR UPDATE;
 total:=private.gastronomia_total(p_id,p_e); v:=a.venda_id;
 IF v IS NULL THEN
  IF total<=0 OR private.gastronomia_pago(p_id,p_e)<total THEN RETURN NULL; END IF;
  INSERT INTO public.contadores_venda AS c(empresa_id,ultimo_numero) VALUES(p_e,1) ON CONFLICT(empresa_id) DO UPDATE SET ultimo_numero=c.ultimo_numero+1 RETURNING ultimo_numero INTO n;
  -- Caixa real de cada recebimento é preservado no razão Gastronomia; a venda pode cruzar turnos.
  INSERT INTO public.vendas(empresa_id,numero_venda,cliente_id,forma_pagamento,total,tipo,criado_por) VALUES(p_e,n,a.cliente_id,'dividido',total,'gastronomia',auth.uid()) RETURNING id INTO v;
  UPDATE public.gastronomia_atendimentos SET venda_id=v WHERE id=p_id AND empresa_id=p_e;
 END IF;
 FOR r IN SELECT * FROM public.gastronomia_itens WHERE atendimento_id=p_id AND empresa_id=p_e AND NOT cancelado AND item_venda_id IS NULL LOOP
  INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) VALUES(p_e,v,r.produto_id,r.quantidade,r.preco_unitario) RETURNING id INTO iv;
  UPDATE public.gastronomia_itens SET item_venda_id=iv WHERE id=r.id AND empresa_id=p_e;
 END LOOP;
 UPDATE public.vendas SET total=private.gastronomia_total(p_id,p_e) WHERE id=v AND empresa_id=p_e;
 UPDATE public.vendas SET gastronomia_canal=a.tipo WHERE id=v AND empresa_id=p_e;
 INSERT INTO public.vendas_pagamentos(id,empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,criado_em)
 SELECT p.id,p_e,v,p.forma,p.valor-CASE WHEN a.origem='ifood' THEN coalesce((p.metadados->>'ifood_taxa_plataforma')::numeric,0) WHEN a.origem='99food' THEN coalesce((p.metadados->>'99food_taxa_plataforma')::numeric,0) ELSE 0 END,row_number() OVER(ORDER BY p.criado_em,p.id),p.criado_por,p.criado_em FROM public.gastronomia_pagamentos p WHERE p.empresa_id=p_e AND p.atendimento_id=p_id AND NOT p.estornado AND (p.valor-CASE WHEN a.origem='ifood' THEN coalesce((p.metadados->>'ifood_taxa_plataforma')::numeric,0) WHEN a.origem='99food' THEN coalesce((p.metadados->>'99food_taxa_plataforma')::numeric,0) ELSE 0 END)>0 ON CONFLICT(id) DO NOTHING;
 -- O motor existente de taxas lê os pagamentos do núcleo (ramo pdv); nenhum Caixa PDV é usado.
 FOR r IN SELECT p.id,p.metadados FROM public.gastronomia_pagamentos p WHERE p.empresa_id=p_e AND p.atendimento_id=p_id AND NOT p.estornado LOOP
  PERFORM private.taxas_registrar('pdv',r.id,r.metadados);
 END LOOP;
 IF a.origem='ifood' THEN
  INSERT INTO public.vendas_pagamentos(id,empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por)
  SELECT ip.id,p_e,v,CASE ip.forma WHEN 'PIX' THEN 'Pix' WHEN 'CREDIT' THEN 'Cartão de Crédito' WHEN 'DEBIT' THEN 'Cartão de Débito' ELSE 'Outros' END,
   coalesce(ip.valor_empresa_centavos,ip.valor_centavos)::numeric/100,1000+ip.indice,NULL
  FROM private.gastronomia_ifood_pagamentos ip JOIN private.gastronomia_ifood_pedidos p ON p.empresa_id=ip.empresa_id AND p.pedido_id=ip.pedido_id
  WHERE ip.empresa_id=p_e AND p.atendimento_id=p_id AND ip.tipo='ONLINE' AND ip.ativo AND coalesce(ip.valor_empresa_centavos,ip.valor_centavos)>0 AND p.estado_ifood<>'cancelado'
  ON CONFLICT(id) DO NOTHING;
 END IF;
 
 IF a.origem='99food' THEN
  INSERT INTO public.vendas_pagamentos(id,empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por)
   SELECT c.id,p_e,v,'Outros',c.valor_centavos::numeric/100,1000,NULL FROM private.gastronomia_99food_creditos c JOIN private.gastronomia_99food_operacao_pedidos p ON p.empresa_id=c.empresa_id AND p.order_id=c.order_id WHERE p.empresa_id=p_e AND p.atendimento_id=p_id AND c.ativo AND c.valor_centavos>0 AND p.status_99food<900 ON CONFLICT(id) DO NOTHING;
 END IF;
 RETURN v;

END $function$

-- private.gastronomia_whatsapp_pronto()
CREATE OR REPLACE FUNCTION private.gastronomia_whatsapp_pronto()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF NEW.tipo IN ('entrega','retirada') AND NEW.expedicao IN ('aguardando_retirada','aguardando_despacho') AND OLD.expedicao='pendente' THEN
  INSERT INTO private.gastronomia_whatsapp(empresa_id,atendimento_id,telefone,mensagem)
  VALUES(NEW.empresa_id,NEW.id,NEW.telefone,CASE WHEN NEW.tipo='retirada' THEN 'Seu pedido está pronto para retirada.' ELSE 'Seu pedido está pronto e aguardando saída para entrega.' END)
  ON CONFLICT(empresa_id,atendimento_id) DO NOTHING;
 END IF; RETURN NEW;
END $function$

-- private.impressao_agente_validar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_ip inet, p_travar_estacao boolean)
CREATE OR REPLACE FUNCTION private.impressao_agente_validar(p_agente_id uuid, p_credencial_hash text, p_instalacao text, p_ip inet, p_travar_estacao boolean DEFAULT false)
 RETURNS TABLE(r_ok boolean, r_erro text, r_empresa_id uuid, r_estacao_id uuid, r_agente_id uuid, r_usou_anterior boolean)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hash  text := lower(btrim(coalesce(p_credencial_hash, '')));
  v_inst  text := btrim(coalesce(p_instalacao, ''));
  v_ag    public.impressao_agentes%rowtype;
  v_est   public.impressao_estacoes%rowtype;
begin
  r_ok := false; r_erro := null; r_empresa_id := null; r_estacao_id := null; r_agente_id := null; r_usou_anterior := false;

  if p_agente_id is null or not private.impressao_hex_valido(v_hash) or not private.impressao_instalacao_valida(v_inst) then
    r_erro := 'credencial_invalida';
    return next; return;
  end if;

  select a.* into v_ag from public.impressao_agentes a where a.id = p_agente_id for update;
  if not found then
    r_erro := 'credencial_invalida';          -- agente inexistente: não grava evento (não há empresa a atribuir)
    return next; return;
  end if;
  r_agente_id := v_ag.id; r_empresa_id := v_ag.empresa_id; r_estacao_id := v_ag.estacao_id;

  if v_hash = v_ag.credencial_hash then
    r_usou_anterior := false;
  elsif v_ag.credencial_anterior_hash is not null and v_hash = v_ag.credencial_anterior_hash
        and v_ag.credencial_anterior_valida_ate > now() then
    r_usou_anterior := true;
  else
    r_erro := 'credencial_invalida';
    perform private.impressao_evento_registrar(v_ag.empresa_id, v_ag.id, v_ag.estacao_id,
                                               'credencial_recusada', 'recusado', 'credencial_invalida', p_ip);
    return next; return;
  end if;

  -- a partir daqui o chamador provou conhecer o segredo
  if v_ag.status <> 'ativo' then
    r_erro := 'agente_revogado';
  elsif not private.impressao_empresa_ativa(v_ag.empresa_id) then
    r_erro := 'empresa_inativa';
  else
    if p_travar_estacao then
      select e.* into v_est from public.impressao_estacoes e
       where e.empresa_id = v_ag.empresa_id and e.id = v_ag.estacao_id for update;
    else
      select e.* into v_est from public.impressao_estacoes e
       where e.empresa_id = v_ag.empresa_id and e.id = v_ag.estacao_id;
    end if;
    if not found or not v_est.ativa then
      r_erro := 'estacao_inativa';
    elsif v_est.identificador_instalacao <> v_inst then
      r_erro := 'instalacao_divergente';
    end if;
  end if;

  if r_erro is not null then
    perform private.impressao_evento_registrar(v_ag.empresa_id, v_ag.id, v_ag.estacao_id,
                                               'credencial_recusada', 'recusado', r_erro, p_ip);
    return next; return;
  end if;

  -- credencial nova em uso: a anterior deixa de valer imediatamente
  if not r_usou_anterior and v_ag.credencial_anterior_hash is not null then
    update public.impressao_agentes a
       set credencial_anterior_hash = null, credencial_anterior_valida_ate = null
     where a.id = v_ag.id;
  end if;

  r_ok := true;
  return next; return;
end;
$function$

-- private.impressao_codigo_gerar()
CREATE OR REPLACE FUNCTION private.impressao_codigo_gerar()
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c_alfabeto constant text := 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
  v_bytes    bytea := extensions.gen_random_bytes(8);
  v_codigo   text  := '';
  i          integer;
begin
  for i in 0..7 loop
    v_codigo := v_codigo || substr(c_alfabeto, (get_byte(v_bytes, i) % 32) + 1, 1);
  end loop;
  return v_codigo;
end;
$function$

-- private.impressao_codigo_hash(p_codigo text)
CREATE OR REPLACE FUNCTION private.impressao_codigo_hash(p_codigo text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when private.impressao_codigo_normalizar(p_codigo) is null then null
              else encode(sha256(convert_to('florest-print-pareamento:v1:' || private.impressao_codigo_normalizar(p_codigo), 'UTF8')), 'hex')
         end;
$function$

-- private.impressao_codigo_normalizar(p_codigo text)
CREATE OR REPLACE FUNCTION private.impressao_codigo_normalizar(p_codigo text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when v ~ '^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{8}$' then v end
    from (select upper(regexp_replace(coalesce(p_codigo, ''), '[[:space:]-]', '', 'g')) as v) x;
$function$

-- private.impressao_empresa_ativa(p_empresa uuid)
CREATE OR REPLACE FUNCTION private.impressao_empresa_ativa(p_empresa uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select exists (select 1 from public.empresas e
                  where e.id = p_empresa and e.status_conta = 'aprovado' and e.bloqueado = false);
$function$

-- private.impressao_encerrar_vencidos()
CREATE OR REPLACE FUNCTION private.impressao_encerrar_vencidos()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE n integer;
BEGIN
 UPDATE public.impressao_jobs j SET status='falhou',erro_codigo='expirado',
   erro_mensagem='O prazo de impressão venceu sem confirmação. Nenhuma reimpressão automática será feita.'
 WHERE j.id IN (SELECT x.id FROM public.impressao_jobs x
   WHERE x.status='pendente' AND x.expira_em<=now()
   ORDER BY x.expira_em LIMIT 500 FOR UPDATE SKIP LOCKED);
 GET DIAGNOSTICS n=ROW_COUNT;
 RETURN n;
END;
$function$

-- private.impressao_enum_normalizar(p_valor jsonb, p_padrao text)
CREATE OR REPLACE FUNCTION private.impressao_enum_normalizar(p_valor jsonb, p_padrao text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when jsonb_typeof(p_valor) = 'string'
                   and lower(btrim(p_valor #>> '{}')) ~ '^[a-z][a-z0-9_]{0,29}$'
              then lower(btrim(p_valor #>> '{}'))
              else p_padrao end;
$function$

-- private.impressao_evento_registrar(p_empresa uuid, p_agente uuid, p_estacao uuid, p_tipo text, p_resultado text, p_detalhe text, p_ip inet, p_ator uuid)
CREATE OR REPLACE FUNCTION private.impressao_evento_registrar(p_empresa uuid, p_agente uuid, p_estacao uuid, p_tipo text, p_resultado text, p_detalhe text, p_ip inet, p_ator uuid DEFAULT NULL::uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_resultado = 'recusado' and p_agente is not null
     and exists (select 1 from public.impressao_agente_eventos ev
                  where ev.agente_id = p_agente and ev.tipo = p_tipo and ev.resultado = 'recusado'
                    and ev.criado_em > now() - interval '1 minute') then
    return;
  end if;
  insert into public.impressao_agente_eventos (empresa_id, agente_id, estacao_id, tipo, resultado, detalhe, ip, ator)
  values (p_empresa, p_agente, p_estacao, p_tipo, p_resultado,
          private.impressao_texto_limpo(p_detalhe, 200), private.impressao_ip_origem(p_ip), p_ator);
end;
$function$

-- private.impressao_hex_valido(p_texto text)
CREATE OR REPLACE FUNCTION private.impressao_hex_valido(p_texto text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(p_texto ~ '^[0-9a-f]{64}$', false);
$function$

-- private.impressao_inet_seguro(p_texto text)
CREATE OR REPLACE FUNCTION private.impressao_inet_seguro(p_texto text)
 RETURNS inet
 LANGUAGE plpgsql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_texto is null or length(btrim(p_texto)) = 0 or length(btrim(p_texto)) > 64 then
    return null;
  end if;
  return btrim(p_texto)::inet;
exception when data_exception then
  return null;
end;
$function$

-- private.impressao_instalacao_valida(p_texto text)
CREATE OR REPLACE FUNCTION private.impressao_instalacao_valida(p_texto text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce(p_texto ~ '^[A-Za-z0-9._:{}-]{8,128}$', false);
$function$

-- private.impressao_ip_origem(p_ip inet)
CREATE OR REPLACE FUNCTION private.impressao_ip_origem(p_ip inet)
 RETURNS inet
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case when p_ip is null then null
              else set_masklen(p_ip, case family(p_ip) when 4 then 32 else 128 end) end;
$function$

-- private.impressao_ip_valido(p_ip inet)
CREATE OR REPLACE FUNCTION private.impressao_ip_valido(p_ip inet)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select p_ip is not null
     and masklen(p_ip) = case family(p_ip) when 4 then 32 else 128 end
     and not (family(p_ip) = 4 and (p_ip <<= '0.0.0.0/8'::inet or p_ip <<= '127.0.0.0/8'::inet
                                    or p_ip <<= '169.254.0.0/16'::inet or p_ip <<= '224.0.0.0/3'::inet))
     and not (family(p_ip) = 6 and (p_ip <<= '::/128'::inet or p_ip <<= '::1/128'::inet
                                    or p_ip <<= 'fe80::/10'::inet or p_ip <<= 'ff00::/8'::inet));
$function$

-- private.impressao_job_backoff(p_tentativas integer)
CREATE OR REPLACE FUNCTION private.impressao_job_backoff(p_tentativas integer)
 RETURNS interval
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case
    when coalesce(p_tentativas, 0) <= 1 then interval '15 seconds'
    when p_tentativas = 2 then interval '30 seconds'
    when p_tentativas = 3 then interval '60 seconds'
    when p_tentativas = 4 then interval '120 seconds'
    else interval '300 seconds'
  end;
$function$

-- private.impressao_job_bar_gerar()
CREATE OR REPLACE FUNCTION private.impressao_job_bar_gerar()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_emp_nome text;
  v_mesa     integer;
  v_num      integer;
  v_dest     text;
  v_itens    jsonb;
  v_qtd      integer;
  v_hora     text;
  v_setor    text;
  v_payload  jsonb;
  v_tz       constant text := 'America/Sao_Paulo';
begin
  begin
    -- [047:sem_lock] o cupom nao leva mais numero de pedido: nao ha contagem a serializar

    select e.nome into v_emp_nome from public.empresas e where e.id = new.empresa_id;
    select m.numero into v_mesa from public.bar_mesas m where m.empresa_id = new.empresa_id and m.id = new.mesa_id;
    -- [047:sem_contagem] numero do pedido removido (v_num fica nulo)
    v_hora := to_char(new.criado_em at time zone v_tz, 'DD/MM/YYYY HH24:MI');

    foreach v_dest in array array['cozinha', 'bar']::text[] loop
      select coalesce(jsonb_agg(l.linha order by l.o1, l.o2), '[]'::jsonb), count(*)::integer
        into v_itens, v_qtd
        from (
          select i.criado_em as o1, i.ctid as o2,
                 jsonb_strip_nulls(jsonb_build_object(
                   'quantidade', trim_scale(i.quantidade),
                   'nome',       pr.nome,
                   'observacao', nullif(btrim(coalesce(i.observacao, '')), ''),
                   'filhos', (select jsonb_agg(jsonb_build_object(
                                       'quantidade', trim_scale(e.quantidade),
                                       'nome',       e.produto_nome,
                                       'grupo',      e.grupo_nome) order by e.grupo_nome, e.produto_nome)
                                from public.bar_pedidos_itens_escolhas e
                               where e.empresa_id = i.empresa_id and e.pedido_item_id = i.id
                                 and e.destino_operacional = v_dest)
                 )) as linha
            from public.bar_pedidos_itens i
            join public.produtos pr on pr.empresa_id = i.empresa_id and pr.id = i.produto_id
           where i.empresa_id = new.empresa_id and i.pedido_id = new.id and i.estornado = false
             and (i.destino_operacional = v_dest
                  or exists (select 1 from public.bar_pedidos_itens_escolhas e2
                              where e2.empresa_id = i.empresa_id and e2.pedido_item_id = i.id
                                and e2.destino_operacional = v_dest))
        ) l;

      if v_qtd = 0 then
        continue;
      end if;

      v_setor := case v_dest when 'cozinha' then 'COZINHA' else 'BAR' end;
      v_payload := jsonb_build_object(
        'versao',    1,
        'tipo',      'pedido_bar',
        'empresa',   coalesce(v_emp_nome, ''),
        'setor',     v_setor,
        'mesa',      v_mesa,
        -- [047:sem_pedido_payload] o cupom nao leva numero de pedido (so a MESA)
        'data_hora', v_hora,
        'itens',     v_itens);

      perform private.impressao_job_criar(
        new.empresa_id, v_dest, 'pedido_bar',
        'bar_pedido:' || new.id::text || ':' || v_dest,
        'Mesa ' || coalesce(v_mesa::text, '?') || ' - ' || v_setor,   -- [047:titulo]
        v_payload, new.criado_por);
    end loop;
  exception when others then
    raise warning 'Migration 033: não foi possível gerar o job de impressão do pedido do Bar (SQLSTATE %).', sqlstate;
  end;
  return null;
end;
$function$

-- private.impressao_job_criar(p_empresa uuid, p_destino text, p_tipo text, p_chave text, p_titulo text, p_payload jsonb, p_criado_por uuid)
CREATE OR REPLACE FUNCTION private.impressao_job_criar(p_empresa uuid, p_destino text, p_tipo text, p_chave text, p_titulo text, p_payload jsonb, p_criado_por uuid)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_id       uuid;
  v_validade integer;
begin
  v_validade := case when p_tipo = 'teste' then private.impressao_job_param('teste_validade_minutos')
                     else private.impressao_job_param('validade_minutos') end;
  insert into public.impressao_jobs
    (empresa_id, destino_codigo, tipo, chave_unica, titulo, payload, max_tentativas, expira_em, criado_por)
  values
    (p_empresa, p_destino, p_tipo, p_chave, private.impressao_texto_limpo(p_titulo, 120), p_payload,
     private.impressao_job_param('max_tentativas'), now() + make_interval(mins => v_validade), p_criado_por)
  on conflict (empresa_id, chave_unica) do nothing
  returning id into v_id;
  if v_id is null then
    select j.id into v_id from public.impressao_jobs j where j.empresa_id = p_empresa and j.chave_unica = p_chave;
  end if;
  return v_id;
end;
$function$

-- private.impressao_job_param(p_nome text)
CREATE OR REPLACE FUNCTION private.impressao_job_param(p_nome text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case p_nome
    when 'validade_minutos'  then 120     -- job não impresso em 2 h expira (ticket velho não interessa)
    when 'teste_validade_minutos' then 10
    when 'reserva_segundos'  then 120     -- prazo para o agente confirmar o que reservou
    when 'max_tentativas'    then 5
    when 'lote_max'          then 5       -- jobs por chamada de claim
    when 'retencao_dias'     then 30      -- jobs finalizados são apagados depois disso
    when 'testes_pendentes_max' then 10
  end;
$function$

-- private.impressao_job_reciclar(p_empresa uuid)
CREATE OR REPLACE FUNCTION private.impressao_job_reciclar(p_empresa uuid)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.impressao_jobs j
     set status = case when j.tentativas >= j.max_tentativas then 'falhou' else 'pendente' end,
         erro_codigo = 'reserva_expirada',
         erro_mensagem = 'O agente de impressão não confirmou a impressão a tempo.',
         proxima_tentativa_em = now() + private.impressao_job_backoff(j.tentativas),
         reservado_em = null, reserva_expira_em = null
   where j.id in (select x.id from public.impressao_jobs x
                   where x.empresa_id = p_empresa and x.status = 'processando' and x.reserva_expira_em <= now()
                   order by x.reserva_expira_em limit 100 for update skip locked);

  -- pendente vencido: a causa mais comum é o destino sem impressora atribuída (ninguém pode reservar o job); isso é dito claramente.
  update public.impressao_jobs j
     set status = 'falhou',
         erro_codigo = case when exists (select 1 from public.impressao_destino_impressora a
                                          where a.empresa_id = j.empresa_id and a.destino_codigo = j.destino_codigo)
                            then 'expirado' else 'sem_impressora' end,
         erro_mensagem = case when exists (select 1 from public.impressao_destino_impressora a
                                            where a.empresa_id = j.empresa_id and a.destino_codigo = j.destino_codigo)
                              then 'O pedido não foi impresso a tempo e expirou.'
                              else 'O destino ' || upper(j.destino_codigo) || ' não tem impressora configurada no ERP; o pedido expirou sem imprimir.' end
   where j.id in (select x.id from public.impressao_jobs x
                   where x.empresa_id = p_empresa and x.status = 'pendente' and x.expira_em <= now()
                   order by x.expira_em limit 200 for update skip locked);

  if random() < 0.02 then
    delete from public.impressao_jobs j
     where j.id in (select x.id from public.impressao_jobs x
                     where x.empresa_id = p_empresa and x.status in ('impresso', 'falhou', 'cancelado')
                       and x.criado_em < now() - make_interval(days => private.impressao_job_param('retencao_dias'))
                     order by x.criado_em limit 200 for update skip locked);
  end if;
end;
$function$

-- private.impressao_limpeza_oportunista()
CREATE OR REPLACE FUNCTION private.impressao_limpeza_oportunista()
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  update public.impressao_pareamentos p
     set status = 'expirado'
   where p.id in (select x.id from public.impressao_pareamentos x
                   where x.status = 'pendente' and x.expira_em <= now()
                   order by x.expira_em limit 500 for update skip locked);

  delete from public.impressao_pareamentos p
   where p.id in (select x.id from public.impressao_pareamentos x
                   where x.status <> 'pendente'
                     and x.criado_em < now() - make_interval(days => private.impressao_param('pareamentos_retencao_dias'))
                   order by x.criado_em limit 500 for update skip locked);

  delete from public.impressao_agente_eventos ev
   where ev.id in (select x.id from public.impressao_agente_eventos x
                    where x.criado_em < now() - make_interval(days => private.impressao_param('eventos_retencao_dias'))
                    order by x.criado_em limit 500 for update skip locked);
end;
$function$

-- private.impressao_param(p_nome text)
CREATE OR REPLACE FUNCTION private.impressao_param(p_nome text)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case p_nome
    when 'codigo_validade_segundos'    then 600      -- código de pareamento: 10 min
    when 'pareamentos_pendentes_max'   then 5        -- códigos pendentes simultâneos por empresa
    when 'estacoes_ativas_max'         then 20       -- estações ativas por empresa
    when 'estacoes_total_max'          then 100      -- estações (ativas + inativas) por empresa
    when 'impressoras_sync_max'        then 100      -- impressoras aceitas por sincronização
    when 'impressoras_estacao_max'     then 200      -- linhas de impressora (ativas + inativas) por estação
    when 'payload_max_bytes'           then 262144   -- tamanho máximo do jsonb de sincronização (256 KB)
    when 'heartbeat_segundos'          then 120      -- intervalo do heartbeat
    when 'agente_conectado_segundos'   then 300      -- "conectado" = contato nos últimos 5 min (igual à 029)
    when 'credencial_validade_dias'    then 90       -- após isso o heartbeat pede renovação
    when 'credencial_graca_segundos'   then 900      -- credencial anterior ainda aceita por 15 min após renovar
    when 'eventos_retencao_dias'       then 180      -- retenção da auditoria
    when 'pareamentos_retencao_dias'   then 7        -- códigos já usados/cancelados/expirados são apagados após 7 dias
  end;
$function$

-- private.impressao_texto_limpo(p_texto text, p_max integer)
CREATE OR REPLACE FUNCTION private.impressao_texto_limpo(p_texto text, p_max integer)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select nullif(btrim(left(btrim(regexp_replace(coalesce(p_texto, ''), '[[:cntrl:]]', '', 'g')), p_max)), '');
$function$

-- private.impressao_versao_ge(p_versao text, p_minima text)
CREATE OR REPLACE FUNCTION private.impressao_versao_ge(p_versao text, p_minima text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v_a integer[];
  v_b integer[];
begin
  if p_versao is null or p_versao !~ '^[0-9]+(?:\.[0-9]+){0,3}' then
    return false;
  end if;
  v_a := string_to_array(substring(p_versao from '^[0-9]+(?:\.[0-9]+){0,3}'), '.')::integer[];
  v_b := string_to_array(p_minima, '.')::integer[];
  while array_length(v_a, 1) < 4 loop v_a := v_a || 0; end loop;
  while array_length(v_b, 1) < 4 loop v_b := v_b || 0; end loop;
  return v_a >= v_b;
end;
$function$

-- private.maria_acao_bloqueio(p_tipo text)
CREATE OR REPLACE FUNCTION private.maria_acao_bloqueio(p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r jsonb := private.maria_acao_requisitos(p_tipo);
begin
  if r is null then return 'tipo_invalido'; end if;
  if r ? 'modulo' and not private.empresa_tem_modulo(r->>'modulo') then return 'sem_modulo'; end if;
  if not private.perm_alguma(array(select jsonb_array_elements_text(r->'perms'))) then return 'sem_permissao'; end if;
  if r ? 'extra' and not private.perm_alguma(array(select jsonb_array_elements_text(r->'extra'))) then return 'sem_permissao'; end if;
  return null;
end $function$

-- private.maria_acao_executar(p_emp uuid, p_uid uuid, p_acao_id uuid, p_tipo text, p jsonb)
CREATE OR REPLACE FUNCTION private.maria_acao_executar(p_emp uuid, p_uid uuid, p_acao_id uuid, p_tipo text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_bl text; v_id uuid; v_n integer; v_c jsonb; v_u record; v_tot integer;
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  v_pend integer; v_pr public.produtos%rowtype; v_k text; v_l jsonb;
begin
  v_bl := private.maria_acao_bloqueio(p_tipo);
  if v_bl = 'sem_modulo' then raise exception 'MARIA_SEM_MODULO' using errcode = '42501';
  elsif v_bl is not null then raise exception 'MARIA_SEM_PERMISSAO' using errcode = '42501'; end if;

  if p_tipo = 'cliente_criar' then
    insert into public.clientes (empresa_id, nome, telefone, email, cpf, cep, logradouro, numero, complemento, bairro, cidade, uf)
    values (p_emp, p->>'nome', p->>'telefone', p->>'email', p->>'cpf', p->>'cep', p->>'logradouro', p->>'numero',
            p->>'complemento', p->>'bairro', p->>'cidade', p->>'uf')
    returning id into v_id;
    return jsonb_build_object('mensagem', 'Cliente ' || (p->>'nome') || ' cadastrado com sucesso.', 'registro_id', v_id);

  elsif p_tipo = 'cliente_atualizar' then
    v_c := p->'campos';
    update public.clientes c set
      nome        = case when v_c ? 'nome'        then v_c->>'nome'        else c.nome end,
      telefone    = case when v_c ? 'telefone'    then v_c->>'telefone'    else c.telefone end,
      email       = case when v_c ? 'email'       then v_c->>'email'       else c.email end,
      cep         = case when v_c ? 'cep'         then v_c->>'cep'         else c.cep end,
      logradouro  = case when v_c ? 'logradouro'  then v_c->>'logradouro'  else c.logradouro end,
      numero      = case when v_c ? 'numero'      then v_c->>'numero'      else c.numero end,
      complemento = case when v_c ? 'complemento' then v_c->>'complemento' else c.complemento end,
      bairro      = case when v_c ? 'bairro'      then v_c->>'bairro'      else c.bairro end,
      cidade      = case when v_c ? 'cidade'      then v_c->>'cidade'      else c.cidade end,
      uf          = case when v_c ? 'uf'          then v_c->>'uf'          else c.uf end
     where c.id = (p->>'cliente_id')::uuid and c.empresa_id = p_emp
    returning c.id into v_id;
    if v_id is null then raise exception 'Cliente não encontrado.'; end if;
    return jsonb_build_object('mensagem', 'Cadastro de ' || (p->>'cliente_nome') || ' atualizado.', 'registro_id', v_id);

  elsif p_tipo = 'produto_criar' then
    begin
      insert into public.produtos (empresa_id, codigo, nome, gtin, unidade_comercial, preco_venda, preco_custo, quantidade_estoque, estoque_minimo,
                                   categoria, tipo_fiscal, ncm, cest, cfop, origem_mercadoria, cst_csosn, aliquota_icms, cst_pis, cst_cofins,
                                   codigo_servico, codigo_tributacao_municipal, municipio_incidencia, iss)
      values (p_emp, p->>'codigo', p->>'nome', p->>'gtin', p->>'unidade_comercial', (p->>'preco_venda')::numeric, (p->>'preco_custo')::numeric,
              coalesce((p->>'quantidade_estoque')::numeric, 0), (p->>'estoque_minimo')::numeric,
              p->>'categoria', coalesce(p->>'tipo_fiscal', 'produto'), p->>'ncm', p->>'cest', p->>'cfop', p->>'origem_mercadoria',
              p->>'cst_csosn', (p->>'aliquota_icms')::numeric, p->>'cst_pis', p->>'cst_cofins',
              p->>'codigo_servico', p->>'codigo_tributacao_municipal', p->>'municipio_incidencia', (p->>'iss')::numeric)
      returning id into v_id;
    exception when unique_violation then
      raise exception 'Já existe um produto com esse código ou código de barras.';
    end;
    return jsonb_build_object('mensagem', 'Produto ' || (p->>'nome') || ' cadastrado.'
      || case when coalesce(p->>'tipo_fiscal', 'produto') = 'produto' and (p->>'ncm' is null or p->>'cfop' is null or p->>'cst_csosn' is null)
              then ' Falta completar os dados fiscais (NCM, CFOP e CST/CSOSN) no cadastro de produtos antes de emitir NFC-e.' else '' end,
      'registro_id', v_id);

  elsif p_tipo = 'produto_atualizar_preco' then
    update public.produtos x set
      preco_venda = case when p ? 'preco_venda' then (p->>'preco_venda')::numeric else x.preco_venda end,
      preco_custo = case when p ? 'preco_custo' then (p->>'preco_custo')::numeric else x.preco_custo end
     where x.id = (p->>'produto_id')::uuid and x.empresa_id = p_emp
    returning x.id into v_id;
    if v_id is null then raise exception 'Produto não encontrado.'; end if;
    return jsonb_build_object('mensagem', 'Preço de ' || (p->>'produto_nome') || ' atualizado.', 'registro_id', v_id);

  elsif p_tipo = 'produto_atualizar' then
    v_c := coalesce(p->'campos', '{}'::jsonb); v_l := coalesce(p->'limpar', '[]'::jsonb);
    select * into v_pr from public.produtos where id = (p->>'produto_id')::uuid and empresa_id = p_emp for update;
    if not found then raise exception 'Produto não encontrado.'; end if;
    -- Os campos que serão alterados precisam continuar como estavam quando a alteração foi preparada.
    for v_k in select jsonb_object_keys(coalesce(p->'antes', '{}'::jsonb)) loop
      if (to_jsonb(v_pr)->>v_k) is distinct from (p->'antes'->>v_k) then
        raise exception 'O produto foi alterado por outra pessoa depois que esta alteração foi preparada. Peça novamente para ver os valores atuais.'; end if;
    end loop;
    begin
      update public.produtos x set
        nome                        = case when v_c ? 'nome'                        then v_c->>'nome'                        else x.nome end,
        codigo                      = case when v_c ? 'codigo'                      then v_c->>'codigo'                      else x.codigo end,
        gtin                        = case when v_c ? 'gtin'                        then v_c->>'gtin'                        when v_l ? 'gtin' then null else x.gtin end,
        unidade_comercial           = case when v_c ? 'unidade_comercial'           then v_c->>'unidade_comercial'           when v_l ? 'unidade_comercial' then null else x.unidade_comercial end,
        categoria                   = case when v_c ? 'categoria'                   then v_c->>'categoria'                   when v_l ? 'categoria' then null else x.categoria end,
        preco_venda                 = case when v_c ? 'preco_venda'                 then (v_c->>'preco_venda')::numeric      else x.preco_venda end,
        preco_custo                 = case when v_c ? 'preco_custo'                 then (v_c->>'preco_custo')::numeric      when v_l ? 'preco_custo' then null else x.preco_custo end,
        estoque_minimo              = case when v_c ? 'estoque_minimo'              then (v_c->>'estoque_minimo')::numeric   when v_l ? 'estoque_minimo' then null else x.estoque_minimo end,
        tipo_fiscal                 = case when v_c ? 'tipo_fiscal'                 then v_c->>'tipo_fiscal'                 else x.tipo_fiscal end,
        ncm                         = case when v_c ? 'ncm'                         then v_c->>'ncm'                         when v_l ? 'ncm' then null else x.ncm end,
        cest                        = case when v_c ? 'cest'                        then v_c->>'cest'                        when v_l ? 'cest' then null else x.cest end,
        cfop                        = case when v_c ? 'cfop'                        then v_c->>'cfop'                        when v_l ? 'cfop' then null else x.cfop end,
        origem_mercadoria           = case when v_c ? 'origem_mercadoria'           then v_c->>'origem_mercadoria'           when v_l ? 'origem_mercadoria' then null else x.origem_mercadoria end,
        cst_csosn                   = case when v_c ? 'cst_csosn'                   then v_c->>'cst_csosn'                   when v_l ? 'cst_csosn' then null else x.cst_csosn end,
        aliquota_icms               = case when v_c ? 'aliquota_icms'               then (v_c->>'aliquota_icms')::numeric    when v_l ? 'aliquota_icms' then null else x.aliquota_icms end,
        cst_pis                     = case when v_c ? 'cst_pis'                     then v_c->>'cst_pis'                     when v_l ? 'cst_pis' then null else x.cst_pis end,
        cst_cofins                  = case when v_c ? 'cst_cofins'                  then v_c->>'cst_cofins'                  when v_l ? 'cst_cofins' then null else x.cst_cofins end,
        codigo_servico              = case when v_c ? 'codigo_servico'              then v_c->>'codigo_servico'              when v_l ? 'codigo_servico' then null else x.codigo_servico end,
        codigo_tributacao_municipal = case when v_c ? 'codigo_tributacao_municipal' then v_c->>'codigo_tributacao_municipal' when v_l ? 'codigo_tributacao_municipal' then null else x.codigo_tributacao_municipal end,
        municipio_incidencia        = case when v_c ? 'municipio_incidencia'        then v_c->>'municipio_incidencia'        when v_l ? 'municipio_incidencia' then null else x.municipio_incidencia end,
        iss                         = case when v_c ? 'iss'                         then (v_c->>'iss')::numeric              when v_l ? 'iss' then null else x.iss end
       where x.id = v_pr.id and x.empresa_id = p_emp
      returning x.id into v_id;
    exception when unique_violation then
      raise exception 'Já existe um produto com esse código ou código de barras.';
    end;
    return jsonb_build_object('mensagem', 'Produto ' || (p->>'produto_nome') || ' atualizado.', 'registro_id', v_id);

  elsif p_tipo = 'despesa_criar' then
    insert into public.despesas (empresa_id, descricao, categoria, valor, data, vencimento, status, pago_em, fornecedor_id)
    values (p_emp, p->>'descricao', p->>'categoria', (p->>'valor')::numeric, (p->>'data')::date, (p->>'vencimento')::date,
            p->>'status', case when p->>'status' = 'pago' then v_hoje end, (p->>'fornecedor_id')::uuid)
    returning id into v_id;
    return jsonb_build_object('mensagem', 'Despesa "' || (p->>'descricao') || '" lançada.', 'registro_id', v_id);

  elsif p_tipo = 'despesa_atualizar' then
    v_c := p->'campos';
    update public.despesas d set
      descricao  = case when v_c ? 'descricao'  then v_c->>'descricao'  else d.descricao end,
      valor      = case when v_c ? 'valor'      then (v_c->>'valor')::numeric else d.valor end,
      data       = case when v_c ? 'data'       then (v_c->>'data')::date else d.data end,
      vencimento = case when v_c ? 'vencimento' then (v_c->>'vencimento')::date else d.vencimento end,
      categoria  = case when v_c ? 'categoria'  then v_c->>'categoria'  else d.categoria end
     where d.id = (p->>'despesa_id')::uuid and d.empresa_id = p_emp and d.status <> 'pago'
    returning d.id into v_id;
    if v_id is null then raise exception 'Despesa não encontrada ou já paga.'; end if;
    return jsonb_build_object('mensagem', 'Despesa atualizada.', 'registro_id', v_id);

  elsif p_tipo = 'despesa_marcar_paga' then
    update public.despesas d set status = 'pago', pago_em = (p->>'pago_em')::date
     where d.id = (p->>'despesa_id')::uuid and d.empresa_id = p_emp and d.status <> 'pago'
    returning d.id into v_id;
    if v_id is null then raise exception 'Despesa não encontrada ou já paga.'; end if;
    return jsonb_build_object('mensagem', 'Despesa "' || (p->>'descricao_atual') || '" marcada como paga.', 'registro_id', v_id);

  elsif p_tipo = 'pet_criar' then
    perform 1 from public.clientes where id = (p->>'cliente_id')::uuid and empresa_id = p_emp;
    if not found then raise exception 'Cliente não encontrado.'; end if;
    insert into public.pets (empresa_id, cliente_id, nome, especie, raca, sexo, porte, peso, data_nascimento)
    values (p_emp, (p->>'cliente_id')::uuid, p->>'nome', p->>'especie', p->>'raca', p->>'sexo', p->>'porte',
            (p->>'peso')::numeric, (p->>'data_nascimento')::date)
    returning id into v_id;
    return jsonb_build_object('mensagem', 'Pet ' || (p->>'nome') || ' cadastrado.', 'registro_id', v_id);

  elsif p_tipo = 'agendamento_criar' then
    perform 1 from public.pets where id = (p->>'pet_id')::uuid and empresa_id = p_emp and cliente_id = (p->>'cliente_id')::uuid;
    if not found then raise exception 'Pet não encontrado para esse cliente.'; end if;
    if (p->>'data')::date < v_hoje then raise exception 'A data do agendamento não pode estar no passado.'; end if;
    insert into public.agendamentos (empresa_id, cliente_id, pet_id, servico, data, horario, observacao, status)
    values (p_emp, (p->>'cliente_id')::uuid, (p->>'pet_id')::uuid, p->>'servico', (p->>'data')::date, (p->>'horario')::time,
            p->>'observacao', 'agendado')
    returning id into v_id;
    return jsonb_build_object('mensagem', 'Agendamento de ' || (p->>'servico') || ' para ' || (p->>'pet_nome') || ' em '
             || to_char((p->>'data')::date, 'DD/MM/YYYY') || ' às ' || (p->>'horario') || ' criado.', 'registro_id', v_id);

  elsif p_tipo = 'pacote_criar' then
    select pk.id into v_id from public.criar_pacote_manual(
      (p->>'cliente_id')::uuid, (p->>'pet_id')::uuid, p->>'descricao', (p->>'sessoes_totais')::int,
      (p->>'data_inicio')::date, (p->>'data_validade')::date, p->>'observacoes') pk;
    return jsonb_build_object('mensagem', 'Pacote "' || (p->>'descricao') || '" criado.', 'registro_id', v_id);

  elsif p_tipo = 'pacote_registrar_uso' then
    select * into v_u from public.registrar_uso_pacote((p->>'pacote_id')::uuid, (p->>'agendamento_id')::uuid, p->>'observacao');
    return jsonb_build_object('mensagem', 'Sessão ' || v_u.numero_sessao || ' de ' || v_u.total_sessoes || ' registrada no pacote "' || (p->>'pacote_descricao') || '".',
                              'registro_id', p->>'pacote_id');

  elsif p_tipo = 'pacote_estornar_uso' then
    select * into v_u from public.estornar_uso_pacote((p->>'uso_id')::uuid, p->>'motivo');
    return jsonb_build_object('mensagem', 'Utilização estornada. O pacote agora tem ' || v_u.usadas_sessoes || ' de ' || v_u.total_sessoes || ' sessões usadas.',
                              'registro_id', p->>'uso_id');

  elsif p_tipo = 'bar_abrir_mesa' then
    v_id := public.bar_mesa_abrir((p->>'mesa_id')::uuid, (p->>'pessoas')::int);
    return jsonb_build_object('mensagem', 'Mesa ' || (p->>'mesa_numero') || ' aberta.', 'registro_id', v_id);

  elsif p_tipo = 'bar_adicionar_pessoas' then
    v_tot := public.bar_mesa_adicionar_pessoas((p->>'mesa_id')::uuid, (p->>'quantidade')::int);
    return jsonb_build_object('mensagem', 'Pessoas adicionadas. A mesa ' || (p->>'mesa_numero') || ' agora tem ' || v_tot || ' pessoa(s).');

  elsif p_tipo = 'bar_lancar_pedido' then
    -- idempotência = id da ação pendente (um pedido por confirmação, mesmo com retry)
    select x.pedido_id, x.itens_criados into v_id, v_n
      from public.bar_pedido_lancar((p->>'mesa_id')::uuid,
             (select jsonb_agg(jsonb_build_object('bar_produto_id', e->>'bar_produto_id', 'quantidade', (e->>'quantidade')::numeric,
                                                  'observacao', e->>'observacao'))
                from jsonb_array_elements(p->'itens') e), p_acao_id) x;
    return jsonb_build_object('mensagem', 'Pedido lançado na mesa ' || (p->>'mesa_numero') || ' (' || v_n || ' item(ns)).', 'registro_id', v_id);
  end if;

  raise exception 'Ação não reconhecida.';
end $function$

-- private.maria_acao_normalizar(p_emp uuid, p_tipo text, p jsonb)
CREATE OR REPLACE FUNCTION private.maria_acao_normalizar(p_emp uuid, p_tipo text, p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
  r jsonb; n jsonb := '{}'::jsonb; res text := ''; avisos text := '';
  v_id uuid; v_cand jsonb; v_cnt integer;
  c public.clientes%rowtype; pr public.produtos%rowtype; d public.despesas%rowtype; pt public.pets%rowtype;
  pc public.pacotes_clientes%rowtype; ms public.bar_mesas%rowtype;
  s text; num numeric; dt date; hr text; k text;
  v_forn uuid; v_fn text;
  it jsonb; v_itens jsonb := '[]'::jsonb; v_pad text; v_nome_busca text; v_bp record;
  v_campos text[] := '{}';
  o jsonb; v_camp jsonb; v_antes jsonb; v_limp jsonb; v_ant text;
begin
  ---------------------------------------------------------------- clientes
  if p_tipo = 'cliente_criar' then
    s := private.maria_t(p,'nome',120,'nome'); if s is null then return jsonb_build_object('erro','Informe o nome do cliente.'); end if;
    n := jsonb_build_object('nome', s);
    res := 'Cadastrar cliente: ' || s;
    s := private.maria_t(p,'telefone',30,'telefone'); if s is not null then n := n || jsonb_build_object('telefone', s); res := res || E'\nTelefone: ' || s; end if;
    s := private.maria_t(p,'email',120,'e-mail');
    if s is not null then
      if s !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('erro','O e-mail informado é inválido.'); end if;
      n := n || jsonb_build_object('email', lower(s)); res := res || E'\nE-mail: ' || lower(s);
    end if;
    s := private.maria_t(p,'cpf',20,'CPF');
    if s is not null then
      if not private.maria_cpf_valido(s) then return jsonb_build_object('erro','O CPF informado é inválido.'); end if;
      s := regexp_replace(s,'\D','','g');
      if exists (select 1 from public.clientes x where x.empresa_id = p_emp and regexp_replace(coalesce(x.cpf,''),'\D','','g') = s) then
        return jsonb_build_object('erro','Já existe um cliente cadastrado com esse CPF.'); end if;
      n := n || jsonb_build_object('cpf', s); res := res || E'\nCPF: ' || s;
    end if;
    foreach k in array array['cep','logradouro','numero','complemento','bairro','cidade','uf'] loop
      s := private.maria_t(p,k,case k when 'logradouro' then 120 when 'cidade' then 80 when 'bairro' then 80 when 'complemento' then 80 else 20 end,k);
      if s is not null then
        if k = 'uf' then s := upper(s); if s !~ '^[A-Z]{2}$' then return jsonb_build_object('erro','A UF deve ter 2 letras.'); end if; end if;
        if k = 'cep' then s := regexp_replace(s,'\D','','g'); if length(s) <> 8 then return jsonb_build_object('erro','O CEP deve ter 8 dígitos.'); end if; end if;
        n := n || jsonb_build_object(k, s);
      end if;
    end loop;
    if n ? 'cidade' then res := res || E'\nCidade: ' || (n->>'cidade') || coalesce('/' || (n->>'uf'), ''); end if;
    if exists (select 1 from public.clientes x where x.empresa_id = p_emp and private.maria_norm(btrim(x.nome)) = private.maria_norm(n->>'nome')) then
      avisos := E'\nAtenção: já existe um cliente com esse mesmo nome.'; end if;
    return jsonb_build_object('params', n, 'resumo', res || avisos);

  elsif p_tipo = 'cliente_atualizar' then
    select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_cliente(p_emp, private.maria_u(p,'cliente_id','cliente'), private.maria_t(p,'cliente',120,'cliente'));
    if v_cand is not null then return jsonb_build_object('ambiguo', true, 'campo', 'cliente', 'candidatos', v_cand); end if;
    if v_id is null then return jsonb_build_object('erro','Cliente não encontrado.'); end if;
    select * into c from public.clientes where id = v_id and empresa_id = p_emp;
    n := jsonb_build_object('cliente_id', c.id, 'cliente_nome', c.nome);
    res := 'Atualizar o cadastro do cliente ' || c.nome || ':';
    foreach k in array array['nome','telefone','email','cep','logradouro','numero','complemento','bairro','cidade','uf'] loop
      if p ? k then
        s := private.maria_t(p, k, case k when 'nome' then 120 when 'email' then 120 when 'logradouro' then 120 when 'cidade' then 80 when 'bairro' then 80 when 'complemento' then 80 when 'telefone' then 30 else 20 end, k);
        if k = 'nome' and s is null then return jsonb_build_object('erro','O nome do cliente não pode ficar vazio.'); end if;
        if k = 'email' and s is not null then
          if s !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then return jsonb_build_object('erro','O e-mail informado é inválido.'); end if; s := lower(s); end if;
        if k = 'uf' and s is not null then s := upper(s); if s !~ '^[A-Z]{2}$' then return jsonb_build_object('erro','A UF deve ter 2 letras.'); end if; end if;
        if k = 'cep' and s is not null then s := regexp_replace(s,'\D','','g'); if length(s) <> 8 then return jsonb_build_object('erro','O CEP deve ter 8 dígitos.'); end if; end if;
        n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object(k, s));
        res := res || E'\n- ' || k || ': ' || coalesce((to_jsonb(c)->>k), '(vazio)') || ' → ' || coalesce(s, '(vazio)');
      end if;
    end loop;
    if not (n ? 'campos') then return jsonb_build_object('erro','Informe pelo menos um campo para alterar.'); end if;
    return jsonb_build_object('params', n, 'resumo', res);

  ---------------------------------------------------------------- produtos
  elsif p_tipo = 'produto_criar' then
    o := private.maria_prod_campos(p_emp, p, null);
    if not (o ? 'nome') then return jsonb_build_object('erro','Informe o nome do produto.'); end if;
    if not (o ? 'preco_venda') then return jsonb_build_object('erro','Informe o preço de venda do produto.'); end if;
    n := o;
    num := private.maria_n(p,'quantidade_estoque',0,10000000,'quantidade em estoque');
    if num is not null then n := n || jsonb_build_object('quantidade_estoque', round(num,4)); end if;
    res := 'Cadastrar produto: ' || (o->>'nome');
    foreach k in array private.maria_prod_ordem() loop
      if k <> 'nome' and o ? k then res := res || E'\n' || private.maria_prod_rotulo(k) || ': ' || private.maria_prod_fmt(k, o->>k); end if;
    end loop;
    if n ? 'quantidade_estoque' then res := res || E'\nEstoque inicial: ' || private.maria_prod_fmt('estoque_minimo', n->>'quantidade_estoque'); end if;
    if o ? 'unidade_comercial' and not private.maria_unidade_padrao(o->>'unidade_comercial') then
      res := res || E'\nAtenção: a unidade ' || (o->>'unidade_comercial') || ' não está na lista padrão do cadastro de produtos; será gravada como informada.'; end if;
    if coalesce(o->>'tipo_fiscal', 'produto') = 'produto' then
      v_campos := '{}';
      if not (o ? 'ncm') then v_campos := array_append(v_campos, 'NCM'); end if;
      if not (o ? 'cfop') then v_campos := array_append(v_campos, 'CFOP'); end if;
      if not (o ? 'cst_csosn') then v_campos := array_append(v_campos, 'CST/CSOSN'); end if;
      if array_length(v_campos, 1) > 0 then
        res := res || E'\nNão informados (ficam vazios; a MARIA não inventa dados fiscais): ' || array_to_string(v_campos, ', ')
                   || E'. Complete no cadastro de produtos antes de emitir NFC-e.'; end if;
    end if;
    if exists (select 1 from public.produtos x where x.empresa_id = p_emp and private.maria_norm(btrim(x.nome)) = private.maria_norm(o->>'nome')) then
      res := res || E'\nAtenção: já existe um produto com esse mesmo nome.'; end if;
    return jsonb_build_object('params', n, 'resumo', res);

  elsif p_tipo = 'produto_atualizar_preco' then
    select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_produto(p_emp, private.maria_u(p,'produto_id','produto'), private.maria_t(p,'produto',120,'produto'));
    if v_cand is not null then return jsonb_build_object('ambiguo', true, 'campo', 'produto', 'candidatos', v_cand); end if;
    if v_id is null then return jsonb_build_object('erro','Produto não encontrado.'); end if;
    select * into pr from public.produtos where id = v_id and empresa_id = p_emp;
    n := jsonb_build_object('produto_id', pr.id, 'produto_nome', pr.nome);
    res := 'Alterar preço do produto ' || pr.nome || ':';
    num := private.maria_n(p,'preco_venda',0,9999999.99,'preço de venda');
    if num is not null then
      if round(num,2) = pr.preco_venda then return jsonb_build_object('erro','O preço de venda informado é igual ao atual.'); end if;
      n := n || jsonb_build_object('preco_venda', round(num,2));
      res := res || E'\nPreço de venda: ' || private.maria_brl(pr.preco_venda) || ' → ' || private.maria_brl(num);
      if pr.preco_venda > 0 and abs(num - pr.preco_venda) / pr.preco_venda > 0.5 then res := res || E'\nAtenção: variação de mais de 50% no preço.'; end if;
      if num = 0 then res := res || E'\nAtenção: o preço será zerado.'; end if;
    end if;
    num := private.maria_n(p,'preco_custo',0,9999999.99,'preço de custo');
    if num is not null then
      n := n || jsonb_build_object('preco_custo', round(num,4));
      res := res || E'\nPreço de custo: ' || coalesce(private.maria_brl(pr.preco_custo), '(não informado)') || ' → ' || private.maria_brl(num);
    end if;
    if not (n ? 'preco_venda' or n ? 'preco_custo') then return jsonb_build_object('erro','Informe o novo preço de venda e/ou de custo.'); end if;
    return jsonb_build_object('params', n, 'resumo', res);

  elsif p_tipo = 'produto_atualizar' then
    -- Campos que a MARIA nunca altera por aqui (empresa/identificadores/auditoria/pacote) e o estoque (sem operação oficial segura).
    foreach k in array array['empresa_id','id','criado_em','atualizado_em','vendavel_pacote','pacote_qtd','pacote_preco'] loop
      if p ? k and jsonb_typeof(p->k) <> 'null' then return jsonb_build_object('erro','Esse campo não pode ser alterado pela MARIA.'); end if;
    end loop;
    if p ? 'quantidade_estoque' and jsonb_typeof(p->'quantidade_estoque') <> 'null' and btrim(p->>'quantidade_estoque') <> '' then
      return jsonb_build_object('erro','A MARIA não altera a quantidade em estoque. Use a tela Estoque (Ajustar), uma Nota Fiscal de Entrada ou as vendas.'); end if;
    select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_produto(p_emp, private.maria_u(p,'produto_id','produto'), private.maria_t(p,'produto',120,'produto'));
    if v_cand is not null then return jsonb_build_object('ambiguo', true, 'campo', 'produto', 'candidatos', v_cand); end if;
    if v_id is null then return jsonb_build_object('erro','Produto não encontrado.'); end if;
    select * into pr from public.produtos where id = v_id and empresa_id = p_emp;
    o := private.maria_prod_campos(p_emp, p, v_id);
    -- limpar: lista de campos opcionais a esvaziar (só quando o usuário pedir explicitamente)
    v_limp := '[]'::jsonb;
    if p ? 'limpar' and jsonb_typeof(p->'limpar') not in ('null') then
      if jsonb_typeof(p->'limpar') <> 'array' then return jsonb_build_object('erro','Os campos a limpar foram informados de forma inválida.'); end if;
      for k in select jsonb_array_elements_text(p->'limpar') loop
        if not (k = any (array['gtin','unidade_comercial','categoria','preco_custo','estoque_minimo','ncm','cest','cfop','origem_mercadoria',
                               'cst_csosn','aliquota_icms','cst_pis','cst_cofins','codigo_servico','codigo_tributacao_municipal',
                               'municipio_incidencia','iss'])) then
          return jsonb_build_object('erro','O campo "' || left(k, 40) || '" não pode ser esvaziado pela MARIA.'); end if;
        if o ? k then return jsonb_build_object('erro','O campo ' || private.maria_prod_rotulo(k) || ' foi informado para alterar e para esvaziar ao mesmo tempo.'); end if;
        if not (v_limp ? k) and (to_jsonb(pr)->>k) is not null then v_limp := v_limp || to_jsonb(k); end if;
      end loop;
    end if;
    -- Só entram as diferenças reais (valores iguais aos atuais são descartados).
    v_camp := '{}'::jsonb; v_antes := '{}'::jsonb;
    foreach k in array private.maria_prod_ordem() loop
      if o ? k then
        v_ant := to_jsonb(pr)->>k;
        if k in ('preco_venda','preco_custo','estoque_minimo','aliquota_icms','iss') then
          if v_ant is not null and v_ant::numeric = (o->>k)::numeric then continue; end if;
        elsif v_ant is not distinct from (o->>k) then continue; end if;
        v_camp := v_camp || jsonb_build_object(k, o->k);
        v_antes := v_antes || jsonb_build_object(k, v_ant);
      elsif v_limp ? k then
        v_antes := v_antes || jsonb_build_object(k, to_jsonb(pr)->>k);
      end if;
    end loop;
    if v_camp = '{}'::jsonb and v_limp = '[]'::jsonb then
      return jsonb_build_object('erro','Os valores informados são iguais aos que o produto já tem. Nada a alterar.'); end if;
    n := jsonb_build_object('produto_id', pr.id, 'produto_nome', pr.nome, 'campos', v_camp, 'limpar', v_limp, 'antes', v_antes);
    res := 'Alterar o produto ' || pr.nome || ':';
    foreach k in array private.maria_prod_ordem() loop
      if v_camp ? k then
        res := res || E'\n' || private.maria_prod_rotulo(k) || ': ' || private.maria_prod_fmt(k, v_antes->>k) || ' → ' || private.maria_prod_fmt(k, v_camp->>k);
      elsif v_limp ? k then
        res := res || E'\n' || private.maria_prod_rotulo(k) || ': ' || private.maria_prod_fmt(k, v_antes->>k) || ' → (vazio)';
      end if;
    end loop;
    if v_camp ? 'preco_venda' then
      num := (v_camp->>'preco_venda')::numeric;
      if pr.preco_venda > 0 and abs(num - pr.preco_venda) / pr.preco_venda > 0.5 then res := res || E'\nAtenção: variação de mais de 50% no preço.'; end if;
      if num = 0 then res := res || E'\nAtenção: o preço será zerado.'; end if;
    end if;
    if v_camp ? 'codigo' then res := res || E'\nAtenção: o código interno é gerado automaticamente pelo sistema; confirme que deseja trocá-lo manualmente.'; end if;
    if v_camp ? 'unidade_comercial' and not private.maria_unidade_padrao(v_camp->>'unidade_comercial') then
      res := res || E'\nAtenção: a unidade ' || (v_camp->>'unidade_comercial') || ' não está na lista padrão do cadastro de produtos; será gravada como informada.'; end if;
    return jsonb_build_object('params', n, 'resumo', res);

  ---------------------------------------------------------------- despesas
  elsif p_tipo = 'despesa_criar' then
    s := private.maria_t(p,'descricao',200,'descrição'); if s is null then return jsonb_build_object('erro','Informe a descrição da despesa.'); end if;
    n := jsonb_build_object('descricao', s);
    num := private.maria_n(p,'valor',0.01,9999999.99,'valor');
    if num is null then return jsonb_build_object('erro','Informe o valor da despesa.'); end if;
    n := n || jsonb_build_object('valor', round(num,2));
    dt := coalesce(private.maria_d(p,'data','despesa'), v_hoje);
    if dt > v_hoje + 366 or dt < v_hoje - 1830 then return jsonb_build_object('erro','A data da despesa está fora do intervalo permitido.'); end if;
    n := n || jsonb_build_object('data', dt);
    res := 'Lançar despesa: ' || s || E'\nValor: ' || private.maria_brl(num) || E'\nData: ' || private.maria_dtbr(dt);
    dt := private.maria_d(p,'vencimento','vencimento');
    if dt is not null then
      if dt > v_hoje + 1830 or dt < v_hoje - 1830 then return jsonb_build_object('erro','O vencimento está fora do intervalo permitido.'); end if;
      n := n || jsonb_build_object('vencimento', dt); res := res || E'\nVencimento: ' || private.maria_dtbr(dt);
    end if;
    s := private.maria_t(p,'categoria',80,'categoria'); if s is not null then n := n || jsonb_build_object('categoria', s); res := res || E'\nCategoria: ' || s; end if;
    s := lower(coalesce(private.maria_t(p,'status',20,'situação'), 'pendente'));
    if s not in ('pendente','pago') then return jsonb_build_object('erro','A situação deve ser pendente ou pago.'); end if;
    n := n || jsonb_build_object('status', s); res := res || E'\nSituação: ' || s;
    v_fn := private.maria_t(p,'fornecedor',120,'fornecedor');
    if v_fn is not null then
      v_pad := private.maria_like(v_fn);
      select count(*) into v_cnt from public.fornecedores f where f.empresa_id = p_emp and
         (private.maria_norm(coalesce(f.nome_fantasia,'')) like v_pad escape '\' or private.maria_norm(f.razao_social) like v_pad escape '\');
      if v_cnt = 0 then return jsonb_build_object('erro','Fornecedor não encontrado. Cadastre o fornecedor primeiro (a MARIA não cadastra fornecedores).'); end if;
      if v_cnt > 1 then
        select jsonb_agg(jsonb_build_object('id', f.id, 'nome', coalesce(f.nome_fantasia, f.razao_social))) into v_cand from (
          select * from public.fornecedores f2 where f2.empresa_id = p_emp and (private.maria_norm(coalesce(f2.nome_fantasia,'')) like v_pad escape '\'
             or private.maria_norm(f2.razao_social) like v_pad escape '\') order by f2.razao_social limit 8) f;
        return jsonb_build_object('ambiguo', true, 'campo', 'fornecedor', 'candidatos', v_cand);
      end if;
      select f.id, coalesce(f.nome_fantasia, f.razao_social) into v_forn, v_fn from public.fornecedores f where f.empresa_id = p_emp and
         (private.maria_norm(coalesce(f.nome_fantasia,'')) like v_pad escape '\' or private.maria_norm(f.razao_social) like v_pad escape '\');
      n := n || jsonb_build_object('fornecedor_id', v_forn, 'fornecedor_nome', v_fn); res := res || E'\nFornecedor: ' || v_fn;
    end if;
    return jsonb_build_object('params', n, 'resumo', res);

  elsif p_tipo in ('despesa_atualizar','despesa_marcar_paga') then
    v_id := private.maria_u(p,'despesa_id','despesa');
    if v_id is null then return jsonb_build_object('erro','Informe qual despesa (consulte as despesas primeiro para identificá-la).'); end if;
    select * into d from public.despesas where id = v_id and empresa_id = p_emp;
    if not found then return jsonb_build_object('erro','Despesa não encontrada.'); end if;
    n := jsonb_build_object('despesa_id', d.id, 'descricao_atual', d.descricao);
    if p_tipo = 'despesa_marcar_paga' then
      if d.status = 'pago' then return jsonb_build_object('erro','Essa despesa já está marcada como paga.'); end if;
      dt := coalesce(private.maria_d(p,'pago_em','pagamento'), v_hoje);
      if dt > v_hoje then return jsonb_build_object('erro','A data de pagamento não pode ser futura.'); end if;
      n := n || jsonb_build_object('pago_em', dt);
      return jsonb_build_object('params', n, 'resumo', 'Marcar como PAGA a despesa "' || d.descricao || '" de ' || private.maria_brl(d.valor)
                                 || E'\nData do pagamento: ' || private.maria_dtbr(dt));
    end if;
    if d.status = 'pago' then return jsonb_build_object('erro','Despesa já paga não pode ser alterada pela MARIA.'); end if;
    if d.nota_entrada_id is not null and (p ? 'valor' or p ? 'descricao' or p ? 'data') then
      return jsonb_build_object('erro','Despesas geradas por nota de entrada devem ser alteradas pela própria nota (apenas vencimento e categoria podem ser ajustados aqui).'); end if;
    res := 'Alterar a despesa "' || d.descricao || '":';
    if p ? 'descricao' then s := private.maria_t(p,'descricao',200,'descrição'); if s is null then return jsonb_build_object('erro','A descrição não pode ficar vazia.'); end if;
      n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object('descricao', s)); res := res || E'\nDescrição: ' || d.descricao || ' → ' || s; end if;
    if p ? 'valor' then num := private.maria_n(p,'valor',0.01,9999999.99,'valor'); if num is null then return jsonb_build_object('erro','O valor não pode ficar vazio.'); end if;
      n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object('valor', round(num,2))); res := res || E'\nValor: ' || private.maria_brl(d.valor) || ' → ' || private.maria_brl(num); end if;
    if p ? 'data' then dt := private.maria_d(p,'data','despesa'); if dt is null then return jsonb_build_object('erro','A data não pode ficar vazia.'); end if;
      n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object('data', dt)); res := res || E'\nData: ' || private.maria_dtbr(d.data) || ' → ' || private.maria_dtbr(dt); end if;
    if p ? 'vencimento' then dt := private.maria_d(p,'vencimento','vencimento');
      n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object('vencimento', dt)); res := res || E'\nVencimento: ' || coalesce(private.maria_dtbr(d.vencimento),'(vazio)') || ' → ' || coalesce(private.maria_dtbr(dt),'(vazio)'); end if;
    if p ? 'categoria' then s := private.maria_t(p,'categoria',80,'categoria');
      n := n || jsonb_build_object('campos', coalesce(n->'campos','{}'::jsonb) || jsonb_build_object('categoria', s)); res := res || E'\nCategoria: ' || coalesce(d.categoria,'(vazio)') || ' → ' || coalesce(s,'(vazio)'); end if;
    if not (n ? 'campos') then return jsonb_build_object('erro','Informe pelo menos um campo para alterar.'); end if;
    return jsonb_build_object('params', n, 'resumo', res);

  ---------------------------------------------------------------- PET
  elsif p_tipo in ('pet_criar','agendamento_criar','pacote_criar') then
    select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_cliente(p_emp, private.maria_u(p,'cliente_id','cliente'), private.maria_t(p,'cliente',120,'cliente'));
    if v_cand is not null then return jsonb_build_object('ambiguo', true, 'campo', 'cliente', 'candidatos', v_cand); end if;
    if v_id is null then return jsonb_build_object('erro','Cliente (tutor) não encontrado.'); end if;
    select * into c from public.clientes where id = v_id and empresa_id = p_emp;
    n := jsonb_build_object('cliente_id', c.id, 'cliente_nome', c.nome);

    if p_tipo = 'pet_criar' then
      s := private.maria_t(p,'nome',80,'nome do pet'); if s is null then return jsonb_build_object('erro','Informe o nome do pet.'); end if;
      if exists (select 1 from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and private.maria_norm(btrim(x.nome)) = private.maria_norm(s) and x.ativo) then
        return jsonb_build_object('erro','Esse cliente já tem um pet com esse nome.'); end if;
      n := n || jsonb_build_object('nome', s);
      res := 'Cadastrar pet ' || s || ' (tutor: ' || c.nome || ')';
      foreach k in array array['especie','raca','sexo','porte'] loop
        s := private.maria_t(p,k,60,k); if s is not null then n := n || jsonb_build_object(k, s); res := res || E'\n' || initcap(k) || ': ' || s; end if;
      end loop;
      num := private.maria_n(p,'peso',0.01,500,'peso'); if num is not null then n := n || jsonb_build_object('peso', num); res := res || E'\nPeso: ' || num || ' kg'; end if;
      dt := private.maria_d(p,'data_nascimento','nascimento');
      if dt is not null then if dt > v_hoje then return jsonb_build_object('erro','A data de nascimento não pode ser futura.'); end if;
        n := n || jsonb_build_object('data_nascimento', dt); res := res || E'\nNascimento: ' || private.maria_dtbr(dt); end if;
      return jsonb_build_object('params', n, 'resumo', res);
    end if;

    -- escolher o pet do cliente (agendamento e pacote)
    select count(*) into v_cnt from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo;
    s := private.maria_t(p,'pet',80,'pet');
    if private.maria_u(p,'pet_id','pet') is not null then
      select * into pt from public.pets where id = private.maria_u(p,'pet_id','pet') and empresa_id = p_emp and cliente_id = c.id;
    elsif s is not null then
      select count(*) into v_cnt from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo and private.maria_norm(x.nome) like private.maria_like(s) escape '\';
      if v_cnt > 1 then
        select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome, 'especie', x.especie)) into v_cand from public.pets x
         where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo and private.maria_norm(x.nome) like private.maria_like(s) escape '\';
        return jsonb_build_object('ambiguo', true, 'campo', 'pet', 'candidatos', v_cand);
      end if;
      select * into pt from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo and private.maria_norm(x.nome) like private.maria_like(s) escape '\';
    elsif v_cnt = 1 then
      select * into pt from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo;
    elsif v_cnt > 1 then
      select jsonb_agg(jsonb_build_object('id', x.id, 'nome', x.nome, 'especie', x.especie)) into v_cand from public.pets x where x.empresa_id = p_emp and x.cliente_id = c.id and x.ativo;
      return jsonb_build_object('ambiguo', true, 'campo', 'pet', 'candidatos', v_cand);
    end if;
    if pt.id is null then return jsonb_build_object('erro','Pet não encontrado para esse cliente.'); end if;
    n := n || jsonb_build_object('pet_id', pt.id, 'pet_nome', pt.nome);

    if p_tipo = 'agendamento_criar' then
      s := private.maria_t(p,'servico',100,'serviço'); if s is null then return jsonb_build_object('erro','Informe o serviço do agendamento.'); end if;
      dt := private.maria_d(p,'data','agendamento'); if dt is null then return jsonb_build_object('erro','Informe a data do agendamento.'); end if;
      if dt < v_hoje then return jsonb_build_object('erro','A data do agendamento não pode estar no passado.'); end if;
      if dt > v_hoje + 366 then return jsonb_build_object('erro','A data do agendamento está distante demais (máximo 1 ano).'); end if;
      hr := private.maria_t(p,'horario',8,'horário'); if hr is null then return jsonb_build_object('erro','Informe o horário do agendamento.'); end if;
      hr := regexp_replace(hr, '^(\d{1,2})h(\d{2})?$', '\1:\2'); hr := regexp_replace(hr, ':$', ':00');
      if hr !~ '^([01]?\d|2[0-3]):[0-5]\d$' then return jsonb_build_object('erro','O horário informado é inválido (use HH:MM).'); end if;
      hr := lpad(split_part(hr,':',1),2,'0') || ':' || split_part(hr,':',2);
      n := n || jsonb_build_object('servico', s, 'data', dt, 'horario', hr);
      res := 'Agendar ' || s || ' para ' || pt.nome || ' (tutor: ' || c.nome || E')\nData: ' || private.maria_dtbr(dt) || ' às ' || hr;
      s := private.maria_t(p,'observacao',300,'observação'); if s is not null then n := n || jsonb_build_object('observacao', s); res := res || E'\nObservação: ' || s; end if;
      if exists (select 1 from public.agendamentos a where a.empresa_id = p_emp and a.data = dt and a.horario = hr::time and a.status = 'agendado') then
        res := res || E'\nAtenção: já existe outro agendamento nesse mesmo dia e horário.'; end if;
      return jsonb_build_object('params', n, 'resumo', res);
    end if;

    -- pacote_criar
    s := private.maria_t(p,'descricao',120,'descrição do pacote'); if s is null then return jsonb_build_object('erro','Informe a descrição do pacote.'); end if;
    num := private.maria_n(p,'sessoes_totais',1,200,'quantidade de sessões'); if num is null or num <> trunc(num) then return jsonb_build_object('erro','Informe a quantidade de sessões (número inteiro).'); end if;
    n := n || jsonb_build_object('descricao', s, 'sessoes_totais', num::int);
    dt := coalesce(private.maria_d(p,'data_inicio','início'), v_hoje); n := n || jsonb_build_object('data_inicio', dt);
    res := 'Criar pacote "' || s || '" de ' || num::int || ' sessões para ' || pt.nome || ' (tutor: ' || c.nome || E')\nInício: ' || private.maria_dtbr(dt);
    dt := private.maria_d(p,'data_validade','validade');
    if dt is not null then
      if dt < (n->>'data_inicio')::date then return jsonb_build_object('erro','A validade não pode ser anterior ao início.'); end if;
      n := n || jsonb_build_object('data_validade', dt); res := res || E'\nValidade: ' || private.maria_dtbr(dt);
    end if;
    s := private.maria_t(p,'observacoes',300,'observações'); if s is not null then n := n || jsonb_build_object('observacoes', s); end if;
    return jsonb_build_object('params', n, 'resumo', res);

  elsif p_tipo = 'pacote_registrar_uso' then
    v_id := private.maria_u(p,'pacote_id','pacote');
    if v_id is null then
      select o_id, o_candidatos into v_id, v_cand from private.maria_resolver_cliente(p_emp, private.maria_u(p,'cliente_id','cliente'), private.maria_t(p,'cliente',120,'cliente'));
      if v_cand is not null then return jsonb_build_object('ambiguo', true, 'campo', 'cliente', 'candidatos', v_cand); end if;
      if v_id is null then return jsonb_build_object('erro','Informe o pacote (ou o cliente dono do pacote).'); end if;
      select count(*) into v_cnt from public.pacotes_clientes x where x.empresa_id = p_emp and x.cliente_id = v_id and x.sessoes_usadas < x.sessoes_totais
         and (x.data_validade is null or x.data_validade >= v_hoje);
      if v_cnt = 0 then return jsonb_build_object('erro','Esse cliente não tem pacote ativo com sessões disponíveis.'); end if;
      if v_cnt > 1 then
        select jsonb_agg(jsonb_build_object('pacote_id', x.id, 'descricao', x.descricao, 'restantes', x.sessoes_totais - x.sessoes_usadas)) into v_cand
          from public.pacotes_clientes x where x.empresa_id = p_emp and x.cliente_id = v_id and x.sessoes_usadas < x.sessoes_totais and (x.data_validade is null or x.data_validade >= v_hoje);
        return jsonb_build_object('ambiguo', true, 'campo', 'pacote', 'candidatos', v_cand);
      end if;
      select x.id into v_id from public.pacotes_clientes x where x.empresa_id = p_emp and x.cliente_id = v_id and x.sessoes_usadas < x.sessoes_totais and (x.data_validade is null or x.data_validade >= v_hoje);
    end if;
    select * into pc from public.pacotes_clientes where id = v_id and empresa_id = p_emp;
    if not found then return jsonb_build_object('erro','Pacote não encontrado.'); end if;
    if pc.sessoes_usadas >= pc.sessoes_totais then return jsonb_build_object('erro','Esse pacote já está concluído.'); end if;
    if pc.data_validade is not null and pc.data_validade < v_hoje then return jsonb_build_object('erro','Esse pacote está vencido.'); end if;
    n := jsonb_build_object('pacote_id', pc.id, 'pacote_descricao', pc.descricao);
    v_id := private.maria_u(p,'agendamento_id','agendamento'); if v_id is not null then n := n || jsonb_build_object('agendamento_id', v_id); end if;
    s := private.maria_t(p,'observacao',300,'observação'); if s is not null then n := n || jsonb_build_object('observacao', s); end if;
    return jsonb_build_object('params', n, 'resumo', 'Registrar o uso de 1 sessão do pacote "' || pc.descricao || '" (sessão ' || (pc.sessoes_usadas + 1) || ' de ' || pc.sessoes_totais || ')');

  elsif p_tipo = 'pacote_estornar_uso' then
    v_id := private.maria_u(p,'uso_id','uso');
    if v_id is null then return jsonb_build_object('erro','Informe qual utilização estornar (consulte os pacotes para identificar).'); end if;
    s := private.maria_t(p,'motivo',200,'motivo'); if s is null or length(s) < 3 then return jsonb_build_object('erro','Informe o motivo do estorno.'); end if;
    if not exists (select 1 from public.pacote_usos u where u.id = v_id and u.empresa_id = p_emp and not u.estornado) then
      return jsonb_build_object('erro','Utilização não encontrada ou já estornada.'); end if;
    select pk.descricao, u.numero_sessao into s, num from public.pacote_usos u join public.pacotes_clientes pk on pk.id = u.pacote_id and pk.empresa_id = u.empresa_id
     where u.id = v_id and u.empresa_id = p_emp;
    n := jsonb_build_object('uso_id', v_id, 'motivo', private.maria_t(p,'motivo',200,'motivo'));
    return jsonb_build_object('params', n, 'reforcada', true,
      'resumo', 'ESTORNAR a sessão ' || coalesce(num::text,'?') || ' do pacote "' || s || '" (a sessão volta a ficar disponível).' || E'\nMotivo: ' || (n->>'motivo'));

  ---------------------------------------------------------------- BAR
  elsif p_tipo in ('bar_abrir_mesa','bar_adicionar_pessoas','bar_lancar_pedido') then
    num := private.maria_n(p,'mesa_numero',1,9999,'número da mesa'); if num is null or num <> trunc(num) then return jsonb_build_object('erro','Informe o número da mesa.'); end if;
    select * into ms from public.bar_mesas where empresa_id = p_emp and numero = num::int;
    if not found then return jsonb_build_object('erro','Mesa ' || num::int || ' não encontrada.'); end if;
    if ms.status = 'fechada' then return jsonb_build_object('erro','A mesa ' || ms.numero || ' está fora de serviço.'); end if;
    n := jsonb_build_object('mesa_id', ms.id, 'mesa_numero', ms.numero);

    if p_tipo = 'bar_abrir_mesa' then
      if ms.status <> 'livre' then return jsonb_build_object('erro','A mesa ' || ms.numero || ' já está ocupada.'); end if;
      num := coalesce(private.maria_n(p,'pessoas',0,200,'quantidade de pessoas'), 0); n := n || jsonb_build_object('pessoas', num::int);
      return jsonb_build_object('params', n, 'resumo', 'Abrir a mesa ' || ms.numero || ' com ' || num::int || ' pessoa(s)');
    elsif p_tipo = 'bar_adicionar_pessoas' then
      if ms.status <> 'ocupada' then return jsonb_build_object('erro','A mesa ' || ms.numero || ' não está ocupada.'); end if;
      num := private.maria_n(p,'quantidade',1,200,'quantidade de pessoas'); if num is null or num <> trunc(num) then return jsonb_build_object('erro','Informe quantas pessoas adicionar.'); end if;
      n := n || jsonb_build_object('quantidade', num::int);
      return jsonb_build_object('params', n, 'resumo', 'Adicionar ' || num::int || ' pessoa(s) na mesa ' || ms.numero || ' (hoje: ' || ms.pessoas_atual || ')');
    end if;

    -- bar_lancar_pedido
    if p->'itens' is null or jsonb_typeof(p->'itens') <> 'array' or jsonb_array_length(p->'itens') = 0 then return jsonb_build_object('erro','Informe os itens do pedido.'); end if;
    if jsonb_array_length(p->'itens') > 20 then return jsonb_build_object('erro','No máximo 20 itens por pedido pela MARIA.'); end if;
    res := 'Lançar pedido na mesa ' || ms.numero || case when ms.status = 'livre' then ' (a mesa será aberta)' else '' end || ':';
    for it in select * from jsonb_array_elements(p->'itens') loop
      if jsonb_typeof(it) <> 'object' then return jsonb_build_object('erro','Item do pedido inválido.'); end if;
      v_nome_busca := private.maria_t(it,'produto',120,'produto'); if v_nome_busca is null then return jsonb_build_object('erro','Informe o nome do produto de cada item.'); end if;
      num := private.maria_n(it,'quantidade',0.001,500,'quantidade'); if num is null then return jsonb_build_object('erro','Informe a quantidade de cada item.'); end if;
      v_pad := private.maria_like(v_nome_busca);
      select count(*) into v_cnt from public.bar_produtos bp join public.produtos x on x.id = bp.produto_id and x.empresa_id = bp.empresa_id
       where bp.empresa_id = p_emp and bp.ativo_cardapio and private.maria_norm(btrim(x.nome)) = private.maria_norm(v_nome_busca);
      if v_cnt <> 1 then
        select count(*) into v_cnt from public.bar_produtos bp join public.produtos x on x.id = bp.produto_id and x.empresa_id = bp.empresa_id
         where bp.empresa_id = p_emp and bp.ativo_cardapio and private.maria_norm(x.nome) like v_pad escape '\';
        if v_cnt = 0 then return jsonb_build_object('erro','Produto "' || v_nome_busca || '" não encontrado no cardápio do bar.'); end if;
        if v_cnt > 1 then
          select jsonb_agg(jsonb_build_object('produto', x.nome)) into v_cand from (select x2.nome from public.bar_produtos bp join public.produtos x2 on x2.id = bp.produto_id and x2.empresa_id = bp.empresa_id
            where bp.empresa_id = p_emp and bp.ativo_cardapio and private.maria_norm(x2.nome) like v_pad escape '\' order by x2.nome limit 8) x;
          return jsonb_build_object('ambiguo', true, 'campo', 'produto do pedido', 'candidatos', v_cand);
        end if;
        select bp.id, bp.tipo, x.nome, x.preco_venda into v_bp from public.bar_produtos bp join public.produtos x on x.id = bp.produto_id and x.empresa_id = bp.empresa_id
         where bp.empresa_id = p_emp and bp.ativo_cardapio and private.maria_norm(x.nome) like v_pad escape '\';
      else
        select bp.id, bp.tipo, x.nome, x.preco_venda into v_bp from public.bar_produtos bp join public.produtos x on x.id = bp.produto_id and x.empresa_id = bp.empresa_id
         where bp.empresa_id = p_emp and bp.ativo_cardapio and private.maria_norm(btrim(x.nome)) = private.maria_norm(v_nome_busca);
      end if;
      if v_bp.tipo = 'composto' then return jsonb_build_object('erro','"' || v_bp.nome || '" é um item composto (exige escolhas). Lance esse item pelo app do Bar.'); end if;
      v_itens := v_itens || jsonb_build_array(jsonb_build_object('bar_produto_id', v_bp.id, 'produto', v_bp.nome, 'quantidade', round(num,3),
                         'observacao', private.maria_t(it,'observacao',120,'observação')));
      res := res || E'\n- ' || num || ' x ' || v_bp.nome || ' (' || private.maria_brl(v_bp.preco_venda) || ')';
    end loop;
    n := n || jsonb_build_object('itens', v_itens);
    return jsonb_build_object('params', n, 'resumo', res || E'\nO estoque será baixado normalmente pelo Bar.');
  end if;

  return jsonb_build_object('erro','Ação não reconhecida.');
exception
  when sqlstate 'P0001' then return jsonb_build_object('erro', sqlerrm);
  when invalid_text_representation or numeric_value_out_of_range or datetime_field_overflow then
    return jsonb_build_object('erro','Algum valor informado é inválido.');
end $function$

-- private.maria_acao_requisitos(p_tipo text)
CREATE OR REPLACE FUNCTION private.maria_acao_requisitos(p_tipo text)
 RETURNS jsonb
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case p_tipo
    when 'cliente_criar'           then '{"perms":["clientes"]}'
    when 'cliente_atualizar'       then '{"perms":["clientes"]}'
    when 'produto_criar'           then '{"perms":["produtos"]}'
    when 'produto_atualizar_preco' then '{"perms":["produtos"]}'
    when 'produto_atualizar'       then '{"perms":["produtos"]}'
    when 'despesa_criar'           then '{"perms":["financeiro"]}'
    when 'despesa_atualizar'       then '{"perms":["financeiro"]}'
    when 'despesa_marcar_paga'     then '{"perms":["financeiro"]}'
    when 'pet_criar'               then '{"perms":["pets"],"modulo":"pet","extra":["clientes","pdv","dashboard","financeiro","fiscal","relatorios"]}'
    when 'agendamento_criar'       then '{"perms":["agenda"],"modulo":"pet","extra":["clientes","pdv","dashboard","financeiro","fiscal","relatorios"]}'
    when 'pacote_criar'            then '{"perms":["pacotes"],"modulo":"pet","extra":["clientes","pdv","dashboard","financeiro","fiscal","relatorios"]}'
    when 'pacote_registrar_uso'    then '{"perms":["pacotes"],"modulo":"pet","extra":["clientes","pdv","dashboard","financeiro","fiscal","relatorios"]}'
    when 'pacote_estornar_uso'     then '{"perms":["pacotes"],"modulo":"pet","reforcada":true}'
    when 'bar_abrir_mesa'          then '{"perms":["bar_mesas"],"modulo":"bar"}'
    when 'bar_adicionar_pessoas'   then '{"perms":["bar_mesas"],"modulo":"bar"}'
    when 'bar_lancar_pedido'       then '{"perms":["bar_pedidos"],"modulo":"bar"}'
    else null end::jsonb
$function$

-- private.maria_acoes_permitidas()
CREATE OR REPLACE FUNCTION private.maria_acoes_permitidas()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare t text; r jsonb := '{}'::jsonb;
begin
  foreach t in array array['cliente_criar','cliente_atualizar','produto_criar','produto_atualizar_preco','produto_atualizar','despesa_criar',
      'despesa_atualizar','despesa_marcar_paga','pet_criar','agendamento_criar','pacote_criar','pacote_registrar_uso',
      'pacote_estornar_uso','bar_abrir_mesa','bar_adicionar_pessoas','bar_lancar_pedido'] loop
    r := r || jsonb_build_object(t, private.maria_acao_bloqueio(t) is null);
  end loop;
  return r;
end $function$

-- private.maria_auditar(p_empresa uuid, p_user uuid, p_evento text, p_acao uuid, p_tipo text, p_params jsonb, p_resultado jsonb, p_confirmada boolean, p_erro text, p_interacao uuid)
CREATE OR REPLACE FUNCTION private.maria_auditar(p_empresa uuid, p_user uuid, p_evento text, p_acao uuid, p_tipo text, p_params jsonb, p_resultado jsonb, p_confirmada boolean, p_erro text, p_interacao uuid)
 RETURNS void
 LANGUAGE sql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
  insert into public.maria_auditoria (empresa_id, user_id, evento, acao_id, tipo, parametros, resultado, confirmada, erro, interacao_id)
  values (p_empresa, p_user, p_evento, p_acao, p_tipo, private.maria_scrub(p_params), private.maria_scrub(p_resultado),
          coalesce(p_confirmada, false), left(p_erro, 500), p_interacao)
$function$

-- private.maria_auditoria_imutavel()
CREATE OR REPLACE FUNCTION private.maria_auditoria_imutavel()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  raise exception 'A auditoria da MARIA é imutável.' using errcode = '42501';
end $function$

-- private.maria_base_estoque(p_emp uuid, p_ts timestamp with time zone)
CREATE OR REPLACE FUNCTION private.maria_base_estoque(p_emp uuid, p_ts timestamp with time zone)
 RETURNS TABLE(id uuid, nome text, codigo text, categoria text, estoque numeric, minimo numeric, custo numeric, preco numeric, vendido numeric, receita numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select p.id, p.nome, p.codigo, p.categoria, p.quantidade_estoque, p.estoque_minimo, p.preco_custo, p.preco_venda,
         coalesce(s.q, 0), coalesce(s.r, 0)
    from public.produtos p
    left join (select i.produto_id, sum(i.quantidade) as q, sum(coalesce(i.subtotal, i.quantidade * i.preco_unitario)) as r
                 from public.itens_venda i
                 join public.vendas v on v.id = i.venda_id and v.empresa_id = i.empresa_id
                where v.empresa_id = p_emp and v.cancelada_em is null and v.criado_em >= p_ts
                group by i.produto_id) s on s.produto_id = p.id
   where p.empresa_id = p_emp and p.tipo_fiscal = 'produto'
$function$

-- private.maria_brl(p numeric)
CREATE OR REPLACE FUNCTION private.maria_brl(p numeric)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select 'R$ ' || replace(to_char(coalesce(p,0), 'FM999999999990.00'), '.', ',')
$function$

-- private.maria_calcular_custo(p_entrada bigint, p_cached bigint, p_saida bigint, p_preco maria_precos_modelo)
CREATE OR REPLACE FUNCTION private.maria_calcular_custo(p_entrada bigint, p_cached bigint, p_saida bigint, p_preco maria_precos_modelo)
 RETURNS numeric
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select round((
      greatest(coalesce(p_entrada,0) - least(coalesce(p_cached,0), coalesce(p_entrada,0)), 0) * p_preco.usd_milhao_entrada
    + least(coalesce(p_cached,0), coalesce(p_entrada,0))                                        * p_preco.usd_milhao_cached
    + coalesce(p_saida,0)                                                                       * p_preco.usd_milhao_saida
  ) / 1000000.0, 8)
$function$

-- private.maria_config_efetiva(p_empresa uuid)
CREATE OR REPLACE FUNCTION private.maria_config_efetiva(p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  c public.maria_empresa_config%rowtype;
  pl public.maria_planos%rowtype;
  o jsonb;
begin
  select * into c from public.maria_empresa_config where empresa_id = p_empresa;
  select * into pl from public.maria_planos where codigo = coalesce(c.plano, (select g.plano_padrao from public.maria_config_global g where g.id), 'sem_limite');
  if not found then select * into pl from public.maria_planos where codigo = 'sem_limite'; end if;
  o := coalesce(c.limites_override, '{}'::jsonb);
  return jsonb_build_object(
    'ativa',  coalesce(c.ativa, true),
    'plano',  coalesce(pl.codigo, 'sem_limite'),
    'plano_nome', coalesce(pl.nome, 'Sem limite'),
    'limite_interacoes_mes', case when o ? 'limite_interacoes_mes' then o->'limite_interacoes_mes' else to_jsonb(pl.limite_interacoes_mes) end,
    'limite_tokens_mes',     case when o ? 'limite_tokens_mes'     then o->'limite_tokens_mes'     else to_jsonb(pl.limite_tokens_mes) end,
    'limite_custo_usd_mes',  case when o ? 'limite_custo_usd_mes'  then o->'limite_custo_usd_mes'  else to_jsonb(pl.limite_custo_usd_mes) end,
    'permite_acoes',         case when o ? 'permite_acoes'         then o->'permite_acoes'         else to_jsonb(coalesce(pl.permite_acoes, true)) end,
    'permite_consultoria',   case when o ? 'permite_consultoria'   then o->'permite_consultoria'   else to_jsonb(coalesce(pl.permite_consultoria, true)) end
  );
end $function$

-- private.maria_cpf_valido(p text)
CREATE OR REPLACE FUNCTION private.maria_cpf_valido(p text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare d text := regexp_replace(coalesce(p,''), '\D', '', 'g'); s int; i int; r int;
begin
  if length(d) <> 11 or d ~ '^(\d)\1{10}$' then return false; end if;
  s := 0; for i in 1..9 loop s := s + substr(d,i,1)::int * (11 - i); end loop;
  r := (s * 10) % 11; if r = 10 then r := 0; end if; if r <> substr(d,10,1)::int then return false; end if;
  s := 0; for i in 1..10 loop s := s + substr(d,i,1)::int * (12 - i); end loop;
  r := (s * 10) % 11; if r = 10 then r := 0; end if; return r = substr(d,11,1)::int;
end $function$

-- private.maria_d(p jsonb, k text, label text)
CREATE OR REPLACE FUNCTION private.maria_d(p jsonb, k text, label text)
 RETURNS date
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text;
begin
  if p is null or not (p ? k) or jsonb_typeof(p->k) = 'null' then return null; end if;
  v := btrim(p->>k);
  if v = '' then return null; end if;
  if v ~ '^\d{2}/\d{2}/\d{4}$' then return to_date(v, 'DD/MM/YYYY'); end if;
  if v !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'A data de % é inválida (use dia/mês/ano).', label; end if;
  return v::date;
exception when datetime_field_overflow or invalid_datetime_format then
  raise exception 'A data de % é inválida.', label;
end $function$

-- private.maria_definir_segredo_hash(p_hash text)
CREATE OR REPLACE FUNCTION private.maria_definir_segredo_hash(p_hash text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_hash is null or p_hash !~ '^[0-9a-f]{64}$' then
    raise exception 'Informe o SHA-256 em hexadecimal minúsculo (64 caracteres).';
  end if;
  insert into private.maria_segredo_servidor (id, hash_sha256, atualizado_em) values (true, p_hash, now())
  on conflict (id) do update set hash_sha256 = excluded.hash_sha256, atualizado_em = now();
end $function$

-- private.maria_digitos(p jsonb, k text, rotulo text, tams integer[], preencher boolean)
CREATE OR REPLACE FUNCTION private.maria_digitos(p jsonb, k text, rotulo text, tams integer[], preencher boolean DEFAULT false)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text; v_min integer := (select min(t) from unnest(tams) t);
begin
  v := private.maria_t(p, k, 40, rotulo);
  if v is null then return null; end if;
  v := regexp_replace(v, '[.\-/\s]', '', 'g');
  if v !~ '^[0-9]+$' then raise exception 'O % informado é inválido: use apenas números.', rotulo; end if;
  if preencher and length(v) < v_min then v := lpad(v, v_min, '0'); end if;
  if not (length(v) = any(tams)) then
    raise exception 'O % informado é inválido: deve ter % dígitos (veio com %).', rotulo, array_to_string(tams, ' ou '), length(v); end if;
  return v;
end $function$

-- private.maria_dtbr(p date)
CREATE OR REPLACE FUNCTION private.maria_dtbr(p date)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$ select to_char(p, 'DD/MM/YYYY') $function$

-- private.maria_empresa()
CREATE OR REPLACE FUNCTION private.maria_empresa()
 RETURNS uuid
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ select private.exigir_empresa_ativa() $function$

-- private.maria_exigir(p_perms text[], p_modulo text)
CREATE OR REPLACE FUNCTION private.maria_exigir(p_perms text[], p_modulo text DEFAULT NULL::text)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if p_modulo is not null and not private.empresa_tem_modulo(p_modulo) then
    raise exception 'MARIA_SEM_MODULO' using errcode = '42501';
  end if;
  if p_perms is not null and not private.perm_alguma(p_perms) then
    raise exception 'MARIA_SEM_PERMISSAO' using errcode = '42501';
  end if;
end $function$

-- private.maria_exigir_servidor()
CREATE OR REPLACE FUNCTION private.maria_exigir_servidor()
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_hdr text; v_seg text; v_hash text;
begin
  begin v_hdr := nullif(current_setting('request.headers', true), '');
  exception when others then v_hdr := null; end;
  if v_hdr is not null then
    begin v_seg := (v_hdr::jsonb) ->> 'x-maria-secret';
    exception when others then v_seg := null; end;
  end if;
  select s.hash_sha256 into v_hash from private.maria_segredo_servidor s where s.id;
  if v_hash is null or v_seg is null or length(v_seg) < 32
     or encode(sha256(convert_to(v_seg, 'UTF8')), 'hex') <> v_hash then
    raise exception 'MARIA_NAO_AUTORIZADA' using errcode = '42501';
  end if;
end $function$

-- private.maria_gtin_valido(p text)
CREATE OR REPLACE FUNCTION private.maria_gtin_valido(p text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare d text := coalesce(p,''); n int; i int; s int := 0; w int;
begin
  if d !~ '^\d+$' or length(d) not in (8,12,13,14) then return false; end if;
  n := length(d);
  for i in 1..n-1 loop
    w := case when ((n - i) % 2) = 1 then 3 else 1 end;
    s := s + substr(d,i,1)::int * w;
  end loop;
  return ((10 - (s % 10)) % 10) = substr(d,n,1)::int;
end $function$

-- private.maria_interpretar_resposta(p text)
CREATE OR REPLACE FUNCTION private.maria_interpretar_resposta(p text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare n text := btrim(regexp_replace(regexp_replace(private.maria_norm(p), '[^a-z0-9 ]', ' ', 'g'), '\s+', ' ', 'g'));
begin
  -- Vocabulário propositalmente curto: palavras ambíguas ("ok", "certo", "isso", "vai"...) NÃO confirmam.
  if n in ('sim','confirmo','confirmar','confirma','sim confirmo','pode confirmar','sim pode confirmar') then return 'confirmar'; end if;
  if n in ('nao','cancela','cancelar','cancele','nao confirmo','nao quero','desisto','desisti') then return 'cancelar'; end if;
  return null;
end $function$

-- private.maria_like(p text)
CREATE OR REPLACE FUNCTION private.maria_like(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select '%' || replace(replace(replace(private.maria_norm(btrim(coalesce(p,''))), '\', '\\'), '%', '\%'), '_', '\_') || '%'
$function$

-- private.maria_lim(p integer, p_def integer, p_max integer)
CREATE OR REPLACE FUNCTION private.maria_lim(p integer, p_def integer DEFAULT 10, p_max integer DEFAULT 50)
 RETURNS integer
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select least(greatest(coalesce(p, p_def), 1), p_max)
$function$

-- private.maria_mes_ref(p_ts timestamp with time zone)
CREATE OR REPLACE FUNCTION private.maria_mes_ref(p_ts timestamp with time zone DEFAULT now())
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select date_trunc('month', p_ts at time zone 'America/Sao_Paulo')::date
$function$

-- private.maria_n(p jsonb, k text, lo numeric, hi numeric, label text)
CREATE OR REPLACE FUNCTION private.maria_n(p jsonb, k text, lo numeric, hi numeric, label text)
 RETURNS numeric
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text; n numeric;
begin
  if p is null or not (p ? k) or jsonb_typeof(p->k) = 'null' then return null; end if;
  if jsonb_typeof(p->k) not in ('string','number') then raise exception 'O valor informado para % é inválido.', label; end if;
  v := btrim(p->>k);
  if v = '' then return null; end if;
  v := regexp_replace(v, '^R\$\s*', '');
  if v ~ '^-?[0-9]{1,3}(\.[0-9]{3})+,[0-9]+$' then v := replace(replace(v, '.', ''), ',', '.');   -- 1.234,56
  elsif v ~ '^-?[0-9]+,[0-9]+$' then v := replace(v, ',', '.'); end if;                             -- 12,5
  if v !~ '^-?[0-9]+(\.[0-9]+)?$' or length(v) > 18 then raise exception 'O valor informado para % é inválido.', label; end if;
  n := v::numeric;
  if n < lo or n > hi then raise exception 'O valor informado para % está fora do permitido (de % a %).', label, lo, hi; end if;
  return n;
end $function$

-- private.maria_norm(p text)
CREATE OR REPLACE FUNCTION private.maria_norm(p text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select translate(lower(coalesce(p,'')),
    'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn')
$function$

-- private.maria_periodo(p_inicio date, p_fim date, p_default_dias integer, OUT o_ini date, OUT o_fim date)
CREATE OR REPLACE FUNCTION private.maria_periodo(p_inicio date, p_fim date, p_default_dias integer DEFAULT 0, OUT o_ini date, OUT o_fim date)
 RETURNS record
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_hoje date := (now() at time zone 'America/Sao_Paulo')::date;
begin
  if p_inicio is null and p_fim is null then
    if p_default_dias > 0 then o_ini := v_hoje - (p_default_dias - 1); o_fim := v_hoje;
    else o_ini := date_trunc('month', v_hoje)::date; o_fim := v_hoje; end if;
  else
    o_ini := coalesce(p_inicio, p_fim);
    o_fim := coalesce(p_fim, v_hoje);
    if p_inicio is null then o_ini := o_fim - 29; end if;
  end if;
  if o_fim < o_ini then raise exception 'A data final não pode ser anterior à data inicial.'; end if;
  if o_fim - o_ini > 731 then raise exception 'Período máximo de 2 anos por consulta.'; end if;
end $function$

-- private.maria_preco_vigente(p_modelo text)
CREATE OR REPLACE FUNCTION private.maria_preco_vigente(p_modelo text)
 RETURNS maria_precos_modelo
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r public.maria_precos_modelo%rowtype;
begin
  select * into r from public.maria_precos_modelo
   where modelo = coalesce(p_modelo, '') and vigente_desde <= now()
   order by vigente_desde desc limit 1;
  if not found then
    select * into r from public.maria_precos_modelo
     where modelo = (select modelo_padrao from public.maria_config_global where id)
       and vigente_desde <= now()
     order by vigente_desde desc limit 1;
  end if;
  return r;
end $function$

-- private.maria_prod_campos(p_emp uuid, p jsonb, p_id uuid)
CREATE OR REPLACE FUNCTION private.maria_prod_campos(p_emp uuid, p jsonb, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare o jsonb := '{}'::jsonb; s text; num numeric; v_nome text; d text;
begin
  s := private.maria_t(p,'nome',200,'nome do produto');
  if s is not null then o := o || jsonb_build_object('nome', s); end if;

  s := private.maria_t(p,'codigo',60,'código');
  if s is not null then
    select x.nome into v_nome from public.produtos x where x.empresa_id = p_emp and x.codigo = s and (p_id is null or x.id <> p_id) limit 1;
    if found then raise exception 'Já existe um produto com esse código: “%”.', v_nome; end if;
    o := o || jsonb_build_object('codigo', s);
  end if;

  s := private.maria_t(p,'gtin',40,'código de barras');
  if s is not null then
    d := regexp_replace(s, '[\s.\-]', '', 'g');
    if d !~ '^[0-9]+$' then raise exception 'O código de barras (GTIN) informado é inválido: use apenas números.'; end if;
    if length(d) not in (8,12,13,14) then
      raise exception 'O código de barras (GTIN) informado é inválido: tem % dígitos (esperado 8, 12, 13 ou 14).', length(d); end if;
    if not private.maria_gtin_valido(d) then raise exception 'O código de barras (GTIN) informado é inválido: dígito verificador incorreto.'; end if;
    select x.nome into v_nome from public.produtos x where x.empresa_id = p_emp and (p_id is null or x.id <> p_id)
       and nullif(ltrim(x.gtin,'0'),'') = nullif(ltrim(d,'0'),'') limit 1;
    if found then raise exception 'Já existe um produto com esse código de barras: “%”.', v_nome; end if;
    o := o || jsonb_build_object('gtin', d);
  end if;

  s := private.maria_t(p,'unidade_comercial',20,'unidade');
  if s is not null then
    s := upper(regexp_replace(private.maria_norm(s), '\s', '', 'g'));
    s := case s when 'UNID' then 'UN' when 'UNIDADE' then 'UN' when 'UND' then 'UN' when 'UNIDADES' then 'UN'
                when 'CAIXA' then 'CX' when 'CAIXAS' then 'CX' when 'CXA' then 'CX'
                when 'FARDO' then 'FD' when 'FARDOS' then 'FD' when 'FDO' then 'FD'
                when 'PACOTE' then 'PCT' when 'PACOTES' then 'PCT'
                when 'LITRO' then 'L' when 'LITROS' then 'L'
                when 'QUILO' then 'KG' when 'QUILOS' then 'KG' when 'KILO' then 'KG' else s end;
    if length(s) > 6 then raise exception 'A unidade informada é longa demais (máximo 6 caracteres).'; end if;
    o := o || jsonb_build_object('unidade_comercial', s);
  end if;

  s := private.maria_t(p,'categoria',80,'categoria');
  if s is not null then o := o || jsonb_build_object('categoria', s); end if;

  num := private.maria_n(p,'preco_venda',0,9999999.99,'preço de venda');
  if num is not null then o := o || jsonb_build_object('preco_venda', round(num,2)); end if;
  num := private.maria_n(p,'preco_custo',0,9999999.99,'preço de custo');
  if num is not null then o := o || jsonb_build_object('preco_custo', round(num,4)); end if;
  num := private.maria_n(p,'estoque_minimo',0,10000000,'estoque mínimo');
  if num is not null then o := o || jsonb_build_object('estoque_minimo', round(num,4)); end if;

  s := private.maria_t(p,'tipo_fiscal',20,'tipo fiscal');
  if s is not null then
    s := private.maria_norm(s);
    if s not in ('produto','servico') then raise exception 'O tipo fiscal deve ser "produto" ou "serviço".'; end if;
    o := o || jsonb_build_object('tipo_fiscal', s);
  end if;

  -- Dados fiscais: só gravados se o usuário informar; formato idêntico ao do importador de produtos.
  s := private.maria_digitos(p,'ncm','NCM',array[8]);                          if s is not null then o := o || jsonb_build_object('ncm', s); end if;
  s := private.maria_digitos(p,'cest','CEST',array[7]);                        if s is not null then o := o || jsonb_build_object('cest', s); end if;
  s := private.maria_digitos(p,'cfop','CFOP',array[4]);                        if s is not null then o := o || jsonb_build_object('cfop', s); end if;
  s := private.maria_t(p,'origem_mercadoria',40,'origem da mercadoria');
  if s is not null then
    if s ~ '^[0-8]\s*(-.*)?$' then o := o || jsonb_build_object('origem_mercadoria', substr(s,1,1));
    else raise exception 'A origem da mercadoria informada é inválida: use um dígito de 0 a 8 (ex.: 0 = nacional).'; end if;
  end if;
  s := private.maria_digitos(p,'cst_csosn','CST/CSOSN',array[2,3],true);       if s is not null then o := o || jsonb_build_object('cst_csosn', s); end if;
  num := private.maria_n(p,'aliquota_icms',0,100,'alíquota de ICMS');
  if num is not null then o := o || jsonb_build_object('aliquota_icms', round(num,4)); end if;
  s := private.maria_digitos(p,'cst_pis','CST PIS',array[2],true);             if s is not null then o := o || jsonb_build_object('cst_pis', s); end if;
  s := private.maria_digitos(p,'cst_cofins','CST COFINS',array[2],true);       if s is not null then o := o || jsonb_build_object('cst_cofins', s); end if;
  -- Campos de serviço (tela de cadastro: texto livre / ISS em %)
  s := private.maria_t(p,'codigo_servico',60,'código do serviço');                          if s is not null then o := o || jsonb_build_object('codigo_servico', s); end if;
  s := private.maria_t(p,'codigo_tributacao_municipal',60,'código de tributação municipal'); if s is not null then o := o || jsonb_build_object('codigo_tributacao_municipal', s); end if;
  s := private.maria_t(p,'municipio_incidencia',80,'município de incidência');            if s is not null then o := o || jsonb_build_object('municipio_incidencia', s); end if;
  num := private.maria_n(p,'iss',0,100,'ISS');
  if num is not null then o := o || jsonb_build_object('iss', round(num,4)); end if;
  return o;
end $function$

-- private.maria_prod_fmt(k text, v text)
CREATE OR REPLACE FUNCTION private.maria_prod_fmt(k text, v text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare s text; ip text; fp text;
begin
  if v is null or v = '' then return '(vazio)'; end if;
  if k in ('preco_venda','preco_custo') then
    s := to_char(v::numeric, 'FM999999999990.0000'); ip := split_part(s, '.', 1); fp := rpad(rtrim(split_part(s, '.', 2), '0'), 2, '0');
    return 'R$ ' || ip || ',' || fp;
  elsif k in ('aliquota_icms','iss','estoque_minimo') then
    s := to_char(v::numeric, 'FM9999999990.0000'); ip := split_part(s, '.', 1); fp := rtrim(split_part(s, '.', 2), '0');
    return ip || case when fp <> '' then ',' || fp else '' end || case when k = 'estoque_minimo' then '' else '%' end;
  elsif k = 'tipo_fiscal' then return case v when 'servico' then 'Serviço' else 'Produto' end;
  end if;
  return v;
end $function$

-- private.maria_prod_ordem()
CREATE OR REPLACE FUNCTION private.maria_prod_ordem()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select array['nome','codigo','gtin','unidade_comercial','categoria','preco_venda','preco_custo','estoque_minimo','tipo_fiscal',
               'ncm','cest','cfop','origem_mercadoria','cst_csosn','aliquota_icms','cst_pis','cst_cofins',
               'codigo_servico','codigo_tributacao_municipal','municipio_incidencia','iss']
$function$

-- private.maria_prod_rotulo(k text)
CREATE OR REPLACE FUNCTION private.maria_prod_rotulo(k text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select case k
    when 'nome' then 'Nome' when 'codigo' then 'Código interno' when 'gtin' then 'Código de barras (GTIN)'
    when 'unidade_comercial' then 'Unidade' when 'categoria' then 'Categoria' when 'preco_venda' then 'Preço de venda'
    when 'preco_custo' then 'Preço de custo' when 'estoque_minimo' then 'Estoque mínimo' when 'tipo_fiscal' then 'Tipo fiscal'
    when 'ncm' then 'NCM' when 'cest' then 'CEST' when 'cfop' then 'CFOP' when 'origem_mercadoria' then 'Origem da mercadoria'
    when 'cst_csosn' then 'CST/CSOSN (ICMS)' when 'aliquota_icms' then 'Alíquota de ICMS' when 'cst_pis' then 'CST PIS'
    when 'cst_cofins' then 'CST COFINS' when 'codigo_servico' then 'Código do serviço'
    when 'codigo_tributacao_municipal' then 'Código de tributação municipal' when 'municipio_incidencia' then 'Município de incidência'
    when 'iss' then 'ISS' else k end
$function$

-- private.maria_resolver_cliente(p_emp uuid, p_id uuid, p_busca text, OUT o_id uuid, OUT o_candidatos jsonb)
CREATE OR REPLACE FUNCTION private.maria_resolver_cliente(p_emp uuid, p_id uuid, p_busca text, OUT o_id uuid, OUT o_candidatos jsonb)
 RETURNS record
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_n integer; v_pad text := private.maria_like(p_busca); v_ex text := private.maria_norm(btrim(coalesce(p_busca,'')));
begin
  o_id := null; o_candidatos := null;
  if p_id is not null then
    select c.id into o_id from public.clientes c where c.id = p_id and c.empresa_id = p_emp;
    return;
  end if;
  if length(btrim(coalesce(p_busca,''))) < 2 then return; end if;
  -- 1) igualdade exata (sem acento/caixa)
  select count(*) into v_n from public.clientes c where c.empresa_id = p_emp and private.maria_norm(btrim(c.nome)) = v_ex;
  if v_n = 1 then select c.id into o_id from public.clientes c where c.empresa_id = p_emp and private.maria_norm(btrim(c.nome)) = v_ex; return; end if;
  if v_n > 1 then
    select jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'telefone', c.telefone, 'cidade', c.cidade)) into o_candidatos
      from (select * from public.clientes c where c.empresa_id = p_emp and private.maria_norm(btrim(c.nome)) = v_ex order by c.nome limit 8) c;
    return;
  end if;
  -- 2) contém
  select count(*) into v_n from public.clientes c where c.empresa_id = p_emp and private.maria_norm(c.nome) like v_pad escape '\';
  if v_n = 1 then select c.id into o_id from public.clientes c where c.empresa_id = p_emp and private.maria_norm(c.nome) like v_pad escape '\'; return; end if;
  if v_n > 1 then
    select jsonb_agg(jsonb_build_object('id', c.id, 'nome', c.nome, 'telefone', c.telefone, 'cidade', c.cidade)) into o_candidatos
      from (select * from public.clientes c where c.empresa_id = p_emp and private.maria_norm(c.nome) like v_pad escape '\' order by c.nome limit 8) c;
  end if;
end $function$

-- private.maria_resolver_produto(p_emp uuid, p_id uuid, p_busca text, OUT o_id uuid, OUT o_candidatos jsonb)
CREATE OR REPLACE FUNCTION private.maria_resolver_produto(p_emp uuid, p_id uuid, p_busca text, OUT o_id uuid, OUT o_candidatos jsonb)
 RETURNS record
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
declare v_n integer; v_pad text := private.maria_like(p_busca); v_ex text := private.maria_norm(btrim(coalesce(p_busca,'')));
        v_raw text := btrim(coalesce(p_busca,''));
begin
  o_id := null; o_candidatos := null;
  if p_id is not null then
    select p.id into o_id from public.produtos p where p.id = p_id and p.empresa_id = p_emp; return;
  end if;
  if length(v_raw) < 2 then return; end if;
  -- código interno / GTIN exatos
  select count(*) into v_n from public.produtos p where p.empresa_id = p_emp and (p.codigo = v_raw or p.gtin = v_raw);
  if v_n = 1 then select p.id into o_id from public.produtos p where p.empresa_id = p_emp and (p.codigo = v_raw or p.gtin = v_raw); return; end if;
  -- nome exato
  select count(*) into v_n from public.produtos p where p.empresa_id = p_emp and private.maria_norm(btrim(p.nome)) = v_ex;
  if v_n = 1 then select p.id into o_id from public.produtos p where p.empresa_id = p_emp and private.maria_norm(btrim(p.nome)) = v_ex; return; end if;
  if v_n > 1 then
    select jsonb_agg(jsonb_build_object('id', q.id, 'nome', q.nome, 'codigo', q.codigo, 'preco_venda', q.preco_venda, 'estoque', q.quantidade_estoque)) into o_candidatos
      from (select * from public.produtos p where p.empresa_id = p_emp and private.maria_norm(btrim(p.nome)) = v_ex order by p.nome limit 8) q;
    return;
  end if;
  -- contém
  select count(*) into v_n from public.produtos p where p.empresa_id = p_emp and private.maria_norm(p.nome) like v_pad escape '\';
  if v_n = 1 then select p.id into o_id from public.produtos p where p.empresa_id = p_emp and private.maria_norm(p.nome) like v_pad escape '\'; return; end if;
  if v_n > 1 then
    select jsonb_agg(jsonb_build_object('id', q.id, 'nome', q.nome, 'codigo', q.codigo, 'preco_venda', q.preco_venda, 'estoque', q.quantidade_estoque)) into o_candidatos
      from (select * from public.produtos p where p.empresa_id = p_emp and private.maria_norm(p.nome) like v_pad escape '\' order by p.nome limit 8) q;
  end if;
end $function$

-- private.maria_scrub(p jsonb)
CREATE OR REPLACE FUNCTION private.maria_scrub(p jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare k text; v jsonb; r jsonb;
begin
  if p is null then return null; end if;
  if jsonb_typeof(p) = 'object' then
    r := '{}'::jsonb;
    for k, v in select * from jsonb_each(p) loop
      if k ~* '(jwt|(^|_)token($|_)|secret|senha|password|passwd|authorization|api[_-]?key|certificad|pfx|cpf_cnpj_senha)' then
        continue;
      end if;
      if lower(k) = 'cpf' and jsonb_typeof(v) = 'string' then   -- LGPD: a auditoria é imutável, então só guarda o final do CPF
        r := r || jsonb_build_object(k, '***' || right(regexp_replace(v #>> '{}', '\D', '', 'g'), 2));
        continue;
      end if;
      r := r || jsonb_build_object(k, private.maria_scrub(v));
    end loop;
    return r;
  elsif jsonb_typeof(p) = 'array' then
    select coalesce(jsonb_agg(private.maria_scrub(e)), '[]'::jsonb) into r from jsonb_array_elements(p) e;
    return r;
  end if;
  return p;
end $function$

-- private.maria_t(p jsonb, k text, maxlen integer, label text)
CREATE OR REPLACE FUNCTION private.maria_t(p jsonb, k text, maxlen integer, label text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text;
begin
  if p is null or not (p ? k) or jsonb_typeof(p->k) = 'null' then return null; end if;
  if jsonb_typeof(p->k) not in ('string','number') then raise exception 'O campo % é inválido.', label; end if;
  v := btrim(regexp_replace(p->>k, '[[:cntrl:]]', ' ', 'g'));
  v := regexp_replace(v, '\s{2,}', ' ', 'g');
  if v = '' then return null; end if;
  if length(v) > maxlen then raise exception 'O campo % é longo demais (máximo % caracteres).', label, maxlen; end if;
  return v;
end $function$

-- private.maria_u(p jsonb, k text, label text)
CREATE OR REPLACE FUNCTION private.maria_u(p jsonb, k text, label text)
 RETURNS uuid
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text;
begin
  if p is null or not (p ? k) or jsonb_typeof(p->k) = 'null' then return null; end if;
  v := btrim(p->>k);
  if v = '' then return null; end if;
  if v !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$' then raise exception 'O identificador de % é inválido.', label; end if;
  return v::uuid;
end $function$

-- private.maria_unidade_padrao(u text)
CREATE OR REPLACE FUNCTION private.maria_unidade_padrao(u text)
 RETURNS boolean
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select u = any (array['UN','KG','G','L','ML','CX','PCT','SC','FD','MG','GL','BD','GRF','FR','TB','LT','AMP','BIS','M','CM','MM','M2','M3',
                        'RL','PAR','JG','KIT','CJ','DZ','MIL'])
$function$

-- private.mesas_produtos_recebimentos(p_modulo text, p_conta uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.mesas_produtos_recebimentos(p_modulo text, p_conta uuid, p_e uuid)
 RETURNS TABLE(id uuid, valor numeric, forma text, estornado boolean, itens jsonb)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT d.pagamento_id,d.valor,
 CASE WHEN d.modulo='bar' THEN (SELECT string_agg(f.forma_pagamento,' + ' ORDER BY f.id) FROM public.bar_pagamentos_formas f WHERE f.empresa_id=p_e AND f.pagamento_id=d.pagamento_id) ELSE gp.forma END,
 CASE WHEN d.modulo='bar' THEN bp.estornado ELSE gp.estornado END,d.itens
 FROM private.mesas_pagamentos_produtos d
 LEFT JOIN public.bar_pagamentos bp ON d.modulo='bar' AND bp.empresa_id=d.empresa_id AND bp.id=d.bar_pagamento_id AND bp.comanda_id=d.atendimento_id
 LEFT JOIN public.gastronomia_pagamentos gp ON d.modulo='gastronomia' AND gp.empresa_id=d.empresa_id AND gp.id=d.gastronomia_pagamento_id AND gp.atendimento_id=d.atendimento_id
 WHERE d.empresa_id=p_e AND d.modulo=p_modulo AND d.atendimento_id=p_conta
 AND (bp.id IS NOT NULL OR gp.id IS NOT NULL)
$function$

-- private.mesas_produtos_saldos(p_modulo text, p_conta uuid, p_e uuid)
CREATE OR REPLACE FUNCTION private.mesas_produtos_saldos(p_modulo text, p_conta uuid, p_e uuid)
 RETURNS TABLE(item_id uuid, nome text, bruto numeric, limite numeric, pago numeric, pendente numeric, cancelado boolean, legado boolean)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE total numeric;
BEGIN
 IF p_modulo='bar' THEN SELECT s.total_final INTO total FROM private.bar_comanda_saldo_calcular(p_conta,p_e) s;
 ELSIF p_modulo='gastronomia' THEN total:=private.gastronomia_total(p_conta,p_e);
 ELSE RAISE EXCEPTION 'Módulo inválido.'; END IF;
 total:=greatest(0,round(total,2))*100;
 RETURN QUERY WITH originais AS (
  SELECT i.id,coalesce(p.nome,'Produto') nome,round(i.quantidade*i.preco_unitario,2) bruto,i.estornado cancelado,i.pagamento_id IS NOT NULL legado
  FROM public.bar_pedidos_itens i JOIN public.produtos p ON p.id=i.produto_id AND p.empresa_id=i.empresa_id
  WHERE p_modulo='bar' AND i.empresa_id=p_e AND i.comanda_id=p_conta
  UNION ALL
  SELECT i.id,coalesce(i.snapshot->>'produto_nome',p.nome,'Produto'),round(i.quantidade*i.preco_unitario,2),i.cancelado,false
  FROM public.gastronomia_itens i JOIN public.produtos p ON p.id=i.produto_id AND p.empresa_id=i.empresa_id
  WHERE p_modulo='gastronomia' AND i.empresa_id=p_e AND i.atendimento_id=p_conta
 ), pesos AS (
  SELECT o.*,CASE WHEN NOT o.cancelado AND o.bruto>0 THEN o.bruto ELSE 0 END peso FROM originais o
 ), exatos AS (
  SELECT p.*,coalesce(total*p.peso/nullif(sum(p.peso) OVER(),0),0) centavos_exatos FROM pesos p
 ), pisos AS (
  SELECT x.*,floor(x.centavos_exatos) piso,row_number() OVER(ORDER BY (x.centavos_exatos-floor(x.centavos_exatos)) DESC,x.id) pos FROM exatos x
 ), limites AS (
  SELECT x.*,CASE WHEN x.cancelado OR x.peso=0 THEN 0 ELSE (x.piso+CASE WHEN x.pos<=total-sum(x.piso) OVER() THEN 1 ELSE 0 END)/100 END teto FROM pisos x
 ), pagos AS (
  SELECT (j->>'item_id')::uuid item,sum((j->>'valor')::numeric) quantia
  FROM private.mesas_produtos_recebimentos(p_modulo,p_conta,p_e) r CROSS JOIN LATERAL jsonb_array_elements(r.itens) j
  WHERE NOT r.estornado GROUP BY (j->>'item_id')::uuid
 )
 SELECT x.id,x.nome,x.bruto,x.teto,coalesce(p.quantia,0),greatest(x.teto-coalesce(p.quantia,0),0),x.cancelado,x.legado
 FROM limites x LEFT JOIN pagos p ON p.item=x.id ORDER BY x.id;
END $function$

-- private.nfe55_config_proteger()
CREATE OR REPLACE FUNCTION private.nfe55_config_proteger()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if tg_op='INSERT' then
  if current_user in ('authenticated','anon') and (new.nfe_serie<>'1' or new.nfe_ultimo_numero is not null or new.nfe_numeracao_confirmada_em is not null or new.nfe_numeracao_confirmada_por is not null) then raise exception 'Use a configuração exclusiva da numeração NF-e.';end if;
  return new;
 end if;
 if current_user in ('authenticated','anon') and
  row(new.nfe_serie,new.nfe_ultimo_numero,new.nfe_numeracao_confirmada_em,new.nfe_numeracao_confirmada_por)
  is distinct from row(old.nfe_serie,old.nfe_ultimo_numero,old.nfe_numeracao_confirmada_em,old.nfe_numeracao_confirmada_por) then
  raise exception 'Use a configuração exclusiva da numeração NF-e.';
 end if;
 return new;
end;$function$

-- private.nfe55_maior_numero(p_empresa uuid, p_serie text)
CREATE OR REPLACE FUNCTION private.nfe55_maior_numero(p_empresa uuid, p_serie text)
 RETURNS bigint
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 select greatest(
  coalesce((select max(ultimo_numero) from public.contadores_fiscais where empresa_id=p_empresa and tipo_documento='nfe' and case when serie ~ '^[0-9]{1,3}$' then serie::integer end=p_serie::integer),0),
  coalesce((select max(case when numero ~ '^[0-9]{1,9}$' then numero::bigint end) from public.documentos_fiscais where empresa_id=p_empresa and tipo_documento='nfe' and case when serie ~ '^[0-9]{1,3}$' then serie::integer end=p_serie::integer),0),
  coalesce((select max(numero) from public.fiscal_nfe55_emissoes where empresa_id=p_empresa and serie=p_serie),0),
  coalesce((select nfe_ultimo_numero from public.configuracoes_fiscais where empresa_id=p_empresa and nfe_serie=p_serie),0));
$function$

-- private.nfe55_preservar_identidade()
CREATE OR REPLACE FUNCTION private.nfe55_preservar_identidade()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if row(new.id,new.empresa_id,new.venda_id,new.numero,new.serie,new.tp_amb,new.c_nf,new.dh_emissao,new.usuario_id,new.snapshot) is distinct from row(old.id,old.empresa_id,old.venda_id,old.numero,old.serie,old.tp_amb,old.c_nf,old.dh_emissao,old.usuario_id,old.snapshot) then raise exception 'Identidade NF-e é imutável.'; end if;
 if new.revisao is distinct from old.revisao or new.payload is distinct from old.payload then
 if not (coalesce((old.status='reservada' and new.status='processando' and old.payload is null and new.payload is not null and new.revisao is not distinct from old.revisao and old.chave_acesso is null and old.protocolo is null and new.chave_acesso is null and new.protocolo is null and new.payload #>> '{NFe,0,idExternal}' = old.id::text and new.payload #>> '{NFe,0,infNF,ide,nNF}' = old.numero::text and new.payload #>> '{NFe,0,infNF,ide,serie}' = old.serie and new.payload #>> '{NFe,0,infNF,ide,cNF}' = old.c_nf and new.payload #>> '{NFe,0,infNF,ide,tpAmb}' = old.tp_amb),false)
 or coalesce((old.status='rejeitada' and new.status='processando' and old.chave_acesso is null and old.protocolo is null and new.revisao #- '{dest,ie}' = old.revisao #- '{dest,ie}' and new.revisao #>> '{dest,CNPJCPF}' = old.revisao #>> '{dest,CNPJCPF}' and new.payload #- '{NFe,0,infNF,dest,IE}' = old.payload #- '{NFe,0,infNF,dest,IE}' and new.payload #>> '{NFe,0,infNF,dest,IE}' = new.revisao #>> '{dest,ie}'),false)) then raise exception 'Identidade e conferência NF-e são imutáveis.'; end if;
 end if;
 if old.status='autorizada' and (new.status<>'autorizada' or new.chave_acesso is distinct from old.chave_acesso or new.protocolo is distinct from old.protocolo) then raise exception 'Autorização NF-e não pode ser rebaixada ou substituída.'; end if;
 return new;
end;$function$

-- private.nfe55_proteger_operacao()
CREATE OR REPLACE FUNCTION private.nfe55_proteger_operacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
 if new.tipo_documento not in ('nfce','nfe') or new.status in ('cancelada','rejeitada') then return new;end if;
 perform pg_advisory_xact_lock(hashtextextended(new.empresa_id::text||new.venda_id::text,55));
 if exists(select 1 from public.fiscal_nfe55_emissoes where empresa_id=new.empresa_id and venda_id=new.venda_id) then
  raise exception 'Venda reservada para NF-e modelo 55. Consulte o Fiscal; outro documento não será emitido.';
 end if;
 return new;
end;$function$

-- private.normalizar_login(p_valor text)
CREATE OR REPLACE FUNCTION private.normalizar_login(p_valor text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select nullif(lower(btrim(p_valor)), '')
$function$

-- private.notas_entrada_confirmar(p_nota jsonb)
CREATE OR REPLACE FUNCTION private.notas_entrada_confirmar(p_nota jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_empresa   uuid := private.exigir_empresa_ativa();
  v_chave     text;
  v_numero    text;
  v_forn      uuid;
  v_forn_nome text;
  v_fj        jsonb;
  v_cnpj      text;
  v_forma     text;
  v_total     numeric;
  v_nota      uuid;
  v_emissao   date;
  v_txt       text;
  v_itens     jsonb;
  v_it        jsonb;
  v_pid       uuid;
  v_prod      record;
  v_qtd       numeric;
  v_vu        numeric;
  v_vt        numeric;
  v_gtin      text;
  v_un_xml    text;
  v_desc      text;
  v_pv        numeric;
  v_ant       numeric;
  v_nova      numeric;
  v_criados   uuid[] := '{}';
  v_pag       jsonb;
  v_parcelas  jsonb;
  v_pc        jsonb;
  v_soma      numeric := 0;
  v_venc      date;
  v_valor     numeric;
  v_n         integer;
  v_i         integer := 0;
  v_dt_pag    date;
  v_cod_forn  text;
  v_vinculo_conflitante uuid;
  v_recebida numeric;
  v_fator numeric;
  v_qtd_estoque numeric;
  v_custo_estoque numeric;
  v_un_compra text;
  v_un_estoque text;
begin
  if p_nota is null or jsonb_typeof(p_nota) <> 'object' then
    raise exception 'Dados da nota inválidos.';
  end if;

  -- chave de acesso: 44 dígitos, sem duplicidade por empresa
  v_chave := btrim(coalesce(p_nota->>'chave_acesso', ''));
  if v_chave !~ '^[0-9]{44}$' then
    raise exception 'Não foi possível identificar uma chave de acesso válida de 44 dígitos.';
  end if;
  if exists (select 1 from public.notas_entrada n where n.empresa_id = v_empresa and n.chave_acesso = v_chave) then
    raise exception 'Esta Nota Fiscal já foi lançada.';
  end if;

  v_numero := nullif(btrim(coalesce(p_nota->>'numero', '')), '');
  v_total  := coalesce(nullif(p_nota->>'valor_total', '')::numeric, 0);
  if v_total < 0 then raise exception 'Valor total da nota inválido.'; end if;

  v_txt := nullif(p_nota->>'data_emissao', '');
  if v_txt is not null and v_txt ~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}' then
    v_emissao := left(v_txt, 10)::date;     -- data local do emitente (sem deslocar por fuso)
  end if;

  v_forma := coalesce(p_nota->>'forma_pagamento', '');
  if v_forma not in ('a_vista', 'a_prazo') then
    raise exception 'Forma de pagamento da nota inválida.';
  end if;

  v_itens := p_nota->'itens';
  if v_itens is null or jsonb_typeof(v_itens) <> 'array' or jsonb_array_length(v_itens) = 0 then
    raise exception 'A nota não possui itens.';
  end if;
  if jsonb_array_length(v_itens) > 1000 then
    raise exception 'Itens demais na nota (máximo 1000).';
  end if;

  -- pagamento: soma precisa bater com o total (tolerância de 1 centavo)
  v_pag := p_nota->'pagamento';
  if v_pag is null or jsonb_typeof(v_pag) <> 'object' then
    raise exception 'Informe o pagamento da nota.';
  end if;
  if v_forma = 'a_vista' then
    v_soma := coalesce(nullif(v_pag->>'valor', '')::numeric, 0);
  else
    v_parcelas := v_pag->'parcelas';
    if v_parcelas is null or jsonb_typeof(v_parcelas) <> 'array' or jsonb_array_length(v_parcelas) = 0 then
      raise exception 'Informe ao menos uma parcela.';
    end if;
    for v_pc in select value from jsonb_array_elements(v_parcelas) loop
      if nullif(v_pc->>'vencimento', '') is null or coalesce(nullif(v_pc->>'valor', '')::numeric, 0) <= 0 then
        raise exception 'Parcela inválida (vencimento e valor são obrigatórios).';
      end if;
      v_soma := v_soma + (v_pc->>'valor')::numeric;
    end loop;
  end if;
  if abs(v_soma - v_total) > 0.01 then
    raise exception 'O pagamento informado (%) não confere com o valor total da nota (%).', v_soma, v_total;
  end if;

  -- Fornecedor: usa o informado (id, da própria empresa) ou acha/cria pelo CNPJ. NOVO (Etapa
  -- 10): em QUALQUER dos dois casos em que o fornecedor já existia (por id OU por CNPJ),
  -- complementa campos objetivos vazios com o que veio do XML — nunca sobrescreve o que já
  -- estava preenchido (regra 6). Se o item do payload trouxer só {id}, o COALESCE não muda
  -- nada (não há dado novo pra complementar) — inofensivo.
  v_fj := p_nota->'fornecedor';
  if v_fj is null or jsonb_typeof(v_fj) <> 'object' then
    raise exception 'Fornecedor da nota não informado.';
  end if;

  if nullif(v_fj->>'id', '') is not null then
    select f.id, f.razao_social into v_forn, v_forn_nome
      from public.fornecedores f
     where f.id = (v_fj->>'id')::uuid and f.empresa_id = v_empresa;
    if not found then raise exception 'Fornecedor não encontrado.'; end if;

    update public.fornecedores f set
      nome_fantasia         = coalesce(f.nome_fantasia, nullif(btrim(v_fj->>'nome_fantasia'), '')),
      inscricao_estadual    = coalesce(f.inscricao_estadual, nullif(btrim(v_fj->>'inscricao_estadual'), '')),
      telefone              = coalesce(f.telefone, nullif(btrim(v_fj->>'telefone'), '')),
      cep                   = coalesce(f.cep, nullif(btrim(v_fj->>'cep'), '')),
      endereco              = coalesce(f.endereco, nullif(btrim(v_fj->>'endereco'), '')),
      numero                = coalesce(f.numero, nullif(btrim(v_fj->>'numero'), '')),
      complemento           = coalesce(f.complemento, nullif(btrim(v_fj->>'complemento'), '')),
      bairro                = coalesce(f.bairro, nullif(btrim(v_fj->>'bairro'), '')),
      municipio             = coalesce(f.municipio, nullif(btrim(v_fj->>'municipio'), '')),
      uf                    = coalesce(f.uf, nullif(upper(btrim(v_fj->>'uf')), '')),
      codigo_ibge_municipio = coalesce(f.codigo_ibge_municipio, nullif(btrim(v_fj->>'codigo_ibge_municipio'), ''))
    where f.id = v_forn and f.empresa_id = v_empresa;
  else
    v_cnpj := regexp_replace(coalesce(v_fj->>'cnpj', ''), '[^0-9]', '', 'g');
    if length(v_cnpj) not in (11, 14) then
      raise exception 'CNPJ do fornecedor inválido.';
    end if;

    select f.id, f.razao_social into v_forn, v_forn_nome
      from public.fornecedores f where f.empresa_id = v_empresa and f.cnpj = v_cnpj;

    if not found then
      v_forn_nome := btrim(coalesce(v_fj->>'razao_social', ''));
      if v_forn_nome = '' then raise exception 'Informe a razão social do fornecedor.'; end if;

      insert into public.fornecedores (empresa_id, cnpj, razao_social, nome_fantasia, inscricao_estadual, telefone,
                                       cep, endereco, numero, complemento, bairro, municipio, uf, codigo_ibge_municipio)
      values (v_empresa, v_cnpj, v_forn_nome, nullif(btrim(v_fj->>'nome_fantasia'), ''),
              nullif(btrim(v_fj->>'inscricao_estadual'), ''), nullif(btrim(v_fj->>'telefone'), ''),
              nullif(btrim(v_fj->>'cep'), ''), nullif(btrim(v_fj->>'endereco'), ''), nullif(btrim(v_fj->>'numero'), ''),
              nullif(btrim(v_fj->>'complemento'), ''), nullif(btrim(v_fj->>'bairro'), ''),
              nullif(btrim(v_fj->>'municipio'), ''), nullif(upper(btrim(v_fj->>'uf')), ''),
              nullif(btrim(v_fj->>'codigo_ibge_municipio'), ''))
      returning id into v_forn;
    else
      update public.fornecedores f set
        nome_fantasia         = coalesce(f.nome_fantasia, nullif(btrim(v_fj->>'nome_fantasia'), '')),
        inscricao_estadual    = coalesce(f.inscricao_estadual, nullif(btrim(v_fj->>'inscricao_estadual'), '')),
        telefone              = coalesce(f.telefone, nullif(btrim(v_fj->>'telefone'), '')),
        cep                   = coalesce(f.cep, nullif(btrim(v_fj->>'cep'), '')),
        endereco              = coalesce(f.endereco, nullif(btrim(v_fj->>'endereco'), '')),
        numero                = coalesce(f.numero, nullif(btrim(v_fj->>'numero'), '')),
        complemento           = coalesce(f.complemento, nullif(btrim(v_fj->>'complemento'), '')),
        bairro                = coalesce(f.bairro, nullif(btrim(v_fj->>'bairro'), '')),
        municipio             = coalesce(f.municipio, nullif(btrim(v_fj->>'municipio'), '')),
        uf                    = coalesce(f.uf, nullif(upper(btrim(v_fj->>'uf')), '')),
        codigo_ibge_municipio = coalesce(f.codigo_ibge_municipio, nullif(btrim(v_fj->>'codigo_ibge_municipio'), ''))
      where f.id = v_forn and f.empresa_id = v_empresa;
    end if;
  end if;

  -- cabeçalho da nota (a unique (empresa_id, chave_acesso) é a garantia final contra duplicidade)
  insert into public.notas_entrada (empresa_id, fornecedor_id, chave_acesso, numero, serie, data_emissao,
                                    valor_produtos, valor_desconto, valor_frete, valor_outras_despesas, valor_total,
                                    forma_pagamento, status, xml_conteudo, criado_por)
  values (v_empresa, v_forn, v_chave, v_numero, nullif(btrim(coalesce(p_nota->>'serie', '')), ''), v_emissao,
          coalesce(nullif(p_nota->>'valor_produtos', '')::numeric, 0),
          coalesce(nullif(p_nota->>'valor_desconto', '')::numeric, 0),
          coalesce(nullif(p_nota->>'valor_frete', '')::numeric, 0),
          coalesce(nullif(p_nota->>'valor_outras_despesas', '')::numeric, 0),
          v_total, v_forma, 'confirmada', p_nota->>'xml_conteudo', (select auth.uid()))
  returning id into v_nota;

  -- itens: vincula/cria produto e dá entrada no estoque (quantidade decimal, sem arredondar para inteiro)
  for v_it in select value from jsonb_array_elements(v_itens) loop
    v_desc     := btrim(coalesce(v_it->>'descricao', ''));
    v_qtd      := coalesce(nullif(v_it->>'quantidade', '')::numeric, 0);
    v_vu       := coalesce(nullif(v_it->>'valor_unitario', '')::numeric, 0);
    v_vt       := coalesce(nullif(v_it->>'valor_total', '')::numeric, 0);
    v_un_xml   := nullif(btrim(coalesce(v_it->>'unidade_comercial', '')), '');
    v_gtin     := nullif(regexp_replace(coalesce(v_it->>'gtin', ''), '[^0-9]', '', 'g'), '');
    v_cod_forn := nullif(btrim(coalesce(v_it->>'codigo_fornecedor', '')), '');

    if v_desc = '' or v_qtd <= 0 or v_vu < 0 or v_vt < 0 then
      raise exception 'Item da nota inválido (descrição e quantidade maior que zero são obrigatórias).';
    end if;

    -- Quantidade e valores fiscais acima continuam exatamente como no XML.
    v_recebida:=coalesce(nullif(v_it->>'quantidade_recebida','')::numeric,v_qtd);
    v_fator:=coalesce(nullif(v_it->>'fator_conversao','')::numeric,1);
    v_un_compra:=upper(nullif(btrim(coalesce(v_it->>'unidade_compra',v_un_xml)),''));
    v_un_estoque:=upper(nullif(btrim(coalesce(v_it->>'unidade_estoque',v_un_xml)),''));
    IF v_recebida<=0 OR v_recebida>9999999999.9999 OR v_recebida<>round(v_recebida,4)
       OR v_fator<=0 OR v_fator>1000000 OR v_fator<>round(v_fator,6) THEN
      RAISE EXCEPTION 'Quantidade recebida ou fator de conversão inválido.';
    END IF;
    v_qtd_estoque:=v_recebida*v_fator;
    IF v_qtd_estoque<=0 OR v_qtd_estoque>9999999999.9999 OR v_qtd_estoque<>round(v_qtd_estoque,4) THEN
      RAISE EXCEPTION 'Quantidade final de estoque inválida: até quatro casas decimais.';
    END IF;
    IF v_it ? 'quantidade_estoque_entrada' AND (v_it->>'quantidade_estoque_entrada')::numeric IS DISTINCT FROM v_qtd_estoque THEN
      RAISE EXCEPTION 'A prévia de estoque mudou. Confira a quantidade e o fator.';
    END IF;
    v_custo_estoque:=round(v_vt/v_qtd_estoque,4);
    IF v_custo_estoque::text IN ('NaN','Infinity','-Infinity') OR v_custo_estoque<0 OR v_custo_estoque>9999999999.9999 THEN
      RAISE EXCEPTION 'Custo unitário de estoque fora do limite.';
    END IF;
    v_pid := null;

    -- Prioridade 1: produto_id explícito do front, ou GTIN válido e existente (mesma regra de
    -- hoje: se o front marcou "novo" mas o GTIN já existe em outro produto, bloqueia e pede
    -- vínculo manual em vez de decidir sozinho).
    if nullif(v_it->>'produto_id', '') is not null then
      v_pid := (v_it->>'produto_id')::uuid;
    elsif v_gtin is not null then
      select p.id into v_pid from public.produtos p
       where p.empresa_id = v_empresa and nullif(ltrim(p.gtin, '0'), '') = nullif(ltrim(v_gtin, '0'), '');
      if v_pid is not null and not (v_pid = any (v_criados)) then
        raise exception 'Já existe um produto com o código de barras % nesta empresa. Vincule o item "%" a esse produto.', v_gtin, v_desc;
      end if;
    end if;

    -- Prioridade 2 (NOVO): sem produto_id explícito nem GTIN resolvido — tenta o vínculo
    -- produto_fornecedor (fornecedor + código do fornecedor). Seguro porque a unique parcial
    -- em produto_fornecedor garante que esse par nunca aponta para dois produtos.
    if v_pid is null and v_cod_forn is not null then
      select pf.produto_id into v_pid
        from public.produto_fornecedor pf
       where pf.empresa_id = v_empresa and pf.fornecedor_id = v_forn and pf.codigo_produto_fornecedor = v_cod_forn;
    end if;

    if v_pid is null then
      -- Prioridade 3: produto novo. Só dados OBJETIVOS extraídos do XML — NENHUMA tributação de
      -- saída é copiada (cfop/cst_csosn/aliquota_icms/cst_pis/cst_cofins ficam null; revisão
      -- manual posterior, sem coluna de status dedicada nesta etapa). codigo NÃO é definido
      -- aqui — o trigger produtos_gerar_codigo cuida disso automaticamente no INSERT.
      v_pv := coalesce(nullif(v_it->>'preco_venda', '')::numeric, v_custo_estoque);
      if v_pv < 0 then raise exception 'Preço de venda inválido para "%".', v_desc; end if;

      insert into public.produtos (empresa_id, nome, gtin, unidade_comercial, preco_venda, preco_custo,
                                   quantidade_estoque, tipo_fiscal, ncm, cest, origem_mercadoria)
      values (v_empresa, left(v_desc, 200), v_gtin, v_un_estoque, v_pv, v_custo_estoque, 0, 'produto',
              nullif(btrim(v_it->>'ncm'), ''), nullif(btrim(v_it->>'cest'), ''), nullif(btrim(v_it->>'origem_mercadoria'), ''))
      returning id into v_pid;

      v_criados := v_criados || v_pid;
    end if;

    select p.nome, p.quantidade_estoque, p.unidade_comercial into v_prod
      from public.produtos p
     where p.id = v_pid and p.empresa_id = v_empresa
       for update;

    if not found then
      raise exception 'Produto vinculado não encontrado nesta empresa.';
    end if;
    perform private.produto_exigir_ativo(v_empresa, v_pid);   -- [046:notas_entrada]

    -- Unidade do produto existente não é alterada. Conversão exige confirmação explícita.
    v_un_estoque:=coalesce(upper(nullif(btrim(v_prod.unidade_comercial),'')),v_un_estoque);
    IF nullif(btrim(v_it->>'unidade_estoque'),'') IS NOT NULL AND upper(btrim(v_it->>'unidade_estoque')) IS DISTINCT FROM v_un_estoque THEN
      RAISE EXCEPTION 'A unidade de estoque do item "%" não corresponde ao produto vinculado "%". Unidade cadastrada: %. Unidade enviada: %. Reabra a conferência e revise o vínculo e a conversão.',v_desc,v_prod.nome,v_un_estoque,upper(btrim(v_it->>'unidade_estoque'));
    END IF;
    IF v_un_compra IS NULL OR v_un_estoque IS NULL OR length(v_un_compra)>10 OR length(v_un_estoque)>10 THEN
      RAISE EXCEPTION 'Informe unidades de compra e estoque válidas.';
    END IF;
    IF (v_un_compra<>v_un_estoque OR v_fator<>1 OR v_recebida<>v_qtd)
       AND NOT coalesce((v_it->>'conversao_confirmada')::boolean,false) THEN
      RAISE EXCEPTION 'Confira e confirme a conversão de embalagem antes de lançar a entrada.';
    END IF;

    v_ant  := v_prod.quantidade_estoque;
    v_nova := v_ant + v_qtd_estoque;
    
    v_pv := nullif(v_it->>'preco_venda_atualizado', '')::numeric;
    IF v_pv IS NOT NULL THEN
      IF nullif(v_it->>'produto_id', '')::uuid IS DISTINCT FROM v_pid THEN
        RAISE EXCEPTION 'Vincule o produto antes de editar o preço de venda.';
      END IF;
      IF NOT coalesce(private.perm_alguma(ARRAY['produtos','estoque']), false) THEN
        RAISE EXCEPTION 'Sem permissão para editar o preço de venda.' USING ERRCODE = '42501';
      END IF;
      IF v_pv < 0 OR v_pv > 999999999999.99 OR v_pv <> round(v_pv, 2) THEN
        RAISE EXCEPTION 'Preço de venda inválido para "%".', v_desc;
      END IF;
      UPDATE public.produtos
         SET quantidade_estoque = v_nova, preco_custo = v_custo_estoque, preco_venda = v_pv
       WHERE id = v_pid AND empresa_id = v_empresa;
    ELSE
      UPDATE public.produtos
         SET quantidade_estoque = v_nova, preco_custo = v_custo_estoque
       WHERE id = v_pid AND empresa_id = v_empresa;
    END IF;


    -- NOVO (Etapa 10): mantém/atualiza o vínculo produto_fornecedor — preço e data da última
    -- compra sempre atualizados; código/descrição do fornecedor só complementados (nunca
    -- sobrescritos por um valor diferente já gravado).
    
    SELECT pf.produto_id INTO v_vinculo_conflitante
      FROM public.produto_fornecedor pf
     WHERE pf.empresa_id = v_empresa AND pf.fornecedor_id = v_forn
       AND pf.codigo_produto_fornecedor = v_cod_forn AND pf.produto_id <> v_pid;

    IF v_vinculo_conflitante IS DISTINCT FROM nullif(v_it->>'preservar_vinculo_fornecedor_id','')::uuid
       OR (v_vinculo_conflitante IS NOT NULL AND nullif(v_it->>'produto_id','')::uuid IS DISTINCT FROM v_pid) THEN
      RAISE EXCEPTION 'Confira o vínculo do item "%" (código % deste fornecedor) e confirme o produto a usar nesta nota.', v_desc, v_cod_forn;
    END IF;

    insert into public.produto_fornecedor (empresa_id, produto_id, fornecedor_id, codigo_produto_fornecedor,
                                           descricao_fornecedor, ultimo_preco_compra, ultima_compra_em)
    
    values (v_empresa, v_pid, v_forn,
            CASE WHEN v_vinculo_conflitante IS NULL THEN v_cod_forn END,
            CASE WHEN v_vinculo_conflitante IS NULL THEN left(v_desc, 500) END,
            v_vu, coalesce(v_emissao, (now() at time zone 'America/Sao_Paulo')::date))
    on conflict (empresa_id, produto_id, fornecedor_id) do update set
      codigo_produto_fornecedor = coalesce(produto_fornecedor.codigo_produto_fornecedor, excluded.codigo_produto_fornecedor),
      descricao_fornecedor      = coalesce(produto_fornecedor.descricao_fornecedor, excluded.descricao_fornecedor),
      ultimo_preco_compra       = excluded.ultimo_preco_compra,
      ultima_compra_em          = excluded.ultima_compra_em;

    -- histórico da entrada — exatamente as mesmas colunas de hoje, nenhuma nova.
    insert into public.notas_entrada_itens (empresa_id, nota_entrada_id, produto_id, codigo_fornecedor, gtin, descricao,
                                            ncm, cest, cfop, unidade_comercial, quantidade, valor_unitario, valor_total,
                                            origem_mercadoria, cst_csosn, cst_pis, cst_cofins,
                                            quantidade_estoque_anterior, quantidade_estoque_nova,
                                            quantidade_recebida, unidade_compra, fator_conversao, unidade_estoque, quantidade_estoque_entrada, custo_unitario_estoque)
    values (v_empresa, v_nota, v_pid, v_cod_forn, v_gtin, left(v_desc, 500),
            nullif(btrim(v_it->>'ncm'), ''), nullif(btrim(v_it->>'cest'), ''), nullif(btrim(v_it->>'cfop'), ''),
            v_un_xml, v_qtd, v_vu, v_vt,
            nullif(btrim(v_it->>'origem_mercadoria'), ''), nullif(btrim(v_it->>'cst_csosn'), ''),
            nullif(btrim(v_it->>'cst_pis'), ''), nullif(btrim(v_it->>'cst_cofins'), ''),
            v_ant, v_nova, v_recebida, v_un_compra, v_fator, v_un_estoque, v_qtd_estoque, v_custo_estoque);
  end loop;

  -- contas a pagar (despesas ligadas à nota). data = quando o dinheiro sai (vencimento / pagamento).
  if v_forma = 'a_vista' then
    v_dt_pag := coalesce(nullif(v_pag->>'data', '')::date, (now() at time zone 'America/Sao_Paulo')::date);
    insert into public.despesas (empresa_id, descricao, categoria, valor, data, vencimento, status, pago_em, nota_entrada_id)
    values (v_empresa, left('NF ' || coalesce(v_numero, 's/n') || ' — ' || v_forn_nome, 200), 'Compra de mercadorias',
            v_soma, v_dt_pag, v_dt_pag, 'pago', v_dt_pag, v_nota);
  else
    v_n := jsonb_array_length(v_parcelas);
    for v_pc in select value from jsonb_array_elements(v_parcelas) loop
      v_i := v_i + 1;
      v_venc  := (v_pc->>'vencimento')::date;
      v_valor := (v_pc->>'valor')::numeric;
      insert into public.despesas (empresa_id, descricao, categoria, valor, data, vencimento, status, nota_entrada_id)
      values (v_empresa,
              left('NF ' || coalesce(v_numero, 's/n') || ' — ' || v_forn_nome || ' (parcela ' || v_i || '/' || v_n || ')', 200),
              'Compra de mercadorias', v_valor, v_venc, v_venc, 'pendente', v_nota);
    end loop;
  end if;

  return v_nota;
end;
$function$

-- private.pacote_cliente_valida_pet()
CREATE OR REPLACE FUNCTION private.pacote_cliente_valida_pet()
 RETURNS trigger
 LANGUAGE plpgsql
AS $function$
begin
  if new.pet_id is not null then
    if not exists (
      select 1 from public.pets p
       where p.id = new.pet_id
         and p.empresa_id = new.empresa_id
         and p.cliente_id = new.cliente_id
    ) then
      raise exception 'O pet informado não pertence ao cliente/empresa deste pacote.' using errcode = '23514';
    end if;
  end if;
  return new;
end;
$function$

-- private.pdv_comandas_garantir_posicoes(p_empresa_id uuid, p_quantidade integer)
CREATE OR REPLACE FUNCTION private.pdv_comandas_garantir_posicoes(p_empresa_id uuid, p_quantidade integer DEFAULT 10)
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_novas integer;
begin
  if p_empresa_id is null or p_quantidade is null or p_quantidade < 1 or p_quantidade > 999 then
    raise exception 'Parâmetros inválidos para criar posições de comanda (empresa obrigatória; quantidade entre 1 e 999).';
  end if;
  insert into public.pdv_comandas (empresa_id, numero)
  select p_empresa_id, g.n
    from generate_series(1, p_quantidade) as g(n)
  on conflict (empresa_id, numero) do nothing;
  get diagnostics v_novas = row_count;
  return v_novas;
end;
$function$

-- private.pdv_comandas_semear_nova_empresa()
CREATE OR REPLACE FUNCTION private.pdv_comandas_semear_nova_empresa()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  perform private.pdv_comandas_garantir_posicoes(new.id, 10);
  return new;
end;
$function$

-- private.pdv_hoje()
CREATE OR REPLACE FUNCTION private.pdv_hoje()
 RETURNS date
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
  select (now() at time zone 'America/Sao_Paulo')::date;
$function$

-- private.pdv_movel_resumo(p_caixa uuid)
CREATE OR REPLACE FUNCTION private.pdv_movel_resumo(p_caixa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); c public.pdv_movel_caixas; r jsonb;
begin
 select * into c from public.pdv_movel_caixas where id=p_caixa and empresa_id=e;
 if not found or not private.perm('pdv') or (c.aberto_por<>auth.uid() and not private.perm('financeiro')) then raise exception 'Caixa móvel não autorizado' using errcode='42501'; end if;
 select jsonb_build_object('quantidade_vendas',count(*),'total_vendido',coalesce(sum(total),0),'nota_prazo',coalesce(sum(total) filter(where forma_pagamento='Nota a Prazo'),0)) into r from public.vendas where empresa_id=e and pdv_movel_caixa_id=c.id and cancelada_em is null;
 return r||jsonb_build_object('por_forma',(select coalesce(jsonb_agg(to_jsonb(t)),'[]') from (select p.forma_pagamento,sum(p.valor) total from public.vendas_pagamentos p join public.vendas v on v.empresa_id=e and v.id=p.venda_id where p.empresa_id=e and v.pdv_movel_caixa_id=c.id and v.cancelada_em is null group by p.forma_pagamento) t),
 'dinheiro_esperado',c.valor_inicial+(select coalesce(sum(p.valor),0) from public.vendas_pagamentos p join public.vendas v on v.empresa_id=e and v.id=p.venda_id where p.empresa_id=e and v.pdv_movel_caixa_id=c.id and v.cancelada_em is null and p.forma_pagamento='Dinheiro'));
end $function$

-- private.pdv_prazo_proteger_recebimento()
CREATE OR REPLACE FUNCTION private.pdv_prazo_proteger_recebimento()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE
  v_empresa uuid := private.exigir_empresa_ativa(); v_tipo text; v_rec public.contas_receber_recebimentos%rowtype;
  v_caixa public.caixas%rowtype; v_soma numeric;
BEGIN
  IF NEW.empresa_id IS DISTINCT FROM v_empresa OR NOT private.perm('financeiro') THEN
    RAISE EXCEPTION 'Recebimento não autorizado nesta empresa.' USING ERRCODE='42501';
  END IF;
  v_tipo := private.contas_receber_tipo_caixa(NEW.titulo_id,v_empresa);
  SELECT * INTO v_rec FROM public.contas_receber_recebimentos r WHERE r.id=NEW.recebimento_id AND r.empresa_id=v_empresa;
  IF v_rec.id IS NULL OR v_rec.caixa_id IS NULL OR v_tipo IS NULL THEN RAISE EXCEPTION 'Recebimento sem caixa/origem identificável.'; END IF;
  SELECT * INTO v_caixa FROM public.caixas c WHERE c.id=v_rec.caixa_id AND c.empresa_id=v_empresa FOR SHARE;
  IF NOT FOUND OR v_caixa.status<>'aberto' OR v_caixa.tipo_caixa IS DISTINCT FROM v_tipo THEN
    RAISE EXCEPTION 'Abra o Caixa % correto para receber o título.',v_tipo USING ERRCODE='CX001';
  END IF;
  SELECT coalesce(sum(f.valor),0) INTO v_soma FROM public.contas_receber_recebimentos_formas f
    WHERE f.recebimento_id=v_rec.id AND f.empresa_id=v_empresa;
  IF v_soma<>v_rec.valor_total THEN RAISE EXCEPTION 'Formas de pagamento não conferem com o recebimento.'; END IF;
  RETURN NEW;
END;
$function$

-- private.perm(p_modulo text)
CREATE OR REPLACE FUNCTION private.perm(p_modulo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select p.ativo and (p.papel = 'proprietario' or p_modulo = any (p.permissoes))
      from public.perfis p
     where p.id = (select auth.uid())), false);
$function$

-- private.perm_alguma(p_modulos text[])
CREATE OR REPLACE FUNCTION private.perm_alguma(p_modulos text[])
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select coalesce((
    select p.ativo and (p.papel = 'proprietario' or p.permissoes && p_modulos)
      from public.perfis p
     where p.id = (select auth.uid())), false);
$function$

-- private.produto_exigir_ativo(p_empresa uuid, p_produto uuid)
CREATE OR REPLACE FUNCTION private.produto_exigir_ativo(p_empresa uuid, p_produto uuid)
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_nome text;
begin
  select p.nome into v_nome
    from public.produtos p
   where p.id = p_produto and p.empresa_id = p_empresa and p.ativo = false;
  if found then
    raise exception 'O produto "%" está inativo e não pode ser usado em novas vendas ou lançamentos. Reative-o em Produtos para voltar a utilizá-lo.', v_nome;
  end if;
end;
$function$

-- private.produtos_exigir_ativos(p_empresa uuid, p_ids uuid[])
CREATE OR REPLACE FUNCTION private.produtos_exigir_ativos(p_empresa uuid, p_ids uuid[])
 RETURNS void
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare v_nomes text;
begin
  if p_ids is null or cardinality(p_ids) = 0 then return; end if;
  select string_agg('"' || x.nome || '"', ', ' order by x.nome) into v_nomes
    from (select distinct p.nome
            from public.produtos p
           where p.empresa_id = p_empresa and p.id = any (p_ids) and p.ativo = false) x;
  if v_nomes is not null then
    raise exception 'Produto(s) inativo(s): %. Produtos inativos não podem ser usados em novas vendas ou lançamentos. Reative-os em Produtos para voltar a utilizá-los.', v_nomes;
  end if;
end;
$function$

-- private.produtos_gerar_codigo()
CREATE OR REPLACE FUNCTION private.produtos_gerar_codigo()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if new.codigo is null or btrim(new.codigo) = '' then
    new.codigo := private.produtos_reservar_codigo(new.empresa_id);
  end if;
  return new;
end;
$function$

-- private.produtos_proteger_colunas()
CREATE OR REPLACE FUNCTION private.produtos_proteger_colunas()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  if current_user = 'authenticated' and not private.perm('produtos') then
    if (to_jsonb(new) - array['quantidade_estoque', 'estoque_minimo', 'atualizado_em'])
       is distinct from (to_jsonb(old) - array['quantidade_estoque', 'estoque_minimo', 'atualizado_em']) then
      raise exception 'Seu acesso permite alterar apenas o estoque do produto.' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$function$

-- private.produtos_proteger_situacao()
CREATE OR REPLACE FUNCTION private.produtos_proteger_situacao()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
  -- As RPCs são SECURITY DEFINER (current_user = dono): passam. Chamadas diretas do navegador (PostgREST) não.
  if current_user in ('authenticated', 'anon') then
    if tg_op = 'INSERT' then
      new.ativo := true; new.inativado_em := null; new.inativado_por := null; new.inativacao_motivo := null;
      new.reativado_em := null; new.reativado_por := null;
    elsif (new.ativo, new.inativado_em, new.inativado_por, new.inativacao_motivo, new.reativado_em, new.reativado_por)
          is distinct from
          (old.ativo, old.inativado_em, old.inativado_por, old.inativacao_motivo, old.reativado_em, old.reativado_por) then
      raise exception 'A situação do produto só pode ser alterada por "Inativar produto" / "Reativar produto".' using errcode = '42501';
    end if;
  end if;
  return new;
end;
$function$

-- private.produtos_reservar_codigo(p_empresa_id uuid)
CREATE OR REPLACE FUNCTION private.produtos_reservar_codigo(p_empresa_id uuid)
 RETURNS text
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_numero integer;
begin
  if p_empresa_id is null then
    raise exception 'Empresa não informada para gerar código interno de produto.';
  end if;

  insert into public.contadores_produto as c (empresa_id, ultimo_numero)
  values (p_empresa_id, 1)
  on conflict (empresa_id)
  do update set ultimo_numero = c.ultimo_numero + 1
  returning c.ultimo_numero into v_numero;

  return lpad(v_numero::text, 6, '0');
end;
$function$

-- private.proteger_config_fiscal()
CREATE OR REPLACE FUNCTION private.proteger_config_fiscal()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$

begin

  if current_user in ('anon', 'authenticated') then

    if tg_op = 'INSERT' then

      new.nfce_ambiente := 'homologacao';

      new.certificado_status := 'nao_configurado';

      new.certificado_razao_social := null;

      new.certificado_cnpj := null;

      new.certificado_validade := null;

      new.certificado_certificadora := null;

      new.certificado_numero_serie := null;

      new.dadosjah_usuario_criado := false;

      new.emitente_registrado := false;

    else

      new.empresa_id := old.empresa_id;

      new.nfce_ambiente := old.nfce_ambiente;

      new.certificado_status := old.certificado_status;

      new.certificado_razao_social := old.certificado_razao_social;

      new.certificado_cnpj := old.certificado_cnpj;

      new.certificado_validade := old.certificado_validade;

      new.certificado_certificadora := old.certificado_certificadora;

      new.certificado_numero_serie := old.certificado_numero_serie;

      new.dadosjah_usuario_criado := old.dadosjah_usuario_criado;

      new.emitente_registrado := old.emitente_registrado;

    end if;

  end if;

  return new;

end;

$function$

-- private.rotisseria_baixas(p_empresa uuid, p_sessao uuid, p_item uuid)
CREATE OR REPLACE FUNCTION private.rotisseria_baixas(p_empresa uuid, p_sessao uuid, p_item uuid DEFAULT NULL::uuid)
 RETURNS TABLE(produto_id uuid, qtd numeric)
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT x.produto_id,sum(x.qtd) FROM (
 SELECT i.produto_id,i.quantidade qtd FROM private.rotisseria_itens i WHERE i.empresa_id=p_empresa AND i.sessao_id=p_sessao AND NOT i.cancelado AND i.composicao IS NULL AND (p_item IS NULL OR i.id=p_item)
 UNION ALL
 SELECT b.produto_id,i.quantidade*b.quantidade FROM private.rotisseria_itens i CROSS JOIN LATERAL jsonb_to_recordset(coalesce(i.composicao->'baixas','[]')) b(produto_id uuid,quantidade numeric) WHERE i.empresa_id=p_empresa AND i.sessao_id=p_sessao AND NOT i.cancelado AND i.composicao IS NOT NULL AND (p_item IS NULL OR i.id=p_item)
 ) x GROUP BY x.produto_id
$function$

-- private.rotisseria_caixa_resumo(p_caixa caixas)
CREATE OR REPLACE FUNCTION private.rotisseria_caixa_resumo(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH movimentos AS (
 SELECT p.forma,p.valor FROM private.rotisseria_pagamentos p WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id AND p.forma<>'Nota a Prazo'
 UNION ALL
 SELECT vp.forma_pagamento,vp.valor FROM public.vendas_pagamentos vp JOIN public.vendas v ON v.id=vp.venda_id AND v.empresa_id=vp.empresa_id WHERE vp.empresa_id=p_caixa.empresa_id AND vp.caixa_id=p_caixa.id AND v.tipo='rotisseria' AND v.cancelada_em IS NULL AND NOT EXISTS(SELECT 1 FROM private.rotisseria_pagamentos p WHERE p.empresa_id=v.empresa_id AND p.id=vp.id)
 UNION ALL
 SELECT f.forma_pagamento,f.valor FROM public.contas_receber_recebimentos r JOIN public.contas_receber_recebimentos_formas f ON f.empresa_id=r.empresa_id AND f.recebimento_id=r.id WHERE r.empresa_id=p_caixa.empresa_id AND r.caixa_id=p_caixa.id
 ), agrupado AS(SELECT forma,sum(valor) total,count(*) qtd FROM movimentos GROUP BY forma)
 SELECT jsonb_build_object('tipo_caixa','ROTISSERIA','valor_inicial',p_caixa.valor_inicial,'total_recebido',coalesce(sum(total),0),'por_forma',coalesce(jsonb_agg(jsonb_build_object('forma',forma,'total',total,'qtd',qtd)),'[]'),'saldo_dinheiro_esperado',p_caixa.valor_inicial+coalesce(sum(total) FILTER(WHERE forma='Dinheiro'),0),'qtd_operacoes',coalesce(sum(qtd),0),
 'total_a_prazo',(SELECT coalesce(sum(valor),0) FROM private.rotisseria_pagamentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND forma='Nota a Prazo')) FROM agrupado;
$function$

-- private.rotisseria_cardapio_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.rotisseria_cardapio_admin(p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE e uuid:=private.exigir_empresa_ativa();cfg private.rotisseria_cardapio_config;pid uuid:=(p_dados->>'produto_id')::uuid;result jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_configurar') THEN RAISE EXCEPTION 'Sem permissão para configurar o cardápio.' USING errcode='42501';END IF;
 INSERT INTO private.rotisseria_cardapio_config(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
 SELECT * INTO cfg FROM private.rotisseria_cardapio_config WHERE empresa_id=e FOR UPDATE;
 IF p_acao='cardapio_salvar' THEN
  UPDATE private.rotisseria_cardapio_config SET ativo=(p_dados->>'ativo')::boolean WHERE empresa_id=e;
 ELSIF p_acao='cardapio_produto' THEN
  IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=e AND id=pid AND ativo AND tipo_fiscal='produto') THEN RAISE EXCEPTION 'Produto indisponível nesta empresa.';END IF;
  IF coalesce((p_dados->>'disponivel')::boolean,false) THEN
   UPDATE private.rotisseria_cardapio_config SET produtos=ARRAY(SELECT DISTINCT x FROM unnest(produtos||pid) x) WHERE empresa_id=e;
  ELSE UPDATE private.rotisseria_cardapio_config SET produtos=array_remove(produtos,pid) WHERE empresa_id=e;END IF;
 ELSIF p_acao<>'cardapio_dados' THEN RAISE EXCEPTION 'Ação inválida.';END IF;
 SELECT * INTO cfg FROM private.rotisseria_cardapio_config WHERE empresa_id=e;
 result:=jsonb_build_object('ativo',cfg.ativo,'token',cfg.token,'total_disponiveis',cardinality(cfg.produtos),'produtos',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.nome,x.id),'[]') FROM (SELECT p.id,p.nome,p.unidade_comercial,coalesce(f.foto,(SELECT z->>'foto' FROM private.rotisseria_config rc CROSS JOIN LATERAL jsonb_array_elements(rc.produtos) z WHERE rc.empresa_id=e AND z->>'id'=p.id::text LIMIT 1),'') foto,p.id=ANY(cfg.produtos) disponivel,cl.categoria_id FROM public.produtos p LEFT JOIN private.rotisseria_fotos f ON f.empresa_id=e AND f.produto_id=p.id LEFT JOIN private.rotisseria_cardapio_classificacao cl ON cl.empresa_id=e AND cl.produto_id=p.id WHERE p.empresa_id=e AND p.ativo AND p.tipo_fiscal='produto' AND p.nome ILIKE '%'||left(coalesce(p_dados->>'busca',''),100)||'%' ORDER BY p.nome,p.id LIMIT 21 OFFSET greatest(0,coalesce((p_dados->>'pagina')::int,0))*20) x));
 RETURN result||private.rotisseria_cardapio_extras(e,true);
END $function$

-- private.rotisseria_cardapio_extras(p_empresa uuid, p_admin boolean)
CREATE OR REPLACE FUNCTION private.rotisseria_cardapio_extras(p_empresa uuid, p_admin boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 SELECT jsonb_build_object('categorias',coalesce((SELECT jsonb_agg(jsonb_build_object('id',id,'pai',pai,'nome',nome,'ordem',ordem) ORDER BY ordem,nome,id) FROM private.rotisseria_cardapio_categorias WHERE empresa_id=p_empresa),'[]'),'videos',coalesce((SELECT jsonb_agg(jsonb_build_object('slot',x.slot,'url','https://etulhyboogqhyyevpnlo.supabase.co/storage/v1/object/public/rotisseria-cardapio-videos/'||x.path)||CASE WHEN p_admin THEN jsonb_build_object('path',x.path) ELSE '{}'::jsonb END ORDER BY x.slot) FROM private.rotisseria_cardapio_config cfg CROSS JOIN LATERAL(VALUES(1,cfg.video1),(2,cfg.video2)) x(slot,path) WHERE cfg.empresa_id=p_empresa AND nullif(x.path,'') IS NOT NULL),'[]'))
$function$

-- private.rotisseria_cardapio_extras_admin(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.rotisseria_cardapio_extras_admin(p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();cid uuid:=nullif(p_dados->>'id','')::uuid;parent_id uuid:=nullif(p_dados->>'pai','')::uuid;pid uuid:=nullif(p_dados->>'produto_id','')::uuid;slot int:=(p_dados->>'slot')::int;path text:=nullif(p_dados->>'path','');titulo text:=btrim(p_dados->>'nome');
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_configurar') THEN RAISE EXCEPTION 'Sem permissão para configurar o cardápio.' USING errcode='42501';END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria-menu-extras',0));
 INSERT INTO private.rotisseria_cardapio_config(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
 IF p_acao='cardapio_video_salvar' THEN
  IF slot IS NULL OR slot NOT IN (1,2) THEN RAISE EXCEPTION 'Escolha o vídeo 1 ou 2.';END IF;
  IF path IS NOT NULL AND (NOT private.rotisseria_video_autorizado(path) OR path NOT LIKE e::text||'/'||slot||'-%' OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='rotisseria-cardapio-videos' AND name=path)) THEN RAISE EXCEPTION 'Envie um vídeo válido desta empresa antes de salvar.';END IF;
  UPDATE private.rotisseria_cardapio_config SET video1=CASE WHEN slot=1 THEN path ELSE video1 END,video2=CASE WHEN slot=2 THEN path ELSE video2 END WHERE empresa_id=e;
 ELSIF p_acao='cardapio_categoria_salvar' THEN
  IF cid IS NULL OR titulo IS NULL OR length(titulo) NOT BETWEEN 1 AND 80 OR coalesce((p_dados->>'ordem')::int,0) NOT BETWEEN 0 AND 9999 THEN RAISE EXCEPTION 'Informe o nome e a ordem da categoria.';END IF;
  IF EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE id=cid AND empresa_id<>e) THEN RAISE EXCEPTION 'Categoria de outra empresa.' USING errcode='42501';END IF;
  IF parent_id IS NOT NULL AND (parent_id=cid OR NOT EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND id=parent_id AND pai IS NULL) OR EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND pai=cid)) THEN RAISE EXCEPTION 'Selecione uma categoria principal. Não é permitido criar ciclos ou mais de dois níveis.';END IF;
  IF NOT EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND id=cid) AND (SELECT count(*) FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e)>=100 THEN RAISE EXCEPTION 'O limite é 100 categorias e subcategorias.';END IF;
  INSERT INTO private.rotisseria_cardapio_categorias(id,empresa_id,pai,nome,ordem) VALUES(cid,e,parent_id,titulo,coalesce((p_dados->>'ordem')::int,0)) ON CONFLICT(id) DO UPDATE SET pai=excluded.pai,nome=excluded.nome,ordem=excluded.ordem;
 ELSIF p_acao='cardapio_categoria_excluir' THEN
  IF EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND pai=cid) THEN RAISE EXCEPTION 'Remova ou mova as subcategorias antes de excluir a categoria principal.';END IF;
  DELETE FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND id=cid;
 ELSIF p_acao='cardapio_categoria_produto' THEN
  IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=e AND id=pid AND ativo) OR (cid IS NOT NULL AND NOT EXISTS(SELECT 1 FROM private.rotisseria_cardapio_categorias WHERE empresa_id=e AND id=cid)) THEN RAISE EXCEPTION 'Produto ou categoria indisponível nesta empresa.';END IF;
  IF cid IS NULL THEN DELETE FROM private.rotisseria_cardapio_classificacao WHERE empresa_id=e AND produto_id=pid;
  ELSE INSERT INTO private.rotisseria_cardapio_classificacao(empresa_id,produto_id,categoria_id) VALUES(e,pid,cid) ON CONFLICT(empresa_id,produto_id) DO UPDATE SET categoria_id=excluded.categoria_id;END IF;
 ELSE RAISE EXCEPTION 'Ação inválida.';END IF;
 RETURN private.rotisseria_cardapio_extras(e,true);
END $function$

-- private.rotisseria_cardapio_produto(p_empresa uuid, p_produto uuid, p_nivel integer)
CREATE OR REPLACE FUNCTION private.rotisseria_cardapio_produto(p_empresa uuid, p_produto uuid, p_nivel integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE p public.produtos;c private.rotisseria_catalogo;result jsonb;
BEGIN
 IF p_nivel NOT BETWEEN 0 AND 1 THEN RAISE EXCEPTION 'Composição inválida.';END IF;
 SELECT * INTO p FROM public.produtos WHERE empresa_id=p_empresa AND id=p_produto AND ativo AND tipo_fiscal='produto';
 SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=p_empresa AND produto_id=p_produto;
 IF p.id IS NULL OR (c.id IS NOT NULL AND NOT c.ativo) THEN RETURN NULL;END IF;
 result:=jsonb_build_object('id',p.id,'nome',p.nome,'preco',p.preco_venda,'unidade',p.unidade_comercial,'granel',p.venda_granel OR upper(p.unidade_comercial) IN ('KG','K','QUILO'),'tipo',coalesce(c.tipo,'simples'),'versao',c.versao,'modelo',c.modelo,'descricao',c.descricao,
 'foto',coalesce((SELECT f.foto FROM private.rotisseria_fotos f WHERE f.empresa_id=p_empresa AND f.produto_id=p.id),(SELECT x->>'foto' FROM private.rotisseria_config cfg CROSS JOIN LATERAL jsonb_array_elements(cfg.produtos) x WHERE cfg.empresa_id=p_empresa AND x->>'id'=p.id::text LIMIT 1),''));
 IF c.id IS NOT NULL THEN
 result:=result||jsonb_build_object('componentes',(SELECT coalesce(jsonb_agg(jsonb_build_object('produto_id',pp.id,'nome',pp.nome,'descricao',x->>'descricao','grupo',x->>'grupo','composto',CASE WHEN p_nivel=0 AND c.tipo='combo' AND x->>'grupo'='acompanhamento' AND EXISTS(SELECT 1 FROM private.rotisseria_catalogo cc WHERE cc.empresa_id=p_empresa AND cc.produto_id=pp.id AND cc.tipo='composto') THEN private.rotisseria_cardapio_produto(p_empresa,pp.id,1) ELSE NULL END) ORDER BY ord),'[]') FROM jsonb_array_elements(c.componentes) WITH ORDINALITY t(x,ord) JOIN public.produtos pp ON pp.empresa_id=p_empresa AND pp.id=(x->>'produto_id')::uuid),
 'grupos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',g->>'id','nome',g->>'nome','quantidade_escolhas',g->'quantidade_escolhas','opcoes',(SELECT coalesce(jsonb_agg(jsonb_build_object('produto_id',pp.id,'nome',pp.nome,'descricao',x->>'descricao') ORDER BY pos),'[]') FROM jsonb_array_elements(g->'opcoes') WITH ORDINALITY t(x,pos) JOIN public.produtos pp ON pp.empresa_id=p_empresa AND pp.id=(x->>'produto_id')::uuid AND pp.ativo)) ORDER BY ord),'[]') FROM jsonb_array_elements(c.grupos) WITH ORDINALITY t(g,ord)));
 END IF;
 RETURN result;
END $function$

-- private.rotisseria_cardapio_publico(p_acao text, p_token text, p_dados jsonb, p_chave uuid, p_ip text)
CREATE OR REPLACE FUNCTION private.rotisseria_cardapio_publico(p_acao text, p_token text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid, p_ip text DEFAULT ''::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE cfg private.rotisseria_cardapio_config;e uuid;s private.rotisseria_sessoes;env private.rotisseria_cardapio_envios;p public.produtos;c private.rotisseria_catalogo;
 x jsonb;result jsonb;snapshot jsonb;rows jsonb:='[]';q numeric;total numeric:=0;num int;line_no int:=0;lim int;segredo text;nome text:=btrim(coalesce(p_dados->>'nome',''));fone text:=regexp_replace(coalesce(p_dados->>'telefone',''),'[^0-9]','','g');
BEGIN
 IF p_acao NOT IN ('catalogo','confirmar','acompanhar') OR p_acao IS NULL OR p_token !~ '^[a-f0-9]{64}$' OR p_ip !~ '^[a-f0-9]{64}$' OR octet_length(p_dados::text)>55000 THEN RAISE EXCEPTION 'Solicitação inválida.';END IF;
 SELECT cc.* INTO cfg FROM private.rotisseria_cardapio_config cc JOIN public.empresas ee ON ee.id=cc.empresa_id AND ee.status_conta='aprovado' AND NOT ee.bloqueado WHERE cc.token=p_token AND cc.ativo AND EXISTS(SELECT 1 FROM public.empresa_modulos em WHERE em.empresa_id=cc.empresa_id AND em.modulo='rotisseria' AND em.ativo);
 IF cfg.empresa_id IS NULL THEN RAISE EXCEPTION 'Cardápio indisponível.';END IF;e:=cfg.empresa_id;
 IF p_acao='confirmar' THEN
  IF p_chave IS NULL THEN RAISE EXCEPTION 'Chave de envio obrigatória.';END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria-envio:'||p_chave::text,0));
  SELECT * INTO env FROM private.rotisseria_cardapio_envios WHERE empresa_id=e AND chave=p_chave;
  IF env.chave IS NOT NULL THEN
   IF env.solicitacao IS DISTINCT FROM p_dados THEN RAISE EXCEPTION 'Este envio já existe com outros dados. Repita o conteúdo original.';END IF;
   RETURN env.resultado||jsonb_build_object('repetido',true);
  END IF;
 END IF;
 DELETE FROM private.rotisseria_cardapio_limites WHERE empresa_id=e AND bucket<clock_timestamp()-interval '1 day';
 INSERT INTO private.rotisseria_cardapio_limites(empresa_id,ip,bucket,acao,contador) VALUES(e,p_ip,date_trunc('minute',clock_timestamp()),p_acao,1) ON CONFLICT(empresa_id,bucket,ip,acao) DO UPDATE SET contador=rotisseria_cardapio_limites.contador+1 RETURNING contador INTO lim;
 IF lim>(CASE WHEN p_acao='confirmar' THEN 6 ELSE 120 END) THEN RAISE EXCEPTION 'Muitas solicitações. Aguarde um minuto.';END IF;
 IF p_acao='catalogo' THEN
  RETURN jsonb_build_object('nome',(SELECT ee.nome FROM public.empresas ee WHERE ee.id=e),'produtos',(SELECT coalesce(jsonb_agg(x.produto ORDER BY x.nome,x.id),'[]') FROM (SELECT p.id,p.nome,private.rotisseria_cardapio_produto(e,p.id)||jsonb_build_object('categoria',cl.categoria_id) produto FROM public.produtos p LEFT JOIN private.rotisseria_catalogo c ON c.empresa_id=e AND c.produto_id=p.id LEFT JOIN private.rotisseria_cardapio_classificacao cl ON cl.empresa_id=e AND cl.produto_id=p.id WHERE p.empresa_id=e AND p.id=ANY(cfg.produtos) AND p.ativo AND (c.id IS NULL OR c.ativo) AND (nullif(p_dados->>'categoria','') IS NULL OR cl.categoria_id IN (SELECT ct.id FROM private.rotisseria_cardapio_categorias ct WHERE ct.empresa_id=e AND (ct.id=(p_dados->>'categoria')::uuid OR ct.pai=(p_dados->>'categoria')::uuid))) AND p.nome ILIKE '%'||left(coalesce(p_dados->>'busca',''),100)||'%' ORDER BY p.nome,p.id LIMIT 13 OFFSET greatest(0,coalesce((p_dados->>'pagina')::int,0))*12) x))||private.rotisseria_cardapio_extras(e,false);
 ELSIF p_acao='acompanhar' THEN
  SELECT * INTO env FROM private.rotisseria_cardapio_envios WHERE empresa_id=e AND chave=p_chave AND resultado->>'segredo'=p_dados->>'segredo';
  IF env.chave IS NULL OR length(coalesce(p_dados->>'segredo',''))<>64 THEN RAISE EXCEPTION 'Pedido não encontrado.';END IF;
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=env.sessao_id;
  RETURN jsonb_build_object('numero',s.numero,'estado',s.estado,'total',(private.rotisseria_saldo(s.id,e)->>'total')::numeric,'saldo',(private.rotisseria_saldo(s.id,e)->>'saldo')::numeric);
 END IF;
 IF length(nome) NOT BETWEEN 2 AND 100 OR length(fone) NOT BETWEEN 10 AND 13 OR length(coalesce(p_dados->>'observacao',''))>500 OR jsonb_typeof(p_dados->'itens') IS DISTINCT FROM 'array' OR jsonb_array_length(p_dados->'itens') NOT BETWEEN 1 AND 30 THEN RAISE EXCEPTION 'Informe nome, telefone e de 1 a 30 itens.';END IF;
 IF coalesce(p_dados->>'modalidade','retirada') NOT IN ('retirada','entrega') THEN RAISE EXCEPTION 'Escolha retirada ou entrega.';END IF;
 IF length(coalesce(p_dados->>'endereco',''))>500 OR (p_dados->>'modalidade'='entrega' AND length(btrim(coalesce(p_dados->>'endereco',''))) NOT BETWEEN 5 AND 500) THEN RAISE EXCEPTION 'Informe o endereço completo para entrega, até 500 caracteres.';END IF;
 -- Validate all quantities, prices and recipes before allocating the sequential order.
 FOR x IN SELECT value FROM jsonb_array_elements(p_dados->'itens') LOOP
  line_no:=line_no+1;q:=(x->>'quantidade')::numeric;
  SELECT * INTO p FROM public.produtos WHERE empresa_id=e AND id=(x->>'produto_id')::uuid AND id=ANY(cfg.produtos) AND ativo AND tipo_fiscal='produto' FOR SHARE;
  IF p.id IS NULL OR q IS NULL OR q<=0 OR q>100 OR q<>round(q,4) OR (x->>'preco')::numeric IS DISTINCT FROM p.preco_venda THEN RAISE EXCEPTION 'Produto, quantidade ou preço mudou. Revise o cardápio antes de enviar.';END IF;
  IF NOT(p.venda_granel OR upper(p.unidade_comercial) IN ('KG','K','QUILO')) AND q<>trunc(q) THEN RAISE EXCEPTION 'Informe uma quantidade inteira para %.',p.nome;END IF;
  SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=e AND produto_id=p.id;
  snapshot:=NULL;
  IF c.id IS NOT NULL THEN
   IF c.tipo='combo' AND q<>1 THEN RAISE EXCEPTION 'Inclua cada combo separadamente.';END IF;
   snapshot:=private.rotisseria_resolver_catalogo(e,p.id,(x->>'catalogo_versao')::int,coalesce(x->'escolhas','[]'),coalesce(x->'acompanhamentos','[]'));
  ELSE
   IF coalesce(x->'escolhas','[]')<>'[]'::jsonb OR coalesce(x->'acompanhamentos','[]')<>'[]'::jsonb THEN RAISE EXCEPTION 'Escolhas inválidas para este produto.';END IF;
  END IF;
  rows:=rows||jsonb_build_array(jsonb_build_object('produto_id',p.id,'nome',p.nome,'unidade',p.unidade_comercial,'quantidade',q,'preco',p.preco_venda,'composicao',snapshot));
  total:=total+round(q*p.preco_venda,2);
 END LOOP;
 IF (p_dados->>'total')::numeric IS DISTINCT FROM total OR total<=0 THEN RAISE EXCEPTION 'O total mudou. Revise seu pedido.';END IF;
 UPDATE private.rotisseria_cardapio_config SET ultimo_pedido=ultimo_pedido+1 WHERE empresa_id=e RETURNING ultimo_pedido INTO num;
 INSERT INTO private.rotisseria_sessoes(empresa_id,numero,origem,solicitante) VALUES(e,num,'cardapio',jsonb_build_object('nome',nome,'telefone',fone,'observacao',coalesce(p_dados->>'observacao',''),'modalidade',coalesce(p_dados->>'modalidade','retirada'),'endereco',CASE WHEN p_dados->>'modalidade'='entrega' THEN btrim(p_dados->>'endereco') ELSE '' END)) RETURNING * INTO s;
 line_no:=0;
 FOR x IN SELECT value FROM jsonb_array_elements(rows) LOOP
  line_no:=line_no+1;
  INSERT INTO private.rotisseria_itens(empresa_id,sessao_id,produto_id,nome,unidade,quantidade,preco,chave,origem_publica,composicao)
  VALUES(e,s.id,(x->>'produto_id')::uuid,x->>'nome',coalesce(x->>'unidade','UN'),(x->>'quantidade')::numeric,(x->>'preco')::numeric,md5(p_chave::text||':'||line_no::text)::uuid,true,nullif(x->'composicao','null'::jsonb));
 END LOOP;
 segredo:=replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-','');result:=jsonb_build_object('numero',num,'segredo',segredo,'total',total,'estado','aberta');
 INSERT INTO private.rotisseria_cardapio_envios(empresa_id,chave,sessao_id,solicitacao,resultado) VALUES(e,p_chave,s.id,p_dados,result);
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN result;
END $function$

-- private.rotisseria_catalogo_rpc(p_acao text, p_dados jsonb)
CREATE OR REPLACE FUNCTION private.rotisseria_catalogo_rpc(p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();u uuid:=auth.uid();c private.rotisseria_catalogo;prod public.produtos;r record;g record;
 cid uuid:=nullif(p_dados->>'id','')::uuid;pid uuid:=nullif(p_dados->>'produto_id','')::uuid;titulo text:=btrim(coalesce(p_dados->>'nome',''));
 tipo text:=p_dados->>'tipo';modelo text:=coalesce(p_dados->>'modelo','fixo');descr text:=coalesce(p_dados->>'descricao','');comp jsonb:=coalesce(p_dados->'componentes','[]');grupos jsonb:=coalesce(p_dados->'grupos','[]');
 result jsonb;foto text;pagina int:=greatest(0,coalesce((p_dados->>'pagina')::int,0));inativos boolean:=coalesce((p_dados->>'inativos')::boolean,false);novo boolean;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') THEN RAISE EXCEPTION 'Módulo Rotisseria indisponível.' USING errcode='42501';END IF;
 IF p_acao IN ('catalogo_listar','catalogo_obter','catalogo_salvar','catalogo_ativar','foto_listar','foto_salvar') AND NOT private.perm('rotisseria_configurar') THEN RAISE EXCEPTION 'Sem permissão para configurar produtos da Rotisseria.' USING errcode='42501';END IF;
 IF p_acao IN ('catalogo_listar','foto_listar','catalogo_base') THEN
  RETURN jsonb_build_object('pagina',pagina,'itens',(SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.nome,x.id),'[]') FROM (
    SELECT p.id,p.nome,p.preco_venda,p.unidade_comercial,p.venda_granel,p.ativo,c.id catalogo_id,c.tipo tipo_item,c.modelo,c.descricao,c.versao,c.ativo catalogo_ativo,
    coalesce(f.foto,(SELECT q->>'foto' FROM private.rotisseria_config cfg CROSS JOIN LATERAL jsonb_array_elements(cfg.produtos) q WHERE cfg.empresa_id=e AND q->>'id'=p.id::text LIMIT 1),'') foto
    FROM public.produtos p LEFT JOIN private.rotisseria_catalogo c ON c.empresa_id=p.empresa_id AND c.produto_id=p.id LEFT JOIN private.rotisseria_fotos f ON f.empresa_id=p.empresa_id AND f.produto_id=p.id
    WHERE p.empresa_id=e AND (p.ativo OR inativos) AND (coalesce(p_dados->>'busca','')='' OR p.nome ILIKE '%'||left(p_dados->>'busca',100)||'%')
    AND CASE WHEN p_acao='catalogo_listar' THEN c.id IS NOT NULL AND (p_dados->>'tipo' IS NULL OR c.tipo=p_dados->>'tipo') AND (c.ativo OR inativos)
      WHEN p_acao='catalogo_base' THEN (c.id IS NULL OR (coalesce((p_dados->>'incluir_compostos')::boolean,false) AND c.tipo='composto' AND c.ativo)) AND p.tipo_fiscal='produto' AND (c.id IS NOT NULL OR NOT EXISTS(SELECT 1 FROM public.bar_produtos b WHERE b.empresa_id=e AND b.produto_id=p.id AND b.tipo='composto'))
      ELSE (c.id IS NULL OR c.ativo OR inativos) END
    ORDER BY p.nome,p.id LIMIT 21 OFFSET pagina*20
  ) x));
 ELSIF p_acao IN ('catalogo_obter','catalogo_venda') THEN
  SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=e AND (id=cid OR (cid IS NULL AND produto_id=pid));
  IF c.id IS NULL OR (p_acao='catalogo_venda' AND NOT c.ativo) THEN RAISE EXCEPTION 'Cadastro não encontrado ou indisponível nesta empresa.';END IF;
  SELECT * INTO prod FROM public.produtos WHERE empresa_id=e AND id=c.produto_id;
  RETURN to_jsonb(c)||jsonb_build_object('nome',prod.nome,'preco_venda',prod.preco_venda,'unidade_comercial',prod.unidade_comercial,
 'componentes',(SELECT coalesce(jsonb_agg(x||jsonb_build_object('nome',p.nome,'unidade',p.unidade_comercial,'ativo',p.ativo,'composto',CASE WHEN c.tipo='combo' AND x->>'grupo'='acompanhamento' AND EXISTS(SELECT 1 FROM private.rotisseria_catalogo cc WHERE cc.empresa_id=e AND cc.produto_id=p.id AND cc.tipo='composto') THEN private.rotisseria_catalogo_rpc(p_acao,jsonb_build_object('produto_id',p.id)) ELSE NULL END) ORDER BY ord),'[]') FROM jsonb_array_elements(c.componentes) WITH ORDINALITY t(x,ord) JOIN public.produtos p ON p.empresa_id=e AND p.id=(x->>'produto_id')::uuid),
 'grupos',(SELECT coalesce(jsonb_agg(g||jsonb_build_object('opcoes',(SELECT coalesce(jsonb_agg(x||jsonb_build_object('nome',p.nome,'unidade',p.unidade_comercial,'ativo',p.ativo) ORDER BY pos),'[]') FROM jsonb_array_elements(g->'opcoes') WITH ORDINALITY t(x,pos) JOIN public.produtos p ON p.empresa_id=e AND p.id=(x->>'produto_id')::uuid)) ORDER BY ord),'[]') FROM jsonb_array_elements(c.grupos) WITH ORDINALITY t(g,ord)));
 ELSIF p_acao='foto_salvar' THEN
  foto:=coalesce(p_dados->>'foto','');IF length(foto)>100000 OR (foto<>'' AND foto NOT LIKE 'data:image/jpeg;base64,%') THEN RAISE EXCEPTION 'Foto inválida.';END IF;
  IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=e AND id=pid AND ativo) THEN RAISE EXCEPTION 'Produto não encontrado nesta empresa.';END IF;
  INSERT INTO private.rotisseria_fotos(empresa_id,produto_id,foto) VALUES(e,pid,foto) ON CONFLICT(empresa_id,produto_id) DO UPDATE SET foto=excluded.foto;
  INSERT INTO private.rotisseria_config(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;
  UPDATE private.rotisseria_config SET produtos=(SELECT coalesce(jsonb_agg(CASE WHEN x->>'id'=pid::text THEN jsonb_set(x,'{foto}',to_jsonb(foto)) ELSE x END ORDER BY ord),'[]') FROM jsonb_array_elements(produtos) WITH ORDINALITY t(x,ord)),atualizado_em=clock_timestamp() WHERE empresa_id=e;
 ELSIF p_acao IN ('catalogo_salvar','catalogo_ativar') THEN
  IF cid IS NULL THEN RAISE EXCEPTION 'Identificação do cadastro obrigatória.';END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria-catalogo',0));
  SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=e AND id=cid FOR UPDATE;novo:=c.id IS NULL;
  IF EXISTS(SELECT 1 FROM private.rotisseria_catalogo WHERE id=cid AND empresa_id<>e) THEN RAISE EXCEPTION 'Cadastro de outra empresa.' USING errcode='42501';END IF;
  IF p_acao='catalogo_ativar' THEN
   IF novo THEN RAISE EXCEPTION 'Cadastro não encontrado.';END IF;
   UPDATE private.rotisseria_catalogo SET ativo=(p_dados->>'ativo')::boolean,versao=versao+1,atualizado_em=clock_timestamp() WHERE empresa_id=e AND id=cid;
  ELSE
   IF NOT novo AND c.ultima_solicitacao=p_dados THEN RETURN jsonb_build_object('id',c.id,'produto_id',c.produto_id,'versao',c.versao);END IF;
   IF NOT novo AND (p_dados->>'versao')::int IS DISTINCT FROM c.versao THEN RAISE EXCEPTION 'Este cadastro mudou. Reabra antes de salvar.';END IF;
   IF tipo IS NULL OR tipo NOT IN ('combo','composto') OR modelo NOT IN ('fixo','escolhas') OR (tipo='combo' AND modelo<>'fixo') OR length(descr)>3000 THEN RAISE EXCEPTION 'Tipo, modelo ou descrição inválidos.';END IF;
   IF NOT novo AND (c.produto_id IS DISTINCT FROM pid OR c.tipo<>tipo) THEN RAISE EXCEPTION 'O produto-base e o tipo não podem ser trocados na edição.';END IF;
   IF pid IS NULL THEN
    IF NOT novo OR length(titulo) NOT BETWEEN 1 AND 150 OR (p_dados->>'preco')::numeric IS NULL OR (p_dados->>'preco')::numeric<0 OR (p_dados->>'preco')::numeric>99999999.99 THEN RAISE EXCEPTION 'Informe o título e um preço de venda válido.';END IF;
    pid:=gen_random_uuid();
    INSERT INTO public.produtos(id,empresa_id,nome,preco_venda,unidade_comercial,quantidade_estoque,tipo_fiscal) VALUES(pid,e,titulo,round((p_dados->>'preco')::numeric,2),'UN',0,'produto');
   END IF;
   SELECT * INTO prod FROM public.produtos WHERE empresa_id=e AND id=pid AND ativo AND tipo_fiscal='produto';
   IF prod.id IS NULL OR (tipo='combo' AND (upper(coalesce(prod.unidade_comercial,'UN')) NOT IN ('UN','UND','UNID','UNIDADE') OR prod.venda_granel)) THEN RAISE EXCEPTION 'Escolha um título ativo vendido por unidade.';END IF;
   IF EXISTS(SELECT 1 FROM private.rotisseria_catalogo WHERE empresa_id=e AND produto_id=pid AND id<>cid) THEN RAISE EXCEPTION 'Este produto já possui cadastro na Rotisseria. Use Editar.';END IF;
   IF novo AND (EXISTS(SELECT 1 FROM private.rotisseria_catalogo z CROSS JOIN LATERAL jsonb_array_elements(z.componentes) x WHERE z.empresa_id=e AND x->>'produto_id'=pid::text) OR EXISTS(SELECT 1 FROM private.rotisseria_catalogo z CROSS JOIN LATERAL jsonb_array_elements(z.grupos) g CROSS JOIN LATERAL jsonb_array_elements(g->'opcoes') x WHERE z.empresa_id=e AND x->>'produto_id'=pid::text)) THEN RAISE EXCEPTION 'Este produto é componente de outro cadastro; escolha outro título.';END IF;
   IF jsonb_typeof(comp)<>'array' OR jsonb_typeof(grupos)<>'array' THEN RAISE EXCEPTION 'Composição inválida.';END IF;
   IF modelo='fixo' THEN
    IF jsonb_array_length(comp) NOT BETWEEN 1 AND 100 OR jsonb_array_length(grupos)<>0 THEN RAISE EXCEPTION 'Informe de 1 a 100 componentes e nenhum grupo.';END IF;
    IF tipo='combo' AND ((SELECT count(*) FROM jsonb_array_elements(comp) x WHERE x->>'grupo'='principal') NOT BETWEEN 1 AND 10 OR (SELECT count(*) FROM jsonb_array_elements(comp) x WHERE x->>'grupo'='acompanhamento')>10 OR EXISTS(SELECT 1 FROM jsonb_array_elements(comp) x WHERE coalesce(x->>'grupo','') NOT IN ('principal','acompanhamento'))) THEN RAISE EXCEPTION 'O combo permite de 1 a 10 produtos principais e até 10 acompanhamentos.';END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(comp) x GROUP BY x->>'produto_id',coalesce(x->>'grupo','componente') HAVING count(*)>1) THEN RAISE EXCEPTION 'Produto repetido no mesmo grupo. Ajuste seu consumo para estoque.';END IF;
    FOR r IN SELECT * FROM jsonb_to_recordset(comp) x(produto_id uuid,quantidade numeric,descricao text,baixar_estoque boolean,grupo text) LOOP
     PERFORM private.rotisseria_validar_componente(e,pid,r.produto_id,r.quantidade,tipo='combo' AND r.grupo='acompanhamento');IF length(coalesce(r.descricao,''))>500 THEN RAISE EXCEPTION 'Descrição do componente muito longa.';END IF;
    END LOOP;
   ELSE
    IF jsonb_array_length(grupos) NOT BETWEEN 1 AND 20 OR jsonb_array_length(comp)<>0 THEN RAISE EXCEPTION 'Informe de 1 a 20 grupos e nenhum componente fixo.';END IF;
    IF EXISTS(SELECT 1 FROM jsonb_array_elements(grupos) g GROUP BY g->>'id' HAVING count(*)>1) THEN RAISE EXCEPTION 'Grupo repetido.';END IF;
    FOR g IN SELECT * FROM jsonb_to_recordset(grupos) x(id uuid,nome text,quantidade_escolhas integer,opcoes jsonb) LOOP
     IF g.opcoes IS NULL OR g.id IS NULL OR length(btrim(coalesce(g.nome,''))) NOT BETWEEN 1 AND 100 OR jsonb_typeof(g.opcoes)<>'array' OR jsonb_array_length(g.opcoes) NOT BETWEEN 1 AND 100 OR g.quantidade_escolhas IS NULL OR g.quantidade_escolhas NOT BETWEEN 1 AND jsonb_array_length(g.opcoes) THEN RAISE EXCEPTION 'Grupo inválido: informe nome, opções e quantidade de escolhas.';END IF;
     IF EXISTS(SELECT 1 FROM jsonb_array_elements(g.opcoes) x GROUP BY x->>'produto_id' HAVING count(*)>1) THEN RAISE EXCEPTION 'Opção repetida no grupo.';END IF;
     FOR r IN SELECT * FROM jsonb_to_recordset(g.opcoes) x(produto_id uuid,quantidade numeric,descricao text) LOOP
      PERFORM private.rotisseria_validar_componente(e,pid,r.produto_id,r.quantidade);IF length(coalesce(r.descricao,''))>500 THEN RAISE EXCEPTION 'Descrição da opção muito longa.';END IF;
     END LOOP;
    END LOOP;
   END IF;
   INSERT INTO private.rotisseria_catalogo(id,empresa_id,produto_id,tipo,modelo,descricao,componentes,grupos,ultima_solicitacao,criado_por)
   VALUES(cid,e,pid,tipo,modelo,descr,comp,grupos,p_dados,u) ON CONFLICT(id) DO UPDATE SET modelo=excluded.modelo,descricao=excluded.descricao,componentes=excluded.componentes,grupos=excluded.grupos,versao=rotisseria_catalogo.versao+1,ultima_solicitacao=excluded.ultima_solicitacao,atualizado_em=clock_timestamp();
  END IF;
  result:=jsonb_build_object('id',cid,'produto_id',coalesce(pid,c.produto_id));
  INSERT INTO private.rotisseria_config(empresa_id) VALUES(e) ON CONFLICT DO NOTHING;UPDATE private.rotisseria_config SET atualizado_em=clock_timestamp() WHERE empresa_id=e;
 ELSE RAISE EXCEPTION 'Ação de catálogo inválida.';END IF;
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN coalesce(result,'{}');
END $function$

-- private.rotisseria_consolidar(p_sessao uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.rotisseria_consolidar(p_sessao uuid, p_empresa uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();u uuid:=auth.uid();s private.rotisseria_sessoes;c public.caixas;last_pay private.rotisseria_pagamentos;
 saldo jsonb;v_resultado jsonb;consumo numeric;cliente uuid;cpf text;forma text;valor numeric;venc date;vid uuid;n bigint;titulo uuid;r record;
BEGIN
 IF e<>p_empresa OR NOT private.empresa_tem_modulo('rotisseria') THEN RAISE EXCEPTION 'Empresa inválida.' USING errcode='42501'; END IF;
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=p_sessao FOR UPDATE;
 IF s.estado='concluida' THEN RETURN s.pagamento_resultado; END IF;
 saldo:=private.rotisseria_saldo(s.id,e);
 IF s.id IS NULL OR s.estado<>'aberta' OR (saldo->>'saldo')::numeric<>0 OR (saldo->>'total')::numeric<=0 OR NOT s.estoque_baixado THEN RAISE EXCEPTION 'A comanda ainda não está quitada.'; END IF;
 SELECT * INTO last_pay FROM private.rotisseria_pagamentos WHERE empresa_id=e AND sessao_id=s.id ORDER BY (solicitacao->>'versao')::bigint DESC,criado_em DESC,id DESC LIMIT 1;
 IF last_pay.id IS NULL THEN RAISE EXCEPTION 'Comanda sem recebimentos.'; END IF;
 SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND id=last_pay.caixa_id;
 consumo:=(saldo->>'total')::numeric;cliente:=s.cliente_id;cpf:=s.cpf_nota;forma:=last_pay.forma;valor:=last_pay.valor;venc:=nullif(last_pay.solicitacao->>'vencimento','')::date;
 IF (saldo->>'total_pago')::numeric+(saldo->>'total_a_prazo')::numeric<>consumo THEN RAISE EXCEPTION 'Consumo e pagamentos divergentes.'; END IF;
 v_resultado:=jsonb_build_object('finalizada',true,'total',consumo,'total_pago',(saldo->>'total_pago')::numeric,'saldo',0);
  INSERT INTO public.contadores_venda AS cv(empresa_id,ultimo_numero) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET ultimo_numero=cv.ultimo_numero+1 RETURNING ultimo_numero INTO n;
  -- Operational ledger retains each receipt's actual shift. The core sale can span shifts.
  INSERT INTO public.vendas(empresa_id,numero_venda,cliente_id,forma_pagamento,total,tipo,criado_por,cpf_nota)
  VALUES(e,n,cliente,CASE WHEN (SELECT count(DISTINCT x.forma) FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id)>1 THEN 'dividido' ELSE forma END,consumo,'rotisseria',u,cpf) RETURNING id INTO vid;
  INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) SELECT e,vid,produto_id,quantidade,preco FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND NOT cancelado ORDER BY criado_em,id;
  INSERT INTO public.vendas_pagamentos(id,empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,criado_em)
  SELECT x.id,e,vid,x.forma,x.valor,row_number() OVER(ORDER BY x.criado_em,x.id),x.criado_por,x.criado_em FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id AND forma<>'Nota a Prazo';
  FOR r IN SELECT x.id,x.metadados FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id AND forma<>'Nota a Prazo' LOOP PERFORM private.taxas_registrar('pdv',r.id,r.metadados); END LOOP;
  IF forma='Nota a Prazo' THEN
   INSERT INTO public.contas_receber(empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por) VALUES(e,cliente,vid,'nota_prazo',valor,valor,venc,u) RETURNING id INTO titulo;
  END IF;
  v_resultado:=v_resultado||jsonb_build_object('finalizada',true,'venda_id',vid,'numero_venda',n,'titulo_id',titulo,'valor_a_receber',CASE WHEN forma='Nota a Prazo' THEN valor ELSE 0 END);
  UPDATE private.rotisseria_sessoes SET estado='concluida',finalizado_em=now(),venda_id=vid,caixa_id=c.id,pagamento_resultado=v_resultado WHERE empresa_id=e AND id=s.id;

 RETURN v_resultado;
END $function$

-- private.rotisseria_item_impressao(p_item private.rotisseria_itens)
CREATE OR REPLACE FUNCTION private.rotisseria_item_impressao(p_item private.rotisseria_itens)
 RETURNS SETOF jsonb
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
DECLARE x jsonb;y jsonb;line text;combo boolean:=coalesce(p_item.composicao->>'tipo'='combo',false);current_group text:='';position int;
BEGIN
 IF p_item.composicao IS NULL THEN
  RETURN NEXT jsonb_build_object('nome',p_item.nome||' ('||p_item.unidade||')','quantidade',trim_scale(p_item.quantidade),'preco_unitario',p_item.preco,'subtotal',p_item.subtotal);RETURN;
 END IF;
 RETURN NEXT jsonb_strip_nulls(jsonb_build_object('nome',p_item.nome,'quantidade',CASE WHEN combo THEN NULL ELSE trim_scale(p_item.quantidade) END,'preco_unitario',CASE WHEN combo THEN NULL ELSE p_item.preco END,'subtotal',p_item.subtotal));
 line:=coalesce(p_item.composicao->>'descricao','');
 IF line<>'' THEN FOR position IN 0..((length(line)-1)/180) LOOP RETURN NEXT jsonb_build_object('nome',substring(line FROM position*180+1 FOR 180),'descritivo',true);END LOOP;END IF;
 IF combo THEN
  FOR x IN SELECT value FROM jsonb_array_elements(p_item.composicao->'inclusoes') WITH ORDINALITY t(value,n) ORDER BY CASE WHEN value->>'grupo'='principal' THEN 0 ELSE 1 END,n LOOP
   IF x->>'grupo' IS DISTINCT FROM current_group THEN current_group:=x->>'grupo';RETURN NEXT jsonb_build_object('nome',CASE WHEN current_group='principal' THEN 'Produtos:' ELSE 'Acompanhamentos:' END,'descritivo',true);END IF;
   line:=(x->>'nome')||coalesce(' — '||nullif(x->>'descricao',''),'');
   FOR position IN 0..((length(line)-1)/180) LOOP RETURN NEXT jsonb_build_object('nome','  '||substring(line FROM position*180+1 FOR 180),'descritivo',true);END LOOP;
   FOR y IN SELECT value FROM jsonb_array_elements(coalesce(x->'escolhidos','[]')) LOOP
    line:=(y->>'nome')||coalesce(' — '||nullif(y->>'descricao',''),'');
    FOR position IN 0..((length(line)-1)/180) LOOP RETURN NEXT jsonb_build_object('nome','    > '||substring(line FROM position*180+1 FOR 180),'descritivo',true);END LOOP;
   END LOOP;
  END LOOP;
 ELSE
  FOR x IN SELECT value FROM jsonb_array_elements(p_item.composicao->'itens') LOOP
   line:=coalesce(x->>'grupo','Componente')||': '||(x->>'nome')||coalesce(' — '||nullif(x->>'descricao',''),'');
   FOR position IN 0..((length(line)-1)/180) LOOP RETURN NEXT jsonb_build_object('nome','  '||substring(line FROM position*180+1 FOR 180),'descritivo',true);END LOOP;
  END LOOP;
 END IF;
END $function$

-- private.rotisseria_lancar_catalogo(p_dados jsonb)
CREATE OR REPLACE FUNCTION private.rotisseria_lancar_catalogo(p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();u uuid:=auth.uid();s private.rotisseria_sessoes;c private.rotisseria_catalogo;p public.produtos;i private.rotisseria_itens;r record;g record;
 v_quantidade numeric:=(p_dados->>'quantidade')::numeric;key1 uuid:=(p_dados->>'chave')::uuid;pid uuid:=(p_dados->>'produto_id')::uuid;escolhas jsonb:=coalesce(p_dados->'escolhas','[]');
 itens jsonb:='[]';baixas jsonb;line jsonb;entry jsonb;nome text;unidade text;ativos boolean;baixar boolean;permitido boolean;snapshot jsonb;itemid uuid;saldo_estoque numeric;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') OR NOT private.perm('rotisseria_lancar') THEN RAISE EXCEPTION 'Sem permissão para lançar na Rotisseria.' USING errcode='42501';END IF;
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid FOR UPDATE;
 IF s.id IS NULL OR s.estado<>'aberta' THEN RAISE EXCEPTION 'Comanda inexistente ou encerrada.';END IF;
 SELECT * INTO i FROM private.rotisseria_itens WHERE empresa_id=e AND chave=key1;
 IF i.id IS NOT NULL THEN
  IF i.sessao_id<>s.id OR i.solicitacao_especial IS DISTINCT FROM p_dados THEN RAISE EXCEPTION 'Chave de lançamento já usada com outros dados.';END IF;
  RETURN jsonb_build_object('item_id',i.id,'repetido',true);
 END IF;
 IF key1 IS NULL OR v_quantidade IS NULL OR v_quantidade<=0 OR v_quantidade>999999999 OR v_quantidade<>round(v_quantidade,4) THEN RAISE EXCEPTION 'Informe uma quantidade positiva com até quatro casas decimais.';END IF;
 SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=e AND produto_id=pid FOR SHARE;
 IF c.id IS NULL OR NOT c.ativo THEN RAISE EXCEPTION 'Combo ou composto indisponível.';END IF;
 IF (p_dados->>'catalogo_versao')::int IS DISTINCT FROM c.versao THEN RAISE EXCEPTION 'A composição mudou. Abra o produto novamente antes de lançar.';END IF;
 SELECT * INTO p FROM public.produtos WHERE empresa_id=e AND id=pid AND ativo FOR SHARE;
 IF p.id IS NULL OR (p_dados->>'preco')::numeric IS DISTINCT FROM p.preco_venda THEN RAISE EXCEPTION 'O produto ou preço mudou. Pesquise novamente.';END IF;
 IF NOT(p.venda_granel OR upper(coalesce(p.unidade_comercial,'')) IN ('KG','K','QUILO')) AND v_quantidade<>trunc(v_quantidade) THEN RAISE EXCEPTION 'Este título é vendido por unidade. Informe quantidade inteira.';END IF;
 IF c.tipo='combo' AND v_quantidade<>1 THEN RAISE EXCEPTION 'Confirme um combo por lançamento.';END IF;
 snapshot:=private.rotisseria_resolver_catalogo(e,pid,(p_dados->>'catalogo_versao')::int,escolhas,coalesce(p_dados->'acompanhamentos','[]'));
 baixas:=snapshot->'baixas';
 IF s.estoque_baixado THEN
  SELECT coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false) INTO permitido;
  FOR r IN SELECT * FROM jsonb_to_recordset(baixas) x(produto_id uuid,quantidade numeric) ORDER BY produto_id LOOP
   SELECT quantidade_estoque,produtos.nome INTO saldo_estoque,nome FROM public.produtos WHERE empresa_id=e AND id=r.produto_id FOR UPDATE;
   IF NOT permitido AND saldo_estoque<r.quantidade*v_quantidade THEN RAISE EXCEPTION 'Estoque insuficiente de %.',nome;END IF;
   UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-r.quantidade*v_quantidade WHERE empresa_id=e AND id=r.produto_id;
  END LOOP;
 END IF;
 INSERT INTO private.rotisseria_itens(empresa_id,sessao_id,produto_id,nome,unidade,quantidade,preco,chave,criado_por,composicao,solicitacao_especial)
 VALUES(e,s.id,pid,p.nome,coalesce(p.unidade_comercial,'UN'),v_quantidade,p.preco_venda,key1,u,snapshot,p_dados) RETURNING id INTO itemid;
 UPDATE private.rotisseria_sessoes SET versao=versao+1 WHERE empresa_id=e AND id=s.id;
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN jsonb_build_object('item_id',itemid);
END $function$

-- private.rotisseria_receber(p_dados jsonb, p_dispositivo uuid)
CREATE OR REPLACE FUNCTION private.rotisseria_receber(p_dados jsonb, p_dispositivo uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();u uuid:=auth.uid();s private.rotisseria_sessoes;c public.caixas;p private.rotisseria_pagamentos;
 prod public.produtos;r record;consumo numeric;recebido numeric;restante numeric;credito numeric;entregue numeric;valor numeric;troco numeric:=0;
 forma text:=p_dados->>'forma';v_chave uuid;solicitacao jsonb:=p_dados-'chave';cliente uuid:=nullif(p_dados->>'cliente_id','')::uuid;
 cpf text:=nullif(regexp_replace(coalesce(p_dados->>'cpf',''),'[^0-9]','','g'),'');venc date:=nullif(p_dados->>'vencimento','')::date;
 saldo jsonb;v_resultado jsonb;permitido boolean;vid uuid;n bigint;titulo uuid;pid uuid;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') OR NOT private.perm('rotisseria_caixa') OR NOT EXISTS(SELECT 1 FROM private.rotisseria_dispositivo d WHERE empresa_id=e AND token=p_dispositivo AND usuario_id=u) THEN RAISE EXCEPTION 'Recebimento disponível somente no caixa da Rotisseria.' USING errcode='42501'; END IF;
 SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND tipo_caixa='ROTISSERIA' AND status='aberto' FOR SHARE;
 IF c.id IS NULL THEN RAISE EXCEPTION 'Abra o caixa da Rotisseria antes de receber.'; END IF;
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid FOR UPDATE;
 IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.'; END IF;
 v_chave:=coalesce(nullif(p_dados->>'chave','')::uuid,md5(s.id::text||coalesce(p_dados->>'versao','')||solicitacao::text)::uuid);
 SELECT * INTO p FROM private.rotisseria_pagamentos WHERE empresa_id=e AND rotisseria_pagamentos.chave=v_chave;
 IF p.id IS NOT NULL THEN
  IF p.sessao_id<>s.id OR p.solicitacao<>solicitacao THEN RAISE EXCEPTION 'Chave de recebimento já usada com outros dados.'; END IF;
  IF s.estado='concluida' THEN RETURN s.pagamento_resultado||jsonb_build_object('repetido',true,'finalizada',true,'troco',p.troco); END IF;
  RETURN p.resultado||private.rotisseria_saldo(s.id,e)||jsonb_build_object('repetido',true);
 END IF;
 IF s.estado='concluida' THEN RETURN s.pagamento_resultado||jsonb_build_object('ja_recebida',true,'finalizada',true); END IF;
 IF s.estado<>'aberta' OR (p_dados->>'versao')::bigint IS DISTINCT FROM s.versao THEN RAISE EXCEPTION 'A comanda mudou. Confira os itens e o saldo antes de receber.'; END IF;
 saldo:=private.rotisseria_saldo(s.id,e);consumo:=(saldo->>'total')::numeric;recebido:=(saldo->>'total_pago')::numeric;restante:=(saldo->>'saldo')::numeric;
 IF restante<=0 OR consumo<=0 THEN RAISE EXCEPTION 'A comanda não tem saldo para receber.'; END IF;
 IF forma IS NULL OR forma NOT IN ('Dinheiro','Pix','Cartão de Débito','Cartão de Crédito','Outros','Nota a Prazo') THEN RAISE EXCEPTION 'Escolha uma forma de pagamento.'; END IF;
 entregue:=round((p_dados->>'valor')::numeric,2);
 IF entregue IS NULL OR entregue<=0 OR entregue>99999999999.99 THEN RAISE EXCEPTION 'Informe um valor recebido válido.'; END IF;
 IF forma<>'Dinheiro' AND entregue>restante THEN RAISE EXCEPTION 'O valor supera o saldo da comanda.'; END IF;
 valor:=least(entregue,restante);troco:=entregue-valor;
 IF cliente IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.clientes WHERE empresa_id=e AND id=cliente) THEN RAISE EXCEPTION 'Cliente não encontrado nesta empresa.'; END IF;
 IF cpf IS NOT NULL AND NOT private.cpf_valido(cpf) THEN RAISE EXCEPTION 'CPF inválido.'; END IF;
 IF s.cliente_id IS NOT NULL AND cliente IS NOT NULL AND s.cliente_id<>cliente THEN RAISE EXCEPTION 'Mantenha o mesmo cliente dos recebimentos anteriores.'; END IF;
 cliente:=coalesce(cliente,s.cliente_id);cpf:=coalesce(cpf,s.cpf_nota);
 IF forma='Nota a Prazo' THEN
  IF cliente IS NULL OR venc IS NULL OR venc<(now() AT TIME ZONE 'America/Sao_Paulo')::date OR valor<>restante THEN RAISE EXCEPTION 'Nota a prazo exige cliente, vencimento válido e todo o saldo restante.'; END IF;
 END IF;
 -- Reserve stock once on the first payment. New items after that are deducted on launch.
 IF NOT s.estoque_baixado THEN
  SELECT coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false) INTO permitido;
  PERFORM private.produtos_exigir_ativos(e,(SELECT array_agg(produto_id) FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND NOT cancelado));
  FOR r IN SELECT * FROM private.rotisseria_baixas(e,s.id) ORDER BY produto_id LOOP
   SELECT * INTO prod FROM public.produtos WHERE empresa_id=e AND id=r.produto_id FOR UPDATE;
   IF NOT prod.ativo THEN RAISE EXCEPTION 'Produto inativo: %.',prod.nome; END IF;
   IF NOT permitido AND prod.quantidade_estoque<r.qtd THEN RAISE EXCEPTION 'Estoque insuficiente de %: disponível %, necessário %.',prod.nome,prod.quantidade_estoque,r.qtd; END IF;
   UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-r.qtd WHERE empresa_id=e AND id=r.produto_id;
  END LOOP;
 END IF;
 INSERT INTO private.rotisseria_pagamentos(empresa_id,sessao_id,caixa_id,chave,solicitacao,forma,valor,entregue,troco,metadados,criado_por)
 VALUES(e,s.id,c.id,v_chave,solicitacao,forma,valor,entregue,troco,coalesce(p_dados->'metadados','{}'),u) RETURNING id INTO pid;
 UPDATE private.rotisseria_sessoes SET estoque_baixado=true,cliente_id=cliente,cpf_nota=cpf,versao=versao+1 WHERE empresa_id=e AND id=s.id;
 v_resultado:=jsonb_build_object('finalizada',false,'total',consumo,'total_pago',recebido+CASE WHEN forma='Nota a Prazo' THEN 0 ELSE valor END,'saldo',restante-valor,'troco',troco,'pagamento_id',pid);
 IF valor=restante THEN
  v_resultado:=v_resultado||private.rotisseria_consolidar(s.id,e);
  UPDATE private.rotisseria_sessoes SET pagamento_resultado=v_resultado WHERE empresa_id=e AND id=s.id;
 END IF;
 UPDATE private.rotisseria_pagamentos SET resultado=v_resultado WHERE id=pid AND empresa_id=e;
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN v_resultado;
END $function$

-- private.rotisseria_resolver_catalogo(p_empresa uuid, p_produto uuid, p_versao integer, p_escolhas jsonb, p_acompanhamentos jsonb, p_nivel integer)
CREATE OR REPLACE FUNCTION private.rotisseria_resolver_catalogo(p_empresa uuid, p_produto uuid, p_versao integer, p_escolhas jsonb, p_acompanhamentos jsonb, p_nivel integer DEFAULT 0)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE c private.rotisseria_catalogo;g record;entry jsonb;line jsonb;child jsonb;choice jsonb;child_def private.rotisseria_catalogo;
 itens jsonb:='[]';baixas jsonb;nome text;unidade text;baixar boolean;expected int:=0;inclusoes jsonb:='[]';
BEGIN
 IF p_nivel NOT BETWEEN 0 AND 1 THEN RAISE EXCEPTION 'Composição aninhada inválida.';END IF;
 SELECT * INTO c FROM private.rotisseria_catalogo WHERE empresa_id=p_empresa AND produto_id=p_produto FOR SHARE;
 IF c.id IS NULL OR NOT c.ativo OR NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=p_empresa AND id=p_produto AND ativo) THEN RAISE EXCEPTION 'Combo ou composto indisponível.';END IF;
 IF p_versao IS DISTINCT FROM c.versao THEN RAISE EXCEPTION 'A composição mudou. Abra o produto novamente antes de lançar.';END IF;
 IF p_nivel=1 AND c.tipo<>'composto' THEN RAISE EXCEPTION 'Somente um produto composto pode ser acompanhamento.';END IF;
 IF p_escolhas IS NULL OR p_acompanhamentos IS NULL OR jsonb_typeof(p_escolhas)<>'array' OR jsonb_typeof(p_acompanhamentos)<>'array' OR jsonb_array_length(p_escolhas)>2000 OR jsonb_array_length(p_acompanhamentos)>10 THEN RAISE EXCEPTION 'Escolhas inválidas.';END IF;
 IF c.modelo='fixo' THEN
  IF jsonb_array_length(p_escolhas)<>0 THEN RAISE EXCEPTION 'Todos os produtos deste cadastro entram automaticamente.';END IF;
  FOR entry IN SELECT value FROM jsonb_array_elements(c.componentes) LOOP
   SELECT produtos.nome,coalesce(unidade_comercial,'UN') INTO nome,unidade FROM public.produtos WHERE empresa_id=p_empresa AND id=(entry->>'produto_id')::uuid;
   SELECT * INTO child_def FROM private.rotisseria_catalogo WHERE empresa_id=p_empresa AND produto_id=(entry->>'produto_id')::uuid;
   IF c.tipo='combo' AND entry->>'grupo'='acompanhamento' AND child_def.tipo='composto' THEN
    expected:=expected+1;
    IF p_nivel<>0 OR (SELECT count(*) FROM jsonb_array_elements(p_acompanhamentos) x WHERE x->>'produto_id'=entry->>'produto_id')<>1 THEN RAISE EXCEPTION 'Preencha o acompanhamento composto %.',nome;END IF;
    SELECT value INTO choice FROM jsonb_array_elements(p_acompanhamentos) x WHERE x->>'produto_id'=entry->>'produto_id';
    child:=private.rotisseria_resolver_catalogo(p_empresa,child_def.produto_id,(choice->>'catalogo_versao')::int,coalesce(choice->'escolhas','[]'),'[]',p_nivel+1);
    inclusoes:=inclusoes||jsonb_build_array(jsonb_build_object('nome',nome,'descricao',coalesce(entry->>'descricao',''),'grupo','acompanhamento','escolhidos',child->'itens'));
    FOR line IN SELECT value FROM jsonb_array_elements(child->'itens') LOOP
     itens:=itens||jsonb_build_array(line||jsonb_build_object('quantidade',round((line->>'quantidade')::numeric*(entry->>'quantidade')::numeric,4),'acompanhamento',nome,'acompanhamento_id',child_def.produto_id,'acompanhamento_versao',child_def.versao));
    END LOOP;
   ELSE
    PERFORM private.rotisseria_validar_componente(p_empresa,p_produto,(entry->>'produto_id')::uuid,(entry->>'quantidade')::numeric);
    inclusoes:=inclusoes||jsonb_build_array(jsonb_build_object('nome',nome,'descricao',coalesce(entry->>'descricao',''),'grupo',coalesce(entry->>'grupo','componente')));
    baixar:=c.tipo='combo' OR coalesce((entry->>'baixar_estoque')::boolean,true);
    itens:=itens||jsonb_build_array(jsonb_build_object('produto_id',entry->>'produto_id','nome',nome,'unidade',unidade,'descricao',coalesce(entry->>'descricao',''),'grupo',coalesce(entry->>'grupo','componente'),'quantidade',(entry->>'quantidade')::numeric,'baixar_estoque',baixar));
   END IF;
  END LOOP;
 ELSE
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(p_escolhas) x WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(c.grupos) gg WHERE gg->>'id'=x->>'grupo_id')) THEN RAISE EXCEPTION 'Grupo de escolhas inválido.';END IF;
  FOR g IN SELECT * FROM jsonb_to_recordset(c.grupos) x(id uuid,nome text,quantidade_escolhas integer,opcoes jsonb) LOOP
   IF (SELECT count(*) FROM jsonb_array_elements(p_escolhas) x WHERE x->>'grupo_id'=g.id::text)<>g.quantidade_escolhas THEN RAISE EXCEPTION 'Preencha % escolha(s) do grupo %.',g.quantidade_escolhas,g.nome;END IF;
   FOR entry IN SELECT value FROM jsonb_array_elements(p_escolhas) x WHERE x->>'grupo_id'=g.id::text LOOP
    SELECT value INTO line FROM jsonb_array_elements(g.opcoes) x WHERE x->>'produto_id'=entry->>'produto_id';
    IF line IS NULL THEN RAISE EXCEPTION 'Produto não pertence ao grupo de escolhas.';END IF;
    PERFORM private.rotisseria_validar_componente(p_empresa,p_produto,(line->>'produto_id')::uuid,(line->>'quantidade')::numeric);
    SELECT produtos.nome,coalesce(unidade_comercial,'UN') INTO nome,unidade FROM public.produtos WHERE empresa_id=p_empresa AND id=(line->>'produto_id')::uuid;
    itens:=itens||jsonb_build_array(jsonb_build_object('produto_id',line->>'produto_id','nome',nome,'unidade',unidade,'descricao',coalesce(line->>'descricao',''),'grupo',g.nome,'quantidade',(line->>'quantidade')::numeric,'baixar_estoque',true));
   END LOOP;
  END LOOP;
 END IF;
 IF jsonb_array_length(p_acompanhamentos)<>expected THEN RAISE EXCEPTION 'Acompanhamentos informados não correspondem ao combo.';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(itens) x WHERE (x->>'quantidade')::numeric<=0) THEN RAISE EXCEPTION 'Consumo muito pequeno: use pelo menos 0,0001 da unidade cadastrada.';END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('produto_id',z.pid,'quantidade',z.qtd) ORDER BY z.pid),'[]') INTO baixas FROM (SELECT (x->>'produto_id')::uuid pid,sum((x->>'quantidade')::numeric) qtd FROM jsonb_array_elements(itens) x WHERE (x->>'baixar_estoque')::boolean GROUP BY x->>'produto_id') z;
 RETURN jsonb_build_object('catalogo_id',c.id,'versao',c.versao,'tipo',c.tipo,'descricao',c.descricao,'itens',itens,'inclusoes',inclusoes,'baixas',baixas);
END $function$

-- private.rotisseria_rpc(p_acao text, p_dados jsonb, p_chave uuid)
CREATE OR REPLACE FUNCTION private.rotisseria_rpc(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
#variable_conflict use_column
DECLARE
 e uuid:=private.exigir_empresa_ativa(); u uuid:=auth.uid(); cfg private.rotisseria_config; s private.rotisseria_sessoes;
 c public.caixas; prod public.produtos; it private.rotisseria_itens; r record; result jsonb; arr jsonb; n bigint; vid uuid; pid uuid;
 qtd numeric; total numeric; pago numeric; troco numeric:=0; forma text; cpf text; disponivel numeric; permitido boolean; dispositivo boolean; expected bigint; catalogo boolean;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') THEN RAISE EXCEPTION 'Módulo Rotisseria não liberado para este usuário e empresa.' USING errcode='42501'; END IF;
 IF p_acao IN ('cardapio_video_salvar','cardapio_categoria_salvar','cardapio_categoria_excluir','cardapio_categoria_produto') THEN RETURN private.rotisseria_cardapio_extras_admin(p_acao,p_dados);END IF;
 IF p_acao IN ('cardapio_dados','cardapio_salvar','cardapio_produto') THEN RETURN private.rotisseria_cardapio_admin(p_acao,p_dados);END IF;
 IF p_acao IN ('catalogo_listar','catalogo_obter','catalogo_venda','catalogo_base','catalogo_salvar','catalogo_ativar','foto_listar','foto_salvar') THEN RETURN private.rotisseria_catalogo_rpc(p_acao,p_dados);END IF;
 IF p_acao='lancar' AND EXISTS(SELECT 1 FROM private.rotisseria_catalogo WHERE empresa_id=e AND produto_id=(p_dados->>'produto_id')::uuid) THEN RETURN private.rotisseria_lancar_catalogo(p_dados);END IF;
 IF p_acao IN ('config_salvar','abrir_comanda') THEN PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria-config',0)); END IF;
 SELECT * INTO cfg FROM private.rotisseria_config WHERE empresa_id=e;
 IF NOT FOUND THEN cfg.quantidade:=5;cfg.destaques:=10;cfg.produtos:='[]'; END IF;
 SELECT EXISTS(SELECT 1 FROM private.rotisseria_dispositivo d WHERE d.empresa_id=e AND d.token=p_chave AND d.usuario_id=u) INTO dispositivo;
 IF p_acao='contexto' THEN
  catalogo:=nullif(p_dados->>'config_em','')::timestamptz IS DISTINCT FROM cfg.atualizado_em OR cfg.atualizado_em IS NULL;
  SELECT coalesce(jsonb_agg(jsonb_build_object('numero',g.numero,'id',s.id,'versao',s.versao,'criado_em',s.criado_em,'total',coalesce(x.total,0),'itens',coalesce(x.itens,0),'saldo',greatest(0,coalesce(x.total,0)-coalesce(pay.valor,0))) ORDER BY g.numero),'[]') INTO arr
  FROM generate_series(1,cfg.quantidade) g(numero) LEFT JOIN private.rotisseria_sessoes s ON s.empresa_id=e AND s.numero=g.numero AND s.estado='aberta' AND s.origem='comanda'
  LEFT JOIN LATERAL(SELECT sum(i.subtotal) total,count(*) itens FROM private.rotisseria_itens i WHERE i.empresa_id=e AND i.sessao_id=s.id AND NOT i.cancelado) x ON true
  LEFT JOIN LATERAL(SELECT sum(p.valor) valor FROM private.rotisseria_pagamentos p WHERE p.empresa_id=e AND p.sessao_id=s.id) pay ON true;
  arr:=arr||(SELECT coalesce(jsonb_agg(jsonb_build_object('numero',ds.numero,'id',ds.id,'origem','cardapio','solicitante',ds.solicitante,'versao',ds.versao,'criado_em',ds.criado_em,'total',(saldo->>'total')::numeric,'saldo',(saldo->>'saldo')::numeric,'itens',(SELECT count(*) FROM private.rotisseria_itens di WHERE di.empresa_id=e AND di.sessao_id=ds.id AND NOT di.cancelado)) ORDER BY ds.numero),'[]') FROM private.rotisseria_sessoes ds CROSS JOIN LATERAL private.rotisseria_saldo(ds.id,e) saldo WHERE ds.empresa_id=e AND ds.estado='aberta' AND ds.origem='cardapio');
  SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND tipo_caixa='ROTISSERIA' AND status='aberto';
  RETURN jsonb_build_object('empresa_id',e,'config',CASE WHEN catalogo THEN to_jsonb(cfg) ELSE to_jsonb(cfg)-'produtos' END,'comandas',arr,'caixa',CASE WHEN c.id IS NOT NULL THEN private.caixa_json(c) ELSE NULL END,'dispositivo_caixa',dispositivo,
   'permissoes',jsonb_build_object('lancar',private.perm('rotisseria_lancar'),'caixa',private.perm('rotisseria_caixa'),'configurar',private.perm('rotisseria_configurar')),
   'destaques',CASE WHEN catalogo THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'codigo',p.codigo,'gtin',p.gtin,'preco_venda',p.preco_venda,'unidade_comercial',p.unidade_comercial,'venda_granel',p.venda_granel,'foto',coalesce(f.foto,x->>'foto'),'tipo_item',c.tipo,'catalogo_id',c.id,'modelo',c.modelo,'catalogo_versao',c.versao) ORDER BY ord),'[]') FROM jsonb_array_elements(cfg.produtos) WITH ORDINALITY t(x,ord) JOIN public.produtos p ON p.id=(x->>'id')::uuid AND p.empresa_id=e AND p.ativo LEFT JOIN private.rotisseria_catalogo c ON c.empresa_id=e AND c.produto_id=p.id LEFT JOIN private.rotisseria_fotos f ON f.empresa_id=e AND f.produto_id=p.id WHERE ord<=cfg.destaques AND (c.id IS NULL OR c.ativo)) ELSE NULL END);
 ELSIF p_acao='buscar' THEN
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT p.id,p.nome,p.codigo,p.gtin,p.unidade_comercial,p.venda_granel,p.preco_venda,p.quantidade_estoque,c.id catalogo_id,c.tipo tipo_item,c.modelo,c.versao catalogo_versao,coalesce(f.foto,'') foto FROM public.produtos p LEFT JOIN private.rotisseria_catalogo c ON c.empresa_id=p.empresa_id AND c.produto_id=p.id LEFT JOIN private.rotisseria_fotos f ON f.empresa_id=p.empresa_id AND f.produto_id=p.id WHERE p.empresa_id=e AND p.ativo AND (c.id IS NULL OR c.ativo) AND (p.nome ILIKE '%'||left(coalesce(p_dados->>'busca',''),100)||'%' OR p.codigo ILIKE '%'||left(p_dados->>'busca',100)||'%' OR p.gtin=p_dados->>'busca') ORDER BY p.nome,p.id LIMIT 40) x);
 ELSIF p_acao='clientes' THEN
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(x)),'[]') FROM (SELECT id,nome FROM public.clientes WHERE empresa_id=e AND nome ILIKE '%'||left(coalesce(p_dados->>'busca',''),100)||'%' ORDER BY nome,id LIMIT 30) x);
 ELSIF p_acao='config_dados' THEN
  IF NOT private.perm('rotisseria_configurar') THEN RAISE EXCEPTION 'Sem permissão para configurar.' USING errcode='42501'; END IF;
  RETURN jsonb_build_object('config',to_jsonb(cfg),'impressoras',(SELECT coalesce(jsonb_agg(to_jsonb(p)),'[]') FROM public.impressoras p WHERE empresa_id=e AND ativa));
 ELSIF p_acao='config_salvar' THEN
  IF NOT private.perm('rotisseria_configurar') THEN RAISE EXCEPTION 'Sem permissão para configurar.' USING errcode='42501'; END IF;
  IF (p_dados->>'quantidade')::int NOT BETWEEN 1 AND 50 OR (p_dados->>'destaques')::int NOT BETWEEN 0 AND 20 OR p_dados->>'quantidade' IS NULL OR p_dados->>'destaques' IS NULL THEN RAISE EXCEPTION 'Informe de 1 a 50 comandas e de 0 a 20 destaques.'; END IF;
  IF EXISTS(SELECT 1 FROM private.rotisseria_sessoes WHERE empresa_id=e AND origem='comanda' AND estado='aberta' AND numero>(p_dados->>'quantidade')::int) THEN RAISE EXCEPTION 'Finalize as comandas abertas antes de reduzir a quantidade.'; END IF;
  arr:=coalesce(p_dados->'produtos','[]');
  IF jsonb_typeof(arr)<>'array' OR jsonb_array_length(arr)>20 OR octet_length(arr::text)>2000000 THEN RAISE EXCEPTION 'Configuração de fotos inválida.'; END IF;
  IF EXISTS(SELECT 1 FROM jsonb_array_elements(arr) x WHERE NOT EXISTS(SELECT 1 FROM public.produtos p WHERE p.id=(x->>'id')::uuid AND p.empresa_id=e AND p.ativo) OR (coalesce(x->>'foto','')<>'' AND (x->>'foto' NOT LIKE 'data:image/jpeg;base64,%' OR length(x->>'foto')>100000))) THEN RAISE EXCEPTION 'Produto ou foto inválido.'; END IF;
  INSERT INTO private.rotisseria_fotos(empresa_id,produto_id,foto) SELECT e,(x->>'id')::uuid,coalesce(x->>'foto','') FROM jsonb_array_elements(arr) x ON CONFLICT(empresa_id,produto_id) DO UPDATE SET foto=excluded.foto;
  IF (SELECT count(*)<>count(DISTINCT x->>'id') FROM jsonb_array_elements(arr) x) THEN RAISE EXCEPTION 'Produto repetido nos destaques.'; END IF;
  IF nullif(p_dados->>'impressora_id','') IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.impressoras WHERE empresa_id=e AND ativa AND id=(p_dados->>'impressora_id')::uuid) THEN RAISE EXCEPTION 'Impressora de outra empresa ou inexistente.'; END IF;
  INSERT INTO private.rotisseria_config(empresa_id,quantidade,destaques,produtos,impressora_id) VALUES(e,(p_dados->>'quantidade')::int,(p_dados->>'destaques')::int,arr,nullif(p_dados->>'impressora_id','')::uuid)
  ON CONFLICT(empresa_id) DO UPDATE SET quantidade=excluded.quantidade,destaques=excluded.destaques,produtos=excluded.produtos,impressora_id=excluded.impressora_id,atualizado_em=now();
 ELSIF p_acao='caixa_vincular' THEN
  IF NOT private.perm('rotisseria_caixa') OR p_chave IS NULL THEN RAISE EXCEPTION 'Sem permissão para definir dispositivo de caixa.' USING errcode='42501'; END IF;
  INSERT INTO private.rotisseria_dispositivo(empresa_id,token,usuario_id,nome) VALUES(e,p_chave,u,left(coalesce(nullif(btrim(p_dados->>'nome'),''),'Caixa Rotisseria'),80)) ON CONFLICT(empresa_id) DO UPDATE SET token=excluded.token,usuario_id=excluded.usuario_id,nome=excluded.nome,atualizado_em=now();
 ELSIF p_acao IN ('caixa_abrir','caixa_fechar','receber','fiscal') THEN
  IF NOT dispositivo OR NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Recebimentos e caixa são exclusivos do dispositivo definido como Caixa da Rotisseria.' USING errcode='42501'; END IF;
  IF p_acao='caixa_abrir' THEN RETURN public.caixa_abrir('ROTISSERIA',(p_dados->>'valor')::numeric); END IF;
  IF p_acao='caixa_fechar' THEN
   SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND id=(p_dados->>'id')::uuid AND tipo_caixa='ROTISSERIA';
   IF c.id IS NULL THEN RAISE EXCEPTION 'Caixa da Rotisseria não encontrado.'; END IF;
   RETURN public.caixa_fechar(c.id);
  END IF;
  IF p_acao='fiscal' THEN
   IF NOT EXISTS(SELECT 1 FROM private.rotisseria_sessoes WHERE empresa_id=e AND venda_id=(p_dados->>'venda_id')::uuid AND estado='concluida') THEN RAISE EXCEPTION 'Venda da Rotisseria não encontrada.'; END IF;
   IF NOT private.perm('fiscal') AND NOT private.perm('pdv') THEN RAISE EXCEPTION 'Libere a permissão Fiscal ao operador para emitir NFC-e.' USING errcode='42501'; END IF;
   RETURN (SELECT coalesce(jsonb_agg(to_jsonb(d)),'[]') FROM public.fiscal_emitir_nota((p_dados->>'venda_id')::uuid) d);
  END IF;
  RETURN private.rotisseria_receber(p_dados,p_chave);
 ELSIF p_acao='abrir_comanda' THEN
  IF NOT private.perm('rotisseria_lancar') THEN RAISE EXCEPTION 'Sem permissão para abrir comanda.' USING errcode='42501'; END IF;
  n:=(p_dados->>'numero')::int;
  IF n IS NULL OR n NOT BETWEEN 1 AND cfg.quantidade THEN RAISE EXCEPTION 'Número de comanda inválido.'; END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria:'||n::text,0));
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND numero=n AND origem='comanda' AND estado='aberta';
  IF s.id IS NULL THEN INSERT INTO private.rotisseria_sessoes(empresa_id,numero,criado_por) VALUES(e,n,u) RETURNING * INTO s; END IF;
  result:=to_jsonb(s);
 ELSIF p_acao IN ('lancar','cancelar_item','fechar_vazia') THEN
  IF NOT private.perm('rotisseria_lancar') THEN RAISE EXCEPTION 'Sem permissão para lançar na comanda.' USING errcode='42501'; END IF;
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid FOR UPDATE;
  IF s.id IS NULL OR s.estado<>'aberta' THEN RAISE EXCEPTION 'Comanda encerrada ou inexistente. Abra novamente na grade.'; END IF;
  IF p_acao='lancar' THEN
   IF nullif(p_dados->>'chave','') IS NULL THEN RAISE EXCEPTION 'Chave do lançamento obrigatória.'; END IF;
   SELECT * INTO it FROM private.rotisseria_itens WHERE empresa_id=e AND chave=(p_dados->>'chave')::uuid;
   IF it.id IS NOT NULL THEN
    IF it.sessao_id<>s.id OR it.produto_id<>(p_dados->>'produto_id')::uuid OR it.quantidade<>(p_dados->>'quantidade')::numeric THEN RAISE EXCEPTION 'Chave já utilizada por outro lançamento.'; END IF;
    RETURN jsonb_build_object('item_id',it.id,'repetido',true);
   END IF;
   qtd:=(p_dados->>'quantidade')::numeric;
   IF qtd IS NULL OR qtd<=0 OR qtd>999999999 OR qtd<>round(qtd,4) THEN RAISE EXCEPTION 'Quantidade inválida, use até quatro casas decimais.'; END IF;
   SELECT * INTO prod FROM public.produtos WHERE empresa_id=e AND id=(p_dados->>'produto_id')::uuid AND ativo FOR UPDATE;
   IF prod.id IS NULL OR prod.tipo_fiscal='servico' THEN RAISE EXCEPTION 'Selecione um produto ativo para venda.'; END IF;
   IF NOT(prod.venda_granel OR upper(coalesce(prod.unidade_comercial,'')) IN ('KG','K','QUILO')) AND qtd<>trunc(qtd) THEN RAISE EXCEPTION 'Este produto é vendido por unidade. Informe uma quantidade inteira.'; END IF;
   IF (p_dados->>'preco')::numeric IS NULL OR (p_dados->>'preco')::numeric<>prod.preco_venda THEN RAISE EXCEPTION 'O preço do produto mudou. Pesquise novamente antes de lançar.'; END IF;
   IF s.estoque_baixado THEN
    SELECT coalesce((SELECT permitir_venda_sem_estoque FROM public.configuracoes_empresa WHERE empresa_id=e),false) INTO permitido;
    IF NOT permitido AND prod.quantidade_estoque<qtd THEN RAISE EXCEPTION 'Estoque insuficiente de %.',prod.nome; END IF;
    UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-qtd WHERE empresa_id=e AND id=prod.id;
   END IF;
   INSERT INTO private.rotisseria_itens(empresa_id,sessao_id,produto_id,nome,unidade,quantidade,preco,chave,criado_por) VALUES(e,s.id,prod.id,prod.nome,coalesce(prod.unidade_comercial,'UN'),qtd,prod.preco_venda,(p_dados->>'chave')::uuid,u) RETURNING id INTO pid;
   result:=jsonb_build_object('item_id',pid);
  ELSIF p_acao='cancelar_item' THEN
   SELECT * INTO it FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND id=(p_dados->>'item_id')::uuid AND NOT cancelado;
   IF it.id IS NULL THEN RAISE EXCEPTION 'Item não encontrado ou já cancelado.'; END IF;
   IF it.subtotal>(private.rotisseria_saldo(s.id,e)->>'saldo')::numeric THEN RAISE EXCEPTION 'O cancelamento deixaria o consumo menor que o valor já pago.'; END IF;
   IF s.estoque_baixado THEN FOR r IN SELECT * FROM private.rotisseria_baixas(e,s.id,it.id) ORDER BY produto_id LOOP UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.qtd WHERE empresa_id=e AND id=r.produto_id; END LOOP;END IF;
   UPDATE private.rotisseria_itens SET cancelado=true WHERE empresa_id=e AND id=it.id;
   IF (private.rotisseria_saldo(s.id,e)->>'saldo')::numeric=0 AND s.estoque_baixado THEN result:=private.rotisseria_consolidar(s.id,e); END IF;
  ELSE
   IF EXISTS(SELECT 1 FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND NOT cancelado) THEN RAISE EXCEPTION 'A comanda ainda possui itens.'; END IF;
   UPDATE private.rotisseria_sessoes SET estado='cancelada',finalizado_em=now() WHERE empresa_id=e AND id=s.id;
  END IF;
  UPDATE private.rotisseria_sessoes SET versao=versao+1 WHERE empresa_id=e AND id=s.id;
 ELSIF p_acao='detalhe' THEN
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid;
  IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.'; END IF;
  RETURN to_jsonb(s)||private.rotisseria_saldo(s.id,e)||jsonb_build_object('itens',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY criado_em,id),'[]') FROM private.rotisseria_itens i WHERE empresa_id=e AND sessao_id=s.id),'total',(SELECT coalesce(sum(subtotal),0) FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND NOT cancelado));
 ELSIF p_acao='imprimir_comanda' THEN
  IF NOT private.perm('rotisseria_lancar') AND NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Sem permissão para imprimir comanda.' USING errcode='42501'; END IF;
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid AND estado IN ('aberta','concluida') FOR SHARE;
  IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada nesta empresa.'; END IF;
  SELECT jsonb_agg(x.value ORDER BY i.criado_em,i.id,x.ord) INTO arr FROM private.rotisseria_itens i CROSS JOIN LATERAL private.rotisseria_item_impressao(i) WITH ORDINALITY x(value,ord) WHERE i.empresa_id=e AND i.sessao_id=s.id AND NOT i.cancelado;
  IF arr IS NULL THEN RAISE EXCEPTION 'A comanda não possui produtos para imprimir.'; END IF;
  result:=private.rotisseria_saldo(s.id,e);
  result:=jsonb_build_object('versao',1,'tipo','recibo','rotisseria_impressora_propria',true,'rotisseria_comanda_id',s.id,'numero_comanda',s.numero,'origem',s.origem,
   'empresa_nome',(SELECT nome FROM public.empresas WHERE id=e),'empresa',CASE WHEN s.origem='cardapio' THEN 'PEDIDO ' ELSE 'COMANDA ' END||s.numero||' — '||(SELECT nome FROM public.empresas WHERE id=e),'setor','ROTISSERIA','data_hora',to_char(now() AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),
   'itens',arr,'total',(result->>'total')::numeric,'ja_pago',(result->>'total_pago')::numeric,'falta_pagar',(result->>'saldo')::numeric,
   'pagamentos',jsonb_build_array(jsonb_build_object('forma','Total já pago','valor',(result->>'total_pago')::numeric),jsonb_build_object('forma','Saldo pendente','valor',(result->>'saldo')::numeric)));
  IF p_dados->>'canal'='navegador' THEN RETURN result; END IF;
  IF p_dados->>'canal' IS DISTINCT FROM 'impressora' THEN RAISE EXCEPTION 'Escolha como imprimir a comanda.'; END IF;
  IF cfg.impressora_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.impressoras WHERE empresa_id=e AND id=cfg.impressora_id AND ativa) THEN RAISE EXCEPTION 'Selecione uma impressora ativa nas configurações da Rotisseria.'; END IF;
  IF jsonb_array_length(arr)>200 THEN RAISE EXCEPTION 'Para mais de 200 linhas, use Imprimir pelo navegador.'; END IF;
  IF nullif(p_dados->>'chave','') IS NULL THEN RAISE EXCEPTION 'Chave de impressão obrigatória.'; END IF;
  pid:=private.impressao_job_criar(e,'caixa','recibo','rotisseria:comanda:'||s.id||':'||(p_dados->>'chave')::uuid,CASE WHEN s.origem='cardapio' THEN 'Pedido ' ELSE 'Comanda ' END||s.numero||' — Conferência de produtos',result,u);
  RETURN jsonb_build_object('job_id',pid);
 ELSIF p_acao='imprimir' THEN
  IF NOT dispositivo OR NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Imprima no dispositivo de caixa.' USING errcode='42501'; END IF;
  IF cfg.impressora_id IS NULL THEN RAISE EXCEPTION 'Selecione a impressora nas configurações da Rotisseria.'; END IF;
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND venda_id=(p_dados->>'venda_id')::uuid AND estado='concluida';
  IF s.id IS NULL OR nullif(p_dados->>'chave','') IS NULL THEN RAISE EXCEPTION 'Venda ou chave de impressão inválida.'; END IF;
  SELECT jsonb_agg(x.value ORDER BY i.criado_em,i.id,x.ord) INTO arr FROM private.rotisseria_itens i CROSS JOIN LATERAL private.rotisseria_item_impressao(i) WITH ORDINALITY x(value,ord) WHERE i.empresa_id=e AND i.sessao_id=s.id AND NOT i.cancelado;
  IF jsonb_array_length(arr)>200 THEN RAISE EXCEPTION 'Esta composição gera mais de 200 linhas. Use Imprimir comanda pelo navegador.';END IF;
  SELECT private.impressao_job_criar(e,'caixa','recibo','rotisseria:recibo:'||s.venda_id||':'||(p_dados->>'chave')::uuid,'Rotisseria — '||CASE WHEN s.origem='cardapio' THEN 'Pedido ' ELSE 'Comanda ' END||s.numero,
   jsonb_build_object('versao',1,'tipo','recibo','rotisseria_impressora_propria',true,'empresa',(SELECT nome FROM public.empresas WHERE id=e),'setor','ROTISSERIA','venda',(SELECT numero_venda FROM public.vendas WHERE empresa_id=e AND id=s.venda_id),'data_hora',to_char(s.finalizado_em AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',arr,'total',(SELECT total FROM public.vendas WHERE empresa_id=e AND id=s.venda_id),'pagamentos',(SELECT jsonb_agg(jsonb_build_object('forma',forma_pagamento,'valor',valor) ORDER BY ordem) FROM public.vendas_pagamentos WHERE empresa_id=e AND venda_id=s.venda_id)),u) INTO pid;
  RETURN jsonb_build_object('job_id',pid);
 ELSIF p_acao='historico' THEN
  IF NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Sem permissão para consultar vendas.' USING errcode='42501'; END IF;
  RETURN (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.criado_em DESC),'[]') FROM (SELECT v.*,s.numero comanda,s.origem,s.solicitante,s.id sessao_id,c.nome cliente_nome FROM public.vendas v JOIN private.rotisseria_sessoes s ON s.empresa_id=v.empresa_id AND s.venda_id=v.id LEFT JOIN public.clientes c ON c.empresa_id=v.empresa_id AND c.id=v.cliente_id WHERE v.empresa_id=e AND v.tipo='rotisseria' AND (nullif(p_dados->>'de','') IS NULL OR v.criado_em>=(p_dados->>'de')::date::timestamp AT TIME ZONE 'America/Sao_Paulo') AND (nullif(p_dados->>'ate','') IS NULL OR v.criado_em<((p_dados->>'ate')::date+1)::timestamp AT TIME ZONE 'America/Sao_Paulo') ORDER BY v.criado_em DESC LIMIT 100 OFFSET greatest(0,coalesce((p_dados->>'pagina')::int,0))*100) x);
 ELSIF p_acao='caixa_dados' THEN
  IF NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Sem permissão para consultar caixa.' USING errcode='42501'; END IF;
  SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND tipo_caixa='ROTISSERIA' AND status='aberto';
  RETURN jsonb_build_object('caixa',CASE WHEN c.id IS NOT NULL THEN private.caixa_json(c) ELSE NULL END,'resumo',CASE WHEN c.id IS NOT NULL THEN private.rotisseria_caixa_resumo(c) ELSE NULL END,
  'historico',CASE WHEN coalesce((p_dados->>'historico')::boolean,false) THEN (SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.aberto_em DESC),'[]') FROM (SELECT * FROM public.caixas WHERE empresa_id=e AND tipo_caixa='ROTISSERIA' ORDER BY aberto_em DESC LIMIT 30) x) ELSE '[]'::jsonb END);
 ELSE RAISE EXCEPTION 'Ação da Rotisseria inválida.'; END IF;
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN coalesce(result,'{}');
END $function$

-- private.rotisseria_saldo(p_sessao uuid, p_empresa uuid)
CREATE OR REPLACE FUNCTION private.rotisseria_saldo(p_sessao uuid, p_empresa uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH consumo AS(SELECT coalesce(sum(subtotal),0) total FROM private.rotisseria_itens WHERE empresa_id=p_empresa AND sessao_id=p_sessao AND NOT cancelado),
 recebimentos AS(SELECT coalesce(sum(valor) FILTER(WHERE forma<>'Nota a Prazo'),0) pago,coalesce(sum(valor) FILTER(WHERE forma='Nota a Prazo'),0) prazo FROM private.rotisseria_pagamentos WHERE empresa_id=p_empresa AND sessao_id=p_sessao)
 SELECT jsonb_build_object('total',c.total,'total_pago',CASE WHEN s.estado='concluida' AND NOT EXISTS(SELECT 1 FROM private.rotisseria_pagamentos WHERE empresa_id=p_empresa AND sessao_id=p_sessao) THEN coalesce((SELECT sum(valor) FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=s.venda_id),0) ELSE r.pago END,'total_a_prazo',r.prazo,'saldo',CASE WHEN s.estado='concluida' THEN 0 ELSE greatest(0,c.total-r.pago-r.prazo) END,
 'pagamentos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'forma',p.forma,'valor',p.valor,'troco',p.troco,'criado_em',p.criado_em) ORDER BY p.criado_em,p.id),'[]') FROM private.rotisseria_pagamentos p WHERE empresa_id=p_empresa AND sessao_id=p_sessao)) FROM consumo c CROSS JOIN recebimentos r JOIN private.rotisseria_sessoes s ON s.empresa_id=p_empresa AND s.id=p_sessao
$function$

-- private.rotisseria_validar_componente(p_empresa uuid, p_titulo uuid, p_produto uuid, p_quantidade numeric, p_aceitar_composto boolean)
CREATE OR REPLACE FUNCTION private.rotisseria_validar_componente(p_empresa uuid, p_titulo uuid, p_produto uuid, p_quantidade numeric, p_aceitar_composto boolean DEFAULT false)
 RETURNS void
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
BEGIN
 IF p_produto IS NULL OR p_produto=p_titulo OR p_quantidade IS NULL OR p_quantidade<=0 OR p_quantidade>9999999 OR round(p_quantidade,4)<>p_quantidade THEN RAISE EXCEPTION 'Selecione um componente válido e uma quantidade positiva com até quatro casas decimais.';END IF;
 IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=p_empresa AND id=p_produto AND ativo AND tipo_fiscal='produto') THEN RAISE EXCEPTION 'Componente inexistente, inativo ou de outra empresa.';END IF;
 IF p_aceitar_composto AND EXISTS(SELECT 1 FROM private.rotisseria_catalogo c WHERE c.empresa_id=p_empresa AND c.produto_id=p_produto AND c.tipo='composto' AND c.ativo) THEN RETURN;END IF;
 IF EXISTS(SELECT 1 FROM private.rotisseria_catalogo WHERE empresa_id=p_empresa AND produto_id=p_produto) OR EXISTS(SELECT 1 FROM public.bar_produtos WHERE empresa_id=p_empresa AND produto_id=p_produto AND tipo='composto') THEN RAISE EXCEPTION 'Use produtos físicos simples nos componentes; não aninhe combos ou compostos.';END IF;
END $function$

-- private.rotisseria_video_autorizado(p_nome text)
CREATE OR REPLACE FUNCTION private.rotisseria_video_autorizado(p_nome text)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid;
BEGIN
 IF auth.uid() IS NULL OR NOT private.perm('rotisseria_configurar') OR NOT private.empresa_tem_modulo('rotisseria') THEN RETURN false;END IF;
 e:=private.exigir_empresa_ativa();
 RETURN p_nome ~ ('^'||e::text||'/[12]-[a-f0-9-]{36}\.(mp4|webm)$');
END $function$

-- private.sem_acentos(p_texto text)
CREATE OR REPLACE FUNCTION private.sem_acentos(p_texto text)
 RETURNS text
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select translate(lower(normalize(coalesce(p_texto, ''), NFC)),
                   'áàâãäéèêëíìîïóòôõöúùûüçñ',
                   'aaaaaeeeeiiiiooooouuuucn');
$function$

-- private.set_atualizado_em()
CREATE OR REPLACE FUNCTION private.set_atualizado_em()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$

begin

  new.atualizado_em := now();

  return new;

end;

$function$

-- private.taxas_consolidar(e uuid, d date)
CREATE OR REPLACE FUNCTION private.taxas_consolidar(e uuid, d date)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare total numeric; anterior text:=coalesce(current_setting('private.taxas_interno',true),'');
begin
 perform pg_advisory_xact_lock(hashtextextended('taxas-dia:'||e::text||':'||d::text,0));
 select coalesce(sum(valor_taxa),0) into total from private.taxas_pagamentos where empresa_id=e and data=d and ativo;
 perform set_config('private.taxas_interno','1',true);
 if total=0 then delete from public.despesas where empresa_id=e and data=d and taxas_automaticas;
 else insert into public.despesas(empresa_id,descricao,categoria,valor,data,vencimento,status,pago_em,taxas_automaticas,observacoes)
 values(e,'Despesa administrativa de cartões','Despesa administrativa de cartões',total,d,d,'pago',d,true,'Taxas de cartões e Pix. Calculadas automaticamente pelos pagamentos.')
 on conflict(empresa_id,data) where taxas_automaticas do update set valor=excluded.valor;
 end if;
 perform set_config('private.taxas_interno',anterior,true);
end $function$

-- private.taxas_proteger_despesa()
CREATE OR REPLACE FUNCTION private.taxas_proteger_despesa()
 RETURNS trigger
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
begin
 if (case when tg_op='DELETE' then old.taxas_automaticas else new.taxas_automaticas or coalesce(old.taxas_automaticas,false) end)
 and not (current_user in ('postgres','supabase_admin') and coalesce(current_setting('private.taxas_interno',true),'')='1') then
 raise exception 'Despesa automática: a alteração é feita pelo pagamento ou estorno.' using errcode='42501'; end if;
 if tg_op='DELETE' then return old; end if; return new;
end $function$

-- private.taxas_registrar(p_origem text, p_id uuid, p_meta jsonb)
CREATE OR REPLACE FUNCTION private.taxas_registrar(p_origem text, p_id uuid, p_meta jsonb)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid; bruto numeric; forma text; vid uuid; bid uuid; dt date; cfg private.taxas_versoes%rowtype; b text; taxa numeric:=0; tem boolean; anulada boolean:=false;
begin
 if p_meta->'taxas'->>'config_id' is null then return; end if;
 if p_origem='pdv' then
 select p.empresa_id,p.valor,p.forma_pagamento,p.venda_id,(p.criado_em at time zone 'America/Sao_Paulo')::date,v.cancelada_em is not null into e,bruto,forma,vid,dt,anulada from public.vendas_pagamentos p join public.vendas v on v.id=p.venda_id and v.empresa_id=p.empresa_id where p.id=p_id;
 else
 select p.empresa_id,p.valor,p.forma_pagamento,p.pagamento_id,(p.criado_em at time zone 'America/Sao_Paulo')::date,bp.estornado into e,bruto,forma,bid,dt,anulada from public.bar_pagamentos_formas p join public.bar_pagamentos bp on bp.id=p.pagamento_id and bp.empresa_id=p.empresa_id where p.id=p_id;
 end if;
 if e is null or e is distinct from private.empresa_id_ativa() then raise exception 'Pagamento de outra empresa' using errcode='42501'; end if;
 select * into cfg from private.taxas_versoes where id=(p_meta->'taxas'->>'config_id')::uuid and empresa_id=e;
 if not found then raise exception 'Configuração de outra empresa ou inexistente' using errcode='42501'; end if;
 b:=nullif(p_meta->'taxas'->>'bandeira','');
 if cfg.ativo and forma in ('Pix','Cartão de Débito','Cartão de Crédito') then
 select exists(select 1 from jsonb_array_elements(cfg.regras) r where r->>'forma'=forma) into tem;
 if tem then
  select (r->>'percentual')::numeric into taxa from jsonb_array_elements(cfg.regras) r where r->>'forma'=forma and coalesce(r->>'bandeira','')=coalesce(b,'');
  if taxa is null then raise exception 'Selecione uma bandeira com taxa cadastrada'; end if;
 end if;
 end if;
 taxa:=coalesce(taxa,0);
 insert into private.taxas_pagamentos(origem,pagamento_id,empresa_id,config_id,venda_id,bar_pagamento_id,data,forma,bandeira,valor_bruto,percentual,valor_taxa,ativo)
 values(p_origem,p_id,e,cfg.id,vid,bid,dt,forma,b,bruto,taxa,round(bruto*taxa/100,2),not anulada) on conflict do nothing;
 perform private.taxas_consolidar(e,dt);
end $function$

-- private.taxas_reverter()
CREATE OR REPLACE FUNCTION private.taxas_reverter()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare r record;
begin
 if tg_table_name='vendas' then
  if new.cancelada_em is not distinct from old.cancelada_em then return new; end if;
  update private.taxas_pagamentos set ativo=new.cancelada_em is null where empresa_id=new.empresa_id and origem='pdv' and venda_id=new.id;
  for r in select distinct empresa_id,data from private.taxas_pagamentos where empresa_id=new.empresa_id and origem='pdv' and venda_id=new.id loop perform private.taxas_consolidar(r.empresa_id,r.data); end loop;
 elsif tg_table_name='bar_pagamentos' then
  if new.estornado is not distinct from old.estornado then return new; end if;
  update private.taxas_pagamentos set ativo=not new.estornado where empresa_id=new.empresa_id and origem='bar' and bar_pagamento_id=new.id;
  for r in select distinct empresa_id,data from private.taxas_pagamentos where empresa_id=new.empresa_id and origem='bar' and bar_pagamento_id=new.id loop perform private.taxas_consolidar(r.empresa_id,r.data); end loop;
 end if; return new;
end $function$

-- private.ultimo_dia_do_mes(p_data date)
CREATE OR REPLACE FUNCTION private.ultimo_dia_do_mes(p_data date)
 RETURNS date
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  select (date_trunc('month', p_data::timestamp) + interval '1 month' - interval '1 day')::date;
$function$

-- private.usuarios_alvo(p_ator uuid, p_alvo uuid, OUT o_empresa uuid, OUT o_papel_ator text, OUT o_perm_ator text[])
CREATE OR REPLACE FUNCTION private.usuarios_alvo(p_ator uuid, p_alvo uuid, OUT o_empresa uuid, OUT o_papel_ator text, OUT o_perm_ator text[])
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_t record;
begin
  select a.o_empresa, a.o_papel, a.o_permissoes into o_empresa, o_papel_ator, o_perm_ator
    from private.usuarios_ator(p_ator) a;
  if p_alvo is null or p_alvo = p_ator then
    raise exception 'Você não pode alterar o seu próprio acesso.' using errcode = '42501';
  end if;
  select p.papel, p.permissoes into v_t
    from public.perfis p where p.id = p_alvo and p.empresa_id = o_empresa;
  if not found then
    raise exception 'Usuário não encontrado.' using errcode = '42501';
  end if;
  if v_t.papel = 'proprietario' then
    raise exception 'O proprietário da empresa não pode ser alterado.' using errcode = '42501';
  end if;
  if o_papel_ator <> 'proprietario' and 'usuarios' = any (v_t.permissoes) then
    raise exception 'Somente o proprietário pode alterar quem administra usuários.' using errcode = '42501';
  end if;
end;
$function$

-- private.usuarios_ator(p_ator uuid, OUT o_empresa uuid, OUT o_papel text, OUT o_permissoes text[])
CREATE OR REPLACE FUNCTION private.usuarios_ator(p_ator uuid, OUT o_empresa uuid, OUT o_papel text, OUT o_permissoes text[])
 RETURNS record
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_status text;
  v_bloq   boolean;
  v_ativo  boolean;
begin
  if p_ator is null then
    raise exception 'Sessão expirada. Faça login novamente.' using errcode = '28000';
  end if;
  select p.empresa_id, p.papel, p.permissoes, p.ativo, e.status_conta, e.bloqueado
    into o_empresa, o_papel, o_permissoes, v_ativo, v_status, v_bloq
    from public.perfis p join public.empresas e on e.id = p.empresa_id
   where p.id = p_ator;
  if o_empresa is null then
    raise exception 'Usuário sem empresa vinculada.' using errcode = '42501';
  end if;
  if v_status <> 'aprovado' or v_bloq then
    raise exception 'Seu acesso está bloqueado. Entre em contato com seu revendedor.' using errcode = '42501';
  end if;
  if not v_ativo then
    raise exception 'Seu usuário está desativado. Fale com o administrador da empresa.' using errcode = '42501';
  end if;
  if o_papel <> 'proprietario' and not ('usuarios' = any (o_permissoes)) then
    raise exception 'Você não tem permissão para administrar usuários e acessos.' using errcode = '42501';
  end if;
end;
$function$

-- private.usuarios_modulos()
CREATE OR REPLACE FUNCTION private.usuarios_modulos()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT ARRAY[
    'rotisseria_visualizar','rotisseria_lancar','rotisseria_caixa','rotisseria_configurar',
    'dashboard','clientes','produtos','estoque','pdv','fornecedores',
    'notas_entrada','financeiro','fiscal','relatorios','configuracoes','usuarios',
    'pets','agenda','pacotes',
    'bar_visualizar','bar_mesas','bar_pedidos','bar_caixa','bar_portaria',
    'bar_configurar','bar_cancelar_pedido','bar_corrigir_pessoas',
    'bar_estornar_pagamento','bar_historico_consultar','bar_historico_detalhar',
    'bar_venda_editar','bar_venda_cancelar','bar_venda_refazer',
    'maria_acessar','gastronomia_visualizar','gastronomia_mesas','gastronomia_pedidos','gastronomia_producao','gastronomia_expedicao','gastronomia_caixa','gastronomia_configurar','gastronomia_cancelar','gastronomia_estornar'
  ]::text[];
$function$

-- private.usuarios_normalizar_permissoes(p_perm text[], p_ator_papel text, p_ator_perm text[])
CREATE OR REPLACE FUNCTION private.usuarios_normalizar_permissoes(p_perm text[], p_ator_papel text, p_ator_perm text[])
 RETURNS text[]
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare
  v text[];
begin
  if p_perm is null then
    raise exception 'Informe as permissões do usuário.';
  end if;
  select coalesce(array_agg(distinct x order by x), '{}') into v from unnest(p_perm) x;
  if exists (select 1 from unnest(v) x where x is null or x <> all (private.usuarios_modulos())) then
    raise exception 'Permissão inválida.';
  end if;
  if p_ator_papel <> 'proprietario' then
    if 'usuarios' = any (v) then
      raise exception 'Somente o proprietário pode liberar o módulo Usuários e Acessos.' using errcode = '42501';
    end if;
    if not (v <@ p_ator_perm) then
      raise exception 'Você só pode liberar módulos aos quais você mesmo tem acesso.' using errcode = '42501';
    end if;
  end if;
  return v;
end;
$function$

-- private.venda_mista_validar_pagamentos(p_pagamentos jsonb)
CREATE OR REPLACE FUNCTION private.venda_mista_validar_pagamentos(p_pagamentos jsonb)
 RETURNS TABLE(ordem integer, forma_pagamento text, valor numeric)
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
declare
  c_formas constant text[] := array['Dinheiro', 'Pix', 'Cartão de Débito', 'Cartão de Crédito', 'Outros'];
  v_item   jsonb;
  v_ord    integer;
  v_forma  text;
  v_valor  numeric;
begin
  if p_pagamentos is null or jsonb_typeof(p_pagamentos) <> 'array' then
    raise exception 'Informe os pagamentos da venda (lista de formas de pagamento).';
  end if;
  if jsonb_array_length(p_pagamentos) < 1 then
    raise exception 'Informe ao menos uma forma de pagamento.';
  end if;
  if jsonb_array_length(p_pagamentos) > 10 then
    raise exception 'Formas de pagamento demais em uma única venda (máximo 10).';
  end if;

  for v_item, v_ord in
    select e.item, e.ord::integer
      from jsonb_array_elements(p_pagamentos) with ordinality as e(item, ord)
     order by e.ord
  loop
    if jsonb_typeof(v_item) <> 'object' then
      raise exception 'Pagamento % inválido.', v_ord;
    end if;

    if jsonb_typeof(v_item -> 'forma_pagamento') is distinct from 'string' then
      raise exception 'Pagamento %: forma de pagamento não informada.', v_ord;
    end if;
    v_forma := normalize(btrim(v_item ->> 'forma_pagamento'), NFC);
    if not (v_forma = any (c_formas)) then
      raise exception 'Pagamento %: forma de pagamento inválida (%). Use: Dinheiro, Pix, Cartão de Débito, Cartão de Crédito ou Outros.', v_ord, v_forma;
    end if;

    if jsonb_typeof(v_item -> 'valor') is distinct from 'number' then
      raise exception 'Pagamento %: o valor deve ser um número.', v_ord;
    end if;
    v_valor := (v_item ->> 'valor')::numeric;
    if v_valor <= 0 then
      raise exception 'Pagamento %: o valor deve ser maior que zero.', v_ord;
    end if;
    if v_valor <> round(v_valor, 2) then
      raise exception 'Pagamento %: o valor deve ter no máximo duas casas decimais.', v_ord;
    end if;
    if v_valor > 99999999999.99 then
      raise exception 'Pagamento %: valor acima do limite permitido.', v_ord;
    end if;

    ordem := v_ord;
    forma_pagamento := v_forma;
    valor := v_valor;
    return next;
  end loop;
end;
$function$

