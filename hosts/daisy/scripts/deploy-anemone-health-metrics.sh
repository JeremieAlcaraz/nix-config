#!/usr/bin/env bash
set -euo pipefail

usage() {
  echo 'Usage: deploy-anemone-health-metrics.sh [dry-run|apply] [daisy]' >&2
}

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
case "$MODE" in dry-run|apply) ;; *) usage; exit 2 ;; esac
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TARGET="${DAISY_METRICS_SSH_TARGET:-root@daisy}"
COLLECTOR="$ROOT/hosts/daisy/scripts/anemone-health-metrics.sh"
SERVICE="$ROOT/hosts/daisy/systemd/daisy-anemone-health-metrics.service"
TIMER="$ROOT/hosts/daisy/systemd/daisy-anemone-health-metrics.timer"
NODE_DEFAULT="$ROOT/hosts/daisy/config/prometheus-node-exporter.default"

for file in "$COLLECTOR" "$SERVICE" "$TIMER" "$NODE_DEFAULT"; do
  [[ -s "$file" ]] || { echo "missing deployment input: $file" >&2; exit 1; }
done

cat <<EOF
Daisy Anemone health metrics deployment plan
  target:    $TARGET
  collector: $COLLECTOR
  service:   daisy-anemone-health-metrics.service
  timer:     daisy-anemone-health-metrics.timer
  mutation:  install collector files, reload systemd, run one collection
EOF

if [[ "$MODE" == dry-run ]]; then
  echo 'DRY RUN: no SSH connection or runtime mutation was performed.'
  exit 0
fi
[[ "$CONFIRMATION" == daisy ]] || { echo 'apply requires exact confirmation: deploy-anemone-health-metrics.sh apply daisy' >&2; exit 2; }

install_remote() {
  local source="$1" destination="$2" mode="$3"
  ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" \
    "set -euo pipefail; install -d -m 0755 '$(dirname "$destination")'; tmp=\$(mktemp '${destination}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; chmod '$mode' \"\$tmp\"; mv -f \"\$tmp\" '$destination'; trap - EXIT" \
    <"$source"
}

install_remote "$COLLECTOR" /usr/local/sbin/daisy-anemone-health-metrics 0755
install_remote "$SERVICE" /etc/systemd/system/daisy-anemone-health-metrics.service 0644
install_remote "$TIMER" /etc/systemd/system/daisy-anemone-health-metrics.timer 0644
install_remote "$NODE_DEFAULT" /etc/default/prometheus-node-exporter 0644

ssh -o BatchMode=yes -o ConnectTimeout=10 "$TARGET" 'set -euo pipefail
install -d -m 0755 /var/lib/prometheus/node-exporter
chown prometheus:prometheus /var/lib/prometheus/node-exporter
systemctl daemon-reload
systemctl restart prometheus-node-exporter
systemctl enable --now daisy-anemone-health-metrics.timer
systemctl start daisy-anemone-health-metrics.service
test "$(systemctl show daisy-anemone-health-metrics.service -p Result --value)" = success
metrics=/var/lib/prometheus/node-exporter/anemone_health.prom
test -s "$metrics"
grep -q "^anemone_systemd_pid1_resident_bytes" "$metrics"
grep -q "^anemone_pi_telegram_restarts_total" "$metrics"
grep -q "^anemone_health_check_success" "$metrics"
systemctl status daisy-anemone-health-metrics.timer --no-pager
'

echo 'Daisy Anemone health metrics collector deployed and validated.'
