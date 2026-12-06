from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from string import Template
from urllib.parse import parse_qs, urlsplit


class FixtureHandler(SimpleHTTPRequestHandler):
    def send_html(self, body):
        data = body.encode("utf-8")
        self.send_response(200)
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
        if url.path == "/hanime/search":
            keyword = params.get("query", [""])[0]
            if keyword.casefold() not in ("", "color", "色彩") and "tags[]" not in params:
                return self.send_html('<main class="content-padding-new">沒有找到影片</main>')
            return self.send_html((folder / "search.html").read_text(encoding="utf-8"))
        if url.path == "/hanime/watch":
            film_id = params.get("v", [""])[0]
            names = {"101": "A", "102": "B"}
            if film_id not in names:
                return self.send_error(404)
            template = Template((folder / "watch.html").read_text(encoding="utf-8"))
            return self.send_html(template.substitute(id=film_id, name=names[film_id]))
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


if __name__ == "__main__":
    folder = Path(__file__).resolve().with_name("Fixtures")
    server = ThreadingHTTPServer(("127.0.0.1", 8931), partial(FixtureHandler, directory=str(folder)))
    server.playback_event = b"waiting"
    server.serve_forever()
