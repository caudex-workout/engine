// The Pages builder embeds every runtime digest, including build.json, in this worker.
const release = /* release */ null;
const prefix = "caudex-shell:" + self.registration.scope + ":";
const cacheName = prefix + release.id;
const paths = new Map(Object.entries(release.files).map(([file, hash]) => [
  new URL(file, self.registration.scope).href, hash,
]));

async function verified(url) {
  const response = await fetch(url, { cache: "no-store", redirect: "error" });
  if (!response.ok) throw new Error("Missing release asset " + url);
  const hash = await crypto.subtle.digest("SHA-256", await response.clone().arrayBuffer());
  const actual = Array.from(new Uint8Array(hash), byte => byte.toString(16).padStart(2, "0")).join("");
  if (actual !== paths.get(url)) throw new Error("Mismatched release asset " + url);
  return response;
}

async function install() {
  // A partial CDN rollout must leave the previous worker and its complete cache in charge.
  const entries = await Promise.all([...paths.keys()].map(async url => [url, await verified(url)]));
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

async function serve(url) {
  const cache = await caches.open(cacheName);
  const cached = await cache.match(url);
  if (cached) return cached;
  // After eviction, repair only from the exact same release.
  const response = await verified(url);
  await cache.put(url, response.clone()).catch(() => {});
  return response;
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
    const cache = await caches.open(cacheName);
    const found = new Set((await cache.keys()).map(request => request.url));
    event.ports[0].postMessage([...paths.keys()].every(url => found.has(url)));
  })());
});
