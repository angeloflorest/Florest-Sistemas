"""Testes em banco descartável LOCAL. Nunca conectar ao ERP ou usar credenciais reais."""
import json,sys,uuid
from pathlib import Path
import psycopg
root=Path(__file__).resolve().parents[2]
dsn="postgresql://postgres:postgres@127.0.0.1:55439/conector_teste_ts_codex"
with psycopg.connect(dsn.rsplit('/',1)[0]+"/postgres",autocommit=True) as c:
    if not c.execute("select 1 from pg_database where datname='conector_teste_ts_codex'").fetchone():c.execute("create database conector_teste_ts_codex")
setup="""
drop schema if exists private cascade;drop schema if exists vault cascade;drop schema if exists auth cascade;drop schema public cascade;
create schema public;create schema private;create schema vault;create schema auth;
do $$begin if not exists(select 1 from pg_roles where rolname='anon')then create role anon;end if;if not exists(select 1 from pg_roles where rolname='authenticated')then create role authenticated;end if;if not exists(select 1 from pg_roles where rolname='service_role')then create role service_role;end if;end$$;
grant usage on schema public to authenticated,anon,service_role;
create function auth.uid() returns uuid language sql stable as $$select nullif(current_setting('teste.uid',true),'')::uuid$$;
create function private.perm_alguma(text[]) returns boolean language sql stable as $$select true$$;
create function private.fiscal_chave_valida(c text) returns boolean language sql immutable as $$select c ~ '^[0-9]{44}$'$$;
create table public.empresas(id uuid primary key);
create table public.configuracoes_fiscais(empresa_id uuid primary key references public.empresas(id),nfce_ambiente text not null default 'homologacao',atualizado_em timestamptz);
create table public.documentos_fiscais(id uuid primary key,empresa_id uuid not null references public.empresas(id),venda_id uuid not null,tipo_documento text not null default 'nfce',status text not null default 'nao_emitida',numero text,serie text,chave_acesso text,protocolo text,provedor_id text,tp_ambiente text,ambiente text,retorno_provedor jsonb,atualizado_em timestamptz,c_stat text,xml_conteudo text,mensagem_rejeicao text,dh_recebimento timestamptz,dh_emissao timestamptz);
create table public.documentos_fiscais_eventos(id uuid primary key default gen_random_uuid(),documento_fiscal_id uuid,empresa_id uuid,tipo_evento text,status text,c_stat text,mensagem text);
create table vault.secrets(id uuid primary key default gen_random_uuid(),secret text,name text unique,description text);
create view vault.decrypted_secrets as select id,secret as decrypted_secret from vault.secrets;
create function vault.create_secret(new_secret text,new_name text default null,new_description text default '',new_key_id uuid default null) returns uuid language plpgsql as $$declare i uuid;begin insert into vault.secrets(secret,name,description)values(new_secret,new_name,new_description)returning id into i;return i;end$$;
create function vault.update_secret(secret_id uuid,new_secret text default null,new_name text default null,new_description text default null,new_key_id uuid default null) returns void language sql as $$update vault.secrets set secret=coalesce(new_secret,secret) where id=secret_id$$;
grant select,insert,update on public.configuracoes_fiscais,public.documentos_fiscais to authenticated;
"""
passed=[]
with psycopg.connect(dsn,autocommit=True) as c:
    c.execute(setup)
    empresa=str(uuid.uuid4());outra=str(uuid.uuid4());doc=str(uuid.uuid4());venda=str(uuid.uuid4())
    c.execute("insert into public.empresas values(%s),(%s)",(empresa,outra))
    c.execute("insert into public.configuracoes_fiscais(empresa_id)values(%s),(%s)",(empresa,outra))
    c.execute((root/'supabase/migrations/20261228235524_conector_nfce_typescript_homologacao.sql').read_text(encoding='utf-8'))
    def ok(nome,cond):assert cond,nome;passed.append(nome)
    def bloqueia(nome,sql,args=()):
        try:c.execute(sql,args)
        except psycopg.Error:passed.append(nome)
        else:raise AssertionError(nome+" não bloqueou")
    ok('empresas atuais permanecem Dados Jah',c.execute("select bool_and(nfce_motor='dadosjah') from public.configuracoes_fiscais").fetchone()[0])
    c.execute("set role authenticated");c.execute("update public.configuracoes_fiscais set nfce_motor='conector_supabase' where empresa_id=%s",(empresa,));c.execute("reset role")
    ok('cliente não troca emissor diretamente',c.execute("select nfce_motor='dadosjah' from public.configuracoes_fiscais where empresa_id=%s",(empresa,)).fetchone()[0])
    c.execute("update public.configuracoes_fiscais set nfce_motor='conector_supabase' where empresa_id=%s",(empresa,))
    bloqueia('produção bloqueada',"update public.configuracoes_fiscais set nfce_ambiente='producao' where empresa_id=%s",(empresa,))
    for role in ['anon','authenticated']:
        ok(role+' sem RPC de certificado',not c.execute("select has_function_privilege(%s,'public.nfce_direta_certificado(uuid,jsonb,jsonb)','EXECUTE')",(role,)).fetchone()[0])
        ok(role+' sem RPC de emissão interna',not c.execute("select has_function_privilege(%s,'public.nfce_direta_operar(text,uuid,uuid,jsonb)','EXECUTE')",(role,)).fetchone()[0])
    ok('service_role executa RPC interna',c.execute("select has_function_privilege('service_role','public.nfce_direta_operar(text,uuid,uuid,jsonb)','EXECUTE')").fetchone()[0])
    retorno={'emissao_tentativa':{'situacao':'em_curso','nNF':1,'serie':'1','cNF':'12345678','tpAmb':'2'}}
    c.execute("insert into public.documentos_fiscais(id,empresa_id,venda_id,status,numero,serie,retorno_provedor)values(%s,%s,%s,'processando','1','1',%s)",(doc,empresa,venda,json.dumps(retorno)))
    gerados=root/'supabase/functions/_shared/nfce-direta/tests/gerados';xml=(gerados/'normal-00-rtc.xml').read_text(encoding='utf-8')
    from lxml import etree
    chave=etree.fromstring(xml.encode()).find('{*}infNFe').get('Id')[3:]
    entrada={'empresa_id':empresa,'data_emissao':'2026-12-28T12:00:00-03:00'}
    dados={'numero':1,'serie':1,'cNF':'12345678','chave':chave,'emissor':{},'entrada':entrada,'xml_assinado':xml}
    def rpc(acao,dados=None,emp=empresa):return c.execute('select public.nfce_direta_operar(%s,%s,%s,%s)',(acao,emp,doc,json.dumps(dados or {}))).fetchone()[0]
    inicio=rpc('iniciar',dados);ok('XML salvo antes do envio',inicio['iniciado'] and inicio['documento']['xml_assinado']==xml)
    ok('clique repetido não inicia envio',not rpc('iniciar',dados)['iniciado'])
    bloqueia('outra empresa não consulta tentativa','select public.nfce_direta_operar(%s,%s,%s,%s)',('obter',outra,doc,'{}'))
    ok('lease impede operação simultânea',rpc('consultar')['ocupado'])
    bloqueia('não libera para Dados Jah após timeout',"update public.configuracoes_fiscais set nfce_motor='dadosjah' where empresa_id=%s",(empresa,))
    bloqueia('não desbloqueia documento em envio',"update public.documentos_fiscais set status='rejeitada' where id=%s",(doc,))
    bloqueia('não muda identidade fiscal',"update public.documentos_fiscais set numero='2' where id=%s",(doc,))
    bloqueia('não cria segunda NFC-e da venda',"insert into public.documentos_fiscais(id,empresa_id,venda_id)values(%s,%s,%s)",(str(uuid.uuid4()),empresa,venda))
    bloqueia('não apaga tentativa pendente',"delete from public.documentos_fiscais where id=%s",(doc,))
    desconhecida={'situacao':'desconhecida','cStat':'217','motivo':'Consulta sintética sem autorização','xml_retorno':''}
    atual=rpc('resultado',{'lease':inicio['documento']['lease'],'resultado':desconhecida})
    ok('217 mantém documento pendente',atual['situacao']=='desconhecida' and c.execute('select status from public.documentos_fiscais where id=%s',(doc,)).fetchone()[0]=='processando')
    bloqueia('217 não libera troca de emissor',"update public.configuracoes_fiscais set nfce_motor='dadosjah' where empresa_id=%s",(empresa,))
    consulta=rpc('consultar');ok('consulta recupera lease encerrada',not consulta['ocupado'])
    bloqueia('resultado de lease antiga é recusado','select public.nfce_direta_operar(%s,%s,%s,%s)',('resultado',empresa,doc,json.dumps({'lease':inicio['documento']['lease'],'resultado':desconhecida})))
    autorizada={'situacao':'autorizada','cStat':'100','motivo':'Autorização sintética','protocolo':'131260000000001','recebido_em':'2026-12-28T12:00:01-03:00','xml_final':(gerados/'autorizada.xml').read_text(encoding='utf-8')}
    atual=rpc('resultado',{'lease':consulta['documento']['lease'],'resultado':autorizada})
    ok('autorização conciliada no ERP',atual['situacao']=='autorizada' and c.execute('select status from public.documentos_fiscais where id=%s',(doc,)).fetchone()[0]=='autorizada')
    c.execute("update public.configuracoes_fiscais set nfce_motor='dadosjah' where empresa_id=%s",(empresa,));ok('retorno manual permitido após conciliação',True)
    cancel=rpc('cancelar',{'xml':(gerados/'cancelamento.xml').read_text(encoding='utf-8')});ok('cancelamento persistido antes do envio',cancel['documento']['cancelamento_pendente'])
    atual=rpc('resultado_cancelamento',{'lease':cancel['documento']['lease'],'resultado':desconhecida});ok('timeout de cancelamento preserva autorização e pendência',atual['situacao']=='autorizada' and atual['cancelamento_pendente'])
    consulta=rpc('consultar');cancelada={'situacao':'cancelada','cStat':'135','motivo':'Evento sintético','protocolo':'131260000000002','recebido_em':'2026-12-28T12:01:00-03:00','xml_retorno':'<fixture/>'}
    atual=rpc('resultado',{'lease':consulta['documento']['lease'],'resultado':cancelada});ok('consulta concilia cancelamento',atual['situacao']=='cancelada' and not atual['cancelamento_pendente'])
    ok('XML autorizado preservado após cancelar',atual['xml_final']==autorizada['xml_final'])
    ok('auditoria de emissão e cancelamento',c.execute('select count(*) from public.documentos_fiscais_eventos where documento_fiscal_id=%s',(doc,)).fetchone()[0]>=4)
print(json.dumps({'testes_sql':len(passed),'passaram':passed},ensure_ascii=False,indent=2))
