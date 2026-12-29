-- Somente CONSULTA de pendências. Este agendamento nunca emite nem retransmite XML.
create extension if not exists pg_cron with schema pg_catalog;
create extension if not exists pg_net with schema extensions;
create table private.nfce_direta_worker_config (
  unica boolean primary key default true check (unica),
  url text not null check (url ~ '^https://[a-z0-9]+[.]supabase[.]co/functions/v1/fiscal-conector-reconciliar$')
);
alter table private.nfce_direta_worker_config enable row level security;
revoke all on private.nfce_direta_worker_config from public,anon,authenticated;
do $$begin
  if not exists(select 1 from vault.secrets where name='nfce_direta_worker_token') then
    perform vault.create_secret(replace(gen_random_uuid()::text,'-','')||replace(gen_random_uuid()::text,'-',''),'nfce_direta_worker_token','Token restrito à consulta de pendências fiscais. Não autoriza emissão.');
  end if;
end $$;

create function public.nfce_direta_worker_lote(p_token text) returns jsonb
language plpgsql security definer set search_path='' as $$
declare segredo text;
begin
  select decrypted_secret into segredo from vault.decrypted_secrets where name='nfce_direta_worker_token';
  if p_token is null or length(p_token)<>64 or segredo is null or p_token<>segredo then raise exception 'Acesso recusado.' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(to_jsonb(t)) from (
    select documento_id,empresa_id from private.nfce_direta_documentos
    where (situacao in ('enviando','desconhecida') or cancelamento_pendente)
      and (lease_ate is null or lease_ate<=now()) and atualizado_em<now()-interval '2 minutes'
      and (coalesce(resultado->>'cStat','')<>'656' or atualizado_em<now()-interval '1 hour')
    order by atualizado_em limit 2
  ) t),'[]'::jsonb);
end $$;
revoke all on function public.nfce_direta_worker_lote(text) from public,anon,authenticated;
grant execute on function public.nfce_direta_worker_lote(text) to service_role;

create function private.nfce_direta_disparar_consulta() returns bigint
language plpgsql security definer set search_path='' as $$
declare endereco text; segredo text; id bigint;
begin
  if not exists(select 1 from private.nfce_direta_documentos where
    (situacao in ('enviando','desconhecida') or cancelamento_pendente)
    and (lease_ate is null or lease_ate<=now()) and atualizado_em<now()-interval '2 minutes'
    and (coalesce(resultado->>'cStat','')<>'656' or atualizado_em<now()-interval '1 hour')) then return null; end if;
  select url into endereco from private.nfce_direta_worker_config where unica;
  if endereco is null then return null; end if;
  select decrypted_secret into segredo from vault.decrypted_secrets where name='nfce_direta_worker_token';
  if segredo is null then return null; end if;
  select net.http_post(url:=endereco,headers:='{"Content-Type":"application/json"}'::jsonb,body:=jsonb_build_object('token',segredo),timeout_milliseconds:=100000) into id;
  return id;
end $$;
revoke all on function private.nfce_direta_disparar_consulta() from public,anon,authenticated;
select cron.schedule('nfce-direta-conciliar','*/5 * * * *','select private.nfce_direta_disparar_consulta();');
