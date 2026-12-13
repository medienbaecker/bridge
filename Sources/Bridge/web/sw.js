const cache = 'bridge-phone';
const shell = ['/', '/bridge/phone.css', '/bridge/icon.png'];

self.addEventListener('install', (event) => {
  event.waitUntil(caches.open(cache).then((open) => open.addAll(shell)));
  self.skipWaiting();
});

self.addEventListener('activate', (event) => event.waitUntil(self.clients.claim()));

const timeout = (ms) => new Promise((_, reject) => setTimeout(() => reject(new Error('timeout')), ms));

const asleep = async (why) => {
  const html = await (await caches.match('/')).text();
  return new Response(html.replace('<html', `<html data-asleep="${why}"`), { headers: { 'Content-Type': 'text/html; charset=utf-8' } });
};

self.addEventListener('fetch', (event) => {
  const { request } = event;
  const url = new URL(request.url);
  if (request.method !== 'GET' || url.origin !== location.origin || url.pathname === '/events') return;
  if (request.mode === 'navigate' && url.pathname === '/') {
    event.respondWith(caches.match('/').then((cached) => cached ?? fetch(request)));
    return;
  }
  if (request.mode === 'navigate') {
    event.respondWith(Promise.race([fetch(request), timeout(15000)])
      .then((response) => response.status >= 502 && response.status <= 504 ? asleep('closed') : response)
      .catch(() => asleep('asleep')));
    return;
  }
  if (url.pathname !== '/' && shell.includes(url.pathname)) {
    event.respondWith(fetch(request).then(async (response) => {
      if (!response.ok) return (await caches.match(url.pathname)) ?? response;
      const copy = response.clone();
      caches.open(cache).then((open) => open.put(url.pathname, copy));
      return response;
    }).catch(() => caches.match(url.pathname)));
  }
});
