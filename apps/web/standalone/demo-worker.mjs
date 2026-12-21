// Only the synthetic training export gets an offline bundle. The normal Next
// export keeps public/sw.js, which never caches pages or handles fetches.
import { createHash } from 'node:crypto';
import { readFileSync, readdirSync, writeFileSync } from 'node:fs';
import { resolve, sep } from 'node:path';

const out = resolve('out');
const assets = readdirSync(out, { recursive: true })
  .map((file) => file.split(sep).join('/'))
  .filter((file) => /^(?:index\.html|manifest\.webmanifest|[\w-]+\.(?:png|svg|woff2)|_next\/static\/.+\.(?:js|css|woff2))$/.test(file))
  .sort();
const manifest = Object.fromEntries(assets.map((file) => [
  file === 'index.html' ? '/' : '/' + file,
  'sha256-' + createHash('sha256').update(readFileSync(resolve(out, file))).digest('base64'),
]));
const source = readFileSync('standalone/demo-sw.js', 'utf8');
const version = createHash('sha256').update(JSON.stringify(manifest)).update(source).digest('hex').slice(0, 16);
writeFileSync(resolve(out, 'sw.js'), `const assets = ${JSON.stringify(manifest)};
const cacheName = 'bunkwise-demo-${version}';
${source}`);
console.log('Prepared ' + assets.length + ' static demo assets for offline practice.');

// This output folder can be served directly, without a build environment or keys.
const policy = [
  ['X-Content-Type-Options', 'nosniff'],
  ['X-Frame-Options', 'DENY'],
  ['X-Robots-Tag', 'noindex, nofollow, noarchive'],
  ['Referrer-Policy', 'no-referrer'],
  ['Permissions-Policy', 'camera=(self), microphone=(), geolocation=()'],
  ['Content-Security-Policy', "default-src 'self'; script-src 'self' 'unsafe-inline'; worker-src 'self'; connect-src 'self'; style-src 'self' 'unsafe-inline'; font-src 'self'; img-src 'self' data: blob:; media-src 'self' blob:; object-src 'none'; base-uri 'self'; frame-ancestors 'none'; form-action 'self'"],
];
writeFileSync(resolve(out, 'vercel.json'), JSON.stringify({
  framework: null,
  headers: [
    { source: '/(.*)', headers: policy.map(([key, value]) => ({ key, value })) },
    { source: '/sw.js', headers: [{ key: 'Cache-Control', value: 'no-cache' }] },
  ],
}, null, 2) + '\n');
writeFileSync(resolve(out, '_headers'), '/*\n' +
  policy.map(([key, value]) => '  ' + key + ': ' + value).join('\n') +
  '\n/sw.js\n  Cache-Control: no-cache\n');
