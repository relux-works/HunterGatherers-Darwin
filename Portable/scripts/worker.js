/* The build adds RELEASE and FILES before this source. */
const base = new URL(self.registration.scope);
const prefix = 'tundra-clans:' + base.pathname + ':';
const cacheName = prefix + RELEASE;
const assets = new Map(FILES.map(([name, hash]) => [new URL(name, base).href, hash]));

self.addEventListener('install', (event) => {
  event.waitUntil(
    (async () => {
      const cache = await caches.open(cacheName);
      try {
        // Integrity prevents a partial deployment from mixing assets of two releases.
        const pending = assets.entries();
        // Keep mobile decoders and storage queues bounded when classic skins are installed.
        async function fill() {
          for (const [url, hash] of pending) {
            const response = await fetch(url, { cache: 'reload', integrity: 'sha256-' + hash });
            if (!response.ok) throw new Error('Unable to install ' + url);
            await cache.put(url, response);
          }
        }
        await Promise.all(Array.from({ length: 6 }, fill));
      } catch (error) {
        await caches.delete(cacheName);
        throw error;
      }
    })()
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(
        keys
          .filter((key) => key.startsWith(prefix) && key !== cacheName)
          .map((key) => caches.delete(key))
      );
      await self.clients.claim();
    })()
  );
});

self.addEventListener('fetch', (event) => {
  if (event.request.method !== 'GET') return;
  const url = new URL(event.request.url);
  const home = new URL('index.html', base);
  const start =
    event.request.mode === 'navigate' &&
    url.origin === base.origin &&
    (url.pathname === base.pathname || url.pathname === home.pathname);
  const key = start ? home.href : url.href;
  if (!assets.has(key)) return;
  event.respondWith(
    (async () => {
      const cache = await caches.open(cacheName);
      const cached = await cache.match(key);
      if (cached) return cached;
      // Storage eviction may leave an active worker with missing files.
      const response = await fetch(key, {
        integrity: 'sha256-' + assets.get(key),
        cache: 'reload'
      });
      if (response.ok) await cache.put(key, response.clone());
      return response;
    })()
  );
});
