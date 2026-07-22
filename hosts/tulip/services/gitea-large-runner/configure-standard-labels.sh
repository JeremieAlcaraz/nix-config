#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-check}"
ROOT="${RUNNER_ROOT:-/root/runners/gitea-large-runner}"
ENV_FILE="$ROOT/runner.env"
RUNNER_FILE="$ROOT/data/.runner"
DESIRED_LABELS="large-runner:host,ubuntu-latest:host,standard-runner-canary:host"
SYSTEMCTL_BIN="${SYSTEMCTL_BIN:-systemctl}"
JQ_BIN="${JQ_BIN:-jq}"
FLOCK_BIN="${FLOCK_BIN:-flock}"

case "$MODE" in
  check|apply) ;;
  *) echo "Usage: configure-standard-labels.sh [check|apply]" >&2; exit 2 ;;
esac

check_labels() {
  grep -Fxq "GITEA_RUNNER_LABELS=$DESIRED_LABELS" "$ENV_FILE"
  # shellcheck disable=SC2016
  "$JQ_BIN" -e --argjson expected '["large-runner:host","ubuntu-latest:host","standard-runner-canary:host"]' \
    '.labels == $expected' "$RUNNER_FILE" >/dev/null
}

[[ -s "$ENV_FILE" ]] || { echo "missing runtime env: $ENV_FILE" >&2; exit 1; }
[[ -s "$RUNNER_FILE" ]] || { echo "missing runner registration: $RUNNER_FILE" >&2; exit 1; }

if [[ "$MODE" == "check" ]]; then
  check_labels
  "$SYSTEMCTL_BIN" is-active --quiet gitea-large-runner.service
  echo "Tulip runner labels and service are valid"
  exit 0
fi

exec 9>"$ROOT/.labels.lock"
"$FLOCK_BIN" -x 9

install -d -m 0700 "$ROOT/backup"
backup_dir="$(mktemp -d "$ROOT/backup/issue-626-$(date -u +%Y%m%dT%H%M%SZ).XXXXXX")"
chmod 0700 "$backup_dir"
cp -a "$ENV_FILE" "$backup_dir/runner.env"
cp -a "$RUNNER_FILE" "$backup_dir/.runner"

rollback() {
  local rc=$?
  trap - ERR
  echo "label convergence failed; restoring previous registration" >&2
  install -m 0400 "$backup_dir/runner.env" "$ENV_FILE"
  install -m 0600 "$backup_dir/.runner" "$RUNNER_FILE"
  "$SYSTEMCTL_BIN" restart gitea-large-runner.service || true
  exit "$rc"
}
trap rollback ERR

env_tmp="$(mktemp "$ROOT/.runner.env.XXXXXX")"
runner_tmp="$(mktemp "$ROOT/data/.runner.XXXXXX")"
trap 'rm -f "$env_tmp" "$runner_tmp"' EXIT

awk -v labels="$DESIRED_LABELS" '
  BEGIN { replaced = 0 }
  /^GITEA_RUNNER_LABELS=/ { print "GITEA_RUNNER_LABELS=" labels; replaced = 1; next }
  { print }
  END { if (!replaced) print "GITEA_RUNNER_LABELS=" labels }
' "$ENV_FILE" >"$env_tmp"

# shellcheck disable=SC2016
"$JQ_BIN" --argjson labels '["large-runner:host","ubuntu-latest:host","standard-runner-canary:host"]' \
  '.labels = $labels' "$RUNNER_FILE" >"$runner_tmp"

install -m 0400 "$env_tmp" "$ENV_FILE"
install -m 0600 "$runner_tmp" "$RUNNER_FILE"
"$SYSTEMCTL_BIN" restart gitea-large-runner.service

for _ in $(seq 1 30); do
  if "$SYSTEMCTL_BIN" is-active --quiet gitea-large-runner.service; then
    check_labels
    trap - ERR
    echo "Tulip runner now advertises large-runner, ubuntu-latest and standard-runner-canary"
    echo "Rollback files retained at: $backup_dir"
    exit 0
  fi
  sleep 1
done

false
