"""Fake registry/OSV/release server for aa-vapt tests (stdlib only).

Usage: python3 fake_server.py FIXTURE_HTTP_DIR PORT_FILE
Routes (by first path segment):
  /npm/<name>                 fixtures/http/npm/<name>     (also @scope%2fname)
  /osv/v1/vulns/<id>          fixtures/http/osv/v1/vulns/<id>.json
  /osv/v1/query, querybatch   POST: matches purl or package against the vulns directory
  /osvbucket/<eco>/<id>.json  fixtures/http/osvbucket/...
  /<other>/...                fixtures/http/<other>/... (raw files); 404 when missing
"""
import http.server, json, os, sys, urllib.parse

ROOT = sys.argv[1]


def vulns_for(purl=None, eco=None, name=None):
    out = []
    d = os.path.join(ROOT, "osv", "v1", "vulns")
    if purl:
        t, rest = purl[4:].split("?", 1)[0].split("/", 1)
        if "@" in rest.split("/")[-1]:
            rest = rest.rsplit("@", 1)[0]
        eco = {"npm": "npm", "pypi": "PyPI", "cargo": "crates.io", "golang": "Go", "gem": "RubyGems", "maven": "Maven"}.get(t, t)
        name = urllib.parse.unquote(rest)
    for f in sorted(os.listdir(d)):
        doc = json.load(open(os.path.join(d, f)))
        for a in doc.get("affected", []):
            p = a.get("package", {})
            if p.get("ecosystem") == eco and p.get("name") == name:
                out.append(doc)
                break
    return out


class H(http.server.BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def send(self, code, body, ctype="application/json"):
        if isinstance(body, (dict, list)):
            body = json.dumps(body)
        if isinstance(body, str):
            body = body.encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_HEAD(self):
        self.do_GET()

    def do_GET(self):
        path = urllib.parse.unquote(urllib.parse.urlparse(self.path).path)
        parts = [p for p in path.split("/") if p]
        if not parts:
            return self.send(404, {"error": "not found"})
        if parts[0] == "osv" and parts[1:3] == ["v1", "vulns"]:
            f = os.path.join(ROOT, "osv", "v1", "vulns", parts[3] + ".json")
        else:
            f = os.path.join(ROOT, *parts)
        f = os.path.normpath(f)
        if not f.startswith(os.path.normpath(ROOT)) or not os.path.isfile(f):
            return self.send(404, {"error": "not found"})
        data = open(f, "rb").read()
        ctype = "application/json" if data[:1] in (b"{", b"[") else "application/octet-stream"
        self.send(200, data, ctype)

    def do_POST(self):
        path = urllib.parse.urlparse(self.path).path
        n = int(self.headers.get("Content-Length") or 0)
        req = json.loads(self.rfile.read(n) or b"{}")
        if path == "/osv/v1/query":
            pk = req.get("package", {})
            vs = vulns_for(pk.get("purl"), pk.get("ecosystem"), pk.get("name"))
            return self.send(200, {"vulns": vs} if vs else {})
        if path == "/osv/v1/querybatch":
            res = []
            for q in req.get("queries", []):
                pk = q.get("package", {})
                vs = vulns_for(pk.get("purl"), pk.get("ecosystem"), pk.get("name"))
                res.append({"vulns": [{"id": v["id"], "modified": v.get("modified")} for v in vs]} if vs else {})
            return self.send(200, {"results": res})
        return self.send(404, {"error": "not found"})


srv = http.server.ThreadingHTTPServer(("127.0.0.1", 0), H)
with open(sys.argv[2], "w") as fh:
    fh.write(str(srv.server_address[1]))
srv.serve_forever()
