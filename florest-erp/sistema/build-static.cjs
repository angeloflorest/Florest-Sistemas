const fs = require('node:fs');
const path = require('node:path');
const { VERCEL_ENV: env, VERCEL_TARGET_ENV: target } = process.env;
if (!['production', 'preview', 'development'].includes(env) ||
    (target !== undefined && (target === 'production') !== (env === 'production'))) {
  throw new Error('Ambiente ausente ou inconsistente');
}

const out = path.join(__dirname, 'dist');
// Não reutilizar artefatos de outro ambiente.
fs.mkdirSync(out);
if (env === 'production') {
  const exclude = new Set(['dist', 'tests', 'node_modules', 'vercel.json', 'build-static.cjs']);
  function copy(src, dest) {
    for (const entry of fs.readdirSync(src, { withFileTypes: true })) {
      const name = entry.name;
      if (name.startsWith('.') || exclude.has(name)) continue;
      const from = path.join(src, name);
      const to = path.join(dest, name);
      if (entry.isDirectory()) {
        fs.mkdirSync(to);
        copy(from, to);
      } else if (entry.isFile()) {
        fs.copyFileSync(from, to);
      } else {
        throw new Error('Arquivo não regular');
      }
    }
  }
  copy(__dirname, out);
} else {
  fs.writeFileSync(path.join(out, 'index.html'), `<!doctype html>
<html lang="pt-BR"><meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; form-action 'none'; base-uri 'none'">
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>Florest | Prévia indisponível</title>
<h1>Prévia indisponível</h1><p>O acesso está desativado neste ambiente.</p></html>`);
}
