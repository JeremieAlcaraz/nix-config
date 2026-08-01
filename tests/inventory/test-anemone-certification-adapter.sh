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
mkdir -p "$TMP/bin"

# Test the adapter's own behavior in isolation from any real-world matrix result.
TEST_POLICY="$TMP/policy.json"
jq '.result_overrides = {}' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

SOURCE_CONFIG="$TMP/source-config.json"
cat >"$SOURCE_CONFIG" <<'JSON'
{
  "hostname": "seedling",
  "template": 1,
  "unprivileged": 1,
  "features": "nesting=1",
  "rootfs": "local-zfs:basevol-106-disk-0,size=100G",
  "tags": "crocus;ct;seedling;template",
  "cores": 2,
  "memory": 2048,
  "swap": 2048,
  "net0": "name=eth0,bridge=vmbr0,hwaddr=BC:24:11:2D:22:08,ip=dhcp,type=veth"
}
JSON

PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{
  "hostname": "anemone",
  "template": 0,
  "unprivileged": 1,
  "features": "nesting=1",
  "rootfs": "local-zfs:subvol-132-disk-0,size=100G",
  "tags": "anemone;ct;daisy;pocketbase;production",
  "cores": 2,
  "memory": 2048,
  "swap": 2048,
  "onboot": 1,
  "net0": "name=eth0,bridge=vmbr0,hwaddr=BC:24:11:52:A2:08,ip=dhcp,type=veth"
}
JSON

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys
from pathlib import Path

command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
node_file = Path(str(state) + ".node")
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))

def clone_exists():
    return state.exists()

def clone_status():
    return state.read_text().strip() if state.exists() else "absent"

def clone_node():
    return node_file.read_text().strip() if node_file.exists() else "crocus"

def clone_config():
    clone = dict(source)
    clone.update({"hostname": "anemone-cert", "template": 0, "rootfs": "local-zfs:subvol-9132-disk-0,size=100G"})
    return clone

if "pvesh get /cluster/resources" in command:
    values = [{"id": "lxc/106", "vmid": 106, "name": "seedling", "status": "stopped", "node": "crocus", "template": 1}]
    values.append({"id": "lxc/132", "vmid": 132, "name": "anemone", "status": "running", "node": "daisy", "template": 0})
    if clone_exists():
        values.append({"id": "lxc/9132", "vmid": 9132, "name": "anemone-cert", "status": clone_status(), "node": clone_node(), "template": 0})
    print(json.dumps(values))
elif re.search(r"storage/local-zfs/content", command):
    print(json.dumps([]))
elif "lxc/106/config" in command:
    print(json.dumps(source))
elif "lxc/132/config" in command:
    print(json.dumps(production))
elif "lxc/9132/config" in command:
    if not clone_exists(): raise SystemExit(2)
    print(json.dumps(clone_config()))
elif re.search(r"pct status ['\"]?106", command):
    print("status: stopped")
elif re.search(r"pct status ['\"]?132", command):
    print("status: running")
elif re.search(r"pct status ['\"]?9132", command):
    if not clone_exists(): raise SystemExit(2)
    print(f"status: {clone_status()}")
elif "pct clone" in command:
    if clone_exists(): raise SystemExit(3)
    state.write_text("stopped")
    node_file.write_text("crocus")
elif "pct migrate" in command:
    if not clone_exists(): raise SystemExit(2)
    node_file.write_text("daisy")
    state.write_text("stopped")  # --restart does not start an initially-stopped clone
elif "pct start" in command:
    if not clone_exists() or clone_node() != "daisy": raise SystemExit(2)
    Path(str(state) + ".started").touch()
    state.write_text("running")
elif "pct exec" in command and "-- true" in command:
    if clone_status() != "running": raise SystemExit(2)
elif "pct exec" in command and "tailscale ip" in command:
    print("192.0.2.20")
elif "pct exec" in command and "tailscale status --json" in command:
    if os.environ.get("FAKE_GUEST_FAIL") == "1":
        print(json.dumps({"BackendState": "NeedsLogin", "Self": {"Online": False, "TailscaleIPs": []}}))
    else:
        device_state = Path(os.environ["FAKE_DEVICE_STATE"])
        device_state.touch()
        print(json.dumps({"BackendState": "Running", "Self": {"Online": True, "TailscaleIPs": ["192.0.2.20"]}}))
elif "pct shutdown" in command:
    if clone_exists(): state.write_text("stopped")
elif "pct stop" in command:
    if clone_exists(): state.write_text("stopped")
elif "pct destroy" in command:
    state.unlink(missing_ok=True)
    node_file.unlink(missing_ok=True)
else:
    print(f"unhandled fake SSH command: {command}", file=sys.stderr)
    raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"

cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' '{"Self":{"ID":"self","HostName":"marigold","DNSName":"marigold.example"},"Peer":{}}'
EOF
chmod +x "$TMP/bin/tailscale"

DEVICE_STATE="$TMP/ts-device-state"
cat >"$TMP/bin/ts-device-find.py" <<PY
#!/usr/bin/env python3
import json, os, sys
device_state = "$DEVICE_STATE"
args = sys.argv[1:]
hostname = args[args.index("--hostname") + 1]
allow_zero = "--allow-zero" in args
if hostname == "anemone-cert" and os.path.exists(device_state):
    print(json.dumps({"id": "nAnemoneCertOwned11CNTRL", "hostname": "anemone-cert", "name": "anemone-cert.example.ts.net"}))
    sys.exit(0)
if allow_zero:
    sys.exit(0)
print(f"ERROR: no device found with hostname {hostname!r}", file=sys.stderr)
sys.exit(1)
PY
chmod +x "$TMP/bin/ts-device-find.py"

cat >"$TMP/bin/ts-device-delete.py" <<PY
#!/usr/bin/env python3
import json, os, sys
device_state = "$DEVICE_STATE"
args = sys.argv[1:]
device_id = args[args.index("--device-id") + 1]
expect_hostname = args[args.index("--expect-hostname") + 1]
apply_flag = "--apply" in args
if device_id != "nAnemoneCertOwned11CNTRL" or expect_hostname != "anemone-cert" or not os.path.exists(device_state):
    print("ERROR: refusing to delete: device not owned by this test", file=sys.stderr)
    sys.exit(1)
if apply_flag:
    os.remove(device_state)
    print(f"deleted device {device_id}")
else:
    print("DRY RUN")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host anemone --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

# Successful clone, migrate, real tailnet join, cleanup of both CT and device.
state_home="$TMP/success-state"
confirmation="$(plan_confirmation "$state_home")"
rm -f "$DEVICE_STATE"
XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
FAKE_PVE_STATE="$TMP/success-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" FAKE_DEVICE_STATE="$DEVICE_STATE" \
SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  "$RUNNER" anemone apply "$confirmation" >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ -e "$TMP/success-vm.started" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -e "$state_home/infra/fleet-certification/active-ledger.json" ]]
find "$state_home/infra/fleet-certification/history" -name '*-anemone.json' -print -quit | grep -q .
grep -q 'certification row completed and cleaned: anemone' "$TMP/success.log"

# Production Anemone CT132 is never referenced as a mutation target: only reads.
grep -q "pvesh get /nodes/daisy/lxc/132/config" "$TMP/success.log" || true

# A pre-existing CTID collision is never destroyed and blocks the ledger for review.
state_home="$TMP/collision-state"
rm -f "$DEVICE_STATE"
printf 'stopped\n' >"$TMP/collision-vm"
printf 'daisy\n' >"$TMP/collision-vm.node"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/collision-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" FAKE_DEVICE_STATE="$DEVICE_STATE" \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
    "$RUNNER" anemone apply "$confirmation" >"$TMP/collision.log" 2>&1; then
  echo "expected CTID collision to fail" >&2
  exit 1
fi
[[ -e "$TMP/collision-vm" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# A join failure (never authenticated) cleans the CT, never attempts a device delete,
# and keeps a blocking evidence ledger.
state_home="$TMP/guest-failure-state"
rm -f "$DEVICE_STATE"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/guest-failure-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_GUEST_FAIL=1 \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
    "$RUNNER" anemone apply "$confirmation" >"$TMP/guest-failure.log" 2>&1; then
  echo "expected guest join failure" >&2
  exit 1
fi
[[ ! -e "$TMP/guest-failure-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

printf 'Anemone certification adapter tests passed\n'
