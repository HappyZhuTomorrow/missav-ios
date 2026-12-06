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
      if (u.href !== current.href) return u.href;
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
    return JSON.stringify({films: [], directory: [...entries.values()].filter(e => e.name), empty, next: nextPage()});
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
  const relatedMarker = '[id*="related" i], [class~="related"], [class*="related-video" i], [data-section="related"], [aria-labelledby*="related" i], [id*="recommend" i], [data-section*="recommend" i], [x-data^="related" i], [x-data^="recommend" i]';
  const relates = /相[关關]推[荐薦]|(?:相[关關]|相似|類似|类似|推[荐薦]|関連|おすすめ).{0,8}(?:影片|视频|視頻|内容|內容|作品|動画)|猜你喜[欢歡]|(?:你|您)可能.{0,4}喜[欢歡]|看[过過].{0,12}也(?:看|喜)|related|similar (?:videos|movies)|recommendations|you (?:may|might) also like|おすすめ動画|관련\s*영상/i;
  const controls = '[role=tab], button, a[href^="#"]';
  const headingOrControl = 'h2,h3,h4,[role=heading],' + controls;
  const relatedHeadings = detailPage ? [...document.querySelectorAll(headingOrControl + ',strong,span,div,p')].filter(h => {
    if (h.closest('header,footer,.thumbnail,article a[href]') ||
        h.parentElement?.closest(headingOrControl + ',a[href]') ||
        (h.childElementCount && !h.matches(headingOrControl))) return false;
    const label = compact(h.textContent);
    return label.length < 65 && (relates.test(label) || /^(?:推[荐薦]|为你推荐|為你推薦|猜你喜欢|猜你喜歡)$/.test(label));
  }) : [];
  const relatedControls = relatedHeadings.filter(h => h.matches(controls));
  const panels = detailPage ? [...document.querySelectorAll(relatedMarker)] : [];
  for (const control of relatedControls) {
    const id = control.getAttribute("aria-controls") || control.hash?.slice(1);
    const panel = id && document.getElementById(id);
    if (panel) panels.push(panel);
  }
  function isRelatedCard(el) {
    if (panels.some(panel => panel.contains(el))) return true;
    return relatedHeadings.some(h => {
      if (h.matches(controls) && (h.hasAttribute("aria-controls") || h.hash)) return false;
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
    const thumb = img.closest(".thumbnail");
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
      img.alt, ...anchors.map(a => a.title || a.getAttribute("aria-label"))].filter(value => compact(value).toUpperCase() !== code));
    return {title: title || code, badges: [...badges], duration};
  }
  for (const [img, {link, key}] of covers) {
    if (mode === "home" && !inRecommendations(img)) continue;
    const tile = img.closest(".thumbnail, article, [data-video-id]");
    const page = url(link?.getAttribute("href"));
    if (!onSite(page) || pathKey(page) === pathKey(location)) continue;
    if (detailPage && !isRelatedCard(img)) continue;
    const slug = page.pathname.split("/").filter(Boolean).pop() || "";
    if (!tile && !/^(?=.*\d)[a-z\d]+(?:[-_][a-z\d]+)+$/i.test(slug)) continue;
    if (taxonomy.test(page.pathname) || /\/(makers|series|labels|directors|search)(\/|$)/i.test(page.pathname)) continue;
    const container = cardFor(img, link, key);
    if (!shown(container)) continue;
    const metadata = cardMetadata(container, img, link, key, slug.toUpperCase());
    page.hash = "";
    const image = url(img.dataset.src || img.dataset.original || img.dataset.lazySrc ||
      img.dataset.srcset?.split(",")[0]?.trim().split(/\s/)[0] || img.currentSrc || img.getAttribute("src"));
    const heading = headings.filter(h => !container.contains(h) && (h.compareDocumentPosition(link) & Node.DOCUMENT_POSITION_FOLLOWING)).pop();
    const group = compact(heading?.textContent).replace(/(?:更多|查看全部|view all)\s*$/i, "").trim();
    const film = {
      url: page.href, ...metadata, cover: image?.href || null, preview: previewURL(container), group: group || "首页影片"
    };
    if (!items.has(page.href)) items.set(page.href, film);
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
    const title = filmTitle([...root.querySelectorAll("h1")].map(visibleText).concat(
      document.querySelector('meta[property="og:title"]')?.content));
    if (recognized && !items.size) {
      const opened = window.__missavOpenedRelatedTabs ??= new WeakSet();
      const control = relatedControls.find(c => shown(c) && !opened.has(c) &&
        c.getAttribute("aria-selected") !== "true" && !c.disabled && !c.closest("form"));
      if (control) {
        opened.add(control);
        control.click();
      }
      // The mobile page can defer the recommendation grid until it approaches the viewport.
      const target = panels.find(shown) || relatedHeadings.find(shown) ||
        (root === document.body ? root.querySelector("footer") : root.lastElementChild);
      target?.scrollIntoView({block: "start"});
    }
    return JSON.stringify({films: [...items.values()], detail: recognized ?
      {title, actors: [...actors.values()], tags: [...tags.values()], hasRelatedSection: !!(relatedHeadings.length || panels.length)} : null});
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
  if (recommendationHeading && !items.size) recommendationHeading.scrollIntoView({block: "start"});
  const noRecommendations = recommendationHeading && !items.size &&
    [...root.querySelectorAll("p,span,div")].some(el => !el.childElementCount && inRecommendations(el) && visible(el) &&
      /^(?:暂无推荐(?:影片)?|暫無推薦(?:影片)?|没有推荐影片|沒有推薦影片|no recommendations)[。.!！]?$/i.test(compact(el.textContent)));
  const home = mode === "home" ? {found: !!recommendationHeading, more: !!moreControl, busy: recommendationBusy, empty: !!noRecommendations} : undefined;
  return JSON.stringify({films: [...items.values()], home, feeds: [...feeds.values()], empty, next: nextPage(),
    searchAction: hasSearch ? action.href : null, searchField: hasSearch ? input.name : null});
})
