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
if [[ -n "${HOST_RUNTIME_ENV_FILE:-}" && -f "$HOST_RUNTIME_ENV_FILE" ]]; then
  RUNTIME_FILE_SOURCE="$HOST_RUNTIME_ENV_FILE" \
    "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" \
    --host lavender --destination "$REMOTE_DIR/runner.env" --mode 0400 apply
else
  # Day-two service convergence must not require downloading or exposing the
  # already-installed registration token. Bootstrap still requires the local
  # runtime file; this path only preserves an existing protected remote file.
  tailscale ssh root@lavender "test -s '$REMOTE_DIR/runner.env' && test \"\$(stat -c %a '$REMOTE_DIR/runner.env')\" = 400" || {
    echo "HOST_RUNTIME_ENV_FILE is required to bootstrap a missing Lavender runner.env" >&2
    exit 1
  }
fi

if [[ -n "${HOST_RUNTIME_KEYSTORE_FILE:-}" && -f "$HOST_RUNTIME_KEYSTORE_FILE" ]]; then
  RUNTIME_FILE_SOURCE="$HOST_RUNTIME_KEYSTORE_FILE" \
    "$ROOT/ops/proxmox/lxc-app-host/runtime-file.sh" \
    --host lavender --destination /var/lib/android-builder/keystores/mimifit-debug.keystore --mode 0400 apply
else
  tailscale ssh root@lavender "test -s /var/lib/android-builder/keystores/mimifit-debug.keystore && test \"\$(stat -c %a /var/lib/android-builder/keystores/mimifit-debug.keystore)\" = 400" || {
    echo "HOST_RUNTIME_KEYSTORE_FILE is required to bootstrap the MimiFit debug keystore" >&2
    exit 1
  }
fi

tar --no-xattrs --exclude='./secrets' -C "$SERVICE_DIR" -cf - . | \
  tailscale ssh root@lavender "install -d -m 0755 '$REMOTE_DIR'; tar -C '$REMOTE_DIR' -xf -"

# The single-quoted convergence script expands only on Lavender.
# shellcheck disable=SC2016
tailscale ssh root@lavender 'set -euo pipefail
  export DEBIAN_FRONTEND=noninteractive
  cd /opt/android-builder
  systemctl stop android-builder-runner.service >/dev/null 2>&1 || true
  apt-get update
  xargs -r apt-get install -y --no-install-recommends < packages.txt

  nix_version="$(nix --version 2>/dev/null | awk "{print \$3}" || true)"
  if [[ -z "$nix_version" ]] || ! dpkg --compare-versions "$nix_version" ge 2.18; then
    apt-get purge -y nix-bin >/dev/null 2>&1 || true
    rm -rf /nix
    installer="$(mktemp)"
    trap '\''rm -f "$installer"'\'' EXIT
    curl --fail --silent --show-error --location \
      https://releases.nixos.org/nix/nix-2.35.1/install --output "$installer"
    printf "%s  %s\n" \
      34e0ef63ec1f3e552e15069660afd9a0a23f69009e340c33067595252888286c "$installer" \
      | sha256sum --check --status
    sh "$installer" --daemon --yes --no-channel-add --no-modify-profile
    rm -f "$installer"
    trap - EXIT
    for command in nix nix-build nix-channel nix-collect-garbage nix-copy-closure nix-daemon nix-env nix-hash nix-instantiate nix-prefetch-url nix-shell nix-store; do
      source="/nix/var/nix/profiles/default/bin/$command"
      [[ -x "$source" ]] && ln -sfn "$source" "/usr/local/bin/$command"
    done
  fi

  install -d -m 0755 /etc/nix /var/lib/android-builder/caches /var/lib/android-builder/workspaces /var/lib/android-builder/runner-work /var/lib/android-builder/keystores
  test -s /var/lib/android-builder/keystores/mimifit-debug.keystore
  test "$(stat -c %a /var/lib/android-builder/keystores/mimifit-debug.keystore)" = 400
  touch /etc/nix/nix.conf
  sed -i -E "/^(experimental-features|sandbox)[[:space:]]*=/d" /etc/nix/nix.conf
  printf "%s\n" "experimental-features = nix-command flakes" "sandbox = false" >> /etc/nix/nix.conf
  systemctl restart nix-daemon.service >/dev/null 2>&1 || true

  chmod 0755 install-act-runner.sh check-capacity.sh cancel-build.sh run-locked.sh run-managed.sh run-profile.sh
  ./install-act-runner.sh
  install -m 0644 config.yaml.template config.yaml
  install -m 0644 android-builder-runner.service /etc/systemd/system/android-builder-runner.service
  systemctl daemon-reload
  systemctl enable --now android-builder-runner.service
'

"$ROOT/hosts/lavender/scripts/check.sh"
printf 'Lavender Android builder convergence complete\n'
