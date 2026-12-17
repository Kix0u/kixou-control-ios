/*
 * Kixou Control Center - Service Worker
 * Scope: /  (served from /sw.js with Service-Worker-Allowed: /)
 *
 * Strategy
 *  - Shell (/, /index.html): network-first, cache fallback (offline boot)
 *  - Static assets: stale-while-revalidate (immutable urls, instant paint)
 *  - /api/*: never cached (hardware state must be live)
 *  - Push: renders system notifications for hardware alerts
 */

const VERSION = "kixou-v2";
const SHELL_CACHE = `${VERSION}-shell`;
const ASSET_CACHE = `${VERSION}-assets`;
const SHELL_URLS = [
  "/",
  "/static/css/dashboard.css",
  "/static/js/dashboard.core.js",
  "/static/js/dashboard.charts.js",
  "/static/js/dashboard.tabs.js",
  "/static/js/dashboard.controls.js",
  "/static/js/dashboard.network.js",
  "/static/js/dashboard.screen.js",
  "/static/js/dashboard.lean.js",
  "/static/js/dashboard.tweaks.js",
  "/static/js/dashboard.files.js",
  "/static/js/dashboard.system.js",
  "/static/js/dashboard.insights.js",
  "/static/js/dashboard.devices.js",
  "/static/js/dashboard.boot.js",
  "/static/icon-192.png",
];

self.addEventListener("install", (event) => {
  event.waitUntil(
    caches.open(SHELL_CACHE)
      .then((cache) => cache.addAll(SHELL_URLS).catch(() => undefined))
      .then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(
        keys.filter((key) => !key.startsWith(VERSION)).map((key) => caches.delete(key))
      ))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("message", (event) => {
  if (event.data === "skip-waiting") self.skipWaiting();
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;

  const url = new URL(request.url);
  if (url.origin !== self.location.origin) return;

  // Live hardware data: always hit the network.
  if (url.pathname.startsWith("/api/") || url.pathname.startsWith("/ws")) return;

  // Navigation: network-first so a PC restart is picked up, cache as fallback.
  if (request.mode === "navigate" || url.pathname === "/" || url.pathname.endsWith(".html")) {
    event.respondWith(
      fetch(request)
        .then((response) => {
          const copy = response.clone();
          caches.open(SHELL_CACHE).then((cache) => cache.put("/", copy)).catch(() => undefined);
          return response;
        })
        .catch(() => caches.match("/").then((cached) => cached || caches.match(request)))
    );
    return;
  }

  // Static: stale-while-revalidate.
  if (url.pathname.startsWith("/static/") || url.pathname === "/manifest.json") {
    event.respondWith(
      caches.open(ASSET_CACHE).then(async (cache) => {
        const cached = await cache.match(request);
        const network = fetch(request)
          .then((response) => {
            if (response && response.status === 200) cache.put(request, response.clone());
            return response;
          })
          .catch(() => undefined);
        return cached || (await network) || Response.error();
      })
    );
  }
});

self.addEventListener("push", (event) => {
  let payload = { title: "Kixou", body: "Alerte du Control Center", url: "/" };
  try {
    if (event.data) payload = { ...payload, ...event.data.json() };
  } catch (_) {
    if (event.data) payload.body = event.data.text();
  }
  event.waitUntil(
    self.registration.showNotification(payload.title || "Kixou", {
      body: payload.body || "",
      icon: "/static/icon-192.png",
      badge: "/static/icon-192.png",
      data: { url: payload.url || "/" },
      tag: payload.tag || "kixou-alert",
      renotify: true,
    })
  );
});

self.addEventListener("notificationclick", (event) => {
  event.notification.close();
  const target = (event.notification.data && event.notification.data.url) || "/";
  event.waitUntil(
    self.clients.matchAll({ type: "window", includeUncontrolled: true }).then((clientList) => {
      for (const client of clientList) {
        if (new URL(client.url).pathname === "/" && "focus" in client) return client.focus();
      }
      if (self.clients.openWindow) return self.clients.openWindow(target);
    })
  );
});
