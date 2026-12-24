#!/usr/bin/env python3
"""Answer 200 "ok" or 503 "down" on one private port, and nothing else.

Lets the Homarr dashboard (freesia) show an application state without any
network access to the application itself. Checks are local and read-only.
"""
import argparse
import http.server
import socket
import sys
import threading
import time
import urllib.request

CACHE_SECONDS = 10


def unit_active(unit):
    # The control group lists the live processes of the unit. An unprivileged
    # account cannot query systemd itself on these hosts.
    with open(f"/sys/fs/cgroup/system.slice/{unit}/cgroup.procs") as handle:
        return bool(handle.read().strip())


def port_listening(port):
    # Reads the kernel table instead of connecting: KasmVNC may ban a client
    # address after unauthenticated connections, and here that is loopback.
    for table in ("/proc/net/tcp", "/proc/net/tcp6"):
        try:
            with open(table) as handle:
                rows = [line.split() for line in handle.readlines()[1:]]
        except OSError:
            continue
        if any(row[3] == "0A" and int(row[1].rsplit(":", 1)[1], 16) == port for row in rows):
            return True
    return False


def url_ok(url):
    with urllib.request.urlopen(url, timeout=5) as response:
        return response.status == 200


class Health:
    def __init__(self, checks):
        self.checks = checks
        self.lock = threading.Lock()
        self.until = 0.0
        self.value = False

    def __call__(self):
        with self.lock:
            if time.monotonic() >= self.until:
                try:
                    self.value = all(check(value) for check, value in self.checks)
                except Exception:  # any failing check means "down"
                    self.value = False
                self.until = time.monotonic() + CACHE_SECONDS
            return self.value


def make_handler(health):
    class Handler(http.server.BaseHTTPRequestHandler):
        timeout = 5
        server_version = "health"
        sys_version = ""

        def do_GET(self):
            healthy = health()
            body = b"ok\n" if healthy else b"down\n"
            self.send_response(200 if healthy else 503)
            self.send_header("Content-Type", "text/plain")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            if self.command != "HEAD":
                self.wfile.write(body)

        do_HEAD = do_GET

        def log_message(self, *args):
            pass

    return Handler


class Server(http.server.ThreadingHTTPServer):
    def server_bind(self):
        # The tailnet address may not exist yet at boot (IP_FREEBIND, Linux).
        if sys.platform == "linux":
            self.socket.setsockopt(socket.IPPROTO_IP, 15, 1)
        super().server_bind()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--bind", required=True)
    parser.add_argument("--port", type=int, default=4681)
    parser.add_argument("--unit", action="append", default=[])
    parser.add_argument("--listening", action="append", type=int, default=[])
    parser.add_argument("--url", action="append", default=[])
    args = parser.parse_args()
    checks = ([(unit_active, unit) for unit in args.unit]
              + [(port_listening, port) for port in args.listening]
              + [(url_ok, url) for url in args.url])
    if not checks:
        parser.error("at least one check is required")
    Server((args.bind, args.port), make_handler(Health(checks))).serve_forever()


if __name__ == "__main__":
    main()
