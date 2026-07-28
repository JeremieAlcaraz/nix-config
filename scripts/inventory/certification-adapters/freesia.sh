#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: freesia.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_AUTHKEY_CREATE="${TS_AUTHKEY_CREATE:-$ROOT/scripts/tailscale/ts-authkey-create.py}"
TS_AUTHKEY_REVOKE="${TS_AUTHKEY_REVOKE:-$ROOT/scripts/tailscale/ts-authkey-revoke.py}"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
PROVIDER_DIR="${LXC_PROVIDER_DIR:-/root/pve-ct-provider}"
RESTORE_VALIDATOR="${RESTORE_VALIDATOR:-$ROOT/hosts/freesia/services/dashboard/backup/validate-restored-backup.py}"

TARGET_NODE="$(jq -r '.adapter.target_node' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
OS_TEMPLATE="$(jq -r '.adapter.os_template' "$CERTIFICATION_PLAN")"
DISK_GB="$(jq -r '.adapter.disk_gb' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
DASHBOARD_IMAGE="$(jq -r '.adapter.dashboard_image' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
CONFIRMATION="$(jq -r '.confirmation' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
RESTORE_TARGET="/tmp/freesia-cert-$PLAN_HASH-restore"

[[ "$HOST" == freesia && "$TARGET_NODE" == daisy && "$TEMP_CTID" == 9125 ]] || {
  echo "freesia adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == freesia-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == daisy && "$PRODUCTION_CTID" == 125 ]] || {
  echo "freesia adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || { echo "temporary CTID must differ from production CTID" >&2; exit 1; }
[[ "$OS_TEMPLATE" == local:vztmpl/debian-13-standard_13.6-1_amd64.tar.zst ]] || {
  echo "freesia adapter refused unexpected OS template" >&2
  exit 1
}
[[ "$DASHBOARD_IMAGE" == *@sha256:* ]] || { echo "Dashboard image must be pinned by digest" >&2; exit 1; }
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

extract_provider_json() {
  python3 -c '
import json
import sys

payload = sys.stdin.read()
decoder = json.JSONDecoder()
candidates = []
for index, character in enumerate(payload):
    if character != "{":
        continue
    try:
        value, _ = decoder.raw_decode(payload[index:])
    except json.JSONDecodeError:
        continue
    if isinstance(value, dict) and all(key in value for key in ("ctid", "name", "node", "tailscale_ip")):
        candidates.append(value)
if not candidates:
    raise SystemExit("provider output did not contain a valid status JSON object")
json.dump(candidates[-1], sys.stdout, separators=(",", ":"))
'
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
  local resources_file tsdevice_file temporary
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  tsdevice_file="$(mktemp "$STATE_DIR/.tsdevice.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  if python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$tsdevice_file" 2>/dev/null && [[ -s "$tsdevice_file" ]]; then :; else printf '' >"$tsdevice_file"; fi
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "lxc/$TEMP_CTID" \
    --arg work_dir "$WORK_DIR" \
    --slurpfile cluster "$resources_file" \
    --rawfile tsdevice "$tsdevice_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [], snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [], secret_files: [],
          local_artifacts: (if $work_exists then [{path: $work_dir}] else [] end)
        }
      }
    ' >"$temporary"
  [[ -s "$temporary" ]] || { echo "internal error: observed-state document was empty" >&2; rm -f "$temporary"; return 1; }
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$tsdevice_file"
}

cleanup_all() {
  local status=""
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'podman rm -f dashboard-cert >/dev/null 2>&1 || true; rm -rf \"$RESTORE_TARGET\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py /opt/dashboard-cert'" >/dev/null 2>&1 || true
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do [[ "$(ct_status || true)" != running ]] && break; sleep 5; done
      [[ "$(ct_status || true)" != running ]] || remote "$TARGET_NODE" "pct stop '$TEMP_CTID'" >/dev/null
    fi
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
  jq -e '.resources.proxmox_objects == [] and .resources.tailscale_devices == [] and .resources.local_artifacts == []' "$CERTIFICATION_OBSERVED" >/dev/null
  residual_volume_present && { echo "residual volume for CTID $TEMP_CTID remains on $TARGET_NODE" >&2; return 1; }
  return 0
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
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device" || { rm -f "$preflight_device"; echo "tailscale device lookup failed" >&2; exit 1; }
[[ ! -s "$preflight_device" ]] || { rm -f "$preflight_device"; echo "a Tailscale device already exists with hostname $TEMP_NAME" >&2; exit 1; }
rm -f "$preflight_device"

TEMPLATE_STORAGE="${OS_TEMPLATE%%:*}"
TEMPLATE_NAME="${OS_TEMPLATE##*/}"
if ! remote "$TARGET_NODE" "pveam list '$TEMPLATE_STORAGE' | grep -Fq '$OS_TEMPLATE'"; then
  echo "OS template $OS_TEMPLATE is absent; downloading $TEMPLATE_NAME on $TARGET_NODE" >&2
  remote "$TARGET_NODE" "pveam update >/dev/null && pveam available --section system | grep -Fq '$TEMPLATE_NAME' && pveam download '$TEMPLATE_STORAGE' '$TEMPLATE_NAME'" || {
    echo "failed to download required OS template $OS_TEMPLATE on $TARGET_NODE" >&2
    exit 1
  }
fi

production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_before="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show dashboard.service -p MainPID -p ActiveState -p SubState --no-pager; podman inspect dashboard --format \"{{.Image}}\"'")"
echo "$production_before" >"$EVIDENCE_DIR/production-before.json"
printf '%s\n' "$production_runtime_before" >"$EVIDENCE_DIR/production-runtime-before.txt"
atomic_json_update ".baseline = {target_node: \"$TARGET_NODE\", temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, dashboard_image: \"$DASHBOARD_IMAGE\"} | .phases.preflight = \"PASS\" | .owned_resources.local_artifacts += [{path: \"$WORK_DIR\"}]"

authkey_file="$WORK_DIR/authkey"
authkey_id_file="$WORK_DIR/authkey-id"
python3 "$TS_AUTHKEY_CREATE" --description "${CONFIRMATION//:/-}" --key-file "$authkey_file" --id-file "$authkey_id_file" >"$EVIDENCE_DIR/authkey-create.log" 2>&1
AUTHKEY_ID="$(cat "$authkey_id_file")"
OWNS_AUTHKEY=true
atomic_json_update ".owned_resources.tailscale_auth_keys += [{id: \"$AUTHKEY_ID\"}] | .phases.authkey = \"PASS\""

remote_authkey="/tmp/freesia-cert-$PLAN_HASH-authkey"
remote "$TARGET_NODE" "umask 077; : > '$remote_authkey'"
scp -q "$authkey_file" "root@$TARGET_NODE:$remote_authkey"
remote "$TARGET_NODE" "chmod 600 '$remote_authkey'"
shred -u "$authkey_file" 2>/dev/null || rm -f "$authkey_file"

set +e
provider_output="$(remote "$TARGET_NODE" "cd '$PROVIDER_DIR' && CREATE_MODE=ostemplate CTID='$TEMP_CTID' CT_NAME='$TEMP_NAME' OSTEMPLATE='$OS_TEMPLATE' ROOTFS='$STORAGE:$DISK_GB' MEMORY_MB=1024 CORES=1 SWAP_MB=512 NET0='name=eth0,bridge=vmbr0,ip=dhcp' UNPRIVILEGED=1 FEATURES=nesting=1 TAGS='app;freesia-cert;daisy;dashboard' ONBOOT=0 PROTECTION=0 BOOTSTRAP_TAILSCALE=1 TAILSCALE_AUTHKEY_FILE='$remote_authkey' WAIT_TS_TIMEOUT=180 DESTROY_ON_FAIL=0 PRINT_SSH_TEST=0 OUTPUT_JSON=1 ./scripts/ct-up.sh")"
provider_rc=$?
set -e
remote "$TARGET_NODE" "rm -f '$remote_authkey'"
printf '%s\n' "$provider_output" >"$EVIDENCE_DIR/provider-create.log"

if ct_exists; then
  OWNS_TEMP=true
  atomic_json_update ".owned_resources.proxmox_objects |= (if any(.[]; .id == \"lxc/$TEMP_CTID\") then . else . + [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}] end)"
fi
for _ in $(seq 1 12); do
  device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero)"
  [[ -n "$device_json" ]] && break
  sleep 2
done
if [[ -n "${device_json:-}" ]]; then
  DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
  [[ -n "$DEVICE_ID" && "$DEVICE_ID" != null ]] || { echo "could not resolve stable Tailscale device id" >&2; exit 1; }
  OWNS_DEVICE=true
  atomic_json_update ".owned_resources.tailscale_devices |= (if any(.[]; .id == \"$DEVICE_ID\") then . else . + [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] end)"
fi
((provider_rc == 0)) || { echo "provider creation command failed with exit $provider_rc" >&2; exit "$provider_rc"; }

provider_json="$(extract_provider_json <<<"$provider_output")" || { echo "unexpected provider creation response" >&2; exit 1; }
jq -e --argjson id "$TEMP_CTID" --arg host "$TEMP_NAME" --arg node "$TARGET_NODE" \
  '.ctid == $id and .name == $host and .node == $node and (.tailscale_ip | type == "string" and length > 0)' \
  <<<"$provider_json" >/dev/null || { echo "unexpected provider creation response" >&2; exit 1; }
[[ "$OWNS_TEMP" == true ]] || { echo "provider reported success but CTID $TEMP_CTID is absent" >&2; exit 1; }
[[ "$OWNS_DEVICE" == true ]] || { echo "provider reported success but Tailscale device $TEMP_NAME is absent" >&2; exit 1; }
atomic_json_update '.phases.create = "PASS" | .phases.tailscale_join = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test \"\$(hostname)\" = \"$TEMP_NAME\"'" >/dev/null

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends podman curl ca-certificates unzip restic'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
atomic_json_update '.phases.bootstrap = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'curl -fsSL https://rclone.org/install.sh | bash'" >>"$EVIDENCE_DIR/bootstrap.log" 2>&1

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'podman pull \"$DASHBOARD_IMAGE\"'" >"$EVIDENCE_DIR/pull.log" 2>&1
pulled_digest="$(remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'podman image inspect \"$DASHBOARD_IMAGE\" --format \"{{.Digest}}\"'")"
expected_digest="${DASHBOARD_IMAGE##*@}"
[[ "$pulled_digest" == "$expected_digest" ]] || { echo "pulled Dashboard image digest mismatch: $pulled_digest != $expected_digest" >&2; exit 1; }
atomic_json_update '.phases.image_pulled = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /root/.config/rclone /root/.config/restic'"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/restic/password" >"$WORK_DIR/restic-password"
chmod 0600 "$WORK_DIR/restic-password"
scp -q "$WORK_DIR/restic-password" "root@$TARGET_NODE:/tmp/freesia-cert-$PLAN_HASH-restic-password"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' /tmp/freesia-cert-$PLAN_HASH-restic-password /root/.config/restic/password --perms 0600"
remote "$TARGET_NODE" "rm -f /tmp/freesia-cert-$PLAN_HASH-restic-password"
shred -u "$WORK_DIR/restic-password" 2>/dev/null || rm -f "$WORK_DIR/restic-password"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/rclone/rclone.conf" >"$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/rclone.conf"
scp -q "$WORK_DIR/rclone.conf" "root@$TARGET_NODE:/tmp/freesia-cert-$PLAN_HASH-rclone.conf"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' /tmp/freesia-cert-$PLAN_HASH-rclone.conf /root/.config/rclone/rclone.conf --perms 0600"
remote "$TARGET_NODE" "rm -f /tmp/freesia-cert-$PLAN_HASH-rclone.conf"
shred -u "$WORK_DIR/rclone.conf" 2>/dev/null || rm -f "$WORK_DIR/rclone.conf"
atomic_json_update '.phases.restore_credentials_staged = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:dashboard --host freesia --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
jq -e 'type == "array" and length > 0' "$EVIDENCE_DIR/snapshots-before-restore.json" >/dev/null || { echo "no readable production snapshots for dashboard" >&2; exit 1; }
LATEST_SNAPSHOT="$(jq -r '.[-1].short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" && mkdir -p \"$RESTORE_TARGET\"'"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --no-lock --repo rclone:gdrive_capsule:dashboard --host freesia --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
RESTORED_ROOT="$RESTORE_TARGET/opt/daisy-apps/dashboard/appdata"
validator_staging="/tmp/freesia-cert-$PLAN_HASH-validator.py"
scp -q "$RESTORE_VALIDATOR" "root@$TARGET_NODE:$validator_staging"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' '$validator_staging' /root/validate-restored-backup.py --perms 0755"
remote "$TARGET_NODE" "rm -f '$validator_staging'"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- python3 /root/validate-restored-backup.py '$RESTORED_ROOT'" >"$EVIDENCE_DIR/restore-validation.json"
jq -e '.status == "ok" and (.counts.user | type == "number") and (.counts.app | type == "number") and (.counts.board | type == "number") and (.counts.integration | type == "number")' "$EVIDENCE_DIR/restore-validation.json" >/dev/null || { echo "restored Freesia state failed validation" >&2; exit 1; }
atomic_json_update ".phases.restore = \"PASS\" | .baseline.restored_snapshot = \"$LATEST_SNAPSHOT\""

# Synthetic runtime proof is deliberately separate from restored production
# state. It runs the pinned, digest-verified Homarr image against fresh empty
# appdata with a disposable SECRET_ENCRYPTION_KEY, bound only to localhost, and
# never mounts or copies restored files.
# Homarr's own nginx listens on the image's fixed default port (7575) and
# proxies to the internal Next.js server; overriding PORT breaks the nginx<->
# app wiring and produces an infinite /init redirect loop (confirmed by manual
# disposable-container inspection on 2026-07-28). Production also binds
# HOSTNAME=0.0.0.0, so the synthetic instance matches that exact contract.
SYNTHETIC_SECRET_KEY="$(python3 -c 'import secrets; print(secrets.token_hex(32))')"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf /opt/dashboard-cert && mkdir -p /opt/dashboard-cert/appdata'"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'podman run -d --name dashboard-cert --network host -e NODE_ENV=production -e HOSTNAME=0.0.0.0 -e SECRET_ENCRYPTION_KEY=$SYNTHETIC_SECRET_KEY -e DB_URL=/appdata/db/db.sqlite -e DB_DIALECT=sqlite -e DB_DRIVER=better-sqlite3 -e AUTH_PROVIDERS=credentials -e REDIS_IS_EXTERNAL=false -v /opt/dashboard-cert/appdata:/appdata:Z \"$DASHBOARD_IMAGE\"'" >"$EVIDENCE_DIR/synthetic-runtime.log" 2>&1
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'for i in \$(seq 1 30); do curl -fsS http://127.0.0.1:7575/api/health/live >/dev/null 2>&1 && exit 0; sleep 2; done; podman logs dashboard-cert; exit 1'" >>"$EVIDENCE_DIR/synthetic-runtime.log" 2>&1
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; test \"\$(curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:7575/api/health/live)\" = 200; test \"\$(curl -sS -o /dev/null -w %{http_code} -L --max-redirs 5 http://127.0.0.1:7575/)\" = 200; curl -sS -L --max-redirs 5 http://127.0.0.1:7575/ | grep -qi \"Login\\|Log in to your account\"'" >"$EVIDENCE_DIR/health.log" 2>&1
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'podman rm -f dashboard-cert >/dev/null 2>&1 || true'"
atomic_json_update '.phases.synthetic_runtime = "PASS" | .phases.health = "PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show dashboard.service -p MainPID -p ActiveState -p SubState --no-pager; podman inspect dashboard --format \"{{.Image}}\"'")"
echo "$production_after" >"$EVIDENCE_DIR/production-after.json"
printf '%s\n' "$production_runtime_after" >"$EVIDENCE_DIR/production-runtime-after.txt"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" && "$production_runtime_before" == "$production_runtime_after" ]] || {
  echo "production Freesia changed during certification" >&2
  exit 1
}
atomic_json_update '.phases.production_immutable = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" /opt/dashboard-cert'"
remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Freesia disposable create+Restic-restore+Podman health checks passed; cleanup will now run"
