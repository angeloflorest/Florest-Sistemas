"""Emite estrutura/rotinas de referência para PostgreSQL local, sem dados do ERP.

Uso: python tests/express/bootstrap.py | docker exec -i CONTAINER psql -U postgres -d BANCO
As funções auth.uid/roles abaixo simulam somente o contexto dos testes locais.
"""
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
REF = ROOT / 'supabase/schema-reference/2026-11-30'
structure = json.loads((REF / 'estrutura.json').read_text())
print("DO $$ BEGIN IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='anon') THEN CREATE ROLE anon; END IF; IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='authenticated') THEN CREATE ROLE authenticated; END IF; IF NOT EXISTS(SELECT 1 FROM pg_roles WHERE rolname='service_role') THEN CREATE ROLE service_role; END IF; END $$;")
print('CREATE EXTENSION IF NOT EXISTS pgcrypto; CREATE SCHEMA private; CREATE SCHEMA auth; CREATE SCHEMA extensions; CREATE SCHEMA cron; CREATE SCHEMA net;')
print('CREATE TABLE auth.users(id uuid PRIMARY KEY,email text,raw_user_meta_data jsonb,raw_app_meta_data jsonb,encrypted_password text);')
print("CREATE FUNCTION auth.uid() RETURNS uuid LANGUAGE sql STABLE AS $$ SELECT nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;")
print('SET check_function_bodies=off;')
for table in structure['tables']:
    columns = []
    for col in table['columns']:
        definition = f'"{col["name"]}" {col["type"]}'
        if col['identity']:
            definition += ' GENERATED ALWAYS AS IDENTITY'
        elif col['generated']:
            definition += f' GENERATED ALWAYS AS ({col["default"]}) STORED'
        elif col['default'] and not any(x in col['default'] for x in ['private.', 'nextval(', 'auth.']):
            definition += ' DEFAULT ' + col['default']
        if col['not_null']:
            definition += ' NOT NULL'
        columns.append(definition)
    print(f'CREATE TABLE {table["schema"]}."{table["name"]}"({",".join(columns)});')
for table in structure['tables']:
    for constraint in table['constraints']:
        if constraint['definition'].startswith(('PRIMARY KEY', 'UNIQUE')):
            print(f'ALTER TABLE {table["schema"]}."{table["name"]}" ADD CONSTRAINT "{constraint["name"]}" {constraint["definition"]};')
for view in structure['views']:
    print(f'CREATE VIEW {view["schema"]}.{view["name"]} AS {view["definition"]}')
for schema in ['public', 'private']:
    source = (REF / f'{schema}-functions.sql').read_text()
    print(source.replace('$function$\n', '$function$;\n').replace('AS $function$;', 'AS $function$'))
for table in structure['tables']:
    for constraint in table['constraints']:
        if constraint['definition'].startswith('CHECK'):
            print(f'ALTER TABLE {table["schema"]}."{table["name"]}" ADD CONSTRAINT "{constraint["name"]}" {constraint["definition"]};')
for trigger in structure['triggers']:
    if trigger['table'] in ['vendas', 'vendas_pagamentos', 'caixas', 'contas_receber', 'itens_venda']:
        print(trigger['definition'] + ';')
