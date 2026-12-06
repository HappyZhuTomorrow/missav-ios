(mode => {
  const result = {films: []};
  const serialize = () => JSON.stringify(result);
  const text = value => (value || "").replace(/\s+/g, " ").trim();
  const gate = document.querySelector("#challenge-stage, #challenge-running, #challenge-form") ||
    /^(just a moment|请稍候|請稍候)/i.test(document.title) ||
    [...document.querySelectorAll('dialog[open], [role="dialog"], .modal.show, .modal.in')].some(el =>
      el.getClientRects().length && /18\s*(?:歲|岁|\+)|age verification|年龄验证|年齡驗證/i.test(el.textContent));
  if (gate) return JSON.stringify({films: [], gate: true});

  // Resolve sibling routes against the document, including on the local fixture server.
  const watch = new URL("watch", location.href);
  const search = new URL("search", location.href);
  function webURL(value) {
    if (!value) return null;
    try {
      const url = new URL(value, document.baseURI);
      return /^https?:$/.test(url.protocol) && !url.username && !url.password ? url : null;
    } catch { return null; }
  }
  function route(link, target) {
    const url = webURL(link.href);
    return url?.origin === location.origin && url.pathname === target.pathname ? url : null;
  }

  const detail = mode === "detail";
  const related = document.querySelector("#related-tabcontent");
  const roots = detail ? [related].filter(Boolean) :
    [...document.querySelectorAll(".content-padding-new, .home-rows-videos-wrapper")];
  const currentID = detail ? new URL(location.href).searchParams.get("v") : null;
  const seen = new Set();
  for (const root of roots) {
    for (const link of root.querySelectorAll("a[href]")) {
      const url = route(link, watch);
      const ids = url?.searchParams.getAll("v");
      if (ids?.length !== 1 || !/^\d+$/.test(ids[0]) || ids[0] === currentID || seen.has(ids[0])) continue;
      const card = link.closest('[class^="horizontal-card"], [class^="video-item-container"]') || link;
      const img = card.querySelector("img");
      const title = text(card.querySelector(".title, .video-title, .home-rows-videos-title, .card-mobile-title")?.textContent) ||
        text(link.title) || text(img?.alt);
      if (!title) continue;
      const duration = text(card.querySelector('[class^="duration"], .card-mobile-duration')?.textContent)
        .match(/\b(?:\d{1,2}:)?\d{1,3}:\d{2}\b/)?.[0];
      const cover = webURL(img?.dataset.src || img?.currentSrc || img?.getAttribute("src"));
      const canonical = new URL(watch);
      canonical.searchParams.set("v", ids[0]);
      seen.add(ids[0]);
      result.films.push({url: canonical.href, title, cover: cover?.href, badges: [], duration, group: "Hanime1"});
    }
  }

  if (detail && location.pathname === watch.pathname) {
    const info = document.querySelector(".video-details-wrapper");
    const caption = info?.querySelector('[class^="video-caption-text"]');
    const title = text(info?.querySelector("h1, #shareBtn-title")?.textContent) ||
      text(caption?.previousElementSibling?.textContent) || text(document.querySelector('meta[property="og:title"]')?.content);
    if (title && (info || document.querySelector("#player, #player-div-wrapper"))) {
      const tags = new Map();
      for (const link of document.querySelectorAll(".single-video-tag a[href]")) {
        const url = route(link, search);
        const name = text(link.textContent).replace(/\s*\(\d+\)$/, "");
        if (url && name) tags.set(url.href, {name, url: url.href});
      }
      result.detail = {title, actors: [], tags: [...tags.values()], hasRelatedSection: !!related};
    }
  } else if (mode === "listing" && location.pathname === search.pathname) {
    const current = new URL(location.href);
    const currentPage = Number(current.searchParams.get("page") || 1);
    const pagination = document.querySelector(".pagination");
    if (pagination && Number.isSafeInteger(currentPage) && currentPage > 0) {
      result.controls = {sorts: [], currentPage, pageURL: current.href};
      for (const link of pagination.querySelectorAll("a[href]")) {
        const url = route(link, search);
        if (!url || Number(url.searchParams.get("page")) !== currentPage + 1) continue;
        for (const key of new Set(current.searchParams.keys())) {
          if (!url.searchParams.has(key)) {
            for (const value of current.searchParams.getAll(key)) url.searchParams.append(key, value);
          }
        }
        result.next = url.href;
        break;
      }
    }
    if (!seen.size && document.readyState === "complete") {
      const explicitEmpty = /(?:沒有|没有|未能?)(?:找到|搜尋到|搜索到|搜到)|查無(?:資料|結果)|no (?:videos|results) found/i;
      const emptyGrid = roots.length && !roots.some(root => root.querySelector('a[href*="watch?"]'));
      result.emptyResults = !!emptyGrid || explicitEmpty.test(document.body.innerText);
    }
  }
  return serialize();
})
