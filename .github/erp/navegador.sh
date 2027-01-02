#!/usr/bin/env bash
# O runner baixa e valida os recursos antes de desligar a rede.
set -euo pipefail
node -e 'const os=require("node:os");
  if(process.getuid()===0 || Object.values(os.networkInterfaces()).flat().some(i=>!i.internal))
    throw Error("Execute sem privilégios e sem interface de rede externa");'
export ERP_CHROME="${1:?Informe o executável do navegador}"
export BAR_REL_SHEETJS="${2:?Informe o módulo XLSX}"
pw="${3:?Informe o caminho do Playwright Core}"
test -x "$ERP_CHROME" && test -s "$BAR_REL_SHEETJS" || exit 1
export BAR_COMPOSTO_BROWSER="$pw" BAR_REFRESH_BROWSER="$pw" BAR_REL_BROWSER="$pw"
export ROTISSERIA_BROWSER="$pw" NFE55_BROWSER="$pw"
export ERP_PREVIEW_BROWSER="$pw"
export BAR_COMPOSTO_EXECUTABLE="$ERP_CHROME" BAR_REFRESH_EXECUTABLE="$ERP_CHROME" BAR_REL_EXECUTABLE="$ERP_CHROME"
export ERP_EVIDENCIAS="$(mktemp -d)"
report="$ERP_EVIDENCIAS/results.tap"
root="$PWD"
cd florest-erp/sistema
node --test --test-concurrency=3 --test-reporter=tap tests/*.test.cjs > "$report" || {
  grep '^not ok ' "$report" || true
  exit 1
}
grep -E '^# (tests|pass|fail|skipped|todo) ' "$report"
for category in skipped todo cancelled; do grep -qx "# $category 0" "$report"; done
# Falhar também se um cenário desaparecer da coleta.
sed -nE 's/^[[:space:]]*ok [0-9]+ - (.*)$/\1/p' "$report" > "$ERP_EVIDENCIAS/executados"
while IFS= read -r name; do
  grep -Fxq -- "$name" "$ERP_EVIDENCIAS/executados" || { echo "Cenário ausente: $name"; exit 1; }
done < "$root/.github/erp/browser-tests.txt"
