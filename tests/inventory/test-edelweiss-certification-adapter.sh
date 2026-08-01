#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/tests/inventory/lib/certification-fixture-mode.sh"
certification_fixture_mode_enable
RUNNER="$ROOT/scripts/inventory/run-host-certification.sh"
PLANNER="$ROOT/scripts/inventory/plan-fleet-certification.py"
FIXTURE="$ROOT/tests/inventory/fixtures/nixos-template-pair/edelweiss.json"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
TRUE_BIN="$(command -v true)"

# Test the adapter's own behavior in isolation from Edelweiss's real, already-certified
# matrix result: a permanently recorded PASS-NO-RESTORE must not block re-running this
# regression suite, so strip only the result override before generating confirmations.
TEST_POLICY="$TMP/policy.json"
jq 'del(.result_overrides.edelweiss)' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys
from pathlib import Path

command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))
clone = dict(source)
clone.update({
    "name": "edelweiss-cert",
    "template": 0,
    "scsi0": "local-zfs:vm-9101-disk-1,serial=learnix-root,size=32G",
    "efidisk0": "local-zfs:vm-9101-disk-0,efitype=4m,pre-enrolled-keys=1,size=1M",
    "smbios1": "uuid=fixture-clone",
    "vmgenid": "fixture-clone",
})

def clone_exists():
    return state.exists()

def clone_status():
    return state.read_text().strip() if state.exists() else "absent"

if "pvesh get /cluster/resources" in command:
    values = [{"id": "qemu/101", "vmid": 101, "name": "edelweiss", "status": "stopped", "node": "muscari", "template": 1}]
    if clone_exists():
        values.append({"id": "qemu/9101", "vmid": 9101, "name": "edelweiss-cert", "status": clone_status(), "node": "muscari", "template": 0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if clone_exists():
        values = [{"volid": "local-zfs:vm-9101-disk-0"}, {"volid": "local-zfs:vm-9101-disk-1"}]
    print(json.dumps(values))
elif "qemu/101/config" in command:
    print(json.dumps(source))
elif "qemu/9101/config" in command:
    if not clone_exists(): raise SystemExit(2)
    print(json.dumps(clone))
elif re.search(r"qm status ['\"]?101", command):
    print("status: stopped")
elif re.search(r"qm status ['\"]?9101", command):
    if not clone_exists(): raise SystemExit(2)
    print(f"status: {clone_status()}")
elif "qm clone" in command:
    if clone_exists(): raise SystemExit(3)
    state.write_text("stopped")
elif "qm start" in command:
    if not clone_exists(): raise SystemExit(2)
    state.write_text("running")
elif "qm agent" in command and " ping" in command:
    if clone_status() != "running": raise SystemExit(2)
elif "qm guest exec" in command:
    if os.environ.get("FAKE_GUEST_FAIL") == "1":
        print(json.dumps({"exited": 1, "exitcode": 20, "out-data": ""}))
    else:
        print(json.dumps({"exited": 1, "exitcode": 0, "out-data": "hostname=nixos-template\nmachine-id=generated\ntailscale-state=absent\n"}))
elif "qm shutdown" in command:
    if clone_exists(): state.write_text("stopped")
elif "qm stop" in command:
    if clone_exists(): state.write_text("stopped")
elif "qm destroy" in command:
    state.unlink(missing_ok=True)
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
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host edelweiss --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

# Successful clone, boot, identity proof and cleanup.
state_home="$TMP/success-state"
confirmation="$(plan_confirmation "$state_home")"
XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
FAKE_PVE_STATE="$TMP/success-vm" FAKE_SOURCE_CONFIG="$FIXTURE" \
SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
TEMPLATE_CHECKER="$TRUE_BIN" IDENTITY_CHECKER="$TRUE_BIN" \
  "$RUNNER" edelweiss apply "$confirmation" >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$state_home/infra/fleet-certification/active-ledger.json" ]]
find "$state_home/infra/fleet-certification/history" -name '*-edelweiss.json' -print -quit | grep -q .
grep -q 'certification row completed and cleaned: edelweiss' "$TMP/success.log"

# A pre-existing VMID collision is never destroyed and blocks the ledger for review.
state_home="$TMP/collision-state"
printf 'stopped\n' >"$TMP/collision-vm"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/collision-vm" FAKE_SOURCE_CONFIG="$FIXTURE" \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
  TEMPLATE_CHECKER="$TRUE_BIN" IDENTITY_CHECKER="$TRUE_BIN" \
    "$RUNNER" edelweiss apply "$confirmation" >"$TMP/collision.log" 2>&1; then
  echo "expected VMID collision to fail" >&2
  exit 1
fi
[[ -e "$TMP/collision-vm" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# A guest check failure cleans the owned clone but keeps a blocking evidence ledger.
state_home="$TMP/guest-failure-state"
confirmation="$(plan_confirmation "$state_home")"
if XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$TMP/guest-failure-vm" FAKE_SOURCE_CONFIG="$FIXTURE" FAKE_GUEST_FAIL=1 \
  SSH_BIN="$TMP/bin/ssh" TAILSCALE_BIN="$TMP/bin/tailscale" \
  TEMPLATE_CHECKER="$TRUE_BIN" IDENTITY_CHECKER="$TRUE_BIN" \
    "$RUNNER" edelweiss apply "$confirmation" >"$TMP/guest-failure.log" 2>&1; then
  echo "expected guest check failure" >&2
  exit 1
fi
[[ ! -e "$TMP/guest-failure-vm" ]]
[[ "$(jq -r '.status' "$state_home/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

printf 'Edelweiss certification adapter tests passed\n'
