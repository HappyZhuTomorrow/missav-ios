// The native resolver calls this in an isolated world for the selected film frame.
(() => {
  const widget = ".plyr, .video-js, #player, [data-player], .jwplayer";
  const unwanted = 'a[href], .thumbnail, [class*="preview"], [class*="trailer"], .advertisement';
  const prepared = new WeakSet();
  const mutedForPreparation = new WeakMap();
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

  window.missavFilm = { inspect(records, stage, site, resumeTime) {
    const access = window.missavSiteAccess(site);
    if (access === "gate") return {kind: "gate"};

    const hanimePage = site === "hanime1" && window === window.top;
    const scope = hanimePage ? document.querySelector("#player-div-wrapper") || document : document;
    const videoSelector = hanimePage && scope === document ? "video#player, #player video" : "video";
    const videos = [...scope.querySelectorAll(videoSelector)].filter(v => !v.closest(unwanted));
    const handoff = stage === "handoff";
    const widgetVideos = videos.filter(v => v.closest(widget));
    const playing = (handoff || stage === "resumeWeb") && (widgetVideos.length ? widgetVideos : videos)
      .find(v => !v.paused && !v.ended && v.readyState >= HTMLMediaElement.HAVE_CURRENT_DATA);
    const main = (hanimePage && videos.find(v => v.id === "player")) ||
      playing || widgetVideos[0] || videos.sort((a, b) => area(b) - area(a))[0];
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
      if (stage === "diagnostics") return {kind: "missing"};
      if (stage !== "checkAccess" && (hanimePage || (!document.querySelector(widget) && window === window.top && !records.some(r => r.body)))) return {kind: "missing"};
    }
    if (stage === "diagnostics") return {kind: "diagnostics"};
    if (stage === "checkAccess" || stage === "resumeWeb") {
      if (main && mutedForPreparation.has(main)) {
        main.muted = mutedForPreparation.get(main);
        mutedForPreparation.delete(main);
        prepared.delete(main);
      }
      if (stage === "checkAccess") return {kind: main ? "player" : access === "content" ? "sitePage" : "missing"};
      if (!main || main.readyState < HTMLMediaElement.HAVE_METADATA ||
          !Number.isFinite(resumeTime) || resumeTime < 0) return {kind: "waiting"};
      const ranges = main.seekable;
      for (let i = 0; i < ranges.length; i++) {
        if (resumeTime >= ranges.start(i) && resumeTime <= ranges.end(i)) {
          main.currentTime = resumeTime;
          return {kind: "seekRequested"};
        }
      }
      return {kind: "waiting"};
    }
    if (main?.mediaKeys || main?.webkitKeys) return {kind: "protected"};
    if (handoff && main && (main.error || !main.played.length)) {
      const activeURL = mediaURL(main.currentSrc || main.src);
      const response = activeURL && performance.getEntriesByName(activeURL, "resource").at(-1);
      if (response?.responseStatus >= 400) return {kind: "webHTTPError", status: response.responseStatus};
    }
    if (handoff && !main) return {kind: "waitingForPlay"};
    const waiting = handoff && (!main.played.length || main.readyState < HTMLMediaElement.HAVE_CURRENT_DATA)
      ? (!main.paused || main.networkState === HTMLMediaElement.NETWORK_LOADING ? "buffering" : "waitingForPlay") : "";
    // During handoff, declarations can still name an old source after the site switched players.
    const direct = handoff && main.currentSrc ? mediaURL(main.currentSrc) :
      main && [main.currentSrc, ...[...main.querySelectorAll("source[src]")].filter(s =>
        !s.type || main.canPlayType(s.type)).map(s => s.src), main.src].map(mediaURL).find(Boolean);
    const observed = performance.getEntriesByType("resource").filter(e =>
      ["fetch", "xmlhttprequest", "video", "other"].includes(e.initiatorType) && !(e.responseStatus >= 400));
    const requestedOrigins = new Set(observed.map(e => mediaURL(e.name)).filter(Boolean).map(u => new URL(u).origin));
    const rejected = new Set(records.filter(r => r.rejected).map(r => r.url));
    const candidates = records.filter(r => !r.rejected && !rejected.has(r.url) && !rejected.has(r.requested)).slice(0, 48);
    const known = new Set([...rejected, ...candidates.flatMap(r => [r.url, r.requested])]);
    for (const e of observed) {
      const url = mediaURL(e.name);
      if (url && !known.has(url) && /\.m3u8$/i.test(new URL(url).pathname)) {
        known.add(url);
        candidates.push({url, requested: url, typed: false, body: false});
      }
    }
    const manifest = pickManifest(candidates, direct, !!main);
    if (rejected.has(direct) || (main && !direct && !candidates.length && rejected.size)) {
      const statuses = new Set(records.filter(r => r.rejected && (!direct || r.url === direct)).map(r => r.status));
      const status = statuses.size === 1 ? [...statuses][0] : 0;
      return {kind: "unavailablePlaylist", status};
    }
    if (handoff && main?.error) return {kind: "webError", code: main.error.code};
    if (waiting && !direct) return {kind: waiting};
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
        waiting, paused: handoff && !waiting ? main.paused : null,
        elapsed: handoff && Number.isFinite(main.currentTime) ? main.currentTime : 0,
        policy: document.querySelector('meta[name="referrer"]')?.content || "strict-origin-when-cross-origin",
        cors: !!chosen || (main && main.crossOrigin !== null), origins: [...origins], playlists: [...playlists]};
    }
    if (handoff) return {kind: "webOnly"};
    if (main && stage !== "passive") {
      if (!mutedForPreparation.has(main)) mutedForPreparation.set(main, main.muted);
      main.muted = true;
      main.playsInline = true;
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
