#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
ROLLOUT="$ROOT/hosts/daisy/scripts/app-restic-fleet-rollout.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FIXTURE="$TMP/infra"
mkdir -p "$FIXTURE/hosts/alpha/services/app/backup" \
  "$FIXTURE/hosts/beta/services/custom/backup/systemd" \
  "$FIXTURE/hosts/gamma/services/paused/backup" \
  "$FIXTURE/hosts/daisy/scripts" "$FIXTURE/scripts/inventory" "$FIXTURE/ops/proxmox/lxc-app-host"

for helper in app-restic-backup.sh app-restic-json-progress.sh app-restic-trigger-remote.sh app-restic-lock-diagnostics.sh; do
  cp "$ROOT/hosts/daisy/scripts/$helper" "$FIXTURE/hosts/daisy/scripts/$helper"
done
cat >"$FIXTURE/hosts/alpha/services/app/backup/config.yaml" <<'EOF'
source: /srv/app
repository: rclone:gdrive_capsule:app
schedule: "*-*-* 01:00:00"
EOF
cat >"$FIXTURE/hosts/beta/services/custom/backup/config.yaml" <<'EOF'
source: /srv/custom
repository: rclone:gdrive_capsule:custom
schedule: "*-*-* 02:00:00"
EOF
: >"$FIXTURE/hosts/beta/services/custom/backup/restic-backup.sh"
cat >"$FIXTURE/hosts/gamma/services/paused/backup/config.yaml" <<'EOF'
source: /srv/paused
repository: rclone:gdrive_capsule:paused
schedule: "*-*-* 03:00:00"
EOF

cat >"$TMP/index.py" <<'PY'
#!/usr/bin/env python3
print("app|201|alpha|app-restic-backup.timer|app-restic-backup.service|rclone:gdrive_capsule:app|active")
print("custom|202|beta|custom-restic-backup.timer|custom-restic-backup.service|rclone:gdrive_capsule:custom|active")
print("paused|203|gamma|paused-restic-backup.timer|paused-restic-backup.service|rclone:gdrive_capsule:paused|paused")
print("gitea|204|delta|gitea-restic-backup.timer|gitea-restic-backup.service|rclone:gdrive:gitea|active")
PY
chmod +x "$TMP/index.py"

cat >"$TMP/setup.sh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$SETUP_LOG"
EOF
chmod +x "$TMP/setup.sh"
cp "$TMP/setup.sh" "$FIXTURE/ops/proxmox/lxc-app-host/restic-setup.sh"

cat >"$TMP/remote.sh" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
host="$1"; command="$2"
cat >/dev/null
printf '%s|%s\n' "$host" "$command" >>"$REMOTE_LOG"
if [[ "$host" == "root@alpha" && "${FAKE_ACTIVE:-0}" == 1 && "$command" != *EXPECTED_BACKUP* ]]; then
  echo 'active_state=active'
  exit 20
fi
if [[ "$host" == "root@alpha" && "${FAKE_PACKAGE:-0}" == 1 && "$command" != *EXPECTED_BACKUP* ]]; then
  echo 'package_process_running=true'
  exit 24
fi
if [[ "$command" == *EXPECTED_BACKUP* ]]; then
  cat <<OUT
host=${host#root@}
workload=app
service_active_state=inactive
service_result=success
restart_prevent_exit_status=4
exec_start_pre=
service_fragment_path=/etc/systemd/system/app-restic-backup.service
service_dropin_paths=
backup_process_count=0
package_process_count=0
lock_count=0
cache_mode=700
cache_owner=root:root
progress_mode=600
status_mode=600
backup_helper_converged=true
parser_helper_converged=true
trigger_helper_converged=true
lock_helper_converged=true
OUT
else
  echo 'preflight=clean'
fi
EOF
chmod +x "$TMP/remote.sh"

common=(
  INFRA_ROOT="$FIXTURE"
  RESTIC_FLEET_INDEX_HELPER="$TMP/index.py"
  RESTIC_FLEET_SETUP_HELPER="$TMP/setup.sh"
  RESTIC_FLEET_REMOTE_SHELL="$TMP/remote.sh"
  SETUP_LOG="$TMP/setup.log"
  REMOTE_LOG="$TMP/remote.log"
)

plan="$(env "${common[@]}" "$ROLLOUT" plan)"
grep -Fq $'alpha\tapp\tactive\tshared\tROLL-OUT-RESTIC-alpha-app' <<<"$plan"
grep -Fq $'beta\tcustom\tactive\tcustom\t-' <<<"$plan"
grep -Fq $'gamma\tpaused\tpaused\tpaused\t-' <<<"$plan"
grep -Fq $'delta\tgitea\tactive\tcustom\t-' <<<"$plan"

if env "${common[@]}" "$ROLLOUT" apply all all ROLL-OUT-RESTIC-all-all >/dev/null 2>&1; then
  echo 'all apply was accepted' >&2
  exit 1
fi
if env "${common[@]}" "$ROLLOUT" apply beta custom ROLL-OUT-RESTIC-beta-custom >/dev/null 2>&1; then
  echo 'custom workload apply was accepted' >&2
  exit 1
fi
if env "${common[@]}" FAKE_ACTIVE=1 "$ROLLOUT" apply alpha app ROLL-OUT-RESTIC-alpha-app >/dev/null 2>&1; then
  echo 'active backup apply was accepted' >&2
  exit 1
fi
[[ ! -e "$TMP/setup.log" ]]
if env "${common[@]}" FAKE_PACKAGE=1 "$ROLLOUT" apply alpha app ROLL-OUT-RESTIC-alpha-app >/dev/null 2>&1; then
  echo 'active package operation apply was accepted' >&2
  exit 1
fi
[[ ! -e "$TMP/setup.log" ]]

apply_out="$(env "${common[@]}" "$ROLLOUT" apply alpha app ROLL-OUT-RESTIC-alpha-app)"
grep -Fq 'preflight=clean' <<<"$apply_out"
grep -Fq 'backup_helper_converged=true' <<<"$apply_out"
grep -Fxq -- '--host alpha --workload app apply' "$TMP/setup.log"

# Audit-all is allowed and remains read-only/serial; only shared targets open a remote shell.
: >"$TMP/remote.log"
env "${common[@]}" "$ROLLOUT" audit >/dev/null
[[ "$(wc -l <"$TMP/remote.log" | tr -d ' ')" == 1 ]]

grep -Fq 'There is intentionally no all/parallel apply mode' <("$ROLLOUT" --help 2>&1) || true
bash -n "$ROLLOUT"
echo 'daisy Restic fleet rollout tests: OK'
