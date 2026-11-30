
create table if not exists public.fiscal_contadores (
 empresa_id uuid primary key references public.empresas(id) on delete cascade,
 nome text not null default '',
 email text not null default '',
 envio_automatico boolean not null default false,
 atualizado_em timestamptz not null default now(),
 constraint fiscal_contadores_email_chk check (email='' or (length(email)<=254 and email ~* '^[^[:space:]@]+@[^[:space:]@]+\.[^[:space:]@]+$'))
);
create table if not exists public.fiscal_pacotes_xml (
 id uuid primary key default gen_random_uuid(),
 empresa_id uuid not null references public.empresas(id) on delete cascade,
 competencia date not null,
 status text not null default 'preparado',
 qtd_xml integer not null default 0,
 qtd_pendentes integer not null default 0,
 destinatario text,
 manifesto jsonb not null default '{}'::jsonb,
 criado_em timestamptz not null default now(),
 enviado_em timestamptz,
 constraint fiscal_pacotes_xml_status_chk check(status in ('preparado','pendente_xml','enviado','erro_envio')),
 constraint fiscal_pacotes_xml_mes_chk check (extract(day from competencia)=1)
);
create index if not exists fiscal_pacotes_xml_empresa_comp on public.fiscal_pacotes_xml(empresa_id,competencia desc);
alter table public.fiscal_contadores enable row level security;
alter table public.fiscal_pacotes_xml enable row level security;
revoke all on public.fiscal_contadores, public.fiscal_pacotes_xml from anon;
grant select,insert,update on public.fiscal_contadores to authenticated;
grant select on public.fiscal_pacotes_xml to authenticated;
drop policy if exists fiscal_contadores_sel on public.fiscal_contadores;
create policy fiscal_contadores_sel on public.fiscal_contadores for select to authenticated
using (exists (select 1 from public.perfis p where p.id=auth.uid() and p.empresa_id=fiscal_contadores.empresa_id and p.ativo=true));
drop policy if exists fiscal_contadores_ins on public.fiscal_contadores;
create policy fiscal_contadores_ins on public.fiscal_contadores for insert to authenticated
with check (exists (select 1 from public.perfis p where p.id=auth.uid() and p.empresa_id=fiscal_contadores.empresa_id and p.ativo=true and p.papel='proprietario'));
drop policy if exists fiscal_contadores_upd on public.fiscal_contadores;
create policy fiscal_contadores_upd on public.fiscal_contadores for update to authenticated
using (exists (select 1 from public.perfis p where p.id=auth.uid() and p.empresa_id=fiscal_contadores.empresa_id and p.ativo=true and p.papel='proprietario'))
with check (exists (select 1 from public.perfis p where p.id=auth.uid() and p.empresa_id=fiscal_contadores.empresa_id and p.ativo=true and p.papel='proprietario'));
drop policy if exists fiscal_pacotes_xml_sel on public.fiscal_pacotes_xml;
create policy fiscal_pacotes_xml_sel on public.fiscal_pacotes_xml for select to authenticated
using (exists (select 1 from public.perfis p where p.id=auth.uid() and p.empresa_id=fiscal_pacotes_xml.empresa_id and p.ativo=true));

