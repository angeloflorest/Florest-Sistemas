-- Timeout de contingência permanece pendente e exige consulta antes de nova transmissão.
CREATE OR REPLACE FUNCTION public.nfce_direta_operar(p_acao text, p_empresa uuid, p_documento uuid, p_dados jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare n private.nfce_direta_documentos; d public.documentos_fiscais; r jsonb; v_token uuid; v_situacao text; v_status text; v_tp text; v_amb text; v_mod text;
begin
  select * into d from public.documentos_fiscais where id=p_documento and empresa_id=p_empresa and tipo_documento in ('nfce','nfe') for update;
  if not found then raise exception 'Documento fiscal indisponível.'; end if;
  select * into n from private.nfce_direta_documentos where documento_id=p_documento and empresa_id=p_empresa for update;
  if p_acao='obter' then return case when n.documento_id is null then null else to_jsonb(n) end; end if;
  if p_acao='iniciar' then
    if n.documento_id is not null then return jsonb_build_object('iniciado',false,'documento',to_jsonb(n)); end if;
    if d.status<>'processando' or not exists(select 1 from public.configuracoes_fiscais where empresa_id=p_empresa and nfce_motor='conector_supabase' and nfce_ambiente in ('homologacao','producao')) then
      raise exception 'Emissão pelo conector não habilitada.';
    end if;
    if coalesce(d.retorno_provedor#>>'{emissao_tentativa,situacao}','') not in ('em_curso','liberada_para_reenvio') then raise exception 'Tentativa pendente. Consulte antes de emitir.'; end if;
    v_tp := coalesce(p_dados->>'tpAmb', case when (select nfce_ambiente from public.configuracoes_fiscais where empresa_id=p_empresa)='producao' then '1' else '2' end);
    v_amb := case when v_tp='1' then 'producao' else 'homologacao' end;
    v_mod := coalesce(p_dados->>'modelo', case when d.tipo_documento='nfe' then '55' else '65' end);
    if d.numero is distinct from p_dados->>'numero' or d.serie is distinct from p_dados->>'serie'
       or d.retorno_provedor#>>'{emissao_tentativa,cNF}' is distinct from p_dados->>'cNF'
       or d.retorno_provedor#>>'{emissao_tentativa,tpAmb}' is distinct from v_tp
       or p_dados#>>'{entrada,empresa_id}' is distinct from p_empresa::text then raise exception 'Identidade reservada divergente.'; end if;
    v_token:=gen_random_uuid();
    insert into private.nfce_direta_documentos(documento_id,empresa_id,chave,numero,serie,modelo,emissor,entrada,xml_assinado,situacao,lease,lease_ate)
    values(p_documento,p_empresa,p_dados->>'chave',(p_dados->>'numero')::integer,(p_dados->>'serie')::integer,v_mod,p_dados->'emissor',p_dados->'entrada',p_dados->>'xml_assinado','enviando',v_token,now()+interval '2 minutes') returning * into n;
    r:=jsonb_set(coalesce(d.retorno_provedor,'{}'::jsonb),'{emissao_tentativa,situacao}','"enviando"'::jsonb);
    r:=r||jsonb_build_object('motor','conector_supabase','documento_id',p_documento,'ambiente',v_amb);
    update public.documentos_fiscais set chave_acesso=n.chave,provedor_id=p_documento::text,tp_ambiente=v_tp,ambiente=v_amb,retorno_provedor=r,atualizado_em=now() where id=p_documento;
    return jsonb_build_object('iniciado',true,'documento',to_jsonb(n));
  end if;
  if n.documento_id is null then raise exception 'Não há tentativa nativa para consultar.'; end if;
  if p_acao='contingencia' then
    if n.lease is distinct from (p_dados->>'lease')::uuid then raise exception 'Tentativa concorrente encerrada. Consulte o estado atual.'; end if;
    update private.nfce_direta_documentos set situacao='contingencia',resultado=jsonb_build_object('situacao','contingencia','motivo','NFC-e emitida em contingência. Transmita quando a SEFAZ voltar.'),lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
    r:=coalesce(d.retorno_provedor,'{}'::jsonb)||jsonb_build_object('motor','conector_supabase','documento_id',p_documento,'ambiente',d.ambiente,'contingencia',true);
    r:=jsonb_set(r,'{emissao_tentativa,situacao}','"desconhecida"'::jsonb);
    update public.documentos_fiscais set status='processando',retorno_provedor=r,mensagem_rejeicao='NFC-e em contingência pendente de autorização.',atualizado_em=now() where id=p_documento;
    return to_jsonb(n);
  end if;
  if p_acao='transmitir_contingencia' then
    if n.lease_ate>now() then return jsonb_build_object('ocupado',true); end if;
    if n.situacao<>'contingencia' then raise exception 'Consulte a tentativa anterior antes de transmitir a contingência.'; end if;
    v_token:=gen_random_uuid();
    update private.nfce_direta_documentos set situacao='enviando',lease=v_token,lease_ate=now()+interval '2 minutes',atualizado_em=now()
      where documento_id=p_documento returning * into n;
    update public.documentos_fiscais set status='processando',
      retorno_provedor=jsonb_set(coalesce(retorno_provedor,'{}'::jsonb),'{emissao_tentativa}',
        coalesce(retorno_provedor->'emissao_tentativa','{}'::jsonb)||jsonb_build_object('situacao','enviando')),atualizado_em=now()
      where id=p_documento;
    return jsonb_build_object('ocupado',false,'documento',to_jsonb(n));
  end if;
  if p_acao='consultar' or p_acao='cancelar' then
    if n.lease_ate>now() then return jsonb_build_object('ocupado',true); end if;
    if n.resultado->>'cStat'='656' and n.atualizado_em>now()-interval '1 hour' then return jsonb_build_object('ocupado',true,'consumo_indevido',true); end if;
    if p_acao='cancelar' then
      if n.situacao<>'autorizada' or n.cancelamento_pendente then raise exception 'Consulte o cancelamento existente antes de outro envio.'; end if;
      if coalesce(p_dados->>'xml','')='' then raise exception 'XML de cancelamento ausente.'; end if;
      n.cancelamento_xml:=p_dados->>'xml';n.cancelamento_pendente:=true;
    end if;
    v_token:=gen_random_uuid();
    update private.nfce_direta_documentos set lease=v_token,lease_ate=now()+interval '2 minutes',cancelamento_xml=n.cancelamento_xml,cancelamento_pendente=n.cancelamento_pendente,atualizado_em=now() where documento_id=p_documento returning * into n;
    return jsonb_build_object('ocupado',false,'documento',to_jsonb(n));
  end if;
  if p_acao not in ('resultado','resultado_cancelamento') then raise exception 'Operação inválida.'; end if;
  if n.lease is distinct from (p_dados->>'lease')::uuid then raise exception 'Tentativa concorrente encerrada. Consulte o estado atual.'; end if;
  v_situacao:=p_dados#>>'{resultado,situacao}';
  if v_situacao not in ('autorizada','rejeitada','desconhecida','cancelada') then raise exception 'Resultado fiscal inválido.'; end if;
  if v_situacao='autorizada' and (coalesce(p_dados#>>'{resultado,protocolo}','') !~ '^[0-9]{15}([0-9]{2})?$' or coalesce(p_dados#>>'{resultado,xml_final}','')='') then raise exception 'Autorização sem prova.'; end if;
  if v_situacao='cancelada' and coalesce(p_dados#>>'{resultado,protocolo}','') !~ '^[0-9]{15}([0-9]{2})?$' then raise exception 'Cancelamento sem prova.'; end if;
  if p_acao='resultado_cancelamento' then
    update private.nfce_direta_documentos set cancelamento_resultado=p_dados->'resultado',cancelamento_pendente=v_situacao<>'cancelada',situacao=case when v_situacao='cancelada' then 'cancelada' else situacao end,lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
  else
    if n.situacao in ('autorizada','cancelada') and v_situacao not in ('autorizada','cancelada') then
      update private.nfce_direta_documentos set lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
      return to_jsonb(n);
    end if;
    if n.situacao='contingencia' and v_situacao in ('desconhecida','rejeitada') then
      update private.nfce_direta_documentos set resultado=p_dados->'resultado',lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
      return to_jsonb(n);
    end if;
    update private.nfce_direta_documentos set situacao=v_situacao,resultado=p_dados->'resultado',xml_final=coalesce(p_dados#>>'{resultado,xml_final}',xml_final),cancelamento_pendente=case when v_situacao='cancelada' then false else cancelamento_pendente end,cancelamento_resultado=case when v_situacao='cancelada' then p_dados->'resultado' else cancelamento_resultado end,lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
  end if;
  v_status:=case n.situacao when 'autorizada' then 'autorizada' when 'cancelada' then 'cancelada' when 'rejeitada' then 'rejeitada' else 'processando' end;
  r:=coalesce(d.retorno_provedor,'{}'::jsonb)||jsonb_build_object('motor','conector_supabase','documento_id',p_documento,'ambiente',d.ambiente,'cancelamento_pendente',n.cancelamento_pendente);
  r:=jsonb_set(r,'{emissao_tentativa,situacao}',to_jsonb(case when v_status='processando' then 'desconhecida' else 'finalizada' end));
  update public.documentos_fiscais set status=v_status,retorno_provedor=r,
    protocolo=case when v_situacao='autorizada' then p_dados#>>'{resultado,protocolo}' else protocolo end,
    c_stat=coalesce(p_dados#>>'{resultado,cStat}',c_stat),
    xml_conteudo=case when n.xml_final is not null then replace(encode(convert_to(n.xml_final,'UTF8'),'base64'),E'\n','') else xml_conteudo end,
    mensagem_rejeicao=case when v_status in ('processando','rejeitada') then left(p_dados#>>'{resultado,motivo}',500) else null end,
    dh_recebimento=case when v_situacao='autorizada' then (p_dados#>>'{resultado,recebido_em}')::timestamptz else dh_recebimento end,
    dh_emissao=(n.entrada->>'data_emissao')::timestamptz,atualizado_em=now() where id=p_documento;
  insert into public.documentos_fiscais_eventos(documento_fiscal_id,empresa_id,tipo_evento,status,c_stat,mensagem)
    values(p_documento,p_empresa,case when p_acao='resultado_cancelamento' then 'cancelamento_nfce' else 'emissao_nfce' end,v_status,p_dados#>>'{resultado,cStat}',left(p_dados#>>'{resultado,motivo}',500));
  return to_jsonb(n);
end $function$
;
revoke all on function public.nfce_direta_operar(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.nfce_direta_operar(text,uuid,uuid,jsonb) to service_role;

-- A solicitação fica durável antes do HTTP, inclusive quando a função é interrompida.
alter table public.fiscal_inutilizacoes add column if not exists ano text;
update public.fiscal_inutilizacoes set ano=coalesce(substring(xml_envio from '<ano>([0-9]{2})</ano>'),to_char(criado_em,'YY')) where ano is null;
alter table public.fiscal_inutilizacoes alter column ano set not null;
alter table public.fiscal_inutilizacoes drop constraint if exists fiscal_inutilizacoes_situacao_check;
alter table public.fiscal_inutilizacoes add constraint fiscal_inutilizacoes_situacao_check check(situacao in ('inutilizada','rejeitada','desconhecida'));
create index if not exists fiscal_inutilizacoes_faixa_idx on public.fiscal_inutilizacoes(empresa_id,ambiente,modelo,serie,ano);

create or replace function public.nfce_direta_inutilizar(p_empresa uuid,p_id uuid,p_acao text,p_dados jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare n public.fiscal_inutilizacoes; v_modelo text; v_amb text; v_ano text; v_serie integer; v_inicio integer; v_fim integer;
begin
  perform pg_advisory_xact_lock(hashtextextended('nfce_inut:'||p_empresa::text,0));
  if p_acao='iniciar' then
    v_modelo:=p_dados->>'modelo';v_amb:=p_dados->>'ambiente';v_ano:=p_dados->>'ano';
    v_serie:=(p_dados->>'serie')::integer;v_inicio:=(p_dados->>'inicio')::integer;v_fim:=(p_dados->>'fim')::integer;
    if not exists(select 1 from public.configuracoes_fiscais where empresa_id=p_empresa and nfce_motor='conector_supabase' and nfce_ambiente=v_amb)
      or v_ano !~ '^[0-9]{2}$' or coalesce(p_dados->>'xml','')='' then raise exception 'Inutilização não habilitada ou inválida.'; end if;
    select * into n from public.fiscal_inutilizacoes
      where empresa_id=p_empresa and ambiente=v_amb and modelo=v_modelo and serie=v_serie and ano=v_ano
      and numero_inicial<=v_fim and numero_final>=v_inicio and situacao<>'rejeitada'
      order by criado_em limit 1 for update;
    if found then return jsonb_build_object('iniciado',false,'documento',to_jsonb(n)-'xml_envio'-'xml_retorno'); end if;
    if exists(select 1 from private.nfce_direta_documentos
      where empresa_id=p_empresa and modelo=v_modelo and serie=v_serie and numero between v_inicio and v_fim
      and substring(chave,3,2)=v_ano)
      or exists(select 1 from public.documentos_fiscais
        where empresa_id=p_empresa and tipo_documento=case v_modelo when '55' then 'nfe' else 'nfce' end
        and serie::text=v_serie::text and numero::text ~ '^[0-9]+$' and numero::bigint between v_inicio and v_fim
        and (chave_acesso is not null or status in ('processando','autorizada','cancelada'))) then
      raise exception 'A faixa contém numeração reservada ou utilizada. Consulte os documentos antes de inutilizar.';
    end if;
    insert into public.fiscal_inutilizacoes(empresa_id,modelo,serie,numero_inicial,numero_final,justificativa,ambiente,tp_amb,ano,xml_envio,situacao,motivo)
      values(p_empresa,v_modelo,v_serie,v_inicio,v_fim,p_dados->>'justificativa',v_amb,p_dados->>'tp_amb',v_ano,p_dados->>'xml','desconhecida','Solicitação registrada. Aguarde confirmação da SEFAZ.') returning * into n;
    return jsonb_build_object('iniciado',true,'documento',jsonb_build_object('id',n.id));
  end if;
  if p_acao<>'resultado' or coalesce(p_dados->>'situacao','') not in ('inutilizada','rejeitada','desconhecida') then raise exception 'Resultado inválido.'; end if;
  if p_dados->>'situacao'='inutilizada' and (coalesce(p_dados->>'protocolo','') !~ '^[0-9]{15}([0-9]{2})?$' or p_dados->>'cStat'<>'102') then raise exception 'Inutilização sem prova.'; end if;
  update public.fiscal_inutilizacoes set situacao=p_dados->>'situacao',c_stat=p_dados->>'cStat',motivo=p_dados->>'motivo',
    protocolo=p_dados->>'protocolo',xml_retorno=p_dados->>'xml_retorno'
    where id=p_id and empresa_id=p_empresa and situacao='desconhecida' returning * into n;
  if not found then raise exception 'Solicitação de inutilização indisponível.'; end if;
  return to_jsonb(n)-'xml_envio'-'xml_retorno';
end $$;
revoke all on function public.nfce_direta_inutilizar(uuid,uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.nfce_direta_inutilizar(uuid,uuid,text,jsonb) to service_role;
