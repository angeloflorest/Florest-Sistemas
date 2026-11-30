BEGIN;
DO $do$
DECLARE src text; dst text;
BEGIN
 src:=pg_get_functiondef('public.bar_mesas_juntar(uuid,integer)'::regprocedure);
 IF position('INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,detalhes)' in src)=0 THEN
   RAISE EXCEPTION 'Definição de junção mudou; não aplicar sem revisão.';
 END IF;
 dst:=replace(src,
 ' INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,detalhes)',
 ' -- Preserva a origem original mesmo quando uma mesa já incorporou outra anteriormente.
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,criado_em,detalhes)
 SELECT v_empresa,''mesas_juntadas'',v_destino.id,v_cd.id,e.referencia_id,e.criado_por,e.criado_em,e.detalhes
 FROM public.bar_eventos e WHERE e.empresa_id=v_empresa AND e.comanda_id=v_co.id AND e.tipo=''mesas_juntadas'';
 INSERT INTO public.bar_eventos(empresa_id,tipo,mesa_id,comanda_id,referencia_id,criado_por,detalhes)');
 IF dst=src THEN RAISE EXCEPTION 'Nenhuma alteração reconhecida.'; END IF;
 EXECUTE dst;
END $do$;
COMMIT;
