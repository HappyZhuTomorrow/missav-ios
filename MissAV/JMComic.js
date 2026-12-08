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
      'position: static !important; margin: 0 auto !important; padding: 0 !important; vertical-align: top !important; }',
    `html[data-jm-surface="reader"] body [data-jm-waiting] {
      display: block !important; height: var(--jm-slot, min(125vw, 80svh)) !important;
      overflow: hidden !important; opacity: 0 !important; }
    html[data-jm-surface="reader"] body [data-jm-part="placeholder"] {
      box-sizing: border-box !important; display: grid !important; place-content: center; justify-items: center;
      gap: 10px; width: min(100%, 960px) !important; height: var(--jm-slot, min(125vw, 80svh)) !important;
      margin: 0 auto calc(0px - var(--jm-slot, min(125vw, 80svh))) !important; padding: 0 !important;
      background: #17171b !important; color: #c8c5ca; border: 0; position: relative; z-index: 1;
      font: 14px system-ui; pointer-events: none; content-visibility: auto; }
    html[data-jm-surface="reader"] body [data-jm-part="placeholder"]:disabled::before {
      content: "" !important; width: 24px; height: 24px; border: 2px solid #57545a;
      border-top-color: #ff94c4; border-radius: 50%; animation: jm-spin .85s linear infinite; }
    html[data-jm-surface="reader"] body [data-jm-part="placeholder"]:enabled { pointer-events: auto; }
    @keyframes jm-spin { to { transform: rotate(1turn); } }
    @media (prefers-reduced-motion: reduce) {
      html[data-jm-surface="reader"] body [data-jm-part="placeholder"]:disabled::before { animation: none; }
    }`
  ].join('\n'));
  document.adoptedStyleSheets = [...document.adoptedStyleSheets, sheet];

  function initialize() {
    const handler = () => window.webkit?.messageHandlers.jmComic;
    const text = node => node?.textContent?.trim().replace(/\s+/g, " ") || "";
    const visible = node => node.getClientRects().length && getComputedStyle(node).visibility === "visible";
    const ageDialogs = 'dialog[open], [role="dialog"], .modal.show, .modal.in, #chk_cover, #ageModal, .fixed.inset-0';
    const enterLabel = /^(?:確定|确定|確認|确认)[進进]入[!！]?$/;
    let followUp = null;
    const cloudflareCheck = () =>
      [...document.querySelectorAll("#challenge-stage, #challenge-running, #challenge-form")].some(visible) ||
      /^(just a moment|请稍候|請稍候)|attention required.*cloudflare/i.test(document.title) ||
      [...document.querySelectorAll('dialog[open] iframe[src], [role="dialog"] iframe[src]')].some(frame =>
        visible(frame) && URL.parse(frame.src)?.hostname === "challenges.cloudflare.com");
    function ageConfirmation() {
      const choices = 'button, a, input[type="submit"], input[type="button"], [role="button"], .btn, #chk_btn';
      for (const el of document.querySelectorAll(choices)) {
        const label = (el.value || text(el)).replace(/\s+/g, "");
        if (!label || label.length > 45) continue;
        if (/^(?:我(?:保[證证]|確認|确认)?我?)?(?:已(?:年)?[滿满]|已達|已达|年[滿满])18[歲岁]/.test(label) && visible(el)) return el;
        const dialog = el.closest(ageDialogs);
        if (dialog && enterLabel.test(label) && visible(el) &&
            (/(?:18\s*[歲岁]|成年)/.test(text(dialog)) || (followUp && performance.now() <= followUp.deadline))) return el;
      }
      return null;
    }
    const albumID = location.pathname.match(/\/album\/(\d+)(?:\/|$)/)?.[1];
    const commentPages = new Map();
    let commentPage = 0, commentState = "idle", moreComments = true;
    function commentsIn(root) {
      const rows = [];
      for (const node of root.querySelectorAll(".timeline[data-cid]")) {
        const own = selector => [...node.querySelectorAll(selector)].find(el => el.closest(".timeline[data-cid]") === node);
        const body = text(own(".timeline-content"));
        const id = node.dataset.cid?.replace(/[{}]/g, "");
        if (id && body) rows.push({ id, body, author: text(own(".timeline-username")), date: text(own(".timeline-date")) });
      }
      return rows;
    }
    async function loadComments() {
      if (!albumID || commentState === "loading" || !moreComments) return;
      commentState = "loading";
      schedule();
      try {
        const page = commentPage + 1;
        const url = location.pathname.replace(/\/album\/\d+(?:\/.*)?$/, "/ajax/album_pagination");
        const response = await fetch(url, { method: "POST", credentials: "same-origin",
          body: new URLSearchParams({ video_id: albumID, page, series: 1, with_ad_wcm: 1 }) });
        if (!response.ok) throw new Error();
        const result = await response.json();
        if ([false, 0, "0", "error"].includes(result.status)) throw new Error();
        const fragment = result.code ?? result.message;
        if (typeof fragment !== "string" && !Array.isArray(fragment)) throw new Error();
        const template = document.createElement("template");
        template.innerHTML = Array.isArray(fragment) ? fragment.join("") : fragment;
        const rows = commentsIn(template.content);
        const before = commentPages.size;
        for (const row of rows) commentPages.set(row.id, row);
        moreComments = commentPages.size > before &&
          (result.has_more === undefined || [true, 1, "1"].includes(result.has_more));
        commentPage = page;
        commentState = "ready";
      } catch { commentState = "error"; }
      schedule();
    }
    function albumPoster() {
      const sources = [document.querySelector('meta[property="og:image"]')?.content];
      for (const img of document.images) sources.push(img.dataset.original, img.dataset.src, img.currentSrc, img.getAttribute("src"));
      let albumDirectory;
      for (const raw of sources) {
        const url = raw && URL.parse(raw, location.href);
        if (!url || !/^https?:$/.test(url.protocol)) continue;
        const match = url.pathname.match(/\/media\/albums\/(\d+)(_3x4)?\.(?:jpe?g|webp|png)$/i);
        if (!match) continue;
        if (match[1] === albumID && match[2]) return url.href;
        if (!albumDirectory || match[1] === albumID) albumDirectory = new URL(".", url);
      }
      return albumDirectory ? new URL(albumID + "_3x4.jpg", albumDirectory).href : null;
    }
    function albumDetails() {
      const values = selector => [...new Set([...document.querySelectorAll(selector)].map(text).filter(Boolean))];
      const desc = document.querySelector('.intro-collapse-content, #intro-block [itemprop="description"], [itemprop="description"]') ||
        [...document.querySelectorAll("h2, #intro-block .p-t-5")].find(el => /^(?:敘述|叙述|簡介|简介)\s*[:：]/.test(text(el)));
      const comments = new Map(commentsIn(document).map(row => [row.id, row]));
      for (const [id, row] of commentPages) comments.set(id, row);
      return {
        cover: albumPoster(),
        authors: values('[data-type="author"] a'), tags: values('[data-type="tags"] a'),
        synopsis: text(desc).replace(/^(?:敘述|叙述|簡介|简介)\s*[:：]\s*/, ""),
        comments: [...comments.values()], commentState, moreComments
      };
    }
    const randomLabel = /^(?:隨便看|随便看|隨機(?:漫畫|作品)?|随机(?:漫画|作品)?)$/;
    function randomEntry(a) {
      return [a.title, a.getAttribute("aria-label"), a.querySelector("img")?.alt, text(a)]
        .some(label => randomLabel.test(label?.trim()));
    }
    const links = (selector, section) => {
      const result = new Map();
      for (const a of document.querySelectorAll(selector)) {
        const u = URL.parse(a.href, location.href);
        if (!u) continue;
        const parts = u.pathname.split("/").filter(Boolean);
        if (parts[0] === "jm" && location.hostname === "localhost") parts.shift();
        if (u.origin !== location.origin || parts[0] !== section || !/^\d+$/.test(parts[1])) continue;
        const img = a.querySelector("img");
        const name = text(a.querySelector("h3, .title")) || img?.alt?.trim() || a.title || text(a) ||
          text(a.closest(".thumb-overlay-albums")?.querySelector(".title, .video-title"));
        const src = img?.dataset.original || img?.dataset.src || img?.getAttribute("src");
        const imageURL = src && URL.parse(src, location.href);
        const cover = imageURL && /^https?:$/.test(imageURL.protocol) ? imageURL.href : null;
        if (section === "album" && (!name || randomEntry(a) || !img)) continue;
        if (result.has(parts[1])) {
          const earlier = result.get(parts[1]);
          if (!earlier.cover && cover) earlier.cover = cover;
          continue;
        }
        const link = { url: u.href, name: name || parts[1], cover };
        if (section === "album") link.listedCover = true;
        if (section === "photo") {
          const order = a.closest("[data-index]")?.dataset.index;
          if (order && /^\d+(?:\.\d+)?$/.test(order)) link.index = Number(order);
        }
        result.set(parts[1], link);
      }
      return [...result.values()];
    };
    function listingNavigation() {
      const current = new URL(location.href);
      const number = s => /^\d+$/.test(s) && Number.isSafeInteger(+s) && +s > 0 ? +s : null;
      const pageKey = "page";
      const orderKeys = ["o", "sort", "order", "order_by"];
      const sortKeys = [...orderKeys, "t"];
      const address = (raw, keys) => {
        if (!raw || raw === "#") return null;
        const target = URL.parse(raw, current);
        if (!target || target.origin !== current.origin || target.pathname.replace(/\/$/, "") !== current.pathname.replace(/\/$/, "")) return null;
        for (const [key, value] of target.searchParams) {
          if (!keys.includes(key) && current.searchParams.get(key) !== value) return null;
        }
        for (const [key, value] of current.searchParams) {
          if (!keys.includes(key) && !target.searchParams.has(key)) target.searchParams.append(key, value);
        }
        target.hash = "";
        return target;
      };
      const currentPage = number(current.searchParams.get(pageKey)) || 1;
      const pages = [...document.querySelectorAll('.pagination a[href], .page-item a[href], .pageination a[href], a[rel~="next"], link[rel~="next"], [rel~="last"][href]')]
        .map(a => ({ a, url: address(a.getAttribute("href"), [pageKey]) })).filter(p => p.url);
      const next = pages.find(p => number(p.url.searchParams.get(pageKey)) === currentPage + 1);
      const last = pages.find(p => p.a.relList.contains("last") || /末[頁页]|尾[頁页]|最後一?[頁页]|最后一?[頁页]|last/i.test(p.a.title || text(p.a)));
      const field = document.querySelector('.pagination input[name="page"], form input[name="page"]');
      const groups = { order: new Map(), time: new Map() };
      const selected = { order: null, time: null };
      const score = { order: 0, time: 0 };
      for (const item of document.querySelectorAll('a[href], select option')) {
        const select = item.closest("select");
        const parent = item.closest('.dropdown-menu, .sort, .sorting, .sort-by, [class*="order-by"]');
        const raw = select ? item.value : item.getAttribute("href");
        const selectKey = select?.name;
        const name = text(item) || item.title;
        if (!name || name.length > 40) continue;
        const timeLabel = /^(?:[時时][間间]|本月|本[週周]|[這这][週周]|今天|本日|全部|所有[時时][間间])/.test(name);
        let source;
        if (select && sortKeys.includes(selectKey) && /^[\w-]*$/.test(raw)) {
          source = new URL(current);
          if (raw) source.searchParams.set(selectKey, raw);
          else source.searchParams.delete(selectKey);
        } else {
          if (!raw || (!/[?&](?:o|sort|order|order_by|t)=/.test(raw) &&
              !(parent && (timeLabel || /默认|默認|最新/.test(name)) &&
                parent.querySelector('a[href*="t="], a[href*="o="], a[href*="sort="]')))) continue;
          source = address(raw, [...sortKeys, pageKey]);
        }
        if (!source) continue;
        const isTime = selectKey ? selectKey === "t" : timeLabel ||
          (source.searchParams.has("t") && !orderKeys.some(k => source.searchParams.has(k)) && !/最多|最新|排序/.test(name));
        const group = isTime ? "time" : "order";
        const keys = isTime ? ["t"] : orderKeys;
        const target = new URL(current);
        target.hash = "";
        target.searchParams.delete(pageKey);
        for (const key of keys) {
          const value = source.searchParams.get(key);
          if (value) target.searchParams.set(key, value);
          else target.searchParams.delete(key);
        }
        for (const key of isTime ? orderKeys : ["t"]) {
          if (!target.searchParams.has(key) && source.searchParams.has(key)) {
            target.searchParams.set(key, source.searchParams.get(key));
          }
        }
        if (!groups[group].has(target.href)) groups[group].set(target.href, { name, url: target.href });
        const marked = item.matches('.active, [aria-current="true"], [aria-current="page"], option:checked') ||
          item.parentElement?.matches("li.active");
        const matches = keys.every(key => (target.searchParams.get(key) || "") === (current.searchParams.get(key) || ""));
        const explicit = keys.some(key => current.searchParams.get(key));
        const strength = matches && explicit ? 4 : marked ? 3 : matches ? 2 :
          isTime && !explicit && /全部/.test(name) ? 1 : 0;
        if (strength > score[group]) {
          selected[group] = groups[group].get(target.href).name;
          score[group] = strength;
        }
      }
      return { next: next?.url.href, controls: { sorts: [...groups.order.values()], selectedSort: selected.order,
        periods: [...groups.time.values()], selectedPeriod: selected.time, currentPage,
        lastPage: number(last?.url.searchParams.get(pageKey)) || number(field?.max),
        pageURL: pages.some(p => number(p.url.searchParams.get(pageKey))) || field ? current.href : null } };
    }
    function chapterNumber(name) {
      const match = name.normalize("NFKC").match(/^(?:第\s*([\d.零〇一二两兩三四五六七八九十百千]+)\s*[話话章回集卷]|(?:ch(?:apter)?\.?\s*)?(\d+(?:\.\d+)?)(?=\s|[.、:：-]|$))/i);
      if (!match) return null;
      const value = (match[1] || match[2]).replace(/[〇]/g, "零").replace(/[两兩]/g, "二");
      if (Number.isFinite(Number(value))) return Number(value);
      const digits = "零一二三四五六七八九";
      if (![...value].some(c => "十百千".includes(c))) {
        const numbers = [...value].map(c => digits.indexOf(c));
        return numbers.every(n => n >= 0) ? Number(numbers.join("")) : null;
      }
      let total = 0, digit = 0;
      for (const c of value) {
        const unit = { 十: 10, 百: 100, 千: 1000 }[c];
        if (unit) { total += (digit || 1) * unit; digit = 0; }
        else if (digits.includes(c)) digit = digits.indexOf(c);
        else return null;
      }
      return total + digit;
    }
    function chapterList() {
      const chapters = links(".episode a[href]", "photo");
      const titled = chapters.map(ch => {
        const id = new URL(ch.url).pathname.match(/\/photo\/(\d+)/)?.[1];
        return ch.name === id ? null : chapterNumber(ch.name);
      });
      const order = titled.every(n => n !== null) ? titled :
        chapters.every(ch => ch.index !== undefined) ? chapters.map(ch => ch.index) : titled;
      if (order.every(n => n !== null)) {
        return chapters.map((chapter, i) => ({ chapter, n: order[i] }))
          .sort((a, b) => a.n - b.n).map(item => item.chapter);
      }
      const known = order.filter(n => n !== null);
      return known.length > 1 && known[0] > known.at(-1) ? chapters.reverse() : chapters;
    }
    let elements = [], dirty = true, timer = 0, previous, tracking = false, target = null;
    let parts = new Set();
    const pageMedia = new Map();
    const placeholders = new Map();
    const warmed = new Map();
    const decoded = new WeakMap();
    const painted = new WeakMap();
    const lookAhead = 3;
    let priorityPage = null;
    let sampleContext;
    const mediaSelector = 'img[data-page], img[id^="album_photo"], img[data-original], img[data-src], img[loading="lazy"], canvas';

    function showPlaceholder(page, failed = false) {
      let indicator = placeholders.get(page);
      if (!indicator) {
        indicator = document.createElement("button");
        indicator.type = "button";
        indicator.hidden = true; // Only the reader stylesheet shows this element.
        indicator.dataset.jmPart = "placeholder";
        const image = pageMedia.get(page).find(node => Number(node.getAttribute("width")) > 0 &&
          Number(node.getAttribute("height")) > 0);
        if (image) {
          const ratio = Number(image.getAttribute("height")) / Number(image.getAttribute("width"));
          if (Number.isFinite(ratio) && ratio > 0.1 && ratio < 20) {
            const height = `min(${ratio * 100}vw, ${ratio * 960}px)`;
            page.style.setProperty("--jm-slot", height);
            indicator.style.setProperty("--jm-slot", height);
          }
        }
        page.setAttribute("data-jm-waiting", "");
        page.before(indicator);
        placeholders.set(page, indicator);
      }
      const label = failed ? "图片加载失败，轻点重试" : "正在加载图片";
      if (indicator.textContent !== label) {
        indicator.disabled = !failed;
        indicator.textContent = label;
      }
    }

    function clearPlaceholder(page) {
      placeholders.get(page)?.remove();
      placeholders.delete(page);
      page.removeAttribute("data-jm-waiting");
    }

    function imageSource(img) {
      const raw = img.dataset.original || img.dataset.src || img.currentSrc || img.getAttribute("src");
      return raw && URL.parse(raw, document.baseURI)?.href;
    }

    function prepareImage(img, source, priority) {
      if (img.loading === "lazy") img.loading = "eager";
      if (!source) return;
      if (img.currentSrc === source || img.src === source) {
        if (priority === "high") img.fetchPriority = "high";
        return;
      }
      // Warm the same image request. Let the site's lazy loader display or paint it.
      if (!/^https?:/.test(source)) return;
      let probe = warmed.get(source);
      if (!probe) {
        probe = new Image();
        if (img.crossOrigin !== null) probe.crossOrigin = img.crossOrigin;
        probe.referrerPolicy = img.referrerPolicy;
        probe.fetchPriority = priority;
        probe.onload = probe.onerror = schedule;
        warmed.set(source, probe);
        probe.src = source;
        // jQuery lazyload uses "appear" to run the site's own load and canvas callbacks.
        img.dispatchEvent(new Event("appear"));
      } else if (priority === "high") probe.fetchPriority = "high";
    }

    function imageState(img, source) {
      const displayed = img.currentSrc;
      const alternate = (img.src === source && !!(img.srcset || img.closest("picture"))) ||
        (/^(blob:|data:image\/)/i.test(displayed) && img.naturalWidth >= 32 && img.naturalHeight >= 32);
      if (!displayed || !img.complete || (displayed !== source && !alternate)) {
        const probe = warmed.get(source);
        return probe?.complete && !probe.naturalWidth ? "failed" : "loading";
      }
      if (!img.naturalWidth) return "failed";
      if (img.naturalWidth < 2 || img.naturalHeight < 2) return "loading";
      let state = decoded.get(img);
      if (state?.source !== displayed) {
        state = { source: displayed, status: "loading" };
        decoded.set(img, state);
        img.decode().then(() => { state.status = "ready"; }, () => { state.status = "failed"; }).finally(schedule);
      }
      return state.status;
    }

    // A canvas can be inserted before the site draws the reconstructed page.
    function canvasReady(canvas) {
      if (!canvas.width || !canvas.height || !canvas.getClientRects().length) return false;
      const size = canvas.width + "x" + canvas.height;
      if (painted.get(canvas) === size) return true;
      if (!sampleContext) {
        const sample = document.createElement("canvas");
        sample.width = sample.height = 1;
        sampleContext = sample.getContext("2d", { willReadFrequently: true });
      }
      try {
        sampleContext.canvas.width = 1; // Also resets origin cleanliness between pages.
        sampleContext.drawImage(canvas, 0, 0, 1, 1);
        if (!sampleContext.getImageData(0, 0, 1, 1).data[3]) return false;
      } catch (error) {
        // Drawing cross-origin pixels taints the sample and also proves that it was painted.
        if (error.name !== "SecurityError") return false;
      }
      painted.set(canvas, size);
      return true;
    }

    function releasePreloads(keep) {
      for (const [source, probe] of warmed) {
        if (keep.has(source)) continue;
        probe.onload = probe.onerror = null;
        if (!probe.complete) probe.removeAttribute("src");
        warmed.delete(source);
      }
    }

    function preparePages(first, includeVisible = false) {
      const keep = new Set();
      let last = first;
      while (includeVisible && last < elements.length && elements[last].getBoundingClientRect().top < window.innerHeight) last++;
      for (let i = first - 1; i < Math.min(last + lookAhead, elements.length); i++) {
        const page = elements[i];
        const media = pageMedia.get(page);
        if (!media) break;
        const images = media.filter(node => node instanceof HTMLImageElement);
        const canvases = media.filter(node => node instanceof HTMLCanvasElement && node.getClientRects().length);
        const states = images.map(img => {
          const src = imageSource(img);
          keep.add(src);
          prepareImage(img, src, i === first - 1 ? "high" : "low");
          return imageState(img, src);
        });
        const ready = canvases.length ? canvases.every(canvasReady) :
          images.some((img, index) => states[index] === "ready" && img.getClientRects().length);
        const failed = !ready && states.includes("failed");
        if (ready) {
          if (placeholders.has(page)) clearPlaceholder(page);
        } else {
          showPlaceholder(page, failed);
          if (canvases.length && !failed) {
            // A canvas paint emits no DOM event. Only poll while the page is on screen.
            const rect = page.getBoundingClientRect();
            if (rect.bottom > 0 && rect.top < window.innerHeight) schedule();
          }
        }
        if (page === priorityPage) {
          if (!ready && !failed) break;
          priorityPage = null;
        }
      }
      releasePreloads(keep);
    }

    function pages() {
      if (dirty) {
        const containers = new Set(), keep = new Set();
        const candidates = document.querySelectorAll('.scramble-page, img[id^="album_photo"][data-page], .owl-item .center');
        for (const item of candidates) {
          if (item.closest(".thewayhome, .owl-item.cloned")) continue;
          const page = item.closest(".scramble-page") || item.closest(".owl-item .center") || item;
          if (containers.has(page)) continue;
          const media = page.matches(mediaSelector) ? [page] : [...page.querySelectorAll(mediaSelector)];
          if (!media.length) continue;
          containers.add(page);
          const isNew = !pageMedia.has(page);
          pageMedia.set(page, media);
          if (isNew) showPlaceholder(page);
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
        for (const page of pageMedia.keys()) {
          if (containers.has(page)) continue;
          clearPlaceholder(page);
          pageMedia.delete(page);
        }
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
    function firstVisibleIndex(list) {
      let lo = 0, hi = list.length;
      while (lo < hi) {
        const mid = (lo + hi) >> 1;
        if (list[mid].getBoundingClientRect().bottom <= 1) lo = mid + 1;
        else hi = mid;
      }
      return Math.min(lo, list.length - 1);
    }
    function position(list) {
      // The first visible page is the anchor; keep an offset within tall pages.
      const root = document.scrollingElement;
      if (root.scrollTop + root.clientHeight >= root.scrollHeight - 1) {
        const last = list.at(-1).getBoundingClientRect();
        if (last.height > 24) return { page: list.length, fraction: Math.min(0.999, Math.max(0, -last.top / last.height)) };
      }
      const index = firstVisibleIndex(list);
      const rect = list[index]?.getBoundingClientRect();
      if (!rect || rect.height <= 24 || rect.top >= window.innerHeight) return null;
      return { page: index + 1, fraction: Math.min(0.999, Math.max(0, Math.round(-1000 * rect.top / rect.height) / 1000)) };
    }
    function snapshot() {
      const url = location.href;
      const root = document.documentElement;
      // Inspect overlays with the site's own layout. Apply the final mode in the same
      // JavaScript turn, before the browser can paint. Scroll-only updates keep layout intact.
      if (dirty && root.dataset.jmSurface === "reader" &&
          document.querySelector('#challenge-stage, #challenge-running, #challenge-form, ' + ageDialogs)) {
        root.removeAttribute("data-jm-surface");
      }
      if ((dirty || root.dataset.jmSurface !== "reader") && cloudflareCheck()) {
        followUp = null;
        root.dataset.jmSurface = "verification";
        return { kind: "verification", url };
      }
      if ((dirty || root.dataset.jmSurface !== "reader") && ageConfirmation()) {
        root.removeAttribute("data-jm-surface");
        return { kind: "age", url };
      }
      if ((dirty || root.dataset.jmSurface !== "reader") &&
          [...document.querySelectorAll(ageDialogs)].some(d => visible(d) && /(?:已[滿满]|未[滿满]|年[滿满]|年龄验证|年齡驗證)\s*(?:18|$)/.test(text(d)))) {
        root.removeAttribute("data-jm-surface");
        return { kind: "pending", url };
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
        preparePages(target?.page ?? firstVisibleIndex(list) + 1, !target);
        if (target && move(target.page, target.fraction)) {
          // Re-anchor when earlier lazy images gain their dimensions.
          if (target.until === undefined) target.until = performance.now() + 1400;
          if (performance.now() >= target.until && (!priorityPage || performance.now() >= target.until + 10000)) target = null;
          else schedule();
        }
        return { kind: "reader", url, count: list.length, position: position(list), tracking: tracking && !target };
      }
      root.removeAttribute("data-jm-surface");
      if (/\/album\/\d+(?:\/|$)/.test(location.pathname)) {
        const title = text(document.querySelector("#book-name"));
        let chapters = chapterList();
        if (!chapters.length) chapters = links(".read-block a[href]", "photo").slice(0, 1)
          .map(chapter => ({ ...chapter, name: title || chapter.name }));
        if (title && chapters.length) return { kind: "album", url, title, chapters, details: albumDetails() };
        return { kind: "pending", url };
      }
      const books = links('.thumb-overlay-albums a[href], a[href*="/album/"]:has(img)', "album");
      const random = [...document.querySelectorAll("a[href]")].find(a => randomEntry(a) &&
        a.origin === location.origin && /\/(?:album\/\d+|random)(?:\/|$)/.test(a.pathname));
      const navigation = listingNavigation();
      if (!books.length && !random) {
        const empty = /(?:沒有|没有|未)(?:找到|搜到)|(?:沒有|没有)(?:搜尋|搜索)結果|no results/i.test(document.body.innerText);
        return { kind: empty ? "empty" : "pending", url, ...navigation };
      }
      return { kind: "listing", url, books, random: random?.href, ...navigation };
    }
    function publish() {
      timer = 0;
      if (!handler()) return;
      const value = JSON.stringify(snapshot());
      if (value !== previous) { previous = value; handler().postMessage(value); }
    }
    function schedule() { if (!timer) timer = setTimeout(publish, 140); }
    function releaseAnchor() { target = null; priorityPage = null; schedule(); }
    window.jmReader = {
      refresh() { previous = undefined; dirty = true; schedule(); },
      confirmAge() {
        if (cloudflareCheck()) return false;
        const control = ageConfirmation();
        if (!control) return false;
        followUp = { label: (control.value || text(control)).trim(), deadline: performance.now() + 4500 };
        control.click();
        schedule();
        return true;
      },
      loadComments,
      start(page, fraction) {
        tracking = true;
        if (page > 0) {
          target = { page, fraction };
          priorityPage = pages()[page - 1];
        }
        schedule();
      },
      jump(page) {
        if (!Number.isInteger(page) || page < 1 || page > pages().length) return;
        target = { page, fraction: 0 };
        priorityPage = pages()[page - 1];
        preparePages(page);
        move(page, 0);
        schedule();
      }
    };
    new MutationObserver(() => {
      dirty = true;
      if (followUp) {
        if (cloudflareCheck() || performance.now() > followUp.deadline) followUp = null;
        else {
          const next = ageConfirmation();
          if (next && !enterLabel.test(followUp.label) && enterLabel.test((next.value || text(next)).trim())) {
            followUp = null;
            next.click();
          }
        }
      }
      if (document.documentElement.dataset.jmSurface === "verification" && !cloudflareCheck()) {
        document.documentElement.removeAttribute("data-jm-surface");
      }
      schedule();
    })
      .observe(document.documentElement, { childList: true, subtree: true, attributes: true,
        attributeFilter: ["class", "style", "hidden", "open", "data-page", "data-original", "data-src", "src", "srcset", "width", "height"] });
    document.addEventListener("load", schedule, true);
    document.addEventListener("error", schedule, true);
    let tapStart = null;
    document.addEventListener("pointerdown", event => {
      tapStart = event.isPrimary ? { x: event.clientX, y: event.clientY, time: performance.now() } : null;
    }, { passive: true });
    document.addEventListener("pointermove", event => {
      if (tapStart && Math.hypot(event.clientX - tapStart.x, event.clientY - tapStart.y) > 10) tapStart = null;
    }, { passive: true });
    document.addEventListener("pointercancel", () => { tapStart = null; });
    document.addEventListener("click", event => {
      if (document.documentElement.dataset.jmSurface !== "reader") return;
      event.preventDefault();
      event.stopImmediatePropagation();
      const indicator = event.target.closest?.('[data-jm-part="placeholder"]:enabled');
      if (indicator) {
        const page = indicator.nextElementSibling;
        for (const img of pageMedia.get(page) ?? []) {
          if (!(img instanceof HTMLImageElement)) continue;
          const source = imageSource(img);
          warmed.delete(source);
          decoded.delete(img);
          if (source && (img.src === source || img.currentSrc === source)) img.src = source;
          else img.dispatchEvent(new Event("appear"));
        }
        tapStart = null;
        schedule();
        return;
      }
      const tap = tapStart;
      tapStart = null;
      if (!tap || performance.now() - tap.time > 600) return;
      const view = window.visualViewport;
      const x = (event.clientX - (view?.offsetLeft || 0)) / (view?.width || window.innerWidth);
      const y = (event.clientY - (view?.offsetTop || 0)) / (view?.height || window.innerHeight);
      if (x >= 0.25 && x <= 0.75 && y >= 0.25 && y <= 0.75) {
        handler()?.postMessage(JSON.stringify({ kind: "readerTap", url: location.href }));
      }
    }, true);
    new ResizeObserver(schedule).observe(document.documentElement);
    window.addEventListener("scroll", schedule, { passive: true });
    window.addEventListener("touchstart", releaseAnchor, { passive: true });
    window.addEventListener("wheel", releaseAnchor, { passive: true });
    window.addEventListener("pageshow", () => window.jmReader.refresh());
    window.addEventListener("pagehide", () => {
      releasePreloads(new Set());
      document.documentElement.removeAttribute("data-jm-surface");
    });
    schedule();
  }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", initialize, { once: true });
  else initialize();
})();
