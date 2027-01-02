"""Banco descartável local, sem conexão com empresas ou certificados reais."""
import json,uuid
from pathlib import Path
import psycopg
root=Path(__file__).resolve().parents[2]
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
dsn='postgresql://postgres:postgres@127.0.0.1:55439/conector_revisao_codex'
with psycopg.connect(dsn.rsplit('/',1)[0]+'/postgres',autocommit=True) as c:
    if not c.execute("select 1 from pg_database where datname='conector_revisao_codex'").fetchone():c.execute('create database conector_revisao_codex')
passed=[]
with psycopg.connect(dsn,autocommit=True) as c:
    c.execute(setup)
    c.execute('create table public.perfis(id uuid,empresa_id uuid,ativo boolean)')
    c.execute((root/'supabase/migrations/20261228235524_conector_nfce_typescript_homologacao.sql').read_text(encoding='utf-8'))
    c.execute((root/'supabase/migrations/20270102110000_conector_fiscal_producao_inutilizacao_contingencia.sql').read_text(encoding='utf-8'))
    c.execute((root/'supabase/migrations/20270102150414_corrigir_recuperacao_conector_fiscal.sql').read_text(encoding='utf-8'))
    def ok(nome,cond):assert cond,nome;passed.append(nome)
    def falha(nome,fn):
        try:fn()
        except psycopg.Error:passed.append(nome)
        else:raise AssertionError(nome)
    empresa,outra,doc,venda=[str(uuid.uuid4()) for _ in range(4)]
    c.execute('insert into public.empresas values(%s),(%s)',(empresa,outra))
    c.execute("insert into public.configuracoes_fiscais(empresa_id,nfce_motor,nfce_ambiente)values(%s,'conector_supabase','homologacao'),(%s,'dadosjah','homologacao')",(empresa,outra))
    chave='3127'+'01'+'12345678000195'+'65'+'001'+'000000001'+'9'+'12345678'+'0'
    dados={'numero':1,'serie':1,'cNF':'12345678','chave':chave,'emissor':{},'entrada':{'empresa_id':empresa,'data_emissao':'2027-01-02T10:00:00-03:00'},'xml_assinado':'<teste/>','tpAmb':'2','modelo':'65'}
    retorno={'emissao_tentativa':{'situacao':'em_curso','cNF':'12345678','tpAmb':'2'}}
    c.execute("insert into public.documentos_fiscais(id,empresa_id,venda_id,status,numero,serie,retorno_provedor)values(%s,%s,%s,'processando','1','1',%s)",(doc,empresa,venda,json.dumps(retorno)))
    def rpc(acao,dados=None,emp=empresa):return c.execute('select public.nfce_direta_operar(%s,%s,%s,%s)',(acao,emp,doc,json.dumps(dados or {}))).fetchone()[0]
    inicio=rpc('iniciar',dados);n=rpc('contingencia',{'lease':inicio['documento']['lease']})
    ok('contingência ainda não transmitida',n['situacao']=='contingencia')
    envio=rpc('transmitir_contingencia')['documento']
    ok('estado enviando persistido antes do transporte',envio['situacao']=='enviando')
    ok('consulta paralela respeita lease',rpc('consultar')['ocupado'])
    c.execute("update private.nfce_direta_documentos set lease_ate=now()-interval '1 second'")
    falha('interrupção não permite retransmitir',lambda:rpc('transmitir_contingencia'))
    falha('interrupção não permite trocar para Dados Jah',lambda:c.execute("update public.configuracoes_fiscais set nfce_motor='dadosjah' where empresa_id=%s",(empresa,)))
    consulta=rpc('consultar')['documento']
    r=rpc('resultado',{'lease':consulta['lease'],'resultado':{'situacao':'desconhecida','cStat':'217','motivo':'Não consta','xml_retorno':'<teste/>'}})
    ok('consulta 217 preserva desconhecida',r['situacao']=='desconhecida')
    falha('217 não reabre contingência',lambda:rpc('transmitir_contingencia'))
    falha('lease anterior não grava resultado',lambda:rpc('resultado',{'lease':envio['lease'],'resultado':{'situacao':'rejeitada'}}))
    lease=rpc('consultar')['documento']['lease']
    rpc('resultado',{'lease':lease,'resultado':{'situacao':'autorizada','cStat':'100','protocolo':'131270000000001','xml_final':'<autorizada/>','recebido_em':'2027-01-02T10:00:01-03:00'}})
    cancel=rpc('cancelar',{'xml':'<evento/>'})['documento']
    rpc('resultado_cancelamento',{'lease':cancel['lease'],'resultado':{'situacao':'desconhecida'}})
    lease=rpc('consultar')['documento']['lease']
    n=rpc('resultado',{'lease':lease,'resultado':{'situacao':'cancelada','cStat':'135','protocolo':'131270000000002'}})
    ok('consulta recupera comprovante de cancelamento',n['cancelamento_resultado']['protocolo']=='131270000000002')
    ok('XML autorizado preservado',n['xml_final']=='<autorizada/>' and not n['cancelamento_pendente'])
    falha('outra empresa não consulta',lambda:rpc('obter',emp=outra))
    def inut(acao,dados,id=None,emp=empresa):return c.execute('select public.nfce_direta_inutilizar(%s,%s,%s,%s)',(emp,id,acao,json.dumps(dados))).fetchone()[0]
    p={'modelo':'65','serie':1,'inicio':100,'fim':105,'justificativa':'Teste sintético local de inutilização','ambiente':'homologacao','tp_amb':'2','ano':'27','xml':'<teste/>'}
    novo=inut('iniciar',p);id=novo['documento']['id'];ok('inutilização registrada antes da rede',novo['iniciado'])
    ok('repetição não envia de novo',not inut('iniciar',p)['iniciado'])
    ok('faixa sobreposta bloqueada',not inut('iniciar',{**p,'inicio':104,'fim':110})['iniciado'])
    falha('outra empresa não grava resultado',lambda:inut('resultado',{'situacao':'desconhecida'},id,outra))
    falha('102 sem protocolo não confirma',lambda:inut('resultado',{'situacao':'inutilizada','cStat':'102'},id))
    inut('resultado',{'situacao':'desconhecida','motivo':'timeout'},id)
    ok('timeout permanece durável',not inut('iniciar',p)['iniciado'])
    falha('número de cupom usado não inutiliza',lambda:inut('iniciar',{**p,'inicio':1,'fim':1}))
    for papel in ['anon','authenticated']:
        ok(papel+' sem RPC privilegiada',not c.execute("select has_function_privilege(%s,'public.nfce_direta_inutilizar(uuid,uuid,text,jsonb)','execute')",(papel,)).fetchone()[0])
    ok('service_role pode operar',c.execute("select has_function_privilege('service_role','public.nfce_direta_inutilizar(uuid,uuid,text,jsonb)','execute')").fetchone()[0])
print(json.dumps({'testes_sql':len(passed),'aprovados':passed},ensure_ascii=False,indent=2))
