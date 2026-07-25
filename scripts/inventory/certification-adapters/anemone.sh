#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: anemone.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
TAILSCALE_BIN="${TAILSCALE_BIN:-tailscale}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"

SOURCE_NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
TARGET_NODE="$(jq -r '.adapter.target_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"

[[ "$HOST" == anemone && "$SOURCE_NODE" == crocus && "$TARGET_NODE" == daisy && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9132 ]] || {
  echo "anemone adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == anemone-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == daisy && "$PRODUCTION_CTID" == 132 ]] || {
  echo "anemone adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$SOURCE_CTID" != "$TEMP_CTID" && "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || {
  echo "temporary CTID must differ from source and production CTIDs" >&2
  exit 1
}

umask 077
mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false
OWNS_DEVICE=false
CURRENT_NODE="$SOURCE_NODE"
DEVICE_ID=""

remote() {
  "$SSH_BIN" -o BatchMode=yes "root@$1" "$2"
}

atomic_json_update() {
  local expression="$1"
  local temporary
  temporary="$(mktemp "$STATE_DIR/.ledger.XXXXXX")"
  jq "$expression" "$CERTIFICATION_LEDGER" >"$temporary"
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_LEDGER"
}

cluster_resources() {
  remote "$SOURCE_NODE" "pvesh get /cluster/resources --type vm --output-format=json"
}

storage_content_on() {
  remote "$1" "pvesh get /nodes/$1/storage/$STORAGE/content --content rootdir --output-format=json"
}

ct_exists() {
  cluster_resources | jq -e --arg id "lxc/$TEMP_CTID" 'any(.[]; .id == $id)' >/dev/null
}

ct_node() {
  cluster_resources | jq -r --arg id "lxc/$TEMP_CTID" '.[] | select(.id == $id) | .node' | head -1
}

ct_status_on() {
  remote "$1" "pct status '$TEMP_CTID'" | awk -F': ' '/^status:/{print $2}'
}

residual_volume_present() {
  local node="$1"
  storage_content_on "$node" | jq -e --arg fragment "subvol-$TEMP_CTID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null
}

capture_observed() {
  local resources_file temp_storage prod_storage temporary tailscale_devices_file
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  temp_storage="$(mktemp "$STATE_DIR/.storage-temp.XXXXXX")"
  prod_storage="$(mktemp "$STATE_DIR/.storage-prod.XXXXXX")"
  tailscale_devices_file="$(mktemp "$STATE_DIR/.tsdevice.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  storage_content_on "$SOURCE_NODE" >"$temp_storage" || printf '[]\n' >"$temp_storage"
  storage_content_on "$TARGET_NODE" >>"$temp_storage" || true
  printf '[]\n' >"$prod_storage"
  if python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$tailscale_devices_file" 2>/dev/null && [[ -s "$tailscale_devices_file" ]]; then
    :
  else
    printf '' >"$tailscale_devices_file"
  fi
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "lxc/$TEMP_CTID" \
    --arg volume_fragment "subvol-$TEMP_CTID-" \
    --slurpfile cluster "$resources_file" \
    --rawfile tsdevice "$tailscale_devices_file" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [],
          snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [], secret_files: [], local_artifacts: []
        }
      }
    ' >"$temporary"
  [[ -s "$temporary" ]] || { echo "internal error: observed-state document was empty" >&2; rm -f "$temporary"; return 1; }
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$temp_storage" "$prod_storage" "$tailscale_devices_file"
}

cleanup_clone() {
  local status="" node=""
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    node="$(ct_node)"
    status="$(ct_status_on "$node" || true)"
    if [[ "$status" == running ]]; then
      remote "$node" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do
        [[ "$(ct_status_on "$node" || true)" != running ]] && break
        sleep 5
      done
      [[ "$(ct_status_on "$node" || true)" != running ]] || remote "$node" "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "$node" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  if [[ "$OWNS_DEVICE" == true && -n "$DEVICE_ID" ]]; then
    python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1 || {
      echo "failed to delete owned Tailscale device $DEVICE_ID" >&2
      cat "$EVIDENCE_DIR/device-delete.log" >&2
      capture_observed
      return 1
    }
  fi
  capture_observed
  jq -e '.resources.proxmox_objects == [] and .resources.tailscale_devices == []' "$CERTIFICATION_OBSERVED" >/dev/null
  for node in "$SOURCE_NODE" "$TARGET_NODE"; do
    residual_volume_present "$node" && { echo "residual volume for CTID $TEMP_CTID remains on $node" >&2; return 1; }
  done
  return 0
}

finalize() {
  local result=$?
  trap - EXIT
  local cleanup_result=0
  cleanup_clone || cleanup_result=$?
  if ((result == 0 && cleanup_result != 0)); then result=$cleanup_result; fi
  exit "$result"
}
trap finalize EXIT

# Preflight: source template and collision checks across both involved nodes.
source_config="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_status" == stopped ]] || { echo "seedling source template must remain stopped" >&2; exit 1; }
jq -e '
  (.template // 0 | tostring) == "1"
  and .hostname == "seedling"
  and (.unprivileged // 0 | tostring) == "1"
  and (.features // "" | test("nesting=1"))
  and (.rootfs // "" | startswith("local-zfs:"))
  and (.tags // "" | test("(^|;)template(;|$)"))
' <<<"$source_config" >/dev/null || { echo "seedling source drifted from its expected template profile" >&2; exit 1; }

if ct_exists; then
  echo "temporary CTID $TEMP_CTID already exists" >&2
  exit 1
fi
for node in "$SOURCE_NODE" "$TARGET_NODE"; do
  residual_volume_present "$node" && { echo "temporary CTID $TEMP_CTID has residual storage on $node" >&2; exit 1; }
done
preflight_device_check="$(mktemp "$STATE_DIR/.preflight-device.XXXXXX")"
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device_check" || { rm -f "$preflight_device_check"; echo "tailscale device lookup for $TEMP_NAME failed" >&2; exit 1; }
if [[ -s "$preflight_device_check" ]]; then
  rm -f "$preflight_device_check"
  echo "a Tailscale device already exists with hostname $TEMP_NAME" >&2
  exit 1
fi
rm -f "$preflight_device_check"

# Production Anemone must remain untouched throughout.
production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
echo "$production_before" >"$EVIDENCE_DIR/production-before.json"

atomic_json_update ".baseline = {source_node: \"$SOURCE_NODE\", target_node: \"$TARGET_NODE\", source_ctid: $SOURCE_CTID, temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID} | .phases.preflight = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}]"

# Full clone on the source node, matching the declared reconstruction path.
remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null
OWNS_TEMP=true
atomic_json_update '.phases.clone = "PASS"'

# Migrate to the real target node, then explicitly start the initially-stopped
# clone. This mirrors hosts/anemone/scripts/provision.sh: Proxmox --restart only
# restarts a CT that was already running; it does not start a stopped clone.
remote "$SOURCE_NODE" "pct migrate '$TEMP_CTID' '$TARGET_NODE' --restart 1" >/dev/null
for _ in $(seq 1 24); do
  CURRENT_NODE="$(ct_node)"
  [[ "$CURRENT_NODE" == "$TARGET_NODE" ]] && break
  sleep 5
done
[[ "$CURRENT_NODE" == "$TARGET_NODE" ]] || { echo "clone did not migrate to $TARGET_NODE" >&2; exit 1; }
atomic_json_update '.phases.migrate = "PASS"'

remote "$TARGET_NODE" "pct start '$TEMP_CTID'" >/dev/null
atomic_json_update '.phases.start = "PASS"'

booted=false
for _ in $(seq 1 24); do
  if [[ "$(ct_status_on "$TARGET_NODE" || true)" == running ]] && remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- true" >/dev/null 2>&1; then
    booted=true
    break
  fi
  sleep 5
done
[[ "$booted" == true ]] || { echo "clone did not become executable on $TARGET_NODE" >&2; exit 1; }
atomic_json_update '.phases.boot = "PASS"'

# Wait for the embedded auto-join key to obtain a real tailnet identity; this is the
# real reconstruction path being certified, unlike the disconnected template rows.
tailscale_ip=""
for _ in $(seq 1 48); do
  tailscale_ip="$(remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'tailscale ip -4 2>/dev/null | tail -1'" || true)"
  [[ -n "$tailscale_ip" ]] && break
  sleep 5
done
[[ -n "$tailscale_ip" ]] || { echo "clone never obtained a Tailscale IP" >&2; exit 1; }

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- /bin/sh -lc 'set -eu; test \"\$(hostname)\" = anemone-cert; tailscale status --json'" >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState == "Running" and .Self.Online == true and (.Self.TailscaleIPs // [] | length) > 0' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null || {
  echo "clone tailscaled did not report a genuine online join" >&2
  exit 1
}
atomic_json_update '.phases.guest_identity = "PASS"'

device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")"
DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
[[ -n "$DEVICE_ID" && "$DEVICE_ID" != null ]] || { echo "could not resolve a stable Tailscale device id for $TEMP_NAME" >&2; exit 1; }
OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] | .phases.tailscale_join = \"PASS\""

# Graceful stop precedes the trap's destructive cleanup.
remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do
  [[ "$(ct_status_on "$TARGET_NODE" || true)" == stopped ]] && break
  sleep 5
done
[[ "$(ct_status_on "$TARGET_NODE" || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

# Prove production Anemone was never touched.
production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
echo "$production_after" >"$EVIDENCE_DIR/production-after.json"
cmp -s "$EVIDENCE_DIR/production-before.json" "$EVIDENCE_DIR/production-after.json" || { echo "production Anemone configuration changed" >&2; exit 1; }
[[ "$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')" == "$production_status_before" ]] || {
  echo "production Anemone status changed" >&2
  exit 1
}
atomic_json_update '.phases.production_immutable = "PASS"'

echo "Anemone disposable clone+migrate+tailnet checks passed; cleanup will now run"
