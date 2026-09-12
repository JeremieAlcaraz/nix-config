#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck disable=SC1091
source "$ROOT/tests/inventory/lib/certification-fixture-mode.sh"
certification_fixture_mode_enable
RUNNER="$ROOT/scripts/inventory/run-host-certification.sh"
PLANNER="$ROOT/scripts/inventory/plan-fleet-certification.py"
TMP="$(mktemp -d)"
trap 'if [[ "${KEEP_TMP:-0}" == 1 ]]; then echo "Calendula fixture kept at $TMP" >&2; else rm -rf "$TMP"; fi' EXIT
mkdir -p "$TMP/bin"

SOURCE_REPO="$TMP/reminderd"
mkdir -p "$SOURCE_REPO"
git -C "$SOURCE_REPO" init -q
git -C "$SOURCE_REPO" config user.email fixture@example.invalid
git -C "$SOURCE_REPO" config user.name Fixture
cat >"$SOURCE_REPO/go.mod" <<'EOF'
module fixture-reminderd
go 1.26.0
EOF
cat >"$SOURCE_REPO/main.go" <<'EOF'
package main
func main() {}
EOF
git -C "$SOURCE_REPO" add . && git -C "$SOURCE_REPO" commit -qm init
SOURCE_COMMIT="$(git -C "$SOURCE_REPO" rev-parse HEAD)"
FIXTURE_BINARY="$TMP/fixture-reminderd"
( cd "$SOURCE_REPO" && env GOTOOLCHAIN=go1.26.3 GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$FIXTURE_BINARY" . )
BINARY_SHA="$(shasum -a 256 "$FIXTURE_BINARY" | awk '{print $1}')"

TEST_POLICY="$TMP/policy.json"
jq --arg repo "$SOURCE_REPO" --arg commit "$SOURCE_COMMIT" --arg sha "$BINARY_SHA" '
  .result_overrides={}
  | .host_adapters.calendula.reminderd_source_repo=$repo
  | .host_adapters.calendula.reminderd_source_commit=$commit
  | .host_adapters.calendula.reminderd_binary_sha256=$sha
' "$ROOT/scripts/inventory/fleet-certification-policy.json" >"$TEST_POLICY"

cat >"$TMP/source.json" <<'EOF'
{"hostname":"seedling","template":1,"unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:basevol-106-disk-0,size=100G"}
EOF
cat >"$TMP/production.json" <<'EOF'
{"hostname":"calendula","unprivileged":1,"features":"nesting=1","rootfs":"local-zfs:subvol-110-disk-0,size=100G","cores":1,"memory":1024,"swap":2048,"onboot":1,"protection":1}
EOF

cat >"$TMP/bin/ssh" <<'PY'
#!/usr/bin/env python3
import json, os, re, shutil, sys
from pathlib import Path
command=sys.argv[-1]
state=Path(os.environ["FAKE_PVE_STATE"]); source=json.load(open(os.environ["FAKE_SOURCE_CONFIG"])); production=json.load(open(os.environ["FAKE_PRODUCTION_CONFIG"]))
device=Path(os.environ["FAKE_DEVICE_STATE"]); remote_fs=Path(os.environ["FAKE_REMOTE_FS"]); markers=Path(os.environ["FAKE_MARKERS"]); log=Path(os.environ["FAKE_COMMAND_LOG"])
remote_fs.mkdir(parents=True,exist_ok=True)
with log.open("a") as h:h.write(command+"\n")
def exists():return state.exists()
def status():return state.read_text().strip() if exists() else "absent"
if "pvesh get /cluster/resources" in command:
 v=[{"id":"lxc/106","name":"seedling","status":"stopped","node":"crocus","template":1},{"id":"lxc/110","name":"calendula","status":"running","node":"crocus"}]
 if exists():v.append({"id":"lxc/9110","name":"calendula-cert","status":status(),"node":"crocus"})
 print(json.dumps(v))
elif "storage/local-zfs/content" in command:
 print(json.dumps([{"volid":"local-zfs:subvol-9110-disk-0"}] if exists() else []))
elif "lxc/106/config" in command:print(json.dumps(source))
elif "lxc/110/config" in command:print(json.dumps(production))
elif re.search(r"pct status '?106",command):print("status: stopped")
elif re.search(r"pct status '?110",command):print("status: running")
elif re.search(r"pct status '?9110",command):
 if not exists():raise SystemExit(2)
 print("status: "+status())
elif "pct exec '110'" in command and "systemctl show reminderd" in command:print("MainPID=100\nActiveState=active\nSubState=running")
elif "pct exec '110' -- cat /root/.config/restic" in command:print("fixture-password")
elif "pct exec '110' -- cat /root/.config/rclone" in command:print("[gdrive_crocus]\ntype=drive\ntoken=fixture")
elif "pct clone" in command:
 assert "--full 1" in command and "--storage 'local-zfs'" in command
 state.write_text("stopped")
elif "pct set '9110'" in command:pass
elif "pct start '9110'" in command:state.write_text("running")
elif "pct exec '9110' -- true" in command:
 if status()!="running":raise SystemExit(2)
elif "pct exec '9110'" in command and "tailscale ip" in command:print("192.0.2.20")
elif "pct exec '9110'" in command and "tailscale status --json" in command:
 device.touch();print(json.dumps({"BackendState":"Running","Self":{"Online":True,"HostName":"calendula-cert","TailscaleIPs":["192.0.2.20"]}}))
elif "apt-get update && apt-get install" in command:
 assert all(x in command for x in ["curl","restic","rclone","python3"])
elif "mkdir -p /root/.config/restic" in command:pass
elif re.search(r"pct push '9110' '(\S+)' '(\S+)' --perms '?([0-9]+)'?",command):
 m=re.search(r"pct push '9110' '(\S+)' '(\S+)' --perms '?([0-9]+)'?",command);src,dst=m.group(1),m.group(2)
 staged=remote_fs/"staged"/src.lstrip("/")
 if not staged.exists():raise SystemExit(4)
 target=remote_fs/"guest"/dst.lstrip("/");target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(staged,target)
 if "rm -f" in command:staged.unlink()
elif "restic snapshots" in command:print(json.dumps([{"short_id":"6e095a07","time":"2026-07-23T10:24:35Z"},{"short_id":"af281c76","time":"2026-07-26T01:15:58Z"}]))
elif "restic restore latest" in command:
 if os.environ.get("FAKE_RESTORE_FAIL")=="1":raise SystemExit(9)
 markers.mkdir(parents=True,exist_ok=True);(markers/"restore").touch()
elif "validate-restored-backup.py" in command:
 if not (markers/"restore").exists():raise SystemExit(5)
 print(json.dumps({"status":"ok","integrity":"ok","tables":["reminders"],"table_count":1,"page_count":6,"size_bytes":24576}))
elif "sha256sum /opt/reminderd-cert/reminderd" in command:
 markers.mkdir(parents=True,exist_ok=True);(markers/"service").touch();print('{"ok":true}')
elif "curl -fsS -X POST" in command:
 if not (markers/"service").exists():raise SystemExit(6)
 print(json.dumps({"id":"rem_fixture","at":"2099-01-01T00:00:00Z","text":"calendula certification synthetic reminder","channels":["ntfy"],"status":"scheduled","source":"infra-certification"}))
elif "systemctl restart reminderd-cert.service" in command:pass
elif "curl -fsS http://127.0.0.1:18787/health" in command or "curl -fsS http://127.0.0.1:18787/ready" in command:print('{"ok":true}')
elif "curl -fsS http://127.0.0.1:18787/reminders" in command:print(json.dumps([{"id":"rem_fixture","text":"calendula certification synthetic reminder","status":"scheduled","source":"infra-certification"}]))
elif "systemctl disable --now reminderd-cert.service" in command or "rm -rf" in command or command.startswith("rm -f"):pass
elif "find /tmp -maxdepth 1" in command:pass
elif "pct shutdown '9110'" in command or "pct stop '9110'" in command:
 if exists():state.write_text("stopped")
elif "pct destroy '9110'" in command:
 if os.environ.get("FAKE_DESTROY_FAIL")=="1":raise SystemExit(7)
 state.unlink(missing_ok=True)
else:
 print("unhandled fake SSH: "+command,file=sys.stderr);raise SystemExit(99)
PY
chmod +x "$TMP/bin/ssh"
cat >"$TMP/bin/scp" <<'PY'
#!/usr/bin/env python3
import os,shutil,sys
from pathlib import Path
args=[x for x in sys.argv[1:] if x!="-q"];src,dst=args[-2:];remote=dst.split(":",1)[1]
target=Path(os.environ["FAKE_REMOTE_FS"])/"staged"/remote.lstrip("/");target.parent.mkdir(parents=True,exist_ok=True);shutil.copy2(src,target)
PY
chmod +x "$TMP/bin/scp"
DEVICE_STATE="$TMP/device"
cat >"$TMP/bin/find-device" <<PY
#!/usr/bin/env python3
import json,os,sys
args=sys.argv[1:]
if os.path.exists("$DEVICE_STATE"):
 print(json.dumps({"id":"nCalendulaFixture","hostname":"calendula-cert"}));raise SystemExit(0)
if "--allow-zero" in args:raise SystemExit(0)
raise SystemExit(1)
PY
cat >"$TMP/bin/delete-device" <<PY
#!/usr/bin/env python3
import os,sys
if os.environ.get("FAKE_DELETE_FAIL")=="1":raise SystemExit(8)
args=sys.argv[1:];assert args[args.index("--device-id")+1]=="nCalendulaFixture";os.remove("$DEVICE_STATE")
PY
chmod +x "$TMP/bin/find-device" "$TMP/bin/delete-device"
cat >"$TMP/bin/validator" <<'PY'
#!/usr/bin/env python3
print('{}')
PY
chmod +x "$TMP/bin/validator"

plan(){ XDG_STATE_HOME="$1" python3 "$PLANNER" --root "$ROOT" --policy "$TEST_POLICY" --host calendula --output "$TMP/plan.json" >/dev/null;jq -r .confirmation "$TMP/plan.json"; }
run_case(){ local state="$TMP/$1-state" vm="$TMP/$1-vm" remote="$TMP/$1-remote" markers="$TMP/$1-markers" commands="$TMP/$1-commands";shift; local token;token="$(plan "$state")"; XDG_STATE_HOME="$state" CERTIFICATION_POLICY="$TEST_POLICY" FAKE_PVE_STATE="$vm" FAKE_SOURCE_CONFIG="$TMP/source.json" FAKE_PRODUCTION_CONFIG="$TMP/production.json" FAKE_DEVICE_STATE="$DEVICE_STATE" FAKE_REMOTE_FS="$remote" FAKE_MARKERS="$markers" FAKE_COMMAND_LOG="$commands" SSH_BIN="$TMP/bin/ssh" TS_DEVICE_FIND="$TMP/bin/find-device" TS_DEVICE_DELETE="$TMP/bin/delete-device" RESTORE_VALIDATOR="$TMP/bin/validator" PATH="$TMP/bin:$PATH" "$@" "$RUNNER" calendula apply "$token"; }

rm -f "$DEVICE_STATE";run_case success env >"$TMP/success.log"
[[ ! -e "$TMP/success-vm" && ! -e "$DEVICE_STATE" && -e "$TMP/success-markers/service" ]]
history="$(find "$TMP/success-state/infra/fleet-certification/history" -name '*-calendula.json' -print -quit)"
jq -e '.status=="CLEAN" and .phases.restore=="PASS" and .phases.synthetic_runtime=="PASS" and .phases.production_immutable=="PASS"' "$history" >/dev/null
grep -Fq '/ready' "$TMP/success-commands"
grep -Fq 'Idempotency-Key: calendula-certification' "$TMP/success-commands"
grep -Fq '"source":"infra-certification"' "$TMP/success-commands"
grep -Fq '/metrics' "$TMP/success-commands"
if grep -E "pct (destroy|stop|shutdown|set) '110'" "$TMP/success-commands"; then exit 1; fi

printf stopped >"$TMP/collision-vm";rm -f "$DEVICE_STATE";if run_case collision env >"$TMP/collision.log" 2>&1;then exit 1;fi
[[ -e "$TMP/collision-vm" ]]; if grep -q "pct clone" "$TMP/collision-commands"; then exit 1; fi

rm -f "$DEVICE_STATE";if run_case restore-fail env FAKE_RESTORE_FAIL=1 >"$TMP/restore-fail.log" 2>&1;then exit 1;fi
[[ ! -e "$TMP/restore-fail-vm" && ! -e "$DEVICE_STATE" ]]

rm -f "$DEVICE_STATE";if run_case cleanup-fail env FAKE_DELETE_FAIL=1 >"$TMP/cleanup-fail.log" 2>&1;then exit 1;fi
[[ ! -e "$TMP/cleanup-fail-vm" && -e "$DEVICE_STATE" ]];rm -f "$DEVICE_STATE"
printf 'Calendula certification adapter tests passed\n'
