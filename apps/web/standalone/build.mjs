// Optional offline training copy. The hosted app still builds with Next.js.
import { readFileSync, mkdirSync, writeFileSync } from 'node:fs';
import { resolve } from 'node:path';
const result = await Bun.build({
  entrypoints: ['standalone/entry.tsx'],
  target: 'browser',
  format: 'iife',
  minify: true,
  splitting: false,
  define: {
    'process.env.NODE_ENV': '"production"',
    'process.env.NEXT_PUBLIC_DEMO_MODE': '"1"',
    'process.env.NEXT_PUBLIC_TEST_EMAIL_ONLY': '"0"',
    'process.env.NEXT_PUBLIC_SUPABASE_URL': 'undefined',
    'process.env.NEXT_PUBLIC_SUPABASE_PUBLISHABLE_KEY': 'undefined',
    'process.env.NEXT_PUBLIC_FIREBASE_CONFIG': 'undefined',
    'process.env.NEXT_PUBLIC_FIREBASE_VAPID_KEY': 'undefined',
  },
});
if (!result.success) throw new AggregateError(result.logs);
if (result.outputs.length !== 1) throw Error('Expected a single script');
const js = (await result.outputs[0].text()).replaceAll(/<\/script/gi, '<\\/script');
const read = (f) => readFileSync(f, 'utf8');
const data = (mime, file) => 'data:' + mime + ';base64,' + readFileSync(file).toString('base64');
const noto = 'node_modules/@fontsource-variable/noto-sans-telugu/';
const fonts = read(noto + 'index.css').replace(
  /url\(\.\/files\/([\w.-]+)\)/g,
  (_, file) => 'url(' + data('font/woff2', noto + 'files/' + file) + ')',
);
const css = (read('app/styles.css') + read('app/compact.css') + read('app/register.css')).replace(
  /url\(['"]?\/([\w.-]+)['"]?\)/g,
  (_, file) => 'url(' + data(file.endsWith('.svg') ? 'image/svg+xml' : 'font/woff2', 'public/' + file) + ')',
);
const license = [
  read('public/dm-sans-LICENSE.txt'),
  read('public/barlow-condensed-LICENSE.txt'),
  read(noto + 'LICENSE'),
]
  .join('\n')
  .replaceAll('--', '- -');
const html =
  '<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><meta http-equiv="Content-Security-Policy" content="default-src \'none\'; script-src \'unsafe-inline\'; style-src \'unsafe-inline\'; connect-src \'none\'; font-src data:; img-src data: blob:; media-src blob:; base-uri \'none\'; form-action \'none\'"><title>Bunkwise • Local demo</title><style>' +
  fonts +
  css +
  '</style></head><body><div id="app"></div><script>' +
  js +
  '</script><!--' +
  license +
  '--></body></html>';
const dest = resolve('../../output/demo');
mkdirSync(dest, { recursive: true });
writeFileSync(dest + '/Bunkwise.html', html);
console.log('Created the offline sample at ' + dest + '/Bunkwise.html');
