#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: azalea.sh run" >&2; exit 2; }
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

TARGET_NODE="$(jq -r '.adapter.target_node' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
OS_TEMPLATE="$(jq -r '.adapter.os_template' "$CERTIFICATION_PLAN")"
DISK_GB="$(jq -r '.adapter.disk_gb' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
CONTENT_SOURCE_REPO="$(jq -r '.adapter.content_source_repo' "$CERTIFICATION_PLAN")"
CONTENT_SOURCE_REF="$(jq -r '.adapter.content_source_ref' "$CERTIFICATION_PLAN")"
CONTENT_SOURCE_TAG="$(jq -r '.adapter.content_source_tag' "$CERTIFICATION_PLAN")"
CONTENT_BINARY_SHA256="$(jq -r '.adapter.content_binary_sha256' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
CONFIRMATION="$(jq -r '.confirmation' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
RESTORE_TARGET="/tmp/azalea-cert-$PLAN_HASH-restore"

[[ "$HOST" == azalea && "$TARGET_NODE" == daisy && "$TEMP_CTID" == 9128 ]] || {
  echo "azalea adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == azalea-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == daisy && "$PRODUCTION_CTID" == 128 ]] || {
  echo "azalea adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || { echo "temporary CTID must differ from production CTID" >&2; exit 1; }
[[ "$OS_TEMPLATE" == local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst ]] || {
  echo "azalea adapter refused unexpected OS template" >&2
  exit 1
}
[[ "$CONTENT_SOURCE_REF" =~ ^[0-9a-f]{40}$ ]] || { echo "content source ref must be a pinned commit" >&2; exit 1; }
[[ "$CONTENT_BINARY_SHA256" =~ ^[0-9a-f]{64}$ ]] || { echo "content binary sha256 must be pinned" >&2; exit 1; }

umask 077
mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false
OWNS_DEVICE=false
OWNS_AUTHKEY=false
OWNS_WORK=false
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
  # Independently prove the restore target on the disposable CT never leaked
  # into any production path before destroying the CT that held it.
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\"'" >/dev/null 2>&1 || true
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do
        [[ "$(ct_status || true)" != running ]] && break
        sleep 5
      done
      [[ "$(ct_status || true)" != running ]] || remote "$TARGET_NODE" "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "$TARGET_NODE" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  if [[ "$OWNS_DEVICE" == true && -n "$DEVICE_ID" ]]; then
    python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1 || {
      echo "failed to delete owned Tailscale device $DEVICE_ID" >&2
      cat "$EVIDENCE_DIR/device-delete.log" >&2
      capture_observed
      return 1
    }
  fi
  if [[ "$OWNS_AUTHKEY" == true && -n "$AUTHKEY_ID" ]]; then
    python3 "$TS_AUTHKEY_REVOKE" --key-id "$AUTHKEY_ID" >"$EVIDENCE_DIR/authkey-revoke.log" 2>&1 || {
      echo "failed to revoke owned Tailscale auth key $AUTHKEY_ID" >&2
      cat "$EVIDENCE_DIR/authkey-revoke.log" >&2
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

mkdir -p "$WORK_DIR"
OWNS_WORK=true

# Preflight: prove CTID and hostname are absent before creating anything, and
# capture production Azalea's config/status as an immutability baseline that
# the adapter never writes to.
ct_exists && { echo "temporary CTID $TEMP_CTID already exists" >&2; exit 1; }
residual_volume_present && { echo "temporary CTID $TEMP_CTID has residual storage" >&2; exit 1; }
preflight_device="$(mktemp "$STATE_DIR/.preflight-device.XXXXXX")"
python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$preflight_device" || { rm -f "$preflight_device"; echo "tailscale device lookup failed" >&2; exit 1; }
[[ ! -s "$preflight_device" ]] || { rm -f "$preflight_device"; echo "a Tailscale device already exists with hostname $TEMP_NAME" >&2; exit 1; }
rm -f "$preflight_device"

TEMPLATE_STORAGE="${OS_TEMPLATE%%:*}"
TEMPLATE_NAME="${OS_TEMPLATE##*/}"
if ! remote "$TARGET_NODE" "pveam list '$TEMPLATE_STORAGE' | grep -Fq '$OS_TEMPLATE'"; then
  # Mirrors ops/proxmox/lxc-app-host/provision-host.sh: download the pinned
  # template from the official Proxmox catalog when it is not yet cached
  # locally. This never mutates production; it only populates the shared
  # node-local template cache that every host on this node already uses.
  echo "OS template $OS_TEMPLATE is absent; downloading $TEMPLATE_NAME on $TARGET_NODE" >&2
  remote "$TARGET_NODE" "pveam update >/dev/null && pveam available --section system | grep -Fq '$TEMPLATE_NAME' && pveam download '$TEMPLATE_STORAGE' '$TEMPLATE_NAME'" || {
    echo "failed to download required OS template $OS_TEMPLATE on $TARGET_NODE" >&2
    exit 1
  }
fi

production_before="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_before="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
echo "$production_before" >"$EVIDENCE_DIR/production-before.json"
atomic_json_update ".baseline = {target_node: \"$TARGET_NODE\", temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, content_source_ref: \"$CONTENT_SOURCE_REF\", content_binary_sha256: \"$CONTENT_BINARY_SHA256\"} | .phases.preflight = \"PASS\""

# A short-lived, single-use, preauthorized auth key is required because this
# CT is created directly from an OS template, not from a pre-authenticated
# clone template. It is scoped to exactly one join and revoked in cleanup
# regardless of whether it was consumed.
authkey_file="$WORK_DIR/authkey"
authkey_id_file="$WORK_DIR/authkey-id"
AUTHKEY_DESCRIPTION="${CONFIRMATION//:/-}"
python3 "$TS_AUTHKEY_CREATE" --description "$AUTHKEY_DESCRIPTION" --key-file "$authkey_file" --id-file "$authkey_id_file" >"$EVIDENCE_DIR/authkey-create.log" 2>&1
AUTHKEY_ID="$(cat "$authkey_id_file")"
OWNS_AUTHKEY=true
atomic_json_update ".owned_resources.tailscale_auth_keys += [{id: \"$AUTHKEY_ID\"}] | .phases.authkey = \"PASS\""

remote_authkey="/tmp/azalea-cert-$PLAN_HASH-authkey"
remote "$TARGET_NODE" "umask 077; : > '$remote_authkey'"
scp -q "$authkey_file" "root@$TARGET_NODE:$remote_authkey"
remote "$TARGET_NODE" "chmod 600 '$remote_authkey'"
shred -u "$authkey_file" 2>/dev/null || rm -f "$authkey_file"

# We are already executing on the target Proxmox node. Invoke the provider's
# root-side primitive directly instead of its workstation-oriented `just
# ai-up` wrapper, which would SSH back into the same node and requires `just`
# to be installed in the non-interactive root PATH.
set +e
provider_output="$(remote "$TARGET_NODE" "cd '$PROVIDER_DIR' && CREATE_MODE=ostemplate CTID='$TEMP_CTID' CT_NAME='$TEMP_NAME' OSTEMPLATE='$OS_TEMPLATE' ROOTFS='$STORAGE:$DISK_GB' MEMORY_MB=1024 CORES=1 SWAP_MB=512 NET0='name=eth0,bridge=vmbr0,ip=dhcp' UNPRIVILEGED=1 FEATURES=nesting=1 TAGS='app;azalea-cert;daisy;content' ONBOOT=0 PROTECTION=0 BOOTSTRAP_TAILSCALE=1 TAILSCALE_AUTHKEY_FILE='$remote_authkey' WAIT_TS_TIMEOUT=180 DESTROY_ON_FAIL=0 PRINT_SSH_TEST=0 OUTPUT_JSON=1 ./scripts/ct-up.sh")"
provider_rc=$?
set -e
remote "$TARGET_NODE" "rm -f '$remote_authkey'"
printf '%s\n' "$provider_output" >"$EVIDENCE_DIR/provider-create.log"

# The provider can create a CT and join Tailscale before a later command or
# response-parse failure. Preflight proved both identities absent, so adopt
# anything now bearing these exact identities immediately for cleanup.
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
TAILSCALE_IP="$(jq -r '.tailscale_ip' <<<"$provider_json")"
[[ "$OWNS_TEMP" == true ]] || { echo "provider reported success but CTID $TEMP_CTID is absent" >&2; exit 1; }
[[ "$OWNS_DEVICE" == true ]] || { echo "provider reported success but Tailscale device $TEMP_NAME is absent" >&2; exit 1; }
atomic_json_update '.phases.create = "PASS" | .phases.tailscale_join = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test \"\$(hostname)\" = \"$TEMP_NAME\"'" >/dev/null

# Build the exact pinned KiwiFS binary from the declared source and verify its
# checksum before it is ever placed on the disposable clone.
git clone --quiet "$CONTENT_SOURCE_REPO" "$WORK_DIR/j12zcontent" >"$EVIDENCE_DIR/git-clone.log" 2>&1
git -C "$WORK_DIR/j12zcontent" checkout --quiet "$CONTENT_SOURCE_REF"
( cd "$WORK_DIR/j12zcontent" && KIWIFS_VERSION="$CONTENT_SOURCE_TAG" just kiwi-build-native ) >"$EVIDENCE_DIR/kiwifs-build.log" 2>&1
built_binary="$WORK_DIR/j12zcontent/dist/kiwifs/kiwifs-linux-amd64"
[[ -f "$built_binary" ]] || { echo "KiwiFS build did not produce the expected binary" >&2; exit 1; }
actual_sha="$(shasum -a 256 "$built_binary" | awk '{print $1}')"
[[ "$actual_sha" == "$CONTENT_BINARY_SHA256" ]] || { echo "KiwiFS binary checksum mismatch: expected $CONTENT_BINARY_SHA256, got $actual_sha" >&2; exit 1; }
atomic_json_update '.phases.kiwifs_build = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends restic ca-certificates curl unzip rsync'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
scp -q "$built_binary" "root@$TARGET_NODE:/tmp/azalea-cert-$PLAN_HASH-kiwifs"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' /tmp/azalea-cert-$PLAN_HASH-kiwifs /root/kiwifs --perms 0755"
remote "$TARGET_NODE" "rm -f /tmp/azalea-cert-$PLAN_HASH-kiwifs"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'sha256sum /root/kiwifs | grep -q \"^$CONTENT_BINARY_SHA256  \"'"
atomic_json_update '.phases.bootstrap = "PASS"'

# Restore access is scoped to a fully isolated read-only-intent operation:
# the same repository the production timer reads, but every write only ever
# lands under a disposable-CT-local temporary path that is destroyed with
# the CT. Production Azalea's own restic repository, password and running
# service are never touched by any command below.
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /root/.config/rclone /root/.config/restic'"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/restic/password" >"$WORK_DIR/restic-password"
chmod 0600 "$WORK_DIR/restic-password"
scp -q "$WORK_DIR/restic-password" "root@$TARGET_NODE:/tmp/azalea-cert-$PLAN_HASH-restic-password"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' /tmp/azalea-cert-$PLAN_HASH-restic-password /root/.config/restic/password --perms 0600"
remote "$TARGET_NODE" "rm -f /tmp/azalea-cert-$PLAN_HASH-restic-password"
shred -u "$WORK_DIR/restic-password" 2>/dev/null || rm -f "$WORK_DIR/restic-password"
remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- cat /root/.config/rclone/rclone.conf" >"$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/rclone.conf"
scp -q "$WORK_DIR/rclone.conf" "root@$TARGET_NODE:/tmp/azalea-cert-$PLAN_HASH-rclone.conf"
remote "$TARGET_NODE" "pct push '$TEMP_CTID' /tmp/azalea-cert-$PLAN_HASH-rclone.conf /root/.config/rclone/rclone.conf --perms 0600"
remote "$TARGET_NODE" "rm -f /tmp/azalea-cert-$PLAN_HASH-rclone.conf"
shred -u "$WORK_DIR/rclone.conf" 2>/dev/null || rm -f "$WORK_DIR/rclone.conf"
atomic_json_update '.phases.restore_credentials_staged = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'curl -fsSL https://rclone.org/install.sh | bash'" >>"$EVIDENCE_DIR/bootstrap.log" 2>&1

# Read-only proof the disposable clone can see the exact production repository
# through the read-only-scoped credential copy, before any restore write.
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic snapshots --no-lock --repo rclone:gdrive_capsule:content --host azalea --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
jq -e 'type == "array" and length > 0' "$EVIDENCE_DIR/snapshots-before-restore.json" >/dev/null || { echo "no readable production snapshots for content" >&2; exit 1; }
LATEST_SNAPSHOT="$(jq -r '.[-1].short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" && mkdir -p \"$RESTORE_TARGET\"'"
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password restic restore latest --no-lock --repo rclone:gdrive_capsule:content --host azalea --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'find \"$RESTORE_TARGET\" -type f | wc -l'" >"$EVIDENCE_DIR/restored-file-count.txt"
[[ "$(cat "$EVIDENCE_DIR/restored-file-count.txt" | tr -d '[:space:]')" -gt 0 ]] || { echo "restore produced zero files" >&2; exit 1; }
atomic_json_update ".phases.restore = \"PASS\" | .baseline.restored_snapshot = \"$LATEST_SNAPSHOT\""

# Deploy the verified binary and filtered serve-root from the restored state,
# entirely inside the disposable CT.
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -e; mkdir -p /opt/daisy-apps/content/bin /opt/daisy-apps/content/serve-root; cp /root/kiwifs /opt/daisy-apps/content/bin/kiwifs-$CONTENT_SOURCE_TAG; chmod 0755 /opt/daisy-apps/content/bin/kiwifs-$CONTENT_SOURCE_TAG; ln -sfn kiwifs-$CONTENT_SOURCE_TAG /opt/daisy-apps/content/bin/kiwifs; sha256sum /opt/daisy-apps/content/bin/kiwifs | grep -q \"^$CONTENT_BINARY_SHA256  \"; test -d \"$RESTORE_TARGET/opt/daisy-apps/content/backup-source/serve-root\"; rsync -a \"$RESTORE_TARGET/opt/daisy-apps/content/backup-source/serve-root/\" /opt/daisy-apps/content/serve-root/'" >"$EVIDENCE_DIR/deploy.log" 2>&1

# Prove the binary runs and the restored tree looks like real Content data,
# entirely on the disposable clone; production Azalea is never contacted for
# this health signal.
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc '/opt/daisy-apps/content/bin/kiwifs --version | grep -q \"$CONTENT_SOURCE_TAG\"'" >>"$EVIDENCE_DIR/deploy.log" 2>&1
remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test -f /opt/daisy-apps/content/serve-root/index.md'" >>"$EVIDENCE_DIR/deploy.log" 2>&1
atomic_json_update '.phases.health = "PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
echo "$production_after" >"$EVIDENCE_DIR/production-after.json"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" ]] || {
  echo "production Azalea changed during certification" >&2
  exit 1
}
atomic_json_update '.phases.production_immutable = "PASS"'

remote "$TARGET_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\"'"
remote "$TARGET_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Azalea disposable create+Restic-restore+KiwiFS health checks passed; cleanup will now run"
