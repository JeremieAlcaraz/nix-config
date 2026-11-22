#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
UNIT="$ROOT/hosts/anemone/services/pi-telegram-channel/pi-telegram-channel.service"
CHECK="$ROOT/hosts/anemone/services/pi-telegram-channel/check.sh"
HOST_CHECK="$ROOT/hosts/anemone/scripts/check.sh"
COLLECTOR="$ROOT/hosts/daisy/scripts/anemone-health-metrics.sh"
DEPLOY="$ROOT/hosts/daisy/scripts/deploy-anemone-health-metrics.sh"
KERNEL_STAGE="$ROOT/hosts/daisy/scripts/stage-anemone-oom-kernel.sh"
KERNEL_CHECK="$ROOT/hosts/daisy/scripts/check-anemone-oom-kernel.sh"
KERNEL_CONFIG="$ROOT/hosts/daisy/config/anemone-oom-kernel.conf"
ALERTS="$ROOT/hosts/myosotis/configuration.nix"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin" "$TMP/textfile"

assert_contains() {
  local file="$1" expected="$2"
  grep -Fq -- "$expected" "$file" || { echo "missing '$expected' in $file" >&2; exit 1; }
}

# A persistent failure cannot cause a tight LoadCredential mount loop,
# but spaced automatic retries must not exhaust the finite burst guard.
for expected in \
  'Restart=on-failure' \
  'StartLimitIntervalSec=20min' \
  'StartLimitBurst=5' \
  'RestartSec=5min' \
  'LoadCredential=telegram-token:/etc/pi-telegram-channel/telegram-token'; do
  grep -Fxq -- "$expected" "$UNIT" || { echo "missing '$expected' in $UNIT" >&2; exit 1; }
done
if grep -Eq '^(RestartSteps|RestartMaxDelaySec)=' "$UNIT"; then
  echo 'expected constant automatic restart spacing' >&2
  exit 1
fi
interval="$(awk -F= '$1=="StartLimitIntervalSec" {sub(/min$/, "", $2); print $2}' "$UNIT")"
burst="$(awk -F= '$1=="StartLimitBurst" {print $2}' "$UNIT")"
wait="$(awk -F= '$1=="RestartSec" {sub(/min$/, "", $2); print $2}' "$UNIT")"
(( wait * burst > interval )) || { echo 'automatic retries can exhaust the burst guard' >&2; exit 1; }
assert_contains "$CHECK" 'pid1_rss_kib < 262144'
assert_contains "$HOST_CHECK" 'services/pi-telegram-channel/check.sh'

cat >"$TMP/bin/pct" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  status)
    [[ "${PCT_STATE:-running}" == running ]] && echo 'status: running' || echo 'status: stopped'
    ;;
  exec)
    cat >/dev/null
    if [[ "${PCT_SNAPSHOT:-active}" == inactive ]]; then
      printf '11264\t0\t5\t0\t0\n'
    else
      printf '11264\t1\t4\t180748288\t253452288\n'
    fi
    ;;
  *) exit 2 ;;
esac
EOF
cat >"$TMP/bin/timeout" <<'EOF'
#!/usr/bin/env bash
shift
exec "$@"
EOF
cat >"$TMP/bin/date" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  -Is) echo '2026-09-24T12:00:00+00:00' ;;
  +%s) echo 1790251200 ;;
  *) exec /bin/date "$@" ;;
esac
EOF
chmod +x "$TMP/bin/pct" "$TMP/bin/timeout" "$TMP/bin/date"

PATH="$TMP/bin:$PATH" \
  TEXTFILE_DIR="$TMP/textfile" \
  METRICS_FILE="$TMP/textfile/anemone_health.prom" \
  LOG_FILE="$TMP/collector.log" \
  "$COLLECTOR"
PROM="$TMP/textfile/anemone_health.prom"
assert_contains "$PROM" 'anemone_systemd_pid1_resident_bytes{ctid="132",guest="anemone"} 11534336'
assert_contains "$PROM" 'anemone_pi_telegram_active{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 1'
assert_contains "$PROM" 'anemone_pi_telegram_restarts_total{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 4'
assert_contains "$PROM" 'anemone_health_check_success{ctid="132",guest="anemone"} 1'
if grep -q 'telegram-token\|MIMIFIT_.*PASSWORD' "$PROM"; then
  echo 'secret-bearing names leaked into Anemone metrics' >&2
  exit 1
fi

PCT_SNAPSHOT=inactive PATH="$TMP/bin:$PATH" \
  TEXTFILE_DIR="$TMP/textfile" \
  METRICS_FILE="$PROM" \
  LOG_FILE="$TMP/collector.log" \
  "$COLLECTOR"
assert_contains "$PROM" 'anemone_pi_telegram_active{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 0'
assert_contains "$PROM" 'anemone_pi_telegram_restarts_total{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 5'
assert_contains "$PROM" 'anemone_pi_telegram_memory_bytes{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 0'
assert_contains "$PROM" 'anemone_health_check_success{ctid="132",guest="anemone"} 1'

PCT_STATE=stopped PATH="$TMP/bin:$PATH" \
  TEXTFILE_DIR="$TMP/textfile" \
  METRICS_FILE="$PROM" \
  LOG_FILE="$TMP/collector.log" \
  "$COLLECTOR"
assert_contains "$PROM" 'anemone_pi_telegram_restarts_total{ctid="132",guest="anemone",service="pi-telegram-channel.service"} 5'
assert_contains "$PROM" 'anemone_health_check_success{ctid="132",guest="anemone"} 0'

# Mutation entry points must remain dry-run by default and refuse weak confirmations.
cat >"$TMP/bin/ssh" <<'EOF'
#!/usr/bin/env bash
echo 'ssh must not run in a dry-run or rejected apply' >&2
exit 99
EOF
chmod +x "$TMP/bin/ssh"
deploy_plan="$(PATH="$TMP/bin:$PATH" "$DEPLOY" dry-run)"
grep -Fq 'DRY RUN: no SSH connection' <<<"$deploy_plan"
if PATH="$TMP/bin:$PATH" "$DEPLOY" apply wrong >/dev/null 2>&1; then
  echo 'metrics deploy accepted an invalid confirmation' >&2
  exit 1
fi
kernel_plan="$(PATH="$TMP/bin:$PATH" "$KERNEL_STAGE" dry-run)"
grep -Fq 'reboot:            never performed by this command' <<<"$kernel_plan"
grep -Fq 'DRY RUN: no SSH connection' <<<"$kernel_plan"
if PATH="$TMP/bin:$PATH" "$KERNEL_STAGE" apply wrong >/dev/null 2>&1; then
  echo 'kernel stage accepted an invalid confirmation' >&2
  exit 1
fi

assert_contains "$KERNEL_CONFIG" 'TARGET_KERNEL_RELEASE=7.0.14-19-pve'
assert_contains "$KERNEL_CONFIG" 'TARGET_KERNEL_PACKAGE=proxmox-kernel-7.0.14-19-pve-signed'
assert_contains "$KERNEL_CONFIG" 'UPSTREAM_FIX_COMMIT=4a403d7aa9074f527f064ef0806aaab38d14b07c'

for uid in anemone-systemd-pid1-memory-high anemone-pi-telegram-restart-storm anemone-health-unavailable anemone-pi-telegram-unavailable; do
  assert_contains "$ALERTS" "uid = \"$uid\";"
done
assert_contains "$ALERTS" 'params = [ 268435456 ]'
assert_contains "$ALERTS" 'increase(anemone_pi_telegram_restarts_total{host="daisy",guest="anemone"}[30m])'
assert_contains "$ALERTS" 'title = "Anemone health collector unavailable";'
assert_contains "$ALERTS" 'title = "Anemone Telegram unavailable";'
assert_contains "$ALERTS" '1 - anemone_pi_telegram_active{host="daisy",guest="anemone"}'
assert_contains "$ROOT/justfile" 'daisy-anemone-health-metrics mode='
assert_contains "$ROOT/justfile" 'daisy-anemone-oom-kernel mode='

bash -n "$COLLECTOR" "$DEPLOY" "$KERNEL_STAGE" "$KERNEL_CHECK" "$CHECK" "$HOST_CHECK"
echo 'Anemone OOM guardrail tests: OK'
