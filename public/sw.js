// CPM Satış — service worker
// Amaç: eski dosyaların önbellekte takılıp kalmasını engellemek.
// Ağ öncelikli çalışır; sadece ağ yoksa önbellekten yanıt verir.

const CACHE = "cpms-v3";

self.addEventListener("install", () => {
  self.skipWaiting();
});

self.addEventListener("activate", (event) => {
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(keys.filter((key) => key !== CACHE).map((key) => caches.delete(key)));
      await self.clients.claim();
    })(),
  );
});

self.addEventListener("fetch", (event) => {
  const request = event.request;
  if (request.method !== "GET") return;
  if (!request.url.startsWith(self.location.origin)) return;

  // Sayfa isteklerinde önbelleği atla → kullanıcı hep güncel HTML/CSS görür
  const isNavigation = request.mode === "navigate";

  event.respondWith(
    (async () => {
      try {
        const response = await fetch(request, isNavigation ? { cache: "reload" } : undefined);
        if (isNavigation) {
          const cache = await caches.open(CACHE);
          cache.put(request, response.clone()).catch(() => undefined);
        }
        return response;
      } catch {
        const cached = await caches.match(request);
        if (cached) return cached;
        throw new Error("offline");
      }
    })(),
  );
});

self.addEventListener("message", (event) => {
  if (event.data !== "clear-cache") return;
  event.waitUntil(
    (async () => {
      const keys = await caches.keys();
      await Promise.all(keys.map((key) => caches.delete(key)));
    })(),
  );
});
