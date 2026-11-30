
BEGIN;
SET LOCAL lock_timeout = '5s';
SET LOCAL statement_timeout = '30s';
CREATE OR REPLACE FUNCTION public.bar_mesas_juntar(p_mesa_origem_id uuid, p_mesa_destino_numero integer)
RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE
 v_empresa uuid := private.exigir_empresa_ativa();
 v_destino_id uuid; v_origem public.bar_mesas%ROWTYPE; v_destino public.bar_mesas%ROWTYPE;
 v_co public.bar_comandas%ROWTYPE; v_cd public.bar_comandas%ROWTYPE;
 v_lock record; v_saldo_o record; v_saldo_d record; v_saldo_f record;
 v_itens jsonb; v_pagamentos jsonb; v_qtd integer;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(ARRAY['bar_mesas','bar_caixa']::text[]) THEN
   RAISE EXCEPTION 'Sem permissão para juntar mesas do Bar.' USING ERRCODE='42501';
 END IF;
 IF p_mesa_origem_id IS NULL OR p_mesa_destino_numero IS NULL OR p_mesa_destino_numero<=0 THEN
   RAISE EXCEPTION 'Informe as mesas de origem e destino.';
 END IF;
 SELECT id INTO v_destino_id FROM public.bar_mesas WHERE empresa_id=v_empresa AND numero=p_mesa_destino_numero;
 IF v_destino_id IS NULL OR v_destino_id=p_mesa_origem_id THEN
   RAISE EXCEPTION 'Escolha uma mesa de destino diferente e existente.';
 END IF;
 FOR v_lock IN SELECT id FROM public.bar_mesas WHERE empresa_id=v_empresa AND id IN (p_mesa_origem_id,v_destino_id) ORDER BY id FOR UPDATE LOOP NULL; END LOOP;
 SELECT * INTO v_origem FROM public.bar_mesas WHERE empresa_id=v_empresa AND id=p_mesa_origem_id;
 SELECT * INTO v_destino FROM public.bar_mesas WHERE empresa_id=v_empresa AND id=v_destino_id;
 IF v_origem.status IS DISTINCT FROM 'ocupada' OR v_destino.status IS DISTINCT FROM 'ocupada'
 OR v_origem.comanda_atual_id IS NULL OR v_destino.comanda_atual_id IS NULL THEN
   RAISE EXCEPTION 'Para juntar, as duas mesas precisam estar ocupadas com comandas abertas.';
 END IF;
 FOR v_lock IN SELECT id FROM public.bar_comandas WHERE empresa_id=v_empresa AND id IN (v_origem.comanda_atual_id,v_destino.comanda_atual_id) ORDER BY id FOR UPDATE LOOP NULL; END LOOP;
 SELECT * INTO v_co FROM public.bar_comandas WHERE id=v_origem.comanda_atual_id AND empresa_id=v_empresa;
 SELECT * INTO v_cd FROM public.bar_comandas WHERE id=v_destino.comanda_atual_id AND empresa_id=v_empresa;
 IF v_co.status IS DISTINCT FROM 'aberta' OR v_cd.status IS DISTINCT FROM 'aberta'
 OR v_co.mesa_id IS DISTINCT FROM v_origem.id OR v_cd.mesa_id IS DISTINCT FROM v_destino.id
 OR v_co.venda_id IS NOT NULL OR v_cd.venda_id IS NOT NULL THEN
   RAISE EXCEPTION 'Comanda inconsistente, encerrada ou com venda vinculada. Junção bloqueada.';
 END IF;
 IF EXISTS (SELECT 1 FROM public.bar_pedidos_itens WHERE empresa_id=v_empresa AND comanda_id=v_co.id AND item_venda_id IS NOT NULL)
 OR EXISTS (SELECT 1 FROM public.bar_pagamentos WHERE empresa_id=v_empresa AND comanda_id=v_co.id AND venda_id IS NOT NULL) THEN
   RAISE EXCEPTION 'A mesa de origem possui itens ou pagamentos vinculados a uma venda. Junção bloqueada.';
 END IF;
 SELECT * INTO v_saldo_o FROM private.bar_comanda_saldo_calcular(v_co.id,v_empresa);
 SELECT * INTO v_saldo_d FROM private.bar_comanda_saldo_calcular(v_cd.id,v_empresa);
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'pedido_id',pedido_id,'produto_id',produto_id)), '[]'::jsonb)
 INTO v_itens FROM public.bar_pedidos_itens WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 SELECT coalesce(jsonb_agg(jsonb_build_object('id',id,'total',total,'estornado',estornado,'criado_em',criado_em)), '[]'::jsonb)
 INTO v_pagamentos FROM public.bar_pagamentos WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_pedidos SET comanda_id=v_cd.id,mesa_id=v_destino.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 GET DIAGNOSTICS v_qtd = ROW_COUNT;
 UPDATE public.bar_pedidos_itens SET comanda_id=v_cd.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_pagamentos SET comanda_id=v_cd.id WHERE empresa_id=v_empresa AND comanda_id=v_co.id;
 UPDATE public.bar_comandas SET desconto=coalesce(desconto,0)+coalesce(v_co.desconto,0),
 acrescimo=coalesce(acrescimo,0)+coalesce(v_co.acrescimo,0),
 taxa_servico=coalesce(taxa_servico,0)+coalesce(v_co.taxa_servico,0)
 WHERE empresa_id=v_empresa AND id=v_cd.id;
 SELECT * INTO v_saldo_f FROM private.bar_comanda_saldo_calcular(v_cd.id,v_empresa);
 IF abs(v_saldo_f.saldo-(v_saldo_o.saldo+v_saldo_d.saldo))>0.01
 OR abs(v_saldo_f.total_pago-(v_saldo_o.total_pago+v_saldo_d.total_pago))>0.01
 OR abs(v_saldo_f.total_itens_consumido-(v_saldo_o.total_itens_consumido+v_saldo_d.total_itens_consumido))>0.01 THEN
   RAISE EXCEPTION 'Conferência financeira da junção falhou; nenhuma alteração será aplicada.';
 END IF;
 UPDATE public.bar_comandas SET status='fechada',fechada_em=now() WHERE empresa_id=v_empresa AND id=v_co.id;
 UPDATE public.bar_mesas SET pessoas_atual=coalesce(v_destino.pessoas_atual,0)+coalesce(v_origem.pessoas_atual,0)
 WHERE empresa_id=v_empresa AND id=v_destino.id;
 UPDATE public.bar_mesas SET status='livre',comanda_atual_id=NULL,pessoas_atual=0,aberta_em=NULL
 WHERE empresa_id=v_empresa AND id=v_origem.id;
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,detalhes)
 VALUES(v_empresa,'mesas_juntadas',v_destino.id,v_cd.id,v_co.id,auth.uid(),
 jsonb_build_object('origem_id',v_origem.id,'origem_numero',v_origem.numero,
 'origem_comanda_id',v_co.id,'destino_id',v_destino.id,'destino_numero',v_destino.numero,
 'destino_comanda_id',v_cd.id,'itens',v_itens,'pagamentos',v_pagamentos,
 'total_consumido_origem',v_saldo_o.total_itens_consumido,'total_pago_origem',v_saldo_o.total_pago,
 'saldo_origem',v_saldo_o.saldo,'pedidos_transferidos',v_qtd));
 RETURN jsonb_build_object('sucesso',true,'origem',v_origem.numero,'destino',v_destino.numero,
 'comanda_id',v_cd.id,'saldo_restante',v_saldo_f.saldo);
END;
$fn$;
REVOKE ALL ON FUNCTION public.bar_mesas_juntar(uuid,integer) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.bar_mesas_juntar(uuid,integer) TO authenticated,service_role;

CREATE OR REPLACE FUNCTION public.bar_mesa_juncoes_listar(p_comanda_id uuid)
RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO ''
AS $fn$
DECLARE v_empresa uuid:=private.exigir_empresa_ativa(); v_result jsonb;
BEGIN
 IF NOT private.empresa_tem_modulo('bar') OR NOT private.perm_alguma(ARRAY['bar_visualizar','bar_mesas','bar_pedidos','bar_caixa']::text[]) THEN
   RAISE EXCEPTION 'Sem permissão para consultar junções.' USING ERRCODE='42501';
 END IF;
 IF NOT EXISTS (SELECT 1 FROM public.bar_comandas WHERE empresa_id=v_empresa AND id=p_comanda_id) THEN
   RAISE EXCEPTION 'Comanda não encontrada.';
 END IF;
 SELECT coalesce(jsonb_agg(jsonb_build_object('criado_em',e.criado_em,'criado_por',e.criado_por,
 'detalhes',e.detalhes) ORDER BY e.criado_em),'[]'::jsonb) INTO v_result
 FROM public.bar_eventos e WHERE e.empresa_id=v_empresa AND e.comanda_id=p_comanda_id AND e.tipo='mesas_juntadas';
 RETURN v_result;
END;
$fn$;
REVOKE ALL ON FUNCTION public.bar_mesa_juncoes_listar(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.bar_mesa_juncoes_listar(uuid) TO authenticated,service_role;
COMMIT;
