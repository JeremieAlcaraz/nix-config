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

TEST_POLICY="$TMP/policy.json"
jq '.result_overrides = {}' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"
grep -Fq 'dandelion-stage = nixpkgs.lib.nixosSystem' "$ROOT/nix/outputs.nix"
grep -Fq 'cutover = false' "$ROOT/nix/outputs.nix"

PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"dandelion","unprivileged":1,"features":"nesting=0","rootfs":"local-zfs:subvol-134-disk-0,size=64G","tags":"daisy;dandelion;gitea;lxc;nixos;production","cores":2,"memory":3072,"swap":1024,"onboot":1,"protection":1,"ostype":"unmanaged"}
JSON

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys
from pathlib import Path
command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
device = Path(os.environ["FAKE_DEVICE_STATE"])
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
log = Path(os.environ["FAKE_COMMAND_LOG"])
with log.open("a") as handle:
    handle.write(command + "\n")


def exists(): return state.exists()
def status(): return state.read_text().strip() if exists() else "absent"

if "pvesh get /cluster/resources" in command:
    values = [{"id":"lxc/134","vmid":134,"name":"dandelion","status":"running","node":"daisy","type":"lxc"}]
    if exists(): values.append({"id":"lxc/9134","vmid":9134,"name":"dandelion-cert","status":status(),"node":"daisy","type":"lxc"})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    print(json.dumps([{"volid":"local-zfs:subvol-9134-disk-0"}] if exists() else []))
elif "test -s '/var/lib/vz/template/cache/nixos-dandelion-stage.tar.xz'" in command:
    pass
elif "sha256sum '/var/lib/vz/template/cache/nixos-dandelion-stage.tar.xz'" in command:
    print("95d353cafc97b9837a31fac50e21b3825963b74ff54df1dd9a589e22b629d4b9  /var/lib/vz/template/cache/nixos-dandelion-stage.tar.xz")
elif "lxc/134/config" in command:
    print(json.dumps(production))
elif re.search(r"pct status '?134'?", command):
    print("status: running")
elif re.search(r"pct status '?9134'?", command):
    if not exists(): raise SystemExit(2)
    print("status: " + status())
elif "pct exec '134'" in command and "systemctl show gitea.service postgresql.service" in command:
    print("MainPID=100\nActiveState=active\nSubState=running\n\nMainPID=200\nActiveState=active\nSubState=running")
elif "pct create '9134'" in command:
    assert "nixos-dandelion-stage.tar.xz" in command
    assert "--rootfs 'local-zfs:64'" in command and "--cores 2" in command and "--memory 3072" in command
    if exists(): raise SystemExit(3)
    state.write_text("stopped")
elif "config='/etc/pve/lxc/9134.conf'" in command:
    pass
elif "pct start '9134'" in command:
    state.write_text("running")
elif "pct exec '9134' -- /run/current-system/sw/bin/true" in command:
    pass
elif "udevadm trigger --action=add /sys/class/net/eth0" in command:
    assert "networkctl reload" in command and "networkctl reconfigure eth0" in command
elif "pct exec '9134' -- /run/current-system/sw/bin/systemctl is-active --quiet tailscaled.service" in command:
    pass
elif re.search(r"pct push '9134' '?([^' ;]+)'? '?([^' ;]+)'? --perms (\d+)", command):
    pass
elif "tailscale up --auth-key=file:/run/dandelion-cert-authkey" in command:
    device.touch()
elif "canonical_identity_forbidden=dandelion" in command and "api/v1/version" in command:
    if os.environ.get("FAKE_RUNTIME_FAIL") == "1": raise SystemExit(8)
    assert "actions_enabled=false" in command and "svc:gitea" in command
    print('{"version":"1.26.0"}')
elif "mkdir -p /root/.config/restic /root/.config/rclone" in command:
    pass
elif "pct exec '134' -- /run/current-system/sw/bin/cat /run/secrets/gitea_restic/password" in command:
    print("fixture-restic-password")
elif "pct exec '134' -- /run/current-system/sw/bin/cat /run/gitea-restic/rclone.conf" in command:
    print("[gdrive]\ntype = drive")
elif "restic snapshots --no-lock --tag gitea-coherent" in command:
    print(os.environ["FAKE_SNAPSHOT_JSON"])
elif "restic restore" in command and "--target" in command:
    if os.environ.get("FAKE_RESTORE_FAIL") == "1": raise SystemExit(9)
elif "/root/validate-restored-backup.sh" in command and "dandelion_cert_" in command:
    print("status=ok\nrestore_file_count=57893\nrestore_repository_count=42\ndatabase_restore_tables=147\npg_restore_list=ok")
elif "select 1 from pg_database" in command:
    pass
elif "rm -rf" in command and ("dandelion-cert" in command or "/root/.config/restic" in command):
    pass
elif "pct shutdown '9134'" in command or "pct stop '9134'" in command:
    if exists(): state.write_text("stopped")
elif "pct set '9134' --protection 0" in command:
    pass
elif "pct destroy '9134'" in command:
    state.unlink(missing_ok=True)
elif "rm -f" in command and "/tmp/dandelion-cert" in command:
    pass
else:
    print("unhandled fake SSH command: " + command, file=sys.stderr)
    raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"

cat >"$TMP/bin/scp" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
# The fake remote only needs evidence that scp was invoked with a real source.
args=("$@")
src="${args[$((${#args[@]}-2))]}"
test -f "$src"
EOF
chmod +x "$TMP/bin/scp"

DEVICE_STATE="$TMP/device-state"
cat >"$TMP/bin/ts-device-find.py" <<PY
#!/usr/bin/env python3
import json, os, sys
args = sys.argv[1:]
hostname = args[args.index("--hostname") + 1]
if hostname == "dandelion-cert" and os.path.exists("$DEVICE_STATE"):
    print(json.dumps({"id":"nDandelionCertFixture","hostname":"dandelion-cert","name":"dandelion-cert.example"}))
    raise SystemExit(0)
if "--allow-zero" in args: raise SystemExit(0)
raise SystemExit(1)
PY
chmod +x "$TMP/bin/ts-device-find.py"
cat >"$TMP/bin/ts-device-delete.py" <<PY
#!/usr/bin/env python3
import os, sys
if os.environ.get("FAKE_DEVICE_DELETE_FAIL") == "1": raise SystemExit(7)
args = sys.argv[1:]
assert args[args.index("--device-id")+1] == "nDandelionCertFixture"
assert args[args.index("--expect-hostname")+1] == "dandelion-cert"
os.remove("$DEVICE_STATE")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

AUTHKEY_STATE="$TMP/authkey-state"
cat >"$TMP/bin/ts-authkey-create.py" <<PY
#!/usr/bin/env python3
from pathlib import Path
import sys
args=sys.argv[1:]
description=args[args.index("--description")+1]
assert ":" not in description
Path(args[args.index("--key-file")+1]).write_text("tskey-fixture")
Path(args[args.index("--id-file")+1]).write_text("kDandelionCertFixture")
Path("$AUTHKEY_STATE").touch()
PY
chmod +x "$TMP/bin/ts-authkey-create.py"
cat >"$TMP/bin/ts-authkey-revoke.py" <<PY
#!/usr/bin/env python3
from pathlib import Path
import os, sys
if os.environ.get("FAKE_AUTHKEY_REVOKE_FAIL") == "1": raise SystemExit(7)
args=sys.argv[1:]
assert args[args.index("--key-id")+1] == "kDandelionCertFixture"
Path("$AUTHKEY_STATE").unlink(missing_ok=True)
PY
chmod +x "$TMP/bin/ts-authkey-revoke.py"

SNAPSHOT_JSON='[{"time":"2026-07-27T03:00:00Z","hostname":"dandelion","short_id":"136b4b0b","tags":["gitea-coherent"]},{"time":"2026-07-28T03:06:36Z","hostname":"dandelion","short_id":"d04fd133","tags":["gitea-coherent"]}]'

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host dandelion --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

run_case() {
  local name="$1" state_home="$TMP/$1-state" vm="$TMP/$1-vm" log="$TMP/$1-commands.log"
  shift
  local confirmation
  confirmation="$(plan_confirmation "$state_home")"
  XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" SSH_BIN="$TMP/bin/ssh" \
  FAKE_PVE_STATE="$vm" FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" \
  FAKE_SNAPSHOT_JSON="$SNAPSHOT_JSON" FAKE_COMMAND_LOG="$log" \
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  TS_AUTHKEY_CREATE="$TMP/bin/ts-authkey-create.py" TS_AUTHKEY_REVOKE="$TMP/bin/ts-authkey-revoke.py" \
  PATH="$TMP/bin:$PATH" "$@" "$RUNNER" dandelion apply "$confirmation"
}

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" && ! -e "$DEVICE_STATE" && ! -e "$AUTHKEY_STATE" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-dandelion.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.network == "PASS" and .phases.restore == "PASS" and .phases.synthetic_runtime == "PASS" and .phases.production_immutable == "PASS"' "$history" >/dev/null
if grep -E "pct (destroy|stop|shutdown|set) '134'" "$TMP/success-commands.log"; then echo "production Dandelion was mutated" >&2; exit 1; fi
! grep -q 'nix build\|nixos-rebuild' "$TMP/success-commands.log"

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
printf 'stopped\n' >"$TMP/collision-vm"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q "pct create '9134'" "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1; then echo "expected restore failure" >&2; exit 1; fi
[[ ! -e "$TMP/restore-fail-vm" && ! -e "$DEVICE_STATE" && ! -e "$AUTHKEY_STATE" ]]
[[ "$(jq -r .status "$TMP/restore-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case runtime-fail env FAKE_RUNTIME_FAIL=1 >"$TMP/runtime-fail.log" 2>&1; then echo "expected runtime failure" >&2; exit 1; fi
[[ ! -e "$TMP/runtime-fail-vm" && ! -e "$DEVICE_STATE" && ! -e "$AUTHKEY_STATE" ]]

rm -f "$DEVICE_STATE" "$AUTHKEY_STATE"
if run_case authkey-fail env FAKE_AUTHKEY_REVOKE_FAIL=1 >"$TMP/authkey-fail.log" 2>&1; then echo "expected authkey revoke failure" >&2; exit 1; fi
[[ ! -e "$TMP/authkey-fail-vm" && ! -e "$DEVICE_STATE" && -e "$AUTHKEY_STATE" ]]
rm -f "$AUTHKEY_STATE"

printf 'Dandelion certification adapter tests passed\n'
