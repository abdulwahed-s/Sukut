"""Test web server with byte ranges, which Safari needs for video.
Port 8765 serves the pages. Port 8766 serves the same files without permission for other sites to read them."""
import http.server, os, re, sys, threading
from functools import partial

class Handler(http.server.SimpleHTTPRequestHandler):
    protocol_version = "HTTP/1.1"
    def log_message(self, *_): pass
    def do_GET(self):
        path = self.translate_path(self.path)
        if not os.path.isfile(path): return self.send_error(404)
        size = os.path.getsize(path); start, end = 0, size - 1; m = re.fullmatch(r"bytes=(\d+)-(\d*)", self.headers.get("Range", ""))
        if m: start = int(m[1]); end = min(end, int(m[2] or end))
        if start > end: return self.send_error(416)
        self.send_response(206 if m else 200); self.send_header("Content-Type", self.guess_type(path)); self.send_header("Accept-Ranges", "bytes"); self.send_header("Cache-Control", "no-store")
        if m: self.send_header("Content-Range", f"bytes {start}-{end}/{size}")
        self.send_header("Content-Length", str(end - start + 1)); self.end_headers()
        try:
            with open(path, "rb") as f:
                f.seek(start); left = end - start + 1
                while left > 0:
                    part = f.read(min(65536, left)); self.wfile.write(part); left -= len(part)
        except OSError: pass

class Server(http.server.ThreadingHTTPServer):
    def handle_error(self, *_): pass  # a page closed its connection

if __name__ == "__main__":
    folder = os.path.join(os.path.dirname(os.path.abspath(__file__)), "pages")
    for port in (8765, 8766): threading.Thread(target=Server(("127.0.0.1", port), partial(Handler, directory=folder)).serve_forever, daemon=port == 8765).start()
