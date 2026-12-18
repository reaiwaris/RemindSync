/*
 * RemindSync service worker.
 *
 * Two jobs, and nothing else:
 *  1. keep the app shell available offline (the data is already local, so the
 *     app must open without a network);
 *  2. show and route reminder notifications.
 *
 * It never caches WebDAV responses: those are ciphertext written by this device
 * and a stale copy could mask a newer manifest.
 */

// Bumping the version is what evicts the previous cache on activate: a stale
// index.html referencing an old bundle is exactly how a user ends up running
// fixed-but-not-installed code.
const VERSION = 'remindsync-v2';
const SHELL = ['./', './index.html', './manifest.webmanifest', './icons/icon.svg'];

self.addEventListener('install', (event) => {
  event.waitUntil(
    caches
      .open(VERSION)
      .then((cache) => cache.addAll(SHELL))
      .then(() => self.skipWaiting())
      .catch(() => self.skipWaiting()),
  );
});

self.addEventListener('activate', (event) => {
  event.waitUntil(
    caches
      .keys()
      .then((keys) => Promise.all(keys.filter((key) => key !== VERSION).map((key) => caches.delete(key))))
      .then(() => self.clients.claim()),
  );
});

self.addEventListener('fetch', (event) => {
  const request = event.request;
  if (request.method !== 'GET') return;
  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;
  // Never touch the DAV relay or the API surface.
  if (url.pathname.includes('/dav')) return;

  // Hashed build assets: cache-first.
  if (url.pathname.includes('/assets/')) {
    event.respondWith(
      caches.match(request).then(
        (cached) =>
          cached ??
          fetch(request).then((response) => {
            const copy = response.clone();
            void caches.open(VERSION).then((cache) => cache.put(request, copy));
            return response;
          }),
      ),
    );
    return;
  }

  // Navigations: network-first so a new version is picked up, cache as fallback.
  if (request.mode === 'navigate') {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone();
          void caches.open(VERSION).then((cache) => cache.put('./index.html', copy));
          return response;
        })
        .catch(() => caches.match('./index.html').then((cached) => cached ?? Response.error())),
    );
    return;
  }

  // Everything else same-origin and un-hashed: network-first as well, so a
  // rebuilt app is never served from a stale cache while online.
  event.respondWith(
    fetch(request)
      .then((response) => {
        if (response.ok) {
          const copy = response.clone();
          void caches.open(VERSION).then((cache) => cache.put(request, copy));
        }
        return response;
      })
      .catch(() => caches.match(request).then((cached) => cached ?? Response.error())),
  );
});

// The page asks the new worker to take over as soon as it is installed.
self.addEventListener('message', (event) => {
  const data = event.data;
  if (!data) return;
  if (data.type === 'skip-waiting') {
    void self.skipWaiting();
    return;
  }
  if (data.type === 'show-notification') {
    event.waitUntil(
      self.registration.showNotification(data.title || 'RemindSync', {
        body: data.body || '',
        tag: data.tag,
        data: data.data,
        icon: './icons/icon-192.png',
        badge: './icons/badge.png',
      }),
    );
  }
});

self.addEventListener('notificationclick', (event) => {
  event.notification.close();
  const target = (event.notification.data && event.notification.data.url) || './';
  event.waitUntil(
    self.clients.matchAll({ type: 'window', includeUncontrolled: true }).then((clients) => {
      for (const client of clients) {
        if ('focus' in client) {
          void client.focus();
          return undefined;
        }
      }
      return self.clients.openWindow(target);
    }),
  );
});
