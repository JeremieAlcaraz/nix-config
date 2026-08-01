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

# Fixture OSS Observatory source repo standing in for the real one: build/pb:install
# just need to leave the expected files behind on the "guest" filesystem via the
# fake ssh harness below, since actual npm/node execution happens remotely.
OSS_REPO="$TMP/oss-observatory"
mkdir -p "$OSS_REPO"
git -C "$OSS_REPO" init -q
git -C "$OSS_REPO" config user.email fixture@example.invalid
git -C "$OSS_REPO" config user.name Fixture
echo '{}' >"$OSS_REPO/package.json"
git -C "$OSS_REPO" add .
git -C "$OSS_REPO" commit -qm init
OSS_REF="$(git -C "$OSS_REPO" rev-parse HEAD)"

TEST_POLICY="$TMP/policy.json"
jq --arg repo "$OSS_REPO" --arg ref "$OSS_REF" '
  .result_overrides = {}
  | .host_adapters.cosmos.oss_source_repo = $repo
  | .host_adapters.cosmos.oss_source_ref = $ref
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"cosmos","template":0,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:subvol-127-disk-0,size=24G","tags":"app;cosmos;daisy;oss","cores":2,"memory":2048,"swap":1024}
JSON

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys, shutil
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
    raise SystemExit(9)
if os.environ.get("FAKE_RUNTIME_FAIL") == "1" and "start-production.mjs" in command:
    raise SystemExit(8)


def exists():
    return state.exists()


def status():
    return state.read_text().strip() if exists() else "absent"


def guest_path(p):
    return remote_fs / "guest" / p.lstrip("/")


if "pvesh get /cluster/resources" in command:
    values = [{"id": "lxc/127", "vmid": 127, "name": "cosmos", "status": "running", "node": "daisy", "template": 0}]
    if exists():
        values.append({"id": "lxc/9127", "vmid": 9127, "name": "cosmos-cert", "status": status(), "node": "daisy", "template": 0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if exists():
        values.append({"volid": "local-zfs:subvol-9127-disk-0", "content": "rootdir"})
    print(json.dumps(values))
elif "pveam list 'local'" in command:
    print("local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst")
elif "lxc/127/config" in command:
    print(json.dumps(production))
elif re.search(r"pct status '?127'?", command):
    print("status: running")
elif re.search(r"pct status '?9127'?", command):
    if not exists():
        raise SystemExit(2)
    print("status: " + status())
elif "cd " in command and "./scripts/ct-up.sh" in command:
    if exists():
        raise SystemExit(3)
    state.write_text("running")
    device.touch()
    print(json.dumps({"ctid": 9127, "name": "cosmos-cert", "node": "daisy", "tailscale_ip": "192.0.2.20"}))
elif "umask 077" in command and "/tmp/cosmos-cert" in command:
    pass
elif "chmod 600 '/tmp/cosmos-cert" in command:
    pass
elif "rm -f" in command and "/tmp/cosmos-cert" in command:
    pass
elif "apt-get update && apt-get install" in command:
    assert "nodejs" in command and "restic" in command
elif "curl -fsSL https://rclone.org/install.sh" in command:
    pass
elif "pct exec '9127' -- sh -lc" in command and command.count("hostname") == 1 and "test" in command:
    pass
elif re.search(r"pct push '9127' '?([^' ]+)'? '?([^' ]+)'? --perms (\d+)", command):
    m = re.search(r"pct push '9127' '?([^' ]+)'? '?([^' ]+)'? --perms (\d+)", command)
    src, dst, mode = m.group(1), m.group(2), m.group(3)
    staged = remote_fs / "staged" / src.lstrip("/")
    if not staged.exists():
        raise SystemExit(4)
    target = guest_path(dst)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(staged.read_bytes())
    os.chmod(target, int(mode, 8))
elif "mkdir -p /opt/oss-cert/app && tar -xzf /root/oss-source.tgz" in command:
    (guest_path("/opt/oss-cert/app")).mkdir(parents=True, exist_ok=True)
elif "npm ci && npm run validate && npm run build && npm run pb:install" in command:
    app = guest_path("/opt/oss-cert/app")
    (app / "dist").mkdir(parents=True, exist_ok=True)
    (app / "dist" / "index.html").write_text("<html></html>")
    (app / ".bin").mkdir(parents=True, exist_ok=True)
    binpath = app / ".bin" / "pocketbase"
    binpath.write_text("#!/bin/sh\necho fixture-pocketbase\n")
    os.chmod(binpath, 0o755)
elif "test -x /opt/oss-cert/app/.bin/pocketbase" in command:
    pass
elif "mkdir -p /root/.config/rclone /root/.config/restic" in command:
    pass
elif re.search(r"pct exec '127' -- cat (\S+)", command):
    m = re.search(r"pct exec '127' -- cat (\S+)", command)
    path = m.group(1)
    if "restic/password" in path:
        print("fake-restic-password")
    elif "rclone.conf" in path:
        print("[gdrive_capsule]\ntype = drive\n")
    else:
        raise SystemExit(6)
elif "restic snapshots --no-lock" in command:
    print(snapshot_json)
elif re.search(r'rm -rf "(/tmp/cosmos-cert-[^"]*-restore)" && mkdir -p "\1"', command):
    m = re.search(r'rm -rf "(/tmp/cosmos-cert-[^"]*-restore)" && mkdir -p "\1"', command)
    restore_dir = guest_path(m.group(1))
    shutil.rmtree(restore_dir, ignore_errors=True)
    restore_dir.mkdir(parents=True, exist_ok=True)
elif "restic restore latest" in command:
    m = re.search(r'--target "([^"]+)"', command)
    restore_dir = guest_path(m.group(1))
    pb_data = restore_dir / "opt/daisy-apps/oss/data/pb_data"
    pb_data.mkdir(parents=True, exist_ok=True)
    import sqlite3
    conn = sqlite3.connect(pb_data / "data.db")
    conn.execute("CREATE TABLE items (id INTEGER PRIMARY KEY)")
    conn.commit()
    conn.close()
    conn = sqlite3.connect(pb_data / "auxiliary.db")
    conn.execute("CREATE TABLE _params (id INTEGER PRIMARY KEY)")
    conn.commit()
    conn.close()
elif "python3 /root/validate-restored-backup.py" in command:
    m = re.search(r"validate-restored-backup\.py '([^']+)'", command)
    restored_root = guest_path(m.group(1))
    import sqlite3
    conn = sqlite3.connect(restored_root / "pb_data" / "data.db")
    assert conn.execute("select count(*) from sqlite_master where type='table' and name='items'").fetchone()[0] == 1
    conn.close()
    print(json.dumps({"status": "ok", "table_count": 1, "has_items_collection": True}))
elif "rm -rf /opt/oss-cert/data && mkdir -p /opt/oss-cert/data/pb_data" in command:
    synthetic = guest_path("/opt/oss-cert/data/pb_data")
    shutil.rmtree(synthetic.parent, ignore_errors=True)
    synthetic.mkdir(parents=True, exist_ok=True)
elif "start-production.mjs >/var/log/oss-cert.log" in command:
    assert "POCKETBASE_SKIP_SETUP=1" not in command
    assert "POCKETBASE_SUPERUSER_EMAIL=cosmos-cert@example.invalid" in command
    assert "/tmp/cosmos-cert-" not in command, "restored production state reached synthetic runtime"
    (remote_fs / "markers").mkdir(parents=True, exist_ok=True)
    (remote_fs / "markers" / "synthetic-started").touch()
elif "curl -fsS http://127.0.0.1:19768/api/health" in command and "for i in" in command:
    if not (remote_fs / "markers" / "synthetic-started").exists():
        raise SystemExit(6)
elif "curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:19768/api/health" in command:
    pass
elif "kill $(cat /run/oss-cert.pid)" in command or "kill \\$(cat /run/oss-cert.pid)" in command:
    pass
elif "pct exec '9127' -- sh -lc 'rm -rf \"/tmp/cosmos-cert" in command:
    pass
elif "pct exec '127' -- sh -lc 'systemctl show oss.service" in command:
    print("MainPID=1234\nActiveState=active\nSubState=running")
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
if hostname == "cosmos-cert" and os.path.exists(state):
    print(json.dumps({"id":"nCosmosCertFixture","hostname":"cosmos-cert","name":"cosmos-cert.example"}))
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
assert args[args.index("--device-id")+1] == "nCosmosCertFixture"
assert args[args.index("--expect-hostname")+1] == "cosmos-cert"
assert "--apply" in args
os.remove(state)
print("deleted nCosmosCertFixture")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

AUTHKEY_STATE="$TMP/authkey-state"
cat >"$TMP/bin/ts-authkey-create.py" <<PY
#!/usr/bin/env python3
import sys
from pathlib import Path
args = sys.argv[1:]
description = args[args.index("--description") + 1]
assert ":" not in description, f"unsanitized description reached ts-authkey-create.py: {description!r}"
key_file = Path(args[args.index("--key-file") + 1])
id_file = Path(args[args.index("--id-file") + 1])
key_file.write_text("tskey-fixture")
id_file.write_text("kCosmosCertFixture")
Path("$AUTHKEY_STATE").touch()
print("created single-use ephemeral auth key kCosmosCertFixture")
PY
chmod +x "$TMP/bin/ts-authkey-create.py"
cat >"$TMP/bin/ts-authkey-revoke.py" <<PY
#!/usr/bin/env python3
import os, sys
from pathlib import Path
if os.environ.get("FAKE_AUTHKEY_REVOKE_FAIL") == "1": raise SystemExit(7)
args = sys.argv[1:]
assert args[args.index("--key-id")+1] == "kCosmosCertFixture"
Path("$AUTHKEY_STATE").unlink(missing_ok=True)
print("revoked auth key kCosmosCertFixture")
PY
chmod +x "$TMP/bin/ts-authkey-revoke.py"

SNAPSHOT_JSON='[{"time":"2026-07-20T03:40:00Z","hostname":"cosmos","short_id":"91d98b7e"},{"time":"2026-07-27T03:41:26Z","hostname":"cosmos","short_id":"a15b8f2f"}]'

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host cosmos --output "$output" >/dev/null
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
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  TS_AUTHKEY_CREATE="$TMP/bin/ts-authkey-create.py" TS_AUTHKEY_REVOKE="$TMP/bin/ts-authkey-revoke.py" \
  PATH="$TMP/bin:$PATH" \
  "$@" "$RUNNER" cosmos apply "$confirmation"
}

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-cosmos.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.restore == "PASS" and .phases.synthetic_runtime == "PASS" and .phases.health == "PASS" and .phases.production_immutable == "PASS"' "$history" >/dev/null
if grep -E "pct (destroy|stop|shutdown|set) '127'" "$TMP/success-commands.log"; then
  echo "production Cosmos CT was mutated during certification" >&2
  exit 1
fi

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
printf 'stopped\n' >"$TMP/collision-vm"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q './scripts/ct-up.sh' "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1; then echo "expected restore failure" >&2; exit 1; fi
[[ ! -e "$TMP/restore-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/restore-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case runtime-fail env FAKE_RUNTIME_FAIL=1 >"$TMP/runtime-fail.log" 2>&1; then echo "expected runtime failure" >&2; exit 1; fi
[[ ! -e "$TMP/runtime-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/runtime-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case authkey-fail env FAKE_AUTHKEY_REVOKE_FAIL=1 >"$TMP/authkey-fail.log" 2>&1; then echo "expected authkey revoke failure" >&2; exit 1; fi
[[ ! -e "$TMP/authkey-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/authkey-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]
rm -f "$AUTHKEY_STATE"

printf 'Cosmos certification adapter tests passed\n'
