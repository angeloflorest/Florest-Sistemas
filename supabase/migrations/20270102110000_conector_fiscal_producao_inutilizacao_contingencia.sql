-- Conector fiscal: homologação e produção (valor fiscal), inutilização e contingência.
-- Testado no banco de teste. O Angelo aplica em produção depois da revisão.

alter table private.nfce_direta_documentos
  add column if not exists modelo text not null default '65';
alter table private.nfce_direta_documentos
  drop constraint if exists nfce_direta_documentos_chave_check1;
alter table private.nfce_direta_documentos
  drop constraint if exists nfce_direta_documentos_empresa_id_serie_numero_key;
alter table private.nfce_direta_documentos
  drop constraint if exists nfce_direta_documentos_situacao_check;
alter table private.nfce_direta_documentos
  add constraint nfce_direta_documentos_modelo_check check (modelo in ('55','65'));
alter table private.nfce_direta_documentos
  add constraint nfce_direta_documentos_chave_modelo_check
  check (chave like '____________________' || modelo || '______________________');
alter table private.nfce_direta_documentos
  add constraint nfce_direta_documentos_empresa_modelo_serie_numero_key
  unique (empresa_id, modelo, serie, numero);
alter table private.nfce_direta_documentos
  add constraint nfce_direta_documentos_situacao_check
  check (situacao in ('enviando','desconhecida','rejeitada','autorizada','cancelada','contingencia'));

create table if not exists public.fiscal_inutilizacoes (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references public.empresas(id),
  modelo text not null check (modelo in ('55','65')),
  serie integer not null check (serie between 1 and 889),
  numero_inicial integer not null check (numero_inicial between 1 and 999999999),
  numero_final integer not null check (numero_final between numero_inicial and 999999999),
  justificativa text not null,
  ambiente text not null check (ambiente in ('homologacao','producao')),
  tp_amb text not null check (tp_amb in ('1','2')),
  c_stat text,
  motivo text,
  protocolo text,
  xml_envio text,
  xml_retorno text,
  situacao text not null check (situacao in ('inutilizada','rejeitada')),
  criado_em timestamptz not null default now()
);
alter table public.fiscal_inutilizacoes enable row level security;
revoke all on public.fiscal_inutilizacoes from public, anon;
grant select on public.fiscal_inutilizacoes to authenticated;
grant all on public.fiscal_inutilizacoes to service_role;
drop policy if exists fiscal_inutilizacoes_select on public.fiscal_inutilizacoes;
create policy fiscal_inutilizacoes_select on public.fiscal_inutilizacoes
  for select to authenticated
  using (empresa_id = (select p.empresa_id from public.perfis p where p.id = auth.uid() and p.ativo));

create or replace function private.nfce_direta_motor_guard() returns trigger
language plpgsql security definer set search_path='' as $$
begin
  if current_setting('role',true) in ('anon','authenticated') then
    if tg_op='INSERT' then new.nfce_motor:='dadosjah'; else new.nfce_motor:=old.nfce_motor; end if;
  end if;
  if new.nfce_motor='conector_supabase' and new.nfce_ambiente not in ('homologacao','producao') then
    raise exception 'Selecione homologação ou produção para o conector.';
  end if;
  if tg_op='UPDATE' and new.nfce_motor is distinct from old.nfce_motor and exists (
    select 1 from public.documentos_fiscais d where d.empresa_id=old.empresa_id and d.tipo_documento='nfce'
      and (d.status='processando' or d.retorno_provedor#>>'{emissao_tentativa,situacao}' in ('enviando','desconhecida','denegada'))
    union all select 1 from private.nfce_direta_documentos n where n.empresa_id=old.empresa_id
      and (n.situacao in ('enviando','desconhecida','contingencia') or n.cancelamento_pendente)
  ) then raise exception 'Consulte e concilie as NFC-e pendentes antes de trocar o emissor.'; end if;
  return new;
end $$;

create or replace function public.nfce_direta_certificado(p_empresa uuid,p_material jsonb default null,p_metadados jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_segredo text;
begin
  if p_material is null then
    select v.decrypted_secret into v_segredo from private.nfce_direta_certificados c join vault.decrypted_secrets v on v.id=c.secret_id where c.empresa_id=p_empresa;
    return v_segredo::jsonb;
  end if;
  if not exists (select 1 from public.configuracoes_fiscais where empresa_id=p_empresa and nfce_ambiente in ('homologacao','producao')) then
    raise exception 'A1 do conector exige ambiente de homologação ou produção.';
  end if;
  if length(p_material::text)>200000 or coalesce(p_material->>'key','') not like '-----BEGIN PRIVATE KEY-----%'
    or coalesce(p_material->>'cert','') not like '-----BEGIN CERTIFICATE-----%'
    or (p_metadados->>'validade')::timestamptz<=now() then raise exception 'Material do A1 inválido.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('nfce_cert:'||p_empresa::text,0));
  select secret_id into v_id from private.nfce_direta_certificados where empresa_id=p_empresa for update;
  if v_id is null then
    v_id:=vault.create_secret(p_material::text,'nfce_direta_a1_'||p_empresa::text,'A1 do conector fiscal. Exclusivo do backend fiscal.');
    insert into private.nfce_direta_certificados(empresa_id,secret_id,metadados) values(p_empresa,v_id,p_metadados);
  else
    perform vault.update_secret(v_id,p_material::text);
    update private.nfce_direta_certificados set metadados=p_metadados,atualizado_em=now() where empresa_id=p_empresa;
  end if;
  return p_metadados;
end $$;

create or replace function public.nfce_direta_operar(p_acao text,p_empresa uuid,p_documento uuid,p_dados jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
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
    update private.nfce_direta_documentos set situacao=v_situacao,resultado=p_dados->'resultado',xml_final=coalesce(p_dados#>>'{resultado,xml_final}',xml_final),cancelamento_pendente=case when v_situacao='cancelada' then false else cancelamento_pendente end,lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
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
end $$;

create or replace function private.fiscal_ctg_motor_apto()
returns boolean language plpgsql stable set search_path='' as $$
declare v_motor text;
begin
  select c.nfce_motor into v_motor
    from public.configuracoes_fiscais c
    join public.perfis p on p.empresa_id = c.empresa_id
   where p.id = auth.uid() and p.ativo
   limit 1;
  if v_motor = 'conector_supabase' then
    return true;
  end if;
  return (
    select case p.motor_ativo
      when 'dadosjah' then coalesce(
          ((p.capacidades ->> 'tpemis9_xml')::boolean and (p.capacidades ->> 'assinatura')::boolean
           and (p.capacidades ->> 'qr_v3_offline')::boolean and (p.capacidades ->> 'transmissao_xml_assinado')::boolean
           and (p.capacidades ->> 'consulta_chave')::boolean)
          or ((p.capacidades ->> 'emissao_post_tpemis9')::boolean and (p.capacidades ->> 'consulta_chave')::boolean), false)
      when 'local' then coalesce((p.capacidades ->> 'tpemis9_xml')::boolean and (p.capacidades ->> 'assinatura')::boolean
                           and (p.capacidades ->> 'qr_v3_offline')::boolean and (p.capacidades ->> 'transmissao_xml_assinado')::boolean
                           and (p.capacidades ->> 'consulta_chave')::boolean, false)
      else false end
    from public.fiscal_contingencia_parametros p
  );
end $$;

create or replace function private.fiscal_ctg_guard_reserva(p_empresa uuid, p_doc uuid, p_tp_amb text)
returns void language plpgsql security definer set search_path='' as $$
begin
  if exists (select 1 from public.fiscal_contingencia_documentos c
              where c.empresa_id = p_empresa and c.documento_fiscal_id = p_doc and c.status <> 'descartado') then
    raise exception 'FISCAL_DOC_EM_CONTINGENCIA: esta NFC-e está em contingência offline (tpEmis=9) e NÃO pode ser emitida pelo caminho normal. Use a tela Fiscal > Notas em contingência.'
      using errcode = 'P0001';
  end if;
  if coalesce(current_setting('florest.fiscal_ctg_reserva', true), '') = p_doc::text then
    return;
  end if;
  if exists (select 1 from public.configuracoes_fiscais c where c.empresa_id = p_empresa and c.nfce_motor = 'conector_supabase') then
    return;
  end if;
  if (select p.bloquear_emissao_normal from public.fiscal_contingencia_parametros p)
     and exists (select 1 from public.fiscal_contingencias k
                  where k.empresa_id = p_empresa and k.tipo_documento = 'nfce' and k.tp_amb = p_tp_amb and k.status = 'ativa') then
    raise exception 'FISCAL_CONTINGENCIA_ATIVA: há contingência offline de NFC-e ATIVA para este ambiente. A emissão normal está suspensa: emita em contingência ou encerre a contingência em Fiscal > Notas em contingência quando o problema técnico cessar.'
      using errcode = 'P0001';
  end if;
end $$;

revoke all on function public.nfce_direta_certificado(uuid,jsonb,jsonb) from public,anon,authenticated;
revoke all on function public.nfce_direta_operar(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.nfce_direta_certificado(uuid,jsonb,jsonb), public.nfce_direta_operar(text,uuid,uuid,jsonb) to service_role;
revoke all on function private.nfce_direta_motor_guard() from public,anon,authenticated;
