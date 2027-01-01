"""Stands in for the release page. releases.py <folder>: writes its port to <folder>/port and each request to
<folder>/asked. <folder>/<case>/version has the newest version and <folder>/<case>/PickProfile.dmg the download,
of which only half is sent when <folder>/<case>/cut exists."""
import http.server, pathlib, sys

root = pathlib.Path(sys.argv[1])


class Page(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        with open(root / "asked", "a") as f:
            f.write(f"{self.path} {self.headers.get('User-Agent')}\n")
        case, _, rest = self.path[1:].partition("/")
        here = root / case
        if rest == "latest" and (here / "version").exists():
            self.send_response(302)
            self.send_header("Location", f"http://{self.headers['Host']}/{case}/tag/v{(here / 'version').read_text().strip()}")
            self.end_headers()
        elif rest.startswith("download/") and (here / "PickProfile.dmg").exists():
            body = (here / "PickProfile.dmg").read_bytes()
            self.send_response(200)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body[: len(body) // 2] if (here / "cut").exists() else body)
        else:
            self.send_error(404)

    def log_message(self, *_):
        pass


server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Page)
(root / "port.new").write_text(str(server.server_port))
(root / "port.new").rename(root / "port")
server.serve_forever()
