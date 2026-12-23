// Pass a copy of pg_get_functiondef(public.contas_pagar_criar) as argv[2].
const {fixture,empresa,p1}=require('./notas-entrada-manual.db.cjs');
const assert=require('node:assert/strict');
const read=f=>require('node:fs').readFileSync(f,'utf8');
async function test(){
 const db=await fixture();
 await db.exec(`
 create or replace function private.perm(text) returns boolean language sql as $$select current_setting('test.perm')='yes'$$;
 create function private.exigir_empresa_ativa() returns uuid language sql as $$select private.empresa_id_ativa()$$;
 create function private.empresa_tem_modulo(text) returns boolean language sql as $$select $1=current_setting('test.modulo')$$;
 set test.modulo='express';
 alter table despesas add empresa_id uuid,add descricao text,add valor numeric,add data date,add vencimento date,
 add status text,add observacoes text,add origem_caixa text,add cp_tipo text,add cp_lote uuid,add cp_parcela int,
 add cp_quantidade int,add cp_solicitacao jsonb,add fornecedor_id uuid,add nota_entrada_id uuid,add categoria text;
 `);
 await db.exec(read(process.argv[2]));
 await db.exec('begin;'+read(__dirname+'/../../../supabase/migrations/20261223193000_entrada_manual_titulo.sql')+'commit;set role authenticated;');
 const id=crypto.randomUUID(),nova=crypto.randomUUID(),itens={itens:[{produto_id:p1,quantidade:'600'}]};
 const salvar=(nota,entrada,valor='130.50',e=empresa)=>db.query('select public.entrada_manual_titulo($1,$2,$3,$4)',[e,nota,entrada,{valor,vencimento:'2027-01-01',origem:'PDV'}]);
 await db.query('select public.notas_entrada_manual_confirmar($1,$2,$3)',[empresa,id,itens]);
 await assert.rejects(salvar(id,null,'12',crypto.randomUUID()),/acesso/);
 await salvar(id,null);await salvar(id,null);
 await assert.rejects(salvar(id,null,'999'),/vinculada/);
 await db.exec("set test.modulo='pdv'");
 await assert.rejects(salvar(crypto.randomUUID(),itens,'-5'),/valor/);
 await salvar(nova,itens);await salvar(nova,itens);
 await db.exec('reset role');
 assert.equal(Number((await db.query('select quantidade_estoque from produtos where id=$1',[p1])).rows[0].quantidade_estoque),1205);
 assert.deepEqual((await db.query("select origem_caixa from despesas where valor=130.50 and status='pendente' and nota_entrada_id is not null order by id")).rows.map(x=>x.origem_caixa),['EXPRESS','PDV']);
 await db.close();console.log('PASS entrada e título');
}
test().catch(e=>{console.error(e.message,e.detail);process.exitCode=1});
