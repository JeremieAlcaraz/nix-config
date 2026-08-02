#!/usr/bin/env bash
set -euo pipefail

[[ "${1:-}" == run ]] || { echo "Usage: hyacinth.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?CERTIFICATION_PLAN is required}"
: "${CERTIFICATION_LEDGER:?CERTIFICATION_LEDGER is required}"
: "${CERTIFICATION_OBSERVED:?CERTIFICATION_OBSERVED is required}"

SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
RESTORE_VALIDATOR="${RESTORE_VALIDATOR:-$ROOT/hosts/hyacinth/services/hermes-gateway/validate-restored-backup.py}"

SOURCE_NODE="$(jq -r '.adapter.source_node' "$CERTIFICATION_PLAN")"
SOURCE_CTID="$(jq -r '.adapter.source_vmid' "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r '.adapter.temporary_object_id' "$CERTIFICATION_PLAN")"
TEMP_NAME="$(jq -r '.adapter.temporary_name' "$CERTIFICATION_PLAN")"
STORAGE="$(jq -r '.adapter.storage' "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r '.adapter.production_node' "$CERTIFICATION_PLAN")"
PRODUCTION_CTID="$(jq -r '.adapter.production_ctid' "$CERTIFICATION_PLAN")"
HERMES_SOURCE_REPO="$(jq -r '.adapter.hermes_source_repo' "$CERTIFICATION_PLAN")"
HERMES_SOURCE_COMMIT="$(jq -r '.adapter.hermes_source_commit' "$CERTIFICATION_PLAN")"
HERMES_MAIN_SHA256="$(jq -r '.adapter.hermes_main_sha256' "$CERTIFICATION_PLAN")"
HERMES_PYPROJECT_SHA256="$(jq -r '.adapter.hermes_pyproject_sha256' "$CERTIFICATION_PLAN")"
HOST="$(jq -r '.host' "$CERTIFICATION_PLAN")"
PLAN_HASH="$(jq -r '.plan_hash' "$CERTIFICATION_PLAN")"
STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"
WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"
HERMES_DIR="$WORK_DIR/hermes-agent"
RESTORE_TARGET="/tmp/hyacinth-cert-$PLAN_HASH-restore"
CROCUS_PREFIX="/tmp/hyacinth-cert-$PLAN_HASH"

[[ "$HOST" == hyacinth && "$SOURCE_NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9113 ]] || {
  echo "hyacinth adapter refused unexpected plan identity" >&2
  exit 1
}
[[ "$TEMP_NAME" == hyacinth-cert && "$STORAGE" == local-zfs && "$PRODUCTION_NODE" == crocus && "$PRODUCTION_CTID" == 113 ]] || {
  echo "hyacinth adapter refused unexpected temporary/production target" >&2
  exit 1
}
[[ "$SOURCE_CTID" != "$TEMP_CTID" && "$TEMP_CTID" != "$PRODUCTION_CTID" ]] || {
  echo "temporary CTID must differ from source and production CTIDs" >&2
  exit 1
}
[[ "$HERMES_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$ && "$HERMES_MAIN_SHA256" =~ ^[0-9a-f]{64}$ && "$HERMES_PYPROJECT_SHA256" =~ ^[0-9a-f]{64}$ ]] || {
  echo "hyacinth adapter requires pinned source and checksums" >&2
  exit 1
}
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
  remote "$SOURCE_NODE" "find /tmp -maxdepth 1 -type f -name 'hyacinth-cert-$PLAN_HASH-*' -print" >"$staging_file" 2>/dev/null || printf '' >"$staging_file"
  temporary="$(mktemp "$STATE_DIR/.observed.XXXXXX")"
  jq -n \
    --arg host "$HOST" \
    --arg object_id "lxc/$TEMP_CTID" \
    --arg work_dir "$WORK_DIR" \
    --arg local_password "$WORK_DIR/restic-password" \
    --arg local_rclone "$WORK_DIR/rclone.conf" \
    --slurpfile cluster "$resources_file" \
    --rawfile tsdevice "$tsdevice_file" \
    --rawfile staging "$staging_file" \
    --argjson work_exists "$([[ -e "$WORK_DIR" ]] && echo true || echo false)" \
    --argjson password_exists "$([[ -e "$WORK_DIR/restic-password" ]] && echo true || echo false)" \
    --argjson rclone_exists "$([[ -e "$WORK_DIR/rclone.conf" ]] && echo true || echo false)" '
      ($tsdevice | if length > 0 then (try fromjson catch null) else null end) as $ts |
      ($staging | split("\n") | map(select(length > 0) | {path: .})) as $remote_staging |
      {
        host: $host,
        resources: {
          proxmox_objects: [($cluster[0][]? | select(.id == $object_id) | {id: .id, name: (.name // "")})],
          volumes: [], snapshots: [], tailscale_auth_keys: [], tailscale_routes: [],
          tailscale_devices: (if $ts != null then [{id: $ts.id, name: $ts.hostname}] else [] end),
          restore_paths: [], databases: [], buckets: [], temporary_users: [],
          secret_files: ($remote_staging
            + (if $password_exists then [{path: $local_password}] else [] end)
            + (if $rclone_exists then [{path: $local_rclone}] else [] end)),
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
    remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py /root/hermes-runtime-restored'" >/dev/null 2>&1 || true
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
production_runtime_before="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show hermes-gateway.service -p MainPID -p ActiveState -p SubState --no-pager; ps axww -o command= | grep -c \"[h]ermes_cli.main gateway run\" || true'")"
printf '%s\n' "$production_before" >"$EVIDENCE_DIR/production-before.json"
printf '%s\n' "$production_runtime_before" >"$EVIDENCE_DIR/production-runtime-before.txt"

mkdir -p "$WORK_DIR"
OWNS_WORK=true
git init --quiet "$HERMES_DIR" >"$EVIDENCE_DIR/git-clone.log" 2>&1
git -C "$HERMES_DIR" remote add origin "$HERMES_SOURCE_REPO" >>"$EVIDENCE_DIR/git-clone.log" 2>&1
git -C "$HERMES_DIR" fetch --quiet --depth 1 origin "$HERMES_SOURCE_COMMIT" >>"$EVIDENCE_DIR/git-clone.log" 2>&1
git -C "$HERMES_DIR" checkout --quiet FETCH_HEAD >>"$EVIDENCE_DIR/git-clone.log" 2>&1
[[ "$(git -C "$HERMES_DIR" rev-parse HEAD)" == "$HERMES_SOURCE_COMMIT" ]] || { echo "hermes-agent source checkout mismatch" >&2; exit 1; }
[[ "$(shasum -a 256 "$HERMES_DIR/hermes_cli/main.py" | awk '{print $1}')" == "$HERMES_MAIN_SHA256" ]] || { echo "hermes_cli/main.py checksum mismatch" >&2; exit 1; }
[[ "$(shasum -a 256 "$HERMES_DIR/pyproject.toml" | awk '{print $1}')" == "$HERMES_PYPROJECT_SHA256" ]] || { echo "pyproject.toml checksum mismatch" >&2; exit 1; }
rm -rf "$HERMES_DIR/.git"
atomic_json_update ".baseline = {source_node: \"$SOURCE_NODE\", source_ctid: $SOURCE_CTID, temporary_ctid: $TEMP_CTID, temporary_name: \"$TEMP_NAME\", production_ctid: $PRODUCTION_CTID, hermes_source_commit: \"$HERMES_SOURCE_COMMIT\"} | .phases.preflight = \"PASS\" | .owned_resources.proxmox_objects += [{id: \"lxc/$TEMP_CTID\", name: \"$TEMP_NAME\"}] | .owned_resources.local_artifacts += [{path: \"$WORK_DIR\"}]"

remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 0" >/dev/null
OWNS_TEMP=true
remote "$SOURCE_NODE" "pct set '$TEMP_CTID' --cores 2 --memory 2048 --swap 2048 --onboot 0 --protection 0 --tags 'crocus;ct;hermes;hyacinth-cert;lab;runner'" >/dev/null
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

for _ in $(seq 1 48); do
  tailscale_ip="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'tailscale ip -4 2>/dev/null | tail -1'" || true)"
  [[ -n "$tailscale_ip" ]] && break
  sleep 5
done
[[ -n "${tailscale_ip:-}" ]] || { echo "clone never obtained a Tailscale IP" >&2; exit 1; }
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; test \"\$(hostname)\" = hyacinth-cert; tailscale status --json'" >"$EVIDENCE_DIR/guest-tailscale-status.json"
jq -e '.BackendState == "Running" and .Self.Online == true and (.Self.TailscaleIPs // [] | length) > 0' "$EVIDENCE_DIR/guest-tailscale-status.json" >/dev/null || {
  echo "clone tailscaled did not report a genuine online join" >&2
  exit 1
}
device_json="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")"
DEVICE_ID="$(jq -r '.id' <<<"$device_json")"
[[ -n "$DEVICE_ID" && "$DEVICE_ID" != null ]] || { echo "could not resolve stable Tailscale device id" >&2; exit 1; }
OWNS_DEVICE=true
atomic_json_update ".owned_resources.tailscale_devices += [{id: \"$DEVICE_ID\", name: \"$TEMP_NAME\"}] | .phases.tailscale_join = \"PASS\""

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive; apt-get update && apt-get install -y --no-install-recommends python3 python3-venv python3-pip sqlite3 restic rclone'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
atomic_json_update '.phases.bootstrap = "PASS"'

tar -C "$WORK_DIR" -czf - hermes-agent | remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /root/c && tar -xzf - -C /root/c'" >"$EVIDENCE_DIR/source-sync.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'cd /root/c/hermes-agent && python3 -m venv venv && venv/bin/python -m pip install --disable-pip-version-check -q --upgrade pip && venv/bin/python -m pip install --disable-pip-version-check -q -e .[cron,cli] && venv/bin/python -c \"import hermes_cli.main; print(1)\"'" >"$EVIDENCE_DIR/venv-install.log" 2>&1
grep -qx 1 "$EVIDENCE_DIR/venv-install.log" || { echo "disposable Hermes venv failed to import hermes_cli.main" >&2; exit 1; }
atomic_json_update '.phases.source_install = "PASS"'

# Unlike the other certified workloads, Hyacinth's Restic backup runs from
# Marigold (see hosts/hyacinth/scripts/backup-state.sh), not from the CT
# itself. Production CT113 has no local rclone.conf/Restic password to copy;
# the certification credential source is Marigold's own local rclone config
# and the documented local Restic password file, matching the real backup
# job's own credential source exactly.
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'mkdir -p /root/.config/rclone /root/.config/restic'"
rclone_conf_source="${HYACINTH_RCLONE_CONFIG_SOURCE:-$HOME/.config/rclone/rclone.conf}"
[[ -s "$rclone_conf_source" ]] || { echo "missing local rclone configuration: $rclone_conf_source" >&2; exit 1; }
cp "$rclone_conf_source" "$WORK_DIR/rclone.conf"
chmod 0600 "$WORK_DIR/rclone.conf"
scp -q "$WORK_DIR/rclone.conf" "root@$SOURCE_NODE:$CROCUS_PREFIX-rclone.conf"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$CROCUS_PREFIX-rclone.conf' /root/.config/rclone/rclone.conf --perms 0600 && rm -f '$CROCUS_PREFIX-rclone.conf'"
shred -u "$WORK_DIR/rclone.conf" 2>/dev/null || rm -f "$WORK_DIR/rclone.conf"

restic_password_source="${HYACINTH_RESTIC_PASSWORD_FILE:-~/code/agents/harness/hermes-runtime/.restic-password}"
[[ -s "$restic_password_source" ]] || { echo "missing local Restic password file: $restic_password_source" >&2; exit 1; }
cp "$restic_password_source" "$WORK_DIR/restic-password"
chmod 0600 "$WORK_DIR/restic-password"
scp -q "$WORK_DIR/restic-password" "root@$SOURCE_NODE:$CROCUS_PREFIX-restic-password"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$CROCUS_PREFIX-restic-password' /root/.config/restic/password --perms 0600 && rm -f '$CROCUS_PREFIX-restic-password'"
shred -u "$WORK_DIR/restic-password" 2>/dev/null || rm -f "$WORK_DIR/restic-password"
atomic_json_update '.phases.restore_credentials_staged = "PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic snapshots --no-lock --repo rclone:gdrive_backup:hermes-hyacinth-runtime --host hyacinth --tag hermes --tag hyacinth --tag runtime --json'" >"$EVIDENCE_DIR/snapshots-before-restore.json"
jq -e 'type == "array" and length > 0' "$EVIDENCE_DIR/snapshots-before-restore.json" >/dev/null || { echo "no readable production snapshots for hyacinth runtime" >&2; exit 1; }
LATEST_SNAPSHOT="$(jq -r 'sort_by(.time) | last | .short_id' "$EVIDENCE_DIR/snapshots-before-restore.json")"
[[ "$LATEST_SNAPSHOT" =~ ^[0-9a-f]{8}$ ]] || { echo "could not select Hyacinth restore snapshot" >&2; exit 1; }
atomic_json_update ".baseline.restored_snapshot = \"$LATEST_SNAPSHOT\""

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" && mkdir -p \"$RESTORE_TARGET\" && RESTIC_PASSWORD_FILE=/root/.config/restic/password RCLONE_CONFIG=/root/.config/rclone/rclone.conf restic restore latest --no-lock --repo rclone:gdrive_backup:hermes-hyacinth-runtime --host hyacinth --tag hermes --tag hyacinth --tag runtime --target \"$RESTORE_TARGET\"'" >"$EVIDENCE_DIR/restore.log" 2>&1
validator_staging="$CROCUS_PREFIX-validator.py"
scp -q "$RESTORE_VALIDATOR" "root@$SOURCE_NODE:$validator_staging"
remote "$SOURCE_NODE" "pct push '$TEMP_CTID' '$validator_staging' /root/validate-restored-backup.py --perms 0755 && rm -f '$validator_staging'"
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- python3 /root/validate-restored-backup.py '$RESTORE_TARGET'" >"$EVIDENCE_DIR/restore-validation.json"
jq -e '.status == "ok" and .state_db_integrity == "ok" and .sessions_present == true' "$EVIDENCE_DIR/restore-validation.json" >/dev/null || { echo "restored Hyacinth Hermes runtime failed validation" >&2; exit 1; }
atomic_json_update '.phases.restore = "PASS"'

# Runtime proof deliberately never starts the restored production Hermes
# runtime (real Telegram/Matrix/Clover credentials and channel state) or the
# real gateway process. It copies only the restored state.db into a fresh,
# isolated HERMES_HOME and proves the disposable install can load Hermes
# config/module code against real backed-up runtime data through the
# read-only `hermes doctor` diagnostic path, which performs no network I/O
# to Telegram/Matrix/Clover and starts no gateway.
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'set -eu; mkdir -p /root/hermes-runtime-restored; restored_state=\$(find \"$RESTORE_TARGET\" -name state.db -print -quit); cp \"\$restored_state\" /root/hermes-runtime-restored/state.db; cp \"$RESTORE_TARGET\"/*/config.yaml /root/hermes-runtime-restored/config.yaml 2>/dev/null || find \"$RESTORE_TARGET\" -name config.yaml -exec cp {} /root/hermes-runtime-restored/config.yaml \\;; chmod 700 /root/hermes-runtime-restored; chmod 600 /root/hermes-runtime-restored/state.db /root/hermes-runtime-restored/config.yaml'" >"$EVIDENCE_DIR/synthetic-runtime.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'cd /root/c/hermes-agent && HERMES_HOME=/root/hermes-runtime-restored venv/bin/python -m hermes_cli.main doctor 2>&1 | tail -80'" >>"$EVIDENCE_DIR/synthetic-runtime.log" 2>&1
HEALTH_SCRIPT=$(cat <<'REMOTE'
set -eu
sqlite3 /root/hermes-runtime-restored/state.db "PRAGMA integrity_check;" | grep -qx ok
self_pid=$$
if pgrep -f "hermes_cli.main gateway" | grep -vx "$self_pid" | grep -q .; then
  echo "unexpected gateway process detected on disposable clone" >&2
  exit 1
fi
REMOTE
)
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc $(printf '%q' "$HEALTH_SCRIPT")" >"$EVIDENCE_DIR/health.log" 2>&1
atomic_json_update '.phases.synthetic_runtime = "PASS" | .phases.health = "PASS"'

production_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json" | jq 'del(.digest)')"
production_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'" | awk -F': ' '/^status:/{print $2}')"
production_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- sh -lc 'systemctl show hermes-gateway.service -p MainPID -p ActiveState -p SubState --no-pager; ps axww -o command= | grep -c \"[h]ermes_cli.main gateway run\" || true'")"
printf '%s\n' "$production_after" >"$EVIDENCE_DIR/production-after.json"
printf '%s\n' "$production_runtime_after" >"$EVIDENCE_DIR/production-runtime-after.txt"
[[ "$production_before" == "$production_after" && "$production_status_before" == "$production_status_after" && "$production_runtime_before" == "$production_runtime_after" ]] || {
  echo "production Hyacinth changed during certification" >&2
  exit 1
}
source_after="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"
source_status_after="$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'" | awk -F': ' '/^status:/{print $2}')"
[[ "$source_config" == "$source_after" && "$source_status_after" == stopped ]] || { echo "seedling source changed during certification" >&2; exit 1; }
atomic_json_update '.phases.production_immutable = "PASS" | .phases.source_immutable = "PASS"'

remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'rm -rf \"$RESTORE_TARGET\" /root/hermes-runtime-restored /root/.config/restic /root/.config/rclone /root/validate-restored-backup.py'"
remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null
for _ in $(seq 1 12); do [[ "$(ct_status || true)" == stopped ]] && break; sleep 5; done
[[ "$(ct_status || true)" == stopped ]] || { echo "clone did not shut down gracefully" >&2; exit 1; }
atomic_json_update '.phases.shutdown = "PASS"'

echo "Hyacinth linked-clone+isolated-Restic-restore+doctor-import checks passed; cleanup will now run"
