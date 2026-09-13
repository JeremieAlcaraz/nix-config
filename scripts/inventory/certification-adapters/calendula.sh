#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: calendula.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
RESTORE_VALIDATOR="${RESTORE_VALIDATOR:-$ROOT/hosts/calendula/services/mimiremind/backup/validate-restored-backup.py}"
SERVICE_UNIT="$ROOT/hosts/calendula/services/mimiremind/systemd/reminderd.service"

SOURCE_NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
SOURCE_REPO="$(jq -r '.adapter.reminderd_source_repo' "$CERTIFICATION_PLAN")"
SOURCE_COMMIT="$(jq -r '.adapter.reminderd_source_commit' "$CERTIFICATION_PLAN")"
GO_TOOLCHAIN="$(jq -r '.adapter.go_toolchain' "$CERTIFICATION_PLAN")"
BINARY_SHA256="$(jq -r '.adapter.reminderd_binary_sha256' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
SOURCE_DIR="$WORK_DIR/reminderd-source"
BUILT_BINARY="$WORK_DIR/reminderd"
RESTORE_TARGET="/var/tmp/calendula-cert-$PLAN_HASH-restore"
RESTORED_ROOT="$RESTORE_TARGET/var/lib/calendula-backup/reminderd"
SYNTHETIC_ROOT="/opt/reminderd-cert"
SYNTHETIC_PORT=18787
SYNTHETIC_TOKEN="calendula-cert-$PLAN_HASH"
CROCUS_PREFIX="/tmp/calendula-cert-$PLAN_HASH"

[[ "$HOST" == calendula && "$SOURCE_NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9110 ]] || { echo "calendula adapter refused unexpected plan identity" >&2; exit 1; }
[[ "$TEMP_NAME" == calendula-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == crocus && "$PRODUCTION_CTID" == 110 ]] || { echo "calendula adapter refused unexpected targets" >&2; exit 1; }
[[ "$SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ && "$BINARY_SHA256" =~ ^[0-9a-f]{64}$ && "$GO_TOOLCHAIN" =~ ^go1[.][0-9]+[.][0-9]+$ ]] || { echo "calendula adapter requires pinned source, toolchain and binary checksum" >&2; exit 1; }
[[ -x "$RESTORE_VALIDATOR" && -f "$SERVICE_UNIT" ]] || { echo "missing Calendula validator or unit" >&2; exit 1; }

umask 077
mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false
OWNS_DEVICE=false
OWNS_WORK=false
DEVICE_ID=""

remote() { "$SSH_BIN" -o BatchMode=yes "root@$1" "$2"; }
atomic_json_update() {
  local expression="$1" temporary
  temporary="$(mktemp "$STATE_DIR/.ledger.XXXXXX")"
  jq "$expression" "$CERTIFICATION_LEDGER" >"$temporary"
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_LEDGER"
}
cluster_resources() { remote "$SOURCE_NODE" "pvesh get /cluster/resources --type vm --output-format=json"; }
storage_content() { remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/storage/$STORAGE/content --content rootdir --output-format=json"; }
ct_exists() { cluster_resources | jq -e --arg id "lxc/$TEMP_CTID" 'any(.[]; .id == $id)' >/dev/null; }
ct_status() { remote "$SOURCE_NODE" "pct status '$TEMP_CTID'" | awk -F': ' '/^status:/{print $2}'; }
residual_volume_present() { storage_content | jq -e --arg fragment "subvol-$TEMP_CTID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null; }

capture_observed() {
  local resources_file tsdevice_file staging_file temporary
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  tsdevice_file="$(mktemp "$STATE_DIR/.tsdevice.XXXXXX")"
  staging_file="$(mktemp "$STATE_DIR/.staging.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  if python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$tsdevice_file" 2>/dev/null && [[ -s "$tsdevice_file" ]]; then :; else printf '' >"$tsdevice_file"; fi
  remote "$SOURCE_NODE" "find /tmp -maxdepth 1 -type f -name 'calendula-cert-$PLAN_HASH-*' -print" >"$staging_file" 2>/dev/null || printf '' >"$staging_file"
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n --arg host "$HOST" --arg object_id "lxc/$TEMP_CTID" --arg work_dir "$WORK_DIR" \
    --arg local_password "$WORK_DIR/restic-password" --arg local_rclone "$WORK_DIR/rclone.conf" \
    --slurpfile cluster "$resources_file" --rawfile tsdevice "$tsdevice_file" --rawfile staging "$staging_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" \
    --argjson password_exists "$([[ -e "$WORK_DIR/restic-password" ]] && echo true || echo false)" \
    --argjson rclone_exists "$([[ -e "$WORK_DIR/rclone.conf" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      ($staging | split("\n") | map(select(length > 0) | {path: .})) as $remote_staging |
      {host:$host,resources:{
        proxmox_objects:[($cluster[0][]? | select(.id == $object_id) | {id:.id,name:(.name // "")})],
        volumes:[],snapshots:[],tailscale_auth_keys:[],tailscale_routes:[],
        tailscale_devices:(if $ts != null then [{id:$ts.id,name:$ts.hostname}] else [] end),
        restore_paths:[],databases:[],buckets:[],temporary_users:[],
        secret_files:($remote_staging + (if $password_exists then [{path:$local_password}] else [] end) + (if $rclone_exists then [{path:$local_rclone}] else [] end)),
        local_artifacts:(if $work_exists then [{path:$work_dir}] else [] end)}}
    ' >"$temporary"
  chmod 0600 "$temporary" && mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$tsdevice_file" "$staging_file"
}

cleanup_all() {
  local status=""
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl disable --now reminderd-cert.service >/dev/null 2>&1 || true; rm -f /etc/systemd/system/reminderd-cert.service; rm -rf \"$RESTORE_TARGET\" \"$SYNTHETIC_ROOT\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py'" >/dev/null 2>&1 || true
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do [[ "$(ct_status || true)" != running ]] && break; sleep 5; done
      [[ "$(ct_status || true)" != running ]] || remote "$SOURCE_NODE" "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "$SOURCE_NODE" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  if [[ "$OWNS_DEVICE" == true && -n "$DEVICE_ID" ]]; then
    python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1 || { capture_observed; return 1; }
  fi
  remote "$SOURCE_NODE" "rm -f '$CROCUS_PREFIX'-*" >/dev/null 2>&1 || true
  if [[ "$OWNS_WORK" == true ]]; then rm -rf "$WORK_DIR"; fi
  capture_observed
  jq -e '.resources.proxmox_objects == [] and .resources.tailscale_devices == [] and .resources.secret_files == [] and .resources.local_artifacts == []' "$CERTIFICATION_OBSERVED" >/dev/null
  residual_volume_present && return 1
  return 0
}
finalize() {
  local result=$? cleanup_result=0
  trap - EXIT
  cleanup_all || cleanup_result=$?
  if ((result == 0 && cleanup_result != 0)); then result=$cleanup_result; fi
  exit "$result"
}
trap finalize EXIT

source_config="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_status" == stopped ]] || { echo "seedling source must remain stopped" >&2; exit 1; }
jq -e '(.template // 0 | tostring) == "1" and .hostname == "seedling" and (.features // "" | test("nesting=1"))' <<<"$source_config" >/dev/null || exit 1
ct_exists && { echo "temporary CTID exists" >&2; exit 1; }
residual_volume_present && { echo "temporary volume exists" >&2; exit 1; }
preflight_device="$(mktemp "$STATE_DIR/.device.XXXXXX")"
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device"
[[ ! -s "$preflight_device" ]] || { rm -f "$preflight_device"; echo "temporary device exists" >&2; exit 1; }
rm -f "$preflight_device"

production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_before="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- systemctl show reminderd -p MainPID -p ActiveState -p SubState --no-pager")"
printf '%s\n' "$production_before" >"$EVIDENCE_DIR/production-before.json"
printf '%s\n' "$production_runtime_before" >"$EVIDENCE_DIR/production-runtime-before.txt"

mkdir -p "$WORK_DIR" && OWNS_WORK=true
git clone --quiet "$SOURCE_REPO" "$SOURCE_DIR" >"$EVIDENCE_DIR/git-clone.log" 2>&1
git -C "$SOURCE_DIR" checkout --quiet "$SOURCE_COMMIT"
[[ "$(git -C "$SOURCE_DIR" rev-parse HEAD)" == "$SOURCE_COMMIT" ]] || exit 1
( cd "$SOURCE_DIR" && env GOTOOLCHAIN="$GO_TOOLCHAIN" GOOS=linux GOARCH=amd64 CGO_ENABLED=0 go build -trimpath -buildvcs=false -ldflags='-s -w' -o "$BUILT_BINARY" . ) >"$EVIDENCE_DIR/build.log" 2>&1
[[ "$(shasum -a 256 "$BUILT_BINARY" | awk '{print $1}')" == "$BINARY_SHA256" ]] || { echo "reminderd checksum mismatch" >&2; exit 1; }
atomic_json_update ".baseline={source_node:\"$SOURCE_NODE\",source_ctid:$SOURCE_CTID,temporary_ctid:$TEMP_CTID,temporary_name:\"$TEMP_NAME\",production_ctid:$PRODUCTION_CTID,reminderd_source_commit:\"$SOURCE_COMMIT\",reminderd_binary_sha256:\"$BINARY_SHA256\"} | .phases.preflight=\"PASS\" | .phases.build=\"PASS\" | .owned_resources.proxmox_objects += [{id:\"lxc/$TEMP_CTID\",name:\"$TEMP_NAME\"}] | .owned_resources.local_artifacts += [{path:\"$WORK_DIR\"}]"

remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null
OWNS_TEMP=true
remote "$SOURCE_NODE" "pct set '$TEMP_CTID' --cores 1 --memory 1024 --swap 2048 --onboot 0 --protection 0 --tags 'calendula-cert;crocus;ct;reminderd'" >/dev/null
atomic_json_update '.phases.clone="PASS"'
remote "$SOURCE_NODE" "pct start '$TEMP_CTID'" >/dev/null
atomic_json_update '.phases.start="PASS"'
for _ in $(seq 1 24); do remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- true" >/dev/null 2>&1 && break; sleep 5; done
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- true" >/dev/null
atomic_json_update '.phases.boot="PASS"'

tailscale_ip=""
for _ in $(seq 1 48); do tailscale_ip="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'tailscale ip -4 2>/dev/null | tail -1'" || true)"; [[ -n "$tailscale_ip" ]] && break; sleep 5; done
[[ -n "$tailscale_ip" ]] || exit 1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test \"\$(hostname)\" = calendula-cert; tailscale status --json'" >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState=="Running" and .Self.Online==true' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null
device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")"; DEVICE_ID="$(jq -r .id <<<"$device_json")"; OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id:\"$DEVICE_ID\",name:\"$TEMP_NAME\"}] | .phases.tailscale_join=\"PASS\""

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends ca-certificates curl restic rclone python3'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- mkdir -p /root/.config/restic /root/.config/rclone"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/restic/calendula-reminderd-password" >"$WORK_DIR/restic-password"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/rclone/rclone.conf" >"$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf"
for pair in "restic-password:/root/.config/restic/password" "rclone.conf:/root/.config/rclone/rclone.conf"; do
  local_name="${pair%%:*}"; guest_path="${pair#*:}"; staging="$CROCUS_PREFIX-$local_name"
  scp -q "$WORK_DIR/$local_name" "root@$SOURCE_NODE:$staging"
  remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$staging' '$guest_path' --perms 0600 && rm -f '$staging'"
done
shred -u "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf" 2>/dev/null || rm -f "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf"
atomic_json_update '.phases.restore_credentials_staged="PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic snapshots --no-lock --repo rclone:gdrive_crocus:calendula-reminderd --host calendula --tag calendula --tag reminderd --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
snapshot_id="$(jq -r 'sort_by(.time)|last|.short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"; [[ "$snapshot_id" =~ ^[0-9a-f]{8}$ ]] || exit 1
atomic_json_update ".baseline.restored_snapshot=\"$snapshot_id\""
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\"; mkdir -p \"$RESTORE_TARGET\"; RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic restore latest --no-lock --repo rclone:gdrive_crocus:calendula-reminderd --host calendula --tag calendula --tag reminderd --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
validator_staging="$CROCUS_PREFIX-validator.py"; scp -q "$RESTORE_VALIDATOR" "root@$SOURCE_NODE:$validator_staging"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$validator_staging' /root/validate-restored-backup.py --perms 0755 && rm -f '$validator_staging'"
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- python3 /root/validate-restored-backup.py '$RESTORED_ROOT'" >"$EVIDENCE_DIR/restore-validation.json"
jq -e '.status=="ok" and (.tables|index("reminders"))!=null' "$EVIDENCE_DIR/restore-validation.json" >/dev/null
atomic_json_update '.phases.restore="PASS"'

cat >"$WORK_DIR/reminderd-cert.env" <<EOF
REMINDERD_BIND=127.0.0.1:$SYNTHETIC_PORT
REMINDERD_DB=$SYNTHETIC_ROOT/reminders.sqlite
REMINDERD_API_TOKEN=$SYNTHETIC_TOKEN
DEFAULT_CHANNELS=ntfy
WORKER_INTERVAL_SECONDS=60
NTFY_URL=http://127.0.0.1:9
NTFY_TOKEN=
TELEGRAM_BOT_TOKEN=
TELEGRAM_CHAT_ID=
EOF
cat >"$WORK_DIR/reminderd-cert.service" <<EOF
[Unit]
Description=Calendula certification reminderd
After=network-online.target
[Service]
Type=simple
WorkingDirectory=$SYNTHETIC_ROOT
EnvironmentFile=$SYNTHETIC_ROOT/.env
ExecStart=$SYNTHETIC_ROOT/reminderd
Restart=always
RestartSec=1
[Install]
WantedBy=multi-user.target
EOF
chmod 0600 "$WORK_DIR/reminderd-cert.env"; chmod 0644 "$WORK_DIR/reminderd-cert.service"
for pair in "$BUILT_BINARY:$SYNTHETIC_ROOT/reminderd:0755" "$WORK_DIR/reminderd-cert.env:$SYNTHETIC_ROOT/.env:0600" "$WORK_DIR/reminderd-cert.service:/etc/systemd/system/reminderd-cert.service:0644"; do
  src="${pair%%:*}"; rest="${pair#*:}"; dst="${rest%:*}"; mode="${rest##*:}"; staging="$CROCUS_PREFIX-$(basename "$src")"
  scp -q "$src" "root@$SOURCE_NODE:$staging"; remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- mkdir -p '$SYNTHETIC_ROOT'; pct push '$TEMP_CTID' '$staging' '$dst' --perms '$mode'; rm -f '$staging'"
done
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'sha256sum $SYNTHETIC_ROOT/reminderd | grep -q \"^$BINARY_SHA256  \"; systemctl daemon-reload; systemctl enable --now reminderd-cert.service; for i in \$(seq 1 30); do curl -fsS http://127.0.0.1:$SYNTHETIC_PORT/ready && break; sleep 1; done; curl -fsS http://127.0.0.1:$SYNTHETIC_PORT/health; test \"\$(curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:$SYNTHETIC_PORT/metrics)\" = 401'" >"$EVIDENCE_DIR/synthetic-readiness-before.json"
create_json="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- curl -fsS -X POST http://127.0.0.1:$SYNTHETIC_PORT/reminders -H 'Authorization: Bearer $SYNTHETIC_TOKEN' -H 'Idempotency-Key: calendula-certification' -H 'Content-Type: application/json' -d '{\"at\":\"2099-01-01T00:00:00Z\",\"text\":\"calendula certification synthetic reminder\",\"channels\":[\"ntfy\"],\"source\":\"infra-certification\"}'")"
reminder_id="$(jq -r .id <<<"$create_json")"; [[ "$reminder_id" == rem_* ]] || exit 1
replay_json="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- curl -fsS -X POST http://127.0.0.1:$SYNTHETIC_PORT/reminders -H 'Authorization: Bearer $SYNTHETIC_TOKEN' -H 'Idempotency-Key: calendula-certification' -H 'Content-Type: application/json' -d '{\"at\":\"2099-01-01T00:00:00Z\",\"text\":\"calendula certification synthetic reminder\",\"channels\":[\"ntfy\"],\"source\":\"infra-certification\"}'")"
[[ "$(jq -r .id <<<"$replay_json")" == "$reminder_id" ]] || exit 1
printf '%s\n' "$create_json" >"$EVIDENCE_DIR/synthetic-create.json"
printf '%s\n' "$replay_json" >"$EVIDENCE_DIR/synthetic-idempotent-replay.json"
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- systemctl restart reminderd-cert.service"
for _ in $(seq 1 30); do remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- curl -fsS http://127.0.0.1:$SYNTHETIC_PORT/ready" >/dev/null 2>&1 && break; sleep 1; done
list_json="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- curl -fsS http://127.0.0.1:$SYNTHETIC_PORT/reminders -H 'Authorization: Bearer $SYNTHETIC_TOKEN'")"
jq -e --arg id "$reminder_id" 'any(.[]; .id==$id and .status=="scheduled" and .text=="calendula certification synthetic reminder" and .source=="infra-certification")' <<<"$list_json" >/dev/null
printf '%s\n' "$list_json" >"$EVIDENCE_DIR/synthetic-list-after-restart.json"
atomic_json_update '.phases.synthetic_runtime="PASS" | .phases.health="PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- systemctl show reminderd -p MainPID -p ActiveState -p SubState --no-pager")"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" && "$production_runtime_before" == "$production_runtime_after" ]] || { echo "production Calendula changed" >&2; exit 1; }
source_after="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"; source_status_after="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_config" == "$source_after" && "$source_status_after" == stopped ]] || exit 1
atomic_json_update '.phases.production_immutable="PASS" | .phases.source_immutable="PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl disable --now reminderd-cert.service; rm -f /etc/systemd/system/reminderd-cert.service; rm -rf \"$RESTORE_TARGET\" \"$SYNTHETIC_ROOT\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py'"
remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || exit 1
atomic_json_update '.phases.shutdown="PASS"'
echo "Calendula full-clone+isolated-restore+synthetic-reminder checks passed; cleanup will now run"
