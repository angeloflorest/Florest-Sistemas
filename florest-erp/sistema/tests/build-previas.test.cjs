const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const os = require('node:os');
const { spawnSync } = require('node:child_process');

for (const project of ['admin', 'florest-erp']) {
  const root = path.resolve(__dirname, '../../..', project, 'sistema');
  function fixture(t) {
    const cwd = fs.mkdtempSync(path.join(os.tmpdir(), 'static-'));
    t.after(() => fs.rmSync(cwd, { recursive: true, force: true }));
    const config = require(path.join(root, 'vercel.json'));
    assert.equal(config.buildCommand, 'node build-static.cjs');
    assert.equal(config.outputDirectory, 'dist');
    fs.copyFileSync(path.join(root, 'build-static.cjs'), path.join(cwd, 'build-static.cjs'));
    for (const file of ['index.html', 'assets/app.js', 'tests/example.js', 'assets/.env', 'vercel.json']) {
      fs.mkdirSync(path.dirname(path.join(cwd, file)), { recursive: true });
      fs.writeFileSync(path.join(cwd, file), 'MARCADOR-' + file);
    }
    const build = (env) => spawnSync(process.execPath, ['build-static.cjs'], { cwd, env }).status;
    return { build, out: path.join(cwd, config.outputDirectory) };
  }

  test(project + ' publica somente aviso em prévia e ambiente personalizado', t => {
    for (const target of ['preview', 'staging']) {
      const { build, out } = fixture(t);
      assert.equal(build({ VERCEL_ENV: 'preview', VERCEL_TARGET_ENV: target }), 0);
      assert.deepEqual(fs.readdirSync(out), ['index.html']);
      const html = fs.readFileSync(path.join(out, 'index.html'), 'utf8');
      assert.match(html, /default-src 'none'/);
      assert.doesNotMatch(html, /MARCADOR|<script|<form|https?:/i);
    }
  });

  test(project + ' conserva arquivos públicos e rejeita saída reutilizada', t => {
    const { build, out } = fixture(t);
    assert.equal(build({ VERCEL_ENV: 'production', VERCEL_TARGET_ENV: 'production' }), 0);
    assert.deepEqual(fs.readdirSync(out).sort(), ['assets', 'index.html']);
    assert.deepEqual(fs.readdirSync(path.join(out, 'assets')), ['app.js']);
    for (const file of ['index.html', 'assets/app.js']) {
      assert.equal(fs.readFileSync(path.join(out, file), 'utf8'), 'MARCADOR-' + file);
    }
    assert.equal(build({ VERCEL_ENV: 'preview' }), 1);
  });

  test(project + ' rejeita ambiente indefinido ou contraditório', t => {
    const { build, out } = fixture(t);
    for (const env of [{}, { VERCEL_ENV: 'production', VERCEL_TARGET_ENV: 'test' },
      { VERCEL_ENV: 'preview', VERCEL_TARGET_ENV: 'production' }]) {
      assert.equal(build(env), 1);
      assert.equal(fs.existsSync(out), false);
    }
  });
}
