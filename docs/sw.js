// Serves the demo's bundled pages for virtual hosts, so the Flash browser can
// load "sites" without a CORS proxy. Ruffle's URLLoader uses fetch() from this
// page, and a service worker sees those requests even when they go to other
// origins. Any other host goes to the network as usual, which only works for
// sites that send CORS headers.
const VIRTUAL_HOSTS = {
  "demo.tinybrowser.test": "sites/demo.tinybrowser.test/",
};

const TYPES = {
  html: "text/html; charset=utf-8", css: "text/css; charset=utf-8", svg: "image/svg+xml",
  png: "image/png", jpg: "image/jpeg", gif: "image/gif", txt: "text/plain; charset=utf-8",
};

self.addEventListener("install", () => self.skipWaiting());
self.addEventListener("activate", (event) => event.waitUntil(self.clients.claim()));

self.addEventListener("fetch", (event) => {
  const url = new URL(event.request.url);
  const base = VIRTUAL_HOSTS[url.hostname];
  if (!base) return;
  let path = decodeURIComponent(url.pathname);
  if (path.endsWith("/")) path += "index.html";
  const file = new URL(base + path.replace(/^\/+/, ""), self.registration.scope);
  const ext = path.split(".").pop().toLowerCase();
  event.respondWith((async () => {
    const headers = { "access-control-allow-origin": "*" };
    try {
      const res = await fetch(file);
      if (res.ok) {
        headers["content-type"] = TYPES[ext] || res.headers.get("content-type") || "application/octet-stream";
        return new Response(await res.arrayBuffer(), { status: 200, headers });
      }
    } catch (e) {}
    headers["content-type"] = TYPES.html;
    return new Response(`<!doctype html><title>Not found</title><h1>404</h1><p>${url.href} is not part of the demo.</p><p><a href="/">Demo home</a></p>`, { status: 404, headers });
  })());
});
