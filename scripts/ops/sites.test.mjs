import assert from 'node:assert/strict';
import { test } from 'node:test';
import { spawnSync } from 'node:child_process';
import { mkdirSync, mkdtempSync, readFileSync, writeFileSync, rmSync } from 'node:fs';
import { join, resolve } from 'node:path';
import { tmpdir } from 'node:os';
import { fileURLToPath } from 'node:url';
import { checkMarkers, childEnv, selectSite, prepareExport, verify } from './sites.mjs';

const webPublic = fileURLToPath(new URL('../../apps/web/public/', import.meta.url));
const env = {
  BUNK_TEST_ORIGIN: 'https://test.example.org',
  BUNK_TEST_SUPABASE_URL: 'https://' + 'a'.repeat(20) + '.supabase.co',
  BUNK_TEST_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_' + 'a'.repeat(32),
  BUNK_STATION_ORIGIN: 'https://station.example.org',
  BUNK_STATION_SUPABASE_URL: 'https://' + 'b'.repeat(20) + '.supabase.co',
  BUNK_STATION_SUPABASE_PUBLISHABLE_KEY: 'sb_publishable_' + 'b'.repeat(32),
};
const worker = readFileSync(join(webPublic, 'sw.js'));
function sample(t, site, extra = '') {
  const base = mkdtempSync(join(tmpdir(), 'site-test-'));
  t.after(() => {
    assert.equal(resolve(base), base);
    assert.ok(base.startsWith(join(tmpdir(), 'site-test-')));
    rmSync(base, { force: true, recursive: true });
  });
  const path = join(base, site.name, 'public');
  mkdirSync(path, { recursive: true });
  for (const f of ['sw.js', 'manifest.webmanifest', '_headers'])
    writeFileSync(join(path, f), readFileSync(join(webPublic, f)));
  writeFileSync(join(path, 'index.html'), '<!doctype html><title>Fixture</title>');
  writeFileSync(join(path, 'app.js'), JSON.stringify([site.url, site.key, extra,
    site.emailOnly ? 'Use your assigned test email' : 'Use your station account']));
  return { base, path };
}

test('dry run is the default and prints no keys', t => {
  // Do not read the operator's existing site markers in this isolated CLI test.
  const { base } = sample(t, selectSite('test', env));
  const directory = join(base, 'fixture', 'scripts', 'ops');
  mkdirSync(directory, { recursive: true });
  const script = join(directory, 'sites.mjs');
  writeFileSync(script, readFileSync(new URL('./sites.mjs', import.meta.url)));
  const result = spawnSync(process.execPath, [script, 'test'], { env, encoding: 'utf8' });
  assert.equal(result.status, 0, result.stderr);
  const info = JSON.parse(result.stdout);
  assert.equal(info.mode, 'dry-run');
  assert.equal(info.emailOnly, true);
  assert.ok(!result.stdout.includes('sb_publishable_'));
});

test('station needs all distinct local sign-offs, the test environment and its own backend', () => {
  const s = selectSite('station', env);
  assert.equal(s.gates.length, 4);
  assert.throws(() => childEnv(s, env), /hold/);
  const permits = {
    BUNK_STATION_RECOVERY_VERIFIED: s.project, BUNK_STATION_SECURITY_REVIEWED: s.project,
    BUNK_STATION_RECONCILED: s.project, BUNK_STATION_GO_LIVE_APPROVED: s.origin + '@' + s.project,
  };
  for (const name of Object.keys(permits))
    assert.throws(() => childEnv(selectSite('station', { ...env, ...permits, [name]: 'wrong' }), env), /hold/);
  const approved = selectSite('station', { ...env, ...permits });
  assert.equal(childEnv(approved, env).NEXT_PUBLIC_TEST_EMAIL_ONLY, '0');
  for (const field of ['ORIGIN', 'SUPABASE_URL', 'SUPABASE_PUBLISHABLE_KEY']) {
    assert.throws(() => selectSite('station', { ...env, ['BUNK_TEST_' + field]: '' }));
    assert.throws(() => selectSite('station', { ...env, ['BUNK_TEST_' + field]: env['BUNK_STATION_' + field] }));
  }
});

test('rejects credentials, paths, malformed sites and unrequested environment variables', () => {
  assert.throws(() => selectSite('demo', env));
  for (const value of ['https://example.org/path', 'http://example.org', 'https://shop@example.org'])
    assert.throws(() => selectSite('test', { ...env, BUNK_TEST_ORIGIN: value }));
  assert.throws(() => selectSite('test', { ...env, BUNK_TEST_SUPABASE_PUBLISHABLE_KEY: 'sb_secret_' + 'x'.repeat(32) }));
  const build = childEnv(selectSite('test', env), {
    PATH: 'example', BUNK_STATION_SUPABASE_URL: 'wrong', NEXT_PUBLIC_DEMO_MODE: '1',
    NEXT_PUBLIC_ACCIDENTAL: 'no', DATABASE_URL: 'blocked', NODE_OPTIONS: 'unsafe',
  });
  assert.equal(build.NEXT_PUBLIC_DEMO_MODE, '0');
  assert.equal(build.NEXT_PUBLIC_TEST_EMAIL_ONLY, '1');
  assert.equal(build.NEXT_PUBLIC_SUPABASE_URL, env.BUNK_TEST_SUPABASE_URL);
  assert.equal(build.PATH, 'example');
  for (const name of ['BUNK_STATION_SUPABASE_URL', 'NEXT_PUBLIC_ACCIDENTAL', 'DATABASE_URL', 'NODE_OPTIONS'])
    assert.equal(build[name], undefined);
});

test('fixture exports carry separate markers, pinned headers, PWA names and no mixed backend', t => {
  for (const target of ['test', 'station']) {
    const site = selectSite(target, env);
    const { base, path } = sample(t, site);
    const record = prepareExport(site, path, worker);
    assert.equal(record.target, target);
    assert.equal(JSON.parse(readFileSync(join(path, 'manifest.webmanifest'))).name,
      target === 'test' ? 'Bunkwise Test' : 'Bunkwise Station');
    const headers = readFileSync(join(path, '_headers'), 'utf8');
    assert.ok(headers.includes('X-Bunkwise-Site: ' + target));
    assert.ok(headers.includes("connect-src 'self' " + site.url + ';'));
    assert.ok(!headers.includes('*.supabase.co'));
    checkMarkers(site, base);
    assert.throws(() => checkMarkers({ ...site, project: 'wrong' }, base));
    assert.throws(() => checkMarkers({ ...site, name: target === 'station' ? 'test' : 'station' }, base));
  }
});

test('training cache, foreign project and embedded secrets fail packaging', t => {
  const site = selectSite('test', env);
  for (const extra of ['sb_secret_' + 'x'.repeat(30), 'demo-station',
    env.BUNK_STATION_SUPABASE_PUBLISHABLE_KEY, env.BUNK_STATION_SUPABASE_URL]) {
    const { path } = sample(t, site, extra);
    assert.throws(() => prepareExport(site, path, worker));
  }
  const { path } = sample(t, site);
  writeFileSync(join(path, 'sw.js'), 'caches.open("training")');
  assert.throws(() => prepareExport(site, path, worker), /worker/);
});

test('mocked post-upload verification checks identity, digests and headers', async t => {
  const site = selectSite('test', env);
  const { path } = sample(t, site);
  const record = prepareExport(site, path, worker);
  const request = async url => {
    const pathname = new URL(url).pathname;
    return new Response(readFileSync(join(path, pathname === '/' ? 'index.html' : pathname.slice(1))), {
      headers: { 'x-bunkwise-site': 'test', 'cache-control': 'no-cache',
        'content-security-policy': "connect-src 'self' " + site.url + ";" },
    });
  };
  assert.deepEqual(await verify(site, request), record);
  await assert.rejects(verify(selectSite('station', env), request), /marker/);
  writeFileSync(join(path, 'index.html'), 'unexpected');
  await assert.rejects(verify(site, request), /files/);
});
