// Installed at document start in the page world. Observe responses that the site
// already requested; retain only bounded HLS metadata for this document.
(() => {
  const manifests = new Map();
  const limit = 16384;
  const decoder = new TextDecoder();
  let readers = 0;
  const webURL = (value, base) => {
    if (!value) return "";
    try {
      const u = new URL(value, base);
      return /^https?:$/.test(u.protocol) && !u.username && !u.password ? u.href : "";
    } catch { return ""; }
  };
  const isHLS = type => /(?:mpegurl|vnd\.apple\.mpegurl)/i.test(type || "");
  const pathHLS = url => /\.m3u8$/i.test(new URL(url).pathname);
  const otherFile = /\.(?:m4s|ts|mp4|aac|mp3|png|jpe?g|gif|webp|svg|woff2?|css|js|vtt|key)$/i;

  function remember(url, requested, type, prefix) {
    url = webURL(url);
    if (!url) return;
    const text = (prefix || "").replace(/^\uFEFF/, "");
    const hlsBody = /^#EXTM3U(?:\r?\n|$)/.test(text);
    if (text && !hlsBody) { manifests.delete(url); return; }
    if (!hlsBody && !isHLS(type) && !pathHLS(url)) return;
    const previous = manifests.get(url);
    if (previous?.body && !hlsBody) return;
    const children = new Set(previous?.children);
    const mediaOrigins = new Set(previous?.mediaOrigins);
    let nextVariant = false;
    // A prefix may end in the middle of a signed URI; only use complete lines.
    for (const raw of text.split(/\r?\n/).slice(0, -1)) {
      const line = raw.trim();
      if (line.startsWith("#EXT-X-STREAM-INF:")) { nextVariant = true; continue; }
      let ref;
      let child = false;
      if (line && !line.startsWith("#")) {
        ref = line;
        child = nextVariant;
        nextVariant = false;
      } else if (/^#EXT-X-(?:MEDIA|I-FRAME-STREAM-INF|RENDITION-REPORT):/.test(line)) {
        ref = line.match(/(?:[:,])URI="([^"]+)"/)?.[1];
        child = true;
      }
      const resource = webURL(ref, url);
      if (resource) {
        if (child && children.size < 64) children.add(resource);
        if (mediaOrigins.size < 32) mediaOrigins.add(new URL(resource).origin);
      }
    }
    if (manifests.size >= 48 && !previous) manifests.delete(manifests.keys().next().value);
    manifests.set(url, {url, requested: webURL(requested, document.baseURI) || previous?.requested || url,
      body: hlsBody || !!previous?.body, typed: isHLS(type) || !!previous?.typed,
      protected: !!previous?.protected || /^#EXT-X-(?:SESSION-)?KEY:.*(?:skd:\/\/|KEYFORMAT="(?!identity")[^"]+")/im.test(text),
      children: [...children], mediaOrigins: [...mediaOrigins]});
  }

  function eligible(url, type, size) {
    if (isHLS(type) || pathHLS(url)) return true;
    return !otherFile.test(new URL(url).pathname) && !(Number(size) > 4 * 1024 * 1024) &&
      (!type || /^(?:text\/plain|application\/(?:octet-stream|binary)|binary\/octet-stream)(?:\s*;|$)/i.test(type));
  }

  async function seeFetch(response, requested) {
    const url = webURL(response.url);
    if (!url || !response.ok || !response.body || response.type === "opaque") return;
    const type = response.headers.get("Content-Type") || "";
    if (!eligible(url, type, response.headers.get("Content-Length"))) return;
    if (readers >= 4) {
      if (isHLS(type)) remember(url, requested, type, "");
      return;
    }
    const reader = response.clone().body.getReader();
    readers++;
    try {
      const buffer = new Uint8Array(limit);
      let count = 0;
      while (count < limit) {
        const {value, done} = await reader.read();
        if (done) break;
        const n = Math.min(value.length, limit - count);
        buffer.set(value.subarray(0, n), count);
        count += n;
        if (count >= 12 && !decoder.decode(buffer.subarray(0, 12)).startsWith("#EXTM3U")) return;
      }
      remember(url, requested, type, decoder.decode(buffer.subarray(0, count)));
    } finally {
      readers--;
      reader.cancel().catch(() => {});
    }
  }

  const originalFetch = window.fetch;
  if (originalFetch) window.fetch = function(input, ...rest) {
    const result = originalFetch.call(this, input, ...rest);
    const requested = typeof input === "string" ? input : input instanceof URL ? input.href : input?.url;
    const method = String(rest[0]?.method || input?.method || "GET").toUpperCase();
    result.then(response => seeFetch(response, method === "GET" ? requested : response.url)).catch(() => {});
    return result;
  };

  const requests = new WeakMap();
  const open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(method, url, ...rest) {
    const result = open.call(this, method, url, ...rest);
    requests.set(this, String(method).toUpperCase() === "GET" ? webURL(url, document.baseURI) : "");
    return result;
  };
  const send = XMLHttpRequest.prototype.send;
  XMLHttpRequest.prototype.send = function(...args) {
    const requested = requests.get(this);
    if (requested) this.addEventListener("loadend", function() {
      try {
        const url = webURL(this.responseURL);
        if (!url || this.status < 200 || this.status >= 300) return;
        const type = this.getResponseHeader("Content-Type") || "";
        if (!eligible(url, type, this.getResponseHeader("Content-Length"))) return;
        if (this.responseType === "text" || !this.responseType) {
          remember(url, requested, type, this.responseText.slice(0, limit));
        } else if (this.responseType === "arraybuffer" && this.response) {
          remember(url, requested, type, decoder.decode(new Uint8Array(this.response, 0, Math.min(this.response.byteLength, limit))));
        } else if (this.responseType === "blob" && this.response) {
          this.response.slice(0, limit).text().then(text => remember(url, requested, type, text)).catch(() => {});
        }
      } catch { /* Observing a response must never affect the site's request. */ }
    }, {once: true});
    return send.apply(this, args);
  };

  if (window.PerformanceObserver) {
    try {
      new PerformanceObserver(list => {
        for (const e of list.getEntries()) {
          if (!["fetch", "xmlhttprequest", "video", "link", "other"].includes(e.initiatorType)) continue;
          const url = webURL(e.name);
          if (url && (isHLS(e.contentType) || pathHLS(url)) && !(e.responseStatus >= 400))
            remember(url, url, e.contentType, "");
        }
      }).observe({type: "resource", buffered: true});
    } catch { /* Fetch and XHR observation are independent of resource timing. */ }
  }
  Object.defineProperty(window, "__missavObservedHLS", {value: () => [...manifests.values()]});
})();
