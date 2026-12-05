-- Nome da empresa no cabeçalho; identificação da via separada do nome comercial.
DO $migration$
DECLARE src text;old text;replacement text;
BEGIN
 src:=pg_get_functiondef('private.rotisseria_impressao_lote(jsonb,uuid)'::regprocedure);
 old:='payload:=doc||jsonb_build_object(''empresa'',(doc->>''empresa'')||'' — VIA ''||via||'' DE ''||vias,''via'',via,''vias'',vias);';
 replacement:='payload:=doc||jsonb_build_object(''empresa'',coalesce(nullif(doc->>''empresa_nome'',''''),doc->>''empresa''),''via'',via,''vias'',vias,''itens'',jsonb_build_array(jsonb_build_object(''nome'',''VIA ''||via||'' DE ''||vias||'' — COMANDA ''||s.numero,''descritivo'',true))||(doc->''itens''));';
 IF strpos(src,old)=0 THEN RAISE EXCEPTION 'O formato da impressão mudou; revisar migração.';END IF;
 EXECUTE replace(src,old,replacement);
END $migration$;
