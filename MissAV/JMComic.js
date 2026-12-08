// Runs in WebKit's isolated client world. The site owns the images and their rendering.
(() => {
  const handler = () => window.webkit?.messageHandlers.jmComic;
  const text = node => node?.textContent?.trim().replace(/\s+/g, " ") || "";
  const links = (selector, section) => {
    const result = new Map();
    for (const a of document.querySelectorAll(selector)) {
      const u = new URL(a.href, location.href);
      const parts = u.pathname.split("/").filter(Boolean);
      if (parts[0] === "jm" && location.hostname === "localhost") parts.shift();
      if (u.origin !== location.origin || parts[0] !== section || !/^\d+$/.test(parts[1])) continue;
      if (result.has(parts[1])) continue;
      const img = a.querySelector("img");
      const name = text(a.querySelector("h3, .title")) || img?.alt?.trim() || a.title || text(a);
      const src = img?.dataset.original || img?.dataset.src || img?.getAttribute("src");
      const cover = src && /^https?:$/.test(new URL(src, location.href).protocol) ? new URL(src, location.href).href : null;
      result.set(parts[1], { url: u.href, name: name || parts[1], cover });
    }
    return [...result.values()];
  };
  let elements = [], dirty = true, timer = 0, previous, tracking = false, target = null;
  function pages() {
    if (dirty) {
      elements = [...document.querySelectorAll(".scramble-page:not(.thewayhome)")]
        .filter(el => !el.closest(".owl-item.cloned") &&
          el.querySelector('img[data-page], img[id^="album_photo"], img[data-original], canvas'));
      dirty = false;
    }
    return elements;
  }
  function move(page, fraction) {
    const el = pages()[page - 1];
    if (!el) return false;
    const rect = el.getBoundingClientRect();
    if (!rect.width) return false;
    // Bringing a placeholder into view also lets the site's lazy loader run.
    window.scrollBy(0, rect.top + rect.height * fraction);
    return rect.height > 24;
  }
  function position(list) {
    // The first visible page is the anchor; keep an offset within tall pages.
    let lo = 0, hi = list.length;
    while (lo < hi) {
      const mid = (lo + hi) >> 1;
      if (list[mid].getBoundingClientRect().bottom <= 1) lo = mid + 1;
      else hi = mid;
    }
    const rect = list[lo]?.getBoundingClientRect();
    if (!rect || rect.height <= 24 || rect.top >= window.innerHeight) return null;
    return { page: lo + 1, fraction: Math.min(0.999, Math.max(0, Math.round(-1000 * rect.top / rect.height) / 1000)) };
  }
  function snapshot() {
    const url = location.href;
    if (window.missavSiteAccess?.("jmcomic") === "gate") return { kind: "web", url };
    if (/\/photo\/\d+(?:\/|$)/.test(location.pathname)) {
      const list = pages();
      if (!list.length || new URL(url).searchParams.get("read_mode") === "read-by-page") return { kind: "web", url };
      if (target && move(target.page, target.fraction)) {
        // Re-anchor when earlier lazy images gain their dimensions.
        if (target.until === undefined) target.until = performance.now() + 1400;
        if (performance.now() >= target.until) target = null;
        else schedule();
      }
      return { kind: "reader", url, count: list.length, position: position(list), tracking: tracking && !target };
    }
    if (/\/album\/\d+(?:\/|$)/.test(location.pathname)) {
      const title = text(document.querySelector("#book-name"));
      let chapters = links(".episode a[href]", "photo");
      if (!chapters.length) chapters = links(".read-block a[href]", "photo").slice(0, 1);
      if (title && chapters.length) return { kind: "album", url, title, chapters };
      return { kind: "web", url };
    }
    const books = links('.thumb-overlay-albums a[href], a[href*="/album/"]:has(img)', "album");
    if (!books.length) return { kind: "web", url };
    const next = document.querySelector('a[rel~="next"], .pagination li.next a, .pagination .active + li a');
    return { kind: "listing", url, books, next: next?.href };
  }
  function publish() {
    timer = 0;
    if (!handler()) return;
    const value = JSON.stringify(snapshot());
    if (value !== previous) { previous = value; handler().postMessage(value); }
  }
  function schedule() { if (!timer) timer = setTimeout(publish, 140); }
  function releaseAnchor() { target = null; schedule(); }
  window.jmReader = {
    refresh() { previous = undefined; dirty = true; schedule(); },
    start(page, fraction) {
      tracking = true;
      if (page > 0) target = { page, fraction };
      schedule();
    },
    jump(page) { target = { page, fraction: 0 }; schedule(); }
  };
  new MutationObserver(() => { dirty = true; schedule(); })
    .observe(document.documentElement, { childList: true, subtree: true, attributes: true,
      attributeFilter: ["class", "hidden", "open", "data-page", "data-original"] });
  new ResizeObserver(schedule).observe(document.documentElement);
  window.addEventListener("scroll", schedule, { passive: true });
  window.addEventListener("touchstart", releaseAnchor, { passive: true });
  window.addEventListener("wheel", releaseAnchor, { passive: true });
  window.addEventListener("pageshow", () => window.jmReader.refresh());
  schedule();
})();
