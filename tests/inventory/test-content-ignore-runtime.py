#!/usr/bin/env python3
"""Optional real Mutagen 0.18.1 ignore test, isolated local endpoints only.

No remote connection; preserves fixtures/session state for inspection. Pauses
its session and stops only its own isolated daemon, including on failure.
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

root = Path(__file__).resolve().parents[2]
profile = root / "hosts/marigold/services/content-sync/mimicontent-live-mirror.json"
mutagen = Path(sys.argv[1]) if len(sys.argv) > 1 else Path.home() / ".local/libexec/live-mirror/mutagen/0.18.1/bin/mutagen"
assert subprocess.check_output([str(mutagen), "version"], text=True).strip() == "0.18.1"
fixture = Path(tempfile.mkdtemp(prefix="content-ignore-800-"))
alpha, beta = fixture / "alpha", fixture / "beta"
alpha.mkdir()
beta.mkdir()
env = dict(os.environ, MUTAGEN_DATA_DIRECTORY=str(fixture / "mutagen"))
patterns = subprocess.check_output([
    sys.executable, str(root / "ops/mutagen/live-mirror/profile.py"), "ignores", str(profile),
    "--repo-root", str(root), "--common-ignores", str(root / "ops/mutagen/live-mirror/common-ignores.txt"),
], text=True).splitlines()
visible = "apps/kiwifs/internal/storage/local.go"
blocked = [
    "storage/persistent", "apps/other/storage/persistent",
    "apps/kiwifs/internal/storage/.env",
    "apps/kiwifs/internal/storage/secrets/key",
    "apps/kiwifs/internal/storage/private.sqlite",
    "apps/kiwifs/tmp/binary", "apps/kiwifs/ui/dist/index.html",
    "apps/kiwifs/ui/node_modules/dependency", "apps/kiwifs/kiwifs",
    "apps/kiwifs/ui-dist.tar.gz", "apps/kiwifs/ui/demo-static/index.html",
    "apps/kiwifs/ui/storybook-static/index.html",
    "apps/kiwifs/ui/tsconfig.app.tsbuildinfo", "apps/kiwifs/ui/tsconfig.node.tsbuildinfo",
    "apps/kiwifs/ui/.npmrc", ".CONTENT_MUTAGEN_MIRROR", ".pi-cwd-placeholder",
    "content/article.md", "exports/export.json", ".kiwi/state/database",
    ".logs/runtime", ".pi/session", "apps/kiwifs/.kiwi/server.lock",
]
for name in [visible, *blocked]:
    p = alpha / name
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text("alpha-source\n")
for name in blocked:
    p = beta / name
    p.parent.mkdir(parents=True, exist_ok=True)
    p.write_text("beta-preserve\n")

def run(*args):
    return subprocess.run([str(mutagen), *args], env=env, check=True, timeout=60)

created = False
try:
    run("daemon", "start")
    args = ["sync", "create", "--name", "content-ignore-test", "--mode", "one-way-replica", "--no-global-configuration", "--ignore-vcs"]
    for pattern in patterns:
        args.extend(["--ignore", pattern])
    run(*args, str(alpha), str(beta))
    created = True
    run("sync", "flush", "content-ignore-test")
    assert (beta / visible).read_text() == "alpha-source\n"
    for name in blocked:
        assert (beta / name).read_text() == "beta-preserve\n", name
    print(f"PASS: Go source propagated; {len(blocked)} excluded Beta files unchanged")
finally:
    if created:
        run("sync", "pause", "content-ignore-test")
    run("daemon", "stop")
    print(f"Fixtures and state preserved: {fixture}")
