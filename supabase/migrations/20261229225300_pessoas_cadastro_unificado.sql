-- Cadastro único de pessoas: cliente, fornecedor e garçom na mesma tabela, com flags.
-- clientes e fornecedores passam a ser visões filtradas, para o PDV, as notas, o fiscal
-- e os relatórios continuarem lendo os mesmos nomes de coluna.
-- O login do garçom continua em public.perfis; pessoas.perfil_id faz o vínculo.
-- A senha nunca é gravada em pessoas.

create or replace function private.pessoas_somente_digitos(p_valor text)
returns text
language sql
immutable
set search_path = ''
as $$
  select nullif(regexp_replace(coalesce(p_valor, ''), '[^0-9]', '', 'g'), '');
$$;

create table public.pessoas (
  id uuid default gen_random_uuid() not null,
  empresa_id uuid default private.empresa_id_ativa() not null,
  nome text not null,
  nome_fantasia text,
  documento text,
  telefone text,
  email text,
  cep text,
  logradouro text,
  numero text,
  complemento text,
  bairro text,
  cidade text,
  uf text,
  inscricao_estadual text,
  codigo_ibge text,
  eh_cliente boolean default false not null,
  eh_fornecedor boolean default false not null,
  eh_garcom boolean default false not null,
  perfil_id uuid,
  criado_em timestamp with time zone default now() not null,
  atualizado_em timestamp with time zone default now() not null,
  constraint pessoas_pkey primary key (id),
  constraint pessoas_empresa_id_id_key unique (empresa_id, id),
  constraint pessoas_empresa_id_fkey foreign key (empresa_id) references public.empresas(id) on delete cascade,
  constraint pessoas_perfil_id_key unique (perfil_id),
  constraint pessoas_perfil_id_fkey foreign key (perfil_id) references public.perfis(id) on delete set null,
  constraint pessoas_nome_check check (length(btrim(nome)) > 0),
  constraint pessoas_papel_check check (eh_cliente or eh_fornecedor or eh_garcom or perfil_id is not null),
  constraint pessoas_fornecedor_doc_check check (
    (not eh_fornecedor)
    or (private.pessoas_somente_digitos(documento) ~ '^([0-9]{11}|[0-9]{14})$')
  )
);

create unique index pessoas_fornecedor_documento_uk
  on public.pessoas (empresa_id, (private.pessoas_somente_digitos(documento)))
  where eh_fornecedor and private.pessoas_somente_digitos(documento) is not null;

create index pessoas_empresa_nome_idx on public.pessoas (empresa_id, nome, id);
create index pessoas_empresa_cliente_idx on public.pessoas (empresa_id, nome, id) where eh_cliente;
create index pessoas_empresa_fornecedor_idx on public.pessoas (empresa_id, nome, id) where eh_fornecedor;
create index pessoas_empresa_garcom_idx on public.pessoas (empresa_id, nome, id) where eh_garcom;

create trigger pessoas_atualizado
  before update on public.pessoas
  for each row execute function private.set_atualizado_em();

-- Clientes atuais viram pessoas com a flag Cliente, preservando o mesmo id.
insert into public.pessoas (
  id, empresa_id, nome, documento, telefone, email, cep, logradouro, numero, complemento,
  bairro, cidade, uf, inscricao_estadual, codigo_ibge, eh_cliente, criado_em, atualizado_em
)
select
  c.id, c.empresa_id, c.nome, nullif(btrim(c.cpf), ''), c.telefone, c.email, c.cep, c.logradouro,
  c.numero, c.complemento, c.bairro, c.cidade, c.uf, c.inscricao_estadual, c.codigo_ibge,
  true, c.criado_em, c.atualizado_em
from public.clientes c;

-- Fornecedor com o mesmo documento de um cliente da empresa entra na mesma pessoa.
update public.pessoas p
   set eh_fornecedor = true,
       nome = coalesce(nullif(btrim(p.nome), ''), f.razao_social),
       nome_fantasia = coalesce(p.nome_fantasia, f.nome_fantasia),
       documento = coalesce(private.pessoas_somente_digitos(p.documento), f.cnpj),
       telefone = coalesce(p.telefone, f.telefone),
       cep = coalesce(p.cep, f.cep),
       logradouro = coalesce(p.logradouro, f.endereco),
       numero = coalesce(p.numero, f.numero),
       complemento = coalesce(p.complemento, f.complemento),
       bairro = coalesce(p.bairro, f.bairro),
       cidade = coalesce(p.cidade, f.municipio),
       uf = coalesce(p.uf, f.uf),
       inscricao_estadual = coalesce(p.inscricao_estadual, f.inscricao_estadual),
       codigo_ibge = coalesce(p.codigo_ibge, f.codigo_ibge_municipio)
  from public.fornecedores f
 where p.empresa_id = f.empresa_id
   and private.pessoas_somente_digitos(p.documento) is not null
   and private.pessoas_somente_digitos(p.documento) = f.cnpj;

create temporary table tmp_fornecedor_pessoa (
  fornecedor_id uuid primary key,
  pessoa_id uuid not null
) on commit drop;

insert into tmp_fornecedor_pessoa (fornecedor_id, pessoa_id)
select f.id, p.id
  from public.fornecedores f
  join public.pessoas p
    on p.empresa_id = f.empresa_id
   and private.pessoas_somente_digitos(p.documento) = f.cnpj
 where f.id <> p.id;

insert into public.pessoas (
  id, empresa_id, nome, nome_fantasia, documento, telefone, cep, logradouro, numero, complemento,
  bairro, cidade, uf, inscricao_estadual, codigo_ibge, eh_fornecedor, criado_em, atualizado_em
)
select
  f.id, f.empresa_id, f.razao_social, f.nome_fantasia, f.cnpj, f.telefone, f.cep, f.endereco,
  f.numero, f.complemento, f.bairro, f.municipio, f.uf, f.inscricao_estadual, f.codigo_ibge_municipio,
  true, f.criado_em, f.atualizado_em
from public.fornecedores f
where not exists (
  select 1 from public.pessoas p
   where p.empresa_id = f.empresa_id
     and private.pessoas_somente_digitos(p.documento) = f.cnpj
);

update public.notas_entrada n
   set fornecedor_id = m.pessoa_id
  from tmp_fornecedor_pessoa m
 where n.fornecedor_id = m.fornecedor_id;

update public.despesas d
   set fornecedor_id = m.pessoa_id
  from tmp_fornecedor_pessoa m
 where d.fornecedor_id = m.fornecedor_id;

update public.produto_fornecedor pf
   set fornecedor_id = m.pessoa_id
  from tmp_fornecedor_pessoa m
 where pf.fornecedor_id = m.fornecedor_id;

-- Garçons atuais (ativos e inativos) entram no cadastro, com o login preservado.
insert into public.pessoas (empresa_id, nome, eh_garcom, perfil_id, criado_em)
select p.empresa_id, p.nome, p.ativo, p.id, p.criado_em
  from public.perfis p
 where p.tipo_acesso = 'garcom'
   and not exists (select 1 from public.pessoas x where x.perfil_id = p.id);

alter table public.pessoas enable row level security;

create policy pessoas_select on public.pessoas
  for select to authenticated
  using (
    empresa_id = (select private.empresa_id_ativa())
    and (
      (eh_cliente and (select private.perm_alguma(array['clientes','pdv','dashboard','financeiro','fiscal','relatorios'])))
      or (eh_fornecedor and (select private.perm_alguma(array['fornecedores','notas_entrada','financeiro','relatorios'])))
      or ((eh_garcom or perfil_id is not null) and (select private.eh_proprietario()))
    )
  );

create policy pessoas_insert on public.pessoas
  for insert to authenticated
  with check (
    empresa_id = (select private.empresa_id_ativa())
    and (eh_cliente or eh_fornecedor or eh_garcom)
    and (not eh_cliente or (select private.perm_alguma(array['clientes'])))
    and (not eh_fornecedor or (select private.perm_alguma(array['fornecedores'])))
    and (not eh_garcom or (select private.eh_proprietario()))
    and (perfil_id is null or (select private.eh_proprietario()))
  );

create policy pessoas_update on public.pessoas
  for update to authenticated
  using (
    empresa_id = (select private.empresa_id_ativa())
    and (
      (select private.perm_alguma(array['clientes','fornecedores']))
      or (select private.eh_proprietario())
    )
  )
  with check (
    empresa_id = (select private.empresa_id_ativa())
    and (eh_cliente or eh_fornecedor or eh_garcom or perfil_id is not null)
    and (not eh_cliente or (select private.perm_alguma(array['clientes'])) or (select private.eh_proprietario()))
    and (not eh_fornecedor or (select private.perm_alguma(array['fornecedores'])) or (select private.eh_proprietario()))
    and (not eh_garcom or (select private.eh_proprietario()))
  );

revoke all on table public.pessoas from public, anon, authenticated;
grant select, insert, update on table public.pessoas to authenticated;
grant all on table public.pessoas to service_role;

alter table public.vendas drop constraint vendas_cliente_fk;
alter table public.contas_receber drop constraint contas_receber_cliente_fk;
alter table public.contas_receber_recebimentos drop constraint contas_receber_recebimentos_cliente_fk;
alter table public.pdv_comandas_sessoes drop constraint pdv_comandas_sessoes_cliente_fk;
alter table public.pets drop constraint pets_cliente_fk;
alter table public.pacotes_clientes drop constraint pacotes_clientes_cliente_fk;
alter table public.agendamentos drop constraint agendamentos_cliente_fk;
alter table private.express_atendimentos drop constraint express_atendimentos_empresa_id_cliente_id_fkey;
alter table private.gastronomia_pedidos_publicos drop constraint gastronomia_pedidos_publicos_consumidor_id_fkey;
alter table public.notas_entrada drop constraint notas_entrada_fornecedor_fk;
alter table public.despesas drop constraint despesas_fornecedor_fk;
alter table public.produto_fornecedor drop constraint produto_fornecedor_fornecedor_fk;

drop trigger if exists clientes_atualizado on public.clientes;
drop trigger if exists fornecedores_atualizado on public.fornecedores;
drop table public.clientes;
drop table public.fornecedores;

create view public.clientes
with (security_invoker = true) as
select
  id, empresa_id, nome, telefone, email, documento as cpf, cep, logradouro, numero, complemento,
  bairro, cidade, uf, criado_em, atualizado_em, inscricao_estadual, codigo_ibge
from public.pessoas
where eh_cliente;

create view public.fornecedores
with (security_invoker = true) as
select
  id, empresa_id, private.pessoas_somente_digitos(documento) as cnpj, nome as razao_social,
  nome_fantasia, inscricao_estadual, telefone, cep, logradouro as endereco, numero, complemento,
  bairro, cidade as municipio, uf, criado_em, atualizado_em, codigo_ibge as codigo_ibge_municipio
from public.pessoas
where eh_fornecedor;

alter table public.vendas
  add constraint vendas_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id) on delete set null (cliente_id);
alter table public.contas_receber
  add constraint contas_receber_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id);
alter table public.contas_receber_recebimentos
  add constraint contas_receber_recebimentos_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id);
alter table public.pdv_comandas_sessoes
  add constraint pdv_comandas_sessoes_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id);
alter table public.pets
  add constraint pets_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id) on delete cascade;
alter table public.pacotes_clientes
  add constraint pacotes_clientes_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id) on delete cascade;
alter table public.agendamentos
  add constraint agendamentos_cliente_fk foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id) on delete cascade;
alter table private.express_atendimentos
  add constraint express_atendimentos_empresa_id_cliente_id_fkey foreign key (empresa_id, cliente_id) references public.pessoas(empresa_id, id);
alter table private.gastronomia_pedidos_publicos
  add constraint gastronomia_pedidos_publicos_consumidor_id_fkey foreign key (consumidor_id) references public.pessoas(id);
alter table public.notas_entrada
  add constraint notas_entrada_fornecedor_fk foreign key (empresa_id, fornecedor_id) references public.pessoas(empresa_id, id) on delete restrict;
alter table public.despesas
  add constraint despesas_fornecedor_fk foreign key (empresa_id, fornecedor_id) references public.pessoas(empresa_id, id) on delete set null;
alter table public.produto_fornecedor
  add constraint produto_fornecedor_fornecedor_fk foreign key (empresa_id, fornecedor_id) references public.pessoas(empresa_id, id) on delete cascade;

create or replace function private.pessoas_documento_gravar(p_valor text)
returns text
language sql
immutable
set search_path = ''
as $$
  select case
    when private.pessoas_somente_digitos(p_valor) ~ '^([0-9]{11}|[0-9]{14})$'
      then private.pessoas_somente_digitos(p_valor)
    else nullif(btrim(p_valor), '')
  end;
$$;

create or replace function private.clientes_view_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_empresa uuid;
begin
  if tg_op = 'INSERT' then
    v_empresa := coalesce(new.empresa_id, private.empresa_id_ativa());
    if v_empresa is null then
      raise exception 'Empresa inválida para cadastrar cliente.';
    end if;
    if auth.uid() is not null and not private.perm_alguma(array['clientes']) then
      raise exception 'Você não tem permissão para cadastrar clientes.' using errcode = '42501';
    end if;
    insert into public.pessoas (
      id, empresa_id, nome, telefone, email, documento, cep, logradouro, numero, complemento,
      bairro, cidade, uf, inscricao_estadual, codigo_ibge, eh_cliente
    ) values (
      coalesce(new.id, gen_random_uuid()), v_empresa, new.nome, new.telefone, new.email,
      private.pessoas_documento_gravar(new.cpf), new.cep, new.logradouro, new.numero, new.complemento,
      new.bairro, new.cidade, new.uf, new.inscricao_estadual, new.codigo_ibge, true
    ) returning id into v_id;
    select * into new from public.clientes where id = v_id;
    return new;
  end if;

  if auth.uid() is not null and not private.perm_alguma(array['clientes']) then
    raise exception 'Você não tem permissão para editar clientes.' using errcode = '42501';
  end if;
  update public.pessoas set
    nome = new.nome,
    telefone = new.telefone,
    email = new.email,
    documento = private.pessoas_documento_gravar(new.cpf),
    cep = new.cep,
    logradouro = new.logradouro,
    numero = new.numero,
    complemento = new.complemento,
    bairro = new.bairro,
    cidade = new.cidade,
    uf = new.uf,
    inscricao_estadual = new.inscricao_estadual,
    codigo_ibge = new.codigo_ibge,
    eh_cliente = true
  where id = old.id
    and (auth.uid() is null or empresa_id = private.empresa_id_ativa());
  if not found then
    raise exception 'Cliente não encontrado.';
  end if;
  select * into new from public.clientes where id = old.id;
  return new;
end;
$$;

create or replace function private.fornecedores_view_write()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_empresa uuid;
  v_doc text;
begin
  v_doc := private.pessoas_somente_digitos(new.cnpj);
  if v_doc is null or v_doc !~ '^([0-9]{11}|[0-9]{14})$' then
    raise exception 'Informe um CNPJ (14 números) ou CPF (11 números) válido.';
  end if;

  if tg_op = 'INSERT' then
    v_empresa := coalesce(new.empresa_id, private.empresa_id_ativa());
    if v_empresa is null then
      raise exception 'Empresa inválida para cadastrar fornecedor.';
    end if;
    if auth.uid() is not null and not private.perm_alguma(array['fornecedores','notas_entrada']) then
      raise exception 'Você não tem permissão para cadastrar fornecedores.' using errcode = '42501';
    end if;

    select p.id into v_id
      from public.pessoas p
     where p.empresa_id = v_empresa
       and private.pessoas_somente_digitos(p.documento) = v_doc
     limit 1;

    if v_id is null then
      insert into public.pessoas (
        id, empresa_id, nome, nome_fantasia, documento, telefone, cep, logradouro, numero, complemento,
        bairro, cidade, uf, inscricao_estadual, codigo_ibge, eh_fornecedor
      ) values (
        coalesce(new.id, gen_random_uuid()), v_empresa, new.razao_social, new.nome_fantasia, v_doc,
        new.telefone, new.cep, new.endereco, new.numero, new.complemento, new.bairro, new.municipio,
        new.uf, new.inscricao_estadual, new.codigo_ibge_municipio, true
      ) returning id into v_id;
    else
      update public.pessoas set
        eh_fornecedor = true,
        nome = coalesce(nullif(btrim(new.razao_social), ''), nome),
        nome_fantasia = coalesce(new.nome_fantasia, nome_fantasia),
        documento = v_doc,
        telefone = coalesce(new.telefone, telefone),
        cep = coalesce(new.cep, cep),
        logradouro = coalesce(new.endereco, logradouro),
        numero = coalesce(new.numero, numero),
        complemento = coalesce(new.complemento, complemento),
        bairro = coalesce(new.bairro, bairro),
        cidade = coalesce(new.municipio, cidade),
        uf = coalesce(new.uf, uf),
        inscricao_estadual = coalesce(new.inscricao_estadual, inscricao_estadual),
        codigo_ibge = coalesce(new.codigo_ibge_municipio, codigo_ibge)
      where id = v_id;
    end if;
    select * into new from public.fornecedores where id = v_id;
    return new;
  end if;

  if auth.uid() is not null and not private.perm_alguma(array['fornecedores','notas_entrada']) then
    raise exception 'Você não tem permissão para editar fornecedores.' using errcode = '42501';
  end if;
  update public.pessoas set
    nome = new.razao_social,
    nome_fantasia = new.nome_fantasia,
    documento = v_doc,
    telefone = new.telefone,
    cep = new.cep,
    logradouro = new.endereco,
    numero = new.numero,
    complemento = new.complemento,
    bairro = new.bairro,
    cidade = new.municipio,
    uf = new.uf,
    inscricao_estadual = new.inscricao_estadual,
    codigo_ibge = new.codigo_ibge_municipio,
    eh_fornecedor = true
  where id = old.id
    and (auth.uid() is null or empresa_id = private.empresa_id_ativa());
  if not found then
    raise exception 'Fornecedor não encontrado.';
  end if;
  select * into new from public.fornecedores where id = old.id;
  return new;
end;
$$;

create trigger clientes_view_insert
  instead of insert on public.clientes
  for each row execute function private.clientes_view_write();
create trigger clientes_view_update
  instead of update on public.clientes
  for each row execute function private.clientes_view_write();
create trigger fornecedores_view_insert
  instead of insert on public.fornecedores
  for each row execute function private.fornecedores_view_write();
create trigger fornecedores_view_update
  instead of update on public.fornecedores
  for each row execute function private.fornecedores_view_write();

revoke all on table public.clientes from public, anon;
revoke all on table public.fornecedores from public, anon;
grant select, insert, update on table public.clientes to authenticated;
grant select, insert, update on table public.fornecedores to authenticated;
grant all on table public.clientes to service_role;
grant all on table public.fornecedores to service_role;

-- A entrada manual trava a linha do fornecedor; visão não aceita FOR KEY SHARE.
create or replace function private.notas_entrada_manual_confirmar(p_empresa uuid, p_id uuid, p_entrada jsonb)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.empresa_id_ativa();
  v_usuario uuid := auth.uid();
  v_numero text := nullif(btrim(p_entrada->>'numero'), '');
  v_fornecedor_nome text := nullif(btrim(p_entrada->>'fornecedor_nome'), '');
  v_fornecedor uuid;
  v_nota uuid;
  v_ant numeric;
  v_nova numeric;
  v_nome text;
  v_unidade text;
  v_itens jsonb := p_entrada->'itens';
  v_item record;
begin
  if v_usuario is null or v_empresa is null or p_empresa is distinct from v_empresa
     or not coalesce(private.perm('notas_entrada'), false) then
    raise exception 'Sem permissão para lançar entradas nesta empresa.' using errcode = '42501';
  end if;
  if p_id is null or jsonb_typeof(p_entrada) is distinct from 'object'
     or coalesce(length(v_numero),0) > 60 or coalesce(length(v_fornecedor_nome),0) > 160
     or jsonb_typeof(v_itens) is distinct from 'array' then
    raise exception 'Confira os dados da entrada manual.';
  end if;
  if jsonb_array_length(v_itens) not between 1 and 200 then
    raise exception 'Informe entre 1 e 200 produtos.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_itens) as i(d)
    where coalesce(i.d->>'produto_id','') !~* '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$'
       or coalesce(i.d->>'quantidade','') !~ '^[0-9]{1,10}([.][0-9]{1,4})?$'
  ) then
    raise exception 'Cada produto precisa de uma quantidade positiva, com até 4 casas decimais.';
  end if;
  if exists (
    select 1 from jsonb_array_elements(v_itens) as i(d)
    group by (i.d->>'produto_id')::uuid
    having count(*) > 1 or min((i.d->>'quantidade')::numeric) <= 0
  ) then
    raise exception 'Informe uma quantidade positiva por produto, sem repetir o produto.';
  end if;

  if nullif(p_entrada->>'fornecedor_id','') is not null then
    select f.id, left(f.nome,160) into v_fornecedor, v_fornecedor_nome
      from public.pessoas f
     where f.empresa_id = v_empresa and f.id = (p_entrada->>'fornecedor_id')::uuid and f.eh_fornecedor
     for key share;
    if not found then
      raise exception 'Fornecedor não encontrado nesta empresa.';
    end if;
  end if;

  insert into public.notas_entrada
    (id, empresa_id, origem, fornecedor_id, fornecedor_manual_nome, numero, valor_total, status, criado_por, confirmado_em)
  values (p_id, v_empresa, 'manual', v_fornecedor, v_fornecedor_nome, v_numero, 0, 'confirmada', v_usuario, now())
  on conflict (id) do nothing returning id into v_nota;

  if v_nota is null then
    if exists (
      select 1 from public.notas_entrada n
       where n.id = p_id and n.empresa_id = v_empresa and n.criado_por = v_usuario
         and n.origem = 'manual' and n.status = 'confirmada'
         and n.numero is not distinct from v_numero
         and n.fornecedor_id is not distinct from v_fornecedor
         and (v_fornecedor is not null or n.fornecedor_manual_nome is not distinct from v_fornecedor_nome)
    ) and (
      select count(*) from public.notas_entrada_itens x
       where x.empresa_id=v_empresa and x.nota_entrada_id=p_id
    ) = jsonb_array_length(v_itens) and not exists (
      select 1 from jsonb_array_elements(v_itens) i(d)
       where not exists (
         select 1 from public.notas_entrada_itens x where x.empresa_id=v_empresa and x.nota_entrada_id=p_id
           and x.produto_id=(i.d->>'produto_id')::uuid and x.quantidade=(i.d->>'quantidade')::numeric
       )
    ) then
      return p_id;
    end if;
    raise exception 'Esta confirmação já foi usada. Confira o histórico de entradas antes de lançar novamente.';
  end if;

  for v_item in
    select (i.d->>'produto_id')::uuid produto_id, (i.d->>'quantidade')::numeric quantidade
      from jsonb_array_elements(v_itens) i(d) order by 1
  loop
    select p.nome,p.unidade_comercial,p.quantidade_estoque
      into v_nome,v_unidade,v_ant
      from public.produtos p
     where p.empresa_id = v_empresa and p.id = v_item.produto_id and p.ativo and p.tipo_fiscal = 'produto'
     for update;
    if not found then
      raise exception 'Um dos itens não é um produto ativo desta empresa. Confira a lista.';
    end if;
    v_nova := v_ant + v_item.quantidade;
    if v_nova > 9999999999.9999 then
      raise exception 'A quantidade ultrapassa o limite de estoque para %.', v_nome;
    end if;
    update public.produtos set quantidade_estoque = v_nova
     where empresa_id = v_empresa and id = v_item.produto_id;
    insert into public.notas_entrada_itens
      (empresa_id,nota_entrada_id,produto_id,descricao,unidade_comercial,quantidade,
       quantidade_estoque_anterior,quantidade_estoque_nova)
    values (v_empresa,v_nota,v_item.produto_id,left(v_nome,500),v_unidade,v_item.quantidade,v_ant,v_nova);
  end loop;
  return v_nota;
end;
$$;

create or replace function public.pessoas_vincular_garcom(p_pessoa_id uuid, p_perfil_id uuid)
returns void
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_stub uuid;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.eh_proprietario() then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_perfil_id and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.pessoas pe
     where pe.id = p_pessoa_id and pe.empresa_id = v_empresa
  ) then
    raise exception 'Pessoa não encontrada.';
  end if;

  select pe.id into v_stub
    from public.pessoas pe
   where pe.perfil_id = p_perfil_id and pe.id <> p_pessoa_id;

  if v_stub is not null then
    update public.pessoas set perfil_id = null, eh_garcom = false where id = v_stub;
    delete from public.pessoas
     where id = v_stub
       and not eh_cliente and not eh_fornecedor and perfil_id is null;
  end if;

  update public.pessoas
     set perfil_id = p_perfil_id,
         eh_garcom = true
   where id = p_pessoa_id and empresa_id = v_empresa;

  update public.perfis pf
     set nome = pe.nome
    from public.pessoas pe
   where pf.id = p_perfil_id and pe.id = p_pessoa_id;
end;
$$;

create or replace function public.pessoas_reativar_garcom(p_pessoa_id uuid, p_usuario text)
returns uuid
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_perfil uuid;
  v_usuario text := nullif(lower(btrim(p_usuario)), '');
  v_nome text;
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not private.eh_proprietario() then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if v_usuario is null or v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres.';
  end if;

  select pe.perfil_id, pe.nome into v_perfil, v_nome
    from public.pessoas pe
   where pe.id = p_pessoa_id and pe.empresa_id = v_empresa;
  if v_perfil is null then
    raise exception 'Esta pessoa ainda não tem login de garçom.';
  end if;
  if exists (
    select 1 from public.perfis p
     where p.empresa_id = v_empresa and lower(p.usuario) = v_usuario and p.id <> v_perfil
  ) then
    raise exception 'Este nome de usuário já está em uso nesta empresa.';
  end if;

  update public.perfis
     set ativo = true, usuario = v_usuario, nome = v_nome, tipo_acesso = 'garcom'
   where id = v_perfil and empresa_id = v_empresa and tipo_acesso = 'garcom';
  update public.pessoas set eh_garcom = true where id = p_pessoa_id and empresa_id = v_empresa;
  return v_perfil;
end;
$$;

create or replace function public.bar_garcom_atualizar(p_id uuid, p_nome text, p_usuario text)
returns void
language plpgsql
security definer
set search_path TO ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_nome    text := btrim(coalesce(p_nome, ''));
  v_usuario text := nullif(lower(btrim(p_usuario)), '');
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = (select auth.uid()) and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if length(v_nome) < 2 or length(v_nome) > 200 then
    raise exception 'Informe o nome do garçom (2 a 200 caracteres).';
  end if;
  if v_usuario is null or v_usuario !~ '^\S{2,60}$' then
    raise exception 'Informe um usuário sem espaços, de 2 a 60 caracteres.';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_id and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
  if exists (
    select 1 from public.perfis p
     where p.empresa_id = v_empresa and lower(p.usuario) = v_usuario and p.id <> p_id
  ) then
    raise exception 'Este nome de usuário já está em uso nesta empresa.';
  end if;
  update public.perfis set nome = v_nome, usuario = v_usuario where id = p_id and empresa_id = v_empresa;
  update public.pessoas set nome = v_nome where perfil_id = p_id and empresa_id = v_empresa;
end;
$$;

create or replace function public.bar_garcom_excluir(p_id uuid)
returns void
language plpgsql
security definer
set search_path TO ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
  v_uid     uuid := (select auth.uid());
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = v_uid and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  if p_id = v_uid then
    raise exception 'Você não pode excluir o seu próprio acesso por aqui.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = p_id and p.empresa_id = v_empresa and p.papel = 'funcionario'
       and p.ativo and p.tipo_acesso = 'garcom'
  ) then
    raise exception 'Garçom não encontrado.' using errcode = '42501';
  end if;
  update public.perfis set ativo = false where id = p_id and empresa_id = v_empresa;
  update public.pessoas set eh_garcom = false where perfil_id = p_id and empresa_id = v_empresa;
end;
$$;

drop function if exists public.bar_garcons_listar();

create function public.bar_garcons_listar()
returns table(id uuid, nome text, usuario text, criado_em timestamp with time zone, pessoa_id uuid)
language plpgsql
stable
security definer
set search_path TO ''
as $$
declare
  v_empresa uuid := private.exigir_empresa_ativa();
begin
  if not private.empresa_tem_modulo('bar') then
    raise exception 'Este recurso exige o módulo Bar ativo para esta empresa.' using errcode = '42501';
  end if;
  if not exists (
    select 1 from public.perfis p
     where p.id = (select auth.uid()) and p.empresa_id = v_empresa and p.papel = 'proprietario'
  ) then
    raise exception 'Você não tem permissão para gerenciar garçons.' using errcode = '42501';
  end if;
  return query
    select p.id, coalesce(pe.nome, p.nome), p.usuario, p.criado_em, pe.id
      from public.perfis p
      left join public.pessoas pe on pe.perfil_id = p.id
     where p.empresa_id = v_empresa
       and p.papel = 'funcionario'
       and p.ativo
       and p.tipo_acesso = 'garcom'
     order by coalesce(pe.nome, p.nome), p.id;
end;
$$;

create or replace function private.pessoas_sincronizar_nome_garcom()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  if new.perfil_id is not null and new.nome is distinct from old.nome then
    update public.perfis set nome = new.nome where id = new.perfil_id and empresa_id = new.empresa_id;
  end if;
  return new;
end;
$$;

create trigger pessoas_sincronizar_nome_garcom
  after update of nome on public.pessoas
  for each row execute function private.pessoas_sincronizar_nome_garcom();

revoke all on function public.pessoas_vincular_garcom(uuid, uuid) from public, anon;
revoke all on function public.pessoas_reativar_garcom(uuid, text) from public, anon;
grant execute on function public.pessoas_vincular_garcom(uuid, uuid) to authenticated;
grant execute on function public.pessoas_reativar_garcom(uuid, text) to authenticated;
grant execute on function public.bar_garcom_atualizar(uuid, text, text) to authenticated;
grant execute on function public.bar_garcom_excluir(uuid) to authenticated;
grant execute on function public.bar_garcons_listar() to authenticated;

comment on table public.pessoas is
  'Cadastro único de pessoas da empresa. As flags eh_cliente, eh_fornecedor e eh_garcom indicam o papel. O login do garçom fica em perfis, ligado por perfil_id.';
