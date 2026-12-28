// يفتح فوراً من النسخة المحفوظة، ويجلب التحديث في الخلفية للفتحة التالية
const CACHE = 'qfy-v2';
self.addEventListener('install', () => self.skipWaiting());
self.addEventListener('activate', e => e.waitUntil(caches.keys().then(keys => Promise.all(keys.filter(k => k !== CACHE).map(k => caches.delete(k)))).then(() => self.clients.claim())));
self.addEventListener('fetch', e => {
  const url = new URL(e.request.url), mine = url.origin === location.origin, library = url.hostname === 'cdn.jsdelivr.net';
  if (e.request.method !== 'GET' || !(mine || library) || (mine && url.search)) return;
  e.respondWith(caches.open(CACHE).then(async cache => {
    const saved = await cache.match(e.request);
    const fresh = fetch(e.request, mine ? { cache: 'no-cache' } : {}).then(r => { if (r.ok || r.type === 'opaque') cache.put(e.request, r.clone()); return r; });
    if (saved) { e.waitUntil(fresh.catch(() => {})); return saved; }
    return fresh;
  }));
});
