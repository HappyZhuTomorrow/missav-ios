// Inspect the film selected in this document, without starting a web player.
(() => {
  const widget = ".plyr, .video-js, #player, [data-player], .jwplayer";
  const unwanted = 'a[href], .thumbnail, [class*="preview"], [class*="trailer"], .advertisement';
  const area = el => el.clientWidth * el.clientHeight;
  const mediaURL = value => {
    if (!value) return "";
    try {
      const url = new URL(value, document.baseURI);
      if (!/^https?:$/.test(url.protocol) || url.username || url.password ||
          /(?:^|[/.\-_])(preview|trailer|thumbnail|ads?)(?:[/.\-_]|$)/i.test(url.pathname)) return "";
      return url.href;
    } catch { return ""; }
  };

  window.missavFilm = { inspect() {
    if (document.querySelector('#challenge-running, #challenge-stage') ||
        [...document.querySelectorAll('dialog[open], [role="dialog"][aria-modal="true"], .fixed.inset-0')]
          .some(el => el.getClientRects().length && /\b18\b|age verification|验证|驗證|年齢|年龄|年齡/i.test(el.textContent)))
      return {kind: "gate"};

    const videos = [...document.querySelectorAll("video")].filter(v => !v.closest(unwanted));
    const main = videos.find(v => v.closest(widget)) || videos.sort((a, b) => area(b) - area(a))[0];
    if (!main) {
      const frame = [...document.querySelectorAll("iframe[src]")].filter(f => !f.closest(unwanted) &&
        (f.closest(widget) || f.hasAttribute("allowfullscreen"))).sort((a, b) => area(b) - area(a))[0];
      return frame ? {kind: "frame", url: mediaURL(frame.src)} : {kind: "missing"};
    }
    if (main.mediaKeys || main.webkitKeys) return {kind: "protected"};

    const observed = performance.getEntriesByType("resource").filter(e =>
      ["fetch", "xmlhttprequest", "video", "other"].includes(e.initiatorType)).map(e => mediaURL(e.name))
      .filter(u => u && /\.(?:m3u8|m4s|mp4|ts|aac|vtt)$/i.test(new URL(u).pathname));
    const direct = [main.currentSrc, ...[...main.querySelectorAll("source[src]")].filter(s =>
      !s.type || main.canPlayType(s.type)).map(s => s.src), main.src].map(mediaURL).find(Boolean);
    let url = direct;
    if (!url) {
      const lists = [...new Set(observed.filter(u => /\.m3u8$/i.test(new URL(u).pathname)))];
      const roots = lists.filter(u => lists.every(v => v.startsWith(new URL(".", u).href)));
      const named = roots.filter(u => /\/(?:master|playlist|index|multivariant)\.m3u8$/i.test(new URL(u).pathname));
      url = lists.length === 1 ? lists[0] : named.length === 1 ? named[0] : roots.length === 1 ? roots[0] : "";
    }
    if (!url) {
      if (main.srcObject) return {kind: "browserOnly"};
      return {kind: "missing"};
    }
    return {kind: "media", url, page: location.href, userAgent: navigator.userAgent,
      policy: document.querySelector('meta[name="referrer"]')?.content || "strict-origin-when-cross-origin",
      cors: main.crossOrigin !== null || !direct, origins: [...new Set(observed.map(u => new URL(u).origin))]};
  }};
  // Frame references stay inside WKWebView. Swift only inspects a frame explicitly
  // selected by the parent document's main film widget.
  if (window !== window.top) window.webkit.messageHandlers.filmFrame.postMessage(location.href);
})();
