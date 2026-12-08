BEGIN;
SET LOCAL lock_timeout='5s';
SET LOCAL statement_timeout='60s';
DO $$BEGIN
 IF md5(pg_get_functiondef('private.express_recibo(uuid,uuid)'::regprocedure))<>'d2689f7351adeb8e32eefc5cd19d837e' OR
 md5(pg_get_functiondef('private.express_finalizar(uuid,jsonb)'::regprocedure))<>'800af18913edc0ba9b1c546adba1334c' OR
 md5(pg_get_functiondef('private.express_operar(uuid,text,jsonb)'::regprocedure))<>'8b9f328e9b87b14684fd61f23eb2a80c' OR
 md5(pg_get_functiondef('public.express_rpc(text,jsonb,uuid)'::regprocedure))<>'848c29e7e929c23d53b3a6a96a99411f' OR
 md5(pg_get_functiondef('private.express_caixa_resumo(public.caixas)'::regprocedure))<>'f811f607028807d5d84f68eab0f341f6' THEN RAISE EXCEPTION 'Base Express alterada: revisar atualização.';END IF;
END $$;
ALTER TABLE private.express_atendimentos
 ADD COLUMN desconto numeric(14,2) NOT NULL DEFAULT 0 CHECK(desconto>=0 AND desconto<=1000000000),
 ADD COLUMN acrescimo numeric(14,2) NOT NULL DEFAULT 0 CHECK(acrescimo>=0 AND acrescimo<=1000000000),
 ADD COLUMN servico numeric(14,2) NOT NULL DEFAULT 0 CHECK(servico>=0 AND servico<=1000000000);
CREATE TABLE private.express_recebimentos(
 id uuid PRIMARY KEY DEFAULT gen_random_uuid(),empresa_id uuid NOT NULL,atendimento_id uuid NOT NULL,
 formas jsonb NOT NULL CHECK(jsonb_typeof(formas)='array'),valor numeric(14,2) NOT NULL CHECK(valor>0),
 criado_em timestamptz NOT NULL DEFAULT now(),criado_por uuid NOT NULL,
 estornado boolean NOT NULL DEFAULT false,estornado_em timestamptz,estornado_por uuid,motivo text,
 FOREIGN KEY(empresa_id,atendimento_id) REFERENCES private.express_atendimentos(empresa_id,id));
ALTER TABLE private.express_recebimentos ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON private.express_recebimentos FROM PUBLIC,anon,authenticated;
CREATE INDEX express_recebimentos_atendimento ON private.express_recebimentos(empresa_id,atendimento_id);
DROP INDEX private.express_senha_ocupada;
CREATE UNIQUE INDEX express_senha_ocupada ON private.express_atendimentos(empresa_id,senha) WHERE senha IS NOT NULL AND estado IN ('aberto','aguardando','pronto');
CREATE FUNCTION private.express_reservar_senha(e uuid,c uuid) RETURNS integer LANGUAGE plpgsql SET search_path='' AS $$
DECLARE n integer;
BEGIN
 PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':express',0));
 SELECT s INTO n FROM generate_series(1,999)s
 WHERE NOT EXISTS(SELECT 1 FROM private.express_atendimentos a WHERE a.empresa_id=e AND a.senha=s AND a.estado IN ('aberto','aguardando','pronto'))
 ORDER BY EXISTS(SELECT 1 FROM private.express_atendimentos a WHERE a.empresa_id=e AND a.caixa_id=c AND a.senha=s),random() LIMIT 1;
 IF n IS NULL THEN RAISE EXCEPTION 'As 999 senhas estão reservadas. Entregue ou cancele um atendimento.' USING errcode='EX999';END IF;
 RETURN n;
END $$;
CREATE FUNCTION private.express_financeiro(e uuid,i uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $$
 SELECT jsonb_build_object('subtotal',coalesce((SELECT sum((x->>'subtotal')::numeric) FROM jsonb_array_elements(a.itens)x),0),
 'desconto',a.desconto,'acrescimo',a.acrescimo,'servico',a.servico,'total',a.total,
 'pago',CASE WHEN a.venda_id IS NULL THEN coalesce((SELECT sum(valor) FROM private.express_recebimentos r WHERE r.empresa_id=e AND r.atendimento_id=i AND NOT estornado),0) ELSE coalesce((SELECT sum(valor) FROM public.vendas_pagamentos p WHERE p.empresa_id=e AND p.venda_id=a.venda_id),0) END,
 'recebimentos',coalesce((SELECT jsonb_agg(to_jsonb(r) ORDER BY criado_em,id) FROM private.express_recebimentos r WHERE r.empresa_id=e AND r.atendimento_id=i),'[]'))
 FROM private.express_atendimentos a WHERE empresa_id=e AND id=i;
$$;
CREATE FUNCTION private.express_receber(e uuid,d jsonb) RETURNS jsonb LANGUAGE plpgsql SET search_path='' AS $$
DECLARE a private.express_atendimentos;f jsonb;pg jsonb;allpg jsonb;result jsonb;v numeric;pago numeric;subtotal numeric;des numeric;acr numeric;sv numeric;x jsonb;rid uuid;
BEGIN
 SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=e AND id=(d->>'id')::uuid FOR UPDATE;
 IF a.id IS NULL OR a.estado<>'aberto' OR a.venda_id IS NOT NULL THEN RAISE EXCEPTION 'Atendimento encerrado ou não encontrado.';END IF;
 IF a.versao<>coalesce((d->>'versao')::int,0) THEN RAISE EXCEPTION 'Atendimento atualizado em outro terminal. Clique em Atualizar.' USING errcode='40001';END IF;
 PERFORM 1 FROM public.caixas WHERE empresa_id=e AND id=a.caixa_id AND status='aberto' AND tipo_caixa='EXPRESS' FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Abra o caixa Express antes de receber.';END IF;
 f:=private.express_financeiro(e,a.id);pago:=(f->>'pago')::numeric;subtotal:=(f->>'subtotal')::numeric;
 des:=coalesce((d->>'desconto')::numeric,a.desconto);acr:=coalesce((d->>'acrescimo')::numeric,a.acrescimo);sv:=coalesce((d->>'servico')::numeric,a.servico);
 FOREACH v IN ARRAY ARRAY[des,acr,sv] LOOP
  IF v IS NULL OR v<0 OR v>1000000000 OR v<>round(v,2) THEN RAISE EXCEPTION 'Informe ajustes válidos, não negativos e com até duas casas decimais.';END IF;
 END LOOP;
 v:=round(subtotal-des+acr+sv,2);
 IF des>subtotal OR v<=0 OR v<pago THEN RAISE EXCEPTION 'Confira os ajustes e o valor já recebido.';END IF;
 UPDATE private.express_atendimentos SET desconto=des,acrescimo=acr,servico=sv,total=v WHERE empresa_id=e AND id=a.id;
 pg:=coalesce(d->'pagamentos','[]');
 IF coalesce((d->>'prazo')::boolean,false) THEN
  IF jsonb_array_length(pg)<>0 THEN RAISE EXCEPTION 'Nota a prazo recebe somente o saldo restante.';END IF;
 ELSE
  SELECT sum(valor) INTO v FROM private.venda_mista_validar_pagamentos(pg);
  IF v IS NULL OR v<=0 OR pago+v>round(subtotal-des+acr+sv,2) THEN RAISE EXCEPTION 'O valor recebido deve ser positivo e não ultrapassar o saldo.';END IF;
  INSERT INTO private.express_recebimentos(empresa_id,atendimento_id,formas,valor,criado_por) VALUES(e,a.id,pg,v,auth.uid()) RETURNING id INTO rid;
  pago:=pago+v;
 END IF;
 SELECT coalesce(jsonb_agg(x.value ORDER BY r.criado_em,r.id,x.ord),'[]') INTO allpg FROM private.express_recebimentos r CROSS JOIN LATERAL jsonb_array_elements(r.formas) WITH ORDINALITY x(value,ord) WHERE r.empresa_id=e AND r.atendimento_id=a.id AND NOT r.estornado;
 IF jsonb_array_length(allpg)>10 THEN RAISE EXCEPTION 'Limite de 10 formas por atendimento. Estorne um recebimento antes de continuar.';END IF;
 IF pago=round(subtotal-des+acr+sv,2) OR coalesce((d->>'prazo')::boolean,false) THEN
  result:=private.express_finalizar(e,d||jsonb_build_object('pagamentos',allpg));
  RETURN result||jsonb_build_object('concluido',true);
 END IF;
 UPDATE private.express_atendimentos SET versao=versao+1,atualizado_em=now() WHERE empresa_id=e AND id=a.id;
 RETURN jsonb_build_object('id',a.id,'senha',a.senha,'concluido',false,'financeiro',private.express_financeiro(e,a.id));
END $$;
CREATE OR REPLACE FUNCTION private.express_finalizar(p_empresa uuid, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
DECLARE a private.express_atendimentos;cx public.caixas;it jsonb;comp jsonb;r record;pg jsonb:=coalesce(p_dados->'pagamentos','[]');
 cliente uuid:=nullif(p_dados->>'cliente_id','')::uuid;prazo boolean:=coalesce((p_dados->>'prazo')::boolean,false);venc date:=((date_trunc('month',now() AT TIME ZONE 'America/Sao_Paulo') + interval '1 month')::date);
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
 total_pg:=0;
 IF jsonb_array_length(pg)>0 THEN
  SELECT coalesce(sum(valor),0),CASE WHEN count(DISTINCT forma_pagamento)=1 THEN min(forma_pagamento) ELSE 'dividido' END INTO total_pg,forma FROM private.venda_mista_validar_pagamentos(pg);
 END IF;
 IF prazo THEN
  IF cliente IS NULL OR total_pg>=a.total THEN RAISE EXCEPTION 'Selecione o cliente e confira o saldo da nota a prazo.';END IF;
  forma:='Nota a Prazo';
 ELSIF round(total_pg,2)<>a.total THEN RAISE EXCEPTION 'Os pagamentos devem somar o total da conta.';END IF;
 -- Cada caixa começa em 001; a numeração comercial do ERP é preservada.
 SELECT coalesce(max(ordem),0)+1 INTO ord FROM private.express_atendimentos WHERE empresa_id=p_empresa AND caixa_id=cx.id;
 senha_n:=a.senha;
 IF senha_n IS NULL AND a.origem IN ('pdv','pedido') THEN senha_n:=private.express_reservar_senha(p_empresa,cx.id);END IF;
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
 IF total_itens-a.desconto+a.acrescimo+a.servico<>a.total THEN RAISE EXCEPTION 'Divergência nos itens da venda. Nada foi registrado.';END IF;
 IF prazo THEN
  INSERT INTO public.contas_receber(empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por)
  VALUES(p_empresa,cliente,vid,'nota_prazo',a.total-total_pg,a.total-total_pg,venc,auth.uid()) RETURNING id INTO titulo;
 END IF;
 IF total_pg>0 THEN
  INSERT INTO public.vendas_pagamentos(empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,caixa_id)
  SELECT p_empresa,vid,forma_pagamento,valor,ordem,auth.uid(),cx.id FROM private.venda_mista_validar_pagamentos(pg);
  FOR r IN SELECT id,ordem FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=vid LOOP PERFORM private.taxas_registrar('pdv',r.id,pg->(r.ordem-1)); END LOOP;
 END IF;
 UPDATE private.express_atendimentos SET venda_id=vid,ordem=ord,senha=senha_n,cliente_id=cliente,financeiro=CASE WHEN prazo THEN 'prazo' ELSE 'pago' END,estado='aguardando',atualizado_em=now(),versao=versao+1 WHERE id=a.id;
 RETURN jsonb_build_object('id',a.id,'venda_id',vid,'numero_venda',n,'senha',senha_n,'ordem',ord,'titulo_id',titulo,'total',a.total);
END $function$;
CREATE OR REPLACE FUNCTION private.express_operar(p_empresa uuid, p_acao text, p_dados jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
#variable_conflict use_column
<<operar>>
DECLARE a private.express_atendimentos;cx public.caixas;cfg private.express_produtos;res jsonb;r record;x jsonb;z jsonb;it jsonb;prod public.produtos;lista jsonb:='[]';extras jsonb:='[]';total numeric;tipo text;lim integer;vers integer;id uuid;num integer;motivo text;novo text;contado numeric;movs jsonb;
BEGIN
 IF p_acao='receber' THEN RETURN private.express_receber(p_empresa,p_dados);END IF;
 IF p_acao='estornar' THEN
  SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=p_empresa AND private.express_atendimentos.id=(p_dados->>'id')::uuid FOR UPDATE;
  IF a.id IS NULL OR a.estado<>'aberto' OR a.venda_id IS NOT NULL THEN RAISE EXCEPTION 'Estorno parcial disponível somente para atendimento em aberto.';END IF;
  PERFORM 1 FROM public.caixas WHERE empresa_id=p_empresa AND public.caixas.id=a.caixa_id AND status='aberto' FOR UPDATE;IF NOT FOUND THEN RAISE EXCEPTION 'Caixa fechado.';END IF;
  IF length(btrim(coalesce(p_dados->>'motivo',''))) NOT BETWEEN 3 AND 300 THEN RAISE EXCEPTION 'Informe o motivo do estorno.';END IF;
  UPDATE private.express_recebimentos SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),motivo=p_dados->>'motivo' WHERE empresa_id=p_empresa AND atendimento_id=a.id AND private.express_recebimentos.id=(p_dados->>'recebimento_id')::uuid AND NOT estornado;
  IF NOT FOUND THEN RAISE EXCEPTION 'Recebimento já estornado ou não encontrado.';END IF;
  UPDATE private.express_atendimentos SET versao=versao+1,atualizado_em=now() WHERE empresa_id=p_empresa AND private.express_atendimentos.id=a.id;RETURN jsonb_build_object('id',a.id);
 END IF;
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
  IF a.origem IN ('pdv','pedido') THEN UPDATE private.express_atendimentos SET senha=private.express_reservar_senha(p_empresa,cx.id) WHERE empresa_id=p_empresa AND private.express_atendimentos.id=a.id RETURNING * INTO a;END IF;
  RETURN jsonb_build_object('id',a.id,'senha',a.senha);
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
 IF p_acao='finalizar' THEN
  IF EXISTS(SELECT 1 FROM private.express_recebimentos WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT estornado) THEN RAISE EXCEPTION 'Há recebimentos parciais. Use a tela de recebimento para quitar o saldo.';END IF;
  RETURN private.express_finalizar(p_empresa,p_dados);END IF;
 IF p_acao='imprimir' THEN
  lim:=coalesce((p_dados->>'vias')::integer,1);
  IF lim NOT BETWEEN 1 AND 2 THEN RAISE EXCEPTION 'Escolha uma ou duas vias.';END IF;
  lista:='[]'::jsonb;
  FOR num IN 1..lim LOOP
   res:=private.express_recibo(p_empresa,a.id);
   res:=jsonb_set(res,'{itens}',jsonb_build_array(jsonb_build_object('nome',CASE WHEN num=1 THEN 'VIA DO CLIENTE' ELSE 'VIA DO ESTABELECIMENTO' END,'descritivo',true))||(res->'itens'));
   id:=private.impressao_job_criar(p_empresa,'caixa','recibo','express:recibo:'||a.id||':'||(p_dados->>'chave_impressao')::uuid||CASE WHEN num=1 THEN '' ELSE ':via2' END,'Express — Venda '||a.ordem||' — Via '||num,res,auth.uid());
   lista:=lista||jsonb_build_array(id);
  END LOOP;
  RETURN jsonb_build_object('job_id',id,'job_ids',lista,'vias',lim,'impressora_configurada',EXISTS(SELECT 1 FROM public.impressao_destino_impressora WHERE empresa_id=p_empresa AND destino_codigo='caixa'));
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
  total:=total-a.desconto+a.acrescimo+a.servico;
  IF total<0 OR total<coalesce((private.express_financeiro(p_empresa,a.id)->>'pago')::numeric,0) THEN RAISE EXCEPTION 'Os itens não podem ficar abaixo do valor já recebido.';END IF;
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
  IF a.estado='entregue' THEN RAISE EXCEPTION 'Pedido entregue: disponível somente para consulta no Histórico.';END IF;
  IF a.estado='cancelado' THEN RETURN jsonb_build_object('ok',true);END IF;
  motivo:=btrim(coalesce(p_dados->>'motivo',''));
  IF length(motivo)<3 OR length(motivo)>300 THEN RAISE EXCEPTION 'Informe o motivo do cancelamento.';END IF;
  IF EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND status='autorizada') THEN RAISE EXCEPTION 'Cancele o documento fiscal no Fiscal antes de cancelar esta venda.';END IF;
  IF EXISTS(SELECT 1 FROM public.contas_receber WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND saldo_aberto<>valor_original AND status<>'cancelado') THEN RAISE EXCEPTION 'Estorne os recebimentos da nota a prazo antes de cancelar a venda.';END IF;
  IF a.venda_id IS NULL THEN UPDATE private.express_recebimentos SET estornado=true,estornado_em=now(),estornado_por=auth.uid(),motivo=operar.motivo WHERE empresa_id=p_empresa AND atendimento_id=a.id AND NOT estornado;END IF;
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
END $function$;
CREATE OR REPLACE FUNCTION private.express_caixa_resumo(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH entradas AS (
  SELECT x->>'forma_pagamento' forma,(x->>'valor')::numeric valor FROM private.express_recebimentos r JOIN private.express_atendimentos a ON a.empresa_id=r.empresa_id AND a.id=r.atendimento_id CROSS JOIN LATERAL jsonb_array_elements(r.formas)x WHERE r.empresa_id=p_caixa.empresa_id AND a.caixa_id=p_caixa.id AND a.venda_id IS NULL AND a.estado<>'cancelado' AND NOT r.estornado
  UNION ALL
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
 'a_prazo',coalesce((SELECT sum(cr.valor_original) FROM public.contas_receber cr JOIN private.express_atendimentos a ON a.empresa_id=cr.empresa_id AND a.venda_id=cr.venda_id WHERE a.empresa_id=p_caixa.empresa_id AND a.caixa_id=p_caixa.id AND a.financeiro='prazo' AND a.estado<>'cancelado' AND cr.status<>'cancelado'),0),
 'pendentes',(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND estado IN ('aberto','aguardando','pronto')))
 FROM movimentos m CROSS JOIN despesas d;
$function$;
CREATE OR REPLACE FUNCTION public.express_rpc(p_acao text, p_dados jsonb DEFAULT '{}'::jsonb, p_chave uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
DECLARE e uuid;cx public.caixas;a private.express_atendimentos;prev private.express_operacoes;res jsonb;lista jsonb;offset_n integer:=greatest(coalesce((p_dados->>'offset')::integer,0),0);termo text:=left(coalesce(p_dados->>'busca',''),100);write_op boolean;
BEGIN
 IF p_dados IS NULL OR jsonb_typeof(p_dados)<>'object' OR octet_length(p_dados::text)>180000 THEN RAISE EXCEPTION 'Solicitação Express inválida.';END IF;
 e:=private.express_exigir();
 IF p_acao IN ('caixa_abrir','caixa_fechar','movimento','finalizar','receber','caixa','historico','imprimir','recibo') THEN PERFORM private.express_exigir('express_caixa');
 ELSIF p_acao IN ('config_salvar','produto_salvar') THEN PERFORM private.express_exigir('express_configurar');
 ELSIF p_acao IN ('cancelar','estornar') THEN PERFORM private.express_exigir('express_cancelar');
 ELSIF p_acao IN ('abrir','lancar','pronto','entregar') THEN PERFORM private.express_exigir('express_lancar');END IF;
 write_op:=p_acao IN ('caixa_abrir','caixa_fechar','movimento','finalizar','receber','estornar','imprimir','config_salvar','produto_salvar','abrir','lancar','pronto','entregar','cancelar');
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
   'senhas_disponiveis',999-(SELECT count(*) FROM private.express_atendimentos WHERE empresa_id=e AND senha IS NOT NULL AND estado IN ('aberto','aguardando','pronto')));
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
   SELECT id,origem,mesa,modalidade,cliente_nome,estado,total,CASE WHEN financeiro='prazo' THEN coalesce((SELECT CASE cr.status WHEN 'pago' THEN 'pago' WHEN 'parcialmente_pago' THEN 'parcial' ELSE 'prazo' END FROM public.contas_receber cr WHERE cr.empresa_id=e AND cr.venda_id=express_atendimentos.venda_id),'prazo') ELSE CASE WHEN financeiro='pendente' AND EXISTS(SELECT 1 FROM private.express_recebimentos rr WHERE rr.empresa_id=e AND rr.atendimento_id=express_atendimentos.id AND NOT rr.estornado) THEN 'parcial' ELSE financeiro END END financeiro,ordem,senha,venda_id,caixa_id,criado_em,atualizado_em,versao,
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
  RETURN to_jsonb(a)||jsonb_build_object('saldo_express',private.express_financeiro(e,a.id),'financeiro',CASE WHEN a.financeiro='prazo' THEN coalesce((SELECT CASE cr.status WHEN 'pago' THEN 'pago' WHEN 'parcialmente_pago' THEN 'parcial' ELSE 'prazo' END FROM public.contas_receber cr WHERE cr.empresa_id=e AND cr.venda_id=a.venda_id),'prazo') ELSE CASE WHEN a.financeiro='pendente' AND coalesce((private.express_financeiro(e,a.id)->>'pago')::numeric,0)>0 THEN 'parcial' ELSE a.financeiro END END,'numero_venda',(SELECT numero_venda FROM public.vendas WHERE empresa_id=e AND id=a.venda_id));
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
END $function$;

CREATE OR REPLACE FUNCTION private.express_recibo(p_empresa uuid, p_id uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SET search_path TO ''
AS $function$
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
 IF a.financeiro='prazo' THEN pag:=pag||jsonb_build_array(jsonb_build_object('forma','Nota a Prazo — a receber','valor',(SELECT coalesce(sum(valor_original),0) FROM public.contas_receber WHERE empresa_id=p_empresa AND venda_id=a.venda_id AND status<>'cancelado')));END IF;
 IF a.desconto>0 THEN linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','Desconto: R$ '||a.desconto,'descritivo',true));END IF;
 IF a.acrescimo>0 THEN linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','Acréscimo: R$ '||a.acrescimo,'descritivo',true));END IF;
 IF a.servico>0 THEN linhas:=linhas||jsonb_build_array(jsonb_build_object('nome','Taxa de serviço: R$ '||a.servico,'descritivo',true));END IF;
 RETURN jsonb_build_object('versao',1,'tipo','recibo','empresa',empresa,'setor','EXPRESS','venda',(SELECT numero_venda FROM public.vendas WHERE id=a.venda_id),'senha',a.senha,'ordem',a.ordem,'origem',a.origem,'mesa',a.mesa,'data_hora',to_char(a.criado_em AT TIME ZONE 'America/Sao_Paulo','DD/MM/YYYY HH24:MI'),'itens',linhas,'total',a.total,'pagamentos',pag,'cancelada',a.estado='cancelado');
END $function$;
CREATE FUNCTION public.express_fiscal_contexto(p_venda_id uuid,p_empresa_id uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE a private.express_atendimentos;v public.vendas;pago numeric;prazo numeric;
BEGIN
 SELECT * INTO a FROM private.express_atendimentos WHERE empresa_id=p_empresa_id AND venda_id=p_venda_id;
 SELECT * INTO v FROM public.vendas WHERE empresa_id=p_empresa_id AND id=p_venda_id AND cancelada_em IS NULL;
 IF a.id IS NULL OR v.id IS NULL OR a.estado NOT IN ('aguardando','pronto','entregue') THEN RAISE EXCEPTION 'Conclua o recebimento antes de emitir.';END IF;
 SELECT coalesce(sum(valor),0) INTO pago FROM public.vendas_pagamentos WHERE empresa_id=p_empresa_id AND venda_id=p_venda_id;
 SELECT coalesce(sum(valor_original),0) INTO prazo FROM public.contas_receber WHERE empresa_id=p_empresa_id AND venda_id=p_venda_id AND status<>'cancelado';
 IF pago+prazo<>v.total OR a.total<>v.total THEN RAISE EXCEPTION 'Totais do Express divergentes.';END IF;
 RETURN jsonb_build_object('desconto',a.desconto,'outros',a.acrescimo+a.servico,'total',a.total,'a_prazo',prazo);
END $$;
REVOKE ALL ON FUNCTION public.express_fiscal_contexto(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.express_fiscal_contexto(uuid,uuid) TO service_role;
REVOKE ALL ON FUNCTION private.express_reservar_senha(uuid,uuid),private.express_financeiro(uuid,uuid),private.express_receber(uuid,jsonb) FROM PUBLIC,anon,authenticated;
-- Reservar senhas também para rascunhos ainda abertos, preservando as existentes.
DO $$DECLARE a record;BEGIN
 FOR a IN SELECT id,empresa_id,caixa_id FROM private.express_atendimentos WHERE origem IN ('pdv','pedido') AND estado='aberto' AND senha IS NULL ORDER BY empresa_id,criado_em,id FOR UPDATE LOOP
  UPDATE private.express_atendimentos SET senha=private.express_reservar_senha(a.empresa_id,a.caixa_id) WHERE id=a.id;
 END LOOP;
END $$;
NOTIFY pgrst,'reload schema';
COMMIT;
