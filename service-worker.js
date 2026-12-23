// The build supplies `files`, `version` and `launchPaths`. Only this content-addressed
// allowlist is cached. No API traffic, wallet requests or background sync.
const prefix = 'swapper-shell-';
const cacheName = prefix + version;

self.addEventListener('install', event => {
  event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(
    Object.entries(files).map(([path, integrity]) => new Request(path, {
      credentials: 'omit', redirect: 'error', cache: path.startsWith('/assets/') ? 'default' : 'reload', integrity,
    })),
  )));
  // A new version waits for old tabs to close. Never reload a wallet handoff.
});

self.addEventListener('activate', event => {
  event.waitUntil((async () => {
    const names = await caches.keys();
    await Promise.all(names.filter(name => name.startsWith(prefix) && name !== cacheName).map(name => caches.delete(name)));
    await self.clients.claim();
  })());
});

self.addEventListener('fetch', event => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  // A launch link may have a path or a campaign query. Never store either.
  const navigation = request.mode === 'navigate' && launchPaths.includes(url.pathname);
  if (url.search && !navigation) return;
  const path = navigation ? '/index.html' : url.pathname;
  if (!Object.hasOwn(files, path)) return;
  event.respondWith(caches.open(cacheName).then(cache => cache.match(path)).then(hit => hit || fetch(request)));
});

self.addEventListener('notificationclick', event => {
  event.notification.close();
  const hash = event.notification.tag === 'swapper-brief-reminder-v1' ? '#swappy' : '#alerts';
  event.waitUntil((async () => {
    const tabs = await self.clients.matchAll({ type: 'window' });
    const open = tabs.find(tab => new URL(tab.url).hash === hash);
    // Do not navigate another tab away from an open order or wallet review.
    return open ? open.focus() : self.clients.openWindow('/' + hash);
  })());
});
