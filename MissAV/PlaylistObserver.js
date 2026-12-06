// Installed at document start in the page world. Observe responses that the site
// already requested; retain only bounded HLS metadata for this document.
(() => {
  const manifests = new Map();
  const rejected = new Map();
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

  function reject(status, ...urls) {
    for (const url of urls.filter(Boolean)) {
      if (rejected.size >= 96 && !rejected.has(url)) rejected.delete(rejected.keys().next().value);
      rejected.set(url, status || 0);
      manifests.delete(url);
    }
  }

  // Per frame and per navigation. Keep the order of requests, including failed requests and retries.
  const attempts = [];
  function begin(url, start, typed = false) {
    if (!url || attempts.length >= 48 || (!typed && !pathHLS(url) &&
        !attempts.some(a => a.children?.includes(url)))) return null;
    if (/(?:^|[/.\-_])(?:ads?|preview|trailer|thumbnail)(?:[/.\-_]|$)/i.test(new URL(url).pathname)) return null;
    const attempt = {url, start, state: "等待响应"};
    attempts.push(attempt);
    return attempt;
  }

  function received(a, status, type, finalURL) {
    if (!a) return;
    a.finalURL = finalURL;
    a.status = status || a.timingStatus;
    if (status >= 400) reject(status, a.url, finalURL);
    const mime = (type || "").split(";")[0].trim().toLowerCase();
    a.mime = /^[a-z0-9.+-]{1,32}\/[a-z0-9.+-]{1,64}$/.test(mime) ? mime : "";
    a.state = status >= 400 ? "请求被拒绝或失败" : status ? "正文未判定" : "网页无法读取 HTTP 状态";
  }

  function describeBody(a, text) {
    if (!a) return;
    if (!text) { a.state = "正文为空"; reject(a.status, a.url, a.finalURL); return; }
    if (!/^#EXTM3U(?:\r?\n|$)/.test(text)) {
      a.state = /^\s*<(?:!doctype\s+html|html\b)/i.test(text) ? "正文是 HTML" : "正文不是 HLS 清单";
      if (a.status >= 400 && /(?:application|text)\/xml$|\+xml$/.test(a.mime)) {
        const code = text.match(/<Code>\s*(AccessDenied|ExpiredToken|RequestExpired|NoSuchKey|SignatureDoesNotMatch)\s*<\/Code>/)?.[1];
        a.state = code ? "服务器返回 XML 错误 " + code : "服务器返回 XML 错误响应";
      }
      reject(a.status, a.url, a.finalURL);
      return;
    }
    a.media = /^#EXTINF:/m.test(text);
    a.children = a.media ? [] : manifests.get(a.finalURL)?.children || [];
    if (a.media) a.state = "媒体清单，下一步是读取已列出的分片";
    else if (a.children.length) a.state = "主清单，识别到 " + a.children.length + " 个子清单地址";
    else a.state = "HLS 清单，已读部分未识别到子清单或分片";
  }

  function playlistReport() {
    if (!attempts.length) return "";
    const ordered = attempts.slice().sort((a, b) => a.start - b.start);
    const first = ordered[0];
    const describe = a => [a.status ? "HTTP " + a.status : "", a.mime, a.state].filter(Boolean).join(" · ");
    const parts = ["首个清单（" + new URL(first.url).hostname + "）" + describe(first)];
    const repeats = ordered.filter(a => a.url === first.url);
    if (repeats.length > 1) parts.push("同址请求 " + repeats.length + " 次，最近一次 " + describe(repeats.at(-1)));
    const root = repeats.findLast(a => a.children?.length);
    const child = root && ordered.find(a => root.children.includes(a.url) || root.children.includes(a.finalURL));
    if (child) parts.push("首个已请求子清单：" + describe(child));
    else if (root) parts.push("尚未观察到已列出子清单的请求");
    else if (!first.media && ordered.every(a => a.url === first.url)) {
      const last = repeats.at(-1);
      if (last.status === 401 || last.status === 403) parts.push("站点拒绝提供播放列表，无法从这次响应读取后续播放地址");
      parts.push("尚未观察到其他清单请求");
    }
    if (attempts.length === 48) parts.push("统计限于最早记录的 48 次请求");
    return parts.join("。");
  }

  function remember(url, requested, type, prefix, complete = false) {
    url = webURL(url);
    if (!url) return;
    const text = (prefix || "").replace(/^\uFEFF/, "");
    const hlsBody = /^#EXTM3U(?:\r?\n|$)/.test(text);
    if (hlsBody) { rejected.delete(url); rejected.delete(requested); }
    else if (rejected.has(url) || rejected.has(requested)) return;
    if (text && !hlsBody) { manifests.delete(url); return; }
    if (!hlsBody && !isHLS(type) && !pathHLS(url)) return;
    const previous = manifests.get(url);
    if (previous?.body && !hlsBody) return;
    const children = new Set(previous?.children);
    const mediaOrigins = new Set(previous?.mediaOrigins);
    let nextVariant = false;
    // A prefix may end in the middle of a signed URI; only use complete lines.
    const lines = text.split(/\r?\n/);
    if (!complete) lines.pop();
    for (const raw of lines) {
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

  async function seeFetch(response, requested, attempt, start) {
    const url = webURL(response.url);
    const type = response.headers.get("Content-Type") || "";
    attempt ||= begin(requested || url, start, isHLS(type) || (url && pathHLS(url)));
    received(attempt, response.status, type, url);
    if (!url || (!response.ok && !attempt) || response.type === "opaque") return;
    if (!response.body) { if (attempt && response.status === 204) describeBody(attempt, ""); return; }
    if (!attempt && !eligible(url, type, response.headers.get("Content-Length"))) return;
    if (readers >= 4) {
      if (response.ok && isHLS(type)) remember(url, requested, type, "");
      return;
    }
    const reader = response.clone().body.getReader();
    readers++;
    try {
      const buffer = new Uint8Array(response.ok ? limit : 256);
      let count = 0;
      let complete = false;
      while (count < buffer.length) {
        const {value, done} = await reader.read();
        if (done) { complete = true; break; }
        const n = Math.min(value.length, buffer.length - count);
        buffer.set(value.subarray(0, n), count);
        count += n;
        if (response.ok && count >= 32 && !decoder.decode(buffer.subarray(0, 32)).startsWith("#EXTM3U")) break;
      }
      const text = decoder.decode(buffer.subarray(0, count));
      if (response.ok) remember(url, requested, type, text, complete);
      describeBody(attempt, text);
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
    const start = performance.now();
    const attempt = method === "GET" ? begin(webURL(requested, document.baseURI), start) : null;
    result.then(response => seeFetch(response, method === "GET" ? webURL(requested, document.baseURI) : response.url, attempt, start),
      () => { if (attempt) attempt.state = "网络请求失败，网页未收到可读响应"; }).catch(() => {});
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
    const start = performance.now();
    let attempt = begin(requested, start);
    let failure;
    const events = ["error", "timeout", "abort"];
    const failed = e => { failure = {error: "网络请求失败", timeout: "请求超时", abort: "请求被取消"}[e.type]; };
    if (attempt) for (const event of events) this.addEventListener(event, failed);
    if (requested) this.addEventListener("loadend", function() {
      for (const event of events) this.removeEventListener(event, failed);
      try {
        const url = webURL(this.responseURL);
        const type = this.getResponseHeader("Content-Type") || "";
        attempt ||= begin(requested, start, isHLS(type) || (url && pathHLS(url)));
        received(attempt, this.status, type, url);
        if (attempt && failure) attempt.state = failure + (this.status ? "" : "，网页未收到可读响应");
        if (!url || !this.status) return;
        const ok = this.status >= 200 && this.status < 300;
        if (!attempt && (!ok || !eligible(url, type, this.getResponseHeader("Content-Length")))) return;
        const record = (text, complete) => {
          if (ok) remember(url, requested, type, text, complete);
          describeBody(attempt, text.replace(/^\uFEFF/, ""));
        };
        if (this.responseType === "text" || !this.responseType) {
          record(this.responseText.slice(0, limit), this.responseText.length <= limit);
        } else if (this.responseType === "arraybuffer" && this.response) {
          record(decoder.decode(new Uint8Array(this.response, 0, Math.min(this.response.byteLength, limit))), this.response.byteLength <= limit);
        } else if (this.responseType === "blob" && this.response) {
          const complete = this.response.size <= limit;
          this.response.slice(0, limit).text().then(text => record(text, complete)).catch(() => {});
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
          if (url && (pathHLS(url) || isHLS(e.contentType))) {
            const seen = attempts.find(a => !a.timed && (a.url === url || a.finalURL === url) &&
              Math.abs(a.start - e.startTime) < 250);
            const a = seen || begin(url, e.startTime, true);
            if (a) {
              a.timed = true;
              a.timingStatus = e.responseStatus;
              if (!seen || (!a.status && e.responseStatus)) received(a, e.responseStatus, e.contentType, url);
            }
          }
          if (url && (isHLS(e.contentType) || pathHLS(url)) && !(e.responseStatus >= 400))
            remember(url, url, e.contentType, "");
        }
      }).observe({type: "resource", buffered: true});
    } catch { /* Fetch and XHR observation are independent of resource timing. */ }
  }
  Object.defineProperty(window, "__missavObservedHLS", {value: () => [
    ...manifests.values(), ...[...rejected].map(([url, status]) => ({url, status, rejected: true}))
  ]});
  Object.defineProperty(window, "__missavPlaylistReport", {value: playlistReport});
})();
