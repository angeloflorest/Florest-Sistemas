import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { stripTypeScriptTypes } from 'node:module';

// Confere o inventário recuperado, sem executar os serviços ou acessar o banco.
const root = path.resolve(import.meta.dirname, '..');
const read = name => fs.readFileSync(path.join(root, name), 'utf8');
const manifest = JSON.parse(read('supabase/functions/manifesto-publicado.json'));
assert.equal(manifest.functions.length, 27);
let files = 0;
for (const service of manifest.functions) {
  for (const file of service.files) {
    const absolute = path.join(root, file.path);
    const bytes = fs.readFileSync(absolute);
    assert.equal(crypto.createHash('sha256').update(bytes).digest('hex'), file.sha256, file.path);
    files++;
    if (!/\.(?:ts|js|mjs)$/.test(file.path)) continue;
    const source = bytes.toString('utf8');
    for (const match of source.matchAll(/(?:from\s*|import\s*\(\s*|import\s*)['"](\.[^'"]+)['"]/g)) {
      assert.ok(fs.existsSync(path.resolve(path.dirname(absolute), match[1])), `${file.path}: import ${match[1]}`);
    }
    const javascript = file.path.endsWith('.ts') ? stripTypeScriptTypes(source, { mode: 'transform' }) : source;
    const result = spawnSync(process.execPath, ['--check', '--input-type=module'], { input: javascript, encoding: 'utf8' });
    assert.equal(result.status, 0, `${file.path}: ${result.stderr}`);
  }
}
assert.equal(files, 62);
const config = read('supabase/config.toml');
const sections = [...config.matchAll(/\[functions\.([^\]]+)\]([\s\S]*?)(?=\n\[|$)/g)];
assert.equal(sections.length, 27);
for (const [, name, body] of sections) {
  assert.ok(manifest.functions.some(service => service.name === name), name);
  const entrypoint = body.match(/entrypoint\s*=\s*"([^"]+)"/)?.[1];
  assert.ok(entrypoint && fs.existsSync(path.resolve(root, 'supabase', entrypoint)), `${name}: entrypoint`);
}
const snapshot = 'supabase/schema-reference/2026-11-30/';
const structure = JSON.parse(read(snapshot + 'estrutura.json'));
const routines = ['public', 'private'].map(schema => read(snapshot + schema + '-functions.sql')).join('\n');
assert.equal([...routines.matchAll(/^CREATE OR REPLACE (?:FUNCTION|PROCEDURE) /gm)].length, 561);
assert.equal(structure.tables.length, 159);
assert.equal(structure.triggers.length, 74);
assert.equal(structure.policies.length, 189);
console.log('Conferidos: 27 serviços, 62 arquivos e sua sintaxe/imports, 561 rotinas SQL, 159 tabelas, 74 gatilhos e 189 políticas.');
