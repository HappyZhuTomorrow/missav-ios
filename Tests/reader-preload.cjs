// Run with playwright-core on NODE_PATH and the corresponding desktop browser installed.
const assert = require("node:assert/strict");
const fs = require("node:fs");
const http = require("node:http");
const path = require("node:path");
const { chromium, webkit } = require("playwright-core");

const script = fs.readFileSync(path.join(__dirname, "../MissAV/JMComic.js"), "utf8");
const pending = new Map();
const requests = [];
const held = new Set([1, 7, 9]);
let failLast = true;
const svg = '<svg xmlns="http://www.w3.org/2000/svg" width="320" height="640"><rect width="320" height="640" fill="tan"/></svg>';
const pixel = "data:image/gif;base64,R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7";
const slots = Array.from({ length: 12 }, (_, i) => {
  const img = `<img id="album_photo_${i + 1}" data-page="${i + 1}" width="320" height="640" src="${pixel}" data-original="/img/${i + 1}">`;
  return i === 2 ? img : `<div class="scramble-page">${img}</div>`;
}).join("");
const html = `<meta name="viewport" content="width=device-width"><main>${slots}</main><script>
  const observer = new IntersectionObserver(entries => {
    for (const entry of entries) if (entry.isIntersecting) {
      entry.target.src = entry.target.dataset.original;
      observer.unobserve(entry.target);
    }
  });
  document.querySelectorAll('img').forEach(img => observer.observe(img));
</script>`;

function sendImage(response, short = false) {
  response.writeHead(200, { "Content-Type": "image/svg+xml", "Cache-Control": "public, max-age=3600" });
  response.end(short ? svg.replace('height="640"', 'height="90"') : svg);
}
function release(id) {
  held.delete(id);
  for (const response of pending.get(id) ?? []) sendImage(response);
  pending.delete(id);
}
const server = http.createServer((req, res) => {
  const match = req.url.match(/^\/img\/(\d+)(\?short)?$/);
  if (!match) {
    res.writeHead(200, { "Content-Type": "text/html" });
    return res.end(req.url.endsWith("?short") ? html.replaceAll('height="640"', 'height="90"')
      .replace(/data-original="(\/img\/\d+)"/g, 'data-original="$1?short"') : html);
  }
  const id = Number(match[1]);
  if (match[2]) return sendImage(res, true);
  requests.push(id);
  if (id === 12 && failLast) { res.writeHead(503); return res.end(); }
  if (!held.has(id)) return sendImage(res);
  if (!pending.has(id)) pending.set(id, []);
  pending.get(id).push(res);
});

async function run() {
  await new Promise(resolve => server.listen(0, "127.0.0.1", resolve));
  const engine = process.argv[2] === "chromium" ? chromium : webkit;
  let browser;
  try {
    browser = await engine.launch({ executablePath: engine === chromium ? process.env.CHROME_PATH : undefined });
    const page = await browser.newPage({ viewport: { width: 390, height: 640 }, reducedMotion: "reduce" });
    const errors = [];
    page.on("pageerror", err => errors.push(err.message));
    await page.addInitScript({ content: 'window.webkit={messageHandlers:{jmComic:{postMessage(){}}}};\n' + script });
    await page.goto(`http://127.0.0.1:${server.address().port}/photo/101`, { waitUntil: "domcontentloaded" });
    const slot = n => page.locator(`#album_photo_${n}`).locator('xpath=self::*[not(parent::div)] | parent::div');
    const indicator = n => slot(n).locator('xpath=preceding-sibling::*[1][@data-jm-part="placeholder"]');
    const waitRequest = async n => {
      for (let attempt = 0; attempt < 100 && !requests.includes(n); attempt++) {
        await new Promise(resolve => setTimeout(resolve, 50));
      }
      assert.ok(requests.includes(n), `missing request for page ${n}`);
    };
    const jump = n => page.evaluate(n => window.jmReader.jump(n), n);
    await indicator(1).waitFor({ state: "visible" });
    assert.ok(await indicator(1).evaluate(el => el.clientHeight > 100 &&
      getComputedStyle(el, "::before").animationName === "none"));
    await page.emulateMedia({ reducedMotion: "no-preference" });
    assert.equal(await indicator(1).evaluate(el => getComputedStyle(el, "::before").animationName), "jm-spin");
    await waitRequest(4);
    assert.ok(!requests.includes(5), "initial preload exceeded the next three pages");
    release(1);
    await indicator(1).waitFor({ state: "detached" });
    await slot(2).evaluate(el => el.scrollIntoView());
    await waitRequest(5);
    await indicator(2).waitFor({ state: "detached" });
    assert.equal(requests.filter(id => id === 2).length, 1, "visible page should reuse the preloaded response");
    await slot(3).evaluate(el => el.scrollIntoView());
    await indicator(3).waitFor({ state: "detached" });
    await jump(7);
    await waitRequest(7);
    await jump(9);
    await waitRequest(9);
    await indicator(9).waitFor({ state: "visible" });
    release(7);
    await new Promise(resolve => setTimeout(resolve, 440));
    assert.ok(!requests.includes(8) && !requests.includes(10), "stale jump or lookahead overtook the destination");
    release(9);
    await indicator(9).waitFor({ state: "detached" });
    await waitRequest(12);
    assert.ok(requests.includes(10) && requests.includes(11));
    await jump(12);
    const retry = indicator(12);
    await page.waitForFunction(() => [...document.querySelectorAll('[data-jm-part="placeholder"]:enabled')]
      .some(el => el.nextElementSibling?.querySelector('[data-page="12"]')));
    failLast = false;
    await retry.click();
    await retry.waitFor({ state: "detached" });
    await slot(12).evaluate(el => {
      window.lastSlot = el;
      const canvas = document.createElement("canvas");
      canvas.width = 320; canvas.height = 640;
      el.replaceChildren(canvas);
    });
    await page.waitForFunction(() => window.lastSlot.hasAttribute("data-jm-waiting"));
    await page.evaluate(() => window.lastSlot.firstElementChild.getContext("2d").fillRect(0, 0, 320, 640));
    await page.waitForFunction(() => !window.lastSlot.hasAttribute("data-jm-waiting"));
    await page.goto(`http://127.0.0.1:${server.address().port}/photo/102?short`, { waitUntil: "domcontentloaded" });
    await page.waitForFunction(() => {
      const pages = [...document.querySelectorAll("img[data-page]")].map(img => img.closest(".scramble-page") || img);
      const onscreen = pages.filter(el => el.getBoundingClientRect().top < innerHeight);
      return document.documentElement.dataset.jmSurface === "reader" && onscreen.length >= 5 &&
        onscreen.every(el => !el.hasAttribute("data-jm-waiting"));
    });
    assert.deepEqual(errors, []);
    console.log("PASS: bounded lookahead, scroll, bare image, superseded jump, target-first requests, animated and reduced-motion placeholders, retry and delayed canvas paint");
  } finally {
    for (const id of held) release(id);
    await browser?.close();
    server.close();
  }
}
run().catch(error => { console.error(error); process.exitCode = 1; });
