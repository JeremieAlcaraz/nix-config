#!/usr/bin/env bash
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
MODE="${1:-dry-run}"

case "$MODE" in
  dry-run)
    echo "Would install /usr/local/sbin/acacia-power and acacia-autostop.{service,timer} on root@crocus."
    echo "DRY RUN: no SSH connection or change was made."
    exit 0 ;;
  apply) ;;
  *) echo "Usage: $0 [dry-run|apply]" >&2; exit 2 ;;
esac

install_remote() {
  # shellcheck disable=SC2029 # Client-side expansion is intentional.
  ssh crocus "install -m '$3' /dev/stdin '$2'" <"$1"
}

install_remote "$DIR/scripts/acacia-power.py" /usr/local/sbin/acacia-power 0755
install_remote "$DIR/systemd/acacia-autostop.service" /etc/systemd/system/acacia-autostop.service 0644
install_remote "$DIR/systemd/acacia-autostop.timer" /etc/systemd/system/acacia-autostop.timer 0644
ssh crocus 'set -e; systemctl daemon-reload; systemctl enable --now acacia-autostop.timer; systemctl start acacia-autostop.service; systemctl is-active acacia-autostop.timer; acacia-power status' </dev/null
