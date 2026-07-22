#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRM="${DANDELION_STAGE_APPLY_CONFIRM:-}"

case "$MODE" in dry-run|apply) ;; *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;; esac

cat <<'EOF'
Dandelion staging convergence plan
  build:       nixosConfigurations.dandelion-stage on Magnolia
  target:      dandelion-stage CT134
  services:    native PostgreSQL + Gitea
  safety:      Actions, mail, cron and mirrors disabled
  forbidden:   canonical hostname dandelion and svc:gitea publication
  data:        no production restore in this apply step
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no build, SSH, service, Tailscale, secret or data mutation was performed."
  exit 0
fi

[[ "$CONFIRM" == "dandelion-stage:134" ]] || { echo "set DANDELION_STAGE_APPLY_CONFIRM=dandelion-stage:134" >&2; exit 1; }
ssh -o BatchMode=yes dandelion-stage 'set -e; test "$(hostname -s)" = dandelion-stage; test -f /etc/dandelion-stage/SAFETY; test ! -e /var/lib/tailscale/tailscaled.state.cutover'

ssh -o BatchMode=yes magnolia "bash -lc 'set -euo pipefail; cd /etc/nixos; sudo git fetch origin; sudo git reset --hard origin/main; nix build .#nixosConfigurations.dandelion-stage.config.system.build.toplevel'"
ssh -o BatchMode=yes dandelion-stage "bash -lc 'set -euo pipefail; cd /etc/nixos; sudo git fetch origin; sudo git reset --hard origin/main; sudo nixos-rebuild switch --flake .#dandelion-stage'"

ssh -o BatchMode=yes dandelion-stage 'set -euo pipefail
  test "$(hostname -s)" = dandelion-stage
  test -f /etc/dandelion-stage/SAFETY
  grep -Fxq canonical_identity_forbidden=dandelion /etc/dandelion-stage/SAFETY
  systemctl is-active --quiet postgresql.service
  systemctl is-active --quiet gitea.service
  ! systemctl list-unit-files | grep -q tailscale-serve-gitea
  ! tailscale serve status --json 2>/dev/null | jq -e '\''.. | strings | select(. == "svc:gitea")'\'' >/dev/null
'

printf 'Dandelion staging NixOS convergence complete\n'
