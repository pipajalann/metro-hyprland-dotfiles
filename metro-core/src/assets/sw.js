// Metro Companion minimal Service Worker (enables Android Chrome PWA install & Web Share Target)
self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', (event) => {
  const req = event.request;
  if (req.method !== 'GET') return;
  const path = new URL(req.url).pathname;
  // Bypass Service Worker for live video/audio streams & API endpoints (prevents SW idle cutoffs & IPC overhead)
  if (path.startsWith('/screen/') || path.startsWith('/cam/') || path.startsWith('/api/')) {
    return;
  }
  event.respondWith(fetch(req));
});
