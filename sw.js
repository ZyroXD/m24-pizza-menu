/* M24 Pizza offline cache.
   After first online load, menu page works offline (standee Wi-Fi QR
   is still Step 1 for first-time customers with no internet).
   Strategy: network-first for page (fresh prices/code when online),
   cache fallback offline; stale-while-revalidate for static assets.
   Supabase API calls are never cached. */
const CACHE = "m24-menu-v15-final12";
const CORE = ["./", "./index.html", "./manifest.webmanifest", "./icon.svg"];

self.addEventListener("install", (e) => {
  e.waitUntil(
    caches.open(CACHE).then((c) => c.addAll(CORE)).then(() => self.skipWaiting())
  );
});

self.addEventListener("activate", (e) => {
  e.waitUntil(
    caches.keys()
      .then((keys) => Promise.all(keys.filter((k) => k !== CACHE).map((k) => caches.delete(k))))
      .then(() => self.clients.claim())
  );
});

self.addEventListener("fetch", (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== "GET") return;
  if (url.origin !== self.location.origin) return; // Supabase/fonts/etc: network only

  if (e.request.mode === "navigate") {
    e.respondWith(
      fetch(e.request,{cache:"no-store"})
        .then((r) => {
          const copy = r.clone();
          caches.open(CACHE).then((c) => c.put("./index.html", copy));
          return r;
        })
        .catch(() =>
          caches.match("./index.html", { ignoreSearch: true })
            .then((hit) => hit || caches.match("./", { ignoreSearch: true }))
        )
    );
    return;
  }

  e.respondWith(
    caches.match(e.request, { ignoreSearch: true }).then((hit) => {
      const net = fetch(e.request,{cache:"no-store"})
        .then((r) => {
          if (r.ok) {
            const copy = r.clone();
            caches.open(CACHE).then((c) => c.put(e.request, copy));
          }
          return r;
        })
        .catch(() => hit);
      return hit || net;
    })
  );
});


/* Order-status notifications: tap opens/focuses the restored ticket. */
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const target = (e.notification.data && e.notification.data.url) || "./?v=final12#ticket";
  e.waitUntil(
    clients.matchAll({ type: "window", includeUncontrolled: true }).then((list) => {
      for (const client of list) {
        if ("focus" in client) {
          if ("navigate" in client) client.navigate(target).catch(() => {});
          return client.focus();
        }
      }
      return clients.openWindow(target);
    })
  );
});
