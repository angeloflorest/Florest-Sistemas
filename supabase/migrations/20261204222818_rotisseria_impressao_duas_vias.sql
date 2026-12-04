-- Uma solicitação gera um job independente por via, compatível com o agente 1.2.0.
CREATE OR REPLACE FUNCTION private.rotisseria_impressao_lote(p_dados jsonb,p_chave uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $fn$
DECLARE e uuid:=private.exigir_empresa_ativa();s private.rotisseria_sessoes;c private.rotisseria_config;doc jsonb;ids jsonb:='[]';job uuid;via int;vias int:=coalesce((p_dados->>'vias')::int,1);key uuid:=nullif(p_dados->>'chave','')::uuid;payload jsonb;title text;
BEGIN
 IF NOT private.empresa_tem_modulo('rotisseria') OR NOT private.perm('rotisseria_visualizar') OR NOT (private.perm('rotisseria_lancar') OR private.perm('rotisseria_caixa')) THEN RAISE EXCEPTION 'Sem permissão para imprimir na Rotisseria.' USING errcode='42501'; END IF;
 IF vias NOT BETWEEN 1 AND 2 THEN RAISE EXCEPTION 'Escolha uma ou duas vias.';END IF;
 SELECT * INTO s FROM private.rotisseria_sessoes WHERE empresa_id=e AND (id=nullif(p_dados->>'id','')::uuid OR venda_id=nullif(p_dados->>'venda_id','')::uuid) AND estado IN ('aberta','concluida') FOR SHARE;
 IF s.id IS NULL THEN RAISE EXCEPTION 'Comanda ou venda não encontrada nesta empresa.';END IF;
 doc:=private.rotisseria_rpc('imprimir_comanda',jsonb_build_object('id',s.id,'canal','navegador'),p_chave);
 doc:=doc||jsonb_build_object('recibo_quitado',s.estado='concluida','venda',CASE WHEN s.venda_id IS NOT NULL THEN (SELECT numero_venda FROM public.vendas WHERE id=s.venda_id AND empresa_id=e) ELSE NULL END);
 IF p_dados->>'canal'='navegador' THEN RETURN doc;END IF;
 IF p_dados->>'canal' IS DISTINCT FROM 'impressora' OR key IS NULL THEN RAISE EXCEPTION 'Escolha o canal e informe a chave do envio.';END IF;
 SELECT * INTO c FROM private.rotisseria_config WHERE empresa_id=e;
 IF c.impressora_id IS NULL OR NOT EXISTS(SELECT 1 FROM public.impressoras WHERE empresa_id=e AND id=c.impressora_id AND ativa) THEN RAISE EXCEPTION 'Selecione a impressora Bematech nas Configurações da Rotisseria. Ela deve estar instalada e detectada pelo Print Agent do cliente.';END IF;
 IF jsonb_array_length(doc->'itens')>200 THEN RAISE EXCEPTION 'Para mais de 200 linhas, use a impressão pelo navegador.';END IF;
 FOR via IN 1..vias LOOP
  title:=CASE WHEN s.estado='concluida' THEN 'Comprovante' ELSE 'Comanda' END||' '||s.numero||' — VIA '||via||' DE '||vias;
  payload:=doc||jsonb_build_object('empresa',(doc->>'empresa')||' — VIA '||via||' DE '||vias,'via',via,'vias',vias);
  job:=private.impressao_job_criar(e,'caixa','recibo','rotisseria:lote:'||s.id||':'||key||':'||vias||':'||via,title,payload,auth.uid());ids:=ids||jsonb_build_array(job);
 END LOOP;
 RETURN jsonb_build_object('job_ids',ids,'vias',vias,'enfileirado',true);
END $fn$;
REVOKE ALL ON FUNCTION private.rotisseria_impressao_lote(jsonb,uuid) FROM PUBLIC,anon,authenticated;
CREATE OR REPLACE FUNCTION public.rotisseria_rpc(p_acao text,p_dados jsonb DEFAULT '{}',p_chave uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE sql SECURITY DEFINER SET search_path='' AS $fn$
 SELECT CASE WHEN p_acao='impressao_lote' THEN private.rotisseria_impressao_lote(p_dados,p_chave) WHEN p_acao IN ('pagamentos_contexto','ajustar','estornar','receber') THEN private.rotisseria_recebimento_completo(p_acao,p_dados,p_chave) ELSE private.rotisseria_rpc(p_acao,p_dados,p_chave) END
$fn$;
