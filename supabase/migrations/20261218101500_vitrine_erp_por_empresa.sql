create table private.vitrine_lojas (
 empresa uuid primary key references public.empresas(id) on delete cascade,
 slug text unique check(slug ~ '^[a-z0-9][a-z0-9-]{2,59}$'),
 draft jsonb not null default '{}', live jsonb, versao int not null default 0
);
create table private.vitrine_pedidos (
 id uuid primary key, empresa uuid not null references private.vitrine_lojas(empresa),
 criado timestamptz not null default now(), dados jsonb not null, estado text not null default 'Novo'
);
create index vitrine_fila on private.vitrine_pedidos(empresa,criado desc);
alter table private.vitrine_lojas enable row level security;
alter table private.vitrine_pedidos enable row level security;
revoke all on private.vitrine_lojas,private.vitrine_pedidos from public,anon,authenticated;
create function public.vitrine_admin(acao text, d jsonb default '{}') returns jsonb language plpgsql security definer set search_path='' as $$
declare e uuid:=private.empresa_id_ativa(); l private.vitrine_lojas; c jsonb; r jsonb; n int;
begin
if e is null or not exists(select from public.perfis where id=auth.uid() and empresa_id=e and ativo and papel='proprietario') then raise exception 'Acesso reservado ao proprietário';end if;
if acao='pedidos' then
select coalesce(jsonb_agg(to_jsonb(x)),'[]') into r from (select id,criado,dados,estado from private.vitrine_pedidos where empresa=e order by criado desc limit 30 offset greatest(0,coalesce((d->>'pagina')::int,0))*30) x;return r;
elsif acao='estado' then
update private.vitrine_pedidos set estado=d->>'estado' where empresa=e and id=(d->>'id')::uuid and d->>'estado' in ('Novo','Confirmado','Em separação','Concluído','Cancelado');
if not found then raise exception 'Pedido inválido';end if; return 'true';
end if;
if acao in ('salvar','publicar','pausar') then
insert into private.vitrine_lojas(empresa) values(e) on conflict do nothing;
select * into l from private.vitrine_lojas where empresa=e for update;
if (d->>'versao')::int is distinct from l.versao then raise exception 'Outra janela alterou este site. Reabra a aba.';end if;
if acao='pausar' then update private.vitrine_lojas set live=null,versao=versao+1 where empresa=e;
else
c:=d->'config';
if c is null or coalesce(c->>'slug','') !~ '^[a-z0-9][a-z0-9-]{2,59}$' or length(trim(coalesce(c->>'nome',''))) not between 1 and 90 or octet_length(c::text)>3000000 or jsonb_typeof(c->'itens') is distinct from 'array' then raise exception 'Confira nome, endereço e tamanho do catálogo.';end if;
if acao='publicar' and coalesce(c->>'retirada','')<>'true' and coalesce(c->>'entrega','')<>'true' then raise exception 'Escolha entrega ou retirada.';end if;
select count(distinct p.id) into n from jsonb_to_recordset(c->'itens') i(id uuid) join public.produtos p on p.id=i.id and p.empresa_id=e and p.ativo;
if n<>jsonb_array_length(c->'itens') then raise exception 'Remova itens repetidos ou inativos.';end if;
if acao='publicar' and n=0 then raise exception 'Selecione produtos antes de publicar.';end if;
update private.vitrine_lojas set draft=c,versao=versao+1,slug=case when acao='publicar' or live is null then c->>'slug' else slug end,live=case when acao='publicar' then c else live end where empresa=e;
end if;
elsif acao<>'abrir' then raise exception 'Ação inválida';end if;
select * into l from private.vitrine_lojas where empresa=e;
return jsonb_build_object('versao',coalesce(l.versao,0),'config',coalesce(l.draft,'{}'),'nome',(select nome from public.empresas where id=e),'online',case when l.live is not null then l.slug end,'produtos',(select coalesce(jsonb_agg(jsonb_build_object('id',id,'nome',nome,'codigo',codigo,'preco',preco_venda,'categoria',categoria) order by nome),'[]') from public.produtos where empresa_id=e and ativo));
exception when unique_violation then raise exception 'Endereço já reservado. Escolha outro.';
end $$;
revoke all on function public.vitrine_admin(text,jsonb) from public,anon;
grant execute on function public.vitrine_admin(text,jsonb) to authenticated;

create function public.vitrine_publica(loja text, pedido jsonb default null) returns jsonb language plpgsql security definer set search_path='' as $$
declare e uuid; c jsonb; itens jsonb; k uuid; f text; dados jsonb; total numeric; n int;
begin
select l.empresa,l.live into e,c from private.vitrine_lojas l join public.empresas a on a.id=l.empresa where l.slug=loja and a.status_conta='aprovado' and not a.bloqueado;
if c is null then raise exception 'Loja indisponível';end if;
if pedido is null then
select coalesce(jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'preco',p.preco_venda,'foto',x->>'foto','categoria',x->>'categoria','descricao',x->>'descricao','destaque',x->'destaque') order by ord),'[]') into itens from jsonb_array_elements(c->'itens') with ordinality as a(x,ord) join public.produtos p on p.empresa_id=e and p.ativo and p.id=(x->>'id')::uuid;
return (c-'itens')||jsonb_build_object('itens',itens);
end if;
k:=(pedido->>'chave')::uuid; f:=pedido->>'modo';
if k is null or length(pedido::text)>10000 or coalesce(length(trim(pedido->>'nome')),0) not between 2 and 90 or coalesce(pedido->>'telefone','') !~ '^[0-9]{10,11}$' or f is null or f not in ('entrega','retirada') or c->>f is distinct from 'true' or (f='entrega' and length(trim(coalesce(pedido->>'endereco','')))<8) or coalesce(jsonb_array_length(pedido->'itens'),0) not between 1 and 60 then raise exception 'Confira seus dados e os itens.';end if;
perform pg_advisory_xact_lock(hashtextextended(e::text,0));
if exists(select from private.vitrine_pedidos where id=k and empresa=e) then return jsonb_build_object('id',k);end if;
if (select count(*) from private.vitrine_pedidos where empresa=e and criado>now()-interval '5 minutes' and vitrine_pedidos.dados->>'telefone'=pedido->>'telefone')>=4 then raise exception 'Aguarde alguns minutos.';end if;
select count(distinct p.id),sum(i.qtd*p.preco_venda),jsonb_agg(jsonb_build_object('id',p.id,'nome',p.nome,'qtd',i.qtd,'preco',p.preco_venda)) into n,total,itens
from jsonb_to_recordset(pedido->'itens') i(id uuid,qtd int,preco numeric) join public.produtos p on p.id=i.id and p.empresa_id=e and p.ativo and p.preco_venda=i.preco where i.qtd between 1 and 99 and exists(select from jsonb_array_elements(c->'itens') x where x->>'id'=i.id::text);
if n<>jsonb_array_length(pedido->'itens') then raise exception 'Produto ou preço alterado. Atualize a página.';end if;
dados:=jsonb_build_object('nome',pedido->>'nome','telefone',pedido->>'telefone','modo',f,'endereco',left(pedido->>'endereco',350),'obs',left(pedido->>'obs',350),'total',total,'itens',itens);
insert into private.vitrine_pedidos(id,empresa,dados) values(k,e,dados);
return jsonb_build_object('id',k);
end $$;
revoke all on function public.vitrine_publica(text,jsonb) from public;
grant execute on function public.vitrine_publica(text,jsonb) to anon,authenticated;

