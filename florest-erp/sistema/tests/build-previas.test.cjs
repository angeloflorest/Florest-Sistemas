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
    return { cwd, build, out: path.join(cwd, config.outputDirectory) };
  }

  test(project + ' recompõe a versão anterior sem resíduos da próxima versão', t => {
    function release(version) {
      const { cwd, build, out } = fixture(t);
      fs.writeFileSync(path.join(cwd, 'index.html'), '<script src="assets/app.js"></script>' + version);
      fs.writeFileSync(path.join(cwd, 'assets/app.js'), '/* ' + version + ' */');
      fs.writeFileSync(path.join(cwd, 'assets', version + '.bin'), Buffer.from([0, 255, 128]));
      assert.equal(build({ VERCEL_ENV: 'production', VERCEL_TARGET_ENV: 'production' }), 0);
      return out;
    }

    function snapshot(dir) {
      const files = {};
      for (const name of fs.readdirSync(dir)) {
        const file = path.join(dir, name);
        files[name] = fs.statSync(file).isDirectory() ? snapshot(file) : fs.readFileSync(file);
      }
      return files;
    }

    const previous = release('v1');
    const baseline = snapshot(previous);
    assert.deepEqual(baseline.assets['v1.bin'], Buffer.from([0, 255, 128]));
    const next = snapshot(release('v2'));
    assert.notDeepEqual(next['index.html'], baseline['index.html']);
    assert.notDeepEqual(next.assets['app.js'], baseline.assets['app.js']);
    assert.ok(next.assets['v2.bin']);
    assert.deepEqual(snapshot(previous), baseline);
    assert.deepEqual(snapshot(release('v1')), baseline);
  });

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
