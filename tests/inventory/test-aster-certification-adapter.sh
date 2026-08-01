#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/tests/inventory/lib/certification-fixture-mode.sh"
certification_fixture_mode_enable
grep -q 'worktree add --detach' "$ROOT/hosts/aster/scripts/install-pi-release.sh"
grep -q 'npm pack --ignore-scripts' "$ROOT/hosts/aster/scripts/install-pi-release.sh"
! grep -q 'npm run release:local' "$ROOT/hosts/aster/scripts/install-pi-release.sh"
grep -q '/harness/pi/sessions/\*' "$ROOT/hosts/aster/scripts/check.sh"
! grep -q -- "-path '\*/sessions/\*'" "$ROOT/hosts/aster/scripts/check.sh"
! grep -q 'pct exec.*jq -e' "$ROOT/scripts/inventory/certification-adapters/aster.sh"
grep -q 'python3 -c.*json.load' "$ROOT/scripts/inventory/certification-adapters/aster.sh"
RUNNER="$ROOT/scripts/inventory/run-host-certification.sh"
PLANNER="$ROOT/scripts/inventory/plan-fleet-certification.py"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"

make_repo() {
  local path="$1"
  mkdir -p "$path"
  git -C "$path" init -q
  git -C "$path" config user.email fixture@example.invalid
  git -C "$path" config user.name Fixture
}

PI_REPO="$TMP/pi-mono"
make_repo "$PI_REPO"
printf '{"scripts":{"release:local":"true"}}\n' >"$PI_REPO/package.json"
printf 'node_modules/\npnpm-lock.yaml\n' >"$PI_REPO/.gitignore"
git -C "$PI_REPO" add package.json .gitignore
git -C "$PI_REPO" commit -qm init
PI_COMMIT="$(git -C "$PI_REPO" rev-parse HEAD)"

AGENTS_REPO="$TMP/agents"
make_repo "$AGENTS_REPO"
mkdir -p "$AGENTS_REPO/harness/pi" "$AGENTS_REPO/extensions" "$AGENTS_REPO/mcp" "$AGENTS_REPO/skills" "$AGENTS_REPO/packages" "$AGENTS_REPO/prompts" "$AGENTS_REPO/subagents"
printf '{}\n' >"$AGENTS_REPO/harness/pi/settings.json"
printf 'tracked\n' >"$AGENTS_REPO/skills/fixture.txt"
git -C "$AGENTS_REPO" add .
git -C "$AGENTS_REPO" commit -qm init
AGENTS_COMMIT="$(git -C "$AGENTS_REPO" rev-parse HEAD)"
# Dirty worktree content must never enter the archived runtime.
printf 'UNREVIEWED_SECRET_SENTINEL\n' >"$AGENTS_REPO/skills/untracked-secret.txt"

TEST_POLICY="$TMP/policy.json"
jq --arg pi "$PI_COMMIT" --arg agents "$AGENTS_COMMIT" '
  .result_overrides = {}
  | .host_adapters.aster.pi_source_commit = $pi
  | .host_adapters.aster.agents_source_commit = $agents
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

SOURCE_CONFIG="$TMP/source-config.json"
cat >"$SOURCE_CONFIG" <<'JSON'
{"hostname":"seedling","template":1,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0,size=100G","tags":"crocus;ct;seedling;template","cores":2,"memory":2048,"swap":2048}
JSON
PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"aster","template":0,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0/subvol-112-disk-0,size=100G","tags":"ai;aster;crocus;ct;sandbox","cores":2,"memory":2048,"swap":2048}
JSON

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, sys
from pathlib import Path
command = sys.argv[-1]
state = Path(os.environ["FAKE_PVE_STATE"])
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
device = Path(os.environ["FAKE_DEVICE_STATE"])
log = Path(os.environ["FAKE_COMMAND_LOG"])
with log.open("a") as handle: handle.write(command + "\n")

def exists(): return state.exists()
def status(): return state.read_text().strip() if exists() else "absent"
if "pvesh get /cluster/resources" in command:
    values = [
      {"id":"lxc/106","vmid":106,"name":"seedling","status":"stopped","node":"crocus","template":1},
      {"id":"lxc/112","vmid":112,"name":"aster","status":"running","node":"crocus","template":0},
    ]
    if exists(): values.append({"id":"lxc/9112","vmid":9112,"name":"aster-cert","status":status(),"node":"crocus","template":0})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    values = []
    if exists(): values.append({"volid":"local-zfs:basevol-106-disk-0/subvol-9112-disk-0","content":"rootdir"})
    print(json.dumps(values))
elif "lxc/106/config" in command: print(json.dumps(source))
elif "lxc/112/config" in command: print(json.dumps(production))
elif re.search(r"pct status ['\"]?106", command): print("status: stopped")
elif re.search(r"pct status ['\"]?112", command): print("status: running")
elif re.search(r"pct status ['\"]?9112", command):
    if not exists(): raise SystemExit(2)
    print(f"status: {status()}")
elif "pct clone" in command:
    if exists(): raise SystemExit(3)
    if "--full 0" not in command or "--storage" in command: raise SystemExit(4)
    state.write_text("stopped")
    Path(str(state) + ".linked").touch()
elif "pct start" in command:
    if not exists(): raise SystemExit(2)
    state.write_text("running")
elif "pct exec" in command and "-- true" in command:
    if status() != "running": raise SystemExit(2)
elif "pct exec" in command and "tailscale ip" in command: print("192.0.2.20")
elif "pct exec" in command and "tailscale status --json" in command:
    device.touch()
    print(json.dumps({"BackendState":"Running","Self":{"Online":True,"HostName":"aster-cert","TailscaleIPs":["192.0.2.20"]}}))
elif "pct exec" in command and ("mkdir -p /srv/pi-worker/runs" in command or "python3 -c" in command or "mcp-oauth -mindepth" in command):
    markers = Path(os.environ["FAKE_MARKERS"])
    if not all((markers / name).exists() for name in ["bootstrap","install","sync"]): raise SystemExit(2)
elif "pct shutdown" in command or "pct stop" in command:
    if exists(): state.write_text("stopped")
elif "pct destroy" in command:
    if os.environ.get("FAKE_DESTROY_FAIL") == "1": raise SystemExit(5)
    state.unlink(missing_ok=True)
elif "rm -rf" in command: pass
else:
    print(f"unhandled fake SSH command: {command}", file=sys.stderr)
    raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"

DEVICE_STATE="$TMP/device-state"
cat >"$TMP/bin/ts-device-find.py" <<PY
#!/usr/bin/env python3
import json, os, sys
state = "$DEVICE_STATE"
args = sys.argv[1:]
hostname = args[args.index("--hostname") + 1]
if hostname == "aster-cert" and os.path.exists(state):
    print(json.dumps({"id":"nAsterCertFixture","hostname":"aster-cert","name":"aster-cert.example"}))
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
assert args[args.index("--device-id")+1] == "nAsterCertFixture"
assert args[args.index("--expect-hostname")+1] == "aster-cert"
assert "--apply" in args
os.remove(state)
print("deleted nAsterCertFixture")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

for tool in bootstrap install sync check; do
cat >"$TMP/bin/$tool" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
name="$(basename "$0")"
markers="${FAKE_MARKERS:?}"
mkdir -p "$markers"
case "$name" in
  bootstrap)
    [[ "${ASTER_CTID:?}" == 9112 && "${ASTER_CROCUS_HOST:?}" == crocus ]]
    [[ "${FAKE_BOOTSTRAP_FAIL:-0}" != 1 ]] || exit 8
    touch "$markers/bootstrap"
    ;;
  install)
    [[ "${ASTER_CTID:?}" == 9112 && -d "${PI_MONO_DIR:?}/.git" ]]
    [[ "${ASTER_PI_SOURCE_COMMIT:?}" == "$(git -C "$PI_MONO_DIR" rev-parse HEAD)" ]]
    touch "$markers/install"
    ;;
  sync)
    [[ "${ASTER_CTID:?}" == 9112 ]]
    [[ "$(cat "${ASTER_AUTH_SOURCE_DIR:?}/auth.json")" == '{}' ]]
    [[ ! -e "${ASTER_AGENTS_SRC:?}/skills/untracked-secret.txt" ]]
    ! grep -R 'UNREVIEWED_SECRET_SENTINEL' "$ASTER_AGENTS_SRC"
    touch "$markers/sync"
    ;;
  check)
    for phase in bootstrap install sync; do [[ -e "$markers/$phase" ]]; done
    touch "$markers/check"
    ;;
esac
SH
chmod +x "$TMP/bin/$tool"
done

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host aster --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

run_case() {
  local name="$1" state_home="$TMP/$1-state" vm="$TMP/$1-vm" markers="$TMP/$1-markers" command_log="$TMP/$1-commands.log"
  shift
  local confirmation
  confirmation="$(plan_confirmation "$state_home")"
  XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  FAKE_PVE_STATE="$vm" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_MARKERS="$markers" FAKE_COMMAND_LOG="$command_log" \
  SSH_BIN="$TMP/bin/ssh" TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  ASTER_BOOTSTRAP="$TMP/bin/bootstrap" ASTER_INSTALL_PI="$TMP/bin/install" ASTER_SYNC_RUNTIME="$TMP/bin/sync" ASTER_CHECK="$TMP/bin/check" \
  PI_MONO_DIR="$PI_REPO" AGENTS_REPO="$AGENTS_REPO" \
  "$@" "$RUNNER" aster apply "$confirmation"
}

# Success: linked clone, synthetic-only auth, full health path and cleanup.
rm -f "$DEVICE_STATE"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ -e "$TMP/success-vm.linked" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ -e "$TMP/success-markers/check" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-aster.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.health == "PASS" and .phases.synthetic_secrets == "PASS" and .phases.production_immutable == "PASS"' "$history" >/dev/null
! grep -R 'UNREVIEWED_SECRET_SENTINEL' "$TMP/success-state"

# Collision: pre-existing CT is preserved and no clone command runs.
printf 'stopped\n' >"$TMP/collision-vm"
rm -f "$DEVICE_STATE"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q 'pct clone' "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# Bootstrap interruption: owned clone and local synthetic secret tree are cleaned.
rm -f "$DEVICE_STATE"
if run_case bootstrap-fail env FAKE_BOOTSTRAP_FAIL=1 >"$TMP/bootstrap-fail.log" 2>&1; then echo "expected bootstrap failure" >&2; exit 1; fi
[[ ! -e "$TMP/bootstrap-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ ! -d "$TMP/bootstrap-fail-state/infra/fleet-certification/work/aster-"* ]]
[[ "$(jq -r .status "$TMP/bootstrap-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

# Cleanup failure remains visible and blocks the matrix.
rm -f "$DEVICE_STATE"
if run_case cleanup-fail env FAKE_DELETE_FAIL=1 >"$TMP/cleanup-fail.log" 2>&1; then echo "expected cleanup failure" >&2; exit 1; fi
[[ ! -e "$TMP/cleanup-fail-vm" ]]
[[ -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/cleanup-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]
jq -e '.resources.tailscale_devices | length == 1' "$TMP/cleanup-fail-state/infra/fleet-certification/observed-aster.json" >/dev/null
rm -f "$DEVICE_STATE"

printf 'Aster certification adapter tests passed\n'
