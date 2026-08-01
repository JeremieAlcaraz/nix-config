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

# Test the adapter's own behavior in isolation from Seedling's real, already-certified
# matrix result: a permanently recorded PASS-NO-RESTORE must not block re-running this
# regression suite, so strip only the result override before generating confirmations.
TEST_POLICY="$TMP/policy.json"
jq 'del(.result_overrides.seedling)' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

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

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys
from pathlib import Path

command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
net0_file = Path(str(state) + ".net0")
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))

def clone_exists():
    return state.exists()

def clone_status():
    return state.read_text().strip() if state.exists() else "absent"

def clone_config():
    clone = dict(source)
    clone.update({
        "hostname": "seedling-cert",
        "template": 0,
        "rootfs": "local-zfs:subvol-9106-disk-0,size=100G",
    })
    if net0_file.exists():
        clone["net0"] = net0_file.read_text().strip()
    return clone

if "pvesh get /cluster/resources" in command:
    values = [{"id": "lxc/106", "vmid": 106, "name": "seedling", "status": "stopped", "node": "crocus", "template": 1}]
    if clone_exists():
        values.append({"id": "lxc/9106", "vmid": 9106, "name": "seedling-cert", "status": clone_status(), "node": "crocus", "template": 0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if clone_exists():
        values = [{"volid": "local-zfs:subvol-9106-disk-0"}]
    print(json.dumps(values))
elif "lxc/106/config" in command:
    print(json.dumps(source))
elif "lxc/9106/config" in command:
    if not clone_exists(): raise SystemExit(2)
    print(json.dumps(clone_config()))
elif re.search(r"pct status ['\"]?106", command):
    print("status: stopped")
elif re.search(r"pct status ['\"]?9106", command):
    if not clone_exists(): raise SystemExit(2)
    print(f"status: {clone_status()}")
elif "pct clone" in command:
    if clone_exists(): raise SystemExit(3)
    state.write_text("stopped")
elif "pct set" in command and "--net0" in command:
    match = re.search(r"--net0\s+'([^']*)'", command)
    if match:
        net0_file.write_text(match.group(1))
elif "pct start" in command:
    if not clone_exists(): raise SystemExit(2)
    state.write_text("running")
elif "pct exec" in command and "-- true" in command:
    if clone_status() != "running": raise SystemExit(2)
elif "pct exec" in command:
    # FAKE_GUEST_FAIL=1 simulates a genuine leak: tailscaled actually authenticated and
    # obtained a tailnet identity despite link_down=1, which the real check must reject.
    # FAKE_GUEST_FAIL unset simulates the real, expected seedling boot: tailscaled.service
    # starts, tailscaled.state always exists with at least a local _machinekey, but the
    # interface is administratively down and `tailscale status --json` stays NeedsLogin/
    # offline/no-IPs, which the real check must accept as safe.
    print("hostname=seedling-cert")
    print("machine-id=present")
    print("interface-state=down")
    print("tailscale-status-json-follows")
    if os.environ.get("FAKE_GUEST_FAIL") == "1":
        print(json.dumps({"BackendState": "Running", "Self": {"Online": True}, "TailscaleIPs": ["192.0.2.20"]}))
    else:
        print(json.dumps({"BackendState": "NeedsLogin", "Self": {"Online": False}, "TailscaleIPs": None}))
elif "pct shutdown" in command:
    if clone_exists(): state.write_text("stopped")
elif "pct stop" in command:
    if clone_exists(): state.write_text("stopped")
elif "pct destroy" in command:
    state.unlink(missing_ok=True)
    net0_file.unlink(missing_ok=True)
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

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host seedling --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

# Successful clone, boot, identity proof and cleanup.
state_home="$TMP/success-state"
confirmation="$(plan_confirmation "$state_home")"
XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
FAKE_PVE_STATE="$TMP/success-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" \
SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
  "$RUNNER" seedling apply "$confirmation" >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$state_home/infra/fleet-certification/active-ledger.json" ]]
find "$state_home/infra/fleet-certification/history" -name '*-seedling.json' -print -quit | grep -q .
grep -q 'certification row completed and cleaned: seedling' "$TMP/success.log"
# The real seedling template always starts tailscaled.service at boot; the adapter must
# accept this and rely on the tailscale status --json proof instead of rejecting a
# present-but-not-yet-authenticated tailscaled.state.
find "$state_home/infra/fleet-certification/evidence" -name guest-check.log -exec grep -q 'interface-state=down' {} \;
find "$state_home/infra/fleet-certification/evidence" -name guest-tailscale-status.json -exec jq -e '.BackendState == "NeedsLogin"' {} \;

# A pre-existing CTID collision is never destroyed and blocks the ledger for review.
state_home="$TMP/collision-state"
printf 'stopped\n' >"$TMP/collision-vm"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/collision-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
    "$RUNNER" seedling apply "$confirmation" >"$TMP/collision.log" 2>&1; then
  echo "expected CTID collision to fail" >&2
  exit 1
fi
[[ -e "$TMP/collision-vm" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# A guest check failure cleans the owned clone but keeps a blocking evidence ledger.
state_home="$TMP/guest-failure-state"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/guest-failure-vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_GUEST_FAIL=1 \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
    "$RUNNER" seedling apply "$confirmation" >"$TMP/guest-failure.log" 2>&1; then
  echo "expected guest check failure" >&2
  exit 1
fi
[[ ! -e "$TMP/guest-failure-vm" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

printf 'Seedling certification adapter tests passed\n'
