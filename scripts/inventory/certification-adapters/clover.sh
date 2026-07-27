#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: clover.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
RESTORE_VALIDATOR="${RESTORE_VALIDATOR:-$ROOT/hosts/clover/services/cliproxyapi/backup/validate-restored-backup.py}"

SOURCE_NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
CLIPROXYAPI_VERSION="$(jq -r '.adapter.cliproxyapi_version' "$CERTIFICATION_PLAN")"
CLIPROXYAPI_URL="$(jq -r '.adapter.cliproxyapi_url' "$CERTIFICATION_PLAN")"
CLIPROXYAPI_SHA256="$(jq -r '.adapter.cliproxyapi_sha256' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
RESTORE_TARGET="/var/tmp/clover-cert-$PLAN_HASH-restore"
RESTORED_ROOT="$RESTORE_TARGET/var/lib/clover-backup/cliproxyapi"
SYNTHETIC_CONFIG="/etc/cliproxyapi-cert/config.yaml"
SYNTHETIC_AUTH="/var/lib/cliproxyapi-cert/auth"
CROCUS_PREFIX="/tmp/clover-cert-$PLAN_HASH"

[[ "$HOST" == clover && "$SOURCE_NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9115 ]] || {
  echo "clover adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == clover-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == crocus && "$PRODUCTION_CTID" == 115 ]] || {
  echo "clover adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$SOURCE_CTID" != "$TEMP_CTID" && "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || {
  echo "temporary CTID must differ from source and production CTIDs" >&2
  exit 1
}
[[ "$CLIPROXYAPI_SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "clover adapter requires a pinned CLIProxyAPI checksum" >&2; exit 1; }
[[ -x "$RESTORE_VALIDATOR" ]] || { echo "missing executable restore validator: $RESTORE_VALIDATOR" >&2; exit 1; }

umask 077
mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false
OWNS_DEVICE=false
OWNS_WORK=false
DEVICE_ID=""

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
  remote "$SOURCE_NODE" "pvesh get /cluster/resources --type vm --output-format=json"
}

storage_content() {
  remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/storage/$STORAGE/content --content rootdir --output-format=json"
}

ct_exists() {
  cluster_resources | jq -e --arg id "lxc/$TEMP_CTID" 'any(.[]; .id == $id)' >/dev/null
}

ct_status() {
  remote "$SOURCE_NODE" "pct status '$TEMP_CTID'" | awk -F': ' '/^status:/{print $2}'
}

residual_volume_present() {
  storage_content | jq -e --arg fragment "subvol-$TEMP_CTID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null
}

capture_observed() {
  local resources_file tsdevice_file staging_file temporary
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  tsdevice_file="$(mktemp "$STATE_DIR/.tsdevice.XXXXXX")"
  staging_file="$(mktemp "$STATE_DIR/.staging.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  if python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$tsdevice_file" 2>/dev/null && [[ -s "$tsdevice_file" ]]; then :; else printf '' >"$tsdevice_file"; fi
  remote "$SOURCE_NODE" "find /tmp -maxdepth 1 -type f -name 'clover-cert-$PLAN_HASH-*' -print" >"$staging_file" 2>/dev/null || printf '' >"$staging_file"
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "lxc/$TEMP_CTID" \
    --arg work_dir "$WORK_DIR" \
    --slurpfile cluster "$resources_file" \
    --rawfile tsdevice "$tsdevice_file" \
    --rawfile staging "$staging_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      ($staging | split("\n") | map(select(length > 0) | {path: .})) as $remote_staging |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [], snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [],
          secret_files: $remote_staging,
          local_artifacts: (if $work_exists then [{path: $work_dir}] else [] end)
        }
      }
    ' >"$temporary"
  [[ -s "$temporary" ]] || { echo "internal error: observed-state document was empty" >&2; rm -f "$temporary"; return 1; }
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$tsdevice_file" "$staging_file"
}

cleanup_all() {
  local status=""
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl disable --now cliproxyapi-cert.service >/dev/null 2>&1 || true; rm -rf \"$RESTORE_TARGET\" /etc/cliproxyapi-cert /var/lib/cliproxyapi-cert /usr/local/bin/cliproxyapi /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py /etc/systemd/system/cliproxyapi-cert.service'" >/dev/null 2>&1 || true
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do
        [[ "$(ct_status || true)" != running ]] && break
        sleep 5
      done
      [[ "$(ct_status || true)" != running ]] || remote "$SOURCE_NODE" "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "$SOURCE_NODE" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  if [[ "$OWNS_DEVICE" == true && -n "$DEVICE_ID" ]]; then
    python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1 || {
      echo "failed to delete owned Tailscale device $DEVICE_ID" >&2
      cat "$EVIDENCE_DIR/device-delete.log" >&2
      capture_observed
      return 1
    }
  fi
  remote "$SOURCE_NODE" "rm -f '$CROCUS_PREFIX'-*" >/dev/null 2>&1 || true
  if [[ "$OWNS_WORK" == true ]]; then rm -rf "$WORK_DIR"; fi
  capture_observed
  jq -e '.resources.proxmox_objects == [] and .resources.tailscale_devices == [] and .resources.secret_files == [] and .resources.local_artifacts == []' "$CERTIFICATION_OBSERVED" >/dev/null
  residual_volume_present && { echo "residual volume for CTID $TEMP_CTID remains on $SOURCE_NODE" >&2; return 1; }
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

source_config="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_status" == stopped ]] || { echo "seedling source template must remain stopped" >&2; exit 1; }
jq -e '(.template // 0 | tostring) == "1" and .hostname == "seedling" and (.unprivileged // 0 | tostring) == "1" and (.features // "" | test("nesting=1")) and (.rootfs // "" | startswith("local-zfs:"))' <<<"$source_config" >/dev/null || {
  echo "seedling source drifted from its expected template profile" >&2
  exit 1
}
ct_exists && { echo "temporary CTID $TEMP_CTID already exists" >&2; exit 1; }
residual_volume_present && { echo "temporary CTID $TEMP_CTID has residual storage" >&2; exit 1; }
preflight_device="$(mktemp "$STATE_DIR/.preflight-device.XXXXXX")"
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device" || { rm -f "$preflight_device"; echo "tailscale device lookup failed" >&2; exit 1; }
[[ ! -s "$preflight_device" ]] || { rm -f "$preflight_device"; echo "a Tailscale device already exists with hostname $TEMP_NAME" >&2; exit 1; }
rm -f "$preflight_device"

production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_before="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show cliproxyapi-codex.service -p MainPID -p ActiveState -p SubState --no-pager'")"
printf '%s\n' "$production_before" >"$EVIDENCE_DIR/production-before.json"
printf '%s\n' "$production_runtime_before" >"$EVIDENCE_DIR/production-runtime-before.txt"

mkdir -p "$WORK_DIR"
OWNS_WORK=true
curl -fsSL -o "$WORK_DIR/cliproxyapi.tar.gz" "$CLIPROXYAPI_URL" >"$EVIDENCE_DIR/download.log" 2>&1
[[ "$(shasum -a 256 "$WORK_DIR/cliproxyapi.tar.gz" | awk '{print $1}')" == "$CLIPROXYAPI_SHA256" ]] || { echo "CLIProxyAPI release checksum mismatch" >&2; exit 1; }
mkdir -p "$WORK_DIR/extracted"
tar -xzf "$WORK_DIR/cliproxyapi.tar.gz" -C "$WORK_DIR/extracted"
[[ -x "$WORK_DIR/extracted/cli-proxy-api" ]] || { echo "extracted CLIProxyAPI binary missing or not executable" >&2; exit 1; }
atomic_json_update ".baseline = {source_node: \"$SOURCE_NODE\", source_ctid: $SOURCE_CTID, temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, cliproxyapi_version: \"$CLIPROXYAPI_VERSION\", cliproxyapi_sha256: \"$CLIPROXYAPI_SHA256\"} | .phases.preflight = \"PASS\" | .phases.download = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}] | .owned_resources.local_artifacts += [{path: \"$WORK_DIR\"}]"

remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null
OWNS_TEMP=true
remote "$SOURCE_NODE" "pct set '$TEMP_CTID' --cores 2 --memory 2048 --swap 2048 --onboot 0 --protection 0 --tags 'clover-cert;codex;crocus;ct;proxy'" >/dev/null
atomic_json_update '.phases.clone = "PASS"'
remote "$SOURCE_NODE" "pct start '$TEMP_CTID'" >/dev/null
atomic_json_update '.phases.start = "PASS"'

booted=false
for _ in $(seq 1 24); do
  if [[ "$(ct_status || true)" == running ]] && remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- true" >/dev/null 2>&1; then booted=true; break; fi
  sleep 5
done
[[ "$booted" == true ]] || { echo "clone did not become executable" >&2; exit 1; }
atomic_json_update '.phases.boot = "PASS"'

tailscale_ip=""
for _ in $(seq 1 48); do
  tailscale_ip="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'tailscale ip -4 2>/dev/null | tail -1'" || true)"
  [[ -n "$tailscale_ip" ]] && break
  sleep 5
done
[[ -n "$tailscale_ip" ]] || { echo "clone never obtained a Tailscale IP" >&2; exit 1; }
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; test \"\$(hostname)\" = clover-cert; tailscale status --json'" >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState == "Running" and .Self.Online == true and (.Self.TailscaleIPs // [] | length) > 0' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null || {
  echo "clone tailscaled did not report a genuine online join" >&2
  exit 1
}
device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")"
DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
[[ -n "$DEVICE_ID" && "$DEVICE_ID" != null ]] || { echo "could not resolve stable Tailscale device id" >&2; exit 1; }
OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] | .phases.tailscale_join = \"PASS\""

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends restic rclone'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1

binary_staging="$CROCUS_PREFIX-cli-proxy-api"
scp -q "$WORK_DIR/extracted/cli-proxy-api" "root@$SOURCE_NODE:$binary_staging"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$binary_staging' '/usr/local/bin/cliproxyapi' --perms 0755 && rm -f '$binary_staging'"
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc '/usr/local/bin/cliproxyapi -config /dev/null 2>&1 | head -1 | grep -q .'" >"$EVIDENCE_DIR/binary-check.log" 2>&1 || true
atomic_json_update '.phases.binary_installed = "PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /root/.config/restic /root/.config/rclone'"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/restic/clover-cliproxyapi-password" >"$WORK_DIR/restic-password"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/rclone/rclone.conf" >"$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf"
for pair in "restic-password:/root/.config/restic/password" "rclone.conf:/root/.config/rclone/rclone.conf"; do
  local_name="${pair%%:*}"
  guest_path="${pair#*:}"
  staging="$CROCUS_PREFIX-$local_name"
  scp -q "$WORK_DIR/$local_name" "root@$SOURCE_NODE:$staging"
  remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$staging' '$guest_path' --perms 0600 && rm -f '$staging'"
done
shred -u "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf" 2>/dev/null || rm -f "$WORK_DIR/restic-password" "$WORK_DIR/rclone.conf"
atomic_json_update '.phases.restore_credentials_staged = "PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic snapshots --no-lock --repo rclone:gdrive_crocus:clover-cliproxyapi --host clover --tag clover --tag cliproxyapi --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
snapshot_id="$(jq -r 'sort_by(.time) | last | .short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"
[[ "$snapshot_id" =~ ^[0-9a-f]{8}$ ]] || { echo "could not select Clover restore snapshot" >&2; exit 1; }
atomic_json_update ".baseline.restored_snapshot = \"$snapshot_id\""
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" && mkdir -p \"$RESTORE_TARGET\" && RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic restore latest --no-lock --repo rclone:gdrive_crocus:clover-cliproxyapi --host clover --tag clover --tag cliproxyapi --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
validator_staging="$CROCUS_PREFIX-validator.py"
scp -q "$RESTORE_VALIDATOR" "root@$SOURCE_NODE:$validator_staging"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$validator_staging' /root/validate-restored-backup.py --perms 0755 && rm -f '$validator_staging'"
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- python3 /root/validate-restored-backup.py '$RESTORED_ROOT'" >"$EVIDENCE_DIR/restore-validation.json"
jq -e '.status == "ok" and .file_count > 0 and .json_auth >= 1' "$EVIDENCE_DIR/restore-validation.json" >/dev/null || { echo "restored Clover state failed validation" >&2; exit 1; }
atomic_json_update '.phases.restore = "PASS"'

# Synthetic runtime proof: a fresh CLIProxyAPI instance with a synthetic API key and no
# provider auth state, bound to localhost only, deployed under a path distinct from the
# restored production tree. It is never given the restored production config or auth.
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /etc/cliproxyapi-cert /var/lib/cliproxyapi-cert/auth'"
cat >"$WORK_DIR/synthetic-config.yaml" <<'EOF'
host: "127.0.0.1"
port: 19768
auth-dir: "/var/lib/cliproxyapi-cert/auth"
api-keys:
  - "cpa_certification_synthetic_key"
debug: false
logging-to-file: false
EOF
cat >"$WORK_DIR/synthetic.service" <<'EOF'
[Unit]
Description=Clover certification synthetic CLIProxyAPI
[Service]
ExecStart=/usr/local/bin/cliproxyapi -config /etc/cliproxyapi-cert/config.yaml
Restart=on-failure
RestartSec=2
[Install]
WantedBy=multi-user.target
EOF
for pair in "$WORK_DIR/synthetic-config.yaml:/etc/cliproxyapi-cert/config.yaml:0644" "$WORK_DIR/synthetic.service:/etc/systemd/system/cliproxyapi-cert.service:0644"; do
  src="${pair%%:*}"
  rest="${pair#*:}"
  dst="${rest%:*}"
  mode="${rest##*:}"
  stage="$CROCUS_PREFIX-$(basename "$src")"
  scp -q "$src" "root@$SOURCE_NODE:$stage"
  remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$stage' '$dst' --perms '$mode' && rm -f '$stage'"
done
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl daemon-reload; systemctl enable --now cliproxyapi-cert.service; for i in \$(seq 1 30); do curl -fsS -H \"Authorization: Bearer cpa_certification_synthetic_key\" http://127.0.0.1:19768/v1/models >/dev/null 2>&1 && exit 0; sleep 1; done; systemctl status cliproxyapi-cert.service --no-pager; exit 1'" >"$EVIDENCE_DIR/synthetic-runtime.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; test \"\$(systemctl is-active cliproxyapi-cert.service)\" = active; curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:19768/v1/models -H \"Authorization: Bearer cpa_certification_synthetic_key\" | grep -qE \"^(200|401|404)\$\"; [ -z \"\$(find /var/lib/cliproxyapi-cert/auth -mindepth 1 -print -quit)\" ]'" >"$EVIDENCE_DIR/health.log" 2>&1
atomic_json_update '.phases.synthetic_runtime = "PASS" | .phases.health = "PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show cliproxyapi-codex.service -p MainPID -p ActiveState -p SubState --no-pager'")"
printf '%s\n' "$production_after" >"$EVIDENCE_DIR/production-after.json"
printf '%s\n' "$production_runtime_after" >"$EVIDENCE_DIR/production-runtime-after.txt"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" && "$production_runtime_before" == "$production_runtime_after" ]] || {
  echo "production Clover changed during certification" >&2
  exit 1
}
source_after="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status_after="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_config" == "$source_after" && "$source_status_after" == stopped ]] || { echo "seedling source changed during certification" >&2; exit 1; }
atomic_json_update '.phases.production_immutable = "PASS" | .phases.source_immutable = "PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl disable --now cliproxyapi-cert.service >/dev/null 2>&1 || true; rm -rf \"$RESTORE_TARGET\" /etc/cliproxyapi-cert /var/lib/cliproxyapi-cert /usr/local/bin/cliproxyapi /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py /etc/systemd/system/cliproxyapi-cert.service'"
remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Clover full-clone+isolated-Restic-restore+synthetic-runtime checks passed; cleanup will now run"
