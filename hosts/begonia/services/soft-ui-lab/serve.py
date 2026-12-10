#!/usr/bin/env python3
"""Serves the private Soft UI Lab build on loopback, with a SPA fallback.

Real files win; a route folder serves its index.html; any other path without
a file extension gets the app shell, so client routes such as
/lab/share-sheet/ work after a reload. Missing assets stay 404.
"""
import argparse
import functools
import http.server
import os
import posixpath
import urllib.parse


class Handler(http.server.SimpleHTTPRequestHandler):
    def send_head(self):
        path = urllib.parse.urlsplit(self.path).path
        if not os.path.exists(self.translate_path(path)) and not posixpath.splitext(path)[1]:
            self.path = '/index.html'
        return super().send_head()

    def end_headers(self):
        path = urllib.parse.urlsplit(self.path).path
        cache = 'public, max-age=31536000, immutable' if path.startswith('/assets/') else 'no-cache'
        self.send_header('Cache-Control', cache)
        super().end_headers()

    def log_message(self, fmt, *args):
        pass


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--root', required=True)
    parser.add_argument('--port', type=int, default=5173)
    args = parser.parse_args()
    handler = functools.partial(Handler, directory=args.root)
    with http.server.ThreadingHTTPServer(('127.0.0.1', args.port), handler) as server:
        server.serve_forever()


if __name__ == '__main__':
    main()
