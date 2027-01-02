-- NFS-e pelo conector nacional.
-- Testado no banco de teste. O Angelo aplica em produção depois da revisão.
create table if not exists public.fiscal_nfse_emissoes (
  id uuid primary key default gen_random_uuid(),
  empresa_id uuid not null references public.empresas(id),
  venda_id uuid not null references public.vendas(id),
  serie text not null,
  numero bigint not null,
  dps_id text not null,
  tp_amb text not null check (tp_amb in ('1','2')),
  ambiente text not null check (ambiente in ('homologacao','producao')),
  status text not null check (status in ('processando','autorizada','rejeitada','desconhecida')),
  chave_acesso text,
  motivo text,
  xml_dps text,
  xml_nfse text,
  criado_em timestamptz not null default now(),
  atualizado_em timestamptz not null default now(),
  unique (empresa_id, venda_id),
  unique (empresa_id, dps_id)
);
alter table public.fiscal_nfse_emissoes enable row level security;
revoke all on public.fiscal_nfse_emissoes from public, anon;
grant select on public.fiscal_nfse_emissoes to authenticated;
grant all on public.fiscal_nfse_emissoes to service_role;
drop policy if exists fiscal_nfse_emissoes_select on public.fiscal_nfse_emissoes;
create policy fiscal_nfse_emissoes_select on public.fiscal_nfse_emissoes
  for select to authenticated
  using (empresa_id = (select p.empresa_id from public.perfis p where p.id = auth.uid() and p.ativo));
