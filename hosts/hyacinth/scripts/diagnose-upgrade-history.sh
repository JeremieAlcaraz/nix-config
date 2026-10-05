#!/usr/bin/env bash
# Count-only diagnostic, using the already prepared release. No rebuild/deployment.
set -euo pipefail
set +x
umask 077
export COPYFILE_DISABLE=1
if [[ "$#" == 1 && "$1" == --policy ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- /root/c/hermes-agent/venv/bin/python -c 'import json,yaml; from pathlib import Path; config=yaml.safe_load(Path(\"/root/.local/state/hermes-runtime/config.yaml\").read_text()) or {}; s=config.get(\"sessions\") or {}; keys=(\"auto_prune\",\"retention_days\",\"auto_archive\",\"vacuum_after_prune\",\"min_interval_hours\"); print(json.dumps({\"live_explicit_session_policy\":{key:s.get(key,\"not_explicit\") for key in keys}}))'"
  exit
fi
KEEP=0
if [[ "$#" == 1 && "$1" == --keep-history ]]; then KEEP=1; fi
[[ "$#" == 1 && ( "$1" == --run || "$1" == --keep-history ) ]] || { echo 'Usage: diagnose-upgrade-history.sh --run|--keep-history|--policy'; exit 2; }
STAGE="$(mktemp -d)"
ROOT=''
cleanup() {
  rm -rf "$STAGE"
  if [[ "$ROOT" =~ ^/var/tmp/hermes-upgrade-rehearsal\.[[:alnum:]]{6}$ ]]; then
    ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- rm -rf -- '$ROOT'"
  fi
}
trap cleanup EXIT
cp hosts/hyacinth/scripts/rehearse-gateway-lifecycle.py "$STAGE/"
cat > "$STAGE/job.sh" <<'JOB'
#!/usr/bin/env bash
set -euo pipefail
set +x
umask 077
ROOT="$1"
KEEP="$2"
RELEASE=/root/c/hermes-agent.releases/83eef741bd07d5d39d5d5ecb4b9bba022c9544fb
[[ -f "$RELEASE/.infra-prepared.json" ]] || exit 1
BEFORE="$(systemctl show hermes-gateway.service -p MainPID -p ActiveState)"
# Parent restore process alone gets backup credentials; candidate gets a clean env.
# shellcheck disable=SC1091
source /etc/hyacinth/hermes-runtime-restic-backup.env
[[ "$RESTIC_REPOSITORY" == 'rclone:gdrive_crocus:hyacinth-hermes-runtime' ]] || exit 1
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
restic restore 078448ae5e3a83b479aaa6ad86ba1ff573538b363b8f19c94669cad2be44f0ba \
  --host hyacinth --tag hyacinth --tag hermes-gateway --target "$ROOT/restored"
DB_ROOT="$(find "$ROOT/restored" -type d -path '*/var/lib/hyacinth-backup/hermes-runtime' -print -quit)"
[[ -n "$DB_ROOT" ]] || exit 1
mkdir "$ROOT/databases" "$ROOT/observer-home"
for name in state.db kanban.db verification_evidence.db response_store.db; do
  cp "$DB_ROOT/$name" "$ROOT/databases/$name"
done
rm -rf "$ROOT/restored"
OPTIONS=()
if [[ "$KEEP" == 1 ]]; then OPTIONS=(--keep-history); fi
env -i PATH="$RELEASE/venv/bin:/usr/bin:/bin" HOME="$ROOT/observer-home" \
  "$RELEASE/venv/bin/python" "$ROOT/rehearse-gateway-lifecycle.py" \
  --source "$RELEASE" --python "$RELEASE/venv/bin/python" --home "$ROOT/fixture-new" \
  --database-snapshot "$ROOT/databases" --diagnose-history "${OPTIONS[@]}"
[[ "$(systemctl show hermes-gateway.service -p MainPID -p ActiveState)" == "$BEFORE" ]] || exit 1
echo 'Diagnostic completed; production service/PID unchanged.'
JOB
ROOT="$(ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 113 -- mktemp -d /var/tmp/hermes-upgrade-rehearsal.XXXXXX')"
[[ "$ROOT" =~ ^/var/tmp/hermes-upgrade-rehearsal\.[[:alnum:]]{6}$ ]] || exit 1
tar --no-xattrs -C "$STAGE" -cf - . | ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- tar -xf - -C '$ROOT'"
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 113 -- systemd-run --wait --pipe --collect --unit=hermes-history-diagnostic-842-$$ -p MemoryMax=512M -p CPUQuota=50% -p RuntimeMaxSec=180 -p TimeoutStopSec=20 bash '$ROOT/job.sh' '$ROOT' '$KEEP'"
