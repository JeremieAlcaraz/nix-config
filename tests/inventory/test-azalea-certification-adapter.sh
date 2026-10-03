#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/tests/inventory/lib/certification-fixture-mode.sh"
certification_fixture_mode_enable
RUNNER="$ROOT/scripts/inventory/run-host-certification.sh"
PLANNER="$ROOT/scripts/inventory/plan-fleet-certification.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/remote-fs"

# Build a tiny local Git repo that stands in for j12zcontent: `just
# kiwi-build-native` writes a small deterministic binary whose real SHA-256 is
# computed below and pinned into the test policy override, exactly like the
# real release.conf pins a reviewed commit and checksum.
CONTENT_REPO="$TMP/j12zcontent"
mkdir -p "$CONTENT_REPO/scripts"
git -C "$CONTENT_REPO" init -q 2>/dev/null || { mkdir -p "$CONTENT_REPO"; git -C "$CONTENT_REPO" init -q; }
git -C "$CONTENT_REPO" config user.email fixture@example.invalid
git -C "$CONTENT_REPO" config user.name Fixture
cat >"$CONTENT_REPO/justfile" <<'EOF'
kiwi-build-native:
	bash scripts/build.sh
EOF
cat >"$CONTENT_REPO/scripts/build.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mkdir -p dist/kiwifs
printf 'FAKE-KIWIFS-BINARY-%s\n' "${KIWIFS_VERSION:-dev}" >dist/kiwifs/kiwifs-linux-amd64
EOF
chmod +x "$CONTENT_REPO/scripts/build.sh"
git -C "$CONTENT_REPO" add .
git -C "$CONTENT_REPO" commit -qm init
CONTENT_REF="$(git -C "$CONTENT_REPO" rev-parse HEAD)"
CONTENT_TAG="j12zcontent-fixture"
( cd "$CONTENT_REPO" && KIWIFS_VERSION="$CONTENT_TAG" bash scripts/build.sh )
CONTENT_SHA="$(shasum -a 256 "$CONTENT_REPO/dist/kiwifs/kiwifs-linux-amd64" | awk '{print $1}')"
rm -rf "$CONTENT_REPO/dist"

TEST_POLICY="$TMP/policy.json"
jq --arg ref "$CONTENT_REF" --arg tag "$CONTENT_TAG" --arg sha "$CONTENT_SHA" --arg repo "$CONTENT_REPO" '
  .result_overrides = {"azalea": {"result": "PENDING"}}
  | .host_adapters.azalea.content_source_repo = $repo
  | .host_adapters.azalea.content_source_ref = $ref
  | .host_adapters.azalea.content_source_tag = $tag
  | .host_adapters.azalea.content_binary_sha256 = $sha
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"azalea","template":0,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:subvol-128-disk-0,size=16G","tags":"app;azalea;content;daisy","cores":1,"memory":1024,"swap":512}
JSON

# A single Python "remote" simulates both the Proxmox node (pvesh/pct/pveam)
# and one guest filesystem for the disposable CT, so scp/pct-push/sha256sum
# and restic snapshot/restore behavior are checked for real rather than
# merely marker-touched.
cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys, hashlib, shutil
from pathlib import Path
command = sys.argv[-1]
remote_fs = Path(os.environ["FAKE_REMOTE_FS"])
state = Path(os.environ["FAKE_PVE_STATE"])
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
device = Path(os.environ["FAKE_DEVICE_STATE"])
snapshot_json = os.environ["FAKE_SNAPSHOT_JSON"]
log = Path(os.environ["FAKE_COMMAND_LOG"])
with log.open("a") as handle:
    handle.write(command + "\n")
if os.environ.get("FAKE_RESTORE_FAIL") == "1" and "restic restore latest" in command:
    print("simulated restore failure", file=sys.stderr)
    raise SystemExit(9)


def exists():
    return state.exists()


def status():
    return state.read_text().strip() if exists() else "absent"


def guest_path(p):
    return remote_fs / "guest" / p.lstrip("/")


if "pvesh get /cluster/resources" in command:
    values = [{"id": "lxc/128", "vmid": 128, "name": "azalea", "status": "running", "node": "daisy", "template": 0}]
    if exists():
        values.append({"id": "lxc/9128", "vmid": 9128, "name": "azalea-cert", "status": status(), "node": "daisy", "template": 0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if exists():
        values.append({"volid": "local-zfs:subvol-9128-disk-0", "content": "rootdir"})
    print(json.dumps(values))
elif "pveam list 'local'" in command:
    template_marker = remote_fs / "template-present"
    if os.environ.get("FAKE_TEMPLATE_MISSING") == "1" and not template_marker.exists():
        raise SystemExit(1)
    print("local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst")
elif "pveam update" in command and "pveam available" in command and "pveam download" in command:
    if os.environ.get("FAKE_TEMPLATE_DOWNLOAD_FAIL") == "1":
        raise SystemExit(2)
    (remote_fs / "template-present").touch()
elif "lxc/128/config" in command:
    print(json.dumps(production))
elif re.search(r"pct status '?128'?", command):
    print("status: running")
elif re.search(r"pct status '?9128'?", command):
    if not exists():
        raise SystemExit(2)
    print("status: " + status())
elif "cd " in command and "./scripts/ct-up.sh" in command:
    if exists():
        raise SystemExit(3)
    state.write_text("running")
    device.touch()
    # Real pct create writes progress to stdout before ct-up.sh emits its final
    # JSON status object. The adapter must extract the JSON rather than assume
    # stdout contains nothing else.
    print("Creating filesystem with parameters: -b 4096")
    if os.environ.get("FAKE_PROVIDER_FAIL_AFTER_CREATE") == "1":
        raise SystemExit(23)
    print(json.dumps({"ctid": 9128, "name": "azalea-cert", "node": "daisy", "tailscale_ip": "192.0.2.20"}))
elif "umask 077" in command and "/tmp/azalea-cert" in command:
    pass
elif "chmod 600 '/tmp/azalea-cert" in command:
    pass
elif "rm -f" in command and "/tmp/azalea-cert" in command:
    pass
elif "apt-get update && apt-get install" in command:
    assert "restic" in command
    assert "unzip" in command, "rclone.org installer requires an archive extractor"
    assert "rsync" in command, "restored backup-source deployment requires rsync"
elif "curl -fsSL https://rclone.org/install.sh" in command:
    pass
elif "pct exec '9128' -- sh -lc" in command and "hostname" in command:
    pass
elif re.search(r"pct push '9128' (\S+) (\S+) --perms (\d+)", command):
    m = re.search(r"pct push '9128' (\S+) (\S+) --perms (\d+)", command)
    src, dst, mode = m.group(1), m.group(2), m.group(3)
    staged = remote_fs / "staged" / src.lstrip("/")
    if not staged.exists():
        raise SystemExit(4)
    target = guest_path(dst)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(staged.read_bytes())
    os.chmod(target, int(mode, 8))
elif "sha256sum /root/kiwifs | grep" in command:
    m = re.search(r"\^([0-9a-f]{64})", command)
    expected = m.group(1)
    actual = hashlib.sha256(guest_path("/root/kiwifs").read_bytes()).hexdigest()
    if actual != expected:
        raise SystemExit(5)
elif "mkdir -p /root/.config/rclone /root/.config/restic" in command:
    pass
elif re.search(r"pct exec '128' -- cat (\S+)", command):
    m = re.search(r"pct exec '128' -- cat (\S+)", command)
    path = m.group(1)
    if "restic/password" in path:
        print("fake-restic-password")
    elif "rclone.conf" in path:
        print("[gdrive_capsule]\ntype = drive\n")
    else:
        raise SystemExit(6)
elif "restic snapshots --no-lock" in command:
    print(snapshot_json)
elif re.search(r'rm -rf "(/tmp/azalea-cert-[^"]*-restore)" && mkdir -p "\1"', command):
    m = re.search(r'rm -rf "(/tmp/azalea-cert-[^"]*-restore)" && mkdir -p "\1"', command)
    restore_dir = guest_path(m.group(1))
    shutil.rmtree(restore_dir, ignore_errors=True)
    restore_dir.mkdir(parents=True, exist_ok=True)
elif "restic restore latest" in command:
    m = re.search(r'--target "([^"]+)"', command)
    restore_dir = guest_path(m.group(1))
    serve_root = restore_dir / "opt/daisy-apps/content/backup-source/serve-root"
    serve_root.mkdir(parents=True, exist_ok=True)
    (serve_root / "index.md").write_text("# restored content\n")
    print("restore complete")
elif "find " in command and "-type f | wc -l" in command:
    m = re.search(r'find "([^"]+)"', command)
    restore_dir = guest_path(m.group(1))
    count = sum(1 for _ in restore_dir.rglob("*") if _.is_file())
    print(count)
elif "mkdir -p /opt/daisy-apps/content/bin /opt/daisy-apps/content/serve-root" in command:
    m = re.search(
        r'cp /root/kiwifs (\S+);.*ln -sfn (\S+) (\S+);.*grep -q "\^([0-9a-f]{64})\s*";.*test -d "([^"]+)";.*rsync -a "([^"]+)" (\S+)/',
        command,
    )
    if not m:
        raise SystemExit(7)
    versioned, link_target, link_path, expected_sha, restore_serve_root, rsync_src, rsync_dst = m.groups()
    src = guest_path("/root/kiwifs")
    dst = guest_path(versioned)
    dst.parent.mkdir(parents=True, exist_ok=True)
    dst.write_bytes(src.read_bytes())
    link = guest_path(link_path)
    link.parent.mkdir(parents=True, exist_ok=True)
    if link.exists() or link.is_symlink():
        link.unlink()
    link.symlink_to(dst.name)
    actual = hashlib.sha256(link.read_bytes()).hexdigest()
    if actual != expected_sha:
        raise SystemExit(8)
    restore_root = guest_path(restore_serve_root)
    if not restore_root.is_dir():
        raise SystemExit(10)
    dst_root = guest_path(rsync_dst)
    dst_root.mkdir(parents=True, exist_ok=True)
    for item in restore_root.rglob("*"):
        if item.is_file():
            rel = item.relative_to(restore_root)
            target = dst_root / rel
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_bytes(item.read_bytes())
elif "kiwifs --version" in command:
    print(os.environ.get("FAKE_CONTENT_TAG", ""))
elif "test -f /opt/daisy-apps/content/serve-root/index.md" in command:
    if not guest_path("/opt/daisy-apps/content/serve-root/index.md").exists():
        raise SystemExit(11)
elif "pct exec '9128' -- sh -lc" in command and "rm -rf" in command and "/tmp/azalea-cert" in command:
    pass
elif "pct shutdown" in command or "pct stop" in command:
    if exists():
        state.write_text("stopped")
elif "pct destroy" in command:
    state.unlink(missing_ok=True)
else:
    print("unhandled fake SSH command: " + command, file=sys.stderr)
    raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"

cat >"$TMP/bin/scp" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
args=()
for a in "$@"; do args+=("$a"); done
n=${#args[@]}
src="${args[$((n-2))]}"
dst="${args[$((n-1))]}"
remote_path="${dst#*:}"
staged="$FAKE_REMOTE_FS/staged${remote_path}"
mkdir -p "$(dirname "$staged")"
cp "$src" "$staged"
EOF
chmod +x "$TMP/bin/scp"

DEVICE_STATE="$TMP/device-state"
cat >"$TMP/bin/ts-device-find.py" <<PY
#!/usr/bin/env python3
import json, os, sys
state = "$DEVICE_STATE"
args = sys.argv[1:]
hostname = args[args.index("--hostname") + 1]
if hostname == "azalea-cert" and os.path.exists(state):
    print(json.dumps({"id":"nAzaleaCertFixture","hostname":"azalea-cert","name":"azalea-cert.example"}))
    raise SystemExit(0)
if "--allow-zero" in args: raise SystemExit(0)
raise SystemExit(1)
PY
chmod +x "$TMP/bin/ts-device-find.py"
cat >"$TMP/bin/ts-device-delete.py" <<PY
#!/usr/bin/env python3
import os, sys
state = "$DEVICE_STATE"
if os.environ.get("FAKE_DEVICE_DELETE_FAIL") == "1": raise SystemExit(7)
args = sys.argv[1:]
assert args[args.index("--device-id")+1] == "nAzaleaCertFixture"
assert args[args.index("--expect-hostname")+1] == "azalea-cert"
assert "--apply" in args
os.remove(state)
print("deleted nAzaleaCertFixture")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

AUTHKEY_STATE="$TMP/authkey-state"
cat >"$TMP/bin/ts-authkey-create.py" <<PY
#!/usr/bin/env python3
import sys
from pathlib import Path
args = sys.argv[1:]
description = args[args.index("--description") + 1]
# The real Tailscale API rejects description values containing ':' (HTTP 400
# "description had invalid characters"); the adapter must sanitize the
# confirmation token before passing it through.
assert ":" not in description, f"unsanitized description reached ts-authkey-create.py: {description!r}"
key_file = Path(args[args.index("--key-file") + 1])
id_file = Path(args[args.index("--id-file") + 1])
key_file.write_text("tskey-fixture")
id_file.write_text("kAzaleaCertFixture")
Path("$AUTHKEY_STATE").touch()
print("created single-use ephemeral auth key kAzaleaCertFixture")
PY
chmod +x "$TMP/bin/ts-authkey-create.py"
cat >"$TMP/bin/ts-authkey-revoke.py" <<PY
#!/usr/bin/env python3
import os, sys
from pathlib import Path
if os.environ.get("FAKE_AUTHKEY_REVOKE_FAIL") == "1": raise SystemExit(7)
args = sys.argv[1:]
assert args[args.index("--key-id")+1] == "kAzaleaCertFixture"
Path("$AUTHKEY_STATE").unlink(missing_ok=True)
print("revoked auth key kAzaleaCertFixture")
PY
chmod +x "$TMP/bin/ts-authkey-revoke.py"

SNAPSHOT_JSON='[{"time":"2026-07-20T03:53:14Z","hostname":"azalea","short_id":"954b6ce8"},{"time":"2026-07-26T03:51:32Z","hostname":"azalea","short_id":"5f4f0de5"}]'

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host azalea --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

run_case() {
  local name="$1" state_home="$TMP/$1-state" vm="$TMP/$1-vm" remote_fs="$TMP/$1-remote-fs" command_log="$TMP/$1-commands.log"
  shift
  mkdir -p "$remote_fs"
  local confirmation
  confirmation="$(plan_confirmation "$state_home")"
  XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  SSH_BIN="$TMP/bin/ssh" LXC_PROVIDER_DIR="/root/pve-ct-provider" \
  FAKE_PVE_STATE="$vm" FAKE_REMOTE_FS="$remote_fs" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" \
  FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_SNAPSHOT_JSON="$SNAPSHOT_JSON" FAKE_COMMAND_LOG="$command_log" \
  FAKE_CONTENT_TAG="$CONTENT_TAG" \
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  TS_AUTHKEY_CREATE="$TMP/bin/ts-authkey-create.py" TS_AUTHKEY_REVOKE="$TMP/bin/ts-authkey-revoke.py" \
  PATH="$TMP/bin:$PATH" \
  "$@" "$RUNNER" azalea apply "$confirmation"
}

# Success: create, real KiwiFS build+checksum, real restic restore into the
# disposable guest filesystem, health checks, then complete cleanup.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-azalea.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.restore == "PASS" and .phases.health == "PASS" and .phases.kiwifs_build == "PASS" and .phases.production_immutable == "PASS"' "$history" >/dev/null
# Production CTID 128 is only ever read, never mutated.
if grep -E "pct (destroy|stop|shutdown|set) '128'" "$TMP/success-commands.log"; then
  echo "production Azalea CT was mutated during certification" >&2
  exit 1
fi
grep -q "pct exec '128' -- cat" "$TMP/success-commands.log"
# The restored serve-root actually reached the deployed guest path.
test -f "$TMP/success-remote-fs/guest/opt/daisy-apps/content/serve-root/index.md"

# Collision: pre-existing temp CT is preserved and no provider create runs.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
printf 'stopped\n' >"$TMP/collision-vm"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q './scripts/ct-up.sh' "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# Restore failure: CT, device and auth key are all still cleaned up.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1; then echo "expected restore failure" >&2; exit 1; fi
[[ ! -e "$TMP/restore-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/restore-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# A provider failure after CT creation and Tailscale join is adopted from the
# preflight-proven identities before exit, so cleanup still removes the CT,
# device and auth key even though no valid provider JSON was returned.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case provider-fail env FAKE_PROVIDER_FAIL_AFTER_CREATE=1 >"$TMP/provider-fail.log" 2>&1; then
  echo "expected provider failure" >&2
  exit 1
fi
[[ ! -e "$TMP/provider-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/provider-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# Auth-key revoke failure remains visible and blocks the matrix.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case authkey-fail env FAKE_AUTHKEY_REVOKE_FAIL=1 >"$TMP/authkey-fail.log" 2>&1; then echo "expected authkey revoke failure" >&2; exit 1; fi
[[ ! -e "$TMP/authkey-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/authkey-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]
rm -f "$AUTHKEY_STATE"

# Missing OS template is auto-downloaded from the Proxmox catalog, mirroring
# provision-host.sh, and the row proceeds normally afterward.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
run_case template-download env FAKE_TEMPLATE_MISSING=1 >"$TMP/template-download.log"
grep -q "pveam update" "$TMP/template-download-commands.log"
[[ ! -e "$TMP/template-download-state/infra/fleet-certification/active-ledger.json" ]]

# A template download failure (network/catalog issue) is refused before any
# CT is created, and cleans up to nothing owned.
rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case template-download-fail env FAKE_TEMPLATE_MISSING=1 FAKE_TEMPLATE_DOWNLOAD_FAIL=1 >"$TMP/template-download-fail.log" 2>&1; then
  echo "expected template download failure" >&2
  exit 1
fi
[[ ! -e "$TMP/template-download-fail-vm" ]]
! grep -q './scripts/ct-up.sh' "$TMP/template-download-fail-commands.log"
[[ "$(jq -r .status "$TMP/template-download-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

printf 'Azalea certification adapter tests passed\n'
