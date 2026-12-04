-- Receber depende do operador autorizado e da empresa, sem vinculação de computador.
-- Conserva os corpos atuais e altera somente as verificações apontadas abaixo.
DO $migration$
DECLARE src text; old text; replacement text;
BEGIN
 src:=pg_get_functiondef('private.rotisseria_receber(jsonb,uuid)'::regprocedure);
 old:=' OR NOT EXISTS(SELECT 1 FROM private.rotisseria_dispositivo d WHERE empresa_id=e AND token=p_dispositivo AND usuario_id=u)';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'Verificação do recebimento mudou; revisar migração.'; END IF;
 src:=replace(src,old,'');
 src:=replace(src,'Recebimento disponível somente no caixa da Rotisseria.','Sem permissão para receber na Rotisseria.');
 EXECUTE src;
 src:=pg_get_functiondef('private.rotisseria_rpc(text,jsonb,uuid)'::regprocedure);
 old:='IF NOT dispositivo OR NOT private.perm(''rotisseria_caixa'') THEN RAISE EXCEPTION ''Recebimentos e caixa são exclusivos do dispositivo definido como Caixa da Rotisseria.'' USING errcode=''42501''; END IF;';
 replacement:='IF NOT private.perm(''rotisseria_caixa'') OR (p_acao<>''receber'' AND NOT dispositivo) THEN RAISE EXCEPTION ''Sem permissão ou dispositivo autorizado para esta operação de caixa.'' USING errcode=''42501''; END IF;';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'Verificação do caixa mudou; revisar migração.'; END IF;
 src:=replace(src,old,replacement);
 EXECUTE src;
 src:=pg_get_functiondef('public.taxas_pagamento_obter()'::regprocedure);
 old:='if not (';
 replacement:='if not ((private.empresa_tem_modulo(''rotisseria'') and private.perm(''rotisseria_visualizar'') and private.perm(''rotisseria_caixa'')) or ';
 IF strpos(src,old)=0 OR strpos(src,'private.perm(''rotisseria_caixa'')')>0 THEN RAISE EXCEPTION 'Permissões das taxas mudaram; revisar migração.'; END IF;
 EXECUTE replace(src,old,replacement);
END $migration$;
