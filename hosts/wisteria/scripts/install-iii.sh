#!/usr/bin/env bash
# Install iii engine + worker pi on wisteria.
# Called from scripts/apply.sh after provision.sh creates the CT and
# hosts/daisy/scripts/app-apply.sh syncs the service declaration.
# Runs everything remotely over Tailscale SSH; nothing installs on the caller's machine.
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: install-iii.sh [dry-run|apply]" >&2; exit 2 ;; esac

CT_HOST="host.tailnet.example"
HYPERVISOR="daisy"

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: would install iii engine + worker pi on ${CT_HOST}
  - chmod 666 /dev/kvm on ${HYPERVISOR} (unprivileged LXC subgid mapping cannot see the host 'kvm' group; see TASK-PIIII-003 / #695)
  - apt-get install jq curl (if missing)
  - curl -fsSL https://install.iii.dev/iii/main/install.sh | sh (as root, idempotent)
  - install /etc/systemd/system/iiiobservability.service, daemon-reload, enable, restart
  - iii --config config.yaml worker add pi (idempotent)
  - iii trigger engine::health::check (smoke test)
No SSH connection was opened and no remote mutation was performed.
EOF
  exit 0
fi

# The pi worker boots a KVM-backed microVM. /dev/kvm is bind-mounted into wisteria
# (see hosts/wisteria/runbook.md), but its host-side group ownership ('kvm') has no
# mapping inside the unprivileged container's subgid range, so it shows as
# nobody:nogroup there and even root cannot chgrp/chmod it from inside (operation
# not permitted — the kernel refuses id-mapped ops on an inode it can't map).
# World-readable/writable on the host side is the standard workaround for KVM
# passthrough into unprivileged LXC; only affects local /dev/kvm access on daisy.
tailscale ssh "root@${HYPERVISOR}" "chmod 666 /dev/kvm"

tailscale ssh "root@${CT_HOST}" 'bash -s' <<'REMOTE'
set -euo pipefail
log() { printf '[install-iii] %s\n' "$*"; }
APP_DIR=/opt/daisy-apps/iiiobservability

log "installing runtime packages (jq, curl)"
DEBIAN_FRONTEND=noninteractive apt-get update >/tmp/iii-apt-update.log 2>&1
DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends jq curl ca-certificates >/tmp/iii-apt-install.log 2>&1

if [[ ! -x /root/.local/bin/iii ]]; then
  log "installing iii engine"
  curl -fsSL https://install.iii.dev/iii/main/install.sh | sh
else
  log "iii already installed: $(/root/.local/bin/iii --version)"
fi
/root/.local/bin/iii --version

log "installing systemd unit"
install -d -m 0755 -o root -g root "${APP_DIR}/data" "${APP_DIR}/traces"
install -m 0644 -o root -g root "${APP_DIR}/iiiobservability.service" /etc/systemd/system/iiiobservability.service
if [[ ! -f "${APP_DIR}/.env" ]]; then
  install -m 0644 -o root -g root "${APP_DIR}/.env.template" "${APP_DIR}/.env"
fi
systemctl daemon-reload
systemctl enable iiiobservability.service >/dev/null
systemctl restart iiiobservability.service

log "waiting for engine to accept connections"
deadline=$((SECONDS + 30))
until /root/.local/bin/iii --config "${APP_DIR}/config.yaml" trigger engine::health::check --json '{}' >/dev/null 2>&1; do
  (( SECONDS < deadline )) || { echo "timed out waiting for iii engine" >&2; exit 1; }
  sleep 2
done

log "registering worker pi (idempotent)"
/root/.local/bin/iii --config "${APP_DIR}/config.yaml" worker add pi

log "smoke test: engine::health::check"
/root/.local/bin/iii --config "${APP_DIR}/config.yaml" trigger engine::health::check --json '{}'

log "worker list"
/root/.local/bin/iii --config "${APP_DIR}/config.yaml" worker list

log "running local check.sh"
"${APP_DIR}/check.sh"
REMOTE

echo "iii engine + worker pi installed and healthy on ${CT_HOST}"
