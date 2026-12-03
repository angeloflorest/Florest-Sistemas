BEGIN;
-- Módulo Express: operação própria e retaguarda compartilhada.
-- Requer a base publicada em 02/12/2026. Testar integralmente antes da aplicação.
SET LOCAL lock_timeout = '3s';
SET LOCAL statement_timeout = '30s';

CREATE TABLE private.express_config (
 empresa_id uuid PRIMARY KEY REFERENCES public.empresas(id),
 mesas integer NOT NULL DEFAULT 20 CHECK(mesas BETWEEN 0 AND 500),
 atualizado_em timestamptz NOT NULL DEFAULT now()
);
CREATE TABLE private.express_produtos (
 empresa_id uuid NOT NULL REFERENCES public.empresas(id), produto_id uuid NOT NULL,
 tipo text NOT NULL DEFAULT 'simples' CHECK(tipo IN ('simples','combo','prato')),
 quantidade_combo integer NOT NULL DEFAULT 1 CHECK(quantidade_combo BETWEEN 1 AND 999),
 componentes jsonb NOT NULL DEFAULT '[]', acrescimos jsonb NOT NULL DEFAULT '[]',
 versao integer NOT NULL DEFAULT 1, ativo boolean NOT NULL DEFAULT true,
 PRIMARY KEY(empresa_id,produto_id), FOREIGN KEY(empresa_id,produto_id) REFERENCES public.produtos(empresa_id,id),
 CHECK(jsonb_typeof(componentes)='array' AND jsonb_array_length(componentes)<=100),
 CHECK(jsonb_typeof(acrescimos)='array' AND jsonb_array_length(acrescimos)<=100)
);
CREATE TABLE private.express_atendimentos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), empresa_id uuid NOT NULL REFERENCES public.empresas(id),
 caixa_id uuid NOT NULL, origem text NOT NULL CHECK(origem IN ('mesa','pedido','pdv')),
 mesa integer, modalidade text CHECK(modalidade IN ('entrega','retirada')),
 cliente_id uuid, cliente_nome text NOT NULL DEFAULT '', endereco text NOT NULL DEFAULT '',
 estado text NOT NULL DEFAULT 'aberto' CHECK(estado IN ('aberto','aguardando','pronto','entregue','cancelado')),
 itens jsonb NOT NULL DEFAULT '[]', total numeric(14,2) NOT NULL DEFAULT 0 CHECK(total>=0),
 versao integer NOT NULL DEFAULT 1, ordem integer, senha integer CHECK(senha BETWEEN 1 AND 999),
 venda_id uuid, financeiro text NOT NULL DEFAULT 'pendente' CHECK(financeiro IN ('pendente','pago','prazo','estornado')),
 criado_em timestamptz NOT NULL DEFAULT now(), atualizado_em timestamptz NOT NULL DEFAULT now(),
 criado_por uuid NOT NULL, entregue_em timestamptz, entregue_por uuid, cancelado_por uuid, motivo text,
 UNIQUE(empresa_id,id), UNIQUE(empresa_id,venda_id),
 FOREIGN KEY(empresa_id,caixa_id) REFERENCES public.caixas(empresa_id,id),
 FOREIGN KEY(empresa_id,cliente_id) REFERENCES public.clientes(empresa_id,id),
 FOREIGN KEY(empresa_id,venda_id) REFERENCES public.vendas(empresa_id,id),
 CHECK(jsonb_typeof(itens)='array' AND jsonb_array_length(itens)<=100),
 CHECK((origem='mesa' AND mesa BETWEEN 1 AND 500) OR (origem<>'mesa' AND mesa IS NULL)),
 CHECK(senha IS NULL OR origem='pdv'), CHECK(length(cliente_nome)<=150 AND length(endereco)<=500)
);
CREATE UNIQUE INDEX express_mesa_aberta ON private.express_atendimentos(empresa_id,mesa) WHERE origem='mesa' AND estado IN ('aberto','aguardando','pronto');
CREATE UNIQUE INDEX express_senha_ocupada ON private.express_atendimentos(empresa_id,senha) WHERE senha IS NOT NULL AND estado IN ('aguardando','pronto');
CREATE UNIQUE INDEX express_ordem_caixa ON private.express_atendimentos(empresa_id,caixa_id,ordem) WHERE ordem IS NOT NULL;
CREATE INDEX express_fila ON private.express_atendimentos(empresa_id,estado,caixa_id,ordem);
CREATE INDEX express_historico ON private.express_atendimentos(empresa_id,criado_em DESC,id);
CREATE INDEX express_atendimento_caixa ON private.express_atendimentos(empresa_id,caixa_id);
CREATE INDEX express_atendimento_cliente ON private.express_atendimentos(empresa_id,cliente_id);
CREATE TABLE private.express_operacoes (
 empresa_id uuid NOT NULL REFERENCES public.empresas(id), chave uuid NOT NULL, acao text NOT NULL,
 pedido jsonb NOT NULL, resposta jsonb NOT NULL, criado_em timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(empresa_id,chave)
);
CREATE TABLE private.express_movimentos (
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(), empresa_id uuid NOT NULL, caixa_id uuid NOT NULL,
 tipo text NOT NULL CHECK(tipo IN ('sangria','suprimento','estorno')),
 forma text NOT NULL DEFAULT 'Dinheiro', valor numeric(14,2) NOT NULL CHECK(valor>0),
 motivo text NOT NULL CHECK(length(btrim(motivo)) BETWEEN 3 AND 300),
 criado_em timestamptz NOT NULL DEFAULT now(), criado_por uuid NOT NULL,
 FOREIGN KEY(empresa_id,caixa_id) REFERENCES public.caixas(empresa_id,id)
);
CREATE INDEX express_movimentos_caixa ON private.express_movimentos(empresa_id,caixa_id);
CREATE TABLE private.express_consumos (
 empresa_id uuid NOT NULL, atendimento_id uuid NOT NULL, produto_id uuid NOT NULL,
 quantidade numeric(14,4) NOT NULL CHECK(quantidade>0), devolvido boolean NOT NULL DEFAULT false,
 PRIMARY KEY(empresa_id,atendimento_id,produto_id),
 FOREIGN KEY(empresa_id,atendimento_id) REFERENCES private.express_atendimentos(empresa_id,id),
 FOREIGN KEY(empresa_id,produto_id) REFERENCES public.produtos(empresa_id,id)
);
CREATE INDEX express_consumo_produto ON private.express_consumos(empresa_id,produto_id);
-- Nenhuma tabela operacional é exposta ao navegador. A única entrada é express_rpc.
ALTER TABLE private.express_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.express_produtos ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.express_atendimentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.express_operacoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.express_movimentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE private.express_consumos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.express_config,private.express_produtos,private.express_atendimentos,private.express_operacoes,private.express_movimentos,private.express_consumos FROM PUBLIC,anon,authenticated;

CREATE FUNCTION private.express_exigir(p_permissao text DEFAULT 'express_visualizar') RETURNS uuid
LANGUAGE plpgsql STABLE SET search_path='' AS $$
DECLARE e uuid:=private.exigir_empresa_ativa();
BEGIN
 IF auth.uid() IS NULL OR NOT private.empresa_tem_modulo('express') OR NOT private.perm('express_visualizar') OR NOT private.perm(p_permissao) THEN
  RAISE EXCEPTION 'Sem acesso a esta operação do Express.' USING errcode='42501';
 END IF;
 RETURN e;
END $$;
CREATE FUNCTION private.express_finalizar(p_empresa uuid,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE a private.express_atendimentos;cx public.caixas;it jsonb;comp jsonb;r record;pg jsonb:=coalesce(p_dados->'pagamentos','[]');
 cliente uuid:=nullif(p_dados->>'cliente_id','')::uuid;prazo boolean:=coalesce((p_dados->>'prazo')::boolean,false);venc date:=nullif(p_dados->>'vencimento','')::date;
 vid uuid;n bigint;ord integer;senha_n integer;titulo uuid;forma text;total_pg numeric;total_itens numeric;saldo numeric;cpf text:=nullif(regexp_replace(coalesce(p_dados->>'cpf',''),'[^0-9]','','g'),'');
BEGIN
 SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=p_empresa AND id=(p_dados->>'id')::uuid FOR UPDATE;
 IF a.id IS NULL THEN RAISE EXCEPTION 'Atendimento não encontrado.';END IF;
 IF a.venda_id IS NOT NULL THEN RETURN jsonb_build_object('id',a.id,'venda_id',a.venda_id,'numero_venda',(SELECT numero_venda FROM public.vendas WHERE id=a.venda_id),'senha',a.senha,'ordem',a.ordem,'repetida',true);END IF;
 IF a.estado<>'aberto' OR a.total<=0 OR jsonb_array_length(a.itens)=0 THEN RAISE EXCEPTION 'Atendimento sem itens ou já encerrado.';END IF;
 IF a.versao<>coalesce((p_dados->>'versao')::integer,0) THEN RAISE EXCEPTION 'Atendimento atualizado por outro operador. Atualize a tela.';END IF;
 SELECT * INTO cx FROM public.caixas WHERE empresa_id=p_empresa AND id=a.caixa_id AND tipo_caixa='EXPRESS' AND status='aberto' FOR UPDATE;
 IF cx.id IS NULL THEN RAISE EXCEPTION 'Abra o caixa Express antes de receber.';END IF;
 IF cliente IS NOT NULL AND NOT EXISTS(SELECT 1 FROM public.clientes WHERE empresa_id=p_empresa AND id=cliente) THEN RAISE EXCEPTION 'Cliente não encontrado.';END IF;
 IF cpf IS NOT NULL AND NOT private.cpf_valido(cpf) THEN RAISE EXCEPTION 'CPF inválido.';END IF;
 IF prazo THEN
  IF cliente IS NULL OR venc IS NULL OR venc<(now() AT TIME ZONE 'America/Sao_Paulo')::date OR jsonb_array_length(pg)>0 THEN RAISE EXCEPTION 'Nota a prazo exige cliente, vencimento válido e nenhum pagamento imediato.';END IF;
  forma:='Nota a Prazo';
 ELSE
  SELECT sum(valor),CASE WHEN count(DISTINCT forma_pagamento)=1 THEN min(forma_pagamento) ELSE 'dividido' END INTO total_pg,forma FROM private.venda_mista_validar_pagamentos(pg);
  IF total_pg IS NULL OR round(total_pg,2)<>a.total THEN RAISE EXCEPTION 'Os pagamentos devem somar exatamente R$ %.',a.total;END IF;
 END IF;
 -- Cada caixa começa em 001; a numeração comercial do ERP é preservada.
 SELECT coalesce(max(ordem),0)+1 INTO ord FROM private.express_atendimentos WHERE empresa_id=p_empresa AND caixa_id=cx.id;
 IF a.origem='pdv' THEN
  SELECT s INTO senha_n FROM generate_series(1,999) s
  WHERE NOT EXISTS(SELECT 1 FROM private.express_atendimentos z WHERE z.empresa_id=p_empresa AND z.senha=s AND z.estado IN ('aguardando','pronto'))
  ORDER BY EXISTS(SELECT 1 FROM private.express_atendimentos z WHERE z.empresa_id=p_empresa AND z.caixa_id=cx.id AND z.senha=s),random() LIMIT 1;
  IF senha_n IS NULL THEN RAISE EXCEPTION 'As 999 senhas estão ocupadas. Aguarde uma entrega antes de receber.' USING errcode='EX999';END IF;
 END IF;
 -- Consumo físico apenas uma vez. Nenhum título de combo baixa também seu próprio estoque.
 FOR r IN SELECT (b->>'produto_id')::uuid produto_id,sum((b->>'quantidade')::numeric) quantidade FROM jsonb_array_elements(a.itens) i CROSS JOIN LATERAL jsonb_array_elements(i->'baixas') b GROUP BY 1 ORDER BY 1 LOOP
  SELECT quantidade_estoque INTO saldo FROM public.produtos WHERE empresa_id=p_empresa AND id=r.produto_id FOR UPDATE;
  IF saldo IS NULL OR saldo<r.quantidade THEN RAISE EXCEPTION 'Estoque insuficiente para %.',(SELECT nome FROM public.produtos WHERE empresa_id=p_empresa AND id=r.produto_id);END IF;
  INSERT INTO private.express_consumos(empresa_id,atendimento_id,produto_id,quantidade) VALUES(p_empresa,a.id,r.produto_id,r.quantidade);
  UPDATE public.produtos SET quantidade_estoque=quantidade_estoque-r.quantidade WHERE empresa_id=p_empresa AND id=r.produto_id;
 END LOOP;
 INSERT INTO public.contadores_venda AS c(empresa_id,ultimo_numero) VALUES(p_empresa,1) ON CONFLICT(empresa_id) DO UPDATE SET ultimo_numero=c.ultimo_numero+1 RETURNING ultimo_numero INTO n;
 INSERT INTO public.vendas(empresa_id,numero_venda,cliente_id,forma_pagamento,total,tipo,criado_por,cpf_nota,caixa_id)
 VALUES(p_empresa,n,cliente,forma,a.total,'express',auth.uid(),cpf,cx.id) RETURNING id INTO vid;
 FOR it IN SELECT value FROM jsonb_array_elements(a.itens) LOOP
  INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) VALUES(p_empresa,vid,(it->>'produto_id')::uuid,(it->>'quantidade')::numeric,(it->>'preco')::numeric);
  FOR comp IN SELECT value FROM jsonb_array_elements(it->'componentes') WHERE value->>'tipo'='acrescimo' AND (value->>'preco')::numeric>0 LOOP
   INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) VALUES(p_empresa,vid,(comp->>'produto_id')::uuid,(it->>'quantidade')::numeric*(comp->>'quantidade')::numeric,(comp->>'preco')::numeric);
  END LOOP;
 END LOOP;
 SELECT sum(subtotal) INTO total_itens FROM public.itens_venda WHERE empresa_id=p_empresa AND venda_id=vid;
 IF total_itens<>a.total THEN RAISE EXCEPTION 'Divergência nos itens da venda. Nada foi registrado.';END IF;
 IF prazo THEN
  INSERT INTO public.contas_receber(empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por)
  VALUES(p_empresa,cliente,vid,'nota_prazo',a.total,a.total,venc,auth.uid()) RETURNING id INTO titulo;
 ELSE
  INSERT INTO public.vendas_pagamentos(empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,caixa_id)
  SELECT p_empresa,vid,forma_pagamento,valor,ordem,auth.uid(),cx.id FROM private.venda_mista_validar_pagamentos(pg);
  FOR r IN SELECT id,ordem FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=vid LOOP PERFORM private.taxas_registrar('pdv',r.id,pg->(r.ordem-1)); END LOOP;
 END IF;
 UPDATE private.express_atendimentos SET venda_id=vid,ordem=ord,senha=senha_n,cliente_id=cliente,financeiro=CASE WHEN prazo THEN 'prazo' ELSE 'pago' END,estado='aguardando',atualizado_em=now(),versao=versao+1 WHERE id=a.id;
 RETURN jsonb_build_object('id',a.id,'venda_id',vid,'numero_venda',n,'senha',senha_n,'ordem',ord,'titulo_id',titulo,'total',a.total);
END $$;

CREATE FUNCTION private.express_recibo(p_empresa uuid,p_id uuid) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE a private.express_atendimentos;it jsonb;x jsonb;linhas jsonb:='[]';pag jsonb;empresa text;
BEGIN
 SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=p_empresa AND id=p_id;
 IF a.id IS NULL OR a.venda_id IS NULL THEN RAISE EXCEPTION 'Venda não encontrada.';END IF;
 SELECT nome INTO empresa FROM public.empresas WHERE id=p_empresa;
 IF a.senha IS NOT NULL THEN linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','SENHA: '||a.senha,'descritivo',true));END IF;
 FOR it IN SELECT value FROM jsonb_array_elements(a.itens) LOOP
  linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',it->>'nome','quantidade',(it->>'quantidade')::numeric,'preco_unitario',(it->>'preco')::numeric,'subtotal',(it->>'subtotal')::numeric));
  FOR x IN SELECT value FROM jsonb_array_elements(it->'componentes') LOOP
   linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','  '||CASE WHEN x->>'tipo'='acrescimo' THEN '+ ' ELSE '' END||(x->>'quantidade')||'x '||(x->>'nome')||CASE WHEN x->>'tipo'='acrescimo' THEN ' R$ '||replace(to_char((x->>'preco')::numeric,'FM999990.00'),'.',',') ELSE '' END,'descritivo',true));
  END LOOP;
  IF it->>'observacao'<>'' THEN linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','Obs.: '||(it->>'observacao'),'descritivo',true));END IF;
 END LOOP;
 SELECT coalesce(jsonb_agg(jsonb_build_object('forma',forma_pagamento,'valor',valor) ORDER BY ordem),'[]') INTO pag FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=a.venda_id;
 IF a.financeiro='prazo' THEN pag:=jsonb_build_array(jsonb_build_object('forma','Nota a Prazo — a receber','valor',a.total));END IF;
 RETURN jsonb_build_object('versao',1,'tipo','recibo','empresa',empresa,'setor','EXPRESS','venda',(SELECT numero_venda FROM public.vendas WHERE id=a.venda_id),'senha',a.senha,'ordem',a.ordem,'origem',a.origem,'mesa',a.mesa,'data_hora',to_char(a.criado_em AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',linhas,'total',a.total,'pagamentos',pag,'cancelada',a.estado='cancelado');
END $$;

CREATE FUNCTION private.express_operar(p_empresa uuid,p_acao text,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
#variable_conflict use_column
<<operar>>
DECLARE a private.express_atendimentos;cx public.caixas;cfg private.express_produtos;res jsonb;r record;x jsonb;z jsonb;it jsonb;prod public.produtos;lista jsonb:='[]';extras jsonb:='[]';total numeric;tipo text;lim integer;vers integer;id uuid;num integer;motivo text;novo text;contado numeric;movs jsonb;
BEGIN
 IF p_acao='caixa_abrir' THEN RETURN public.caixa_abrir('EXPRESS',coalesce((p_dados->>'valor')::numeric,0));END IF;
 IF p_acao='config_salvar' THEN
  num:=(p_dados->>'mesas')::integer;
  IF num IS NULL OR num<0 OR num>500 OR EXISTS(SELECT 1 FROM private.express_atendimentos WHERE empresa_id=p_empresa AND origem='mesa' AND mesa>num AND estado IN ('aberto','aguardando','pronto')) THEN RAISE EXCEPTION 'Quantidade inválida ou há mesas em uso acima do novo limite.';END IF;
  INSERT INTO private.express_config(empresa_id,mesas) VALUES(p_empresa,num) ON CONFLICT(empresa_id) DO UPDATE SET mesas=excluded.mesas,atualizado_em=now();RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_acao='produto_salvar' THEN
  id:=(p_dados->>'produto_id')::uuid;tipo:=p_dados->>'tipo';lim:=coalesce((p_dados->>'quantidade_combo')::integer,1);
  SELECT * INTO prod FROM public.produtos WHERE empresa_id=p_empresa AND public.produtos.id=operar.id AND ativo;
  IF prod.id IS NULL OR tipo NOT IN ('simples','combo','prato') OR lim NOT BETWEEN 1 AND 999 THEN RAISE EXCEPTION 'Produto ou configuração inválida.';END IF;
  FOR novo IN SELECT unnest(ARRAY['componentes','acrescimos']) LOOP
   lista:=coalesce(p_dados->novo,'[]');
   IF jsonb_typeof(lista)<>'array' OR jsonb_array_length(lista)>100 OR EXISTS(SELECT 1 FROM jsonb_array_elements(lista) t GROUP BY t->>'produto_id' HAVING count(*)>1) THEN RAISE EXCEPTION 'Lista de componentes inválida.';END IF;
   IF novo='componentes' AND tipo IN ('combo','prato') AND jsonb_array_length(lista)=0 THEN RAISE EXCEPTION 'Cadastre os componentes.';END IF;
   FOR x IN SELECT value FROM jsonb_array_elements(lista) LOOP
    IF NOT EXISTS(SELECT 1 FROM public.produtos WHERE empresa_id=p_empresa AND public.produtos.id=(x->>'produto_id')::uuid AND ativo) OR (x->>'produto_id')::uuid=id THEN RAISE EXCEPTION 'Componente inválido ou da outra empresa.';END IF;
    IF coalesce((x->>'consumo')::numeric,0)<=0 OR (x->>'consumo')::numeric>9999 OR coalesce((x->>'maximo')::integer,0) NOT BETWEEN 1 AND 999 THEN RAISE EXCEPTION 'Informe consumo e limite válidos.';END IF;
    IF novo='componentes' THEN
     IF coalesce((x->>'minimo')::integer,0)<0 OR coalesce((x->>'padrao')::integer,0)<coalesce((x->>'minimo')::integer,0) OR coalesce((x->>'padrao')::integer,0)>(x->>'maximo')::integer THEN RAISE EXCEPTION 'Quantidade padrão fora dos limites.';END IF;
    ELSE IF coalesce((x->>'preco')::numeric,-1)<0 OR (x->>'preco')::numeric>99999 OR (x->>'preco')::numeric<>round((x->>'preco')::numeric,2) THEN RAISE EXCEPTION 'Preço de acréscimo inválido.';END IF; END IF;
   END LOOP;
  END LOOP;
  SELECT * INTO cfg FROM private.express_produtos WHERE empresa_id=p_empresa AND produto_id=operar.id FOR UPDATE;
  IF coalesce(cfg.versao,0)<>coalesce((p_dados->>'versao')::integer,0) THEN RAISE EXCEPTION 'Cadastro atualizado por outro operador.';END IF;
  INSERT INTO private.express_produtos(empresa_id,produto_id,tipo,quantidade_combo,componentes,acrescimos,ativo) VALUES(p_empresa,id,tipo,lim,CASE WHEN tipo='simples' THEN '[]'::jsonb ELSE coalesce(p_dados->'componentes','[]') END,coalesce(p_dados->'acrescimos','[]'),coalesce((p_dados->>'ativo')::boolean,true))
  ON CONFLICT(empresa_id,produto_id) DO UPDATE SET tipo=excluded.tipo,quantidade_combo=excluded.quantidade_combo,componentes=excluded.componentes,acrescimos=excluded.acrescimos,ativo=excluded.ativo,versao=express_produtos.versao+1;
  RETURN jsonb_build_object('ok',true);
 END IF;
 -- Todas as mutações do atendimento usam o caixa atual e o mesmo bloqueio da finalização.
 IF p_acao='abrir' THEN
  SELECT * INTO cx FROM public.caixas WHERE empresa_id=p_empresa AND tipo_caixa='EXPRESS' AND status='aberto' FOR UPDATE;
  IF cx.id IS NULL THEN RAISE EXCEPTION 'Abra o caixa Express para iniciar o atendimento.';END IF;
  tipo:=p_dados->>'origem';num:=nullif(p_dados->>'mesa','')::integer;
  IF tipo='mesa' AND (num IS NULL OR num<1 OR num>coalesce((SELECT mesas FROM private.express_config WHERE empresa_id=p_empresa),20)) THEN RAISE EXCEPTION 'Mesa inválida.';END IF;
  INSERT INTO private.express_atendimentos(empresa_id,caixa_id,origem,mesa,modalidade,cliente_nome,endereco,criado_por)
  VALUES(p_empresa,cx.id,tipo,CASE WHEN tipo='mesa' THEN num END,CASE WHEN tipo='pedido' THEN coalesce(p_dados->>'modalidade','retirada') END,coalesce(p_dados->>'cliente_nome',''),coalesce(p_dados->>'endereco',''),auth.uid()) RETURNING * INTO a;
  RETURN jsonb_build_object('id',a.id);
 END IF;
 IF p_acao IN ('caixa_fechar','movimento') THEN
  SELECT * INTO cx FROM public.caixas WHERE empresa_id=p_empresa AND id=(p_dados->>'caixa_id')::uuid AND tipo_caixa='EXPRESS' AND status='aberto' FOR UPDATE;
  IF cx.id IS NULL THEN RAISE EXCEPTION 'Caixa Express não encontrado ou fechado.';END IF;
  IF p_acao='caixa_fechar' THEN
   contado:=round((p_dados->>'contado')::numeric,2);
   IF contado IS NULL OR contado<0 OR contado>99999999 THEN RAISE EXCEPTION 'Informe o dinheiro contado.';END IF;
   res:=private.express_caixa_resumo(cx);
   IF contado<>(res->>'saldo_dinheiro_esperado')::numeric AND length(btrim(coalesce(p_dados->>'motivo','')))<3 THEN RAISE EXCEPTION 'Justifique a diferença no fechamento.';END IF;
   UPDATE public.caixas SET status='fechado',fechado_em=now(),fechado_por=auth.uid(),fechado_por_nome=private.caixa_nome_usuario(),fechamento_resumo=res||jsonb_build_object('dinheiro_contado',contado,'diferenca',contado-(res->>'saldo_dinheiro_esperado')::numeric,'justificativa',left(p_dados->>'motivo',300)) WHERE public.caixas.id=cx.id;
   RETURN jsonb_build_object('ok',true,'resumo',res);
  END IF;
  IF p_dados->>'tipo' NOT IN ('sangria','suprimento') THEN RAISE EXCEPTION 'Movimento inválido.';END IF;
  total:=(p_dados->>'valor')::numeric;
  IF total IS NULL OR total<=0 OR total>99999999 THEN RAISE EXCEPTION 'Valor inválido.';END IF;
  IF p_dados->>'tipo'='sangria' AND total>(private.express_caixa_resumo(cx)->>'saldo_dinheiro_esperado')::numeric THEN RAISE EXCEPTION 'Saldo em dinheiro insuficiente.';END IF;
  INSERT INTO private.express_movimentos(empresa_id,caixa_id,tipo,valor,motivo,criado_por) VALUES(p_empresa,cx.id,p_dados->>'tipo',round(total,2),btrim(p_dados->>'motivo'),auth.uid());RETURN jsonb_build_object('ok',true);
 END IF;
 SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=p_empresa AND private.express_atendimentos.id=(p_dados->>'id')::uuid FOR UPDATE;
 IF a.id IS NULL THEN RAISE EXCEPTION 'Atendimento não encontrado.';END IF;
 IF p_acao='finalizar' THEN RETURN private.express_finalizar(p_empresa,p_dados);END IF;
 IF p_acao='imprimir' THEN
  res:=private.express_recibo(p_empresa,a.id);
  id:=private.impressao_job_criar(p_empresa,'caixa','recibo','express:recibo:'||a.id||':'||(p_dados->>'chave_impressao')::uuid,'Express — Venda '||a.ordem,res,auth.uid());
  RETURN jsonb_build_object('job_id',id,'impressora_configurada',EXISTS(SELECT 1 FROM public.impressao_destino_impressora WHERE empresa_id=p_empresa AND destino_codigo='caixa'));
 END IF;
 SELECT * INTO cx FROM public.caixas WHERE empresa_id=p_empresa AND public.caixas.id=a.caixa_id AND tipo_caixa='EXPRESS' AND status='aberto' FOR UPDATE;
 IF cx.id IS NULL THEN RAISE EXCEPTION 'O caixa deste atendimento já foi fechado.';END IF;
 IF p_acao='lancar' THEN
  IF a.estado<>'aberto' OR a.versao<>coalesce((p_dados->>'versao')::integer,0) THEN RAISE EXCEPTION 'Atendimento alterado. Atualize antes de lançar.';END IF;
  IF jsonb_typeof(p_dados->'itens')<>'array' OR jsonb_array_length(p_dados->'itens')>100 THEN RAISE EXCEPTION 'Itens inválidos.';END IF;
  lista:='[]';total:=0;
  FOR x IN SELECT value FROM jsonb_array_elements(p_dados->'itens') LOOP
   SELECT value INTO it FROM jsonb_array_elements(a.itens) WHERE value->>'id'=x->>'id' AND value->'solicitacao'=x;
   IF it IS NULL THEN it:=private.express_item(p_empresa,x);END IF;
   lista:=lista||jsonb_build_array(it);total:=total+(it->>'subtotal')::numeric;
  END LOOP;
  IF a.origem='pedido' AND a.modalidade='entrega' AND length(btrim(coalesce(a.endereco,'')))<5 THEN RAISE EXCEPTION 'Informe o endereço da entrega ao abrir o pedido.';END IF;
  UPDATE private.express_atendimentos SET itens=lista,total=operar.total,versao=versao+1,atualizado_em=now() WHERE private.express_atendimentos.id=a.id;
  RETURN jsonb_build_object('id',a.id);
 END IF;
 IF p_acao='pronto' THEN
  IF a.estado NOT IN ('aguardando','pronto') THEN RAISE EXCEPTION 'Receba a venda antes de marcar pronta.';END IF;
  UPDATE private.express_atendimentos SET estado='pronto',atualizado_em=now(),versao=versao+1 WHERE private.express_atendimentos.id=a.id;RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_acao='entregar' THEN
  IF a.estado='entregue' THEN RETURN jsonb_build_object('ok',true);END IF;
  IF a.estado NOT IN ('aguardando','pronto') THEN RAISE EXCEPTION 'Receba a venda antes de confirmar a entrega.';END IF;
  UPDATE private.express_atendimentos SET estado='entregue',entregue_em=now(),entregue_por=auth.uid(),atualizado_em=now(),versao=versao+1 WHERE private.express_atendimentos.id=a.id;
  RETURN jsonb_build_object('ok',true);
 END IF;
 IF p_acao='cancelar' THEN
  IF a.estado='cancelado' THEN RETURN jsonb_build_object('ok',true);END IF;
  motivo:=btrim(coalesce(p_dados->>'motivo',''));
  IF length(motivo)<3 OR length(motivo)>300 THEN RAISE EXCEPTION 'Informe o motivo do cancelamento.';END IF;
  IF EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND status='autorizada') THEN RAISE EXCEPTION 'Cancele o documento fiscal no Fiscal antes de cancelar esta venda.';END IF;
  IF EXISTS(SELECT 1 FROM public.contas_receber WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND saldo_aberto<>valor_original AND status<>'cancelado') THEN RAISE EXCEPTION 'Estorne os recebimentos da nota a prazo antes de cancelar a venda.';END IF;
  IF a.venda_id IS NOT NULL THEN
   INSERT INTO private.express_movimentos(empresa_id,caixa_id,tipo,forma,valor,motivo,criado_por) SELECT p_empresa,cx.id,'estorno',forma_pagamento,valor,motivo,auth.uid() FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=a.venda_id;
   UPDATE public.vendas SET cancelada_em=now(),cancelada_por=auth.uid(),motivo_cancelamento=motivo WHERE empresa_id=p_empresa AND public.vendas.id=a.venda_id;
   UPDATE public.contas_receber SET status='cancelado',saldo_aberto=0,cancelado_em=now(),cancelado_por=auth.uid(),motivo_cancelamento=left(motivo,200) WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND status<>'cancelado';
   IF coalesce((p_dados->>'devolver_estoque')::boolean,false) THEN
    FOR r IN SELECT * FROM private.express_consumos WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT devolvido ORDER BY produto_id LOOP
     UPDATE public.produtos SET quantidade_estoque=quantidade_estoque+r.quantidade WHERE empresa_id=p_empresa AND public.produtos.id=r.produto_id;
    END LOOP;
    UPDATE private.express_consumos SET devolvido=true WHERE empresa_id=p_empresa AND atendimento_id=a.id;
   END IF;
  END IF;
  UPDATE private.express_atendimentos SET estado='cancelado',financeiro=CASE WHEN venda_id IS NOT NULL THEN 'estornado' ELSE 'pendente' END,motivo=motivo,cancelado_por=auth.uid(),versao=versao+1,atualizado_em=now() WHERE private.express_atendimentos.id=a.id;
  RETURN jsonb_build_object('ok',true);
 END IF;
 RAISE EXCEPTION 'Operação Express inválida.';
END $$;

CREATE FUNCTION private.express_caixa_resumo(p_caixa public.caixas) RETURNS jsonb
LANGUAGE sql STABLE SET search_path='' AS $$
 WITH entradas AS (
  SELECT p.forma_pagamento forma,p.valor FROM public.vendas_pagamentos p
  JOIN public.vendas v ON v.empresa_id=p.empresa_id AND v.id=p.venda_id
  WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id AND v.tipo='express'
  UNION ALL
  SELECT f.forma_pagamento,f.valor FROM public.contas_receber_recebimentos r JOIN public.contas_receber_recebimentos_formas f ON f.empresa_id=r.empresa_id AND f.recebimento_id=r.id
  WHERE r.empresa_id=p_caixa.empresa_id AND r.caixa_id=p_caixa.id
  UNION ALL
  SELECT m.forma,-m.valor FROM private.express_movimentos m WHERE m.empresa_id=p_caixa.empresa_id AND m.caixa_id=p_caixa.id AND m.tipo='estorno'
 ), formas AS(SELECT forma,sum(valor) total FROM entradas GROUP BY forma),
 movimentos AS(SELECT coalesce(sum(valor) FILTER(WHERE tipo='suprimento'),0) suprimentos,coalesce(sum(valor) FILTER(WHERE tipo='sangria'),0) sangrias FROM private.express_movimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id),
 despesas AS(SELECT coalesce(sum(p.valor),0) total,coalesce(sum((SELECT coalesce(sum(f.valor),0) FROM public.despesas_pagamentos_formas f WHERE f.empresa_id=p.empresa_id AND f.pagamento_id=p.id AND f.forma_pagamento='Dinheiro')),0) dinheiro FROM public.despesas_pagamentos p WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id)
 SELECT jsonb_build_object('tipo_caixa','EXPRESS','valor_inicial',p_caixa.valor_inicial,
 'vendas_recebidas',coalesce((SELECT sum(total) FROM formas),0)-coalesce((SELECT sum(valor_total) FROM public.contas_receber_recebimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id),0),
 'recebimentos_titulos',jsonb_build_object('total',coalesce((SELECT sum(valor_total) FROM public.contas_receber_recebimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id),0)),
 'total_recebido',coalesce((SELECT sum(total) FROM formas),0),'por_forma',coalesce((SELECT jsonb_agg(jsonb_build_object('forma',forma,'total',total)) FROM formas),'[]'),
 'suprimentos',m.suprimentos,'sangrias',m.sangrias,'saidas_contas_pagar',jsonb_build_object('total',d.total,'dinheiro',d.dinheiro),
 'saldo_dinheiro_esperado',p_caixa.valor_inicial+coalesce((SELECT total FROM formas WHERE forma='Dinheiro'),0)+m.suprimentos-m.sangrias-d.dinheiro,
 'por_origem',coalesce((SELECT jsonb_agg(x) FROM (SELECT a.origem,sum(a.total) total FROM private.express_atendimentos a WHERE a.empresa_id=p_caixa.empresa_id AND a.caixa_id=p_caixa.id AND a.venda_id IS NOT NULL AND a.estado<>'cancelado' GROUP BY a.origem) x),'[]'),
 'a_prazo',coalesce((SELECT sum(total) FROM private.express_atendimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND financeiro='prazo' AND estado<>'cancelado'),0),
 'pendentes',(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND estado IN ('aberto','aguardando','pronto')))
 FROM movimentos m CROSS JOIN despesas d;
$$;

CREATE FUNCTION private.express_proteger_fechamento() RETURNS trigger LANGUAGE plpgsql SET search_path='' AS $$
BEGIN
 IF OLD.tipo_caixa='EXPRESS' AND NEW.status='fechado' AND OLD.status<>'fechado' AND EXISTS(
 SELECT 1 FROM private.express_atendimentos WHERE empresa_id=OLD.empresa_id AND caixa_id=OLD.id AND estado IN ('aberto','aguardando','pronto')) THEN
 RAISE EXCEPTION 'Entregue ou cancele todos os atendimentos do Express antes de fechar o caixa.' USING errcode='EX001'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER express_caixa_sem_pendencias BEFORE UPDATE OF status ON public.caixas FOR EACH ROW EXECUTE FUNCTION private.express_proteger_fechamento();

CREATE FUNCTION private.express_item(p_empresa uuid,p_dados jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE p public.produtos;c private.express_produtos;x jsonb;v jsonb;ap public.produtos;pid uuid;q numeric;n integer;minimo integer;maximo integer;selecionado integer:=0;
 quantidade numeric;preco numeric;extras numeric:=0;linhas jsonb:='[]';baixas jsonb:='[]';selecoes jsonb:=coalesce(p_dados->'escolhas','[]');adicionais jsonb:=coalesce(p_dados->'extras','[]');
BEGIN
 quantidade:=(p_dados->>'quantidade')::numeric;
 IF quantidade IS NULL OR quantidade<=0 OR quantidade>9999 OR quantidade<>round(quantidade,4) THEN RAISE EXCEPTION 'Quantidade inválida.';END IF;
 SELECT * INTO p FROM public.produtos WHERE empresa_id=p_empresa AND id=(p_dados->>'produto_id')::uuid AND ativo;
 IF p.id IS NULL THEN RAISE EXCEPTION 'Produto indisponível.';END IF;
 SELECT * INTO c FROM private.express_produtos WHERE empresa_id=p_empresa AND produto_id=p.id;
 IF c.produto_id IS NOT NULL AND NOT c.ativo THEN RAISE EXCEPTION 'Produto desativado no Express.';END IF;
 IF c.produto_id IS NOT NULL AND coalesce((p_dados->>'catalogo_versao')::integer,0)<>c.versao THEN RAISE EXCEPTION 'Produto alterado. Abra a personalização novamente.';END IF;
 IF jsonb_typeof(selecoes)<>'array' OR jsonb_typeof(adicionais)<>'array' OR jsonb_array_length(selecoes)>100 OR jsonb_array_length(adicionais)>100 THEN RAISE EXCEPTION 'Escolhas inválidas.';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(selecoes||adicionais) t WHERE NOT (t ? 'produto_id') OR NOT (t ? 'quantidade')) THEN RAISE EXCEPTION 'Escolha incompleta.';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(selecoes) t GROUP BY t->>'produto_id' HAVING count(*)>1) OR EXISTS(SELECT 1 FROM jsonb_array_elements(adicionais) t GROUP BY t->>'produto_id' HAVING count(*)>1) THEN RAISE EXCEPTION 'Componente repetido.';END IF;
 IF EXISTS(SELECT 1 FROM jsonb_array_elements(selecoes) t WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(c.componentes,'[]')) z WHERE z->>'produto_id'=t->>'produto_id')) OR EXISTS(SELECT 1 FROM jsonb_array_elements(adicionais) t WHERE NOT EXISTS(SELECT 1 FROM jsonb_array_elements(coalesce(c.acrescimos,'[]')) z WHERE z->>'produto_id'=t->>'produto_id')) THEN RAISE EXCEPTION 'Escolha não permitida neste produto.';END IF;
 preco:=p.preco_venda;
 IF c.tipo IN ('combo','prato') THEN
  IF quantidade<>trunc(quantidade) THEN RAISE EXCEPTION 'Combos e pratos exigem quantidade inteira.';END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(c.componentes) LOOP
   pid:=(x->>'produto_id')::uuid;SELECT * INTO ap FROM public.produtos WHERE empresa_id=p_empresa AND id=pid AND ativo;
   IF ap.id IS NULL THEN RAISE EXCEPTION 'Componente indisponível.';END IF;
   SELECT value INTO v FROM jsonb_array_elements(selecoes) WHERE value->>'produto_id'=pid::text;
   n:=coalesce((v->>'quantidade')::integer,CASE WHEN c.tipo='prato' THEN (x->>'padrao')::integer ELSE 0 END,0);
   IF v IS NOT NULL AND (v->>'quantidade')::numeric<>n THEN RAISE EXCEPTION 'Escolha uma quantidade inteira.';END IF;
   minimo:=coalesce((x->>'minimo')::integer,0);maximo:=coalesce((x->>'maximo')::integer,c.quantidade_combo);
   IF n<minimo OR n>maximo THEN RAISE EXCEPTION 'Quantidade fora do limite de %.',ap.nome;END IF;
   selecionado:=selecionado+n;
   IF n>0 THEN
    linhas:=linhas||jsonb_build_array(jsonb_build_object('nome',ap.nome,'quantidade',n,'tipo','componente'));
    baixas:=baixas||jsonb_build_array(jsonb_build_object('produto_id',pid,'quantidade',quantidade*n*(x->>'consumo')::numeric));
   END IF;
  END LOOP;
  IF c.tipo='combo' AND selecionado<>c.quantidade_combo THEN RAISE EXCEPTION 'Complete % itens do combo.',c.quantidade_combo;END IF;
 ELSE baixas:=jsonb_build_array(jsonb_build_object('produto_id',p.id,'quantidade',quantidade)); END IF;
 FOR x IN SELECT value FROM jsonb_array_elements(coalesce(c.acrescimos,'[]')) LOOP
  pid:=(x->>'produto_id')::uuid;SELECT value INTO v FROM jsonb_array_elements(adicionais) WHERE value->>'produto_id'=pid::text;
  n:=coalesce((v->>'quantidade')::integer,0);
  IF n<0 OR n>coalesce((x->>'maximo')::integer,20) OR (v IS NOT NULL AND (v->>'quantidade')::numeric<>n) THEN RAISE EXCEPTION 'Quantidade de acréscimo inválida.';END IF;
  IF n>0 THEN
   SELECT * INTO ap FROM public.produtos WHERE empresa_id=p_empresa AND id=pid AND ativo;
   IF ap.id IS NULL THEN RAISE EXCEPTION 'Acréscimo indisponível.';END IF;
   extras:=extras+n*(x->>'preco')::numeric;
   linhas:=linhas||jsonb_build_array(jsonb_build_object('produto_id',pid,'nome',ap.nome,'quantidade',n,'tipo','acrescimo','preco',(x->>'preco')::numeric));
   baixas:=baixas||jsonb_build_array(jsonb_build_object('produto_id',pid,'quantidade',quantidade*n*(x->>'consumo')::numeric));
  END IF;
 END LOOP;
 IF length(coalesce(p_dados->>'observacao',''))>500 THEN RAISE EXCEPTION 'Observação muito longa.';END IF;
 IF extras>0 AND quantidade<>trunc(quantidade) THEN RAISE EXCEPTION 'Produtos com acréscimos exigem quantidade inteira.';END IF;
 RETURN jsonb_build_object('id',coalesce(p_dados->>'id',gen_random_uuid()::text),'produto_id',p.id,'nome',p.nome,'quantidade',quantidade,'preco',preco,'extras_unitarios',extras,'subtotal',round(quantidade*(preco+extras),2),'observacao',coalesce(p_dados->>'observacao',''),'componentes',linhas,'baixas',baixas,'solicitacao',p_dados);
END $$;

CREATE FUNCTION public.express_rpc(p_acao text,p_dados jsonb DEFAULT '{}',p_chave uuid DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE e uuid;cx public.caixas;a private.express_atendimentos;prev private.express_operacoes;res jsonb;lista jsonb;offset_n integer:=greatest(coalesce((p_dados->>'offset')::integer,0),0);termo text:=left(coalesce(p_dados->>'busca',''),100);write_op boolean;
BEGIN
 IF p_dados IS NULL OR jsonb_typeof(p_dados)<>'object' OR octet_length(p_dados::text)>180000 THEN RAISE EXCEPTION 'Solicitação Express inválida.';END IF;
 e:=private.express_exigir();
 IF p_acao IN ('caixa_abrir','caixa_fechar','movimento','finalizar','caixa','historico','imprimir','recibo') THEN PERFORM private.express_exigir('express_caixa');
 ELSIF p_acao IN ('config_salvar','produto_salvar') THEN PERFORM private.express_exigir('express_configurar');
 ELSIF p_acao='cancelar' THEN PERFORM private.express_exigir('express_cancelar');
 ELSIF p_acao IN ('abrir','lancar','pronto','entregar') THEN PERFORM private.express_exigir('express_lancar');END IF;
 write_op:=p_acao IN ('caixa_abrir','caixa_fechar','movimento','finalizar','imprimir','config_salvar','produto_salvar','abrir','lancar','pronto','entregar','cancelar');
 IF write_op THEN
  IF p_chave IS NULL THEN RAISE EXCEPTION 'Identificação da operação ausente.';END IF;
  -- Serialização curta por empresa. A restrição única continua sendo a garantia das senhas.
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':express',0));
  SELECT * INTO prev FROM private.express_operacoes WHERE empresa_id=e AND chave=p_chave;
  IF prev.chave IS NOT NULL THEN
   IF prev.acao<>p_acao OR prev.pedido<>p_dados THEN RAISE EXCEPTION 'Esta identificação já foi usada com outros dados.';END IF;
   RETURN prev.resposta;
  END IF;
  res:=private.express_operar(e,p_acao,p_dados);
  INSERT INTO private.express_operacoes(empresa_id,chave,acao,pedido,resposta) VALUES(e,p_chave,p_acao,p_dados,res);
  RETURN res;
 END IF;
 IF p_acao='contexto' THEN
  SELECT * INTO cx FROM public.caixas WHERE empresa_id=e AND tipo_caixa='EXPRESS' AND status='aberto';
  RETURN jsonb_build_object('empresa_id',e,'empresa',(SELECT nome FROM public.empresas WHERE id=e),'caixa',CASE WHEN cx.id IS NOT NULL THEN to_jsonb(cx) END,'mesas',coalesce((SELECT mesas FROM private.express_config WHERE empresa_id=e),20),
   'permissoes',jsonb_build_object('lancar',private.perm('express_lancar'),'caixa',private.perm('express_caixa'),'configurar',private.perm('express_configurar'),'cancelar',private.perm('express_cancelar')),
   'pendentes',(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=e AND estado IN ('aberto','aguardando','pronto')),
   'senhas_disponiveis',999-(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=e AND senha IS NOT NULL AND estado IN ('aguardando','pronto')));
 END IF;
 IF p_acao='catalogo' THEN
  SELECT coalesce(jsonb_agg(x),'[]') INTO lista FROM (
   SELECT p.id,p.nome,p.categoria,p.unidade_comercial,p.preco_venda,p.quantidade_estoque,coalesce(c.tipo,'simples') tipo,coalesce(c.versao,0) versao,coalesce(c.ativo,true) express_ativo,c.quantidade_combo
   FROM public.produtos p LEFT JOIN private.express_produtos c ON c.empresa_id=p.empresa_id AND c.produto_id=p.id
   WHERE p.empresa_id=e AND p.ativo AND (coalesce(c.ativo,true) OR coalesce((p_dados->>'inativos')::boolean,false)) AND (termo='' OR p.nome ILIKE '%'||termo||'%' OR p.codigo ILIKE termo||'%')
   AND (coalesce(p_dados->>'categoria','')='' OR p.categoria=p_dados->>'categoria')
   ORDER BY p.nome,p.id LIMIT 25 OFFSET offset_n
  ) x;
  RETURN jsonb_build_object('itens',lista,'categorias',(SELECT coalesce(jsonb_agg(categoria ORDER BY categoria),'[]') FROM (SELECT DISTINCT categoria FROM public.produtos WHERE empresa_id=e AND ativo AND categoria IS NOT NULL) y));
 END IF;
 IF p_acao='produto' THEN
  SELECT jsonb_build_object('id',p.id,'nome',p.nome,'preco_venda',p.preco_venda,'unidade_comercial',p.unidade_comercial,'tipo',coalesce(c.tipo,'simples'),'versao',coalesce(c.versao,0),'ativo',coalesce(c.ativo,true),'quantidade_combo',coalesce(c.quantidade_combo,1),
   'componentes',coalesce((SELECT jsonb_agg(t.value||jsonb_build_object('nome',cp.nome,'unidade',cp.unidade_comercial) ORDER BY t.n) FROM jsonb_array_elements(coalesce(c.componentes,'[]')) WITH ORDINALITY t(value,n) JOIN public.produtos cp ON cp.empresa_id=e AND cp.id=(t.value->>'produto_id')::uuid),'[]'),
   'acrescimos',coalesce((SELECT jsonb_agg(t.value||jsonb_build_object('nome',cp.nome,'unidade',cp.unidade_comercial) ORDER BY t.n) FROM jsonb_array_elements(coalesce(c.acrescimos,'[]')) WITH ORDINALITY t(value,n) JOIN public.produtos cp ON cp.empresa_id=e AND cp.id=(t.value->>'produto_id')::uuid),'[]')) INTO res
  FROM public.produtos p LEFT JOIN private.express_produtos c ON c.empresa_id=p.empresa_id AND c.produto_id=p.id WHERE p.empresa_id=e AND p.id=(p_dados->>'id')::uuid AND p.ativo;
  IF res IS NULL THEN RAISE EXCEPTION 'Produto não encontrado.';END IF;RETURN res;
 END IF;
 IF p_acao IN ('fila','historico') THEN
  SELECT coalesce(jsonb_agg(x),'[]') INTO lista FROM (
   SELECT id,origem,mesa,modalidade,cliente_nome,estado,total,CASE WHEN financeiro='prazo' THEN coalesce((SELECT CASE cr.status WHEN 'pago' THEN 'pago' WHEN 'parcialmente_pago' THEN 'parcial' ELSE 'prazo' END FROM public.contas_receber cr WHERE cr.empresa_id=e AND cr.venda_id=express_atendimentos.venda_id),'prazo') ELSE financeiro END financeiro,ordem,senha,venda_id,caixa_id,criado_em,atualizado_em,versao,
    (SELECT string_agg(value->>'nome',' · ') FROM (SELECT value FROM jsonb_array_elements(itens) LIMIT 3) y) produtos,jsonb_array_length(itens) quantidade_itens
   FROM private.express_atendimentos
   WHERE empresa_id=e AND (p_acao='historico' OR estado IN ('aberto','aguardando','pronto'))
    AND (coalesce(p_dados->>'origem','')='' OR origem=p_dados->>'origem')
    AND (termo='' OR senha::text=termo OR ordem::text=termo OR cliente_nome ILIKE '%'||termo||'%')
    AND (p_acao<>'historico' OR (criado_em>=coalesce((p_dados->>'de')::date,(now() AT TIME ZONE 'America/Sao_Paulo')::date)::timestamp AT TIME ZONE 'America/Sao_Paulo' AND criado_em<(coalesce((p_dados->>'ate')::date,(now() AT TIME ZONE 'America/Sao_Paulo')::date)+1)::timestamp AT TIME ZONE 'America/Sao_Paulo'))
   ORDER BY CASE WHEN p_acao='fila' THEN ordem END NULLS LAST,CASE WHEN p_acao='fila' THEN criado_em END,CASE WHEN p_acao='historico' THEN criado_em END DESC,id LIMIT 25 OFFSET offset_n
  ) x;RETURN jsonb_build_object('itens',lista);
 END IF;
 IF p_acao='mesas' THEN
  SELECT coalesce(jsonb_agg(jsonb_build_object('numero',n,'id',mesa_atual.id,'estado',mesa_atual.estado,'total',mesa_atual.total) ORDER BY n),'[]') INTO lista
  FROM generate_series(1,coalesce((SELECT mesas FROM private.express_config WHERE empresa_id=e),20)) n
  LEFT JOIN private.express_atendimentos mesa_atual ON mesa_atual.empresa_id=e AND mesa_atual.mesa=n AND mesa_atual.origem='mesa' AND mesa_atual.estado IN ('aberto','aguardando','pronto');RETURN lista;
 END IF;
 IF p_acao IN ('detalhe','recibo') THEN
  IF p_acao='recibo' THEN RETURN private.express_recibo(e,(p_dados->>'id')::uuid);END IF;
  SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=e AND id=(p_dados->>'id')::uuid;
  IF a.id IS NULL THEN RAISE EXCEPTION 'Atendimento não encontrado.';END IF;
  RETURN to_jsonb(a)||jsonb_build_object('financeiro',CASE WHEN a.financeiro='prazo' THEN coalesce((SELECT CASE cr.status WHEN 'pago' THEN 'pago' WHEN 'parcialmente_pago' THEN 'parcial' ELSE 'prazo' END FROM public.contas_receber cr WHERE cr.empresa_id=e AND cr.venda_id=a.venda_id),'prazo') ELSE a.financeiro END,'numero_venda',(SELECT numero_venda FROM public.vendas WHERE empresa_id=e AND id=a.venda_id));
 END IF;
 IF p_acao='clientes' THEN
  SELECT coalesce(jsonb_agg(x),'[]') INTO lista FROM (SELECT id,nome FROM public.clientes WHERE empresa_id=e AND (termo='' OR nome ILIKE '%'||termo||'%') ORDER BY nome,id LIMIT 25 OFFSET offset_n) x;RETURN lista;
 END IF;
 IF p_acao='caixa' THEN
  SELECT * INTO cx FROM public.caixas WHERE empresa_id=e AND tipo_caixa='EXPRESS' AND ((p_dados->>'id') IS NULL AND status='aberto' OR id=nullif(p_dados->>'id','')::uuid);
  SELECT coalesce(jsonb_agg(x),'[]') INTO lista FROM (SELECT id,numero,aberto_em,fechado_em,status,fechamento_resumo FROM public.caixas WHERE empresa_id=e AND tipo_caixa='EXPRESS' ORDER BY aberto_em DESC LIMIT 20 OFFSET offset_n) x;
  RETURN jsonb_build_object('caixa',CASE WHEN cx.id IS NOT NULL THEN to_jsonb(cx) END,'resumo',CASE WHEN cx.id IS NOT NULL THEN coalesce(cx.fechamento_resumo,private.express_caixa_resumo(cx)) END,'historico',lista,
   'movimentos',(SELECT coalesce(jsonb_agg(x),'[]') FROM (SELECT tipo,forma,valor,motivo,criado_em FROM private.express_movimentos WHERE empresa_id=e AND caixa_id=cx.id ORDER BY criado_em DESC LIMIT 100) x));
 END IF;
 RAISE EXCEPTION 'Consulta Express inválida.';
END $$;

CREATE FUNCTION public.admin_listar_express_modulos() RETURNS TABLE(empresa_id uuid,ativo boolean)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path='' AS $$
 SELECT em.empresa_id,em.ativo FROM public.empresa_modulos em WHERE em.modulo='express' AND public.florest_eh_admin();
$$;

REVOKE ALL ON FUNCTION public.express_rpc(text,jsonb,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.express_rpc(text,jsonb,uuid) TO authenticated;
REVOKE ALL ON FUNCTION public.admin_listar_express_modulos() FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_listar_express_modulos() TO authenticated;
DO $$ DECLARE r record;BEGIN
 FOR r IN SELECT p.oid::regprocedure assinatura FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='private' AND p.proname LIKE 'express_%' LOOP
  EXECUTE format('REVOKE ALL ON FUNCTION %s FROM PUBLIC,anon,authenticated',r.assinatura);
 END LOOP;
END $$;
-- Express: integração aditiva; preserva os ramos dos módulos existentes.

SET LOCAL lock_timeout = '3s';

SET LOCAL statement_timeout = '30s';

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.admin_configurar_modulo(uuid,text,boolean)'::regprocedure), chr(13), '')) <> '82cb488cdb8266aa012783b821ce518e' THEN RAISE EXCEPTION 'Base alterada: public.admin_configurar_modulo. Recompare antes de publicar.'; END IF; END $guard$;

CREATE OR REPLACE FUNCTION public.admin_configurar_modulo(p_empresa_id uuid, p_modulo text, p_ativo boolean)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
 IF NOT public.florest_eh_admin() THEN RAISE EXCEPTION 'Acesso negado.'; END IF;
 IF NOT EXISTS (SELECT 1 FROM public.empresas WHERE id=p_empresa_id) THEN RAISE EXCEPTION 'Empresa não encontrada.'; END IF;
 IF p_modulo NOT IN ('pet','bar','gastronomia','rotisseria','express') THEN RAISE EXCEPTION 'Módulo inválido.'; END IF;
 IF p_ativo AND p_modulo IN ('bar','gastronomia')
    AND p_empresa_id <> '8b48baee-bb29-45ac-8e4d-b9432c603f38'::uuid
    AND EXISTS(SELECT 1 FROM public.empresa_modulos em WHERE em.empresa_id=p_empresa_id AND em.modulo=CASE WHEN p_modulo='bar' THEN 'gastronomia' ELSE 'bar' END AND em.ativo)
 THEN RAISE EXCEPTION 'Uma empresa pode contratar Bar ou Gastronomia, não ambos.'; END IF;
 INSERT INTO public.empresa_modulos(empresa_id,modulo,ativo) VALUES(p_empresa_id,p_modulo,p_ativo)
 ON CONFLICT(empresa_id,modulo) DO UPDATE SET ativo=excluded.ativo;
END $function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.caixa_calcular(caixas)'::regprocedure), chr(13), '')) <> 'bb55c87945c24e233844a31c3521fb5b' THEN RAISE EXCEPTION 'Base alterada: private.caixa_calcular. Recompare antes de publicar.'; END IF; END $guard$;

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
  if p_caixa.tipo_caixa='EXPRESS' then return private.express_caixa_resumo(p_caixa); end if;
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
$function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.caixa_pode_operar(text)'::regprocedure), chr(13), '')) <> 'bfe5f4371274b3f2edf18c3ce39a5b4b' THEN RAISE EXCEPTION 'Base alterada: private.caixa_pode_operar. Recompare antes de publicar.'; END IF; END $guard$;

CREATE OR REPLACE FUNCTION private.caixa_pode_operar(p_tipo text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select case upper(btrim(coalesce(p_tipo, '')))
    when 'EXPRESS' then private.empresa_tem_modulo('express') and private.perm('express_caixa')
    when 'ROTISSERIA' then private.empresa_tem_modulo('rotisseria') and private.perm('rotisseria_caixa')
    when 'PDV' then private.perm('pdv')
    when 'GASTRONOMIA' then private.empresa_tem_modulo('gastronomia') and private.perm('gastronomia_caixa')
    when 'BAR' then private.empresa_tem_modulo('bar') and private.perm('bar_caixa')
    else false
  end;
$function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.caixa_tipo_validar(text)'::regprocedure), chr(13), '')) <> 'b8bdc9d904be50323b1b3d658c21dcef' THEN RAISE EXCEPTION 'Base alterada: private.caixa_tipo_validar. Recompare antes de publicar.'; END IF; END $guard$;

CREATE OR REPLACE FUNCTION private.caixa_tipo_validar(p_tipo text)
 RETURNS text
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare v text := upper(btrim(coalesce(p_tipo, '')));
begin
  if v not in ('PDV', 'BAR', 'GASTRONOMIA', 'ROTISSERIA', 'EXPRESS') then
    raise exception 'Tipo de caixa inválido (use PDV, BAR ou GASTRONOMIA).';
  end if;
  return v;
end;
$function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.caixa_vinculo_validar()'::regprocedure), chr(13), '')) <> 'cbed975255d816d2b4a31a461d907b6b' THEN RAISE EXCEPTION 'Base alterada: private.caixa_vinculo_validar. Recompare antes de publicar.'; END IF; END $guard$;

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
  IF tg_table_name='vendas' AND to_jsonb(new)->>'tipo'='express' THEN v_tipo:='EXPRESS'; END IF;
  IF tg_table_name='vendas_pagamentos' AND EXISTS(SELECT 1 FROM public.vendas v WHERE v.id=(to_jsonb(new)->>'venda_id')::uuid AND v.empresa_id=new.empresa_id AND v.tipo='express') THEN v_tipo:='EXPRESS'; END IF;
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
$function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.usuarios_modulos()'::regprocedure), chr(13), '')) <> 'e2e92e87019cec07a49af59bd318fa93' THEN RAISE EXCEPTION 'Base alterada: private.usuarios_modulos. Recompare antes de publicar.'; END IF; END $guard$;

CREATE OR REPLACE FUNCTION private.usuarios_modulos()
 RETURNS text[]
 LANGUAGE sql
 IMMUTABLE
 SET search_path TO ''
AS $function$
  SELECT ARRAY['express_visualizar','express_lancar','express_caixa','express_configurar','express_cancelar',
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
$function$;

DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.fiscal_emitir_nota(uuid)'::regprocedure), chr(13), '')) <> 'a0aed3907ee80b8edc1fe81f169e0716' THEN RAISE EXCEPTION 'Base alterada: public.fiscal_emitir_nota. Recompare antes de publicar.'; END IF; END $guard$;

CREATE OR REPLACE FUNCTION public.fiscal_emitir_nota(p_venda_id uuid)
 RETURNS SETOF documentos_fiscais
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not private.perm_alguma(array['fiscal','pdv']) AND NOT (private.empresa_tem_modulo('express') AND private.perm('express_caixa') AND EXISTS(SELECT 1 FROM public.vendas v WHERE v.id=p_venda_id AND v.empresa_id=private.exigir_empresa_ativa() AND v.tipo='express')) then
    raise exception 'Você não tem permissão para emitir documentos fiscais.' using errcode = '42501';
  end if;
  return query select * from private.fiscal_emitir_nota(p_venda_id);
end;
$function$;ALTER TABLE public.caixas DROP CONSTRAINT caixas_tipo_ck;
ALTER TABLE public.caixas ADD CONSTRAINT caixas_tipo_ck CHECK(tipo_caixa IN ('PDV','BAR','GASTRONOMIA','ROTISSERIA','EXPRESS'));
-- O conjunto anterior de permissões permanece válido; apenas as chaves Express são acrescentadas.
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.contas_pagar_criar(jsonb,uuid)'::regprocedure),chr(13),'')) <> '5c5cf344a0d3c206a9e7791812367f23' THEN RAISE EXCEPTION 'Base alterada: public.contas_pagar_criar'; END IF; END $guard$;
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
    OR v_origem IS NULL OR v_origem NOT IN ('PDV','BAR','GASTRONOMIA','EXPRESS') OR v_qtd IS NULL OR v_qtd NOT BETWEEN 1 AND 600
    OR (v_tipo='unica' AND v_qtd<>1) OR length(coalesce(v_obs,''))>4000 THEN
    RAISE EXCEPTION 'Confira descrição, valor positivo com duas casas, vencimento, origem e quantidade (1 a 600).';
  END IF;
  IF v_origem='EXPRESS' AND NOT private.empresa_tem_modulo('express') THEN RAISE EXCEPTION 'Express não está ativo nesta empresa.' USING errcode='42501'; END IF;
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
;
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('private.contas_receber_tipo_caixa(uuid,uuid)'::regprocedure),chr(13),'')) <> '392eee3fd69c5d73c9f1aea0ea44fba6' THEN RAISE EXCEPTION 'Base alterada: private.contas_receber_tipo_caixa'; END IF; END $guard$;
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
    CASE WHEN v.tipo='express' THEN 'EXPRESS'::text END,
    CASE WHEN v.tipo='rotisseria' THEN 'ROTISSERIA'::text END,
    CASE WHEN cx.tipo_caixa IN ('PDV','BAR') THEN cx.tipo_caixa END
  ]) AS origem(tipo)
  WHERE cr.id = p_titulo AND cr.empresa_id = p_empresa;
$function$
;
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.contas_pagar_definir_origem(uuid,text)'::regprocedure),chr(13),'')) <> '46b2183f1dac62836b1ca8b9d741e385' THEN RAISE EXCEPTION 'Base alterada: public.contas_pagar_definir_origem'; END IF; END $guard$;
CREATE OR REPLACE FUNCTION public.contas_pagar_definir_origem(p_despesa uuid, p_origem text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_d public.despesas%rowtype;
BEGIN
  IF NOT private.perm('financeiro') THEN RAISE EXCEPTION 'Sem permissão.' USING ERRCODE='42501'; END IF;
  IF p_origem IS NULL OR p_origem NOT IN ('PDV','BAR','GASTRONOMIA','EXPRESS') THEN RAISE EXCEPTION 'Informe PDV, BAR ou GASTRONOMIA.'; END IF;
  IF p_origem='EXPRESS' AND NOT private.empresa_tem_modulo('express') THEN RAISE EXCEPTION 'Express não está ativo nesta empresa.' USING errcode='42501'; END IF;
  SELECT * INTO v_d FROM public.despesas WHERE empresa_id=v_empresa AND id=p_despesa FOR UPDATE;
  IF NOT FOUND OR v_d.status='pago' OR v_d.origem_caixa IS NOT NULL OR EXISTS (
    SELECT 1 FROM public.despesas_pagamentos WHERE empresa_id=v_empresa AND despesa_id=p_despesa
  ) THEN RAISE EXCEPTION 'Conta indisponível para definição de origem.'; END IF;
  UPDATE public.despesas SET origem_caixa=p_origem WHERE empresa_id=v_empresa AND id=p_despesa;
END;
$function$
;
ALTER TABLE public.despesas DROP CONSTRAINT despesas_origem_caixa_check;
ALTER TABLE public.despesas ADD CONSTRAINT despesas_origem_caixa_check CHECK(origem_caixa IN ('PDV','BAR','GASTRONOMIA','EXPRESS'));
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.taxas_pagamento_obter()'::regprocedure),chr(13),'')) <> 'da6d1a9988d67183e578b87bcca74695' THEN RAISE EXCEPTION 'Base alterada: taxas_pagamento_obter'; END IF;END $guard$;
CREATE OR REPLACE FUNCTION public.taxas_pagamento_obter()
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid:=private.exigir_empresa_ativa(); r jsonb;
begin
 if not ((private.empresa_tem_modulo('express') and private.perm('express_caixa')) or (private.empresa_tem_modulo('gastronomia') and private.perm('gastronomia_caixa')) or private.perm('pdv') or private.perm('bar_caixa') or private.perm('financeiro')) then raise exception 'Sem permissão para consultar formas de pagamento.' using errcode='42501'; end if;
 select jsonb_build_object('id',v.id,'ativo',v.ativo,'regras',v.regras) into r from private.taxas_config c join private.taxas_versoes v on v.id=c.versao_id and v.empresa_id=c.empresa_id where c.empresa_id=e;
 return coalesce(r,'{"id":null,"ativo":false,"regras":[]}'::jsonb);
end $function$
;
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.caixa_detalhe(uuid)'::regprocedure),chr(13),'')) <> 'b610072c3e2235082249c8b1ab3a7414' THEN RAISE EXCEPTION 'Base alterada: caixa_detalhe';END IF;END $guard$;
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

  if v_caixa.tipo_caixa IN ('PDV','EXPRESS') then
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
;
DO $guard$ BEGIN IF md5(replace(pg_get_functiondef('public.caixa_listar(text,date,date,integer)'::regprocedure),chr(13),'')) <> 'd502f911747cee3ba08241e8c27d07a3' THEN RAISE EXCEPTION 'Base alterada: caixa_listar';END IF;END $guard$;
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
      from unnest(array['PDV','BAR','GASTRONOMIA','EXPRESS']) t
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
 'EXPRESS',jsonb_build_object('caixas',count(*) filter(where l.tipo_caixa='EXPRESS'),'total_recebido',coalesce(sum((l.resumo->>'total_recebido')::numeric) filter(where l.tipo_caixa='EXPRESS'),0)),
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
;
NOTIFY pgrst, 'reload schema';

COMMIT;
