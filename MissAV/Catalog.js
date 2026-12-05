(() => {
  const visible = el => !!(el.offsetWidth || el.offsetHeight || el.getClientRects().length);
  const gates = document.querySelectorAll('dialog[open], [role="dialog"], .fixed.inset-0, #challenge-running');
  if ([...gates].some(el => visible(el) && /18|age|年龄|年齡|verify|验证|驗證/i.test(el.textContent))) return "[]";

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
      url: page.href, title, cover: image?.href || null, duration, group: group || "首页影片"
    });
  }
  return JSON.stringify([...items.values()]);
})()
