const CACHE = "remotelink-shell-v1";
const FILES = new Set(["/", "/index.html", "/mobile.mjs", "/mobile.css",
  "/webrtc.mjs", "/app.webmanifest", "/icon-192.png", "/icon-512.png"]);

self.addEventListener("install", event => {
  event.waitUntil(caches.open(CACHE).then(cache => cache.addAll([...FILES])));
  self.skipWaiting();
});

self.addEventListener("activate", event => {
  event.waitUntil(caches.keys().then(keys => Promise.all(
    keys.filter(key => key !== CACHE).map(key => caches.delete(key)))));
  self.clients.claim();
});

self.addEventListener("fetch", event => {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  if (url.origin !== self.location.origin || !FILES.has(url.pathname)) return;
  event.respondWith(fetch(event.request).then(async response => {
    if (response.ok) (await caches.open(CACHE)).put(event.request, response.clone());
    return response;
  }).catch(() => caches.match(event.request)));
});
