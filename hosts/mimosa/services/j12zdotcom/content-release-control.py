#!/usr/bin/env python3
"""Validate, activate and roll back immutable J12Z partial-SSG releases.

The production entrypoints run this controller as root through bounded systemd
units.  The upload identity may write only to the incoming directory; it never
writes release pointers or installed releases directly.
"""

from __future__ import annotations

import argparse
import concurrent.futures
import contextlib
import datetime as dt
import fcntl
import hashlib
import json
import os
import posixpath
import re
import shutil
import stat
import sys
import tempfile
import time
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Iterable

RELEASE_SCHEMA_VERSION = "1.0.0"
ROUTE_MANIFEST_SCHEMA_VERSION = "1.0.0"
RENDERER_CONTRACT_VERSION = "1.0.0"
SECURITY_POLICY_VERSION = "1.0.0"
RELEASE_ID_RE = re.compile(r"^[0-9a-f]{64}$")
COMMIT_RE = re.compile(r"^[0-9a-f]{40}$")
SHA256_RE = RELEASE_ID_RE
ALLOWED_ROUTE_KINDS = {"atom", "html", "json", "xml"}
MAX_PURGE_URLS_PER_REQUEST = 100


class ReleaseError(RuntimeError):
    """A fail-closed release validation or activation error."""


@dataclass(frozen=True)
class ValidatedRelease:
    root: Path
    manifest: dict[str, Any]
    route_manifest: dict[str, Any]

    @property
    def release_id(self) -> str:
        return self.manifest["releaseId"]

    @property
    def public_dir(self) -> Path:
        return self.root / "public"


@dataclass(frozen=True)
class ControllerConfig:
    root: Path
    astro_assets_root: Path | None = None
    local_origin: str | None = None
    public_origin: str | None = None
    cloudflare_zone_id: str | None = None
    cloudflare_token_file: Path | None = None
    cloudflare_api_base: str = "https://api.cloudflare.com/client/v4"
    skip_purge: bool = False
    skip_smoke: bool = False
    retention: int = 3
    lock_timeout: float = 0.0

    @property
    def releases_dir(self) -> Path:
        return self.root / "releases"

    @property
    def incoming_dir(self) -> Path:
        return self.root / "incoming"

    @property
    def state_dir(self) -> Path:
        return self.root / "state"

    @property
    def current_link(self) -> Path:
        return self.root / "current"

    @property
    def previous_link(self) -> Path:
        return self.root / "previous"

    @property
    def lock_path(self) -> Path:
        return self.root / "lock"

    @property
    def state_path(self) -> Path:
        return self.state_dir / "active-release.json"

    @property
    def log_path(self) -> Path:
        return self.state_dir / "activation.jsonl"


def canonical_json(value: Any) -> str:
    return json.dumps(value, ensure_ascii=False, separators=(",", ":"), sort_keys=True)


def sha256_bytes(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for block in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


def utc_now() -> str:
    return dt.datetime.now(dt.timezone.utc).isoformat().replace("+00:00", "Z")


def require(condition: bool, message: str) -> None:
    if not condition:
        raise ReleaseError(message)


def require_string(value: Any, label: str) -> str:
    require(isinstance(value, str) and bool(value), f"{label} must be a non-empty string")
    return value


def assert_safe_relative_path(value: Any, label: str) -> str:
    path = require_string(value, label)
    require("\\" not in path and "\x00" not in path, f"{label} is not a safe relative path: {path!r}")
    require(not path.startswith("/"), f"{label} is not a safe relative path: {path!r}")
    parts = path.split("/")
    require(all(part not in {"", ".", ".."} for part in parts), f"{label} is not a canonical relative path: {path!r}")
    require(posixpath.normpath(path) == path, f"{label} is not a canonical relative path: {path!r}")
    return path


def assert_safe_url(value: Any, label: str) -> str:
    url = require_string(value, label)
    parsed = urllib.parse.urlsplit(url)
    require(
        not parsed.scheme and not parsed.netloc and not parsed.query and not parsed.fragment and url.startswith("/"),
        f"{label} is not a safe root-relative URL: {url!r}",
    )
    decoded = urllib.parse.unquote(parsed.path)
    require("\\" not in decoded and "\x00" not in decoded, f"{label} is unsafe: {url!r}")
    require(all(part not in {"..", "."} for part in decoded.split("/")), f"{label} is unsafe: {url!r}")
    return url


def read_json(path: Path, label: str) -> tuple[dict[str, Any], bytes]:
    try:
        info = path.lstat()
    except FileNotFoundError as exc:
        raise ReleaseError(f"{label} is missing: {path}") from exc
    require(stat.S_ISREG(info.st_mode), f"{label} must be a regular file: {path}")
    raw = path.read_bytes()
    try:
        parsed = json.loads(raw)
    except json.JSONDecodeError as exc:
        raise ReleaseError(f"{label} is not valid JSON: {exc}") from exc
    require(isinstance(parsed, dict), f"{label} must contain a JSON object")
    return parsed, raw


def release_identity(manifest: dict[str, Any], route_manifest: dict[str, Any]) -> dict[str, Any]:
    return {
        "schemaVersion": manifest.get("schemaVersion"),
        "sourceReleaseId": manifest.get("sourceRelease", {}).get("releaseId"),
        "rendererCommit": manifest.get("renderer", {}).get("commit"),
        "rendererContractSha256": manifest.get("renderer", {}).get("contractSha256"),
        "securityPolicyVersion": manifest.get("security", {}).get("policyVersion"),
        "generationCommand": manifest.get("generation", {}).get("command"),
        "generationMode": manifest.get("generation", {}).get("mode"),
        "previousReleaseId": manifest.get("output", {}).get("previousReleaseId"),
        "routes": route_manifest.get("routes"),
        "removedRoutes": route_manifest.get("removedRoutes"),
        "assets": manifest.get("output", {}).get("assets"),
    }


def validate_file_entry(entry: Any, label: str, *, route: bool = False) -> tuple[str, str | None]:
    require(isinstance(entry, dict), f"{label} must be an object")
    path = assert_safe_relative_path(entry.get("path"), f"{label} path")
    require(isinstance(entry.get("bytes"), int) and entry["bytes"] >= 0, f"{label} bytes must be a non-negative integer")
    require(isinstance(entry.get("sha256"), str) and SHA256_RE.fullmatch(entry["sha256"]), f"{label} sha256 is invalid")
    url: str | None = None
    if route:
        require(entry.get("kind") in ALLOWED_ROUTE_KINDS, f"{label} kind is unsupported: {entry.get('kind')!r}")
        url = assert_safe_url(entry.get("url"), f"{label} URL")
    return path, url


def validate_removed_entry(entry: Any, label: str) -> tuple[str, str]:
    require(isinstance(entry, dict), f"{label} must be an object")
    return (
        assert_safe_relative_path(entry.get("path"), f"{label} path"),
        assert_safe_url(entry.get("url"), f"{label} URL"),
    )


def validate_unique(entries: Iterable[tuple[str, str | None]], label: str) -> None:
    paths: set[str] = set()
    urls: set[str] = set()
    for path, url in entries:
        require(path not in paths, f"{label} contains duplicate path {path!r}")
        paths.add(path)
        if url is not None:
            require(url not in urls, f"{label} contains duplicate URL {url!r}")
            urls.add(url)


def list_public_files(public_dir: Path) -> set[str]:
    try:
        root_info = public_dir.lstat()
    except FileNotFoundError as exc:
        raise ReleaseError(f"release public directory is missing: {public_dir}") from exc
    require(stat.S_ISDIR(root_info.st_mode) and not stat.S_ISLNK(root_info.st_mode), f"release public path must be a real directory: {public_dir}")

    discovered: set[str] = set()
    for current_root, dirnames, filenames in os.walk(public_dir, followlinks=False):
        current = Path(current_root)
        for dirname in dirnames:
            candidate = current / dirname
            info = candidate.lstat()
            require(stat.S_ISDIR(info.st_mode) and not stat.S_ISLNK(info.st_mode), f"release contains unsafe directory entry: {candidate}")
        for filename in filenames:
            candidate = current / filename
            info = candidate.lstat()
            require(stat.S_ISREG(info.st_mode), f"release contains non-regular file: {candidate}")
            discovered.add(candidate.relative_to(public_dir).as_posix())
    return discovered


def validate_release(source: Path) -> ValidatedRelease:
    source = source.resolve()
    require(source.is_dir(), f"release directory is missing: {source}")
    manifest, _ = read_json(source / "manifest.json", "release manifest")
    route_manifest, route_raw = read_json(source / "route-manifest.json", "route manifest")

    require(manifest.get("schemaVersion") == RELEASE_SCHEMA_VERSION, f"unsupported release schema: {manifest.get('schemaVersion')!r}")
    release_id = require_string(manifest.get("releaseId"), "release ID")
    require(bool(RELEASE_ID_RE.fullmatch(release_id)), f"release ID is invalid: {release_id!r}")

    source_release = manifest.get("sourceRelease")
    renderer = manifest.get("renderer")
    security = manifest.get("security")
    generation = manifest.get("generation")
    output = manifest.get("output")
    require(isinstance(source_release, dict), "sourceRelease is missing")
    require(isinstance(renderer, dict), "renderer is missing")
    require(isinstance(security, dict), "security is missing")
    require(isinstance(generation, dict), "generation is missing")
    require(isinstance(output, dict), "output is missing")

    require(source_release.get("schemaVersion") == "1.1.0", f"unsupported source release schema: {source_release.get('schemaVersion')!r}")
    require(source_release.get("repository") == "jeremiealcaraz/j12zcontent", "source release repository is not canonical")
    require(isinstance(source_release.get("releaseId"), str) and RELEASE_ID_RE.fullmatch(source_release["releaseId"]), "source release ID is invalid")
    require(isinstance(source_release.get("commit"), str) and COMMIT_RE.fullmatch(source_release["commit"]), "source commit is invalid")

    require(renderer.get("repository") == "jeremiealcaraz/j12zdotcom", "renderer repository is not canonical")
    require(renderer.get("contractVersion") == RENDERER_CONTRACT_VERSION, f"unsupported renderer contract: {renderer.get('contractVersion')!r}")
    require(isinstance(renderer.get("commit"), str) and COMMIT_RE.fullmatch(renderer["commit"]), "renderer commit is invalid")
    require(isinstance(renderer.get("contractSha256"), str) and SHA256_RE.fullmatch(renderer["contractSha256"]), "renderer contract checksum is invalid")
    require(isinstance(renderer.get("contractPaths"), list) and bool(renderer["contractPaths"]), "renderer contract path inventory is empty")
    renderer_paths = [assert_safe_relative_path(path, "renderer contract path") for path in renderer["contractPaths"]]
    require(len(renderer_paths) == len(set(renderer_paths)), "renderer contract path inventory contains duplicates")

    require(security.get("policyVersion") == SECURITY_POLICY_VERSION, f"unsupported security policy: {security.get('policyVersion')!r}")
    require(generation.get("command") == "build-j12z-content-static-release", "generation command is unsupported")
    require(generation.get("mode") == "astro-static", "generation mode is unsupported")

    require(route_manifest.get("schemaVersion") == ROUTE_MANIFEST_SCHEMA_VERSION, f"unsupported route manifest schema: {route_manifest.get('schemaVersion')!r}")
    routes = route_manifest.get("routes")
    removed_routes = route_manifest.get("removedRoutes")
    require(isinstance(routes, list), "route manifest routes must be an array")
    require(isinstance(removed_routes, list), "route manifest removedRoutes must be an array")

    require(output.get("routeManifestPath") == "route-manifest.json", "route manifest path is unsupported")
    require(output.get("routeManifestSha256") == sha256_bytes(route_raw), "route manifest checksum mismatch")
    require(output.get("routes") == routes, "release manifest routes diverge from route manifest")
    require(output.get("removedRoutes") == removed_routes, "release manifest removedRoutes diverge from route manifest")
    require(isinstance(output.get("assets"), list), "release assets must be an array")
    previous_release_id = output.get("previousReleaseId")
    require(previous_release_id is None or (isinstance(previous_release_id, str) and RELEASE_ID_RE.fullmatch(previous_release_id)), "previous release ID is invalid")

    route_entries = [validate_file_entry(entry, f"route[{index}]", route=True) for index, entry in enumerate(routes)]
    removed_entries = [validate_removed_entry(entry, f"removedRoute[{index}]") for index, entry in enumerate(removed_routes)]
    asset_entries = [validate_file_entry(entry, f"asset[{index}]") for index, entry in enumerate(output["assets"])]
    validate_unique(route_entries, "route inventory")
    validate_unique(removed_entries, "removed route inventory")
    validate_unique(asset_entries, "asset inventory")

    route_paths = {path for path, _ in route_entries}
    removed_paths = {path for path, _ in removed_entries}
    asset_paths = {path for path, _ in asset_entries}
    require(route_paths.isdisjoint(asset_paths), "a release file cannot be both a route and an asset")
    require(route_paths.isdisjoint(removed_paths), "a current route cannot also be declared removed")

    expected_release_id = sha256_bytes(canonical_json(release_identity(manifest, route_manifest)).encode())
    require(release_id == expected_release_id, f"release identity mismatch: expected {expected_release_id}, received {release_id}")

    public_dir = source / "public"
    discovered = list_public_files(public_dir)
    expected = route_paths | asset_paths
    missing = sorted(expected - discovered)
    extra = sorted(discovered - expected)
    require(not missing, f"release public files are missing: {', '.join(missing)}")
    require(not extra, f"release public directory contains untracked files: {', '.join(extra)}")

    for entry in [*routes, *output["assets"]]:
        path = public_dir / entry["path"]
        info = path.lstat()
        require(stat.S_ISREG(info.st_mode), f"release file is not regular: {entry['path']}")
        require(info.st_size == entry["bytes"], f"release file size mismatch: {entry['path']}")
        require(sha256_file(path) == entry["sha256"], f"release file checksum mismatch: {entry['path']}")

    return ValidatedRelease(source, manifest, route_manifest)


def ensure_layout(config: ControllerConfig) -> None:
    config.releases_dir.mkdir(parents=True, exist_ok=True)
    config.incoming_dir.mkdir(parents=True, exist_ok=True)
    config.state_dir.mkdir(parents=True, exist_ok=True)
    config.lock_path.touch(exist_ok=True)


@contextlib.contextmanager
def activation_lock(config: ControllerConfig):
    ensure_layout(config)
    with config.lock_path.open("r+") as handle:
        deadline = time.monotonic() + max(config.lock_timeout, 0)
        while True:
            try:
                fcntl.flock(handle, fcntl.LOCK_EX | fcntl.LOCK_NB)
                break
            except BlockingIOError as exc:
                if time.monotonic() >= deadline:
                    raise ReleaseError("another content release operation is already running") from exc
                time.sleep(0.05)
        try:
            yield
        finally:
            fcntl.flock(handle, fcntl.LOCK_UN)


def atomic_write(path: Path, content: bytes, mode: int = 0o644) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temporary_name = tempfile.mkstemp(prefix=f".{path.name}.", dir=path.parent)
    temporary = Path(temporary_name)
    try:
        with os.fdopen(fd, "wb") as handle:
            handle.write(content)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
    finally:
        temporary.unlink(missing_ok=True)


def atomic_symlink(path: Path, target: str | None) -> None:
    temporary = path.parent / f".{path.name}.{os.getpid()}.tmp"
    temporary.unlink(missing_ok=True)
    if target is None:
        path.unlink(missing_ok=True)
        return
    os.symlink(target, temporary)
    os.replace(temporary, path)


def pointer_target(config: ControllerConfig, link: Path) -> tuple[str, Path] | None:
    if not link.exists() and not link.is_symlink():
        return None
    require(link.is_symlink(), f"release pointer is not a symlink: {link}")
    target = os.readlink(link)
    match = re.fullmatch(r"releases/([0-9a-f]{64})/public", target)
    require(match is not None, f"release pointer has an unsafe target: {link} -> {target!r}")
    release_id = match.group(1)
    release_root = config.releases_dir / release_id
    require((release_root / "public").is_dir(), f"release pointer target is missing: {target}")
    return target, release_root


def installed_release(config: ControllerConfig, link: Path) -> ValidatedRelease | None:
    target = pointer_target(config, link)
    if target is None:
        return None
    return validate_release(target[1])


def make_immutable(root: Path) -> None:
    for current_root, dirnames, filenames in os.walk(root, topdown=False):
        current = Path(current_root)
        for filename in filenames:
            os.chmod(current / filename, 0o444)
        for dirname in dirnames:
            os.chmod(current / dirname, 0o555)
        os.chmod(current, 0o555)


def install_release(config: ControllerConfig, source: ValidatedRelease) -> ValidatedRelease:
    final = config.releases_dir / source.release_id
    if final.exists():
        installed = validate_release(final)
        require(installed.manifest == source.manifest, f"installed release {source.release_id} differs from incoming release")
        return installed

    temporary = config.releases_dir / f".{source.release_id}.{os.getpid()}.tmp"
    require(not temporary.exists(), f"temporary release directory already exists: {temporary}")
    try:
        shutil.copytree(source.root, temporary, symlinks=False)
        copied = validate_release(temporary)
        require(copied.release_id == source.release_id, "copied release identity changed during staging")
        os.replace(temporary, final)
        make_immutable(final)
    finally:
        if temporary.exists():
            shutil.rmtree(temporary, ignore_errors=True)
    return validate_release(final)


def publish_astro_assets(config: ControllerConfig, release: ValidatedRelease) -> None:
    if config.astro_assets_root is None:
        return
    destination_root = config.astro_assets_root / "_astro"
    destination_root.mkdir(parents=True, exist_ok=True)
    assets = [entry for entry in release.manifest["output"]["assets"] if entry["path"].startswith("_astro/")]
    for entry in assets:
        relative = Path(entry["path"]).relative_to("_astro")
        source = release.public_dir / entry["path"]
        destination = destination_root / relative
        destination.parent.mkdir(parents=True, exist_ok=True)
        if destination.exists():
            require(destination.is_file() and sha256_file(destination) == entry["sha256"], f"immutable Astro asset collision: {entry['path']}")
            continue
        atomic_write(destination, source.read_bytes(), 0o444)


def route_map(release: ValidatedRelease) -> dict[str, dict[str, Any]]:
    return {entry["url"]: entry for entry in release.route_manifest["routes"]}


def asset_map(release: ValidatedRelease) -> dict[str, dict[str, Any]]:
    return {f"/{entry['path']}": entry for entry in release.manifest["output"]["assets"]}


def affected_urls(old: ValidatedRelease | None, new: ValidatedRelease) -> list[str]:
    old_routes = route_map(old) if old else {}
    new_routes = route_map(new)
    old_assets = asset_map(old) if old else {}
    new_assets = asset_map(new)
    affected: set[str] = set()

    for url in set(old_routes) | set(new_routes):
        if old_routes.get(url, {}).get("sha256") != new_routes.get(url, {}).get("sha256"):
            affected.add(url)
    for url in set(old_assets) | set(new_assets):
        if url.startswith("/_astro/"):
            continue
        if old_assets.get(url, {}).get("sha256") != new_assets.get(url, {}).get("sha256"):
            affected.add(url)
    return sorted(affected)


def validate_transition(old: ValidatedRelease | None, new: ValidatedRelease) -> None:
    declared_previous = new.manifest["output"]["previousReleaseId"]
    actual_previous = old.release_id if old else None
    require(declared_previous == actual_previous, f"out-of-order release: expected previousReleaseId {actual_previous!r}, received {declared_previous!r}")

    old_routes = route_map(old) if old else {}
    new_routes = route_map(new)
    expected_removed = sorted(
        ({"path": entry["path"], "url": url} for url, entry in old_routes.items() if url not in new_routes),
        key=lambda entry: entry["url"],
    )
    require(
        new.route_manifest["removedRoutes"] == expected_removed,
        "release removedRoutes does not exactly match the active release transition",
    )


def expected_smoke_statuses(old: ValidatedRelease | None, new: ValidatedRelease) -> dict[str, int]:
    old_routes = route_map(old) if old else {}
    new_routes = route_map(new)
    affected = set(affected_urls(old, new))
    checks: dict[str, int] = {}
    for url in affected:
        if url in new_routes:
            checks[url] = 200
        elif url in old_routes:
            checks[url] = 404
    if not checks:
        for url in ("/blog/", "/search-index.json", "/content-sitemap.xml"):
            if url in new_routes:
                checks[url] = 200
    return checks


def request_status(url: str, timeout: float = 5.0) -> int:
    request = urllib.request.Request(url, headers={"User-Agent": "j12z-content-release-smoke/1.0"})
    try:
        with urllib.request.urlopen(request, timeout=timeout) as response:
            response.read(1)
            return response.status
    except urllib.error.HTTPError as exc:
        return exc.code


def smoke_origin(origin: str, checks: dict[str, int]) -> None:
    origin = origin.rstrip("/")

    def check(item: tuple[str, int]) -> tuple[str, int, int]:
        path, expected = item
        actual = request_status(origin + path)
        return path, expected, actual

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as executor:
        results = list(executor.map(check, checks.items()))
    failures = [f"{path}: expected {expected}, received {actual}" for path, expected, actual in results if expected != actual]
    require(not failures, f"smoke checks failed for {origin}: {'; '.join(failures)}")


def validate_activation_dependencies(config: ControllerConfig) -> None:
    if not config.skip_smoke:
        require(config.local_origin is not None, "local smoke origin is required")
        local = urllib.parse.urlsplit(config.local_origin)
        require(local.scheme in {"http", "https"} and bool(local.netloc), "local smoke origin is invalid")
        require(config.public_origin is not None, "public smoke origin is required")
        public = urllib.parse.urlsplit(config.public_origin)
        require(public.scheme == "https" and bool(public.netloc), "public smoke origin must be HTTPS")
    if not config.skip_purge:
        require(config.public_origin is not None, "public origin is required for Cloudflare purge")
        require(config.cloudflare_zone_id is not None and bool(config.cloudflare_zone_id.strip()), "Cloudflare zone ID is required")
        require(config.cloudflare_token_file is not None and config.cloudflare_token_file.is_file(), "Cloudflare purge token file is required")
        require(bool(config.cloudflare_token_file.read_text().strip()), "Cloudflare purge token is empty")


def cloudflare_purge(config: ControllerConfig, paths: list[str]) -> None:
    if not paths:
        return
    if config.skip_purge:
        return
    require(config.public_origin is not None, "public origin is required for Cloudflare purge")
    require(config.cloudflare_zone_id is not None, "Cloudflare zone ID is required")
    require(config.cloudflare_token_file is not None and config.cloudflare_token_file.is_file(), "Cloudflare purge token file is required")
    token = config.cloudflare_token_file.read_text().strip()
    require(bool(token), "Cloudflare purge token is empty")

    absolute_urls = [config.public_origin.rstrip("/") + path for path in sorted(set(paths))]
    endpoint = f"{config.cloudflare_api_base.rstrip('/')}/zones/{config.cloudflare_zone_id}/purge_cache"
    for index in range(0, len(absolute_urls), MAX_PURGE_URLS_PER_REQUEST):
        payload = json.dumps({"files": absolute_urls[index : index + MAX_PURGE_URLS_PER_REQUEST]}).encode()
        request = urllib.request.Request(
            endpoint,
            data=payload,
            method="POST",
            headers={
                "Authorization": f"Bearer {token}",
                "Content-Type": "application/json",
                "User-Agent": "j12z-content-release/1.0",
            },
        )
        try:
            with urllib.request.urlopen(request, timeout=10) as response:
                body = json.loads(response.read())
        except (urllib.error.URLError, urllib.error.HTTPError, json.JSONDecodeError) as exc:
            raise ReleaseError(f"Cloudflare targeted purge failed: {exc}") from exc
        require(body.get("success") is True, f"Cloudflare targeted purge was rejected: {body.get('errors')!r}")


def smoke_release(config: ControllerConfig, old: ValidatedRelease | None, new: ValidatedRelease) -> None:
    if config.skip_smoke:
        return
    checks = expected_smoke_statuses(old, new)
    require(config.local_origin is not None, "local smoke origin is required")
    smoke_origin(config.local_origin, checks)


def public_smoke(config: ControllerConfig, old: ValidatedRelease | None, new: ValidatedRelease) -> None:
    if config.skip_smoke or config.public_origin is None:
        return
    smoke_origin(config.public_origin, expected_smoke_statuses(old, new))


def state_payload(release: ValidatedRelease, previous_id: str | None, result: str) -> dict[str, Any]:
    return {
        "schemaVersion": "1.0.0",
        "releaseId": release.release_id,
        "previousReleaseId": previous_id,
        "sourceCommit": release.manifest["sourceRelease"]["commit"],
        "rendererCommit": release.manifest["renderer"]["commit"],
        "activatedAt": utc_now(),
        "result": result,
    }


def write_state(config: ControllerConfig, payload: dict[str, Any]) -> None:
    atomic_write(config.state_path, (json.dumps(payload, indent=2, sort_keys=True) + "\n").encode(), 0o644)


def append_log(config: ControllerConfig, event: dict[str, Any]) -> None:
    config.state_dir.mkdir(parents=True, exist_ok=True)
    event = {"timestamp": utc_now(), **event}
    with config.log_path.open("a", encoding="utf-8") as handle:
        handle.write(json.dumps(event, separators=(",", ":"), sort_keys=True) + "\n")
        handle.flush()
        os.fsync(handle.fileno())


def restore_pointers(
    config: ControllerConfig,
    current_target: str | None,
    previous_target: str | None,
    old_state: bytes | None,
) -> None:
    atomic_symlink(config.current_link, current_target)
    atomic_symlink(config.previous_link, previous_target)
    if old_state is None:
        config.state_path.unlink(missing_ok=True)
    else:
        atomic_write(config.state_path, old_state, 0o644)


def prune_releases(config: ControllerConfig) -> None:
    keep_count = max(config.retention, 2)
    protected: set[str] = set()
    for link in (config.current_link, config.previous_link):
        target = pointer_target(config, link)
        if target:
            protected.add(target[1].name)
    candidates = [path for path in config.releases_dir.iterdir() if path.is_dir() and RELEASE_ID_RE.fullmatch(path.name)]
    candidates.sort(key=lambda path: path.stat().st_mtime, reverse=True)
    protected.update(path.name for path in candidates[:keep_count])
    for candidate in candidates:
        if candidate.name in protected:
            continue
        for current_root, dirnames, filenames in os.walk(candidate):
            os.chmod(current_root, 0o755)
            for filename in filenames:
                os.chmod(Path(current_root) / filename, 0o644)
        shutil.rmtree(candidate)


def cleanup_consumed_source(config: ControllerConfig, source_path: Path, release_id: str) -> None:
    try:
        shutil.rmtree(source_path)
    except OSError as exc:
        # Cleanup is outside the atomic activation transaction. Never report a
        # successfully validated/smoked/purged release as failed only because a
        # consumed upload could not be removed; retain an auditable warning.
        append_log(config, {
            "operation": "incoming-cleanup",
            "releaseId": release_id,
            "result": "warning",
            "error": str(exc),
        })


def activate(
    config: ControllerConfig,
    source_path: Path,
    expected_release_id: str | None = None,
    remove_source_on_success: bool = False,
) -> dict[str, Any]:
    try:
        source_info = source_path.lstat()
    except FileNotFoundError as exc:
        raise ReleaseError(f"incoming release directory is missing: {source_path}") from exc
    require(stat.S_ISDIR(source_info.st_mode) and not stat.S_ISLNK(source_info.st_mode), f"incoming release must be a real directory: {source_path}")
    incoming = validate_release(source_path)
    validate_activation_dependencies(config)
    if expected_release_id is not None:
        require(bool(RELEASE_ID_RE.fullmatch(expected_release_id)), f"expected release ID is invalid: {expected_release_id!r}")
        require(incoming.release_id == expected_release_id, f"incoming directory ID mismatch: expected {expected_release_id}, received {incoming.release_id}")
    with activation_lock(config):
        current_target_info = pointer_target(config, config.current_link)
        previous_target_info = pointer_target(config, config.previous_link)
        current = validate_release(current_target_info[1]) if current_target_info else None

        if current and current.release_id == incoming.release_id:
            append_log(config, {"operation": "activate", "releaseId": incoming.release_id, "result": "already-active"})
            if remove_source_on_success:
                cleanup_consumed_source(config, source_path, incoming.release_id)
            return state_payload(current, previous_target_info[1].name if previous_target_info else None, "already-active")

        validate_transition(current, incoming)
        actual_previous = current.release_id if current else None

        installed = install_release(config, incoming)
        publish_astro_assets(config, installed)
        purge_paths = affected_urls(current, installed)

        old_current_target = current_target_info[0] if current_target_info else None
        old_previous_target = previous_target_info[0] if previous_target_info else None
        old_state = config.state_path.read_bytes() if config.state_path.exists() else None
        new_target = f"releases/{installed.release_id}/public"
        swapped = False
        purge_attempted = False
        try:
            atomic_symlink(config.previous_link, old_current_target)
            atomic_symlink(config.current_link, new_target)
            write_state(config, state_payload(installed, current.release_id if current else None, "active"))
            swapped = True
            smoke_release(config, current, installed)
            purge_attempted = True
            cloudflare_purge(config, purge_paths)
            public_smoke(config, current, installed)
        except Exception as exc:
            if swapped:
                restore_pointers(config, old_current_target, old_previous_target, old_state)
                if purge_attempted:
                    try:
                        cloudflare_purge(config, purge_paths)
                    except Exception:
                        pass
            append_log(config, {"operation": "activate", "releaseId": installed.release_id, "result": "rolled-back", "error": str(exc)})
            raise

        prune_releases(config)
        result = state_payload(installed, current.release_id if current else None, "active")
        append_log(config, {"operation": "activate", "releaseId": installed.release_id, "previousReleaseId": actual_previous, "purgedUrls": purge_paths, "result": "active"})
        if remove_source_on_success:
            cleanup_consumed_source(config, source_path, installed.release_id)
        return result


def rollback(config: ControllerConfig) -> dict[str, Any]:
    validate_activation_dependencies(config)
    with activation_lock(config):
        current_info = pointer_target(config, config.current_link)
        previous_info = pointer_target(config, config.previous_link)
        require(current_info is not None, "there is no active release to roll back")
        require(previous_info is not None, "there is no previous release to roll back to")
        current = validate_release(current_info[1])
        target = validate_release(previous_info[1])
        # A previous release may be older than the cumulative asset retention
        # window. Restore its immutable hashed assets before moving the pointer.
        publish_astro_assets(config, target)
        purge_paths = affected_urls(current, target)
        old_state = config.state_path.read_bytes() if config.state_path.exists() else None
        swapped = False
        purge_attempted = False
        try:
            atomic_symlink(config.current_link, previous_info[0])
            atomic_symlink(config.previous_link, current_info[0])
            write_state(config, state_payload(target, current.release_id, "rolled-back"))
            swapped = True
            smoke_release(config, current, target)
            purge_attempted = True
            cloudflare_purge(config, purge_paths)
            public_smoke(config, current, target)
        except Exception as exc:
            if swapped:
                restore_pointers(config, current_info[0], previous_info[0], old_state)
                if purge_attempted:
                    try:
                        cloudflare_purge(config, purge_paths)
                    except Exception:
                        pass
            append_log(config, {"operation": "rollback", "releaseId": target.release_id, "result": "restore-failed", "error": str(exc)})
            raise

        result = state_payload(target, current.release_id, "rolled-back")
        append_log(config, {"operation": "rollback", "releaseId": target.release_id, "previousReleaseId": current.release_id, "purgedUrls": purge_paths, "result": "rolled-back"})
        return result


def status(config: ControllerConfig) -> dict[str, Any]:
    ensure_layout(config)
    current = installed_release(config, config.current_link)
    previous = installed_release(config, config.previous_link)
    current_state: dict[str, Any] | None = None
    if current:
        require(config.state_path.is_file(), "active release state file is missing")
        current_state, _ = read_json(config.state_path, "active release state")
        require(current_state.get("releaseId") == current.release_id, "active release state does not match the current pointer")
        require(current_state.get("previousReleaseId") == (previous.release_id if previous else None), "active release state does not match the previous pointer")
    return {
        "schemaVersion": "1.0.0",
        "current": current_state,
        "previousReleaseId": previous.release_id if previous else None,
        "releaseCount": len([path for path in config.releases_dir.iterdir() if path.is_dir() and RELEASE_ID_RE.fullmatch(path.name)]),
    }


def config_from_args(args: argparse.Namespace) -> ControllerConfig:
    cloudflare_zone_id = args.cloudflare_zone_id or os.environ.get("CLOUDFLARE_ZONE_ID")
    if args.cloudflare_zone_id_file:
        zone_path = Path(args.cloudflare_zone_id_file)
        require(zone_path.is_file(), f"Cloudflare zone ID file is missing: {zone_path}")
        cloudflare_zone_id = zone_path.read_text().strip()
    return ControllerConfig(
        root=Path(args.root).resolve(),
        astro_assets_root=Path(args.astro_assets_root).resolve() if args.astro_assets_root else None,
        local_origin=args.local_origin,
        public_origin=args.public_origin,
        cloudflare_zone_id=cloudflare_zone_id,
        cloudflare_token_file=Path(args.cloudflare_token_file).resolve() if args.cloudflare_token_file else None,
        cloudflare_api_base=args.cloudflare_api_base,
        skip_purge=args.skip_purge,
        skip_smoke=args.skip_smoke,
        retention=args.retention,
        lock_timeout=args.lock_timeout,
    )


def add_common_options(parser: argparse.ArgumentParser) -> None:
    parser.add_argument("--root", required=True)
    parser.add_argument("--astro-assets-root")
    parser.add_argument("--local-origin")
    parser.add_argument("--public-origin")
    parser.add_argument("--cloudflare-zone-id")
    parser.add_argument("--cloudflare-zone-id-file")
    parser.add_argument("--cloudflare-token-file")
    parser.add_argument("--cloudflare-api-base", default="https://api.cloudflare.com/client/v4")
    parser.add_argument("--skip-purge", action="store_true")
    parser.add_argument("--skip-smoke", action="store_true")
    parser.add_argument("--retention", type=int, default=3)
    parser.add_argument("--lock-timeout", type=float, default=0.0)


def parse_args(argv: list[str]) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    validate_parser = subparsers.add_parser("validate")
    validate_parser.add_argument("--source", required=True)

    activate_parser = subparsers.add_parser("activate")
    activate_parser.add_argument("--source", required=True)
    activate_parser.add_argument("--expected-release-id")
    activate_parser.add_argument("--remove-source-on-success", action="store_true")
    add_common_options(activate_parser)

    rollback_parser = subparsers.add_parser("rollback")
    add_common_options(rollback_parser)

    status_parser = subparsers.add_parser("status")
    status_parser.add_argument("--root", required=True)

    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv or sys.argv[1:])
    try:
        if args.command == "validate":
            release = validate_release(Path(args.source))
            result = {"valid": True, "releaseId": release.release_id, "routes": len(release.route_manifest["routes"]), "assets": len(release.manifest["output"]["assets"])}
        elif args.command == "activate":
            result = activate(
                config_from_args(args),
                Path(args.source),
                args.expected_release_id,
                args.remove_source_on_success,
            )
        elif args.command == "rollback":
            result = rollback(config_from_args(args))
        elif args.command == "status":
            result = status(ControllerConfig(root=Path(args.root).resolve()))
        else:
            raise ReleaseError(f"unsupported command: {args.command}")
    except ReleaseError as exc:
        print(f"[j12z-content-release] {exc}", file=sys.stderr)
        return 1
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
