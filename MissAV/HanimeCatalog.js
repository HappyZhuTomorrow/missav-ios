(mode => {
  const result = {films: []};
  const serialize = () => JSON.stringify(result);
  const text = value => (value || "").replace(/\s+/g, " ").trim();
  const gate = document.querySelector("#challenge-stage, #challenge-running, #challenge-form") ||
    /^(just a moment|请稍候|請稍候)/i.test(document.title) ||
    [...document.querySelectorAll('dialog[open], [role="dialog"], .modal.show, .modal.in')].some(el =>
      el.getClientRects().length && /18\s*(?:歲|岁|\+)|age verification|年龄验证|年齡驗證/i.test(el.textContent));

  // Resolve sibling routes against the document, including on the local fixture server.
  const watch = new URL("watch", location.href);
  const search = new URL("search", location.href);
  const current = new URL(location.href);
  const genres = ["裏番", "泡麵番", "Motion Anime", "3DCG", "2.5D", "2D動畫", "AI生成", "MMD", "Cosplay"];
  const sorts = ["最新上市", "最新上傳", "本日排行", "本週排行", "本月排行", "觀看次數", "讚好比例", "他們在看", "時長最長"];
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

  // Hanime1 uses data-href on newer playlist rows and watch links on older cards.
  const playlistSelector = "#playlist-scroll";
  function readEpisodes() {
    const episodes = new Map();
    for (const list of document.querySelectorAll(playlistSelector)) for (const row of list.children) {
      const candidates = [row.dataset.href, row.getAttribute("href"),
        ...Array.from(row.querySelectorAll("a[href]"), link => link.href)];
      let id;
      for (const candidate of candidates) {
        const url = webURL(candidate);
        if (url?.origin !== watch.origin || url.pathname !== watch.pathname) continue;
        const ids = url.searchParams.getAll("v");
        if (ids.length === 1 && /^\d+$/.test(ids[0])) { id = ids[0]; break; }
      }
      if (!id && row.classList.contains("videos-scroll")) id = current.searchParams.get("v");
      if (!id || !/^\d+$/.test(id) || episodes.has(id)) continue;
      const img = row.querySelector("img.main-thumb, img[alt]:not([alt=''])") || row.querySelector("img");
      const title = text(row.querySelector(".video-title, .card-mobile-title, .title")?.textContent) ||
        text(img?.alt) || text(row.title) || (row.matches("a") ? text(row.textContent) : "");
      if (!title) continue;
      const url = new URL(watch);
      url.searchParams.set("v", id);
      const cover = webURL(img?.dataset.src || img?.getAttribute("src"));
      const duration = text(row.querySelector(".duration, .card-mobile-duration")?.textContent)
        .match(/\b(?:\d{1,2}:)?\d{1,3}:\d{2}\b/)?.[0];
      episodes.set(id, {url: url.href, title, cover: cover?.href, duration, badges: [], group: "Hanime1"});
    }
    return [...episodes.values()];
  }

  function observeEpisodes(notify) {
    if (window.__hanimeEpisodeObserver) return;
    const containsList = node => node.nodeType === 1 && (node.matches(playlistSelector) || node.querySelector(playlistSelector));
    let timer;
    window.__hanimeEpisodeObserver = new MutationObserver(changes => {
      if (timer || !changes.some(change => change.target.parentElement?.closest(playlistSelector) ||
        change.target.matches?.(playlistSelector) || [...change.addedNodes, ...change.removedNodes].some(containsList))) return;
      timer = setTimeout(() => { timer = null; notify(); }, 120);
    });
    window.__hanimeEpisodeObserver.observe(document.documentElement, {subtree: true, childList: true,
      characterData: true, attributes: true, attributeFilter: ["data-href", "href", "alt", "src", "data-src"]});
  }

  if (mode === "observeEpisodes" && location.pathname === watch.pathname) {
    const send = () => window.webkit?.messageHandlers?.hanimeEpisodes?.postMessage(JSON.stringify(readEpisodes()));
    observeEpisodes(send);
    send();
    return;
  }
  if (gate) return JSON.stringify({films: [], gate: true});

  function filmsIn(roots, group, currentID = null) {
    const films = new Map();
    for (const root of roots) for (const link of root.querySelectorAll("a[href]")) {
      const url = route(link, watch);
      const ids = url?.searchParams.getAll("v");
      if (ids?.length !== 1 || !/^\d+$/.test(ids[0]) || ids[0] === currentID || films.has(ids[0])) continue;
      const card = link.closest('[class^="horizontal-card"], [class^="video-item-container"], .home-rows-videos-div') || link;
      const img = card.querySelector("img");
      const title = text(card.querySelector(".title, .video-title, .home-rows-videos-title, .card-mobile-title")?.textContent) ||
        text(link.title) || text(img?.alt);
      if (!title) continue;
      const duration = text(card.querySelector('[class^="duration"], .card-mobile-duration')?.textContent)
        .match(/\b(?:\d{1,2}:)?\d{1,3}:\d{2}\b/)?.[0];
      const cover = webURL(img?.dataset.src || img?.currentSrc || img?.getAttribute("src"));
      const canonical = new URL(watch);
      canonical.searchParams.set("v", ids[0]);
      films.set(ids[0], {url: canonical.href, title, cover: cover?.href, badges: [], duration, group});
    }
    return [...films.values()];
  }

  function filterURL(base, key, value) {
    const url = new URL(base);
    url.hash = "";
    url.searchParams.delete("page");
    if (value) url.searchParams.set(key, value);
    else url.searchParams.delete(key);
    return url.href;
  }

  if (mode === "home") {
    const wrapper = document.querySelector("#home-rows-wrapper");
    if (!wrapper || document.readyState === "loading") return serialize();
    if (window.webkit?.messageHandlers?.homeSections && window.__hanimeHomeRows !== wrapper) {
      let timer;
      new MutationObserver(() => {
        if (timer) return;
        timer = setTimeout(() => {
          timer = null;
          window.webkit?.messageHandlers?.homeSections?.postMessage(location.pathname);
        }, 200);
      }).observe(wrapper, {childList: true, subtree: true, characterData: true, attributes: true,
        attributeFilter: ["href", "src", "data-src"]});
      window.__hanimeHomeRows = wrapper;
    }
    const headingSelector = '[class*="home-rows-title"], [class*="home-row-title"], [class*="row-title"], .home-rows-videos-title, h1, h2, h3, h4, [role=heading]';
    const sections = [];
    let pending;
    for (const row of wrapper.children) {
      const heading = [row, ...row.querySelectorAll(headingSelector)].find(el =>
        el.matches(headingSelector) && !el.closest('[class^="horizontal-card"], [class^="video-item-container"], .home-rows-videos-div, a[href*="watch?"]'));
      const more = [...row.querySelectorAll("a[href]"), ...(row.matches("a[href]") ? [row] : [])]
        .filter(a => !a.closest('[class^="horizontal-card"], [class^="video-item-container"]'))
        .map(a => route(a, search)).find(Boolean);
      if (heading) {
        const label = heading.cloneNode(true);
        label.querySelectorAll('i,svg,.material-icons,.material-icons-outlined,.material-symbols-outlined').forEach(el => el.remove());
        const name = text(label.textContent).replace(/\s*(?:查看更多|顯示更多|更多|view all|show more)\s*[›»>]?\s*$/i, "").trim();
        pending = name ? {name, url: more?.href} : null;
      }
      if (!pending && more) {
        const name = more.searchParams.get("genre") || more.searchParams.get("sort");
        if (name) pending = {name, url: more.href};
      }
      if (!pending) continue;
      const films = filmsIn([row], pending.name);
      if (!films.length) continue;
      let url = pending.url || more?.href;
      if (!url && genres.includes(pending.name)) url = filterURL(search, "genre", pending.name);
      if (!url && sorts.includes(pending.name)) url = filterURL(search, "sort", pending.name);
      sections.push({name: pending.name, url, films});
      pending = null;
    }
    result.sections = sections;
    result.empty = !sections.length && /暫無影片|暂无影片|no videos/i.test(wrapper.innerText);
    return serialize();
  }

  // The search form may expose choices as links, select options or radio buttons.
  // Some layouts render only the active filter; use the site's search values there.
  function choices(key, defaults, resetLabel) {
    const labels = new Map();
    const inputs = document.querySelectorAll('select[name="' + key + '"] option, input[name="' + key + '"]:not([type=hidden])');
    for (const el of [...inputs, ...document.querySelectorAll("a[href]")]) {
      let value, label;
      if (el.matches("a")) {
        if (el.closest(".pagination, [class^=horizontal-card], [class^=video-item-container]")) continue;
        const url = route(el, search);
        if (!url?.searchParams.has(key)) continue;
        if ([...url.searchParams.keys()].some(k => k !== key && k !== "page" &&
            JSON.stringify(url.searchParams.getAll(k)) !== JSON.stringify(current.searchParams.getAll(k)))) continue;
        value = url.searchParams.get(key);
        label = text(el.textContent);
      } else {
        value = el.value;
        label = text(el.labels?.[0]?.textContent || (el.matches("option") ? el.textContent : ""));
      }
      if (value && !labels.has(value)) labels.set(value, label || value);
    }
    if (labels.size < 2) for (const value of defaults) if (!labels.has(value)) labels.set(value, value);
    const selection = current.searchParams.get(key) || "";
    if (selection && !labels.has(selection)) labels.set(selection, selection);
    labels.delete("全部");
    return {
      selected: labels.get(selection) || resetLabel,
      links: [["", resetLabel], ...labels].map(([value, name]) => ({name, url: filterURL(current, key, value)}))
    };
  }

  const detail = mode === "detail";
  const related = document.querySelector("#related-tabcontent");
  const roots = detail ? [related].filter(Boolean) :
    [...document.querySelectorAll(".content-padding-new, .home-rows-videos-wrapper")];
  result.films = filmsIn(roots, "Hanime1", detail ? current.searchParams.get("v") : null);
  if (detail && location.pathname === watch.pathname) {
    result.episodes = readEpisodes();
    if (window.webkit?.messageHandlers?.filmRecommendations) {
      observeEpisodes(() => window.webkit?.messageHandlers?.filmRecommendations?.postMessage(location.pathname));
    }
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
    const currentPage = Number(current.searchParams.get("page") || 1);
    const pagination = document.querySelector(".pagination");
    const genre = choices("genre", genres, "全部");
    const sort = choices("sort", sorts, "默认排序");
    result.controls = {genres: genre.links, selectedGenre: genre.selected,
      sorts: sort.links, selectedSort: sort.selected, currentPage: Number.isSafeInteger(currentPage) && currentPage > 0 ? currentPage : 1};
    const pageInput = document.querySelector('form input[name="page"]');
    const nextLink = document.querySelector('link[rel~="next"], a[rel~="next"]');
    if ((pagination || pageInput || nextLink) && Number.isSafeInteger(currentPage) && currentPage > 0) {
      result.controls.pageURL = current.href;
      const lastLink = document.querySelector('link[rel~="last"], .pagination a[rel~="last"]');
      const max = Number((lastLink && route(lastLink, search)?.searchParams.get("page")) ||
        pageInput?.max);
      if (Number.isSafeInteger(max) && max >= currentPage) result.controls.lastPage = max;
      const pageLinks = pagination ? pagination.querySelectorAll("a[href]") : [];
      for (const link of [nextLink, ...pageLinks].filter(Boolean)) {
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
      if (!result.next && !pagination && result.controls.lastPage > currentPage) {
        result.next = filterURL(current, "page", String(currentPage + 1));
      }
    }
    if (!result.films.length && document.readyState === "complete") {
      const explicitEmpty = /(?:沒有|没有|未能?)(?:找到|搜尋到|搜索到|搜到)|查無(?:資料|結果)|no (?:videos|results) found/i;
      const emptyGrid = roots.length && !roots.some(root => root.querySelector('a[href*="watch?"]'));
      result.emptyResults = !!emptyGrid || explicitEmpty.test(document.body.innerText);
    }
  }
  return serialize();
})
