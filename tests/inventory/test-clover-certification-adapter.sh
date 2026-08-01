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
mkdir -p "$TMP/bin" "$TMP/fixture-release"

# Build a small fixture "release" tarball standing in for the real CLIProxyAPI release.
cat >"$TMP/fixture-release/cli-proxy-api" <<'SH'
#!/bin/sh
echo fixture-cliproxyapi
SH
chmod +x "$TMP/fixture-release/cli-proxy-api"
tar -C "$TMP/fixture-release" -czf "$TMP/cliproxyapi-fixture.tar.gz" cli-proxy-api
FIXTURE_SHA="$(shasum -a 256 "$TMP/cliproxyapi-fixture.tar.gz" | awk '{print $1}')"

cat >"$TMP/bin/curl" <<PY
#!/usr/bin/env python3
import sys, shutil
args = sys.argv[1:]
out = None
if "-o" in args:
    out = args[args.index("-o") + 1]
if out:
    shutil.copyfile("$TMP/cliproxyapi-fixture.tar.gz", out)
PY
chmod +x "$TMP/bin/curl"

TEST_POLICY="$TMP/policy.json"
jq --arg url "http://fixture.invalid/cliproxyapi.tar.gz" --arg sha "$FIXTURE_SHA" '
  .result_overrides = {}
  | .host_adapters.clover.cliproxyapi_url = $url
  | .host_adapters.clover.cliproxyapi_sha256 = $sha
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

SOURCE_CONFIG="$TMP/source-config.json"
cat >"$SOURCE_CONFIG" <<'JSON'
{"hostname":"seedling","template":1,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0,size=100G","tags":"crocus;ct;seedling;template","cores":2,"memory":2048,"swap":2048}
JSON
PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"clover","unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:subvol-115-disk-0,size=100G","tags":"clover;codex;crocus;ct;production;proxy","cores":2,"memory":2048,"swap":2048,"onboot":1,"protection":1}
JSON

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, shutil, sys
from pathlib import Path
command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
device = Path(os.environ["FAKE_DEVICE_STATE"])
remote_fs = Path(os.environ["FAKE_REMOTE_FS"])
markers = Path(os.environ["FAKE_MARKERS"])
log = Path(os.environ["FAKE_COMMAND_LOG"])
remote_fs.mkdir(parents=True, exist_ok=True)
with log.open("a") as handle: handle.write(command + "\n")

def exists(): return state.exists()
def status(): return state.read_text().strip() if exists() else "absent"

if "pvesh get /cluster/resources" in command:
    values = [
      {"id":"lxc/106","vmid":106,"name":"seedling","status":"stopped","node":"crocus","template":1},
      {"id":"lxc/115","vmid":115,"name":"clover","status":"running","node":"crocus","template":0},
    ]
    if exists(): values.append({"id":"lxc/9115","vmid":9115,"name":"clover-cert","status":status(),"node":"crocus","template":0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if exists(): values.append({"volid":"local-zfs:subvol-9115-disk-0","content":"rootdir"})
    print(json.dumps(values))
elif "lxc/106/config" in command: print(json.dumps(source))
elif "lxc/115/config" in command: print(json.dumps(production))
elif re.search(r"pct status '?106", command): print("status: stopped")
elif re.search(r"pct status '?115", command): print("status: running")
elif re.search(r"pct status '?9115", command):
    if not exists(): raise SystemExit(2)
    print("status: " + status())
elif "pct exec '115'" in command and "systemctl show cliproxyapi-codex" in command:
    print("MainPID=2998\nActiveState=active\nSubState=running")
elif "pct exec '115' -- cat /root/.config/restic" in command:
    print("fixture-restic-password")
elif "pct exec '115' -- cat /root/.config/rclone" in command:
    print("[gdrive_crocus]\ntype = drive\ntoken = fixture")
elif "pct clone" in command:
    if exists(): raise SystemExit(3)
    assert "--full 1" in command and "--storage 'local-zfs'" in command
    state.write_text("stopped")
elif "pct set '9115'" in command:
    pass
elif "pct start '9115'" in command:
    state.write_text("running")
elif "pct exec '9115' -- true" in command:
    if status() != "running": raise SystemExit(2)
elif "pct exec '9115'" in command and "tailscale ip" in command:
    print("192.0.2.20")
elif "pct exec '9115'" in command and "tailscale status --json" in command:
    device.touch()
    print(json.dumps({"BackendState":"Running","Self":{"Online":True,"HostName":"clover-cert","TailscaleIPs":["192.0.2.20"]}}))
elif "apt-get update && apt-get install" in command:
    assert all(name in command for name in ["restic", "rclone"])
elif "mkdir -p /root/.config/restic" in command:
    pass
elif re.search(r"pct push '9115' '(\S+)' '(\S+)' --perms '?(\d+)'?", command):
    match = re.search(r"pct push '9115' '(\S+)' '(\S+)' --perms '?(\d+)'?", command)
    src, dst = match.group(1), match.group(2)
    staged = remote_fs / "staged" / src.lstrip("/")
    if not staged.exists(): raise SystemExit(4)
    target = remote_fs / "guest" / dst.lstrip("/")
    target.parent.mkdir(parents=True, exist_ok=True)
    shutil.copy2(staged, target)
    if "&& rm -f" in command: staged.unlink()
elif "-config /dev/null" in command:
    (markers / "binary-check").parent.mkdir(parents=True, exist_ok=True)
    (markers / "binary-check").touch()
    print("fixture-cliproxyapi-help")
elif "restic snapshots" in command:
    print(json.dumps([
      {"short_id":"50b37b61","time":"2026-07-23T10:00:00Z","hostname":"clover"},
      {"short_id":"cb8ee13a","time":"2026-07-27T01:30:00Z","hostname":"clover"},
    ]))
elif "restic restore latest" in command:
    if os.environ.get("FAKE_RESTORE_FAIL") == "1": raise SystemExit(9)
    (markers / "restore").parent.mkdir(parents=True, exist_ok=True)
    (markers / "restore").touch()
elif "validate-restored-backup.py" in command:
    if not (markers / "restore").exists(): raise SystemExit(5)
    print(json.dumps({"status":"ok","file_count":2,"total_bytes":500,"json_auth":1}))
elif "mkdir -p /etc/cliproxyapi-cert /var/lib/cliproxyapi-cert/auth" in command:
    pass
elif "systemctl daemon-reload; systemctl enable --now cliproxyapi-cert" in command:
    if os.environ.get("FAKE_RUNTIME_FAIL") == "1": raise SystemExit(8)
    (markers / "synthetic").parent.mkdir(parents=True, exist_ok=True)
    (markers / "synthetic").touch()
elif "systemctl is-active cliproxyapi-cert.service" in command:
    if not (markers / "synthetic").exists(): raise SystemExit(6)
elif "find /tmp -maxdepth 1" in command and "clover-cert-" in command:
    for path in sorted((remote_fs / "staged" / "tmp").glob("clover-cert-*") if (remote_fs / "staged" / "tmp").exists() else []):
        print("/tmp/" + path.name)
elif "systemctl disable --now cliproxyapi-cert" in command or "rm -rf" in command or command.startswith("rm -f"):
    if command.startswith("rm -f"):
        for path in (remote_fs / "staged" / "tmp").glob("clover-cert-*") if (remote_fs / "staged" / "tmp").exists() else []:
            path.unlink()
elif "pct shutdown '9115'" in command or "pct stop '9115'" in command:
    if exists(): state.write_text("stopped")
elif "pct destroy '9115'" in command:
    if os.environ.get("FAKE_DESTROY_FAIL") == "1": raise SystemExit(7)
    state.unlink(missing_ok=True)
else:
    print(f"unhandled fake SSH command: {command}", file=sys.stderr)
    raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"

cat >"$TMP/bin/scp" <<'PY'
#!/usr/bin/env python3
import shutil, sys, os
from pathlib import Path
args = [arg for arg in sys.argv[1:] if arg != "-q"]
src, destination = args[-2], args[-1]
remote_path = destination.split(":", 1)[1]
target = Path(os.environ["FAKE_REMOTE_FS"]) / "staged" / remote_path.lstrip("/")
target.parent.mkdir(parents=True, exist_ok=True)
shutil.copy2(src, target)
PY
chmod +x "$TMP/bin/scp"

DEVICE_STATE="$TMP/device-state"
cat >"$TMP/bin/ts-device-find.py" <<PY
#!/usr/bin/env python3
import json, os, sys
state = "$DEVICE_STATE"
args = sys.argv[1:]
hostname = args[args.index("--hostname") + 1]
if hostname == "clover-cert" and os.path.exists(state):
    print(json.dumps({"id":"nCloverCertFixture","hostname":"clover-cert","name":"clover-cert.example"}))
    raise SystemExit(0)
if "--allow-zero" in args: raise SystemExit(0)
raise SystemExit(1)
PY
chmod +x "$TMP/bin/ts-device-find.py"
cat >"$TMP/bin/ts-device-delete.py" <<PY
#!/usr/bin/env python3
import os, sys
state = "$DEVICE_STATE"
if os.environ.get("FAKE_DELETE_FAIL") == "1": raise SystemExit(7)
args = sys.argv[1:]
assert args[args.index("--device-id")+1] == "nCloverCertFixture"
assert args[args.index("--expect-hostname")+1] == "clover-cert"
assert "--apply" in args
os.remove(state)
print("deleted nCloverCertFixture")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

cat >"$TMP/bin/restore-validator" <<'SH'
#!/usr/bin/env python3
print('{"status":"ok"}')
SH
chmod +x "$TMP/bin/restore-validator"

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host clover --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

run_case() {
  local name="$1" state_home="$TMP/$1-state" vm="$TMP/$1-vm" remote_fs="$TMP/$1-remote" markers="$TMP/$1-markers" command_log="$TMP/$1-commands.log"
  shift
  local confirmation
  confirmation="$(plan_confirmation "$state_home")"
  XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_REMOTE_FS="$remote_fs" FAKE_MARKERS="$markers" FAKE_COMMAND_LOG="$command_log" \
  SSH_BIN="$TMP/bin/ssh" TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  RESTORE_VALIDATOR="$TMP/bin/restore-validator" \
  PATH="$TMP/bin:$PATH" "$@" "$RUNNER" clover apply "$confirmation"
}

rm -f "$DEVICE_STATE"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ -e "$TMP/success-markers/binary-check" && -e "$TMP/success-markers/restore" && -e "$TMP/success-markers/synthetic" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-clover.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.download == "PASS" and .phases.restore == "PASS" and .phases.synthetic_runtime == "PASS" and .phases.health == "PASS" and .phases.production_immutable == "PASS"' "$history" >/dev/null
! grep -E "pct (destroy|stop|shutdown|set) '115'" "$TMP/success-commands.log"

printf 'stopped\n' >"$TMP/collision-vm"
rm -f "$DEVICE_STATE"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q "pct clone" "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE"
if run_case runtime-fail env FAKE_RUNTIME_FAIL=1 >"$TMP/runtime-fail.log" 2>&1; then echo "expected runtime failure" >&2; exit 1; fi
[[ ! -e "$TMP/runtime-fail-vm" && ! -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/runtime-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE"
if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1; then echo "expected restore failure" >&2; exit 1; fi
[[ ! -e "$TMP/restore-fail-vm" && ! -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/restore-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE"
if run_case cleanup-fail env FAKE_DELETE_FAIL=1 >"$TMP/cleanup-fail.log" 2>&1; then echo "expected cleanup failure" >&2; exit 1; fi
[[ ! -e "$TMP/cleanup-fail-vm" && -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/cleanup-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]
rm -f "$DEVICE_STATE"

printf 'Clover certification adapter tests passed\n'
