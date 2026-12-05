// Runs in WebKit's isolated client world for the current film document.
(() => {
  const widget = ".plyr, .video-js, #player, [data-player], .jwplayer";
  const unwanted = 'a[href], .thumbnail, [class*="preview"], [class*="trailer"]';
  const area = node => node.clientWidth * node.clientHeight;
  const mediaURL = value => {
    try {
      const url = new URL(value);
      if (!/^https?:$/.test(url.protocol) || /(?:^|[/.\-_])(preview|trailer|thumbnail|ads?)(?:[/.\-_]|$)/i.test(url.pathname)) return "";
      return url.href;
    } catch { return ""; }
  };
  const gated = () => [...document.querySelectorAll('dialog[open], [role="dialog"][aria-modal="true"], .fixed.inset-0')]
    .some(el => el.getClientRects().length && /\b18\b|age verification|验证|驗證|年齢|年龄|年齡/i.test(el.textContent));
  let focused = false;
  let target = null;
  let video = null;
  let observer;
  let style;
  let lastUpdate = 0;
  let previousControls = false;
  const pathNodes = new Set();
  const attempted = new WeakSet();

  function findPlayer() {
    const videos = [...document.querySelectorAll("video")].filter(v => !v.closest(unwanted));
    const main = videos.find(v => v.closest(widget)) || videos.sort((a, b) => area(b) - area(a))[0];
    if (main) return main;
    const frames = [...document.querySelectorAll('iframe[src]')].filter(f => !f.closest(unwanted) &&
      (f.closest(widget) || (f.hasAttribute("allowfullscreen") && area(f) > 14000)));
    return frames.sort((a, b) => area(b) - area(a))[0] || null;
  }

  function inspect() {
    if (gated()) return {kind: "gate"};
    const el = findPlayer();
    if (!el) return {kind: "missing"};
    if (el.tagName === "IFRAME") return {kind: "frame"};
    const sources = [el.currentSrc, el.src, ...[...el.querySelectorAll("source")].map(s => s.src)];
    let url = sources.map(mediaURL).find(Boolean) || "";
    if (!url && sources.some(s => s?.startsWith("blob:")) && !el.mediaKeys && !el.webkitKeys) {
      const playlists = [...new Set(performance.getEntriesByType("resource")
        .filter(e => ["fetch", "xmlhttprequest", "video"].includes(e.initiatorType))
        .map(e => mediaURL(e.name)).filter(u => u && /\.m3u8$/i.test(new URL(u).pathname)))];
      // Multiple independent playlists cannot reliably be assigned to this film.
      const masters = playlists.filter(u => /\/(master|multivariant)\.m3u8$/i.test(new URL(u).pathname));
      if (playlists.length === 1) url = playlists[0];
      else if (masters.length === 1 && playlists.every(u => u.startsWith(new URL(".", masters[0]).href))) url = masters[0];
    }
    return {kind: "video", url: el.mediaKeys || el.webkitKeys ? "" : url};
  }

  function report(force = false) {
    if (!focused || !target) return;
    if (!force && performance.now() - lastUpdate < 450) return;
    lastUpdate = performance.now();
    const hasVideo = !!video && target === video;
    window.webkit.messageHandlers.filmState.postMessage({
      controls: hasVideo, playing: hasVideo && !video.paused && !video.ended,
      duration: hasVideo && Number.isFinite(video.duration) ? video.duration : 0,
      time: hasVideo && Number.isFinite(video.currentTime) ? video.currentTime : 0,
      seekable: hasVideo && video.seekable.length > 0
    });
  }

  function clearPath() {
    for (const node of pathNodes) {
      node.removeAttribute("data-mav-path");
      node.removeAttribute("data-mav-screen");
    }
    pathNodes.clear();
    if (video && target === video) video.controls = previousControls;
    target = null;
    video = null;
  }

  function select() {
    if (!focused) return;
    const el = findPlayer();
    if (!el) {
      if (target) { clearPath(); window.webkit.messageHandlers.filmState.postMessage({lost: true}); }
      return;
    }
    const nextVideo = el.tagName === "VIDEO" ? el : null;
    const playable = nextVideo && (nextVideo.currentSrc || nextVideo.src || nextVideo.srcObject || nextVideo.querySelector("source[src]"));
    const screen = nextVideo && !playable ? (nextVideo.closest(widget) || el) : el;
    if (screen !== target || video !== nextVideo) {
      clearPath();
      target = screen;
      video = nextVideo;
      for (let node = screen; node && node !== document.documentElement; node = node.parentElement) {
        node.setAttribute("data-mav-path", "");
        pathNodes.add(node);
      }
      screen.setAttribute("data-mav-screen", "");
      if (video && screen === video) { previousControls = video.controls; video.controls = false; }
      report(true);
    }
    if (playable && !attempted.has(video)) {
      attempted.add(video);
      video.play().catch(() => {});
    }
  }

  function focus() {
    if (gated() || !findPlayer()) return false;
    if (focused) { select(); return true; }
    focused = true;
    style = document.createElement("style");
    style.textContent = `
      html[data-mav-focus], html[data-mav-focus] body { background:#000!important; overflow:hidden!important; margin:0!important; }
      html[data-mav-focus] [data-mav-path]:not([data-mav-screen]) > :not([data-mav-path]) { display:none!important; }
      html[data-mav-focus] [data-mav-path] { position:static!important; transform:none!important; overflow:visible!important;
        margin:0!important; padding:0!important; border:0!important; max-width:none!important; max-height:none!important; }
      html[data-mav-focus] [data-mav-screen] { position:fixed!important; inset:0!important; display:block!important;
        width:100vw!important; height:100dvh!important; object-fit:contain!important; background:#000!important; z-index:2147483647!important; }`;
    document.head.appendChild(style);
    document.documentElement.setAttribute("data-mav-focus", "");
    select();
    observer = new MutationObserver(select);
    observer.observe(document.body, {childList:true, subtree:true, attributes:true, attributeFilter:["src"]});
    return true;
  }

  function restore() {
    focused = false;
    observer?.disconnect();
    clearPath();
    document.documentElement.removeAttribute("data-mav-focus");
    style?.remove();
  }

  for (const event of ["play", "pause", "ended", "loadedmetadata", "durationchange", "timeupdate", "seeked", "emptied"]) {
    document.addEventListener(event, e => {
      if (!focused || e.target !== video) return;
      if (event === "loadedmetadata") select();
      report(event !== "timeupdate");
    }, true);
  }
  window.missavFilm = {
    inspect, focus, restore,
    toggle() { if (video) { if (video.paused || video.ended) video.play().catch(() => {}); else video.pause(); } },
    seek(t) { if (video && video.seekable.length && Number.isFinite(t)) video.currentTime = Math.max(0, Math.min(t, video.duration || t)); }
  };
})();
