/** Isolated static Pages exports. No Cloudflare token, publishing or DNS API. */
import { spawnSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import {
  closeSync, cpSync, existsSync, lstatSync, mkdirSync, mkdtempSync, openSync, readFileSync, readdirSync,
  realpathSync, renameSync, symlinkSync, unlinkSync, writeFileSync,
} from 'node:fs';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';

const command = fileURLToPath(import.meta.url);
const root = resolve(dirname(command), '../..');
const app = join(root, 'apps/web');
const sites = join(root, '.local-state/sites');
const marker = 'bunkwise-site.json';
const hash = bytes => createHash('sha256').update(bytes).digest('hex');
const readJSON = file => JSON.parse(readFileSync(file, 'utf8'));
function ensure(condition, message) {
  if (!condition) throw new Error(message);
}

function destination(name, env, required) {
  const prefix = 'BUNK_' + name.toUpperCase() + '_';
  const origin = env[prefix + 'ORIGIN'];
  const url = env[prefix + 'SUPABASE_URL'];
  const key = env[prefix + 'SUPABASE_PUBLISHABLE_KEY'];
  if (required || origin) {
    ensure(/^https:\/\/(?:[a-z0-9][a-z0-9-]*\.)+[a-z]{2,}$/.test(origin) &&
      new URL(origin).origin === origin && !origin.endsWith('.supabase.co'),
      'Set ' + prefix + 'ORIGIN to an HTTPS origin without a trailing slash.');
  }
  if (required || url) {
    ensure(/^https:\/\/[a-z0-9]{20}\.supabase\.co$/.test(url), 'Check ' + prefix + 'SUPABASE_URL.');
  }
  if (required || key) {
    ensure(/^sb_publishable_[a-zA-Z0-9_-]{20,120}$/.test(key),
      'Only a Supabase publishable key may be used for ' + name + '.');
  }
  return { origin, url, key, project: url?.slice(8, 28), name };
}

export function selectSite(name, env) {
  ensure(['test', 'station'].includes(name), 'Choose test or station.');
  const site = destination(name, env, true);
  const other = destination(name === 'test' ? 'station' : 'test', env, name === 'station');
  ensure(site.origin !== other.origin && site.url !== other.url && site.key !== other.key,
    'Test and station must use separate domains, Supabase projects and keys.');
  const gates = [];
  if (name === 'station') {
    if (env.BUNK_STATION_RECOVERY_VERIFIED !== site.project) gates.push('verified recovery');
    if (env.BUNK_STATION_SECURITY_REVIEWED !== site.project) gates.push('independent security review');
    if (env.BUNK_STATION_RECONCILED !== site.project) gates.push('financial reconciliation');
    if (env.BUNK_STATION_GO_LIVE_APPROVED !== site.origin + '@' + site.project) gates.push('owner go-live approval');
  }
  return { ...site, gates, emailOnly: name === 'test' };
}

export function childEnv(site, env) {
  ensure(site.gates.length === 0, 'Station is on hold pending ' + site.gates.join(', ') + '.');
  const runtime = Object.fromEntries(Object.entries(env).filter(([k]) =>
    /^(PATH|PATHEXT|SYSTEMROOT|COMSPEC|USERPROFILE|APPDATA|LOCALAPPDATA|WINDIR|HOME|TMP|TEMP|TMPDIR|LANG|LC_ALL)$/i.test(k)));
  return {
    ...runtime,
    NODE_ENV: 'production', NEXT_TELEMETRY_DISABLED: '1',
    NEXT_PUBLIC_SUPABASE_URL: site.url,
    NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY: site.key,
    NEXT_PUBLIC_TEST_EMAIL_ONLY: site.emailOnly ? '1' : '0',
    NEXT_PUBLIC_DEMO_MODE: '0',
    NEXT_PUBLIC_FIREBASE_CONFIG: '', NEXT_PUBLIC_FIREBASE_VAPID_KEY: '',
  };
}

export function checkMarkers(site, outputRoot) {
  for (const name of ['test', 'station']) {
    const folder = join(outputRoot, name, 'public');
    if (!existsSync(folder)) continue;
    const previous = readJSON(join(folder, marker));
    ensure(previous.target === name && previous.origin && previous.project &&
      (site.name === name ? site.origin === previous.origin && site.project === previous.project :
        site.origin !== previous.origin && site.project !== previous.project),
      'Existing site marker conflicts with the selected project or origin.');
  }
}

function walk(dir, inspect) {
  for (const entry of readdirSync(dir, { withFileTypes: true })) {
    const path = join(dir, entry.name);
    ensure(!entry.isSymbolicLink(), 'Refusing a link inside the site.');
    if (entry.isDirectory()) walk(path, inspect);
    else {
      ensure(entry.isFile() && !/^(?:\.env|\.git|_worker\.js)|\.(?:pem|key|sql|map|db|sqlite|bak|log|zip)$/i.test(entry.name),
        'Unexpected non-static content.');
      inspect(path);
    }
  }
}

function inspectSecrets(text, site) {
  ensure(!/(?:sb_secret_|sbp_)[\w-]{16,}|eyJ[\w-]{20,}\.[\w-]{10,}\.|postgres(?:ql)?:\/\/|-----BEGIN [^\n]*PRIVATE KEY-----/i.test(text),
    'Possible credential in the static output.');
  for (const [host] of text.matchAll(/[a-z0-9]{20}\.supabase\.co/gi))
    ensure(host === new URL(site.url).hostname, 'Output contains a second Supabase project.');
  for (const [key] of text.matchAll(/sb_publishable_[\w-]{20,}/g))
    ensure(key === site.key, 'Output contains a different publishable key.');
  ensure(!/demo-kiran|demo-arjun|demo-station/.test(text), 'Training account data detected.');
}

export function prepareExport(site, folder, worker) {
  const headersFile = join(folder, '_headers');
  let headers = readFileSync(headersFile, 'utf8').replace(/\r\n/g, '\n');
  ensure(headers.startsWith('/*\n') && headers.includes("connect-src 'self' https://*.supabase.co https://*.googleapis.com;"),
    'Review the Pages headers before packaging.');
  headers = headers.replace("connect-src 'self' https://*.supabase.co https://*.googleapis.com;",
    "connect-src 'self' " + site.url + "; worker-src 'self'; media-src 'self' blob:; form-action 'self';");
  headers = headers.replace('/*\n', '/*\n  X-Bunkwise-Site: ' + site.name + '\n  X-Robots-Tag: noindex, nofollow\n');
  headers += '\n/' + marker + '\n  Cache-Control: no-store\n';
  writeFileSync(headersFile, headers);
  ensure(readFileSync(join(folder, 'sw.js')).equals(worker) && !worker.toString().includes('caches.open('),
    'Unexpected service worker. Do not upload the training cache.');
  const manifestFile = join(folder, 'manifest.webmanifest');
  const manifest = readJSON(manifestFile);
  manifest.name = site.emailOnly ? 'Bunkwise Test' : 'Bunkwise Station';
  manifest.short_name = manifest.name;
  writeFileSync(manifestFile, JSON.stringify(manifest) + '\n');
  let urlPresent = false, keyPresent = false, modePresent = false;
  walk(folder, path => {
    const data = readFileSync(path);
    ensure(data.length <= 25 * 1024 * 1024, 'A static asset exceeds 25 MiB.');
    const text = data.toString('latin1');
    inspectSecrets(text, site);
    if (path.endsWith('.js')) {
      urlPresent ||= text.includes(site.url);
      keyPresent ||= text.includes(site.key);
      modePresent ||= text.includes(site.emailOnly ? 'Use your assigned test email' : 'Use your station account');
    }
  });
  ensure(urlPresent && keyPresent && modePresent, 'Missing Supabase settings or expected sign-in screen.');
  const record = { target: site.name, origin: site.origin, project: site.project, emailOnly: site.emailOnly,
    indexSha256: hash(readFileSync(join(folder, 'index.html'))), workerSha256: hash(worker) };
  writeFileSync(join(folder, marker), JSON.stringify(record) + '\n', { flag: 'wx' });
  return record;
}

function build(site) {
  const env = childEnv(site, process.env);
  const dir = join(sites, site.name);
  mkdirSync(dir, { recursive: true });
  ensure(realpathSync(dir) === join(realpathSync(root), '.local-state', 'sites', site.name),
    'Expected an isolated site output path.');
  const lock = join(sites, 'build.lock');
  closeSync(openSync(lock, 'wx'));
  try {
    checkMarkers(site, sites);
    const scratch = mkdtempSync(join(dir, 'build-'));
    const source = join(scratch, 'web');
    mkdirSync(source);
    // Copy only web inputs. No shared .next, out, dotenv files, or deployment settings.
    for (const entry of ['app', 'public', 'tsconfig.json', 'package.json', 'bun.lock']) {
      cpSync(join(app, entry), join(source, entry), { recursive: true, filter(path) {
        ensure(!lstatSync(path).isSymbolicLink(), 'Unexpected link in the web source.');
        return true;
      } });
    }
    const config = readFileSync(join(app, 'next.config.mjs'), 'utf8');
    ensure(config.includes("output: 'export'") && !config.includes('webpack('), 'Review Next.js build settings.');
    // Keep the app's types, but omit the disposable training implementation from webpack.
    writeFileSync(join(source, 'next.config.mjs'), config.replace("output: 'export'", () => `output: 'export',
      webpack(config) { config.resolve.alias['./demo$'] = false; return config; }`));
    const deps = join(source, 'node_modules');
    symlinkSync(realpathSync(join(app, 'node_modules')), deps, process.platform === 'win32' ? 'junction' : 'dir');
    try {
      const result = spawnSync('bun', ['run', 'build'], { cwd: source, env, stdio: 'inherit', windowsHide: true });
      ensure(result.status === 0, 'Static build failed. Check Bun and the installed web dependencies.');
    } finally {
      unlinkSync(deps);
    }
    const built = join(source, 'out');
    const record = prepareExport(site, built, readFileSync(join(app, 'public/sw.js')));
    const target = join(dir, 'public');
    const previous = join(scratch, 'previous');
    if (existsSync(target)) renameSync(target, previous);
    try {
      renameSync(built, target);
    } catch (error) {
      if (existsSync(previous)) renameSync(previous, target);
      throw error;
    }
    console.log(JSON.stringify({ ...record, pagesDirectory: target }));
  } finally {
    unlinkSync(lock);
  }
}

export async function verify(site, request = fetch) {
  const retrieve = async path => {
    const result = await request(site.origin + path, { redirect: 'error', cache: 'no-store', signal: AbortSignal.timeout(20000) });
    ensure(result.ok, 'Cannot read published ' + path);
    return result;
  };
  const record = await (await retrieve('/' + marker)).json();
  ensure(record.target === site.name && record.origin === site.origin && record.project === site.project &&
    record.emailOnly === site.emailOnly, 'Published site marker does not match the selected environment.');
  const page = await retrieve('/');
  const sw = await retrieve('/sw.js');
  const csp = page.headers.get('content-security-policy') || '';
  ensure(page.headers.get('x-bunkwise-site') === site.name && csp.includes("connect-src 'self' " + site.url + ";") &&
    /no-cache|no-store/.test(sw.headers.get('cache-control') || ''), 'Missing environment, CSP or worker headers.');
  ensure(hash(Buffer.from(await page.arrayBuffer())) === record.indexSha256 &&
    hash(Buffer.from(await sw.arrayBuffer())) === record.workerSha256, 'Published files do not match their marker.');
  return record;
}

async function main(args) {
  const [name, mode = '--dry-run'] = args;
  ensure(args.length <= 2 && ['--build', '--verify', '--dry-run'].includes(mode), 'Expected a target and one mode.');
  const site = selectSite(name, process.env);
  checkMarkers(site, sites);
  if (mode === '--build') return build(site);
  if (mode === '--verify') {
    const expected = readJSON(join(sites, name, 'public', marker));
    const published = await verify(site);
    ensure(expected.indexSha256 === published.indexSha256 && expected.workerSha256 === published.workerSha256,
      'The published release differs from the local release.');
    return console.log(JSON.stringify(published));
  }
  console.log(JSON.stringify({ target: name, origin: site.origin, project: site.project, emailOnly: site.emailOnly,
    mode: 'dry-run', waitingFor: site.gates, pagesDirectory: join(sites, name, 'public') }));
}

if (process.argv[1] && resolve(process.argv[1]) === command) {
  main(process.argv.slice(2)).catch(error => {
    console.error(error.message);
    process.exitCode = 1;
  });
}
