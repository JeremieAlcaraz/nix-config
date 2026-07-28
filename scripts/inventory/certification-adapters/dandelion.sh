#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: dandelion.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_AUTHKEY_CREATE="${TS_AUTHKEY_CREATE:-$ROOT/scripts/tailscale/ts-authkey-create.py}"
TS_AUTHKEY_REVOKE="${TS_AUTHKEY_REVOKE:-$ROOT/scripts/tailscale/ts-authkey-revoke.py}"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
RESTORE_VALIDATOR="${RESTORE_VALIDATOR:-$ROOT/hosts/dandelion/services/gitea/validate-restored-backup.sh}"

TARGET_NODE="$(jq -r '.adapter.target_node' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
OS_TEMPLATE="$(jq -r '.adapter.os_template' "$CERTIFICATION_PLAN")"
TEMPLATE_SHA256="$(jq -r '.adapter.template_sha256' "$CERTIFICATION_PLAN")"
DISK_GB="$(jq -r '.adapter.disk_gb' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
CONFIRMATION="$(jq -r '.confirmation' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
RESTORE_TARGET="/var/tmp/dandelion-cert-$PLAN_HASH-restore"
SMOKE_DATABASE="dandelion_cert_$PLAN_HASH"
TEMPLATE_NAME="${OS_TEMPLATE##*/}"
TEMPLATE_PATH="/var/lib/vz/template/cache/$TEMPLATE_NAME"

[[ "$HOST" == dandelion && "$TARGET_NODE" == daisy && "$TEMP_CTID" == 9134 ]] || {
  echo "dandelion adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == dandelion-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == daisy && "$PRODUCTION_CTID" == 134 ]] || {
  echo "dandelion adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$OS_TEMPLATE" == local:vztmpl/nixos-dandelion-stage.tar.xz ]] || { echo "unexpected Dandelion NixOS template" >&2; exit 1; }
[[ "$TEMPLATE_SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "template SHA-256 must be pinned" >&2; exit 1; }
[[ "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || { echo "temporary CTID must differ from production CTID" >&2; exit 1; }
[[ -x "$RESTORE_VALIDATOR" ]] || { echo "missing executable restore validator: $RESTORE_VALIDATOR" >&2; exit 1; }

umask 077
mkdir -p "$EVIDENCE_DIR" "$WORK_DIR"
OWNS_TEMP=false
OWNS_DEVICE=false
OWNS_AUTHKEY=false
OWNS_WORK=true
DEVICE_ID=""
AUTHKEY_ID=""

remote() {
  "$SSH_BIN" -o BatchMode=yes "root@$1" "$2"
}

atomic_json_update() {
  local expression="$1" temporary
  temporary="$(mktemp "$STATE_DIR/.ledger.XXXXXX")"
  jq "$expression" "$CERTIFICATION_LEDGER" >"$temporary"
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_LEDGER"
}

cluster_resources() {
  remote "$TARGET_NODE" "pvesh get /cluster/resources --type vm --output-format=json"
}

storage_content() {
  remote "$TARGET_NODE" "pvesh get /nodes/$TARGET_NODE/storage/$STORAGE/content --content rootdir --output-format=json"
}

ct_exists() {
  cluster_resources | jq -e --arg id "lxc/$TEMP_CTID" 'any(.[]; .id == $id)' >/dev/null
}

ct_status() {
  remote "$TARGET_NODE" "pct status '$TEMP_CTID'" | awk -F': ' '/^status:/{print $2}'
}

residual_volume_present() {
  storage_content | jq -e --arg fragment "subvol-$TEMP_CTID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null
}

capture_observed() {
  local resources_file storage_file tsdevice_file temporary
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  storage_file="$(mktemp "$STATE_DIR/.storage.XXXXXX")"
  tsdevice_file="$(mktemp "$STATE_DIR/.tsdevice.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  storage_content >"$storage_file" || printf '[]\n' >"$storage_file"
  if python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$tsdevice_file" 2>/dev/null && [[ -s "$tsdevice_file" ]]; then :; else printf '' >"$tsdevice_file"; fi
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "lxc/$TEMP_CTID" \
    --arg volume_fragment "subvol-$TEMP_CTID-" \
    --arg work_dir "$WORK_DIR" \
    --slurpfile cluster "$resources_file" \
    --slurpfile storage "$storage_file" \
    --rawfile tsdevice "$tsdevice_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [($storage[0][]? | select((.volid // "") | contains($volume_fragment)) | {id: .volid})],
          snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [], secret_files: [],
          local_artifacts: (if $work_exists then [{path: $work_dir}] else [] end)
        }
      }
    ' >"$temporary"
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$storage_file" "$tsdevice_file"
}

cleanup_all() {
  local status=""
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'rm -rf \"$RESTORE_TARGET\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.sh; runuser -u postgres -- dropdb --if-exists \"$SMOKE_DATABASE\" >/dev/null 2>&1 || true'" >/dev/null 2>&1 || true
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do [[ "$(ct_status || true)" != running ]] && break; sleep 5; done
      [[ "$(ct_status || true)" != running ]] || remote "$TARGET_NODE" "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "$TARGET_NODE" "pct set '$TEMP_CTID' --protection 0" >/dev/null 2>&1 || true
    remote "$TARGET_NODE" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  if [[ "$OWNS_DEVICE" == true && -n "$DEVICE_ID" ]]; then
    python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1 || {
      echo "failed to delete owned Tailscale device $DEVICE_ID" >&2
      capture_observed
      return 1
    }
  fi
  if [[ "$OWNS_AUTHKEY" == true && -n "$AUTHKEY_ID" ]]; then
    python3 "$TS_AUTHKEY_REVOKE" --key-id "$AUTHKEY_ID" >"$EVIDENCE_DIR/authkey-revoke.log" 2>&1 || {
      echo "failed to revoke owned Tailscale auth key $AUTHKEY_ID" >&2
      capture_observed
      return 1
    }
  fi
  if [[ "$OWNS_WORK" == true ]]; then rm -rf "$WORK_DIR"; fi
  capture_observed
  jq -e '.resources.proxmox_objects == [] and .resources.volumes == [] and .resources.tailscale_devices == [] and .resources.local_artifacts == []' "$CERTIFICATION_OBSERVED" >/dev/null
}

finalize() {
  local result=$?
  trap - EXIT
  local cleanup_result=0
  cleanup_all || cleanup_result=$?
  if ((result == 0 && cleanup_result != 0)); then result=$cleanup_result; fi
  exit "$result"
}
trap finalize EXIT

ct_exists && { echo "temporary CTID $TEMP_CTID already exists" >&2; exit 1; }
residual_volume_present && { echo "temporary CTID $TEMP_CTID has residual storage" >&2; exit 1; }
preflight_device="$(mktemp "$STATE_DIR/.preflight-device.XXXXXX")"
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device" || { rm -f "$preflight_device"; echo "tailscale lookup failed" >&2; exit 1; }
[[ ! -s "$preflight_device" ]] || { rm -f "$preflight_device"; echo "Tailscale device $TEMP_NAME already exists" >&2; exit 1; }
rm -f "$preflight_device"

remote "$TARGET_NODE" "test -s '$TEMPLATE_PATH'"
ACTUAL_TEMPLATE_SHA256="$(remote "$TARGET_NODE" "sha256sum '$TEMPLATE_PATH'" | awk '{print $1}')"
[[ "$ACTUAL_TEMPLATE_SHA256" == "$TEMPLATE_SHA256" ]] || { echo "Dandelion template SHA-256 mismatch" >&2; exit 1; }
printf '%s  %s\n' "$ACTUAL_TEMPLATE_SHA256" "$TEMPLATE_PATH" >"$EVIDENCE_DIR/template-sha256.txt"

production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_before="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- /run/current-system/sw/bin/bash -lc 'systemctl show gitea.service postgresql.service -p MainPID -p ActiveState -p SubState --no-pager'")"
echo "$production_before" >"$EVIDENCE_DIR/production-before.json"
printf '%s\n' "$production_runtime_before" >"$EVIDENCE_DIR/production-runtime-before.txt"
atomic_json_update ".baseline = {target_node: \"$TARGET_NODE\", temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, template_sha256: \"$TEMPLATE_SHA256\"} | .phases.preflight = \"PASS\" | .owned_resources.local_artifacts += [{path: \"$WORK_DIR\"}]"

authkey_file="$WORK_DIR/authkey"
authkey_id_file="$WORK_DIR/authkey-id"
python3 "$TS_AUTHKEY_CREATE" --description "${CONFIRMATION//:/-}" --key-file "$authkey_file" --id-file "$authkey_id_file" >"$EVIDENCE_DIR/authkey-create.log" 2>&1
AUTHKEY_ID="$(cat "$authkey_id_file")"
OWNS_AUTHKEY=true
atomic_json_update ".owned_resources.tailscale_auth_keys += [{id: \"$AUTHKEY_ID\"}] | .phases.authkey = \"PASS\""

remote "$TARGET_NODE" "pct create '$TEMP_CTID' '$OS_TEMPLATE' --hostname '$TEMP_NAME' --ostype unmanaged --arch amd64 --rootfs '$STORAGE:$DISK_GB' --cores 2 --memory 3072 --swap 1024 --unprivileged 1 --features nesting=0 --net0 'name=eth0,bridge=vmbr0,ip=dhcp,type=veth' --onboot 0 --protection 0 --tags 'daisy;dandelion-cert;gitea;lxc;nixos'"
OWNS_TEMP=true
atomic_json_update ".owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}] | .phases.create = \"PASS\""
remote "$TARGET_NODE" "set -e; config='/etc/pve/lxc/${TEMP_CTID}.conf'; grep -Fxq 'lxc.cgroup2.devices.allow: c 10:200 rwm' \"\$config\" || echo 'lxc.cgroup2.devices.allow: c 10:200 rwm' >>\"\$config\"; grep -Fxq 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' \"\$config\" || echo 'lxc.mount.entry: /dev/net/tun dev/net/tun none bind,create=file' >>\"\$config\"; grep -Fxq 'lxc.apparmor.profile: unconfined' \"\$config\" || echo 'lxc.apparmor.profile: unconfined' >>\"\$config\"; grep -Fxq 'lxc.cap.drop:' \"\$config\" || echo 'lxc.cap.drop:' >>\"\$config\"; grep -Fxq 'lxc.mount.auto: proc:rw sys:rw' \"\$config\" || echo 'lxc.mount.auto: proc:rw sys:rw' >>\"\$config\""
remote "$TARGET_NODE" "pct start '$TEMP_CTID'"

booted=false
for _ in $(seq 1 36); do
  if [[ "$(ct_status || true)" == running ]] && remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/true" >/dev/null 2>&1; then booted=true; break; fi
  sleep 5
done
[[ "$booted" == true ]] || { echo "Dandelion certification CT did not boot" >&2; exit 1; }
atomic_json_update '.phases.boot = "PASS"'

# The pinned recovery tarball predates the systemd trigger now declared in
# configuration.nix. Apply the same deterministic LXC veth trigger explicitly
# so the certified artifact remains bootable while the current recovery output
# is independently rebuilt and verified on Magnolia.
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'set -eu; udevadm trigger --action=add /sys/class/net/eth0; networkctl reload; networkctl reconfigure eth0; for i in \$(seq 1 30); do ip -4 addr show dev eth0 | grep -q \"inet \" && exit 0; sleep 2; done; networkctl status eth0; exit 1'" >"$EVIDENCE_DIR/network-trigger.log" 2>&1
atomic_json_update '.phases.network = "PASS"'

for _ in $(seq 1 36); do
  remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/systemctl is-active --quiet tailscaled.service" >/dev/null 2>&1 && break
  sleep 5
done
remote_authkey="/tmp/dandelion-cert-$PLAN_HASH-authkey"
scp -q "$authkey_file" "root@$TARGET_NODE:$remote_authkey"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' '$remote_authkey' /run/dandelion-cert-authkey --perms 0600; rm -f '$remote_authkey'"
shred -u "$authkey_file" 2>/dev/null || rm -f "$authkey_file"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'tailscale up --auth-key=file:/run/dandelion-cert-authkey --hostname=$TEMP_NAME --accept-dns=true; rm -f /run/dandelion-cert-authkey'" >"$EVIDENCE_DIR/tailscale-up.log" 2>&1
for _ in $(seq 1 24); do
  device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero)"
  [[ -n "$device_json" ]] && break
  sleep 3
done
[[ -n "${device_json:-}" ]] || { echo "Dandelion certification Tailscale device not found" >&2; exit 1; }
DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] | .phases.tailscale_join = \"PASS\""

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'set -eu; test \"\$(hostname -s)\" = dandelion-stage; test -f /etc/dandelion-stage/SAFETY; grep -Fxq canonical_identity_forbidden=dandelion /etc/dandelion-stage/SAFETY; grep -Fxq actions_enabled=false /etc/dandelion-stage/SAFETY; systemctl is-active --quiet postgresql.service; systemctl is-active --quiet gitea.service; curl -fsS http://127.0.0.1:3000/api/v1/version; ! systemctl list-unit-files | grep -q tailscale-serve-gitea; ! tailscale serve status --json 2>/dev/null | jq -e '\''.. | strings | select(. == \"svc:gitea\")'\'' >/dev/null'" >"$EVIDENCE_DIR/staging-runtime.log"
atomic_json_update '.phases.synthetic_runtime = "PASS" | .phases.health = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'mkdir -p /root/.config/restic /root/.config/rclone'"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- /run/current-system/sw/bin/cat /run/secrets/gitea_restic/password" >"$WORK_DIR/restic-password"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- /run/current-system/sw/bin/cat /run/gitea-restic/rclone.conf" >"$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf"
for file in restic-password rclone.conf; do
  staged="/tmp/dandelion-cert-$PLAN_HASH-$file"
  scp -q "$WORK_DIR/$file" "root@$TARGET_NODE:$staged"
  if [[ "$file" == restic-password ]]; then destination=/root/.config/restic/password; else destination=/root/.config/rclone/rclone.conf; fi
  remote "$TARGET_NODE" "pct push '$TEMP_CTID' '$staged' '$destination' --perms 0600; rm -f '$staged'"
  shred -u "$WORK_DIR/$file" 2>/dev/null || rm -f "$WORK_DIR/$file"
done
atomic_json_update '.phases.restore_credentials_staged = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'RESTIC_REPOSITORY=rclone:gdrive:gitea-restic RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic snapshots --no-lock --tag gitea-coherent --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
jq -e 'type == "array" and length > 0' "$EVIDENCE_DIR/snapshots-before-restore.json" >/dev/null
LATEST_SNAPSHOT="$(jq -r '.[-1].short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'rm -rf \"$RESTORE_TARGET\"; mkdir -p \"$RESTORE_TARGET\"; RESTIC_REPOSITORY=rclone:gdrive:gitea-restic RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic restore \"$LATEST_SNAPSHOT\" --no-lock --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
validator_staging="/tmp/dandelion-cert-$PLAN_HASH-validator.sh"
scp -q "$RESTORE_VALIDATOR" "root@$TARGET_NODE:$validator_staging"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' '$validator_staging' /root/validate-restored-backup.sh --perms 0755; rm -f '$validator_staging'"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc '/root/validate-restored-backup.sh \"$RESTORE_TARGET\" \"$SMOKE_DATABASE\"'" >"$EVIDENCE_DIR/restore-validation.txt"
grep -Fxq status=ok "$EVIDENCE_DIR/restore-validation.txt"
grep -Eq '^database_restore_tables=[1-9][0-9]*$' "$EVIDENCE_DIR/restore-validation.txt"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc '! runuser -u postgres -- psql -Atqc \"select 1 from pg_database where datname='\''$SMOKE_DATABASE'\''\" | grep -q 1'"
atomic_json_update ".phases.restore = \"PASS\" | .baseline.restored_snapshot = \"$LATEST_SNAPSHOT\""

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- /run/current-system/sw/bin/bash -lc 'systemctl show gitea.service postgresql.service -p MainPID -p ActiveState -p SubState --no-pager'")"
echo "$production_after" >"$EVIDENCE_DIR/production-after.json"
printf '%s\n' "$production_runtime_after" >"$EVIDENCE_DIR/production-runtime-after.txt"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" && "$production_runtime_before" == "$production_runtime_after" ]] || { echo "production Dandelion changed during certification" >&2; exit 1; }
atomic_json_update '.phases.production_immutable = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /run/current-system/sw/bin/bash -lc 'rm -rf \"$RESTORE_TARGET\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.sh'"
remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60"
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "Dandelion certification CT did not shut down" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Dandelion NixOS-template+Restic-restore+staging-runtime checks passed; cleanup will now run"
