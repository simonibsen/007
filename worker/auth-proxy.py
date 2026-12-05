#!/usr/bin/env python3
"""Host-side Anthropic auth proxy (#8). Runs on the host, never in the container.

The field agent used to hold your real API key or OAuth token in its environment, so
a compromised container could take it. With this proxy the container gets only a
random per-dispatch stand-in token and ANTHROPIC_BASE_URL pointing here. The proxy
checks the stand-in, swaps in the real credential, and forwards to the Anthropic API.
The stand-in is worthless anywhere else and stops working when the proxy exits, which
it does once the container is gone.

Configuration comes from the environment, never argv (argv is visible in `ps`):
  PROXY_TOKEN           the stand-in the container presents (required)
  PROXY_REAL_API_KEY    a real API key, sent upstream as x-api-key, or
  PROXY_REAL_OAUTH      a real OAuth token, sent upstream as a Bearer token
  PROXY_BIND            address to listen on (default 127.0.0.1)
  PROXY_PORT_FILE       where to write the port the OS assigned
  PROXY_CONTAINER       docker container to watch; exit when it is gone
  PROXY_UPSTREAM        default api.anthropic.com

Only /v1/ paths are forwarded: the agent needs the model API, not account endpoints.
Standard library only, since it runs on the operator's host.
"""
import hmac
import http.client
import os
import ssl
import subprocess
import sys
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

TOKEN = os.environ.get("PROXY_TOKEN", "")
REAL_KEY = os.environ.get("PROXY_REAL_API_KEY", "")
REAL_OAUTH = os.environ.get("PROXY_REAL_OAUTH", "")
UPSTREAM = os.environ.get("PROXY_UPSTREAM", "api.anthropic.com")
UPSTREAM_PORT = int(os.environ.get("PROXY_UPSTREAM_PORT", "443"))
UPSTREAM_TLS = os.environ.get("PROXY_UPSTREAM_TLS", "1") != "0"   # tests use plain HTTP
HOP = {"connection", "keep-alive", "proxy-authenticate", "proxy-authorization", "te",
       "trailers", "transfer-encoding", "upgrade", "host", "content-length",
       "x-api-key", "authorization"}


def presented(headers):
    k = headers.get("x-api-key")
    if k:
        return k
    a = headers.get("authorization") or ""
    return a[7:] if a.lower().startswith("bearer ") else ""


class Handler(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def log_message(self, fmt, *args):  # request line and status only; never headers
        sys.stderr.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def refuse(self, code, msg):
        body = msg.encode()
        self.send_response(code)
        self.send_header("Content-Type", "text/plain")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def read_body(self):
        if "chunked" in (self.headers.get("transfer-encoding") or "").lower():
            out = b""
            while True:
                size = int(self.rfile.readline().split(b";")[0].strip() or b"0", 16)
                if size == 0:
                    self.rfile.readline()
                    return out
                out += self.rfile.read(size)
                self.rfile.readline()
        n = int(self.headers.get("content-length") or 0)
        return self.rfile.read(n) if n else None

    def forward(self):
        if not self.path.startswith("/v1/"):
            return self.refuse(403, "only /v1/ is forwarded")
        if not TOKEN or not hmac.compare_digest(presented(self.headers).encode(), TOKEN.encode()):
            return self.refuse(401, "bad proxy token")
        body = self.read_body()
        headers = {k: v for k, v in self.headers.items() if k.lower() not in HOP}
        if REAL_KEY:
            headers["x-api-key"] = REAL_KEY
        else:
            headers["Authorization"] = "Bearer " + REAL_OAUTH
        if UPSTREAM_TLS:
            conn = http.client.HTTPSConnection(UPSTREAM, UPSTREAM_PORT, timeout=900,
                                               context=ssl.create_default_context())
        else:
            conn = http.client.HTTPConnection(UPSTREAM, UPSTREAM_PORT, timeout=900)
        try:
            conn.request(self.command, self.path, body=body, headers=headers)
            resp = conn.getresponse()
        except Exception as e:
            return self.refuse(502, f"upstream error: {type(e).__name__}")
        self.send_response(resp.status, resp.reason)
        for k, v in resp.getheaders():
            if k.lower() not in HOP:
                self.send_header(k, v)
        # Stream: model responses arrive as server-sent events over minutes.
        self.send_header("Transfer-Encoding", "chunked")
        self.end_headers()
        try:
            while True:
                chunk = resp.read1(65536)
                if not chunk:
                    break
                self.wfile.write(b"%x\r\n%s\r\n" % (len(chunk), chunk))
                self.wfile.flush()
            self.wfile.write(b"0\r\n\r\n")
        finally:
            conn.close()

    do_GET = do_HEAD = do_POST = do_PUT = do_PATCH = do_DELETE = forward


def watch(server, name):
    """Exit once the container is gone. Before it has been seen running, allow a minute
    for docker to start it."""
    seen, start = False, time.time()
    while True:
        time.sleep(3)
        r = subprocess.run(["docker", "inspect", "-f", "{{.State.Running}}", name],
                           capture_output=True, text=True)
        running = r.returncode == 0 and r.stdout.strip() == "true"
        seen = seen or running
        if (seen and not running) or (not seen and time.time() - start > 60):
            server.shutdown()
            return


def main():
    if not TOKEN or not (REAL_KEY or REAL_OAUTH):
        sys.exit("auth-proxy: PROXY_TOKEN and one of PROXY_REAL_API_KEY / PROXY_REAL_OAUTH are required")
    server = ThreadingHTTPServer((os.environ.get("PROXY_BIND", "127.0.0.1"), 0), Handler)
    server.daemon_threads = True
    pf = os.environ.get("PROXY_PORT_FILE")
    if pf:
        with open(pf + ".tmp", "w") as f:
            f.write(str(server.server_address[1]))
        os.replace(pf + ".tmp", pf)
    name = os.environ.get("PROXY_CONTAINER")
    if name:
        threading.Thread(target=watch, args=(server, name), daemon=True).start()
    server.serve_forever()


if __name__ == "__main__":
    main()
