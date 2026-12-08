// Keep the document covered from its first paint. Only a verified page-only layout
// or the site's verification screen may be shown by the native view.
(() => {
  const sheet = new CSSStyleSheet();
  sheet.replaceSync([
    'html:not([data-jm-surface]) { opacity: 0 !important; }',
    'html[data-jm-surface="reader"] { --jm-presentation: pages; background: black !important; }',
    'html[data-jm-surface="reader"] body *:not([data-jm-part]) { display: none !important; }',
    'html[data-jm-surface="reader"] :is(body, [data-jm-part="layout"]) {' +
      'display: block !important; position: static !important; float: none !important;' +
      'width: 100% !important; max-width: none !important; height: auto !important; min-height: 0 !important;' +
      'margin: 0 !important; padding: 0 !important; border: 0 !important; overflow: visible !important;' +
      'transform: none !important; background: black !important; box-shadow: none !important;' +
      'font-size: 0 !important; line-height: 0 !important; text-align: center !important; }',
    'html[data-jm-surface="reader"] :is(body, [data-jm-part])::before,' +
      'html[data-jm-surface="reader"] :is(body, [data-jm-part])::after { content: none !important; }',
    'html[data-jm-surface="reader"] [data-jm-part="media"] {' +
      'width: 100% !important; max-width: 960px !important; height: auto !important;' +
      'position: static !important; margin: 0 auto !important; padding: 0 !important; vertical-align: top !important; }'
  ].join('\n'));
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];

  function initialize() {
    const handler = () => window.webkit?.messageHandlers.jmComic;
    const text = node => node?.textContent?.trim().replace(/\s+/g, " ") || "";
    const links = (selector, section) => {
      const result = new Map();
      for (const a of document.querySelectorAll(selector)) {
        const u = URL.parse(a.href, location.href);
        if (!u) continue;
        const parts = u.pathname.split("/").filter(Boolean);
        if (parts[0] === "jm" && location.hostname === "localhost") parts.shift();
        if (u.origin !== location.origin || parts[0] !== section || !/^\d+$/.test(parts[1])) continue;
        if (result.has(parts[1])) continue;
        const img = a.querySelector("img");
        const name = text(a.querySelector("h3, .title")) || img?.alt?.trim() || a.title || text(a);
        const src = img?.dataset.original || img?.dataset.src || img?.getAttribute("src");
        const imageURL = src && URL.parse(src, location.href);
        const cover = imageURL && /^https?:$/.test(imageURL.protocol) ? imageURL.href : null;
        result.set(parts[1], { url: u.href, name: name || parts[1], cover });
      }
      return [...result.values()];
    };
    let elements = [], dirty = true, timer = 0, previous, tracking = false, target = null;
    let parts = new Set();
    const mediaSelector = 'img[data-page], img[id^="album_photo"], img[data-original], canvas';
    function pages() {
      if (dirty) {
        const containers = new Set(), keep = new Set();
        const candidates = document.querySelectorAll('.scramble-page, img[id^="album_photo"][data-page], .owl-item .center');
        for (const item of candidates) {
          if (item.closest(".thewayhome, .owl-item.cloned")) continue;
          const page = item.closest(".scramble-page") || item.closest(".owl-item .center") || item;
          if (containers.has(page)) continue;
          const media = page.matches(mediaSelector) ? [page] : page.querySelectorAll(mediaSelector);
          if (!media.length) continue;
          containers.add(page);
          for (const image of media) {
            image.dataset.jmPart = "media";
            keep.add(image);
            for (let parent = image.parentElement; parent && parent !== document.body && !keep.has(parent); parent = parent.parentElement) {
              parent.dataset.jmPart = "layout";
              keep.add(parent);
            }
          }
        }
        for (const node of parts) if (!keep.has(node)) node.removeAttribute("data-jm-part");
        parts = keep;
        elements = [...containers];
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
      const root = document.scrollingElement;
      if (root.scrollTop > 0 && root.scrollTop + root.clientHeight >= root.scrollHeight - 1) {
        const last = list.at(-1).getBoundingClientRect();
        if (last.height > 24) return { page: list.length, fraction: Math.min(0.999, Math.max(0, -last.top / last.height)) };
      }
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
      const root = document.documentElement;
      // Inspect overlays with the site's own layout. Apply the final mode in the same
      // JavaScript turn, before the browser can paint. Scroll-only updates keep layout intact.
      if (dirty && root.dataset.jmSurface === "reader" &&
          document.querySelector('#challenge-stage, #challenge-running, #challenge-form, dialog[open], [role="dialog"], .fixed.inset-0, .modal.show, .modal.in')) {
        root.removeAttribute("data-jm-surface");
      }
      if (window.missavSiteAccess?.("jmcomic") === "gate") {
        root.dataset.jmSurface = "verification";
        return { kind: "verification", url };
      }
      if (root.dataset.jmSurface === "verification") root.removeAttribute("data-jm-surface");
      if (/\/photo\/\d+(?:\/|$)/.test(location.pathname)) {
        const list = pages();
        if (!list.length) { root.removeAttribute("data-jm-surface"); return { kind: "pending", url }; }
        root.dataset.jmSurface = "reader";
        if (getComputedStyle(root).getPropertyValue("--jm-presentation").trim() !== "pages") {
          root.removeAttribute("data-jm-surface");
          return { kind: "pending", url };
        }
        if (target && move(target.page, target.fraction)) {
          // Re-anchor when earlier lazy images gain their dimensions.
          if (target.until === undefined) target.until = performance.now() + 1400;
          if (performance.now() >= target.until) target = null;
          else schedule();
        }
        return { kind: "reader", url, count: list.length, position: position(list), tracking: tracking && !target };
      }
      root.removeAttribute("data-jm-surface");
      if (/\/album\/\d+(?:\/|$)/.test(location.pathname)) {
        const title = text(document.querySelector("#book-name"));
        let chapters = links(".episode a[href]", "photo");
        if (!chapters.length) chapters = links(".read-block a[href]", "photo").slice(0, 1)
          .map(chapter => ({ ...chapter, name: title || chapter.name }));
        if (title && chapters.length) return { kind: "album", url, title, chapters };
        return { kind: "pending", url };
      }
      const books = links('.thumb-overlay-albums a[href], a[href*="/album/"]:has(img)', "album");
      if (!books.length) {
        const empty = /(?:沒有|没有|未)(?:找到|搜到)|(?:沒有|没有)(?:搜尋|搜索)結果|no results/i.test(document.body.innerText);
        return { kind: empty ? "empty" : "pending", url };
      }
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
    new MutationObserver(() => {
      dirty = true;
      if (document.documentElement.dataset.jmSurface === "verification" && window.missavSiteAccess?.("jmcomic") !== "gate") {
        document.documentElement.removeAttribute("data-jm-surface");
      }
      schedule();
    })
      .observe(document.documentElement, { childList: true, subtree: true, attributes: true,
        attributeFilter: ["class", "style", "hidden", "open", "data-page", "data-original"] });
    document.addEventListener("click", event => {
      if (document.documentElement.dataset.jmSurface !== "reader") return;
      event.preventDefault();
      event.stopImmediatePropagation();
    }, true);
    new ResizeObserver(schedule).observe(document.documentElement);
    window.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("touchstart", releaseAnchor, { passive: true });
    window.addEventListener("wheel", releaseAnchor, { passive: true });
    window.addEventListener("pageshow", () => window.jmReader.refresh());
    window.addEventListener("pagehide", () => document.documentElement.removeAttribute("data-jm-surface"));
    schedule();
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initialize, { once: true });
  else initialize();
})();
