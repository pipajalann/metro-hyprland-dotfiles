// Metro Companion minimal Service Worker (enables Android Chrome PWA install & Web Share Target)
self.addEventListener('install', (event) => {
  self.skipWaiting();
});

self.addEventListener('activate', (event) => {
  event.waitUntil(self.clients.claim());
});

self.addEventListener('fetch', (event) => {
  // Always go straight to network so live status, streams, and auth stay fresh
  event.respondWith(fetch(event.request));
});
