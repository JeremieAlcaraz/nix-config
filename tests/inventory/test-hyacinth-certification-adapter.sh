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

HERMES_REPO="$TMP/hermes-agent"
mkdir -p "$HERMES_REPO/hermes_cli"
git -C "$HERMES_REPO" init -q 2>/dev/null || { mkdir -p "$HERMES_REPO"; git -C "$HERMES_REPO" init -q; }
git -C "$HERMES_REPO" config user.email fixture@example.invalid
git -C "$HERMES_REPO" config user.name Fixture
printf 'print("fixture hermes_cli.main")\n' >"$HERMES_REPO/hermes_cli/main.py"
printf '[project]\nname = "hermes-agent"\n' >"$HERMES_REPO/pyproject.toml"
git -C "$HERMES_REPO" add .
git -C "$HERMES_REPO" commit -qm init
HERMES_COMMIT="$(git -C "$HERMES_REPO" rev-parse HEAD)"
MAIN_SHA="$(shasum -a 256 "$HERMES_REPO/hermes_cli/main.py" | awk '{print $1}')"
PYPROJECT_SHA="$(shasum -a 256 "$HERMES_REPO/pyproject.toml" | awk '{print $1}')"

TEST_POLICY="$TMP/policy.json"
jq --arg repo "$HERMES_REPO" --arg commit "$HERMES_COMMIT" --arg main "$MAIN_SHA" --arg pyproject "$PYPROJECT_SHA" '
  .result_overrides = {}
  | .host_adapters.hyacinth.hermes_source_repo = $repo
  | .host_adapters.hyacinth.hermes_source_commit = $commit
  | .host_adapters.hyacinth.hermes_main_sha256 = $main
  | .host_adapters.hyacinth.hermes_pyproject_sha256 = $pyproject
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

SOURCE_CONFIG="$TMP/source-config.json"
cat >"$SOURCE_CONFIG" <<'JSON'
{"hostname":"seedling","template":1,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0,size=100G","tags":"crocus;ct;seedling;template","cores":2,"memory":2048,"swap":2048}
JSON
PRODUCTION_CONFIG="$TMP/production-config.json"
cat >"$PRODUCTION_CONFIG" <<'JSON'
{"hostname":"hyacinth","unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0/subvol-113-disk-0,size=100G","tags":"crocus;ct;hermes;hyacinth;lab;runner","cores":2,"memory":2048,"swap":2048}
JSON

RESTIC_PASSWORD_SOURCE="$TMP/local-restic-password"
printf 'fixture-restic-password\n' >"$RESTIC_PASSWORD_SOURCE"

cat >"$TMP/bin/ssh" <<PY
#!/usr/bin/env python3
import json, os, re, sys, shutil
from pathlib import Path
command = sys.argv[-1]
remote_fs = Path(os.environ["FAKE_REMOTE_FS"])
state = Path(os.environ["FAKE_PVE_STATE"])
source = json.load(open(os.environ["FAKE_SOURCE_CONFIG"]))
production = json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
device = Path(os.environ["FAKE_DEVICE_STATE"])
snapshot_json = os.environ["FAKE_SNAPSHOT_JSON"]
log = Path(os.environ["FAKE_COMMAND_LOG"])
with log.open("a") as handle:
    handle.write(command + "\\n")
if os.environ.get("FAKE_RESTORE_FAIL") == "1" and "restic restore latest" in command:
    raise SystemExit(9)
if os.environ.get("FAKE_INSTALL_FAIL") == "1" and "pip install --disable-pip-version-check -q -e" in command:
    raise SystemExit(8)


def exists():
    return state.exists()


def status():
    return state.read_text().strip() if exists() else "absent"


def guest_path(p):
    return remote_fs / "guest" / p.lstrip("/")


if "pvesh get /cluster/resources" in command:
    values = [{"id": "lxc/113", "vmid": 113, "name": "hyacinth", "status": "running", "node": "crocus", "type": "lxc"}]
    if exists():
        values.append({"id": "lxc/9113", "vmid": 9113, "name": "hyacinth-cert", "status": status(), "node": "crocus", "type": "lxc"})
    print(json.dumps(values))
elif "storage/local-zfs/content" in command:
    print(json.dumps([{"volid": "local-zfs:basevol-106-disk-0/subvol-9113-disk-0"}] if exists() else []))
elif "lxc/106/config" in command:
    print(json.dumps(source))
elif "lxc/113/config" in command:
    print(json.dumps(production))
elif re.search(r"pct status '?106'?", command):
    print("status: stopped")
elif re.search(r"pct status '?113'?", command):
    print("status: running")
elif re.search(r"pct status '?9113'?", command):
    if not exists():
        raise SystemExit(2)
    print("status: " + status())
elif "pct exec '113'" in command and "hermes-gateway.service" in command:
    print("MainPID=1234\\nActiveState=active\\nSubState=running\\n1")
elif "pct clone" in command:
    if exists():
        raise SystemExit(3)
    assert "--full 0" in command and "--storage" not in command
    state.write_text("running")
elif "pct set '9113'" in command:
    assert "cores 2" in command and "memory 2048" in command
elif "pct start '9113'" in command:
    state.write_text("running")
elif "pct exec '9113' -- true" in command:
    if status() != "running":
        raise SystemExit(2)
elif "pct exec '9113'" in command and "tailscale ip" in command:
    print("192.0.2.20")
elif "pct exec '9113'" in command and "tailscale status --json" in command:
    device.touch()
    print(json.dumps({"BackendState": "Running", "Self": {"Online": True, "HostName": "hyacinth-cert", "TailscaleIPs": ["192.0.2.20"]}}))
elif "apt-get update && apt-get install" in command:
    assert "restic" in command and "rclone" in command and "python3-venv" in command
elif "mkdir -p /root/c && tar -xzf" in command:
    target = guest_path("/root/c/hermes-agent")
    target.mkdir(parents=True, exist_ok=True)
    (target / "marker").touch()
elif "python3 -m venv venv" in command:
    (guest_path("/root/c/hermes-agent/venv/bin")).mkdir(parents=True, exist_ok=True)
    print(1)
elif "mkdir -p /root/.config/rclone /root/.config/restic" in command:
    pass
elif re.search(r"pct push '9113' '?([^' ]+)'? '?([^' ]+)'? --perms (\d+)", command):
    m = re.search(r"pct push '9113' '?([^' ]+)'? '?([^' ]+)'? --perms (\d+)", command)
    src, dst, mode = m.group(1), m.group(2), m.group(3)
    staged = remote_fs / "staged" / src.lstrip("/")
    if not staged.exists():
        raise SystemExit(4)
    target = guest_path(dst)
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_bytes(staged.read_bytes())
    os.chmod(target, int(mode, 8))
elif "restic snapshots --no-lock" in command:
    print(snapshot_json)
elif "restic restore latest" in command:
    m = re.search(r'--target "([^"]+)"', command)
    restore_dir = guest_path(m.group(1)) / "snapshot"
    memories = restore_dir / "memories"
    sessions = restore_dir / "sessions"
    memories.mkdir(parents=True, exist_ok=True)
    sessions.mkdir(parents=True, exist_ok=True)
    (memories / "USER.md").write_text("fixture user memory")
    (sessions / "sessions.json").write_text(json.dumps({"s1": {"ok": True}}))
    (restore_dir / "auth.json").write_text(json.dumps({"k": "v"}))
    (restore_dir / ".env").write_text("HERMES_HOME=/fixture\\n")
    (restore_dir / "config.yaml").write_text("model:\\n  default: fixture\\n")
    import sqlite3
    conn = sqlite3.connect(restore_dir / "state.db")
    conn.execute("CREATE TABLE fixture (id INTEGER PRIMARY KEY)")
    conn.commit()
    conn.close()
elif "python3 /root/validate-restored-backup.py" in command:
    m = re.search(r"validate-restored-backup\.py '([^']+)'", command)
    restored_root = guest_path(m.group(1))
    import sqlite3
    state_db = next(restored_root.rglob("state.db"))
    conn = sqlite3.connect(state_db)
    tables = {row[0] for row in conn.execute("select name from sqlite_master where type='table'")}
    assert "fixture" in tables
    conn.close()
    print(json.dumps({"status": "ok", "state_db_integrity": "ok", "user_memory_bytes": 5, "sessions_present": True, "auth_keys": 1}))
elif "mkdir -p /root/hermes-runtime-restored" in command:
    (remote_fs / "markers").mkdir(parents=True, exist_ok=True)
    (remote_fs / "markers" / "restored-state").touch()
elif "HERMES_HOME=/root/hermes-runtime-restored venv/bin/python -m hermes_cli.main doctor" in command:
    if not (remote_fs / "markers" / "restored-state").exists():
        raise SystemExit(6)
    (remote_fs / "markers" / "doctor-ran").touch()
    print("hermes doctor OK (fixture)")
elif "PRAGMA integrity_check" in command:
    if not (remote_fs / "markers" / "doctor-ran").exists():
        raise SystemExit(6)
elif "pct exec '113' -- cat /root/.config/rclone/rclone.conf" in command:
    print("[gdrive_backup]\\ntype = drive\\n")
elif "rm -rf" in command and "hermes-runtime-restored" in command:
    pass
elif "find /tmp -maxdepth 1" in command and "hyacinth-cert-" in command:
    for path in sorted((remote_fs / "staged" / "tmp").glob("hyacinth-cert-*") if (remote_fs / "staged" / "tmp").exists() else []):
        print("/tmp/" + path.name)
elif command.startswith("rm -f") and "hyacinth-cert-" in command:
    for path in (remote_fs / "staged" / "tmp").glob("hyacinth-cert-*") if (remote_fs / "staged" / "tmp").exists() else []:
        path.unlink()
elif "pct shutdown '9113'" in command or "pct stop '9113'" in command:
    if exists():
        state.write_text("stopped")
elif "pct destroy '9113'" in command:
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
if hostname == "hyacinth-cert" and os.path.exists(state):
    print(json.dumps({"id":"nHyacinthCertFixture","hostname":"hyacinth-cert","name":"hyacinth-cert.example"}))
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
assert args[args.index("--device-id")+1] == "nHyacinthCertFixture"
assert args[args.index("--expect-hostname")+1] == "hyacinth-cert"
assert "--apply" in args
os.remove(state)
print("deleted nHyacinthCertFixture")
PY
chmod +x "$TMP/bin/ts-device-delete.py"

SNAPSHOT_JSON='[{"time":"2026-06-25T14:06:29Z","hostname":"hyacinth","short_id":"e8ff12ed"},{"time":"2026-06-26T16:09:38Z","hostname":"hyacinth","short_id":"3cad978c"}]'

plan_confirmation() {
  local state_home="$1" output="$TMP/plan.json"
  XDG_STATE_HOME="$state_home" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host hyacinth --output "$output" >/dev/null
  jq -r '.confirmation' "$output"
}

run_case() {
  local name="$1" state_home="$TMP/$1-state" vm="$TMP/$1-vm" remote_fs="$TMP/$1-remote-fs" command_log="$TMP/$1-commands.log"
  shift
  mkdir -p "$remote_fs"
  local confirmation
  confirmation="$(plan_confirmation "$state_home")"
  XDG_STATE_HOME="$state_home" CERTIFICATION_POLICY="$TEST_POLICY" \
  SSH_BIN="$TMP/bin/ssh" \
  FAKE_PVE_STATE="$vm" FAKE_REMOTE_FS="$remote_fs" FAKE_SOURCE_CONFIG="$SOURCE_CONFIG" FAKE_PRODUCTION_CONFIG="$PRODUCTION_CONFIG" \
  FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_SNAPSHOT_JSON="$SNAPSHOT_JSON" FAKE_COMMAND_LOG="$command_log" \
  TS_DEVICE_FIND="$TMP/bin/ts-device-find.py" TS_DEVICE_DELETE="$TMP/bin/ts-device-delete.py" \
  HOME="$TMP/home-$name" \
  PATH="$TMP/bin:$PATH" \
  "$@" "$RUNNER" hyacinth apply "$confirmation"
}

setup_restic_password() {
  local home="$1"
  mkdir -p "$home/c/agents/harness/hermes-runtime"
  cp "$RESTIC_PASSWORD_SOURCE" "$home/c/agents/harness/hermes-runtime/.restic-password"
  chmod 600 "$home/c/agents/harness/hermes-runtime/.restic-password"
}

rm -f "$DEVICE_STATE"
setup_restic_password "$TMP/home-success"
run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ -e "$TMP/success-remote-fs/markers/doctor-ran" ]]
[[ ! -e "$TMP/success-state/infra/fleet-certification/active-ledger.json" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-hyacinth.json' -print -quit)"
jq -e '.status == "CLEAN" and .phases.restore == "PASS" and .phases.synthetic_runtime == "PASS" and .phases.health == "PASS" and .phases.production_immutable == "PASS" and .phases.source_install == "PASS"' "$history" >/dev/null
if grep -E "pct (destroy|stop|shutdown|set) '113'" "$TMP/success-commands.log"; then
  echo "production Hyacinth CT was mutated during certification" >&2
  exit 1
fi
if grep -q "pct exec '9113'.*hermes_cli.main gateway run --replace" "$TMP/success-commands.log"; then
  echo "certification started a real gateway process on the disposable clone" >&2
  exit 1
fi

rm -f "$DEVICE_STATE"
printf 'stopped\n' >"$TMP/collision-vm"
setup_restic_password "$TMP/home-collision"
if run_case collision env >"$TMP/collision.log" 2>&1; then echo "expected collision failure" >&2; exit 1; fi
[[ -e "$TMP/collision-vm" ]]
! grep -q 'pct clone' "$TMP/collision-commands.log"
[[ "$(jq -r .status "$TMP/collision-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE"
setup_restic_password "$TMP/home-restore-fail"
if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1; then echo "expected restore failure" >&2; exit 1; fi
[[ ! -e "$TMP/restore-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/restore-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

rm -f "$DEVICE_STATE"
setup_restic_password "$TMP/home-install-fail"
if run_case install-fail env FAKE_INSTALL_FAIL=1 >"$TMP/install-fail.log" 2>&1; then echo "expected install failure" >&2; exit 1; fi
[[ ! -e "$TMP/install-fail-vm" ]]
[[ ! -e "$DEVICE_STATE" ]]
[[ "$(jq -r .status "$TMP/install-fail-state/infra/fleet-certification/active-ledger.json")" == CLEANUP-BLOCKED ]]

printf 'Hyacinth certification adapter tests passed\n'
