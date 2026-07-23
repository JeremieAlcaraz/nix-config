#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: edelweiss.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
TAILSCALE_BIN="${TAILSCALE_BIN:-tailscale}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TEMPLATE_CHECKER="${TEMPLATE_CHECKER:-$ROOT/ops/proxmox/nixos-template-pair/check.py}"
IDENTITY_CHECKER="${IDENTITY_CHECKER:-$ROOT/ops/proxmox/nixos-template-pair/check-guest-identity.sh}"
NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_VMID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_VMID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"

[[ "$HOST" == edelweiss && "$NODE" == muscari && "$SOURCE_VMID" == 101 && "$TEMP_VMID" == 9101 ]] || {
  echo "edelweiss adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == edelweiss-cert && "$STORAGE" == local-zfs ]] || {
  echo "edelweiss adapter refused unexpected temporary target" >&2
  exit 1
}
[[ "$SOURCE_VMID" != "$TEMP_VMID" ]] || { echo "source and temporary VMID must differ" >&2; exit 1; }

umask 077
mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false

remote() {
  "$SSH_BIN" -o BatchMode=yes "root@$NODE" "$1"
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
  remote "pvesh get /cluster/resources --type vm --output-format=json"
}

storage_content() {
  remote "pvesh get /nodes/$NODE/storage/$STORAGE/content --content images --output-format=json"
}

vm_exists() {
  cluster_resources | jq -e --arg id "qemu/$TEMP_VMID" 'any(.[]; .id == $id)' >/dev/null
}

vm_status() {
  remote "qm status '$TEMP_VMID'" | awk -F': ' '/^status:/{print $2}'
}

capture_observed() {
  local resources_file storage_file temporary
  resources_file="$(mktemp "$STATE_DIR/.resources.XXXXXX")"
  storage_file="$(mktemp "$STATE_DIR/.storage.XXXXXX")"
  cluster_resources >"$resources_file" || printf '[]\n' >"$resources_file"
  storage_content >"$storage_file" || printf '[]\n' >"$storage_file"
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "qemu/$TEMP_VMID" \
    --arg volume_fragment "vm-$TEMP_VMID-" \
    --slurpfile cluster "$resources_file" \
    --slurpfile storage "$storage_file" '
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [($storage[0][]? | select((.volid // "") | contains($volume_fragment)) | {id: .volid})],
          snapshots: [], tailscale_devices: [], tailscale_auth_keys: [], tailscale_routes: [],
          restore_paths: [], databases: [], buckets: [], temporary_users: [], secret_files: [], local_artifacts: []
        }
      }
    ' >"$temporary"
  chmod 0600 "$temporary"
  mv "$temporary" "$CERTIFICATION_OBSERVED"
  rm -f "$resources_file" "$storage_file"
}

cleanup_clone() {
  local status=""
  if [[ "$OWNS_TEMP" == true ]] && vm_exists; then
    status="$(vm_status || true)"
    if [[ "$status" == running ]]; then
      remote "qm shutdown '$TEMP_VMID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do
        [[ "$(vm_status || true)" != running ]] && break
        sleep 5
      done
      [[ "$(vm_status || true)" != running ]] || remote "qm stop '$TEMP_VMID'" >/dev/null
    fi
    remote "qm destroy '$TEMP_VMID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
  fi
  capture_observed
  jq -e '.resources.proxmox_objects == [] and .resources.volumes == []' "$CERTIFICATION_OBSERVED" >/dev/null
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

# Source and collision preflight.
"$TEMPLATE_CHECKER" --root "$ROOT" --host edelweiss
"$IDENTITY_CHECKER" --host edelweiss
source_status="$(remote "qm status '$SOURCE_VMID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_status" == stopped ]] || { echo "source template must remain stopped" >&2; exit 1; }
if vm_exists; then
  echo "temporary VMID $TEMP_VMID already exists" >&2
  exit 1
fi
if storage_content | jq -e --arg fragment "vm-$TEMP_VMID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null; then
  echo "temporary VMID $TEMP_VMID has residual storage volumes" >&2
  exit 1
fi
OWNS_TEMP=true

remote "pvesh get /nodes/$NODE/qemu/$SOURCE_VMID/config --output-format=json" | jq 'del(.digest)' >"$EVIDENCE_DIR/source-before.json"
"$TAILSCALE_BIN" status --json >"$EVIDENCE_DIR/tailscale-before.json"
atomic_json_update ".baseline = {source_node: \"$NODE\", source_vmid: $SOURCE_VMID, temporary_vmid: $TEMP_VMID, temporary_name: \"$TEMP_NAME\"} | .phases.preflight = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"qemu/$TEMP_VMID\", name: \"$TEMP_NAME\"}]"

# Full clone on node-local storage. The inherited NIC remains disconnected.
remote "qm clone '$SOURCE_VMID' '$TEMP_VMID' --name '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null
remote "pvesh get /nodes/$NODE/qemu/$TEMP_VMID/config --output-format=json" >"$EVIDENCE_DIR/clone-config.json"
jq -e --arg name "$TEMP_NAME" --arg storage "$STORAGE:" '
  (.template // 0 | tostring) == "0"
  and .name == $name
  and (.net0 | contains("link_down=1"))
  and (.scsi0 | startswith($storage))
  and (.efidisk0 | startswith($storage))
' "$EVIDENCE_DIR/clone-config.json" >/dev/null
while IFS= read -r volume; do
  [[ -n "$volume" ]] || continue
  atomic_json_update ".owned_resources.volumes += [{id: \"$volume\"}]"
done < <(storage_content | jq -r --arg fragment "vm-$TEMP_VMID-" '.[] | select((.volid // "") | contains($fragment)) | .volid')
atomic_json_update '.phases.clone = "PASS"'

remote "qm start '$TEMP_VMID'" >/dev/null
agent_ready=false
for _ in $(seq 1 30); do
  if remote "qm agent '$TEMP_VMID' ping" >/dev/null 2>&1; then agent_ready=true; break; fi
  sleep 5
done
[[ "$agent_ready" == true ]] || { echo "QEMU guest agent did not become ready" >&2; exit 1; }

remote "qm guest exec '$TEMP_VMID' -- /bin/sh -lc 'set -eu; test \"\$(hostname)\" = nixos-template; test -s /etc/machine-id; test ! -s /var/lib/tailscale/tailscaled.state; if systemctl is-active tailscaled.service >/dev/null 2>&1; then exit 20; fi; printf \"hostname=nixos-template\\nmachine-id=generated\\ntailscale-state=absent\\n\"'" | jq -e '.exited == 1 and .exitcode == 0 and (."out-data" | contains("hostname=nixos-template")) and (."out-data" | contains("tailscale-state=absent"))' >"$EVIDENCE_DIR/guest-check.json"
atomic_json_update '.phases.boot = "PASS" | .phases.guest_identity = "PASS"'

# Graceful stop precedes the trap's destructive cleanup.
remote "qm shutdown '$TEMP_VMID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do
  [[ "$(vm_status || true)" == stopped ]] && break
  sleep 5
done
[[ "$(vm_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

# Prove the source template was not modified or started.
remote "pvesh get /nodes/$NODE/qemu/$SOURCE_VMID/config --output-format=json" | jq 'del(.digest)' >"$EVIDENCE_DIR/source-after.json"
cmp -s "$EVIDENCE_DIR/source-before.json" "$EVIDENCE_DIR/source-after.json" || { echo "source template configuration changed" >&2; exit 1; }
[[ "$(remote "qm status '$SOURCE_VMID'" | awk -F': ' '/^status:/{print $2}')" == stopped ]] || { echo "source template no longer stopped" >&2; exit 1; }

"$TAILSCALE_BIN" status --json >"$EVIDENCE_DIR/tailscale-after.json"
python3 - "$EVIDENCE_DIR/tailscale-before.json" "$EVIDENCE_DIR/tailscale-after.json" <<'PY'
import json, sys

def nodes(path):
    data = json.load(open(path))
    values = [data.get("Self") or {}] + list((data.get("Peer") or {}).values())
    return {(str(v.get("ID") or ""), str(v.get("HostName") or ""), str(v.get("DNSName") or "")) for v in values}

before, after = map(nodes, sys.argv[1:])
new = after - before
bad = [entry for entry in new if any(name in (entry[1] + " " + entry[2]).lower() for name in ("edelweiss-cert", "nixos-template"))]
if bad:
    raise SystemExit(f"unexpected Tailscale identity created: {bad}")
PY
atomic_json_update '.phases.source_immutable = "PASS" | .phases.tailscale = "PASS"'

echo "Edelweiss disposable clone checks passed; cleanup will now run"
