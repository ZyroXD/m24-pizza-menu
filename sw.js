/* M24 Pizza cache safety (final89).
 *
 * Problem this solves: we deploy an update while a customer is on the
 * site (not refreshed). They tap another view / branch / link, the old
 * files are gone or half-replaced, and they get a white screen.
 *
 * Rules:
 * 1. Every version gets its own cache. Old caches are KEPT for 24 hours
 *    (timestamped in a meta cache) and only deleted after that, so a
 *    customer still on the old version keeps working all day.
 * 2. A new worker WAITS. It does not skipWaiting or claim open pages,
 *    so nobody is force-reloaded mid-order. The page shows a gentle
 *    "Update available" prompt when the cart/order is safe, and only
 *    the customer's tap (or their own refresh/navigation) updates.
 * 3. Navigation: stale-while-revalidate from cache when we have it;
 *    network-first for an explicit fresh-version link (?v=other).
 *    If the network fails, returns 404/5xx, or returns non-HTML during
 *    a deploy, we fall back to the cached index from ANY kept cache
 *    (newest first) instead of showing the error/white screen.
 * 4. Assets: stale-while-revalidate across all kept caches; a 404 from
 *    a half-finished deploy never replaces a good cached file.
 * 5. Supabase/API and cross-origin requests are never cached.
 */
const VERSION = "final89";
const CACHE = "m24-menu-v24-" + VERSION;
const CACHE_PREFIX = "m24-menu-";
const META_CACHE = "m24-cache-meta-v1";
const META_KEY = "./__m24_cache_meta__";
const KEEP_MS = 24 * 60 * 60 * 1000; /* keep old files for 24 hours */
const CORE = ["./index.html", "./manifest.webmanifest", "./icon.svg", "./assets/app.final89.css", "./assets/app.core.final89.js", "./assets/app.late.final89.js", "./assets/lenis.min.js", "./llms.txt"];

/* ---------- cache timestamps + 24h cleanup ---------- */
async function readMeta() {
  try {
    const c = await caches.open(META_CACHE);
    const hit = await c.match(META_KEY);
    if (hit) return await hit.json();
  } catch (e) {}
  return {};
}
async function writeMeta(meta) {
  try {
    const c = await caches.open(META_CACHE);
    await c.put(META_KEY, new Response(JSON.stringify(meta), {
      headers: { "Content-Type": "application/json" }
    }));
  } catch (e) {}
}
/* Record when each cache was first seen; delete only caches older
   than 24 hours (never the current one). Caches from before final15
   have no timestamp, so their 24h clock starts the first time this
   worker sees them - they are kept, not deleted on upgrade. */
async function cleanupOldCaches() {
  const now = Date.now();
  const meta = await readMeta();
  const keys = await caches.keys();
  let changed = false;
  for (const k of keys) {
    if (!k.startsWith(CACHE_PREFIX)) continue;
    if (!(k in meta)) { meta[k] = now; changed = true; }
  }
  if (!(CACHE in meta)) { meta[CACHE] = now; changed = true; }
  for (const k of Object.keys(meta)) {
    if (k === CACHE) continue;
    if (now - meta[k] > KEEP_MS) {
      await caches.delete(k);
      delete meta[k];
      changed = true;
    }
  }
  if (changed) await writeMeta(meta);
  return meta;
}
/* Kept caches, newest first (current cache first). */
async function keptCachesNewestFirst() {
  const meta = await readMeta();
  const keys = (await caches.keys()).filter((k) => k.startsWith(CACHE_PREFIX));
  keys.sort((a, b) => (b === CACHE) - (a === CACHE) || (meta[b] || 0) - (meta[a] || 0));
  return keys;
}
async function matchAnyCache(request, opts) {
  for (const name of await keptCachesNewestFirst()) {
    const c = await caches.open(name);
    const hit = await c.match(request, opts);
    if (hit) return hit;
  }
  return undefined;
}

/* ---------- install: precache, but do NOT take over ---------- */
self.addEventListener("install", (e) => {
  e.waitUntil((async () => {
    const cache = await caches.open(CACHE);
    /* Fetch fresh copies. index.html must succeed, otherwise this
       install fails and the old worker keeps serving customers -
       better than prompting an update to a broken/half deploy. */
    const indexRes = await fetch("./index.html", { cache: "no-store" });
    if (!indexRes.ok) throw new Error("precache index failed: " + indexRes.status);
    await cache.put("./index.html", indexRes.clone());
    await cache.put("./", indexRes);
    await Promise.all(CORE.slice(1).map(async (url) => {
      try {
        const r = await fetch(url, { cache: "no-store" });
        if (r.ok) await cache.put(url, r);
      } catch (err) { /* manifest/icon are optional */ }
    }));
    await cleanupOldCaches();
    /* No skipWaiting(): wait until the customer accepts the update,
       or every old tab is closed. */
  })());
});

/* ---------- activate: tidy >24h caches, do not claim pages ---------- */
self.addEventListener("activate", (e) => {
  e.waitUntil(cleanupOldCaches());
  /* No clients.claim(): tabs already open keep their old worker and
     old files until they refresh/navigate themselves. */
});

self.addEventListener("message", (e) => {
  const type = e.data && e.data.type;
  if (type === "SKIP_WAITING") self.skipWaiting(); /* customer tapped Update now */
  if (type === "CLEANUP_OLD_CACHES") e.waitUntil(cleanupOldCaches());
});

/* ---------- fetch ---------- */
function isGoodHtml(r) {
  if (!r || !r.ok) return false;
  const ct = r.headers.get("content-type") || "";
  return ct.includes("text/html") || ct === "";
}
async function putInCurrentCache(key, response) {
  try {
    const c = await caches.open(CACHE);
    await c.put(key, response);
  } catch (e) {}
}
function offlineFallbackPage() {
  return new Response(
    "<!doctype html><meta name='viewport' content='width=device-width,initial-scale=1'>" +
    "<body style='font-family:system-ui;background:#3C1518;color:#F2D7AD;text-align:center;padding:48px 20px'>" +
    "<h1>M24 Pizza</h1><p>Connection problem. Your cart and order are saved on this phone.</p>" +
    "<p><button onclick='location.reload()' style='font-size:17px;font-weight:800;padding:14px 26px;border-radius:14px;border:0;background:#D83030;color:#fff'>Try again</button></p></body>",
    { headers: { "Content-Type": "text/html; charset=utf-8" } }
  );
}

self.addEventListener("fetch", (e) => {
  const url = new URL(e.request.url);
  if (e.request.method !== "GET") return;
  if (url.origin !== self.location.origin) return; /* Supabase/fonts/etc: network only */
  if (url.pathname.endsWith("/sw.js")) return;      /* worker script: always fresh */

  if (e.request.mode === "navigate") {
    e.respondWith((async () => {
      const cached = await matchAnyCache("./index.html", { ignoreSearch: true });
      const wantsFreshVersion = url.searchParams.has("v") &&
        url.searchParams.get("v") !== VERSION;
      const network = fetch(e.request, { cache: "no-store" }).then(async (r) => {
        if (isGoodHtml(r)) {
          await putInCurrentCache("./index.html", r.clone());
          return r;
        }
        /* Deploy in progress / 404 / error page: never show it if we
           have a good cached copy from the last 24 hours. */
        return cached || r;
      }).catch(() => cached || offlineFallbackPage());

      if (cached && !wantsFreshVersion) {
        /* Stale-while-revalidate: customer sees the version they were
           already using instantly; the new copy downloads quietly and
           the page offers the gentle update prompt when safe. */
        e.waitUntil(network.catch(() => {}));
        return cached;
      }
      return network;
    })());
    return;
  }

  /* Static assets (manifest, icon, images): stale-while-revalidate
     across every kept cache, so an old page's files still resolve. */
  e.respondWith((async () => {
    const hit = await matchAnyCache(e.request, { ignoreSearch: true });
    const network = fetch(e.request, { cache: "no-store" }).then(async (r) => {
      if (r.ok) {
        await putInCurrentCache(e.request, r.clone());
        return r;
      }
      return hit || r; /* half-deploy 404 must not break a cached file */
    }).catch(() => hit || Response.error());
    return hit || network;
  })());
});

/* Order-status notifications: tap opens/focuses the restored ticket. */
self.addEventListener("notificationclick", (e) => {
  e.notification.close();
  const target = (e.notification.data && e.notification.data.url) || "./?v=final89#ticket";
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
