from functools import partial
from http.server import SimpleHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path


class FixtureHandler(SimpleHTTPRequestHandler):
    def do_POST(self):
        if self.path != "/playback-event":
            return self.send_error(404)
        length = min(512, int(self.headers.get("Content-Length", "0")))
        self.server.playback_event = self.rfile.read(length)
        self.send_response(204)
        self.end_headers()

    def do_GET(self):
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
