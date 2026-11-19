#!/usr/bin/env bash
# #842: a bounded temporary Linux job, NOT a deployment or a second gateway.
set -euo pipefail
export COPYFILE_DISABLE=1
umask 077
FOCUSED=0
if [[ "$#" -eq 4 && "$4" == --focused ]]; then FOCUSED=1; fi
if [[ ( "$#" -ne 3 && "$FOCUSED" -ne 1 ) || "$1" != --run || ! "$2" =~ ^[0-9a-f]{40}$ || ! "$3" =~ ^[0-9a-f]{64}$ ]]; then
  echo 'Usage: bash hosts/hyacinth/scripts/rehearse-upgrade-linux.sh --run <candidate-sha> <snapshot-id>' >&2
  exit 2
fi
SHA="$2"
SNAPSHOT="$3"
SOURCE="${HYACINTH_REHEARSAL_SOURCE:-$HOME/.local/state/infra/hermes-upgrade-842/source}"
[[ "$(git -C "$SOURCE" rev-parse HEAD)" == "$SHA" ]] || { echo 'candidate SHA mismatch' >&2; exit 1; }
[[ -z "$(git -C "$SOURCE" status --porcelain)" ]] || { echo 'candidate must be clean' >&2; exit 1; }
STAGE="$(mktemp -d)"
REMOTE_ROOT=''
cleanup() {
  rm -rf "$STAGE"
  if [[ "$REMOTE_ROOT" =~ ^/var/tmp/hermes-upgrade-rehearsal\.[[:alnum:]]{6}$ ]]; then
    ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
      "pct exec 136 -- rm -rf -- '$REMOTE_ROOT'" || echo 'WARNING: remote rehearsal cleanup failed' >&2
  fi
}
trap cleanup EXIT
mkdir "$STAGE/source" "$STAGE/ops"
git -C "$SOURCE" archive "$SHA" | tar -xf - -C "$STAGE/source"
cp hosts/hyacinth/scripts/rehearse-database-upgrade.py hosts/hyacinth/scripts/rehearse-gateway-lifecycle.py "$STAGE/ops/"
if [[ "$FOCUSED" -eq 1 ]]; then
  mkdir "$STAGE/old-source"
  git -C "$SOURCE" archive e88fb17f83341edf0cdec62d6d0419cf8eaea64f | tar -xf - -C "$STAGE/old-source"
fi
printf '%s\n' "$SHA" > "$STAGE/candidate-sha"
cat > "$STAGE/job.sh" <<'JOB'
#!/usr/bin/env bash
set -euo pipefail
umask 077
ROOT="$1"
SNAPSHOT="$2"
SHA="$3"
FOCUSED="$4"
[[ "$(<"$ROOT/candidate-sha")" == "$SHA" ]] || exit 1
mkdir "$ROOT/isolated-home"
# Restore stays private. Its config/credentials are NEVER loaded by test processes.
# shellcheck disable=SC1091
source /etc/hyacinth/hermes-runtime-restic-backup.env
[[ "$RESTIC_REPOSITORY" == 'rclone:gdrive_crocus:hyacinth-hermes-runtime' ]] || exit 2
export RESTIC_REPOSITORY RESTIC_PASSWORD_FILE RCLONE_CONFIG XDG_CACHE_HOME
restic restore "$SNAPSHOT" --host hyacinth --tag hyacinth --tag hermes-gateway --target "$ROOT/restored"
DB_ROOT="$(find "$ROOT/restored" -type d -path '*/var/lib/hyacinth-backup/hermes-runtime' -print -quit)"
[[ -n "$DB_ROOT" ]] || exit 1
# Only copied DBs enter the rehearsal. Remove restored credentials before running any candidate code.
mkdir "$ROOT/databases"
for name in state.db kanban.db verification_evidence.db response_store.db; do
  cp "$DB_ROOT/$name" "$ROOT/databases/$name"
done
rm -rf "$ROOT/restored"
# Isolated tool version: don't self-update the host's uv or its live virtualenv.
UV_BIN="$(command -v uv || true)"
if [[ -z "$UV_BIN" && -x /root/.local/bin/uv ]]; then UV_BIN=/root/.local/bin/uv; fi
[[ -n "$UV_BIN" ]] || { echo 'uv launcher unavailable; do not install host packages for this rehearsal' >&2; exit 1; }
# uv creates its own isolated env without Debian's optional ensurepip package.
UV_TOOL_DIR="$ROOT/uv-tools" "$UV_BIN" --cache-dir "$ROOT/uv-cache" tool run --from 'uv==0.12.23' \
  uv --cache-dir "$ROOT/uv-cache" sync --project "$ROOT/source" --frozen \
  --python /root/c/hermes-agent/venv/bin/python --extra dev --extra messaging --extra anthropic
"$ROOT/source/.venv/bin/python" "$ROOT/ops/rehearse-database-upgrade.py" \
  --snapshot-dir "$ROOT/databases" --source "$ROOT/source" --baseline-source /root/c/hermes-agent \
  --python "$ROOT/source/.venv/bin/python" --baseline-python /root/c/hermes-agent/venv/bin/python --all-stores
if [[ "$FOCUSED" -eq 1 ]]; then
  "$ROOT/source/.venv/bin/python" "$ROOT/ops/rehearse-gateway-lifecycle.py" \
    --source "$ROOT/source" --python "$ROOT/source/.venv/bin/python" --home "$ROOT/fixture-new" --database-snapshot "$ROOT/databases"
  "$ROOT/source/.venv/bin/python" "$ROOT/ops/rehearse-gateway-lifecycle.py" \
    --source "$ROOT/old-source" --python /root/c/hermes-agent/venv/bin/python --home "$ROOT/fixture-old" --database-snapshot "$ROOT/databases"
  cd "$ROOT/source"
  HOME="$ROOT/isolated-home" scripts/run_tests.sh -j 1 --file-timeout 45 \
    tests/gateway/test_plannotator_callbacks.py tests/gateway/test_plannotator_routes.py \
    tests/agent/test_clover_provider_contract.py
  systemctl show hermes-gateway.service -p MainPID -p ActiveState
  exit 0
fi
# Upstream's canonical runner clears credentials and redirects HERMES_HOME.
cd "$ROOT/source"
HOME="$ROOT/isolated-home" PYTHON_CPU_COUNT=2 scripts/run_tests.sh -j 1 --file-timeout 90 \
  tests/gateway/test_plannotator_callbacks.py tests/gateway/test_plannotator_confirmations.py \
  tests/gateway/test_plannotator_inbound.py tests/gateway/test_plannotator_routes.py \
  tests/test_skill_patch_review_tool.py tests/agent/test_background_skill_review_git.py \
  tests/agent/test_background_review_summary.py tests/agent/test_background_review_memory_scope.py \
  tests/gateway/test_multiplex_api_server_routing.py \
  tests/gateway/test_delivery_ledger.py tests/gateway/test_delivery_ledger_single_connection.py \
  tests/tools/test_approval_config_readonly.py tests/tools/test_single_query_approval_mode.py \
  tests/cron/test_continuity_silent_audits.py \
  tests/agent/test_clover_provider_contract.py tests/agent/test_auxiliary_named_custom_providers.py \
  tests/providers/test_named_custom_reasoning.py tests/gateway/test_runtime_provider_override_target_model.py
# Import the actual gateway entry point without starting it or reading production secrets.
env -i PATH="$ROOT/source/.venv/bin:/usr/bin:/bin" HOME="$ROOT/isolated-home" \
  HERMES_HOME="$ROOT/isolated-home/.hermes" \
  "$ROOT/source/.venv/bin/python" -c 'import hermes_cli.main; import importlib.metadata; print("gateway import OK; package=" + importlib.metadata.version("hermes-agent"))'
systemctl show hermes-gateway.service -p ActiveState -p MainPID -p ActiveEnterTimestamp
JOB
REMOTE_ROOT="$(ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 136 -- mktemp -d /var/tmp/hermes-upgrade-rehearsal.XXXXXX')"
[[ "$REMOTE_ROOT" =~ ^/var/tmp/hermes-upgrade-rehearsal\.[[:alnum:]]{6}$ ]] || { echo 'unexpected remote staging path' >&2; exit 1; }
tar --no-xattrs -C "$STAGE" -czf - . | ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 136 -- tar -xzf - -C '$REMOTE_ROOT'"
# CPU and memory limits prevent test parallelism from starving the production bot.
LIMIT=600
if [[ "$FOCUSED" -eq 1 ]]; then LIMIT=180; fi
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 136 -- systemd-run --wait --pipe --collect --unit=hermes-upgrade-rehearsal-842-$$ -p MemoryMax=512M -p CPUQuota=50% -p RuntimeMaxSec=$LIMIT env PYTHON_CPU_COUNT=2 bash '$REMOTE_ROOT/job.sh' '$REMOTE_ROOT' '$SNAPSHOT' '$SHA' '$FOCUSED'"
echo 'Linux rehearsal passed; temporary directory cleanup runs on exit. Production gateway untouched.'
