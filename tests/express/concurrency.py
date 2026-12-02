"""Exercita finalizações simultâneas somente no PostgreSQL local de testes."""
from concurrent.futures import ThreadPoolExecutor
import json
import os
import subprocess
import time
import uuid

CONTAINER = os.environ.get('EXPRESS_TEST_CONTAINER', 'florest-express-test')
DATABASE = os.environ.get('EXPRESS_TEST_DATABASE', 'express4')
UID = 'a0000000-0000-4000-8000-000000000001'

def call(action, data=None, key=None):
    def quote(value):
        return "'" + str(value).replace("'", "''") + "'"
    query = f"SET request.jwt.claim.sub={quote(UID)}; SELECT public.express_rpc({quote(action)},{quote(json.dumps(data or {}))}::jsonb,{quote(key or str(uuid.uuid4()))}::uuid);"
    p = subprocess.run(['docker', 'exec', '-i', CONTAINER, 'psql', '-U', 'postgres', '-d', DATABASE, '-qAt', '-v', 'ON_ERROR_STOP=1'], input=query, text=True, capture_output=True)
    if p.returncode:
        raise RuntimeError(p.stderr)
    return json.loads(p.stdout)

def prepare():
    order = call('abrir', {'origem': 'pdv'})
    call('lancar', {'id': order['id'], 'versao': 1, 'itens': [{'id': str(uuid.uuid4()), 'produto_id': 'b0000000-0000-4000-8000-000000000004', 'quantidade': 1, 'catalogo_versao': 0}]})
    return {'id': order['id'], 'versao': 2, 'pagamentos': [{'forma_pagamento': 'Pix', 'valor': 3}]}

before = time.monotonic()
with ThreadPoolExecutor(max_workers=8) as pool:
    prepared = list(pool.map(lambda _: prepare(), range(24)))
    results = list(pool.map(lambda order: call('finalizar', order), prepared))
assert len({x['senha'] for x in results}) == 24
assert len({x['ordem'] for x in results}) == 24
assert len({x['venda_id'] for x in results}) == 24
order = prepare(); key = str(uuid.uuid4())
with ThreadPoolExecutor(max_workers=8) as pool:
    replays = list(pool.map(lambda _: call('finalizar', order, key), range(8)))
assert all(x == replays[0] for x in replays)
with ThreadPoolExecutor(max_workers=8) as pool:
    list(pool.map(lambda result: call('entregar', {'id': result['id']}), results + [replays[0]]))
print(f'Concorrência aprovada: 24 vendas paralelas com senhas únicas; 8 repetições da mesma finalização retornam uma única venda. {time.monotonic() - before:.2f}s no ambiente local.')
