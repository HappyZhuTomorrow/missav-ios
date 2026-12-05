(mode => {
  const detailPage = mode === "detail";
  const visible = el => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const gates = document.querySelectorAll('dialog[open], [role="dialog"], .fixed.inset-0, #challenge-running');
  if (document.querySelector("#challenge-stage, #challenge-running, #challenge-form") ||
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
  const onSite = u => !!u && !u.username && !u.password && (u.origin === location.origin ||
    (u.protocol === "https:" && /(?:^|\.)missav\.(?:ai|ws)$/i.test(u.hostname)));
  const headings = [...document.querySelectorAll("h2,h3,h4,[role=heading]")];
  const compact = value => (value || "").replace(/\s+/g, " ").trim();
  const root = document.querySelector("main, [role=main]") || document.body;
  const links = [...document.querySelectorAll("a[href]")];
  const local = a => {
    const u = url(a?.getAttribute("href"));
    return onSite(u) ? u : null;
  };
  function page(direction) {
    const a = document.querySelector('link[rel="' + direction + '"], a[rel="' + direction + '"]') ||
      links.find(a => (direction === "next" ? /下一[页頁]|next page/i : /上一[页頁]|previous page/i).test(a.getAttribute("aria-label") || compact(a.textContent)));
    return local(a)?.href;
  }
  if (mode === "actors" || mode === "tags") {
    const path = mode === "actors" ? /\/(?:actresses|actors|performers)\/[^/]+\/?$/i : /\/(?:genres|tags|categories)\/[^/]+\/?$/i;
    const entries = new Map();
    for (const a of root.querySelectorAll("a[href]")) {
      if (a.closest("header, nav, footer, [role=navigation]")) continue;
      const u = local(a);
      if (!u || !path.test(u.pathname)) continue;
      const name = compact(a.textContent).replace(/\s*\d[\d,.]*\s*(?:[条條部]\s*)?(?:影片|作品|videos?|movies?).*$/i, "").trim()
        || compact(a.querySelector("img")?.alt || a.title);
      if (!name || name.length > 100 || entries.has(u.href)) continue;
      entries.set(u.href, {name, url: u.href});
    }
    const empty = /暂无数据|暫無資料|没有结果|沒有結果|no results/i.test(root.innerText);
    return JSON.stringify({films: [], directory: [...entries.values()], empty, next: page("next"), previous: page("prev")});
  }
  const recommended = new Map(), releases = new Map(), recent = new Map();
  const homeHeadings = mode === "home" ? headings.filter(h =>
    !h.closest(".thumbnail, article, [data-video-id], nav, footer") &&
    !/载入中|載入中|loading/i.test(h.textContent) &&
    (h.matches("h2,[aria-level='2']") || !root.querySelector("h2"))) : [];
  const taxonomy = /\/(actress(?:es)?|actors?|performers?|genres?|tags?|categor(?:y|ies))\/[^/]+\/?$/i;
  const relatedMarker = '[id*="related" i], [class~="related"], [class*="related-video" i], [data-section="related"], [aria-labelledby*="related" i]';
  const relates = /(?:相[关關]|相似|類似|类似|推荐|推薦|関連|おすすめ).{0,8}(?:影片|视频|視頻|内容|內容|作品|動画)|猜你喜[欢歡]|(?:你|您)可能(?:也)?[喜愛爱]|related|similar (?:videos|movies)|recommendations|you (?:may|might) also like|おすすめ動画|관련\s*영상/i;
  const relatedHeadings = detailPage ? [...headings, ...root.querySelectorAll('[role=tab], button, a[href^="#"]')].filter(h => {
    const label = compact(h.textContent);
    return label.length < 65 && relates.test(label);
  }) : [];
  const follows = (el, after) => !!(after.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING);
  function isRelatedCard(el) {
    if (el.closest(relatedMarker)) return true;
    return relatedHeadings.some(h => {
      if (!follows(el, h)) return false;
      const level = Number(h.tagName.slice(1)) || 2;
      const next = headings.find(other => follows(other, h) && (Number(other.tagName.slice(1)) || 2) <= level &&
        !other.closest(".thumbnail, article, [data-video-id]"));
      return !next || follows(next, el);
    });
  }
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
    if (!onSite(page)) continue;
    if (detailPage && (!isRelatedCard(img) || page.pathname.replace(/\/$/, "") === location.pathname.replace(/\/$/, ""))) continue;
    const slug = page.pathname.split("/").filter(Boolean).pop() || "";
    if (!tile && !/^(?=.*\d)[a-z\d]+(?:[-_][a-z\d]+)+$/i.test(slug)) continue;
    const container = tile?.parentElement || link.parentElement?.parentElement;
    if (!container || taxonomy.test(page.pathname) || /\/(makers|series|labels|directors|search)(\/|$)/i.test(page.pathname)) continue;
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
    const film = {
      url: page.href, title, cover: image?.href || null, preview: previewURL(tile || link), duration, group: group || "首页影片"
    };
    if (!items.has(page.href)) items.set(page.href, film);
    if (mode === "home") {
      const section = homeHeadings.filter(h => follows(link, h)).at(-1);
      const label = compact(section?.textContent || group);
      let bucket;
      if (/精[选選]|推荐|推薦|おすすめ|recommended|featured|picks for you/i.test(label)) bucket = recommended;
      else if (/(?:最[近新]|近期|刚刚|剛剛|本[日周週])更新|recent(?:ly)?\s*updated?|latest updates?|最近の更新/i.test(label)) bucket = recent;
      else if (/新作上市|新作发行|新作發行|new releases?|recent releases?/i.test(label)) bucket = releases;
      if (bucket && !bucket.has(page.href)) bucket.set(page.href, film);
    }
  }
  if (detailPage) {
    const actors = new Map(), tags = new Map();
    for (const a of root.querySelectorAll("a[href]")) {
      if (a.closest("header, nav, footer, aside, .thumbnail, [role=navigation]") || isRelatedCard(a)) continue;
      const u = local(a), match = u && taxonomy.exec(u.pathname);
      if (!u || u.pathname === location.pathname && u.search === location.search) continue;
      // Some locales link to a filtered results page from a labelled metadata row.
      const row = a.closest("dd, li, p, div");
      const label = compact(row?.matches("dd") ? row.previousElementSibling?.textContent : row?.firstElementChild?.textContent);
      const actor = match ? /^(?:act|perform)/i.test(match[1]) :
        /^(?:演[员員]|女[优優]|出演者|cast|actress(?:es)?|actors?)\s*[:：]?$/i.test(label);
      const tag = match || a.relList.contains("tag") || /^(?:标[签籤]|標籤|分[类類]|[类類][型別]|ジャンル|genres?|tags?)\s*[:：]?$/i.test(label);
      if (!actor && !tag) continue;
      const name = compact(a.textContent) || compact(a.title || a.querySelector("img")?.alt);
      if (!name || name.length > 100) continue;
      const group = actor ? actors : tags;
      group.set(u.href, {name, url: u.href});
    }
    const recognized = actors.size || tags.size || items.size || root.querySelector("video, #player, [data-player], .plyr") ||
      (root.querySelector("h1") && document.querySelector('meta[property="og:type"][content^="video"]'));
    return JSON.stringify({films: [...items.values()], detail: recognized ?
      {actors: [...actors.values()], tags: [...tags.values()]} : null});
  }
  const feeds = new Map();
  for (const a of links) {
    const u = local(a), name = compact(a.textContent || a.title);
    if (!u || !name || name.length > 24) continue;
    if (/\/(?:new|today-hot|weekly-hot|monthly-hot|actresses|genres)\/?$/i.test(u.pathname))
      feeds.set(u.href, {name, url: u.href});
  }
  const input = document.querySelector('form input[type="search"], form input[name="keyword"], form input[name="q"]');
  const form = input?.form, action = url(form?.getAttribute("action"));
  const hasSearch = form?.method.toLowerCase() === "get" && action?.origin === location.origin &&
    /\/search(?:\/|$)/i.test(action.pathname) && input.name && !form.hasAttribute("onsubmit");
  const isSearch = /\/search(?:\/|$)/i.test(location.pathname) || new URLSearchParams(location.search).has(input?.name || "q");
  const main = document.querySelector("main") || document.body;
  const empty = !items.size && (isSearch || taxonomy.test(location.pathname)) &&
    /没有.{0,10}(?:结果|影片)|沒有.{0,10}(?:結果|影片)|未找到|找不到|无搜索结果|no (?:videos?|results?)|0 (?:results|videos)/i.test(main.innerText);
  const home = mode === "home" ? {featured: [...(recommended.size ? recommended : releases).values()].slice(0, 5),
    recent: [...recent.values()], hasRecommendations: recommended.size > 0} : undefined;
  return JSON.stringify({films: [...items.values()], home, feeds: [...feeds.values()], empty, next: page("next"),
    previous: page("prev"), searchAction: hasSearch ? action.href : null, searchField: hasSearch ? input.name : null});
})
