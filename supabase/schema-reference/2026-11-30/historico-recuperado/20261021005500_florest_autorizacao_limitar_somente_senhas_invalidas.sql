create or replace function public.florest_autorizacao_limite(p_chave text) returns boolean language plpgsql security definer set search_path='' as $$
declare n integer;
begin
 select quantidade into n from private.florest_tentativas where chave=p_chave and inicio>=now()-interval '10 minutes';
 return coalesce(n,0)<5;
end $$;
create or replace function public.florest_autorizacao_falha_registrar(p_chave text) returns void language plpgsql security definer set search_path='' as $$
begin
 insert into private.florest_tentativas as t(chave) values(p_chave)
 on conflict(chave) do update set quantidade=case when t.inicio<now()-interval '10 minutes' then 1 else t.quantidade+1 end,
 inicio=case when t.inicio<now()-interval '10 minutes' then now() else t.inicio end;
end $$;
revoke all on function public.florest_autorizacao_falha_registrar(text) from public, anon, authenticated;
grant execute on function public.florest_autorizacao_falha_registrar(text) to service_role;
