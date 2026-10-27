#!/usr/bin/env python3

from __future__ import annotations

import importlib.util
import json
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

SCRIPT = Path(__file__).with_name("cloudflare-dns-record-ensure.py")
SPEC = importlib.util.spec_from_file_location("cloudflare_dns_record_ensure", SCRIPT)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


class FakeCloudflareHandler(BaseHTTPRequestHandler):
    zones: list[dict] = [{"id": "zone-id", "name": "jeremiealcaraz.com", "status": "active"}]
    records: list[dict] = []
    requests: list[tuple[str, str, dict | None, str | None]] = []

    def log_message(self, *_args):
        return

    def respond(self, payload: dict, status: int = 200):
        body = json.dumps(payload).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def read_payload(self):
        length = int(self.headers.get("Content-Length", "0"))
        return json.loads(self.rfile.read(length)) if length else None

    def do_GET(self):
        self.__class__.requests.append(
            ("GET", self.path, None, self.headers.get("Authorization"))
        )
        result = self.zones if self.path.startswith("/zones?") else self.records
        self.respond({"success": True, "errors": [], "result": result})

    def do_POST(self):
        payload = self.read_payload()
        self.__class__.requests.append(
            ("POST", self.path, payload, self.headers.get("Authorization"))
        )
        self.__class__.records = [{"id": "record-1", **payload}]
        self.respond({"success": True, "errors": [], "result": self.records[0]})

    def do_PUT(self):
        payload = self.read_payload()
        self.__class__.requests.append(
            ("PUT", self.path, payload, self.headers.get("Authorization"))
        )
        self.__class__.records = [{"id": "record-1", **payload}]
        self.respond({"success": True, "errors": [], "result": self.records[0]})


class CloudflareDnsRecordEnsureTest(unittest.TestCase):
    def setUp(self):
        FakeCloudflareHandler.zones = [
            {"id": "zone-id", "name": "jeremiealcaraz.com", "status": "active"}
        ]
        FakeCloudflareHandler.records = []
        FakeCloudflareHandler.requests = []
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), FakeCloudflareHandler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.api_base = f"http://127.0.0.1:{self.server.server_port}"

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join(timeout=5)

    def ensure(self, content="host.tailnet.example"):
        return MODULE.ensure_record(
            api_base=self.api_base,
            zone_id="zone-id",
            token="secret-token",
            name="surrealist.jeremiealcaraz.com",
            content=content,
        )

    def test_creates_dns_only_cname_and_is_idempotent(self):
        self.assertEqual(self.ensure(), "created")
        self.assertEqual(self.ensure(), "unchanged")
        self.assertEqual([request[0] for request in FakeCloudflareHandler.requests], ["GET", "POST", "GET"])
        record = FakeCloudflareHandler.records[0]
        self.assertEqual(record["type"], "CNAME")
        self.assertEqual(record["ttl"], 1)
        self.assertIs(record["proxied"], False)
        self.assertEqual(
            {request[3] for request in FakeCloudflareHandler.requests},
            {"Bearer secret-token"},
        )

    def test_updates_a_drifted_record_with_put(self):
        FakeCloudflareHandler.records = [
            {
                "id": "record-1",
                "type": "CNAME",
                "name": "surrealist.jeremiealcaraz.com",
                "content": "old.example.net",
                "ttl": 300,
                "proxied": True,
                "comment": "manual",
            }
        ]
        self.assertEqual(self.ensure(), "updated")
        self.assertEqual([request[0] for request in FakeCloudflareHandler.requests], ["GET", "PUT"])
        self.assertTrue(FakeCloudflareHandler.requests[-1][1].endswith("/record-1"))

    def test_migrates_owned_legacy_cname_to_tailvip_a_and_is_idempotent(self):
        FakeCloudflareHandler.records = [{
            "id": "record-1",
            **MODULE.desired_record("surrealist.jeremiealcaraz.com", "host.tailnet.example"),
        }]
        self.assertEqual(self.ensure("192.0.2.20"), "updated")
        self.assertEqual(self.ensure("192.0.2.20"), "unchanged")
        self.assertEqual(FakeCloudflareHandler.records[0]["type"], "A")
        self.assertEqual(FakeCloudflareHandler.records[0]["content"], "192.0.2.20")
        self.assertIs(FakeCloudflareHandler.records[0]["proxied"], False)
        self.assertEqual([r[0] for r in FakeCloudflareHandler.requests], ["GET", "PUT", "GET"])

    def test_refuses_to_migrate_unowned_cname(self):
        FakeCloudflareHandler.records = [{
            "id": "record-1",
            **MODULE.desired_record("surrealist.jeremiealcaraz.com", "host.tailnet.example"),
            "comment": "manual",
        }]
        with self.assertRaisesRegex(MODULE.CloudflareError, "refusing to replace existing CNAME"):
            self.ensure("192.0.2.20")
        self.assertEqual([r[0] for r in FakeCloudflareHandler.requests], ["GET"])

    def test_resolves_the_zone_id_by_name(self):
        self.assertEqual(
            MODULE.resolve_zone_id(
                api_base=self.api_base,
                token="secret-token",
                zone_name="jeremiealcaraz.com",
            ),
            "zone-id",
        )
        self.assertIn("name=jeremiealcaraz.com", FakeCloudflareHandler.requests[0][1])
        self.assertIn("status=active", FakeCloudflareHandler.requests[0][1])

    def test_rejects_duplicate_records_without_mutation(self):
        FakeCloudflareHandler.records = [
            {"id": "one", "type": "CNAME"},
            {"id": "two", "type": "CNAME"},
        ]
        with self.assertRaisesRegex(MODULE.CloudflareError, "multiple DNS records"):
            self.ensure()
        self.assertEqual([request[0] for request in FakeCloudflareHandler.requests], ["GET"])

    def test_refuses_to_replace_a_conflicting_record_type(self):
        FakeCloudflareHandler.records = [
            {
                "id": "record-1",
                "type": "A",
                "name": "surrealist.jeremiealcaraz.com",
                "content": "192.0.2.10",
            }
        ]
        with self.assertRaisesRegex(MODULE.CloudflareError, "refusing to replace existing A"):
            self.ensure()
        self.assertEqual([request[0] for request in FakeCloudflareHandler.requests], ["GET"])


if __name__ == "__main__":
    unittest.main()
