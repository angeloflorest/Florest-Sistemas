// Run with @electric-sql/pglite installed (same as notas-entrada-vinculos.db.cjs).
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const { randomUUID } = require('node:crypto');
const { PGlite } = require('@electric-sql/pglite');
const migration = fs.readFileSync(path.join(__dirname,'../../../supabase/migrations/20261223173001_notas_entrada_manual.sql'),'utf8');
const [empresa, outra, usuario, fornecedor, fornecedorOutro, p1, p2, pOutro, inativo, xml] =
  Array.from({length:10}, () => randomUUID());

async function fixture() {
  const db = new PGlite();
  await db.exec(`
    create schema private; create schema auth;
    create role anon; create role authenticated; grant usage on schema private to authenticated;
    create function auth.uid() returns uuid language sql as $$select nullif(current_setting('test.uid',true),'')::uuid$$;
    create function private.empresa_id_ativa() returns uuid language sql as $$select nullif(current_setting('test.tenant',true),'')::uuid$$;
    create function private.perm(text) returns boolean language sql as $$select $1='notas_entrada' and current_setting('test.perm',true)='yes'$$;
    create table public.fornecedores (
      id uuid primary key, empresa_id uuid not null, razao_social text not null, unique(empresa_id,id));
    create table public.produtos (
      id uuid primary key, empresa_id uuid not null, nome text not null, unidade_comercial text,
      ativo boolean not null default true, tipo_fiscal text not null default 'produto',
      quantidade_estoque numeric(14,4) not null, preco_venda numeric(14,4) not null default 10,
      preco_custo numeric(14,4) not null default 5, unique(empresa_id,id));
    create table public.notas_entrada (
      id uuid primary key default gen_random_uuid(), empresa_id uuid not null, fornecedor_id uuid not null,
      chave_acesso text not null check(chave_acesso ~ '^[0-9]{44}$'), numero text, serie text, data_emissao date,
      data_entrada date default current_date, valor_produtos numeric(14,2) not null default 0,
      valor_desconto numeric(14,2) not null default 0, valor_frete numeric(14,2) not null default 0,
      valor_outras_despesas numeric(14,2) not null default 0, valor_total numeric(14,2) not null,
      forma_pagamento text not null check(forma_pagamento in ('a_vista','a_prazo')),
      status text not null, xml_conteudo text, criado_por uuid, confirmado_em timestamptz,
      unique(empresa_id,chave_acesso), unique(empresa_id,id),
      foreign key(empresa_id,fornecedor_id) references public.fornecedores(empresa_id,id));
    create table public.notas_entrada_itens (
      id bigint generated always as identity, empresa_id uuid not null, nota_entrada_id uuid not null,
      produto_id uuid not null, descricao text not null, unidade_comercial text, quantidade numeric(14,4) not null,
      quantidade_estoque_anterior numeric(14,4) not null, quantidade_estoque_nova numeric(14,4) not null,
      foreign key(empresa_id,nota_entrada_id) references public.notas_entrada(empresa_id,id),
      foreign key(empresa_id,produto_id) references public.produtos(empresa_id,id));
    create table public.despesas(id bigint generated always as identity);
    insert into public.fornecedores values ('${fornecedor}','${empresa}','Fornecedor A'),('${fornecedorOutro}','${outra}','Fornecedor B');
  `);
  await db.exec(`
    insert into public.produtos(id,empresa_id,nome,unidade_comercial,quantidade_estoque,ativo) values
      ('${p1}','${empresa}','Farinha','KG',5,true),('${p2}','${empresa}','Esfirra','UN',2,true),
      ('${pOutro}','${outra}','Esfirra','UN',8,true),('${inativo}','${empresa}','Inativo','UN',0,false);
    insert into public.notas_entrada(id,empresa_id,fornecedor_id,chave_acesso,valor_total,forma_pagamento,status,data_emissao,xml_conteudo)
      values ('${xml}','${empresa}','${fornecedor}', repeat('1',44),15,'a_vista','confirmada',current_date,'<nfe/>');
    set test.uid='${usuario}'; set test.tenant='${empresa}'; set test.perm='yes';
  `);
  await db.exec('begin;'+migration+'commit;');
  return db;
}
async function main() {
  const db = await fixture();
  const nota = randomUUID(), entrada = {itens:[{produto_id:p1,quantidade:'2.1250'},{produto_id:p2,quantidade:'10'}]};
  const chamar = (id, payload, e = empresa) => db.query('select public.notas_entrada_manual_confirmar($1,$2,$3) id',[e,id,payload]);
  const role = (r='authenticated') => db.exec('reset role; set role ' + r);
  const owner = () => db.exec('reset role;');
  const saldo = async p => Number((await db.query('select quantidade_estoque from public.produtos where id=$1',[p])).rows[0].quantidade_estoque);
  await role();
  assert.equal((await chamar(nota,entrada)).rows[0].id,nota);
  assert.equal((await chamar(nota,entrada)).rows[0].id,nota);
  await assert.rejects(chamar(nota,{...entrada,numero:'alteração'}),/confirmação já foi usada/);
  await assert.rejects(chamar(randomUUID(),entrada,outra),/Sem permissão/);
  await assert.rejects(chamar(randomUUID(),{...entrada,fornecedor_id:fornecedorOutro}),/Fornecedor não encontrado/);
  for (const id of [pOutro,inativo]) {
    await assert.rejects(chamar(randomUUID(),{itens:[...entrada.itens,{produto_id:id,quantidade:'1'}]}),/produto ativo desta empresa/);
  }
  for(const quantidade of ['0','-1','1.00001','NaN','Infinity']) {
    await assert.rejects(chamar(randomUUID(),{itens:[{produto_id:p1,quantidade}]}),/quantidade/i);
  }
  await assert.rejects(chamar(randomUUID(),{itens:[...entrada.itens,entrada.itens[0]]}),/sem repetir/);
  await db.exec("set test.perm='no';");
  await assert.rejects(chamar(randomUUID(),entrada),/Sem permissão/);
  await db.exec("set test.perm='yes';");
  await role('anon');
  await assert.rejects(chamar(randomUUID(),entrada),/permission denied/);
  await owner();
  assert.equal(await saldo(p1),7.125);
  assert.equal(await saldo(p2),12);
  assert.equal(await saldo(pOutro),8);
  assert.equal(await saldo(inativo),0);
  const cab=(await db.query('select origem,numero,fornecedor_id,chave_acesso,data_emissao,forma_pagamento,xml_conteudo from public.notas_entrada where id=$1',[nota])).rows[0];
  assert.deepEqual(cab,{origem:'manual',numero:null,fornecedor_id:null,chave_acesso:null,data_emissao:null,forma_pagamento:null,xml_conteudo:null});
  const hist=(await db.query("select quantidade_estoque_anterior::text antes, quantidade_estoque_nova::text depois from public.notas_entrada_itens where nota_entrada_id=$1 and produto_id=$2",[nota,p1])).rows[0];
  assert.deepEqual(hist,{antes:'5.0000',depois:'7.1250'});
  assert.equal((await db.query('select count(*)::int n from public.notas_entrada')).rows[0].n,2);
  assert.equal((await db.query('select count(*)::int n from public.despesas')).rows[0].n,0);
  assert.equal((await db.query('select origem from public.notas_entrada where id=$1',[xml])).rows[0].origem,'xml');
  await assert.rejects(db.query("insert into public.notas_entrada(empresa_id,valor_total,status) values($1,0,'confirmada')",[empresa]),/notas_entrada_origem_campos_check/);
  const segunda = randomUUID(), terceira = randomUUID();
  await role();
  await chamar(segunda,{numero:'Recibo 13',fornecedor_id:fornecedor,itens:[entrada.itens[0]]});
  await chamar(terceira,{fornecedor_nome:'Fornecedor balcão',itens:[entrada.itens[1]]});
  await db.exec(`set test.tenant='${outra}';`);
  await chamar(randomUUID(),{itens:[{produto_id:pOutro,quantidade:'2'}]},outra);
  await owner();
  assert.equal(await saldo(pOutro),10);
  assert.deepEqual((await db.query('select numero,fornecedor_id,fornecedor_manual_nome from public.notas_entrada where id=$1',[segunda])).rows[0],
    {numero:'Recibo 13',fornecedor_id:fornecedor,fornecedor_manual_nome:'Fornecedor A'});
  assert.deepEqual((await db.query('select fornecedor_id,fornecedor_manual_nome from public.notas_entrada where id=$1',[terceira])).rows[0],
    {fornecedor_id:null,fornecedor_manual_nome:'Fornecedor balcão'});
  await db.close();
  console.log('PASS: estoque, histórico, dados opcionais, retry, rollback, empresa, permissões e XML.');
}
if(require.main === module) main().catch(e=>{console.error(e);process.exitCode=1;});
module.exports={fixture,empresa,usuario,fornecedor,p1,p2};
