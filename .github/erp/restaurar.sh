#!/bin/sh
# Executar como postgres em contêiner descartável sem rede nem volume persistente.
set -eu
[ -f /.dockerenv ] && [ "$(id -un)" = postgres ] && [ "$(ls /sys/class/net)" = lo ] || exit 1
umask 077
work=$(mktemp -d)
export PGHOST="$work" PGUSER=postgres PGDATABASE=postgres
start_cluster() {
  export PGDATA="$work/$1"
  initdb --no-locale -E UTF8 --auth-local=trust --auth-host=reject > /dev/null
  pg_ctl -o "-k $work -h ''" -l "$work/$1.log" -w start
  sql -c 'CREATE ROLE leitor_a;'
  if [ "$1" = origem ]; then sql -c 'CREATE ROLE leitor_b;'; fi
}
sql() { psql -X -qAt -v ON_ERROR_STOP=1 "$@"; }
snapshot() {
  sql <<'SQL'
SELECT * FROM empresas ORDER BY id;
SELECT * FROM vendas ORDER BY id;
SELECT * FROM itens_venda ORDER BY id;
SQL
}
start_cluster origem
# Recorte sintético com tipos de estrutura.json. Políticas exclusivas do ensaio.
sql <<'SQL'
CREATE TABLE empresas(id uuid PRIMARY KEY);
CREATE TABLE vendas(id uuid PRIMARY KEY, empresa_id uuid NOT NULL REFERENCES empresas,
 total numeric(14,2) NOT NULL, UNIQUE(empresa_id,id));
CREATE TABLE itens_venda(id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
 empresa_id uuid NOT NULL, venda_id uuid NOT NULL, quantidade numeric(14,4) NOT NULL,
 subtotal numeric(14,2) NOT NULL, FOREIGN KEY(empresa_id,venda_id) REFERENCES vendas(empresa_id,id));
INSERT INTO empresas VALUES (md5('A')::uuid),(md5('B')::uuid);
INSERT INTO vendas VALUES (md5('v1')::uuid,md5('A')::uuid,19.99),(md5('v2')::uuid,md5('B')::uuid,40.10);
INSERT INTO itens_venda(empresa_id,venda_id,quantidade,subtotal) VALUES
 (md5('A')::uuid,md5('v1')::uuid,0.5000,10.01),
 (md5('A')::uuid,md5('v1')::uuid,1,9.98),
 (md5('B')::uuid,md5('v2')::uuid,2,40.10);
ALTER TABLE vendas ENABLE ROW LEVEL SECURITY;
ALTER TABLE itens_venda ENABLE ROW LEVEL SECURITY;
GRANT SELECT ON vendas,itens_venda TO leitor_a,leitor_b;
CREATE POLICY somente_empresa ON vendas USING (empresa_id=md5(upper(right(current_user,1)))::uuid);
CREATE POLICY somente_empresa ON itens_venda USING (empresa_id=md5(upper(right(current_user,1)))::uuid);
SQL
snapshot > "$work/antes"
pg_dump -Fc -f "$work/base.dump"
# Evento sintético independente do dump. Não representa captura do WAL.
cat > "$work/evento.sql" <<'SQL'
BEGIN;
WITH nova AS (
  INSERT INTO vendas VALUES ('00000000-0000-4000-8000-000000000004',md5('A')::uuid,12.35)
  ON CONFLICT (id) DO NOTHING RETURNING empresa_id,id
)
INSERT INTO itens_venda(empresa_id,venda_id,quantidade,subtotal)
SELECT empresa_id,id,1,12.35 FROM nova;
COMMIT;
SQL
sql -f "$work/evento.sql"
snapshot > "$work/confirmado"
pg_ctl -w stop
start_cluster destino
restore_dump() {
  pg_restore --exit-on-error --single-transaction -d postgres "$work/base.dump"
}
# Simular um destino sem um dos papéis utilizados pelas permissões do dump.
# Exigir falha na aplicação das permissões e ausência de tabelas parciais.
if LC_ALL=C restore_dump 2>"$work/falha.log"; then
  echo "Restauração aceita sem papel obrigatório"
  exit 1
fi
grep -F 'role "leitor_b" does not exist' "$work/falha.log" >/dev/null
[ "$(sql -c "SELECT count(*) FROM pg_class WHERE relnamespace='public'::regnamespace")" = 0 ] || {
  echo "Objetos parciais após falha de restauração"
  exit 1
}
echo "Falha por papel ausente revertida sem objetos parciais."
sql -c 'CREATE ROLE leitor_b;'
restore_dump
snapshot > "$work/depois"
cmp "$work/antes" "$work/depois"
check() {
  actual=$(sql -c "SET ROLE $1; SELECT count(*),sum(total),(SELECT count(*) FROM itens_venda),(SELECT sum(subtotal) FROM itens_venda) FROM vendas;")
  [ "$actual" = "$2" ] || { echo "Falha de conciliação ou isolamento em $1"; exit 1; }
}
check leitor_a '1|19.99|2|19.99'
check leitor_b '1|40.10|1|40.10'
# Simular nova entrega da mesma mensagem após perda de confirmação.
for tentativa in 1 2; do
  sql -f "$work/evento.sql"
  snapshot > "$work/conciliado"
  cmp "$work/confirmado" "$work/conciliado"
  check leitor_a '2|32.34|3|32.34'
  check leitor_b '1|40.10|1|40.10'
done
echo "Venda posterior ao backup conciliada após duas entregas."
sql <<'SQL'
BEGIN;
DO $$
BEGIN
  BEGIN
    INSERT INTO itens_venda(empresa_id,venda_id,quantidade,subtotal)
    VALUES(md5('B')::uuid,md5('v1')::uuid,1,1);
    RAISE EXCEPTION 'Vínculo incorreto aceito';
  EXCEPTION WHEN foreign_key_violation THEN NULL;
  END;
END $$;
INSERT INTO vendas VALUES(md5('v3')::uuid,md5('A')::uuid,1);
INSERT INTO itens_venda(empresa_id,venda_id,quantidade,subtotal)
VALUES(md5('A')::uuid,md5('v3')::uuid,1,1);
ROLLBACK;
SQL
snapshot > "$work/revertido"
cmp "$work/confirmado" "$work/revertido"
pg_ctl -w stop
echo "Restauração sintética validada em dois clusters, com isolamento, vínculos e reversão transacional."
