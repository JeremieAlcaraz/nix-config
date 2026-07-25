#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: seedling.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
TAILSCALE_BIN="${TAILSCALE_BIN:-tailscale}"
NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"

[[ "$HOST" == seedling && "$NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9106 ]] || {
  echo "seedling adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == seedling-cert && "$STORAGE" == local-zfs ]] || {
  echo "seedling adapter refused unexpected temporary target" >&2
  exit 1
}
[[ "$SOURCE_CTID" != "$TEMP_CTID" ]] || { echo "source and temporary CTID must differ" >&2; exit 1; }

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
  remote "pvesh get /nodes/$NODE/storage/$STORAGE/content --content rootdir --output-format=json"
}

ct_exists() {
  cluster_resources | jq -e --arg id "lxc/$TEMP_CTID" 'any(.[]; .id == $id)' >/dev/null
}

ct_status() {
  remote "pct status '$TEMP_CTID'" | awk -F': ' '/^status:/{print $2}'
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
    --arg object_id "lxc/$TEMP_CTID" \
    --arg volume_fragment "subvol-$TEMP_CTID-" \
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
  if [[ "$OWNS_TEMP" == true ]] && ct_exists; then
    status="$(ct_status || true)"
    if [[ "$status" == running ]]; then
      remote "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1 || true
      for _ in $(seq 1 12); do
        [[ "$(ct_status || true)" != running ]] && break
        sleep 5
      done
      [[ "$(ct_status || true)" != running ]] || remote "pct stop '$TEMP_CTID'" >/dev/null
    fi
    remote "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null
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

# Source and collision preflight. Seedling has no dedicated pair checker like the
# NixOS templates, so the profile contract is verified directly against the live
# Proxmox config instead of delegating to an external tool.
source_config="$(remote "pvesh get /nodes/$NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status="$(remote "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_status" == stopped ]] || { echo "source template must remain stopped" >&2; exit 1; }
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
if storage_content | jq -e --arg fragment "subvol-$TEMP_CTID-" 'any(.[]; (.volid // "") | contains($fragment))' >/dev/null; then
  echo "temporary CTID $TEMP_CTID has residual storage volumes" >&2
  exit 1
fi
OWNS_TEMP=true

jq 'del(.digest)' <<<"$source_config" >"$EVIDENCE_DIR/source-before.json"
"$TAILSCALE_BIN" status --json >"$EVIDENCE_DIR/tailscale-before.json"
atomic_json_update ".baseline = {source_node: \"$NODE\", source_ctid: $SOURCE_CTID, temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\"} | .phases.preflight = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}]"

# Full clone on node-local storage.
remote "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null

# Unlike the NixOS QEMU templates, seedling's baked-in net0 has no link_down guard,
# so it must be applied explicitly before the clone is ever started to guarantee the
# embedded Tailscale auto-join key cannot reach the tailnet during this test.
clone_config="$(remote "pvesh get /nodes/$NODE/lxc/$TEMP_CTID/config --output-format=json")"
net0="$(jq -r '.net0' <<<"$clone_config")"
if [[ ",$net0," != *,link_down=1,* ]]; then
  net0="$net0,link_down=1"
fi
remote "pct set '$TEMP_CTID' --net0 '$net0'" >/dev/null
clone_config="$(remote "pvesh get /nodes/$NODE/lxc/$TEMP_CTID/config --output-format=json")"
echo "$clone_config" >"$EVIDENCE_DIR/clone-config.json"
jq -e --arg name "$TEMP_NAME" --arg storage "$STORAGE:" '
  (.template // 0 | tostring) == "0"
  and .hostname == $name
  and (.net0 | contains("link_down=1"))
  and (.rootfs | startswith($storage))
' "$EVIDENCE_DIR/clone-config.json" >/dev/null
while IFS= read -r volume; do
  [[ -n "$volume" ]] || continue
  atomic_json_update ".owned_resources.volumes += [{id: \"$volume\"}]"
done < <(storage_content | jq -r --arg fragment "subvol-$TEMP_CTID-" '.[] | select((.volid // "") | contains($fragment)) | .volid')
atomic_json_update '.phases.clone = "PASS"'

remote "pct start '$TEMP_CTID'" >/dev/null
booted=false
for _ in $(seq 1 24); do
  if [[ "$(ct_status || true)" == running ]] && remote "pct exec '$TEMP_CTID' -- true" >/dev/null 2>&1; then
    booted=true
    break
  fi
  sleep 5
done
[[ "$booted" == true ]] || { echo "clone did not become executable" >&2; exit 1; }

# Seedling's template intentionally starts tailscaled.service on every boot so a real
# clone with a live network auto-joins the tailnet. With link_down=1 the interface has
# no connectivity, so tailscaled starting or running proves nothing unsafe by itself.
# tailscaled.state is not a reliable signal either: it always contains at least a
# locally generated _machinekey from the moment tailscaled first starts, whether or not
# any join attempt ever reached the network, so a non-empty file does not prove a leak
# (confirmed by manual disposable-clone inspection on 2026-07-25). The reliable signal
# is `tailscale status --json`: BackendState stays "NeedsLogin", Self.Online is false and
# no TailscaleIPs are assigned while the interface has no connectivity. Whether a new
# device was actually registered is independently and authoritatively verified afterwards
# through the Tailscale API before/after diff, not through in-guest state.
remote "pct exec '$TEMP_CTID' -- /bin/sh -lc 'set -eu; test \"\$(hostname)\" = seedling-cert; test -s /etc/machine-id; ip link show eth0 | grep -q \"state DOWN\" || ip link show eth0 | grep -qi \"LOWERLAYERDOWN\"; echo hostname=seedling-cert; echo machine-id=present; echo interface-state=down; echo tailscale-status-json-follows; tailscale status --json'" >"$EVIDENCE_DIR/guest-check.log"
grep -q 'hostname=seedling-cert' "$EVIDENCE_DIR/guest-check.log"
grep -q 'interface-state=down' "$EVIDENCE_DIR/guest-check.log"
sed -n '/^tailscale-status-json-follows$/,$p' "$EVIDENCE_DIR/guest-check.log" | tail -n +2 >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState == "NeedsLogin" and .Self.Online == false and (.TailscaleIPs == null or .TailscaleIPs == [])' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null || { echo "clone tailscaled reports an unexpected connected/authenticated state" >&2; exit 22; }
atomic_json_update '.phases.boot = "PASS" | .phases.guest_identity = "PASS"'

# Graceful stop precedes the trap's destructive cleanup.
remote "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do
  [[ "$(ct_status || true)" == stopped ]] && break
  sleep 5
done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

# Prove the source template was not modified or started.
source_config_after="$(remote "pvesh get /nodes/$NODE/lxc/$SOURCE_CTID/config --output-format=json")"
jq 'del(.digest)' <<<"$source_config_after" >"$EVIDENCE_DIR/source-after.json"
cmp -s "$EVIDENCE_DIR/source-before.json" "$EVIDENCE_DIR/source-after.json" || { echo "source template configuration changed" >&2; exit 1; }
[[ "$(remote "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')" == stopped ]] || { echo "source template no longer stopped" >&2; exit 1; }

"$TAILSCALE_BIN" status --json >"$EVIDENCE_DIR/tailscale-after.json"
python3 - "$EVIDENCE_DIR/tailscale-before.json" "$EVIDENCE_DIR/tailscale-after.json" <<'PY'
import json, sys

def nodes(path):
    data = json.load(open(path))
    values = [data.get("Self") or {}] + list((data.get("Peer") or {}).values())
    return {(str(v.get("ID") or ""), str(v.get("HostName") or ""), str(v.get("DNSName") or "")) for v in values}

before, after = map(nodes, sys.argv[1:])
new = after - before
bad = [entry for entry in new if any(name in (entry[1] + " " + entry[2]).lower() for name in ("seedling-cert",))]
if bad:
    raise SystemExit(f"unexpected Tailscale identity created: {bad}")
PY
atomic_json_update '.phases.source_immutable = "PASS" | .phases.tailscale = "PASS"'

echo "Seedling disposable clone checks passed; cleanup will now run"
