// The native resolver calls this in an isolated world for the selected film frame.
(() => {
  const widget = ".plyr, .video-js, #player, [data-player], .jwplayer";
  const unwanted = 'a[href], .thumbnail, [class*="preview"], [class*="trailer"], .advertisement';
  const prepared = new WeakSet();
  const slots = new WeakMap();
  const prefix = "missav-film-frame:";
  const area = node => node.clientWidth * node.clientHeight;
  const mediaURL = value => {
    if (!value) return "";
    try {
      const u = new URL(value, document.baseURI);
      if (!/^https?:$/.test(u.protocol) || u.username || u.password ||
          /(?:^|[/.\-_])(preview|trailer|thumbnail|ads?)(?:[/.\-_]|$)/i.test(u.pathname)) return "";
      return u.href;
    } catch { return ""; }
  };

  // A redirect can change an iframe's URL without changing its owning film widget.
  if (window !== window.top) {
    window.addEventListener("message", e => {
      if (e.source === window.parent && typeof e.data === "string" && e.data.startsWith(prefix)) {
        window.webkit.messageHandlers.filmFrame.postMessage(e.data.slice(prefix.length));
      }
    });
  }
  // This web view has no visible player. Keep any brief metadata preparation silent.
  function mute(el) {
    if (el instanceof HTMLMediaElement) {
      if (!el.muted) el.muted = true;
      if (el instanceof HTMLVideoElement && !el.playsInline) el.playsInline = true;
    }
  }
  for (const event of ["loadstart", "play", "playing", "volumechange"])
    document.addEventListener(event, e => mute(e.target), true);

  function pickManifest(records, direct, allowTiming) {
    const entries = records.filter(r => r && mediaURL(r.url));
    const matches = direct ? entries.filter(r => r.url === direct || r.requested === direct) : [];
    const exact = matches.find(r => r.body || r.typed) || matches[0];
    if (exact) return exact;
    const confirmed = entries.filter(r => r.body || r.typed);
    const pool = confirmed.length ? confirmed : allowTiming ? entries : [];
    const children = new Set(pool.flatMap(r => r.children || []));
    const aliases = new Set(pool.filter(r => r.requested !== r.url).map(r => r.requested));
    const roots = pool.filter(r => !children.has(r.url) && !children.has(r.requested) && !aliases.has(r.url));
    if (roots.length === 1) return roots[0];
    // Native media requests may appear only in the resource timeline.
    if (roots.length && roots.every(r => !r.body)) {
      const named = roots.filter(r => /\/(?:master|playlist|index|multivariant)\.m3u8$/i.test(new URL(r.url).pathname) &&
        roots.every(other => other.url.startsWith(new URL(".", r.url).href)));
      if (named.length === 1) return named[0];
    }
    return null;
  }

  window.missavFilm = { inspect(records, stage, site) {
    if (document.querySelector("#challenge-running, #challenge-stage, #challenge-form") ||
        /^(just a moment|请稍候|請稍候)/i.test(document.title) ||
        [...document.querySelectorAll('dialog[open], [role="dialog"][aria-modal="true"], .fixed.inset-0, .modal.show, .modal.in')]
          .some(el => el.getClientRects().length && /\b18\b|age verification|验证|驗證|年齢|年龄|年齡/i.test(el.textContent)))
      return {kind: "gate"};

    const hanimePage = site === "hanime1" && window === window.top;
    const scope = hanimePage ? document.querySelector("#player-div-wrapper") || document : document;
    const videoSelector = hanimePage && scope === document ? "video#player, #player video" : "video";
    const videos = [...scope.querySelectorAll(videoSelector)].filter(v => !v.closest(unwanted));
    const main = (hanimePage && videos.find(v => v.id === "player")) ||
      videos.find(v => v.closest(widget)) || videos.sort((a, b) => area(b) - area(a))[0];
    if (!main) {
      const frame = [...scope.querySelectorAll("iframe")].filter(f => !f.closest(unwanted) &&
        (f.closest(widget) || (f.hasAttribute("allowfullscreen") && (!hanimePage || scope !== document))))
        .sort((a, b) => area(b) - area(a))[0];
      if (frame?.contentWindow) {
        if (!slots.has(frame)) slots.set(frame, crypto.randomUUID());
        const slot = slots.get(frame);
        frame.contentWindow.postMessage(prefix + slot, "*");
        return {kind: "frame", slot};
      }
      if (hanimePage || (!document.querySelector(widget) && window === window.top && !records.some(r => r.body))) return {kind: "missing"};
    }
    if (stage === "checkAccess") return {kind: main ? "player" : "missing"};
    if (main?.mediaKeys || main?.webkitKeys) return {kind: "protected"};
    const direct = main && [main.currentSrc, ...[...main.querySelectorAll("source[src]")].filter(s =>
      !s.type || main.canPlayType(s.type)).map(s => s.src), main.src].map(mediaURL).find(Boolean);
    const observed = performance.getEntriesByType("resource").filter(e =>
      ["fetch", "xmlhttprequest", "video", "other"].includes(e.initiatorType) && !(e.responseStatus >= 400));
    const requestedOrigins = new Set(observed.map(e => mediaURL(e.name)).filter(Boolean).map(u => new URL(u).origin));
    const candidates = Array.isArray(records) ? records.slice(0, 48) : [];
    const known = new Set(candidates.flatMap(r => [r.url, r.requested]));
    for (const e of observed) {
      const url = mediaURL(e.name);
      if (url && !known.has(url) && /\.m3u8$/i.test(new URL(url).pathname)) {
        known.add(url);
        candidates.push({url, requested: url, typed: false, body: false});
      }
    }
    const manifest = pickManifest(candidates, direct, !!main);
    const chosen = direct && direct !== manifest?.requested && direct !== manifest?.url ? null : manifest;
    if (chosen?.protected) return {kind: "protected"};
    // Keep the actual GET entry point when the page followed a redirect to a per-session manifest.
    const entry = chosen && (chosen.body || chosen.typed) ? mediaURL(chosen.requested) : "";
    const url = entry || chosen?.url || direct;
    if (url) {
      const playlists = new Set();
      const origins = new Set([new URL(url).origin]);
      if (chosen) {
        playlists.add(url);
        playlists.add(chosen.url);
        origins.add(new URL(chosen.url).origin);
        const related = [chosen];
        for (const r of related) {
          for (const o of r.mediaOrigins || []) if (requestedOrigins.has(o)) origins.add(o);
          for (const child of r.children || []) {
            if (playlists.has(child)) continue;
            playlists.add(child);
            const item = candidates.find(c => c.url === child || c.requested === child);
            if (item && !related.includes(item)) {
              related.push(item);
              playlists.add(item.url);
            }
          }
        }
      }
      for (const e of observed) {
        const u = mediaURL(e.name);
        if (u && /\.(?:m3u8|m4s|mp4|ts|aac|vtt)$/i.test(new URL(u).pathname)) origins.add(new URL(u).origin);
      }
      return {kind: "media", url, page: location.href, userAgent: navigator.userAgent,
        policy: document.querySelector('meta[name="referrer"]')?.content || "strict-origin-when-cross-origin",
        cors: !!chosen || (main && main.crossOrigin !== null), origins: [...origins], playlists: [...playlists]};
    }
    if (main && stage !== "passive") {
      document.querySelectorAll("video,audio").forEach(mute);
      main.preload = "metadata";
      if (stage === "prepare") return {kind: "prime"};
      if (!prepared.has(main)) {
        prepared.add(main);
        if (main.networkState === HTMLMediaElement.NETWORK_EMPTY && (main.src || main.querySelector("source[src]"))) main.load();
        main.play().catch(() => {});
      }
    }
    return {kind: "missing"};
  }};
})();
