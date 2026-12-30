-- O navegador não lê o perfil de outro usuário. Esta função devolve só o login do garçom
-- ligado ao cadastro da pessoa, para o proprietário editar usuário e senha.
create or replace function public.pessoas_garcom_acesso(p_pessoa_id uuid)
returns table(perfil_id uuid, usuario text, ativo boolean)
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.eh_proprietario() then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  return query
    select p.id, p.usuario, p.ativo
      from public.pessoas pe
      join public.perfis p on p.id = pe.perfil_id
     where pe.id = p_pessoa_id
       and pe.empresa_id = v_empresa
       and p.empresa_id = v_empresa
       and p.tipo_acesso = 'garcom';
end;
$$;

revoke all on function public.pessoas_garcom_acesso(uuid) from public, anon;
grant execute on function public.pessoas_garcom_acesso(uuid) to authenticated;
