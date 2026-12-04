-- Rotisseria: recebimento parcial, discriminação, ajustes e estorno autorizado.
BEGIN;

DO $$ BEGIN IF md5(pg_get_functiondef('public.rotisseria_rpc(text,jsonb,uuid)'::regprocedure))<>'cc419911fb547f91671fc8cc73da7fb4' THEN RAISE EXCEPTION 'A função public.rotisseria_rpc mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('private.rotisseria_saldo(uuid,uuid)'::regprocedure))<>'91b7c3528b63a40e7c9ec6835e311800' THEN RAISE EXCEPTION 'A função private.rotisseria_saldo mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('private.rotisseria_caixa_resumo(public.caixas)'::regprocedure))<>'198cabc2d85159813b9d2ec217adbae6' THEN RAISE EXCEPTION 'A função private.rotisseria_caixa_resumo mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('private.rotisseria_consolidar(uuid,uuid)'::regprocedure))<>'a62d1d56986dd60a9cf9e0f68328d496' THEN RAISE EXCEPTION 'A função private.rotisseria_consolidar mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('private.rotisseria_receber(jsonb,uuid)'::regprocedure))<>'acd27d5e9b77230ee7867ff2fe8472c9' THEN RAISE EXCEPTION 'A função private.rotisseria_receber mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('private.rotisseria_rpc(text,jsonb,uuid)'::regprocedure))<>'f0a0b9161166df2ad88e164686cafb6c' THEN RAISE EXCEPTION 'A função private.rotisseria_rpc mudou; revisar esta migração.'; END IF; END $$;

DO $$ BEGIN IF md5(pg_get_functiondef('public.florest_autorizacao_emitir(uuid,uuid,text,uuid,jsonb)'::regprocedure))<>'9f052d3077f099d7363ea01ad0aeb3f2' THEN RAISE EXCEPTION 'A função public.florest_autorizacao_emitir mudou; revisar esta migração.'; END IF; END $$;

ALTER TABLE private.rotisseria_sessoes
 ADD COLUMN desconto numeric(14,2) NOT NULL DEFAULT 0 CHECK(desconto>=0 AND desconto<100000000000),
 ADD COLUMN acrescimo numeric(14,2) NOT NULL DEFAULT 0 CHECK(acrescimo>=0 AND acrescimo<100000000000),
 ADD COLUMN servico_percentual numeric(7,4) NOT NULL DEFAULT 0 CHECK(servico_percentual BETWEEN 0 AND 100),
 ADD COLUMN taxa_entrega numeric(14,2) NOT NULL DEFAULT 0 CHECK(taxa_entrega>=0 AND taxa_entrega<100000000000);
ALTER TABLE private.rotisseria_pagamentos
 ADD COLUMN estornado boolean NOT NULL DEFAULT false,
 ADD COLUMN estornado_em timestamptz,
 ADD COLUMN estornado_por uuid,
 ADD COLUMN motivo text;
CREATE OR REPLACE FUNCTION private.rotisseria_financeiro(p_id uuid,p_empresa uuid)
RETURNS jsonb LANGUAGE sql STABLE SET search_path='' AS $fn$
 WITH bruto AS (SELECT coalesce(sum(subtotal),0) subtotal FROM private.rotisseria_itens WHERE sessao_id=p_id AND empresa_id=p_empresa AND NOT cancelado),
 valores AS (SELECT b.subtotal,s.desconto,s.acrescimo,s.servico_percentual,round(b.subtotal*s.servico_percentual/100,2) servico,s.taxa_entrega FROM bruto b JOIN private.rotisseria_sessoes s ON s.id=p_id AND s.empresa_id=p_empresa)
 SELECT jsonb_build_object('subtotal',subtotal,'desconto',desconto,'acrescimo',acrescimo,'servico_percentual',servico_percentual,'servico',servico,'entrega',taxa_entrega,'total',subtotal-desconto+acrescimo+servico+taxa_entrega) FROM valores
$fn$;
REVOKE ALL ON FUNCTION private.rotisseria_financeiro(uuid,uuid) FROM PUBLIC,anon,authenticated;


CREATE OR REPLACE FUNCTION private.rotisseria_saldo(p_sessao uuid, p_empresa uuid)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH consumo AS(SELECT (private.rotisseria_financeiro(p_sessao,p_empresa)->>'total')::numeric total),
 recebimentos AS(SELECT coalesce(sum(valor) FILTER(WHERE forma<>'Nota a Prazo'),0) pago,coalesce(sum(valor) FILTER(WHERE forma='Nota a Prazo'),0) prazo FROM private.rotisseria_pagamentos WHERE empresa_id=p_empresa AND sessao_id=p_sessao AND NOT estornado)
 SELECT jsonb_build_object('total',c.total,'total_pago',CASE WHEN s.estado='concluida' AND NOT EXISTS(SELECT 1 FROM private.rotisseria_pagamentos WHERE empresa_id=p_empresa AND sessao_id=p_sessao) THEN coalesce((SELECT sum(valor) FROM public.vendas_pagamentos WHERE empresa_id=p_empresa AND venda_id=s.venda_id),0) ELSE r.pago END,'total_a_prazo',r.prazo,'saldo',CASE WHEN s.estado='concluida' THEN 0 ELSE greatest(0,c.total-r.pago-r.prazo) END,
 'financeiro',private.rotisseria_financeiro(p_sessao,p_empresa),'pagamentos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',p.id,'forma',p.forma,'valor',p.valor,'troco',p.troco,'criado_em',p.criado_em,'estornado',p.estornado,'motivo',p.motivo,'metadados',p.metadados) ORDER BY p.criado_em,p.id),'[]') FROM private.rotisseria_pagamentos p WHERE empresa_id=p_empresa AND sessao_id=p_sessao)) FROM consumo c CROSS JOIN recebimentos r JOIN private.rotisseria_sessoes s ON s.empresa_id=p_empresa AND s.id=p_sessao
$function$
;

CREATE OR REPLACE FUNCTION private.rotisseria_caixa_resumo(p_caixa caixas)
 RETURNS jsonb
 LANGUAGE sql
 STABLE
 SET search_path TO ''
AS $function$
 WITH movimentos AS (
 SELECT p.forma,p.valor FROM private.rotisseria_pagamentos p WHERE p.empresa_id=p_caixa.empresa_id AND p.caixa_id=p_caixa.id AND p.forma<>'Nota a Prazo' AND NOT p.estornado
 UNION ALL
 SELECT vp.forma_pagamento,vp.valor FROM public.vendas_pagamentos vp JOIN public.vendas v ON v.id=vp.venda_id AND v.empresa_id=vp.empresa_id WHERE vp.empresa_id=p_caixa.empresa_id AND vp.caixa_id=p_caixa.id AND v.tipo='rotisseria' AND v.cancelada_em IS NULL AND NOT EXISTS(SELECT 1 FROM private.rotisseria_pagamentos p WHERE p.empresa_id=v.empresa_id AND p.id=vp.id)
 UNION ALL
 SELECT f.forma_pagamento,f.valor FROM public.contas_receber_recebimentos r JOIN public.contas_receber_recebimentos_formas f ON f.empresa_id=r.empresa_id AND f.recebimento_id=r.id WHERE r.empresa_id=p_caixa.empresa_id AND r.caixa_id=p_caixa.id
 ), agrupado AS(SELECT forma,sum(valor) total,count(*) qtd FROM movimentos GROUP BY forma)
 SELECT jsonb_build_object('tipo_caixa','ROTISSERIA','valor_inicial',p_caixa.valor_inicial,'total_recebido',coalesce(sum(total),0),'por_forma',coalesce(jsonb_agg(jsonb_build_object('forma',forma,'total',total,'qtd',qtd)),'[]'),'saldo_dinheiro_esperado',p_caixa.valor_inicial+coalesce(sum(total) FILTER(WHERE forma='Dinheiro'),0),'qtd_operacoes',coalesce(sum(qtd),0),
 'total_a_prazo',(SELECT coalesce(sum(valor),0) FROM private.rotisseria_pagamentos WHERE empresa_id=p_caixa.empresa_id AND caixa_id=p_caixa.id AND forma='Nota a Prazo' AND NOT estornado)) FROM agrupado;
$function$
;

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
 SELECT * INTO last_pay FROM private.rotisseria_pagamentos WHERE empresa_id=e AND sessao_id=s.id AND NOT estornado ORDER BY (solicitacao->>'versao')::bigint DESC,criado_em DESC,id DESC LIMIT 1;
 IF last_pay.id IS NULL THEN RAISE EXCEPTION 'Comanda sem recebimentos.'; END IF;
 SELECT * INTO c FROM public.caixas WHERE empresa_id=e AND id=last_pay.caixa_id;
 consumo:=(saldo->>'total')::numeric;cliente:=s.cliente_id;cpf:=s.cpf_nota;forma:=last_pay.forma;valor:=last_pay.valor;venc:=nullif(last_pay.solicitacao->>'vencimento','')::date;
 IF (saldo->>'total_pago')::numeric+(saldo->>'total_a_prazo')::numeric<>consumo THEN RAISE EXCEPTION 'Consumo e pagamentos divergentes.'; END IF;
 v_resultado:=jsonb_build_object('finalizada',true,'total',consumo,'total_pago',(saldo->>'total_pago')::numeric,'saldo',0);
  IF s.venda_id IS NULL THEN
  INSERT INTO public.contadores_venda AS cv(empresa_id,ultimo_numero) VALUES(e,1) ON CONFLICT(empresa_id) DO UPDATE SET ultimo_numero=cv.ultimo_numero+1 RETURNING ultimo_numero INTO n;
  -- Operational ledger retains each receipt's actual shift. The core sale can span shifts.
  INSERT INTO public.vendas(empresa_id,numero_venda,cliente_id,forma_pagamento,total,tipo,criado_por,cpf_nota)
  VALUES(e,n,cliente,CASE WHEN (SELECT count(DISTINCT x.forma) FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id AND NOT x.estornado)>1 THEN 'dividido' ELSE forma END,consumo,'rotisseria',u,cpf) RETURNING id INTO vid;
  INSERT INTO public.itens_venda(empresa_id,venda_id,produto_id,quantidade,preco_unitario) SELECT e,vid,produto_id,quantidade,preco FROM private.rotisseria_itens WHERE empresa_id=e AND sessao_id=s.id AND NOT cancelado ORDER BY criado_em,id;
  ELSE
   vid:=s.venda_id;SELECT numero_venda INTO n FROM public.vendas WHERE id=vid AND empresa_id=e;
   UPDATE public.vendas SET total=consumo,forma_pagamento=CASE WHEN (SELECT count(DISTINCT x.forma) FROM private.rotisseria_pagamentos x WHERE x.empresa_id=e AND x.sessao_id=s.id AND NOT x.estornado)>1 THEN 'dividido' ELSE forma END WHERE id=vid AND empresa_id=e;
  END IF;
  INSERT INTO public.vendas_pagamentos(id,empresa_id,venda_id,forma_pagamento,valor,ordem,criado_por,criado_em)
  SELECT x.id,e,vid,x.forma,x.valor,row_number() OVER(ORDER BY x.criado_em,x.id),x.criado_por,x.criado_em FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id AND forma<>'Nota a Prazo' AND NOT x.estornado ON CONFLICT(id) DO NOTHING;
  FOR r IN SELECT x.id,x.metadados FROM private.rotisseria_pagamentos x WHERE empresa_id=e AND sessao_id=s.id AND forma<>'Nota a Prazo' AND NOT x.estornado LOOP PERFORM private.taxas_registrar('pdv',r.id,r.metadados); END LOOP;
  IF forma='Nota a Prazo' THEN
   INSERT INTO public.contas_receber(empresa_id,cliente_id,venda_id,origem,valor_original,saldo_aberto,vencimento,criado_por) VALUES(e,cliente,vid,'nota_prazo',valor,valor,venc,u) RETURNING id INTO titulo;
  END IF;
  v_resultado:=v_resultado||jsonb_build_object('finalizada',true,'venda_id',vid,'numero_venda',n,'titulo_id',titulo,'valor_a_receber',CASE WHEN forma='Nota a Prazo' THEN valor ELSE 0 END);
  UPDATE private.rotisseria_sessoes SET estado='concluida',finalizado_em=now(),venda_id=vid,caixa_id=c.id,pagamento_resultado=v_resultado WHERE empresa_id=e AND id=s.id;

 RETURN v_resultado;
END $function$
;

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
 IF p_acao IN ('config_salvar','abrir_comanda','nome_comanda') THEN PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria-config',0)); END IF;
 SELECT * INTO cfg FROM private.rotisseria_config WHERE empresa_id=e;
 IF NOT FOUND THEN cfg.quantidade:=5;cfg.destaques:=10;cfg.produtos:='[]'; END IF;
 SELECT EXISTS(SELECT 1 FROM private.rotisseria_dispositivo d WHERE d.empresa_id=e AND d.token=p_chave AND d.usuario_id=u) INTO dispositivo;
 IF p_acao='contexto' THEN
  catalogo:=nullif(p_dados->>'config_em','')::timestamptz IS DISTINCT FROM cfg.atualizado_em OR cfg.atualizado_em IS NULL;
  SELECT coalesce(jsonb_agg(jsonb_build_object('numero',g.numero,'id',s.id,'nome_atendimento',s.nome_atendimento,'versao',s.versao,'criado_em',s.criado_em,'total',coalesce((private.rotisseria_financeiro(s.id,e)->>'total')::numeric,0),'itens',coalesce(x.itens,0),'saldo',coalesce((private.rotisseria_saldo(s.id,e)->>'saldo')::numeric,0)) ORDER BY g.numero),'[]') INTO arr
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
  IF NOT private.perm('rotisseria_caixa') OR (p_acao<>'receber' AND NOT dispositivo) THEN RAISE EXCEPTION 'Sem permissão ou dispositivo autorizado para esta operação de caixa.' USING errcode='42501'; END IF;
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
 
 ELSIF p_acao='nome_comanda' THEN
  IF NOT private.perm('rotisseria_lancar') THEN
    RAISE EXCEPTION 'Sem permissão para editar o nome da comanda.' USING errcode='42501';
  END IF;
  n := (p_dados->>'numero')::int;
  IF n IS NULL OR n NOT BETWEEN 1 AND cfg.quantidade THEN
    RAISE EXCEPTION 'Número de comanda inválido.';
  END IF;
  IF length(btrim(p_dados->>'nome')) > 80 THEN
    RAISE EXCEPTION 'O nome deve ter até 80 caracteres.';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria:'||n::text,0));
  SELECT * INTO s FROM private.rotisseria_sessoes
   WHERE empresa_id=e AND numero=n AND origem='comanda' AND estado='aberta'
   FOR UPDATE;
  IF s.id IS DISTINCT FROM (p_dados->>'id')::uuid THEN
    RAISE EXCEPTION 'A comanda mudou. Atualize a tela e tente novamente.';
  END IF;
  IF s.id IS NULL THEN
    IF nullif(btrim(p_dados->>'nome'),'') IS NULL THEN RETURN '{}'::jsonb; END IF;
    INSERT INTO private.rotisseria_sessoes(empresa_id,numero,criado_por,nome_atendimento)
    VALUES(e,n,u,btrim(p_dados->>'nome')) RETURNING * INTO s;
  ELSE
    UPDATE private.rotisseria_sessoes SET nome_atendimento=nullif(btrim(p_dados->>'nome'),'')
     WHERE id=s.id AND empresa_id=e RETURNING * INTO s;
  END IF;
  result := to_jsonb(s);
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
  IF s.venda_id IS NOT NULL THEN RAISE EXCEPTION 'Venda consolidada: regularize os recebimentos antes de alterar os produtos.'; END IF;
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
  IF (private.rotisseria_financeiro(s.id,e)->>'total')::numeric < (private.rotisseria_saldo(s.id,e)->>'total_pago')::numeric THEN RAISE EXCEPTION 'O total não pode ficar menor que o recebido. Ajuste ou estorne antes de cancelar.'; END IF;
  UPDATE private.rotisseria_sessoes SET versao=versao+1 WHERE empresa_id=e AND id=s.id;
 ELSIF p_acao='detalhe' THEN
  SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND id=(p_dados->>'id')::uuid;
  IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada.'; END IF;
  RETURN to_jsonb(s)||private.rotisseria_saldo(s.id,e)||jsonb_build_object('itens',(SELECT coalesce(jsonb_agg(to_jsonb(i) ORDER BY criado_em,id),'[]') FROM private.rotisseria_itens i WHERE empresa_id=e AND sessao_id=s.id),'total',(private.rotisseria_financeiro(s.id,e)->>'total')::numeric);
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
;

CREATE OR REPLACE FUNCTION public.florest_autorizacao_emitir(p_solicitante uuid, p_autorizador uuid, p_operacao text, p_alvo uuid, p_parametros jsonb)
 RETURNS uuid
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare e uuid; token uuid;
begin
 select p.empresa_id into e from public.perfis p join public.empresas em on em.id=p.empresa_id
 where p.id=p_solicitante and p.ativo and em.status_conta='aprovado' and not em.bloqueado;
 if e is null or not exists(select 1 from public.perfis where id=p_autorizador and empresa_id=e and ativo and papel='proprietario') then raise exception 'Autorização inválida.' using errcode='42501'; end if;
 if p_operacao not in ('bar_item_cancelar','bar_mesa_cancelar','bar_comanda_cancelar','bar_pedido_cancelar','gastronomia_cancelar','gastronomia_estornar','rotisseria_estornar') or p_alvo is null then raise exception 'Operação inválida.'; end if;
 if p_operacao like 'bar_%' and not exists(select 1 from public.empresa_modulos where empresa_id=e and modulo='bar' and ativo) then raise exception 'Módulo Bar não contratado.'; end if;
 if p_operacao like 'gastronomia_%' and not exists(select 1 from public.empresa_modulos where empresa_id=e and modulo='gastronomia' and ativo) then raise exception 'Módulo Gastronomia não contratado.'; end if;
 if p_operacao='rotisseria_estornar' and not exists(select 1 from public.empresa_modulos where empresa_id=e and modulo='rotisseria' and ativo) then raise exception 'Módulo Rotisseria não contratado.'; end if;
 insert into private.florest_autorizacoes(empresa_id,solicitante_id,autorizador_id,operacao,alvo_id,parametros)
 values(e,p_solicitante,p_autorizador,p_operacao,p_alvo,coalesce(p_parametros,'{}')) returning florest_autorizacoes.token into token;
 return token;
end $function$
;

CREATE OR REPLACE FUNCTION private.rotisseria_recebimento_completo(p_acao text,p_dados jsonb,p_chave uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
#variable_conflict use_column
DECLARE e uuid:=private.exigir_empresa_ativa();u uuid:=auth.uid();s private.rotisseria_sessoes;p private.rotisseria_pagamentos;
 f jsonb;r jsonb;x jsonb;it private.rotisseria_itens;paid numeric;amount numeric;chosen numeric:=0;items jsonb:='[]';
 auth private.florest_autorizacoes;rec record;motivo text:=btrim(coalesce(p_dados->>'motivo',''));
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') OR NOT private.perm('rotisseria_caixa') THEN RAISE EXCEPTION 'Sem permissão para receber na Rotisseria.' USING errcode='42501'; END IF;
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE id=(p_dados->>'id')::uuid AND empresa_id=e FOR UPDATE;
 IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda não encontrada nesta empresa.'; END IF;
 IF p_acao='receber' THEN
  SELECT * INTO p FROM private.rotisseria_pagamentos WHERE empresa_id=e AND chave=(p_dados->>'chave')::uuid;
  IF p.id IS NOT NULL THEN
   IF p.estornado THEN RAISE EXCEPTION 'Recebimento estornado. Inicie um novo pagamento.'; END IF;
   IF p.sessao_id<>s.id OR (p.solicitacao-'metadados') IS DISTINCT FROM (p_dados-'chave'-'metadados') OR (p.solicitacao#>'{metadados,taxas}') IS DISTINCT FROM (p_dados#>'{metadados,taxas}') THEN RAISE EXCEPTION 'Chave já usada com outros dados.'; END IF;
   RETURN private.rotisseria_rpc('receber',p.solicitacao||jsonb_build_object('chave',p.chave),p_chave);
  END IF;
 END IF;
 IF p_acao IN ('receber','ajustar','estornar') AND (p_dados->>'versao')::bigint IS DISTINCT FROM s.versao THEN RAISE EXCEPTION 'A comanda mudou. Confira o saldo atualizado.' USING errcode='40001'; END IF;
 IF p_acao='pagamentos_contexto' THEN
  RETURN jsonb_build_object('taxas',public.taxas_pagamento_obter(),'itens',(SELECT coalesce(jsonb_agg(to_jsonb(z) ORDER BY z.criado_em,z.item_id),'[]') FROM (
   SELECT i.id item_id,i.nome,i.criado_em,i.cancelado,i.subtotal limite,coalesce((SELECT sum((x->>'valor')::numeric) FROM private.rotisseria_pagamentos pg CROSS JOIN LATERAL jsonb_array_elements(coalesce(pg.metadados->'produtos','[]')) x WHERE pg.empresa_id=e AND pg.sessao_id=s.id AND NOT pg.estornado AND (x->>'item_id')::uuid=i.id),0) pago FROM private.rotisseria_itens i WHERE i.empresa_id=e AND i.sessao_id=s.id
  ) z));
 ELSIF p_acao='ajustar' THEN
  IF s.estado<>'aberta' OR s.venda_id IS NOT NULL THEN RAISE EXCEPTION 'Ajustes disponíveis somente antes de consolidar a venda.'; END IF;
  IF EXISTS(SELECT 1 FROM private.rotisseria_pagamentos WHERE empresa_id=e AND sessao_id=s.id AND NOT estornado) AND coalesce((p_dados->>'servico_percentual')::numeric,s.servico_percentual)<>s.servico_percentual THEN RAISE EXCEPTION 'Estorne os recebimentos antes de alterar o percentual de serviço.'; END IF;
  UPDATE private.rotisseria_sessoes SET desconto=coalesce((p_dados->>'desconto')::numeric,desconto),acrescimo=coalesce((p_dados->>'acrescimo')::numeric,acrescimo),servico_percentual=coalesce((p_dados->>'servico_percentual')::numeric,servico_percentual),taxa_entrega=CASE WHEN solicitante->>'modalidade'='entrega' THEN coalesce((p_dados->>'taxa_entrega')::numeric,taxa_entrega) ELSE 0 END,versao=versao+1 WHERE id=s.id AND empresa_id=e;
  f:=private.rotisseria_financeiro(s.id,e);r:=private.rotisseria_saldo(s.id,e);
  IF (f->>'desconto')::numeric>(f->>'subtotal')::numeric OR (f->>'total')::numeric<0 OR (f->>'total')::numeric<(r->>'total_pago')::numeric+(r->>'total_a_prazo')::numeric THEN RAISE EXCEPTION 'O total não pode ficar menor que o recebido.'; END IF;
  IF (r->>'saldo')::numeric=0 AND (f->>'total')::numeric>0 THEN r:=private.rotisseria_consolidar(s.id,e); END IF;
 ELSIF p_acao='estornar' THEN
  IF length(motivo)<3 OR length(motivo)>500 THEN RAISE EXCEPTION 'Informe o motivo do estorno (3 a 500 caracteres).'; END IF;
  SELECT * INTO p FROM private.rotisseria_pagamentos WHERE id=(p_dados->>'pagamento_id')::uuid AND empresa_id=e AND sessao_id=s.id FOR UPDATE;
  IF p.id IS NULL OR p.estornado THEN RAISE EXCEPTION 'Pagamento indisponível para estorno.'; END IF;
  IF p.forma='Nota a Prazo' OR EXISTS(SELECT 1 FROM public.contas_receber WHERE empresa_id=e AND venda_id=s.venda_id) THEN RAISE EXCEPTION 'Regularize a nota a prazo pelo Financeiro antes de alterar esta venda.'; END IF;
  PERFORM 1 FROM public.caixas WHERE id=p.caixa_id AND empresa_id=e AND status='aberto' FOR SHARE;
  IF NOT FOUND THEN RAISE EXCEPTION 'O caixa original já foi fechado. Estorno administrativo deve ser tratado separadamente.'; END IF;
  IF EXISTS(SELECT 1 FROM public.documentos_fiscais WHERE empresa_id=e AND venda_id=s.venda_id AND status IN ('processando','autorizada')) THEN RAISE EXCEPTION 'Regularize o documento fiscal antes de estornar.'; END IF;
  IF s.origem='comanda' THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(e::text||':rotisseria:'||s.numero::text,0));
   IF EXISTS(SELECT 1 FROM private.rotisseria_sessoes WHERE empresa_id=e AND numero=s.numero AND origem='comanda' AND estado='aberta' AND id<>s.id) THEN RAISE EXCEPTION 'A comanda já está em outro atendimento. Trate este estorno administrativamente.'; END IF;
  END IF;
  auth:=private.florest_autorizacao_consumir((p_dados->>'token')::uuid,u,'rotisseria_estornar',p.id,jsonb_build_object('motivo',motivo));
  IF auth.empresa_id IS DISTINCT FROM e OR auth.transacao IS DISTINCT FROM txid_current() THEN RAISE EXCEPTION 'Autorização já utilizada.' USING errcode='42501'; END IF;
  UPDATE private.rotisseria_pagamentos SET estornado=true,estornado_em=now(),estornado_por=u,motivo=btrim(p_dados->>'motivo') WHERE id=p.id AND empresa_id=e;
  DELETE FROM public.vendas_pagamentos WHERE id=p.id AND empresa_id=e;
  UPDATE private.taxas_pagamentos SET ativo=false WHERE empresa_id=e AND origem='pdv' AND pagamento_id=p.id;
  FOR rec IN SELECT DISTINCT data FROM private.taxas_pagamentos WHERE empresa_id=e AND origem='pdv' AND pagamento_id=p.id LOOP PERFORM private.taxas_consolidar(e,rec.data); END LOOP;
  UPDATE private.rotisseria_sessoes SET estado='aberta',versao=versao+1 WHERE id=s.id AND empresa_id=e;
 ELSIF p_acao='receber' THEN
  IF length(coalesce(p_dados->>'observacao',''))>200 THEN RAISE EXCEPTION 'Observação deve ter até 200 caracteres.'; END IF;
  IF jsonb_typeof(coalesce(p_dados->'produtos_selecionados','[]')) IS DISTINCT FROM 'array' OR jsonb_array_length(coalesce(p_dados->'produtos_selecionados','[]'))>200 THEN RAISE EXCEPTION 'Seleção inválida de produtos.'; END IF;
  IF (SELECT count(*)<>count(DISTINCT v->>'item_id') FROM jsonb_array_elements(coalesce(p_dados->'produtos_selecionados','[]')) v) THEN RAISE EXCEPTION 'Produto repetido na seleção.'; END IF;
  FOR x IN SELECT value FROM jsonb_array_elements(coalesce(p_dados->'produtos_selecionados','[]')) ORDER BY value->>'item_id' LOOP
   SELECT * INTO it FROM private.rotisseria_itens WHERE id=(x->>'item_id')::uuid AND empresa_id=e AND sessao_id=s.id AND NOT cancelado;
   IF it.id IS NULL THEN RAISE EXCEPTION 'Produto não pertence à comanda ou foi cancelado.'; END IF;
   SELECT coalesce(sum((v->>'valor')::numeric),0) INTO paid FROM private.rotisseria_pagamentos pg CROSS JOIN LATERAL jsonb_array_elements(coalesce(pg.metadados->'produtos','[]')) v WHERE pg.empresa_id=e AND pg.sessao_id=s.id AND NOT pg.estornado AND (v->>'item_id')::uuid=it.id;
   amount:=(x->>'valor')::numeric;
   IF amount IS NULL OR amount<=0 OR amount>it.subtotal-paid OR amount<>round(amount,2) THEN RAISE EXCEPTION 'Confira o valor selecionado de %.',it.nome; END IF;
   chosen:=chosen+amount;items:=items||jsonb_build_array(jsonb_build_object('item_id',it.id,'nome',it.nome,'valor',amount));
  END LOOP;
  IF jsonb_array_length(items)>0 AND (chosen<>(p_dados->>'valor')::numeric OR chosen>(private.rotisseria_saldo(s.id,e)->>'saldo')::numeric) THEN RAISE EXCEPTION 'A seleção deve corresponder ao valor e respeitar o saldo financeiro.'; END IF;
  RETURN private.rotisseria_rpc('receber',jsonb_set(p_dados,'{metadados}',coalesce(p_dados->'metadados','{}')||jsonb_build_object('produtos',items,'observacao',coalesce(p_dados->>'observacao',''))),p_chave);
 ELSE RAISE EXCEPTION 'Operação de recebimento inválida.';
 END IF;
 INSERT INTO public.rotisseria_sinais(empresa_id) VALUES(e) ON CONFLICT(empresa_id) DO UPDATE SET revisao=public.rotisseria_sinais.revisao+1;
 RETURN private.rotisseria_rpc('detalhe',jsonb_build_object('id',s.id),p_chave);
END $fn$;
REVOKE ALL ON FUNCTION private.rotisseria_recebimento_completo(text,jsonb,uuid) FROM PUBLIC,anon,authenticated;

CREATE OR REPLACE FUNCTION public.rotisseria_rpc(p_acao text,p_dados jsonb DEFAULT '{}',p_chave uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
 SELECT CASE WHEN p_acao IN ('pagamentos_contexto','ajustar','estornar','receber') THEN private.rotisseria_recebimento_completo(p_acao,p_dados,p_chave) ELSE private.rotisseria_rpc(p_acao,p_dados,p_chave) END
$fn$;
REVOKE ALL ON FUNCTION public.rotisseria_rpc(text,jsonb,uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.rotisseria_rpc(text,jsonb,uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.rotisseria_fiscal_contexto(p_venda_id uuid,p_empresa_id uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE s private.rotisseria_sessoes;f jsonb;r jsonb;v public.vendas;
BEGIN
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=p_empresa_id AND venda_id=p_venda_id;
 SELECT * INTO v FROM public.vendas WHERE id=p_venda_id AND empresa_id=p_empresa_id;
 IF s.id IS NULL OR v.id IS NULL OR s.estado<>'concluida' OR v.cancelada_em IS NOT NULL THEN RAISE EXCEPTION 'Comanda não quitada ou venda indisponível.'; END IF;
 f:=private.rotisseria_financeiro(s.id,p_empresa_id);r:=private.rotisseria_saldo(s.id,p_empresa_id);
 IF (f->>'total')::numeric<>v.total OR (r->>'total_pago')::numeric+(r->>'total_a_prazo')::numeric<>v.total THEN RAISE EXCEPTION 'Totais da Rotisseria divergentes.'; END IF;
 RETURN jsonb_build_object('desconto',(f->>'desconto')::numeric,'outros',(f->>'acrescimo')::numeric+(f->>'servico')::numeric+(f->>'entrega')::numeric,'total',v.total);
END $fn$;
REVOKE ALL ON FUNCTION public.rotisseria_fiscal_contexto(uuid,uuid) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.rotisseria_fiscal_contexto(uuid,uuid) TO service_role;
COMMIT;
