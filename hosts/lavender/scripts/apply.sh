#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
SERVICE_DIR="$ROOT/hosts/lavender/services/android-builder"
REMOTE_DIR="/opt/android-builder"

case "$MODE" in
  dry-run)
    cat <<EOF
DRY RUN: converge Lavender Android build host
  declaration:       $SERVICE_DIR
  destination:       root@lavender:$REMOTE_DIR
  execution:         native Debian host mode; no Docker or Podman
  project toolchain: repository-owned Nix flakes or scripts/lavender-build.sh
  persistent caches: /var/lib/android-builder/caches
  workspaces:        /var/lib/android-builder/workspaces
  runner:            daisy-android-builder, capacity 1
  signing:           disabled in phase one

Apply requires HOST_RUNTIME_ENV_FILE with the Gitea runner registration token.
It would install the declared baseline packages, configure Nix flakes with the
LXC sandbox disabled, install the pinned act_runner binary, render runner.env,
enable android-builder-runner.service and run the read-only host check.

No SSH, package, file, service, runner or secret mutation was performed.
EOF
    exit 0
    ;;
  apply) ;;
  *) echo "Usage: apply.sh [dry-run|apply]" >&2; exit 2 ;;
esac

[[ -d "$SERVICE_DIR" ]] || { echo "missing service declaration: $SERVICE_DIR" >&2; exit 1; }
[[ -n "${HOST_RUNTIME_ENV_FILE:-}" && -f "$HOST_RUNTIME_ENV_FILE" ]] || {
  echo "HOST_RUNTIME_ENV_FILE must point to a local mode-0600 runner env file" >&2
  exit 1
}

RUNTIME_FILE_SOURCE="$HOST_RUNTIME_ENV_FILE" \
  "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" \
  --host lavender --destination "$REMOTE_DIR/runner.env" --mode 0400 apply

tar --no-xattrs --exclude='./secrets' -C "$SERVICE_DIR" -cf - . | \
  tailscale ssh root@lavender "install -d -m 0755 '$REMOTE_DIR'; tar -C '$REMOTE_DIR' -xf -"

tailscale ssh root@lavender 'set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  cd /opt/android-builder
  apt-get update
  xargs -r apt-get install -y --no-install-recommends < packages.txt

  install -d -m 0755 /etc/nix /var/lib/android-builder/caches /var/lib/android-builder/workspaces /var/lib/android-builder/runner-work
  touch /etc/nix/nix.conf
  sed -i -E "/^(experimental-features|sandbox|build-users-group)[[:space:]]*=/d" /etc/nix/nix.conf
  printf "%s\n" \
    "experimental-features = nix-command flakes" \
    "sandbox = false" \
    "build-users-group =" >> /etc/nix/nix.conf

  chmod 0755 install-act-runner.sh check-capacity.sh run-locked.sh run-profile.sh
  ./install-act-runner.sh
  install -m 0644 config.yaml.template config.yaml
  install -m 0644 android-builder-runner.service /etc/systemd/system/android-builder-runner.service
  systemctl daemon-reload
  systemctl enable --now android-builder-runner.service
'

"$ROOT/hosts/lavender/scripts/check.sh"
printf 'Lavender Android builder convergence complete\n'
