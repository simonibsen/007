#!/usr/bin/env bash
# Exercises worker/auth-proxy.py against a local fake upstream (#8). The agent must
# never hold the real credential: the proxy accepts only the per-dispatch stand-in,
# forwards only /v1/, and sends upstream the real credential in place of the stand-in.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO_ROOT="$(cd "$HERE/.." && pwd)"
exec python3 - "$REPO_ROOT/worker/auth-proxy.py" <<'PY'
import http.client, http.server, json, os, subprocess, sys, threading, time, tempfile

proxy_py = sys.argv[1]

class Upstream(http.server.BaseHTTPRequestHandler):
    """Echoes what it received as JSON, sent in two writes so streaming is visible."""
    protocol_version = "HTTP/1.1"
    def log_message(self, *a): pass
    def do_POST(self):
        n = int(self.headers.get("content-length") or 0)
        body = self.rfile.read(n).decode()
        seen = json.dumps({"path": self.path, "x-api-key": self.headers.get("x-api-key"),
                           "authorization": self.headers.get("authorization"),
                           "anthropic-beta": self.headers.get("anthropic-beta"), "body": body}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Content-Length", str(len(seen) + 6))
        self.end_headers()
        self.wfile.write(b"part1\n"); self.wfile.flush(); time.sleep(0.2)
        self.wfile.write(seen)

up = http.server.ThreadingHTTPServer(("127.0.0.1", 0), Upstream)
threading.Thread(target=up.serve_forever, daemon=True).start()

def fail(msg):
    print("FAIL - " + msg); sys.exit(1)

def start(real_env):
    d = tempfile.mkdtemp(); pf = os.path.join(d, "port")
    env = {"PATH": os.environ["PATH"], "PROXY_TOKEN": "stand-in-123", "PROXY_PORT_FILE": pf,
           "PROXY_UPSTREAM": "127.0.0.1", "PROXY_UPSTREAM_PORT": str(up.server_address[1]),
           "PROXY_UPSTREAM_TLS": "0", **real_env}
    p = subprocess.Popen([sys.executable, proxy_py], env=env, stderr=subprocess.DEVNULL)
    for _ in range(50):
        if os.path.exists(pf) and open(pf).read(): break
        time.sleep(0.1)
    else:
        p.kill(); fail("proxy did not start")
    return p, int(open(pf).read())

def call(port, path, headers):
    c = http.client.HTTPConnection("127.0.0.1", port, timeout=10)
    c.request("POST", path, body=b'{"model":"m"}', headers={"content-type": "application/json", **headers})
    r = c.getresponse(); return r.status, r.read().decode()

# --- API key mode ---------------------------------------------------------------
p, port = start({"PROXY_REAL_API_KEY": "sk-real-key"})
try:
    s, b = call(port, "/v1/messages", {"x-api-key": "wrong"})
    if s != 401: fail(f"wrong stand-in accepted: {s}")
    s, b = call(port, "/v1/messages", {})
    if s != 401: fail(f"no token accepted: {s}")
    print("ok - a missing or wrong stand-in token is refused")

    s, b = call(port, "/api/oauth/profile", {"x-api-key": "stand-in-123"})
    if s != 403: fail(f"non-/v1 path forwarded: {s}")
    print("ok - only /v1/ paths are forwarded")

    s, b = call(port, "/v1/messages?beta=true", {"x-api-key": "stand-in-123", "anthropic-beta": "x-1"})
    if s != 200 or not b.startswith("part1\n"): fail(f"forward failed: {s} {b!r}")
    seen = json.loads(b[len("part1\n"):])
    if seen["x-api-key"] != "sk-real-key" or seen["authorization"]: fail(f"upstream auth: {seen}")
    if seen["path"] != "/v1/messages?beta=true" or seen["body"] != '{"model":"m"}': fail(f"request altered: {seen}")
    if seen["anthropic-beta"] != "x-1": fail("other headers were dropped")
    if "stand-in-123" in b: fail("the stand-in reached upstream")
    print("ok - upstream gets the real API key, never the stand-in, with the request intact and streamed")
finally:
    p.kill()

# --- OAuth mode -------------------------------------------------------------------
p, port = start({"PROXY_REAL_OAUTH": "sk-ant-oat-real"})
try:
    s, b = call(port, "/v1/messages", {"authorization": "Bearer stand-in-123"})
    seen = json.loads(b[len("part1\n"):])
    if s != 200 or seen["authorization"] != "Bearer sk-ant-oat-real" or seen["x-api-key"]:
        fail(f"oauth upstream auth: {s} {seen}")
    print("ok - in OAuth mode upstream gets the real Bearer token")
finally:
    p.kill()

# --- refuses to start without a credential ------------------------------------------
r = subprocess.run([sys.executable, proxy_py], env={"PATH": os.environ["PATH"], "PROXY_TOKEN": "t"},
                   capture_output=True, text=True)
if r.returncode == 0: fail("started with no real credential")
print("ok - with no real credential the proxy refuses to start")
PY
