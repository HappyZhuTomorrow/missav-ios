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
  const input = document.querySelector('form input[type="search"], form input[name="keyword"], form input[name="q"]');
  const params = new URLSearchParams(location.search);
  const isSearch = mode === "listing" && (/\/search(?:\/|$)/i.test(location.pathname) ||
    [input?.name, "q", "keyword"].some(key => key && params.has(key)));
  const isTagListing = mode === "listing" && /\/(?:genres?|tags?|labels?|categor(?:y|ies))\/[^/]+\/?$/i.test(location.pathname);
  const resultHeading = (isSearch || isTagListing) && root.querySelector("h1");
  const searchSection = resultHeading && resultHeading.closest(".content-without-search,main,[role=main]");
  const searchGrid = searchSection && [...searchSection.querySelectorAll(".grid.grid-cols-2")].find(el =>
    !el.closest("footer,nav,header") && (resultHeading.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING));
  // Sort and page links belong to this list. Keep its keyword and filters when the
  // site writes a relative link containing only the parameter that changed.
  const listPath = u => u.pathname.replace(/^\/dm\d+(?=\/)/i, "").replace(/\/$/, "");
  function listURL(target, firstPage = false) {
    if (!onSite(target) || listPath(target) !== listPath(location)) return null;
    const explicit = new Set(target.searchParams.keys());
    for (const [key, value] of new URLSearchParams(location.search)) {
      if (!explicit.has(key)) target.searchParams.append(key, value);
    }
    if (firstPage) target.searchParams.delete("page");
    target.hash = "";
    return target;
  }
  function listingControls() {
    const current = new URL(location.href);
    const sortLinks = new Map();
    let selectedSort = null;
    // Only the sort dropdown owns these links. Pagination also carries ?sort=.
    const toggles = root.querySelectorAll('a[href],button,[aria-haspopup]');
    for (const toggle of toggles) {
      const name = compact(toggle.textContent);
      const sortToggle = /^(?:排序|sort(?:ed)?(?: by)?|並び順|정렬)\s*[:：]/i.test(name);
      if (!sortToggle &&
          !(toggle.matches('a[href="#"],button,[aria-haspopup]') && toggle.parentElement.matches(".relative") &&
            toggle.parentElement.querySelector('a[href*="sort="]'))) continue;
      for (const a of toggle.parentElement.querySelectorAll('a[href*="sort="]')) {
        const target = listURL(local(a), true);
        const label = compact(a.textContent);
        if (!target || !label) continue;
        const key = target.searchParams.get("sort");
        if (key) sortLinks.set(key, {name: label, url: target.href});
      }
      if (sortLinks.size > 1 || (sortToggle && sortLinks.size)) {
        selectedSort = sortLinks.get(current.searchParams.get("sort"))?.name ||
          [...sortLinks.values()].find(option => name.endsWith(option.name))?.name || null;
        break;
      }
      sortLinks.clear();
    }
    if (!sortLinks.size) {
      const select = root.querySelector('select[name="sort"]');
      for (const option of select?.options || []) {
        if (option.disabled || !option.value) continue;
        const target = new URL(current);
        target.searchParams.set("sort", option.value);
        target.searchParams.delete("page");
        const name = compact(option.textContent);
        sortLinks.set(option.value, {name, url: target.href});
        if (option.selected) selectedSort = name;
      }
    }
    const field = document.querySelector('input[name="page"]');
    const pageNumber = value => {
      const digits = compact(value).replace(/[,，]/g, "");
      const number = Number(digits);
      return /^\d+$/.test(digits) && Number.isSafeInteger(number) && number > 0 ? number : null;
    };
    const currentPage = pageNumber(field?.value) || pageNumber(current.searchParams.get("page")) || 1;
    const lastLink = listURL(local(document.querySelector('[rel~="last"][href]')));
    const lastPage = pageNumber(field?.max) || pageNumber(field?.parentElement?.textContent.match(/[/／]\s*([\d,，]+)/)?.[1]) ||
      pageNumber(lastLink?.searchParams.get("page"));
    const paged = !!field || !!lastPage || links.some(a => {
      const target = local(a);
      return target && listPath(target) === listPath(current) && pageNumber(target.searchParams.get("page")) &&
        (a.relList.contains("next") || a.relList.contains("prev") || /^\d+$/.test(compact(a.textContent)));
    });
    return {sorts: [...sortLinks.values()], selectedSort, currentPage, lastPage, pageURL: paged ? current.href : null};
  }
  function nextPage() {
    const candidates = [...document.querySelectorAll('link[rel~="next"], a[rel~="next"]'),
      ...links.filter(a => /下一[页頁]|next page|^next$|次のページ/i.test(a.getAttribute("aria-label") || a.title || compact(a.textContent)))];
    const current = new URL(location.href);
    current.hash = "";
    const currentNumber = Number(current.searchParams.get("page") || 1);
    const numbered = links.find(a => {
      const u = local(a);
      return /^\d+$/.test(compact(a.textContent)) && u?.pathname === current.pathname &&
        Number(u.searchParams.get("page")) === currentNumber + 1 && Number(compact(a.textContent)) === currentNumber + 1;
    });
    if (numbered) candidates.push(numbered);
    for (const a of candidates) {
      const u = local(a);
      if (!u || a.getAttribute("aria-disabled") === "true") continue;
      u.hash = "";
      if (u.href !== current.href) return listURL(u)?.href || u.href;
    }
    return null;
  }
  function actorPortrait(card) {
    function imageURL(value) {
      const u = url(value);
      return u && !u.username && !u.password && (u.protocol === "https:" || u.origin === location.origin) ? u.href : null;
    }
    const img = card.querySelector("img");
    const picture = card.querySelector("picture source");
    for (const value of [img?.dataset.src, img?.dataset.original, img?.dataset.lazySrc,
      img?.dataset.srcset?.split(",")[0]?.trim().split(/\s/)[0],
      picture?.getAttribute("data-srcset")?.split(",")[0]?.trim().split(/\s/)[0],
      img?.currentSrc, img?.getAttribute("srcset")?.split(",")[0]?.trim().split(/\s/)[0],
      picture?.getAttribute("srcset")?.split(",")[0]?.trim().split(/\s/)[0], img?.getAttribute("src")]) {
      const result = imageURL(value);
      if (result) return result;
    }
    for (const el of [card, ...card.querySelectorAll("[style],[data-bg],[data-bgset],[data-background-image],[data-background],[class*='bg-'],[class*='lazy']")]) {
      const css = el.style.backgroundImage || getComputedStyle(el).backgroundImage;
      for (const value of [el.dataset.bg, el.dataset.backgroundImage, el.dataset.background,
        el.dataset.bgset?.split(",")[0]?.trim().split(/\s+/)[0], css]) {
        if (!value || value === "none") continue;
        const wrapped = value.match(/url\(\s*(?:"([^"]+)"|'([^']+)'|([^)]*?))\s*\)/i);
        const result = imageURL(wrapped ? wrapped[1] || wrapped[2] || wrapped[3] : value === css ? null : value);
        if (result) return result;
      }
    }
    return null;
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
      u.hash = "";
      const entry = entries.get(u.href) || {name: "", url: u.href, portrait: null};
      if (!entry.name && name && name.length <= 100) entry.name = name;
      if (mode === "actors" && !entry.portrait) {
        entry.portrait = actorPortrait(a);
        const row = a.closest("li,article,figure,[data-actress-id]") || a.parentElement;
        if (!entry.portrait && row && [...row.querySelectorAll("a[href]")].every(link => {
          const other = local(link);
          return !other || !path.test(other.pathname) || other.pathname === u.pathname;
        })) entry.portrait = actorPortrait(row);
      }
      entries.set(u.href, entry);
    }
    const empty = /暂无数据|暫無資料|没有结果|沒有結果|no results/i.test(root.innerText);
    return JSON.stringify({films: [], directory: [...entries.values()].filter(e => e.name), empty, next: nextPage(), controls: listingControls()});
  }
  const follows = (el, after) => !!(after.compareDocumentPosition(el) & Node.DOCUMENT_POSITION_FOLLOWING);
  let inRecommendations = () => false;
  let recommendationHeading, moreControl, recommendationBusy = false;
  if (mode === "home" || mode === "advanceRecommendations") {
    recommendationHeading = headings.find(h => visible(h) &&
      /推荐给你|推薦給你|为你推荐|為你推薦|recommended for you|あなたへのおすすめ/i.test(compact(h.textContent)));
    if (recommendationHeading) {
      // Keep the next heading, even when it is a loading placeholder. Other sections have identically named buttons.
      const level = h => Number(h.getAttribute("aria-level") || h.tagName.slice(1)) || 2;
      const end = headings.find(h => visible(h) && follows(h, recommendationHeading) && level(h) <= level(recommendationHeading) &&
        !h.closest("article,.thumbnail,[data-video-id]"));
      inRecommendations = el => follows(el, recommendationHeading) && (!end || follows(end, el));
      const moreLabel = /^(?:[载載]入更多|加[载載]更多|显示更多|顯示更多|load more|show more|もっと見る)$/i;
      moreControl = [...document.querySelectorAll('a,button,[role=button]')].find(el => inRecommendations(el) &&
        visible(el) && (moreLabel.test(compact(el.textContent)) || moreLabel.test(compact(el.getAttribute("aria-label")))));
      recommendationBusy = !!moreControl?.matches(':disabled,[aria-disabled=true],[aria-busy=true]') ||
        [...root.querySelectorAll('[aria-busy=true],[role=progressbar],.animate-spin')].some(el => inRecommendations(el) && visible(el));
    }
    if (mode === "advanceRecommendations") {
      if (!moreControl || recommendationBusy) return "waiting";
      moreControl.scrollIntoView({block: "center"});
      moreControl.click();
      return "clicked";
    }
  }
  const taxonomy = /\/(actress(?:es)?|actors?|performers?|genres?|tags?|categor(?:y|ies))\/[^/]+\/?$/i;
  const chrome = 'header,nav,footer,[role=navigation],[role=banner],[role=contentinfo],[role=menu],[role=dialog],template';
  const filmHeading = detailPage && [...root.querySelectorAll("h1")].find(h => !h.closest(chrome) && visible(h));
  const inFilm = el => !el.closest(chrome) && (!filmHeading || follows(el, filmHeading));
  const relatedLabels = /^(?:相[关關](?:推[荐薦]|影片|[视視][频頻]|作品)|(?:更多)?(?:相似|[类類]似|推[荐薦])(?:的)?(?:影片|[视視][频頻]|作品)|推[荐薦](?:給你|给你)?|[为為]你推[荐薦]|猜你喜[欢歡]|[你您]可能.{0,5}喜[欢歡](?:的影片)?|看[过過了].{0,20}也(?:看|喜).{0,12}|(?:related|similar|recommended)\s+(?:videos?|movies?)|recommendations|you (?:may|might) (?:also )?like|関連(?:動画|作品)|おすすめ(?:動画)?|관련\s*영상)$/i;
  const controls = 'button,[role=tab],a[href^="#"],a[href^="javascript:" i]';
  const sectionTitles = 'h2,h3,h4,[role=heading]';
  const relatedHeadings = detailPage ? [...root.querySelectorAll(sectionTitles + ',' + controls + ',strong,span,div,p')].filter(h => {
    if (!inFilm(h) || h.closest('.thumbnail,[data-video-id]') ||
        h.parentElement?.closest(sectionTitles + ',' + controls + ',a[href]')) return false;
    return (h.matches(sectionTitles + ',' + controls) || !h.childElementCount) &&
      relatedLabels.test(compact(h.textContent).replace(/\s*[:：]$/, ""));
  }) : [];
  const relatedControls = relatedHeadings.filter(h => h.matches(controls));
  const panels = new Set();
  function addPanel(el) {
    if (el && el !== root && inFilm(el) && !el.matches(controls) && !el.querySelector("h1")) panels.add(el);
  }
  if (detailPage) {
    const marker = /^(?:movie[-_]?|video[-_]?)?(?:related|similar|recommend(?:ed|ations?)?)(?:[-_]?(?:videos?|movies?|list|panel|section|grid))?$/i;
    for (const el of root.querySelectorAll('[id],[data-section],[class*="related" i],[class*="recommend" i],[x-data]')) {
      const names = [el.id, el.dataset.section, el.getAttribute("x-data")?.split("(")[0], ...el.classList];
      if (names.some(name => name && marker.test(name))) addPanel(el);
    }
    for (const template of root.querySelectorAll("template[x-for]")) {
      const collection = template.getAttribute("x-for").match(/\s+(?:in|of)\s+(?:[\w$]+\.)*([\w$]+)\s*$/)?.[1];
      const grid = template.parentElement;
      if (collection && marker.test(collection) && grid.querySelectorAll(":scope > template[x-for]").length === 1 &&
          grid.matches('.grid,ul,ol,[role=list]')) addPanel(grid);
    }
    for (const h of relatedHeadings) {
      if (h.id) {
        for (const panel of root.querySelectorAll('[aria-labelledby]')) {
          if (panel.getAttribute("aria-labelledby").split(/\s+/).includes(h.id)) addPanel(panel);
        }
      }
      if (h.matches(controls)) {
        const target = h.getAttribute("aria-controls") || h.hash?.slice(1);
        if (target) addPanel(document.getElementById(target));
        // Alpine tabs pair an assignment on the button with a visibility condition on the panel.
        const action = h.getAttribute("@click") || h.getAttribute("x-on:click") || "";
        const tab = action.trim().match(/^([\w$.]+)\s*=\s*(['"])([\w-]+)\2\s*;?$/);
        const tabGroup = h.closest("[x-data]");
        if (tab && tabGroup) for (const panel of tabGroup.querySelectorAll("[x-show]")) {
          const when = panel.getAttribute("x-show").trim().match(/^([\w$.]+)\s*={2,3}\s*(['"])([\w-]+)\2$/);
          if (when && when[1] === tab[1] && when[3] === tab[3]) addPanel(panel);
        }
        continue;
      }
      // Only the grid belonging to this heading; stop at the next independently titled block.
      let headingBlock = h;
      while (!headingBlock.nextElementSibling && headingBlock.parentElement !== root &&
             headingBlock.parentElement && compact(headingBlock.parentElement.textContent) === compact(h.textContent)) {
        headingBlock = headingBlock.parentElement;
      }
      for (let block = headingBlock.nextElementSibling; block; block = block.nextElementSibling) {
        if (block.matches(chrome + ',' + sectionTitles) || block.querySelector("h1")) break;
        const otherHeading = [...block.querySelectorAll(sectionTitles)].some(title =>
          !title.closest('a,article,li,figure,.thumbnail,[data-video-id]') && !title.querySelector("a[href]"));
        if (otherHeading || block.matches("section,aside") && !block.querySelector(".thumbnail,[data-video-id]")) break;
        if (block.matches(".thumbnail,article,li,figure,[data-video-id]")) { addPanel(block); continue; }
        if (block.querySelector('a[href] img,.thumbnail,[data-video-id]')) { addPanel(block); break; }
        if (compact(block.textContent)) break;
      }
    }
  }
  const isRelatedCard = el => !el.closest(chrome) && [...panels].some(panel => panel.contains(el));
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
  const pathKey = u => u.pathname.replace(/^\/dm\d+(?=\/)/i, "").replace(/\/$/, "");
  const badge = /^(?:(?:(?:简体|簡體|繁体|繁體)?中文|中英|英文|英语|英語|日文|韩文|韓文)字幕|中字|中文配音|english subs?|english subtitles?|[无無][码碼](?:影片|流出|破解)?|破[坏壞]版?|破解(?:流出)?|流出|[无無]修正|有[码碼](?:影片)?|[独獨]家|高清|4K|VR)$/i;
  const clock = /^\d{1,3}:\d{2}(?::\d{2})?$/;
  const shown = el => el && !el.closest('template,noscript,[hidden],[aria-hidden="true"],[x-cloak]') &&
    el.checkVisibility({visibilityProperty: true, opacityProperty: true});
  const visibleText = el => shown(el) ? compact(el.innerText) : "";
  const labelText = text => compact(text).replace(/^(?:【(.+)】|\[(.+)\])$/, (_, a, b) => a || b);
  const isMetadata = text => badge.test(labelText(text)) || clock.test(text);
  function stripBadgePrefix(value, onBadge) {
    let prefix;
    while ((prefix = value.match(/^(【[^】]+】|\[[^\]]+\])\s*/)) && badge.test(labelText(prefix[1]))) {
      onBadge?.(labelText(prefix[1]));
      value = value.slice(prefix[0].length);
    }
    return value;
  }

  function captionText(el) {
    if (!shown(el)) return "";
    return compact((el.innerText || "").split(/\n/).filter(line => !isMetadata(compact(line))).join(" "));
  }

  function filmTitle(candidates) {
    let truncated = "";
    for (const candidate of candidates) {
      const value = stripBadgePrefix(compact(candidate));
      if (!value || badge.test(value) || clock.test(value) || /^(?:影片|封面|播放|poster|thumbnail|play)$/i.test(value)) continue;
      if (value.split(/[\s｜|、,，/]+/).every(isMetadata)) continue;
      if (/(?:…+|\.{3})$/.test(value)) {
        if (!truncated) truncated = value;
        continue;
      }
      return value;
    }
    return truncated || null;
  }
  const covers = new Map();
  for (const img of (detailPage ? document : root).querySelectorAll("img")) {
    let link = img.closest("a[href]");
    if (!link) {
      const tile = img.closest(".thumbnail,article,[data-video-id]");
      const candidates = [...(tile?.querySelectorAll("a[href]") || [])].filter(a => local(a));
      if (new Set(candidates.map(a => pathKey(local(a)))).size === 1) link = candidates[0];
    }
    const target = local(link);
    if (target) covers.set(img, {link, key: pathKey(target)});
  }
  function cardFor(img, link, key) {
    let card = link.contains(img) ? link : img.parentElement;
    while (card.parentElement && !card.matches("article,li,figure,[data-video-id]")) {
      const parent = card.parentElement;
      if (parent.matches("body,main,section,nav,header,footer,ul,ol,[role=list],.grid")) break;
      const anotherFilm = [...parent.querySelectorAll("img")].some(other => {
        const cover = covers.get(other);
        return cover && cover.key !== key;
      });
      if (anotherFilm) break;
      card = parent;
    }
    return card;
  }
  // Some grids place the caption outside the thumbnail's wrapper. Only match its film URL.
  const captionLinks = new Map();
  for (const a of links) {
    const target = local(a);
    if (!target || a.querySelector("img")) continue;
    const key = pathKey(target);
    if (!captionLinks.has(key)) captionLinks.set(key, []);
    captionLinks.get(key).push(a);
  }
  function cardMetadata(card, img, link, key, code) {
    const anchors = [link, ...card.querySelectorAll("a[href]")].filter(a => {
      const target = local(a);
      return target && pathKey(target) === key && shown(a);
    });
    const captions = anchors.filter(a => !a.querySelector("img"));
    const thumb = img?.closest(".thumbnail");
    const media = thumb && card.contains(thumb) ? thumb : card;
    const badges = new Set();
    const addBadge = label => badges.add(/^[无無][码碼](?:影片)?$/.test(label) ? "无码影片" : label);
    let duration = null;
    for (const node of [...anchors, ...media.querySelectorAll("a[href],span,div,time,.badge,[data-badge],[data-duration]")]) {
      const owner = local(node.closest("a[href]"));
      const label = labelText(visibleText(node));
      if (owner && pathKey(owner) !== key) {
        if (thumb === media && badge.test(label) && /\/(?:chinese-subtitle|uncensored(?:-leak)?|genres\/[^/]+)\/?$/i.test(owner.pathname)) addBadge(label);
        continue;
      }
      if (clock.test(label)) duration ??= label;
      if (badge.test(label)) addBadge(label);
    }
    const names = captions.flatMap(a => {
      const text = captionText(a);
      stripBadgePrefix(text, addBadge);
      const title = compact(a.title);
      return title && title.startsWith(text.replace(/(?:…+|\.{3})$/, "")) ? [title, text] : [text, title];
    });
    const ownTitles = [...card.querySelectorAll('h2,h3,h4,figcaption,[itemprop=name],[x-text$=".title"]')].map(captionText);
    const title = filmTitle([...names, ...ownTitles, ...(captionLinks.get(key) || []).map(captionText),
      img?.alt, ...anchors.map(a => a.title || a.getAttribute("aria-label"))].filter(value => compact(value).toUpperCase() !== code));
    return {title: title || code, badges: [...badges], duration};
  }
  // The mobile detail page hydrates its untitled grid in place. Both its placeholder
  // links and its final links identify the placement in their URL fragment.
  const watchSlots = ["mobile-watch-next", "desktop-watch-next-bottom", "desktop-watch-next-side"];
  const watchSelector = watchSlots.map(slot => 'a[href$="' + slot + '"]').join(",");
  let watchLinks = [];
  if (detailPage) {
    const bySlot = new Map(watchSlots.map(slot => [slot, []]));
    for (const a of document.querySelectorAll(watchSelector)) {
      const match = /(?:^#|[_-])(mobile-watch-next|desktop-watch-next-(?:bottom|side))$/i.exec(a.hash);
      if (!match || !local(a) || a.closest(chrome) || !visible(a.closest(".thumbnail") || a)) continue;
      bySlot.get(match[1].toLowerCase()).push(a);
    }
    watchLinks = [...bySlot.values()].find(group => group.length) || [];
    if (!window.__missavWatchNextObserver) {
      // A late response or a reordered grid must wake the native view even after polling stops.
      const hasWatchLink = node => node.nodeType === Node.ELEMENT_NODE &&
        (node.matches(watchSelector) || !!node.querySelector(watchSelector));
      let timer;
      const observer = new MutationObserver(changes => {
        if (timer || !changes.some(change => change.type === "attributes" ?
          hasWatchLink(change.target) || watchSlots.some(slot => change.oldValue?.endsWith(slot)) :
          [...change.addedNodes, ...change.removedNodes].some(hasWatchLink))) return;
        timer = setTimeout(() => {
          timer = null;
          window.webkit?.messageHandlers?.filmRecommendations?.postMessage(location.pathname);
        }, 150);
      });
      observer.observe(document.documentElement, {subtree: true, childList: true, attributes: true,
        attributeFilter: ["href"], attributeOldValue: true});
      window.__missavWatchNextObserver = observer;
    }
  }
  const candidates = watchLinks.length ? watchLinks.map(link => {
    const card = link.closest(".thumbnail") || link;
    return {img: card.querySelector("img"), link, key: pathKey(local(link)), card};
  }) : Array.from(covers, ([img, cover]) => ({img, ...cover}));
  const resultScope = searchGrid || searchSection;
  for (const {img, link, key, card} of candidates) {
    if (resultScope && !resultScope.contains(link)) continue;
    if (mode === "home" && !inRecommendations(img)) continue;
    const tile = card || img.closest(".thumbnail, article, [data-video-id]");
    const page = local(link);
    if (!page) continue;
    page.hash = "";
    if (items.has(page.href) || (!card && pathKey(page) === pathKey(location))) continue;
    if (detailPage && !card && (!isRelatedCard(img) || !visible(img))) continue;
    const slug = page.pathname.split("/").filter(Boolean).pop() || "";
    if ((card || isSearch || isTagListing) && (!slug || /^(?:undefined|null)$/i.test(slug))) continue;
    if (!tile && !/^(?=.*\d)[a-z\d]+(?:[-_][a-z\d]+)+$/i.test(slug)) continue;
    if (taxonomy.test(page.pathname) || /\/(makers|series|labels|directors|search)(\/|$)/i.test(page.pathname)) continue;
    const container = card || cardFor(img, link, key);
    if (!shown(container)) continue;
    const metadata = cardMetadata(container, img, link, key, slug.toUpperCase());
    const image = img && url(img.dataset.src || img.dataset.original || img.dataset.lazySrc ||
      img.dataset.srcset?.split(",")[0]?.trim().split(/\s/)[0] || img.currentSrc || img.getAttribute("src"));
    const heading = headings.filter(h => !container.contains(h) && (h.compareDocumentPosition(link) & Node.DOCUMENT_POSITION_FOLLOWING)).pop();
    const group = compact(heading?.textContent).replace(/(?:更多|查看全部|view all)\s*$/i, "").trim();
    const film = {
      url: page.href, ...metadata, cover: image?.href || null, preview: previewURL(container), group: detailPage ? "相关推荐" : group || "首页影片"
    };
    items.set(page.href, film);
  }
  if (detailPage) {
    const actors = new Map(), tags = new Map();
    const actorLabel = /^(?:演[员員]|女[优優]|出演者|cast|performers?|actress(?:es)?|actors?)$/i;
    const tagLabel = /^(?:[标標][签籤]|分[类類]|[类類][型別]|ジャンル|genres?|tags?|categor(?:y|ies)|labels?)$/i;
    const actorPath = /\/(?:actress(?:es)?|actors?|performers?)\/(?!rankings?\/?$)[^/]+\/?$/i;
    const tagPath = /\/(?:genres?|tags?|categor(?:y|ies)|labels?)\/[^/]+\/?$/i;
    // A field owns only its adjacent values. The same collection URLs also occur in site menus.
    function fieldLinks(label) {
      const keyCell = label.closest("dt,th");
      if (keyCell) {
        const cell = keyCell.nextElementSibling;
        return cell?.matches(keyCell.matches("dt") ? "dd" : "td") ? [...cell.querySelectorAll("a[href]")] : [];
      }
      const links = [];
      function readValue(node) {
        if (node.nodeType === Node.COMMENT_NODE) return true;
        if (node.nodeType === Node.TEXT_NODE) return /^[\s:：,，、/]*$/.test(node.textContent);
        if (node.matches("a[href]")) { links.push(node); return true; }
        return node.matches("span,div,b,strong,em") && [...node.childNodes].every(readValue);
      }
      let value = label.firstElementChild ? label.firstChild.nextSibling : label.nextSibling;
      while (value && readValue(value)) {
        value = value.nextSibling;
      }
      return links;
    }
    if (filmHeading) for (const label of root.querySelectorAll("div,span,p,li,dt,th,label,strong,b")) {
      const firstText = label.firstChild;
      if (firstText?.nodeType !== Node.TEXT_NODE) continue;
      const key = compact(firstText.textContent).replace(/\s*[:：]$/, "");
      const group = actorLabel.test(key) ? actors : tagLabel.test(key) ? tags : null;
      if (!group || !inFilm(label) || label.closest('a[href],.thumbnail,[data-video-id]') || isRelatedCard(label)) continue;
      for (const a of fieldLinks(label)) {
        const u = local(a);
        if (!u || (u.pathname === location.pathname && u.search === location.search)) continue;
        if (!(group === actors ? actorPath : tagPath).test(u.pathname) && !/\/search(?:\/|$)/i.test(u.pathname)) continue;
        const name = compact(a.textContent || a.title || a.querySelector("img")?.alt);
        if (!name || name.length > 100) continue;
        u.hash = "";
        group.set(u.href, {name, url: u.href});
      }
    }
    const recognized = actors.size || tags.size || items.size || root.querySelector("video, #player, [data-player], .plyr") ||
      (root.querySelector("h1") && document.querySelector('meta[property="og:type"][content^="video"]'));
    const title = filmTitle([visibleText(filmHeading), document.querySelector('meta[property="og:title"]')?.content]);
    if (recognized && !items.size) {
      const opened = window.__missavOpenedRelatedTabs ??= new WeakSet();
      const control = !watchLinks.length && relatedControls.find(c => shown(c) && !opened.has(c) &&
        (!c.hasAttribute("href") || c.matches('a[href^="#"]') || /^javascript:\s*(?:;|void\s*\(0\);?)?$/i.test(c.getAttribute("href"))) &&
        c.getAttribute("aria-selected") !== "true" && !c.disabled && !c.closest("form"));
      if (control) {
        opened.add(control);
        control.click();
      }
      // The mobile page can defer the recommendation grid until it approaches the viewport.
      const target = watchLinks[0]?.closest(".thumbnail") || watchLinks[0] || [...panels].find(shown) || relatedHeadings.find(shown) ||
        (root === document.body ? root.querySelector("footer") : root.lastElementChild);
      target?.scrollIntoView({block: "start"});
    }
    return JSON.stringify({films: [...items.values()], detail: recognized ?
      {title, actors: [...actors.values()], tags: [...tags.values()], hasRelatedSection: !!(watchLinks.length || relatedHeadings.length || panels.size)} : null});
  }
  const feeds = new Map();
  for (const a of links) {
    const u = local(a), name = compact(a.textContent || a.title);
    if (!u || !name || name.length > 24) continue;
    if (/\/(?:new|today-hot|weekly-hot|monthly-hot|actresses|genres)\/?$/i.test(u.pathname))
      feeds.set(u.href, {name, url: u.href});
  }
  const form = input?.form, action = url(form?.getAttribute("action"));
  const hasSearch = form?.method.toLowerCase() === "get" && action?.origin === location.origin &&
    /\/search(?:\/|$)/i.test(action.pathname) && input.name && !form.hasAttribute("onsubmit");
  const main = document.querySelector("main") || document.body;
  const empty = !isSearch && !isTagListing && !items.size && taxonomy.test(location.pathname) &&
    /没有.{0,10}(?:结果|影片)|沒有.{0,10}(?:結果|影片)|未找到|找不到|无搜索结果|no (?:videos?|results?)|0 (?:results|videos)/i.test(main.innerText);
  // Completed searches can contain only a blank promotional tile and no empty-state text.
  // Leave partial pages, challenges and delayed film cards in the loading path.
  let emptyResults = false;
  if (resultHeading && !items.size && document.readyState === "complete") {
    const scope = searchSection || main;
    const busy = [...scope.querySelectorAll('[aria-busy=true],[role=progressbar],.animate-spin')].some(visible);
    const emptyMessage = /^(?:(?:未有|[没沒]有|[暂暫]?[无無])(?:[记記纪紀][录錄]|[资資]料)|(?:没有|沒有|未找到|找不到|無|无).{0,24}(?:[结結]果|影片)|no (?:search )?(?:results|videos|records)(?: found)?|0 results)[。.!！]?$/i;
    const explicit = [...scope.querySelectorAll('p,span,div,[role=status]')].some(el =>
      !el.childElementCount && !el.closest("h1,header,footer,nav,form") && visible(el) && emptyMessage.test(compact(el.textContent)));
    const hasResultLink = searchGrid && [...searchGrid.querySelectorAll("a[href]")].some(a => {
      const target = local(a);
      return target && listPath(target) !== listPath(location) && !/\/(?:undefined|null)\/?$/.test(target.pathname);
    });
    emptyResults = !busy && (explicit || !!searchGrid && !hasResultLink);
  }
  if (recommendationHeading && !items.size) recommendationHeading.scrollIntoView({block: "start"});
  const noRecommendations = recommendationHeading && !items.size &&
    [...root.querySelectorAll("p,span,div")].some(el => !el.childElementCount && inRecommendations(el) && visible(el) &&
      /^(?:暂无推荐(?:影片)?|暫無推薦(?:影片)?|没有推荐影片|沒有推薦影片|no recommendations)[。.!！]?$/i.test(compact(el.textContent)));
  const home = mode === "home" ? {found: !!recommendationHeading, more: !!moreControl, busy: recommendationBusy, empty: !!noRecommendations} : undefined;
  return JSON.stringify({films: [...items.values()], home, feeds: [...feeds.values()], empty, emptyResults, next: nextPage(),
    controls: mode === "listing" ? listingControls() : undefined,
    searchAction: hasSearch ? action.href : null, searchField: hasSearch ? input.name : null});
})
