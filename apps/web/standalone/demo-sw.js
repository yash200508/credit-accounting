// The build prepends the static file list and cache name. Never store runtime
// requests, API responses, uploads or actions. Verify each static file before use.
self.addEventListener('install', (event) => {
  event.waitUntil((async () => {
    const cache = await caches.open(cacheName);
    await cache.addAll(Object.entries(assets).map(([path, integrity]) =>
      new Request(path, { credentials: 'omit', cache: 'reload', redirect: 'error', integrity }),
    ));
    await self.skipWaiting();
  })());
});

self.addEventListener('activate', (event) => {
  event.waitUntil((async () => {
    for (const key of await caches.keys()) {
      if (key.startsWith('bunkwise-demo-') && key !== cacheName) await caches.delete(key);
    }
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET' || request.headers.has('authorization')) return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin || url.search || !Object.hasOwn(assets, url.pathname)) return;
  event.respondWith(fetch(request).catch(async () => {
    const cached = await caches.match(request, { cacheName });
    return cached || Response.error();
  }));
});
