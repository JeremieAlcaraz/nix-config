#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: aster.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
ASTER_BOOTSTRAP="${ASTER_BOOTSTRAP:-$ROOT/hosts/aster/scripts/bootstrap-prereqs.sh}"
ASTER_INSTALL_PI="${ASTER_INSTALL_PI:-$ROOT/hosts/aster/scripts/install-pi-release.sh}"
ASTER_SYNC_RUNTIME="${ASTER_SYNC_RUNTIME:-$ROOT/hosts/aster/scripts/sync-pi-runtime.sh}"
ASTER_CHECK="${ASTER_CHECK:-$ROOT/hosts/aster/scripts/check.sh}"
PI_MONO_DIR="${PI_MONO_DIR:-~/code/pi-mono}"
AGENTS_REPO="${AGENTS_REPO:-~/code/agents}"

SOURCE_NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
PI_SOURCE_COMMIT="$(jq -r '.adapter.pi_source_commit' "$CERTIFICATION_PLAN")"
AGENTS_SOURCE_COMMIT="$(jq -r '.adapter.agents_source_commit' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
PI_RELEASE_DIR="$WORK_DIR/pi-release"
AGENTS_ARCHIVE_DIR="$WORK_DIR/agents"
AUTH_SOURCE_DIR="$WORK_DIR/synthetic-auth"
CROCUS_STAGING_DIR="/tmp/aster-cert-$PLAN_HASH-pi"
REMOTE_RELEASE_DIR="/tmp/aster-cert-$PLAN_HASH-pi"

[[ "$HOST" == aster && "$SOURCE_NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9112 ]] || {
  echo "aster adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == aster-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == crocus && "$PRODUCTION_CTID" == 112 ]] || {
  echo "aster adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$SOURCE_CTID" != "$TEMP_CTID" && "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || {
  echo "temporary CTID must differ from source and production CTIDs" >&2
  exit 1
}
[[ "$PI_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ && "$AGENTS_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ ]] || {
  echo "aster adapter requires pinned Pi and agents source commits" >&2
  exit 1
}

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
    --arg auth_file "$AUTH_SOURCE_DIR/auth.json" \
    --slurpfile cluster "$resources_file" \
    --rawfile tsdevice "$tsdevice_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" \
    --argjson auth_exists "$([[ -e "$AUTH_SOURCE_DIR/auth.json" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [], snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [],
          secret_files: (if $auth_exists then [{path: $auth_file}] else [] end),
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
  remote "$SOURCE_NODE" "rm -rf '$CROCUS_STAGING_DIR'" >/dev/null 2>&1 || true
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

# Bind all local inputs before creating any resource.
[[ "$(git -C "$PI_MONO_DIR" rev-parse HEAD)" == "$PI_SOURCE_COMMIT" ]] || { echo "Pi source commit does not match the reviewed plan" >&2; exit 1; }
[[ -z "$(git -C "$PI_MONO_DIR" status --porcelain)" ]] || { echo "Pi source worktree must be clean" >&2; exit 1; }
git -C "$AGENTS_REPO" cat-file -e "$AGENTS_SOURCE_COMMIT^{commit}" || { echo "agents source commit is unavailable" >&2; exit 1; }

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
echo "$production_before" >"$EVIDENCE_DIR/production-before.json"

mkdir -p "$AGENTS_ARCHIVE_DIR" "$AUTH_SOURCE_DIR/mcp-oauth"
OWNS_WORK=true
printf '{}\n' >"$AUTH_SOURCE_DIR/auth.json"
chmod 0700 "$AUTH_SOURCE_DIR" "$AUTH_SOURCE_DIR/mcp-oauth"
chmod 0600 "$AUTH_SOURCE_DIR/auth.json"
git -C "$AGENTS_REPO" archive "$AGENTS_SOURCE_COMMIT" | tar -x -C "$AGENTS_ARCHIVE_DIR"
atomic_json_update ".baseline = {source_node: \"$SOURCE_NODE\", source_ctid: $SOURCE_CTID, temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, pi_source_commit: \"$PI_SOURCE_COMMIT\", agents_source_commit: \"$AGENTS_SOURCE_COMMIT\"} | .phases.preflight = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}] | .owned_resources.local_artifacts += [{path: \"$WORK_DIR\"}] | .owned_resources.secret_files += [{path: \"$AUTH_SOURCE_DIR/auth.json\"}]"

remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 0" >/dev/null
OWNS_TEMP=true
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
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; test \"\$(hostname)\" = aster-cert; tailscale status --json'" >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState == "Running" and .Self.Online == true and (.Self.TailscaleIPs // [] | length) > 0' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null || {
  echo "clone tailscaled did not report a genuine online join" >&2
  exit 1
}
device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")"
DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
[[ -n "$DEVICE_ID" && "$DEVICE_ID" != null ]] || { echo "could not resolve stable Tailscale device id" >&2; exit 1; }
OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] | .phases.tailscale_join = \"PASS\""

ASTER_CTID="$TEMP_CTID" ASTER_CROCUS_HOST="$SOURCE_NODE" "$ASTER_BOOTSTRAP" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
atomic_json_update '.phases.bootstrap = "PASS"'
ASTER_CTID="$TEMP_CTID" ASTER_CROCUS_HOST="$SOURCE_NODE" PI_MONO_DIR="$PI_MONO_DIR" ASTER_PI_SOURCE_COMMIT="$PI_SOURCE_COMMIT" PI_RELEASE_DIR="$PI_RELEASE_DIR" ASTER_PI_CROCUS_STAGING_DIR="$CROCUS_STAGING_DIR" ASTER_PI_REMOTE_RELEASE_DIR="$REMOTE_RELEASE_DIR" "$ASTER_INSTALL_PI" >"$EVIDENCE_DIR/install-pi.log" 2>&1
atomic_json_update '.phases.pi_install = "PASS"'
ASTER_CTID="$TEMP_CTID" ASTER_CROCUS_HOST="$SOURCE_NODE" ASTER_AGENTS_SRC="$AGENTS_ARCHIVE_DIR" ASTER_AUTH_SOURCE_DIR="$AUTH_SOURCE_DIR" "$ASTER_SYNC_RUNTIME" >"$EVIDENCE_DIR/runtime-sync.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; mkdir -p /srv/pi-worker/runs; chmod 700 /srv/pi-worker/runs'" >/dev/null
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- python3 -c 'import json; assert json.load(open(\"/etc/pi-worker/pi-harness/auth.json\")) == {}'" >/dev/null
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test -z \"\$(find /etc/pi-worker/pi-harness/mcp-oauth -mindepth 1 -print -quit)\"'" >/dev/null
atomic_json_update '.phases.synthetic_secrets = "PASS" | .phases.runtime_sync = "PASS"'
ASTER_CTID="$TEMP_CTID" ASTER_CROCUS_HOST="$SOURCE_NODE" "$ASTER_CHECK" >"$EVIDENCE_DIR/check.log" 2>&1
atomic_json_update '.phases.health = "PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
echo "$production_after" >"$EVIDENCE_DIR/production-after.json"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" ]] || {
  echo "production Aster changed during certification" >&2
  exit 1
}
atomic_json_update '.phases.production_immutable = "PASS"'

remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Aster linked-clone+Pi-runtime+synthetic-secret checks passed; cleanup will now run"
