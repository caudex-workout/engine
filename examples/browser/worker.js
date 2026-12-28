// The Pages builder embeds every runtime digest, including build.json, in this worker.
const release = /* release */ null;
const prefix = "caudex-shell:" + self.registration.scope + ":";
const cacheName = prefix + release.id;
const paths = new Map(Object.entries(release.files).map(([file, hash]) => [
  new URL(file, self.registration.scope).href, hash,
]));

async function verified(url, response) {
  if (response?.status !== 200) throw new Error("Missing release asset " + url);
  const hash = await crypto.subtle.digest("SHA-256", await response.clone().arrayBuffer());
  const actual = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
  if (actual !== paths.get(url)) throw new Error("Mismatched release asset " + url);
  return response;
}

async function download(url) {
  return verified(url, await fetch(url, { cache: "no-store", redirect: "error" }));
}

async function install() {
  // A partial CDN rollout must leave the previous worker and its complete cache in charge.
  const entries = await Promise.all([...paths.keys()].map(async url => [url, await download(url)]));
  const cache = await caches.open(cacheName);
  try {
    for (const [url, response] of entries) await cache.put(url, response);
  } catch (error) {
    await caches.delete(cacheName);
    throw error;
  }
}

self.addEventListener("install", event => event.waitUntil(install()));

// Let the browser wait for all tabs and standalone windows to close. Never skipWaiting.
self.addEventListener("activate", event => event.waitUntil((async () => {
  for (const name of await caches.keys()) {
    if (name.startsWith(prefix) && name !== cacheName) await caches.delete(name);
  }
  await self.clients.claim();
})()));

async function serve(url, requireCached = false) {
  const cache = await caches.open(cacheName).catch(() => null);
  try {
    return await verified(url, await cache?.match(url));
  } catch {
    // Treat corrupt bytes as a miss. Never fall through to a different release.
    const response = await download(url);
    try {
      if (!cache) throw new Error("Cache unavailable");
      await cache.put(url, response.clone());
    } catch (error) {
      // Online use can continue even when the browser refuses cache writes.
      if (requireCached) throw error;
    }
    return response;
  }
}

self.addEventListener("fetch", event => {
  if (event.request.method !== "GET") return;
  const url = new URL(event.request.url);
  url.search = url.hash = "";
  const key = url.href === self.registration.scope
    ? new URL("index.html", self.registration.scope).href : url.href;
  if (paths.has(key)) event.respondWith(serve(key));
});

self.addEventListener("message", event => {
  if (event.data !== "offline-status") return;
  event.waitUntil((async () => {
    try {
      // Cache keys alone cannot establish that the runtime is usable offline.
      for (const url of paths.keys()) await serve(url, true);
      event.ports[0].postMessage(true);
    } catch {
      event.ports[0].postMessage(false);
    }
  })());
});
