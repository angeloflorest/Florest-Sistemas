-- Implantar primeiro em florest-erp-testes. Esta versão não autoriza produção.
alter table public.configuracoes_fiscais add column if not exists nfce_motor text not null default 'dadosjah'
  check (nfce_motor in ('dadosjah','conector_supabase'));
alter table public.configuracoes_fiscais add column if not exists nfce_responsavel_tecnico jsonb;

create table private.nfce_direta_certificados (
  empresa_id uuid primary key references public.empresas(id),
  secret_id uuid not null unique references vault.secrets(id),
  metadados jsonb not null,
  atualizado_em timestamptz not null default now()
);
create table private.nfce_direta_documentos (
  documento_id uuid primary key references public.documentos_fiscais(id),
  empresa_id uuid not null references public.empresas(id),
  chave text not null unique check (private.fiscal_chave_valida(chave)),
  numero integer not null check (numero between 1 and 999999999),
  serie integer not null check (serie between 1 and 889),
  emissor jsonb not null,
  entrada jsonb not null,
  xml_assinado text not null,
  xml_final text,
  situacao text not null check (situacao in ('enviando','desconhecida','rejeitada','autorizada','cancelada')),
  resultado jsonb,
  cancelamento_xml text,
  cancelamento_resultado jsonb,
  cancelamento_pendente boolean not null default false,
  lease uuid,
  lease_ate timestamptz,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (empresa_id,serie,numero),
  check (chave like '____________________65______________________'),
  check (entrada->>'empresa_id' = empresa_id::text)
);
create index nfce_direta_pendentes_idx on private.nfce_direta_documentos (atualizado_em)
where situacao in ('enviando','desconhecida') or cancelamento_pendente;
alter table private.nfce_direta_certificados enable row level security;
alter table private.nfce_direta_documentos enable row level security;
revoke all on private.nfce_direta_certificados, private.nfce_direta_documentos from public, anon, authenticated;

create function private.nfce_direta_motor_guard() returns trigger language plpgsql security definer set search_path='' as $$
begin
  if current_setting('role',true) in ('anon','authenticated') then
    if tg_op='INSERT' then new.nfce_motor:='dadosjah'; else new.nfce_motor:=old.nfce_motor; end if;
  end if;
  if new.nfce_motor='conector_supabase' and new.nfce_ambiente<>'homologacao' then
    raise exception 'Conector TypeScript liberado somente em homologação.';
  end if;
  if tg_op='UPDATE' and new.nfce_motor is distinct from old.nfce_motor and exists (
    select 1 from public.documentos_fiscais d where d.empresa_id=old.empresa_id and d.tipo_documento='nfce'
      and (d.status='processando' or d.retorno_provedor#>>'{emissao_tentativa,situacao}' in ('enviando','desconhecida','denegada'))
    union all select 1 from private.nfce_direta_documentos n where n.empresa_id=old.empresa_id
      and (n.situacao in ('enviando','desconhecida') or n.cancelamento_pendente)
  ) then raise exception 'Consulte e concilie as NFC-e pendentes antes de trocar o emissor.'; end if;
  return new;
end $$;
create trigger nfce_direta_motor_guard before insert or update on public.configuracoes_fiscais
for each row execute function private.nfce_direta_motor_guard();

create function private.nfce_direta_documento_guard() returns trigger language plpgsql security definer set search_path='' as $$
declare n private.nfce_direta_documentos; v_id uuid;
begin
  if tg_op='DELETE' then v_id:=old.id; else v_id:=new.id; end if;
  select * into n from private.nfce_direta_documentos where documento_id=v_id;
  if found then
    if tg_op='DELETE' then raise exception 'NFC-e do conector deve permanecer na auditoria.'; end if;
    if new.empresa_id<>n.empresa_id or new.venda_id is distinct from old.venda_id
       or new.numero is distinct from n.numero::text or new.serie is distinct from n.serie::text
       or new.chave_acesso is distinct from n.chave then raise exception 'Identidade da NFC-e do conector é imutável.'; end if;
    if n.situacao in ('enviando','desconhecida') and new.status<>'processando' then
      raise exception 'Consulte a NFC-e no conector antes de qualquer nova emissão, inclusive pela Dados Jah.';
    end if;
    if n.situacao='autorizada' and new.status not in ('autorizada','cancelada') then raise exception 'NFC-e já autorizada.'; end if;
    if n.situacao='cancelada' and new.status<>'cancelada' then raise exception 'NFC-e já cancelada.'; end if;
    if new.retorno_provedor->>'motor' is distinct from 'conector_supabase' then raise exception 'Não é permitido mudar o provedor desta tentativa.'; end if;
  end if;
  if tg_op='INSERT' and new.tipo_documento='nfce' and exists (
    select 1 from public.documentos_fiscais d
    where d.empresa_id=new.empresa_id and d.venda_id=new.venda_id and d.id<>new.id and d.tipo_documento='nfce'
      and (d.status in ('processando','autorizada') or d.retorno_provedor#>>'{emissao_tentativa,situacao}' in ('enviando','desconhecida','denegada'))
  ) then raise exception 'Esta venda possui NFC-e autorizada ou pendente de consulta.'; end if;
  if tg_op='DELETE' then return old; end if; return new;
end $$;
create trigger nfce_direta_documento_guard before insert or update or delete on public.documentos_fiscais
for each row execute function private.nfce_direta_documento_guard();

-- Somente a Edge Function autenticada recebe permissão de serviço para estas RPCs.
create function public.nfce_direta_certificado(p_empresa uuid,p_material jsonb default null,p_metadados jsonb default null)
returns jsonb language plpgsql security definer set search_path='' as $$
declare v_id uuid; v_segredo text;
begin
  if p_material is null then
    select v.decrypted_secret into v_segredo from private.nfce_direta_certificados c join vault.decrypted_secrets v on v.id=c.secret_id where c.empresa_id=p_empresa;
    return v_segredo::jsonb;
  end if;
  if not exists (select 1 from public.configuracoes_fiscais where empresa_id=p_empresa and nfce_ambiente='homologacao') then raise exception 'A1 permitido somente em homologação.'; end if;
  if length(p_material::text)>200000 or coalesce(p_material->>'key','') not like '-----BEGIN PRIVATE KEY-----%'
    or coalesce(p_material->>'cert','') not like '-----BEGIN CERTIFICATE-----%'
    or (p_metadados->>'validade')::timestamptz<=now() then raise exception 'Material do A1 inválido.'; end if;
  perform pg_advisory_xact_lock(hashtextextended('nfce_cert:'||p_empresa::text,0));
  select secret_id into v_id from private.nfce_direta_certificados where empresa_id=p_empresa for update;
  if v_id is null then
    v_id:=vault.create_secret(p_material::text,'nfce_direta_a1_'||p_empresa::text,'A1 NFC-e homologação. Exclusivo do backend fiscal.');
    insert into private.nfce_direta_certificados(empresa_id,secret_id,metadados) values(p_empresa,v_id,p_metadados);
  else
    perform vault.update_secret(v_id,p_material::text);
    update private.nfce_direta_certificados set metadados=p_metadados,atualizado_em=now() where empresa_id=p_empresa;
  end if;
  return p_metadados;
end $$;

create function public.nfce_direta_operar(p_acao text,p_empresa uuid,p_documento uuid,p_dados jsonb default '{}'::jsonb)
returns jsonb language plpgsql security definer set search_path='' as $$
declare n private.nfce_direta_documentos; d public.documentos_fiscais; r jsonb; v_token uuid; v_situacao text; v_status text;
begin
  select * into d from public.documentos_fiscais where id=p_documento and empresa_id=p_empresa and tipo_documento='nfce' for update;
  if not found then raise exception 'Documento fiscal indisponível.'; end if;
  select * into n from private.nfce_direta_documentos where documento_id=p_documento and empresa_id=p_empresa for update;
  if p_acao='obter' then return case when n.documento_id is null then null else to_jsonb(n) end; end if;
  if p_acao='iniciar' then
    if n.documento_id is not null then return jsonb_build_object('iniciado',false,'documento',to_jsonb(n)); end if;
    if d.status<>'processando' or not exists(select 1 from public.configuracoes_fiscais where empresa_id=p_empresa and nfce_motor='conector_supabase' and nfce_ambiente='homologacao') then raise exception 'Emissão não habilitada em homologação.'; end if;
    if coalesce(d.retorno_provedor#>>'{emissao_tentativa,situacao}','') not in ('em_curso','liberada_para_reenvio') then raise exception 'Tentativa pendente. Consulte antes de emitir.'; end if;
    if d.numero is distinct from p_dados->>'numero' or d.serie is distinct from p_dados->>'serie'
       or d.retorno_provedor#>>'{emissao_tentativa,cNF}' is distinct from p_dados->>'cNF'
       or d.retorno_provedor#>>'{emissao_tentativa,tpAmb}' is distinct from '2'
       or p_dados#>>'{entrada,empresa_id}' is distinct from p_empresa::text then raise exception 'Identidade reservada divergente.'; end if;
    v_token:=gen_random_uuid();
    insert into private.nfce_direta_documentos(documento_id,empresa_id,chave,numero,serie,emissor,entrada,xml_assinado,situacao,lease,lease_ate)
    values(p_documento,p_empresa,p_dados->>'chave',(p_dados->>'numero')::integer,(p_dados->>'serie')::integer,p_dados->'emissor',p_dados->'entrada',p_dados->>'xml_assinado','enviando',v_token,now()+interval '2 minutes') returning * into n;
    r:=jsonb_set(coalesce(d.retorno_provedor,'{}'::jsonb),'{emissao_tentativa,situacao}','"enviando"'::jsonb);
    r:=r||jsonb_build_object('motor','conector_supabase','documento_id',p_documento,'ambiente','homologacao');
    update public.documentos_fiscais set chave_acesso=n.chave,provedor_id=p_documento::text,tp_ambiente='2',ambiente='homologacao',retorno_provedor=r,atualizado_em=now() where id=p_documento;
    return jsonb_build_object('iniciado',true,'documento',to_jsonb(n));
  end if;
  if n.documento_id is null then raise exception 'Não há tentativa nativa para consultar.'; end if;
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
    update private.nfce_direta_documentos set situacao=v_situacao,resultado=p_dados->'resultado',xml_final=coalesce(p_dados#>>'{resultado,xml_final}',xml_final),cancelamento_pendente=case when v_situacao='cancelada' then false else cancelamento_pendente end,lease=null,lease_ate=null,atualizado_em=now() where documento_id=p_documento returning * into n;
  end if;
  v_status:=case n.situacao when 'autorizada' then 'autorizada' when 'cancelada' then 'cancelada' when 'rejeitada' then 'rejeitada' else 'processando' end;
  r:=coalesce(d.retorno_provedor,'{}'::jsonb)||jsonb_build_object('motor','conector_supabase','documento_id',p_documento,'ambiente','homologacao','cancelamento_pendente',n.cancelamento_pendente);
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

revoke all on function public.nfce_direta_certificado(uuid,jsonb,jsonb) from public,anon,authenticated;
revoke all on function public.nfce_direta_operar(text,uuid,uuid,jsonb) from public,anon,authenticated;
grant execute on function public.nfce_direta_certificado(uuid,jsonb,jsonb),public.nfce_direta_operar(text,uuid,uuid,jsonb) to service_role;
revoke all on function private.nfce_direta_motor_guard(),private.nfce_direta_documento_guard() from public,anon,authenticated;

create function public.nfce_direta_autorizar(p_operacao text) returns boolean
language sql stable security definer set search_path='' as $$
  select auth.uid() is not null and case p_operacao
    when 'configurar' then private.perm_alguma(array['configuracoes'])
    when 'cancelar' then private.perm_alguma(array['fiscal'])
    when 'emitir' then private.perm_alguma(array['fiscal','pdv'])
    else false end;
$$;
revoke all on function public.nfce_direta_autorizar(text) from public,anon;
grant execute on function public.nfce_direta_autorizar(text) to authenticated;
