// Cache the receiver only. Books live in IndexedDB, never in the HTTP cache.
const cacheName = 'ehon-lending-recap-7cc3d3793715'
const files = ['./', './receive.js', './transfer.js', './library.js', './player.js',
  './Story/index.html', './Story/pdf.js', './Story/story.js']
  .map(path => new URL(path, self.registration.scope).href)
self.addEventListener('install', event => {
  event.waitUntil(caches.open(cacheName).then(cache => cache.addAll(files)))
})
self.addEventListener('activate', event => event.waitUntil((async () => {
  for (const key of await caches.keys()) {
    if (key.startsWith('ehon-lending-recap-') && key !== cacheName) await caches.delete(key)
  }
  await self.clients.claim()
})()))
self.addEventListener('fetch', event => {
  if (event.request.method !== 'GET' || !files.includes(event.request.url)) return
  event.respondWith(fetch(event.request).catch(async () => {
    const cache = await caches.open(cacheName)
    return cache.match(event.request)
  }))
})
