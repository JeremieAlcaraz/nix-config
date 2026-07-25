#!/usr/bin/env python3

from __future__ import annotations

import fcntl
import hashlib
import http.server
import importlib.util
import json
import os
import socketserver
import sys
import tempfile
import threading
import unittest
from pathlib import Path
from unittest import mock

MODULE_PATH = Path(__file__).with_name("content-release-control.py")
SPEC = importlib.util.spec_from_file_location("content_release_control", MODULE_PATH)
assert SPEC and SPEC.loader
release_control = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = release_control
SPEC.loader.exec_module(release_control)


def sha256(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def write(path: Path, content: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(content)


def make_release(
    parent: Path,
    name: str,
    *,
    previous_release_id: str | None = None,
    article_content: bytes = b"<html>article one</html>\n",
    include_second: bool = False,
) -> Path:
    root = parent / name
    public = root / "public"
    route_files: list[tuple[str, str, str, bytes]] = [
        ("blog/index.html", "/blog/", "html", b"<html>blog listing</html>\n"),
        ("blog/one/index.html", "/blog/one/", "html", article_content),
        ("search-index.json", "/search-index.json", "json", b'{"items":["one"]}\n'),
        ("content-sitemap.xml", "/content-sitemap.xml", "xml", b"<urlset/>\n"),
        ("atom/article", "/atom/article", "atom", b"<entry/>\n"),
        ("atom/index.xml", "/atom/index.xml", "atom", b"<feed/>\n"),
    ]
    if include_second:
        route_files.append(("blog/two/index.html", "/blog/two/", "html", b"<html>article two</html>\n"))

    asset_files = [
        ("_astro/article.abc123.js", b"console.log('article')\n"),
        ("generated/mermaid/one/diagram.svg", b"<svg/>\n"),
        ("favicon.svg", b"<svg>favicon</svg>\n"),
    ]

    routes = []
    for path, url, kind, content in route_files:
        write(public / path, content)
        routes.append({
            "bytes": len(content),
            "path": path,
            "sha256": sha256(content),
            "kind": kind,
            "url": url,
        })

    assets = []
    for path, content in asset_files:
        write(public / path, content)
        assets.append({"bytes": len(content), "path": path, "sha256": sha256(content)})

    removed_routes = []
    route_manifest = {
        "schemaVersion": release_control.ROUTE_MANIFEST_SCHEMA_VERSION,
        "routes": routes,
        "removedRoutes": removed_routes,
    }
    route_raw = (json.dumps(route_manifest, indent=2) + "\n").encode()
    write(root / "route-manifest.json", route_raw)

    manifest = {
        "schemaVersion": release_control.RELEASE_SCHEMA_VERSION,
        "releaseId": "0" * 64,
        "sourceRelease": {
            "releaseId": "1" * 64,
            "schemaVersion": "1.1.0",
            "repository": "jeremiealcaraz/j12zcontent",
            "commit": "a" * 40,
        },
        "renderer": {
            "repository": "jeremiealcaraz/j12zdotcom",
            "commit": "b" * 40,
            "contractVersion": release_control.RENDERER_CONTRACT_VERSION,
            "contractSha256": "2" * 64,
            "contractPaths": ["astro.config.ts", "src/pages/blog/[slug].astro"],
        },
        "security": {"policyVersion": release_control.SECURITY_POLICY_VERSION},
        "generation": {
            "command": "build-j12z-content-static-release",
            "mode": "astro-static",
        },
        "output": {
            "routeManifestPath": "route-manifest.json",
            "routeManifestSha256": sha256(route_raw),
            "previousReleaseId": previous_release_id,
            "routes": routes,
            "removedRoutes": removed_routes,
            "assets": assets,
        },
    }
    identity = release_control.release_identity(manifest, route_manifest)
    manifest["releaseId"] = sha256(release_control.canonical_json(identity).encode())
    write(root / "manifest.json", (json.dumps(manifest, indent=2) + "\n").encode())
    return root


def rewrite_release(root: Path, callback) -> None:
    manifest_path = root / "manifest.json"
    route_path = root / "route-manifest.json"
    manifest = json.loads(manifest_path.read_text())
    route_manifest = json.loads(route_path.read_text())
    callback(manifest, route_manifest)
    route_raw = (json.dumps(route_manifest, indent=2) + "\n").encode()
    route_path.write_bytes(route_raw)
    manifest["output"]["routeManifestSha256"] = sha256(route_raw)
    manifest["output"]["routes"] = route_manifest["routes"]
    manifest["output"]["removedRoutes"] = route_manifest["removedRoutes"]
    manifest["releaseId"] = sha256(release_control.canonical_json(release_control.release_identity(manifest, route_manifest)).encode())
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n")


class ReleaseValidationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def test_accepts_valid_release(self) -> None:
        release = make_release(self.root, "release")
        validated = release_control.validate_release(release)
        self.assertEqual(validated.release_id, json.loads((release / "manifest.json").read_text())["releaseId"])
        self.assertEqual(len(validated.route_manifest["routes"]), 6)

    def test_rejects_route_manifest_corruption(self) -> None:
        release = make_release(self.root, "release")
        route_path = release / "route-manifest.json"
        route_path.write_bytes(route_path.read_bytes() + b" ")
        with self.assertRaisesRegex(release_control.ReleaseError, "route manifest checksum mismatch"):
            release_control.validate_release(release)

    def test_rejects_forged_release_identity(self) -> None:
        release = make_release(self.root, "release")
        manifest_path = release / "manifest.json"
        manifest = json.loads(manifest_path.read_text())
        manifest["releaseId"] = "f" * 64
        manifest_path.write_text(json.dumps(manifest) + "\n")
        with self.assertRaisesRegex(release_control.ReleaseError, "release identity mismatch"):
            release_control.validate_release(release)

    def test_rejects_unsafe_route_even_when_resigned(self) -> None:
        release = make_release(self.root, "release")
        rewrite_release(release, lambda _manifest, route_manifest: route_manifest["routes"][0].update(path="../escape.html"))
        with self.assertRaisesRegex(release_control.ReleaseError, "safe relative path|canonical relative path"):
            release_control.validate_release(release)

    def test_rejects_duplicate_route_even_when_resigned(self) -> None:
        release = make_release(self.root, "release")

        def duplicate(_manifest, route_manifest):
            route_manifest["routes"].append(dict(route_manifest["routes"][0]))

        rewrite_release(release, duplicate)
        with self.assertRaisesRegex(release_control.ReleaseError, "duplicate path|duplicate URL"):
            release_control.validate_release(release)

    def test_rejects_missing_extra_and_corrupt_public_files(self) -> None:
        missing = make_release(self.root, "missing")
        (missing / "public/blog/one/index.html").unlink()
        with self.assertRaisesRegex(release_control.ReleaseError, "public files are missing"):
            release_control.validate_release(missing)

        extra = make_release(self.root, "extra")
        write(extra / "public/untracked.txt", b"not declared")
        with self.assertRaisesRegex(release_control.ReleaseError, "untracked files"):
            release_control.validate_release(extra)

        corrupt = make_release(self.root, "corrupt")
        write(corrupt / "public/blog/one/index.html", b"same-size-corruption-here\n")
        with self.assertRaisesRegex(release_control.ReleaseError, "size mismatch|checksum mismatch"):
            release_control.validate_release(corrupt)

    def test_rejects_symlinks(self) -> None:
        release = make_release(self.root, "release")
        target = release / "public/favicon.svg"
        target.unlink()
        target.symlink_to("/etc/passwd")
        with self.assertRaisesRegex(release_control.ReleaseError, "non-regular file"):
            release_control.validate_release(release)

    def test_rejects_incompatible_security_and_renderer_contracts(self) -> None:
        security = make_release(self.root, "security")
        rewrite_release(security, lambda manifest, _routes: manifest["security"].update(policyVersion="0.9.0"))
        with self.assertRaisesRegex(release_control.ReleaseError, "unsupported security policy"):
            release_control.validate_release(security)

        renderer = make_release(self.root, "renderer")
        rewrite_release(renderer, lambda manifest, _routes: manifest["renderer"].update(contractVersion="2.0.0"))
        with self.assertRaisesRegex(release_control.ReleaseError, "unsupported renderer contract"):
            release_control.validate_release(renderer)


class ActivationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.base = Path(self.temp.name)
        self.control_root = self.base / "control"
        self.assets_root = self.base / "astro-assets"
        self.config = release_control.ControllerConfig(
            root=self.control_root,
            astro_assets_root=self.assets_root,
            skip_purge=True,
            skip_smoke=True,
            retention=3,
        )

    def tearDown(self) -> None:
        self.temp.cleanup()

    def test_activation_is_atomic_idempotent_and_publishes_assets(self) -> None:
        first = make_release(self.base, "first")
        result = release_control.activate(self.config, first)
        release_id = result["releaseId"]
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{release_id}/public")
        self.assertFalse((self.control_root / "previous").exists())
        self.assertTrue((self.assets_root / "_astro/article.abc123.js").is_file())
        self.assertEqual((self.control_root / "releases" / release_id / "manifest.json").stat().st_mode & 0o777, 0o444)

        first_status = release_control.status(self.config)
        activated_at = first_status["current"]["activatedAt"]
        duplicate = release_control.activate(self.config, first)
        self.assertEqual(duplicate["result"], "already-active")
        second_status = release_control.status(self.config)
        self.assertEqual(second_status["releaseCount"], 1)
        self.assertEqual(second_status["current"]["activatedAt"], activated_at)

    def test_expected_release_id_is_enforced_and_successful_upload_is_removed(self) -> None:
        release = make_release(self.base, "incoming")
        release_id = json.loads((release / "manifest.json").read_text())["releaseId"]
        with self.assertRaisesRegex(release_control.ReleaseError, "incoming directory ID mismatch"):
            release_control.activate(self.config, release, "f" * 64)
        self.assertTrue(release.exists())

        result = release_control.activate(self.config, release, release_id, remove_source_on_success=True)
        self.assertEqual(result["releaseId"], release_id)
        self.assertFalse(release.exists())

    def test_activation_then_rollback_swaps_current_and_previous(self) -> None:
        first = make_release(self.base, "first")
        first_result = release_control.activate(self.config, first)
        second = make_release(
            self.base,
            "second",
            previous_release_id=first_result["releaseId"],
            article_content=b"<html>corrected article</html>\n",
        )
        second_result = release_control.activate(self.config, second)
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{second_result['releaseId']}/public")
        self.assertEqual(os.readlink(self.control_root / "previous"), f"releases/{first_result['releaseId']}/public")

        # Simulate cumulative-asset retention removing an old rollback asset.
        # Rollback must republish it from the immutable release before swapping.
        (self.assets_root / "_astro/article.abc123.js").unlink()
        rollback_result = release_control.rollback(self.config)
        self.assertEqual(rollback_result["releaseId"], first_result["releaseId"])
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{first_result['releaseId']}/public")
        self.assertEqual(os.readlink(self.control_root / "previous"), f"releases/{second_result['releaseId']}/public")
        self.assertTrue((self.assets_root / "_astro/article.abc123.js").is_file())

    def test_missing_production_dependencies_fail_before_pointer_creation(self) -> None:
        release = make_release(self.base, "release")
        production_config = release_control.ControllerConfig(
            root=self.control_root,
            local_origin="http://127.0.0.1:4321",
            public_origin="https://jeremiealcaraz.com",
        )
        with self.assertRaisesRegex(release_control.ReleaseError, "Cloudflare zone ID is required"):
            release_control.activate(production_config, release)
        self.assertFalse((self.control_root / "current").exists())
        self.assertFalse((self.control_root / "state/active-release.json").exists())

    def test_post_activation_upload_cleanup_failure_is_audited_but_nonfatal(self) -> None:
        release_control.ensure_layout(self.config)
        consumed = self.base / "consumed"
        consumed.mkdir()
        with mock.patch.object(release_control.shutil, "rmtree", side_effect=OSError("synthetic read-only sandbox")):
            release_control.cleanup_consumed_source(self.config, consumed, "a" * 64)
        event = json.loads(self.config.log_path.read_text().splitlines()[-1])
        self.assertEqual(event["operation"], "incoming-cleanup")
        self.assertEqual(event["result"], "warning")

    def test_failed_validation_leaves_current_untouched(self) -> None:
        first = make_release(self.base, "first")
        first_result = release_control.activate(self.config, first)
        broken = make_release(self.base, "broken", previous_release_id=first_result["releaseId"])
        (broken / "public/blog/one/index.html").write_text("broken")
        with self.assertRaises(release_control.ReleaseError):
            release_control.activate(self.config, broken)
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{first_result['releaseId']}/public")

    def test_removed_routes_must_exactly_match_active_transition(self) -> None:
        first = make_release(self.base, "first", include_second=True)
        first_result = release_control.activate(self.config, first)
        second = make_release(self.base, "second", previous_release_id=first_result["releaseId"])
        with self.assertRaisesRegex(release_control.ReleaseError, "removedRoutes does not exactly match"):
            release_control.activate(self.config, second)

        rewrite_release(
            second,
            lambda _manifest, route_manifest: route_manifest["removedRoutes"].append({
                "path": "blog/two/index.html",
                "url": "/blog/two/",
            }),
        )
        result = release_control.activate(self.config, second)
        self.assertEqual(result["previousReleaseId"], first_result["releaseId"])

    def test_rejects_out_of_order_release(self) -> None:
        first = make_release(self.base, "first")
        first_result = release_control.activate(self.config, first)
        wrong = make_release(self.base, "wrong", previous_release_id="f" * 64, article_content=b"changed\n")
        with self.assertRaisesRegex(release_control.ReleaseError, "out-of-order release"):
            release_control.activate(self.config, wrong)
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{first_result['releaseId']}/public")

    def test_smoke_failure_restores_pointers_and_state(self) -> None:
        first = make_release(self.base, "first")
        first_result = release_control.activate(self.config, first)
        second = make_release(self.base, "second", previous_release_id=first_result["releaseId"], article_content=b"changed\n")
        failing_config = release_control.ControllerConfig(
            root=self.control_root,
            astro_assets_root=self.assets_root,
            skip_purge=True,
            skip_smoke=False,
            local_origin="http://127.0.0.1:1",
            public_origin="https://jeremiealcaraz.com",
        )
        with mock.patch.object(release_control, "smoke_release", side_effect=release_control.ReleaseError("synthetic smoke failure")):
            with self.assertRaisesRegex(release_control.ReleaseError, "synthetic smoke failure"):
                release_control.activate(failing_config, second)
        self.assertEqual(os.readlink(self.control_root / "current"), f"releases/{first_result['releaseId']}/public")
        state = json.loads((self.control_root / "state/active-release.json").read_text())
        self.assertEqual(state["releaseId"], first_result["releaseId"])

    def test_lock_rejects_concurrent_operation(self) -> None:
        release_control.ensure_layout(self.config)
        with self.config.lock_path.open("r+") as handle:
            fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
            with self.assertRaisesRegex(release_control.ReleaseError, "already running"):
                with release_control.activation_lock(self.config):
                    pass

    def test_affected_urls_excludes_hashed_astro_assets(self) -> None:
        first_path = make_release(self.base, "first")
        first = release_control.validate_release(first_path)
        second_path = make_release(self.base, "second", previous_release_id=first.release_id, article_content=b"changed\n")
        second = release_control.validate_release(second_path)
        affected = release_control.affected_urls(first, second)
        self.assertIn("/blog/one/", affected)
        self.assertNotIn("/_astro/article.abc123.js", affected)


class PurgeTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.requests: list[dict] = []
        requests = self.requests

        class Handler(http.server.BaseHTTPRequestHandler):
            def do_POST(self):
                length = int(self.headers["Content-Length"])
                body = json.loads(self.rfile.read(length))
                requests.append({"path": self.path, "body": body, "authorization": self.headers.get("Authorization")})
                response = json.dumps({"success": True, "errors": [], "messages": [], "result": {"id": "zone"}}).encode()
                self.send_response(200)
                self.send_header("Content-Type", "application/json")
                self.send_header("Content-Length", str(len(response)))
                self.end_headers()
                self.wfile.write(response)

            def log_message(self, _format, *_args):
                pass

        self.server = socketserver.TCPServer(("127.0.0.1", 0), Handler)
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()

    def tearDown(self) -> None:
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.temp.cleanup()

    def test_targeted_purge_batches_at_one_hundred_urls(self) -> None:
        token_file = self.root / "token"
        token_file.write_text("test-token\n")
        config = release_control.ControllerConfig(
            root=self.root / "control",
            public_origin="https://jeremiealcaraz.com",
            cloudflare_zone_id="zone-id",
            cloudflare_token_file=token_file,
            cloudflare_api_base=f"http://127.0.0.1:{self.server.server_address[1]}",
        )
        paths = [f"/blog/article-{index}/" for index in range(205)]
        release_control.cloudflare_purge(config, paths)
        self.assertEqual([len(request["body"]["files"]) for request in self.requests], [100, 100, 5])
        self.assertTrue(all(request["path"] == "/zones/zone-id/purge_cache" for request in self.requests))
        self.assertTrue(all(request["authorization"] == "Bearer test-token" for request in self.requests))
        purged = {url for request in self.requests for url in request["body"]["files"]}
        self.assertEqual(purged, {f"https://jeremiealcaraz.com{path}" for path in paths})

    def test_production_purge_is_fail_closed_without_credentials(self) -> None:
        config = release_control.ControllerConfig(root=self.root / "control", public_origin="https://jeremiealcaraz.com")
        with self.assertRaisesRegex(release_control.ReleaseError, "zone ID is required"):
            release_control.cloudflare_purge(config, ["/blog/"])


if __name__ == "__main__":
    unittest.main()
