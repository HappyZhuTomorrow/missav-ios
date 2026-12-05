(() => {
  const visible = el => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const gates = document.querySelectorAll('dialog[open], [role="dialog"], .fixed.inset-0, #challenge-running');
  if (document.querySelector("#challenge-stage") ||
      [...gates].some(el => visible(el) && /18|age|年龄|年齡|verify|验证|驗證/i.test(el.textContent)))
    return JSON.stringify({films: [], gate: true});

  function url(value) {
    if (!value) return null;
    try {
      const result = new URL(value, document.baseURI);
      return /^https?:$/.test(result.protocol) ? result : null;
    } catch { return null; }
  }
  const items = new Map();
  const headings = [...document.querySelectorAll("main h2, main h3, section h2, h2")];
  const compact = value => (value || "").replace(/\s+/g, " ").trim();
  function previewURL(card) {
    const video = card.querySelector("video");
    const source = video?.querySelector("source");
    const candidates = [video?.currentSrc, video?.getAttribute("src"), video?.dataset.src,
      source?.getAttribute("src"), source?.dataset.src];
    for (const el of [card, ...card.querySelectorAll("*")]) {
      for (const attr of el.attributes) {
        if (/^data-(?:preview(?:-url|-src)?|video-(?:url|src))$/i.test(attr.name))
          candidates.push(attr.value);
        else if (/preview|\.mp4|\.webm|\.m3u8/i.test(attr.value))
          candidates.push(...Array.from(attr.value.matchAll(/["']([^"']+\.(?:mp4|webm|m3u8)(?:\?[^"']*)?)["']/gi), m => m[1]));
      }
    }
    for (const value of candidates) {
      const candidate = url(value);
      if (candidate && !/^(?:true|false)$/i.test(value) && (candidate.protocol === "https:" || candidate.origin === location.origin))
        return candidate.href;
    }
    return null;
  }
  for (const img of document.querySelectorAll("img")) {
    const tile = img.closest(".thumbnail, article, [data-video-id]");
    const link = img.closest("a[href]") || tile?.querySelector("a[href]");
    const page = url(link?.getAttribute("href"));
    if (!page || page.origin !== location.origin) continue;
    const slug = page.pathname.split("/").filter(Boolean).pop() || "";
    if (!tile && !/^(?=.*\d)[a-z\d]+(?:[-_][a-z\d]+)+$/i.test(slug)) continue;
    const container = tile?.parentElement || link.parentElement?.parentElement;
    if (!container || /\/(actresses|genres|makers|series|labels|directors|search)(\/|$)/i.test(page.pathname)) continue;
    const sibling = [...container.querySelectorAll("a[href]")].find(a =>
      !a.querySelector("img") && url(a.getAttribute("href"))?.pathname === page.pathname && compact(a.textContent).length > 0 &&
      !/^\d{1,3}:\d{2}(:\d{2})?$/.test(compact(a.textContent)));
    const title = compact(sibling?.textContent || link.title || img.alt || link.getAttribute("aria-label"));
    if (!title) continue;
    page.hash = "";
    const image = url(img.dataset.src || img.dataset.original || img.dataset.lazySrc ||
      img.dataset.srcset?.split(",")[0]?.trim().split(/\s/)[0] || img.currentSrc || img.getAttribute("src"));
    const duration = container.textContent.match(/\b(?:\d{1,2}:)?\d{1,3}:\d{2}\b/)?.[0] || null;
    const heading = headings.filter(h => !container.contains(h) && (h.compareDocumentPosition(link) & Node.DOCUMENT_POSITION_FOLLOWING)).pop();
    const group = compact(heading?.textContent).replace(/(?:更多|查看全部|view all)\s*$/i, "").trim();
    if (!items.has(page.href)) items.set(page.href, {
      url: page.href, title, cover: image?.href || null, preview: previewURL(tile || link), duration, group: group || "首页影片"
    });
  }
  const links = [...document.querySelectorAll("a[href]")];
  const local = a => {
    const u = url(a?.getAttribute("href"));
    return u?.origin === location.origin ? u : null;
  };
  const feeds = new Map();
  for (const a of links) {
    const u = local(a), name = compact(a.textContent || a.title);
    if (!u || !name || name.length > 24) continue;
    if (/\/(?:release|new|latest|recent-update|today-hot|weekly-hot|monthly-hot|most-recent|most-viewed)\/?$/i.test(u.pathname))
      feeds.set(u.href, {name, url: u.href});
  }
  function page(direction) {
    const a = document.querySelector('link[rel="' + direction + '"], a[rel="' + direction + '"]') ||
      links.find(a => (direction === "next" ? /下一[页頁]|next page/i : /上一[页頁]|previous page/i).test(a.getAttribute("aria-label") || compact(a.textContent)));
    return local(a)?.href;
  }
  const input = document.querySelector('form input[type="search"], form input[name="keyword"], form input[name="q"]');
  const form = input?.form, action = url(form?.getAttribute("action"));
  const hasSearch = form?.method.toLowerCase() === "get" && action?.origin === location.origin &&
    /\/search(?:\/|$)/i.test(action.pathname) && input.name && !form.hasAttribute("onsubmit");
  const isSearch = /\/search(?:\/|$)/i.test(location.pathname) || new URLSearchParams(location.search).has(input?.name || "q");
  const main = document.querySelector("main") || document.body;
  const empty = !items.size && isSearch && /没有.{0,10}(?:结果|影片)|沒有.{0,10}(?:結果|影片)|未找到|找不到|无搜索结果|no (?:videos?|results?) (?:found|matching)|0 (?:results|videos)/i.test(main.innerText);
  return JSON.stringify({films: [...items.values()], feeds: [...feeds.values()], empty, next: page("next"),
    previous: page("prev"), searchAction: hasSearch ? action.href : null, searchField: hasSearch ? input.name : null});
})()
