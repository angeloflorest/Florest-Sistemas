#!/usr/bin/env bash
# Rodar na raiz do repositório. O CI cria o namespace antes de iniciar o script.
set -euo pipefail
export LC_ALL=C
root="$PWD"
cd florest-erp/sistema
tmp=$(mktemp -d)
trap 'rm -f "$tmp/results.tap" "$tmp/skipped"; rmdir "$tmp"' EXIT

if [[ ${1:-} == --isolado ]]; then
  node -e 'const os = require("node:os");
    if (process.getuid() === 0 || Object.values(os.networkInterfaces()).flat().some(i => !i.internal))
      throw Error("O executor precisa estar sem rede externa e sem privilégios");'
fi

node --test --test-reporter=tap tests/*.test.cjs > "$tmp/results.tap" || {
  grep '^not ok ' "$tmp/results.tap" || true
  exit 1
}
grep -E '^# (tests|pass|fail|skipped|todo) ' "$tmp/results.tap"
grep -qx '# todo 0' "$tmp/results.tap"
sed -nE 's/^ok [0-9]+ - (.*) # SKIP$/\1/p' "$tmp/results.tap" | sort > "$tmp/skipped"
diff -u "$root/.github/erp/browser-tests.txt" "$tmp/skipped"
grep -qx "# skipped $(wc -l < "$tmp/skipped")" "$tmp/results.tap"
