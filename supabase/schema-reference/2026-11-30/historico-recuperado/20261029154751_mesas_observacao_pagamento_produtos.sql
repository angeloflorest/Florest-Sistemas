DO $mig$
DECLARE original text; revised text; old_fragment text := '''recebimentos'',(SELECT coalesce(jsonb_agg(to_jsonb(x)),''[]'') FROM private.mesas_produtos_recebimentos(p_modulo,p_atendimento_id,e) x)'; new_fragment text := '''recebimentos'',(SELECT coalesce(jsonb_agg(to_jsonb(x) || jsonb_build_object(''observacao'',coalesce((SELECT d.pedido->>''observacao'' FROM private.mesas_pagamentos_produtos d WHERE d.empresa_id=e AND d.modulo=p_modulo AND d.atendimento_id=p_atendimento_id AND d.pagamento_id=x.id LIMIT 1),''''))),''[]'') FROM private.mesas_produtos_recebimentos(p_modulo,p_atendimento_id,e) x)';
BEGIN
 SELECT pg_get_functiondef(p.oid) INTO original FROM pg_proc p JOIN pg_namespace n ON n.oid=p.pronamespace WHERE n.nspname='public' AND p.proname='mesas_pagamento_produtos';
 IF original IS NULL OR position(old_fragment in original)=0 THEN RAISE EXCEPTION 'Trecho esperado da consulta nao encontrado; migracao cancelada'; END IF;
 revised:=replace(original,old_fragment,new_fragment);
 EXECUTE revised;
END $mig$;
