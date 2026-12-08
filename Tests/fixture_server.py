from functools import partial
from html import escape
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
from string import Template
from urllib.parse import parse_qs, urlsplit


def verification_page(body):
    # A completed challenge can leave its hidden markup in the same document.
    dialog = '<dialog open id="challenge-stage">年齡驗證<button onclick="this.parentElement.close()">确认访问</button></dialog>'
    return body.replace("</html>", dialog + "</html>")


class FixtureHandler(SimpleHTTPRequestHandler):
    def send_head(self):
        if urlsplit(self.path).path == "/media/denied.m3u8":
            return self.send_error(403)
        return super().send_head()

    def send_html(self, body, status=200):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "text/html; charset=utf-8")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def send_test_video(self):
        data = Path(self.directory, "media/seek.mp4").read_bytes()
        start, end = 0, len(data) - 1
        byte_range = self.headers.get("Range")
        if byte_range:
            unit, _, offsets = byte_range.partition("=")
            first, _, last = offsets.partition("-")
            if unit != "bytes" or not first.isdigit() or (last and not last.isdigit()):
                return self.send_error(416)
            start = int(first)
            end = min(end, int(last)) if last else end
            if start > end:
                return self.send_error(416)
        self.send_response(206 if byte_range else 200)
        if byte_range:
            self.send_header("Content-Range", f"bytes {start}-{end}/{len(data)}")
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Type", "video/mp4")
        self.send_header("Content-Length", str(end - start + 1))
        self.end_headers()
        self.wfile.write(data[start:end + 1])

    def do_POST(self):
        if self.path == "/jm/ajax/album_pagination":
            data = parse_qs(self.rfile.read(int(self.headers["Content-Length"])).decode())
            if data.get("video_id") != ["82"]:
                return self.send_error(404)
            page = data.get("page", ["1"])[0]
            rows = {"1": ("愿意再读", "河边"), "2": ("第二条评论", "读者")}
            body, author = rows.get(page, ("", ""))
            html = (f'<div class="timeline" data-cid="{page}"><b class="timeline-username">{author}</b>'
                    f'<span class="timeline-content">{body}</span></div>') if body else ""
            return self.send_html(json.dumps({"code": html, "has_more": page == "1"}))
        if self.path != "/playback-event":
            return self.send_error(404)
        length = min(512, int(self.headers.get("Content-Length", "0")))
        self.server.playback_event = self.rfile.read(length)
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
        url = urlsplit(self.path)
        params = parse_qs(url.query)
        folder = Path(self.directory, "hanime")
        if url.path in ("/media/albums/82_3x4.jpg", "/media/albums/41_3x4.jpg"):
            self.path = "/poster.svg"
            return super().do_GET()
        if url.path.startswith("/jm/"):
            return self.send_comic(url.path, params)
        if url.path == "/hanime/search":
            keyword = params.get("query", [""])[0]
            if keyword.casefold() not in ("", "color", "色彩") and "tags[]" not in params:
                return self.send_html('<main class="content-padding-new">沒有找到影片</main>')
            body = (folder / "search.html").read_text(encoding="utf-8")
            if keyword:
                return self.send_html(body)
            genre = params.get("genre", ["全部"])[0]
            sort = params.get("sort", ["最新上市"])[0]
            page = params.get("page", ["1"])[0]
            if not page.isascii() or not page.isdigit() or len(page) > 2 or not 1 <= int(page) <= 3:
                return self.send_error(404)
            options = """<form action="search"><select name="genre"><option>3DCG</option><option>MMD</option></select>
                <select name="sort"><option>最新上市</option><option>觀看次數</option></select>
                <input name="page" type="number" max="3"></form>"""
            # The test can jump to any page. Only page 2 advertises a continuation.
            next_link = '<a href="?page=3">3</a>' if page == "2" else ""
            pages = f'<nav class="pagination"><a href="?page=1">1</a>{next_link}</nav>'
            body = body.replace("</main>", options + pages + "</main>")
            body = body.replace("色彩样片 A", escape(f"{genre} {sort} 第{page}页"))
            if genre == "MMD":
                body = body.replace("v=101", "v=103")
            if page != "1":
                body = body.replace("v=101", f"v={page}01").replace("v=102", f"v={page}02")
            if genre == "3DCG" and sort == "觀看次數" and page == "1":
                return self.send_html(verification_page(body), status=403)
            return self.send_html(body)
        if url.path == "/hanime/watch":
            film_id = params.get("v", [""])[0]
            names = {"101": "A", "102": "B", "103": "C"}
            if film_id not in names:
                return self.send_error(404)
            template = Template((folder / "watch.html").read_text(encoding="utf-8"))
            body = template.substitute(id=film_id, name=names[film_id])
            if film_id == "103":
                return self.send_html(verification_page(body), status=403)
            return self.send_html(body)
        if url.path == "/media/seek.mp4":
            return self.send_test_video()
        if self.path != "/playback-event":
            return super().do_GET()
        event = self.server.playback_event
        self.send_response(200)
        self.send_header("Content-Type", "text/plain; charset=utf-8")
        self.send_header("Cache-Control", "no-store")
        self.send_header("Content-Length", str(len(event)))
        self.end_headers()
        self.wfile.write(event)

    def send_comic(self, path, params):
        category = path.removeprefix("/jm/albums/")
        if path.startswith("/jm/albums/") and category in ("doujin", "single", "short", "hanman", "meiman", "another"):
            page = params.get("page", ["1"])[0]
            book = "82" if page == "1" else "41"
            next_link = '<a rel="next" href="?page=2">下一页</a>' if page == "1" else ""
            controls = ('<div class="dropdown-menu"><a href="?o=mr">最新</a><a href="?o=mv">热门</a>'
                        '<a href="?o=tf">最多愛心</a></div>'
                        '<div class="dropdown-menu"><a href="?t=m">時間 本月</a><a href="?t=w">時間 這週</a>'
                        '<a href="?t=t">時間 今天</a><a href="?t=a">全部</a></div>'
                        '<ul class="pagination"><li><a rel="last" href="?page=2">末页</a></li></ul>')
            return self.send_html(f'<main class="thumb-overlay-albums"><a href="/jm/album/{book}">'
                                  f'<img alt="{category} 样本 {book}" src="/poster.svg"></a></main>{next_link}{controls}')
        if path in ("/jm/", "/jm/albums", "/jm/search/photos"):
            return self.send_html("""<main class="thumb-overlay-albums">
                <a href="/jm/album/139628"><span></span></a>
                <a href="/jm/album/82"><img alt="隨便看" src="/poster.svg?random-icon"></a>
                <a href="/jm/album/82"><img alt="城市漫步" src="/poster.svg"></a>
                <a href="/jm/album/41"><img alt="山顶" src="/poster.svg"></a></main>""")
        if path == "/jm/album/82":
            return self.send_html("""<h1 id="book-name">城市漫步</h1>
                <div class="thumb-overlay"><img src="/poster.svg?ad"></div>
                <img id="album_photo_cover" src="/media/photos/97/00001.webp">
                <meta property="og:image" content="/media/photos/97/00001.webp">
                <a href="/jm/album/41"><img alt="山顶" src="/media/albums/41_3x4.jpg?only=41"></a>
                <div id="intro-block"><span data-type="author"><a>林舟</a><a>晴川</a></span>
                <span data-type="tags"><a>旅行</a><a>日常</a></span><h2>敘述：沿河散步的故事。</h2></div>
                <div class="episode">
                <a href="/jm/photo/53"><h3>第二话 广场</h3></a>
                <a href="/jm/photo/97"><h3>第一话 河边</h3></a></div>""")
        if path == "/jm/album/41":
            return self.send_html("""<h1 id="book-name">山顶</h1>
                <div class="read-block"><a href="/jm/photo/41">开始阅读</a></div>""")
        if path in ("/jm/photo/97", "/jm/photo/53", "/jm/photo/41"):
            pages = "".join(f'<div class="scramble-page"><img data-page="{n}" '
                            f'alt="测试页 {n + 1}" src="/poster.svg" width="300" height="900"></div>' for n in range(4))
            return self.send_html('<meta name="viewport" content="width=device-width, initial-scale=1">'
                                  '<header>网站导航</header><main style="max-width:450px;margin:40px auto">'
                                  '<div class="scramble-page thewayhome"><img src="/poster.svg"></div>'
                                  + pages + '<aside>推荐</aside></main><footer>评论</footer>')
        return self.send_error(404)


if __name__ == "__main__":
    folder = Path(__file__).resolve().with_name("Fixtures")
    server = ThreadingHTTPServer(("127.0.0.1", 8931), partial(FixtureHandler, directory=str(folder)))
    server.playback_event = b"waiting"
    server.serve_forever()
