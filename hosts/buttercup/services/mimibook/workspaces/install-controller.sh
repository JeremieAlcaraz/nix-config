#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
MODE="${1:-dry-run}"
BUNDLE="${2:-}"
CONFIRMATION="${3:-}"
INSTALL_ROOT=/opt/infra/mimibook/workspaces
CONFIG_ROOT=/etc/mimibook
GIT_ROOT=/srv/mimibook/git
WORKSPACE_ROOT=/srv/mimibook/workspaces
STATE_ROOT=/var/lib/mimibook-workspaces
UNIT=mimibook-workspace-controller.service

case "$MODE" in
  dry-run|apply) ;;
  *) echo "Usage: install-controller.sh [dry-run|apply] [bundle] [buttercup]" >&2; exit 2 ;;
esac

cat <<EOF
Mimibook workspace controller plan:
- install a root-owned controller under $INSTALL_ROOT
- keep the bare Git control repository under $GIT_ROOT
- keep isolated proposal worktrees under $WORKSPACE_ROOT
- keep controller state under $STATE_ROOT
- expose only a group-scoped Unix socket under /run/mimibook-workspaces
- leave PDF_REVIEW_CHAT_ENABLED=false
- do not create a credential, branch, commit, push, or remote merge
EOF
[[ "$MODE" == dry-run ]] && { echo "DRY RUN: no host mutation"; exit 0; }
[[ "$CONFIRMATION" == buttercup ]] || { echo "exact confirmation required: apply <bundle> buttercup" >&2; exit 2; }
[[ "$(id -u)" == 0 ]] || { echo "root is required" >&2; exit 1; }
[[ -n "$BUNDLE" && -f "$BUNDLE" ]] || { echo "a readable Mimibook Git bundle is required" >&2; exit 1; }
export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends git >/dev/null
for file in controller.py config.json git-askpass.sh check-controller.sh "$UNIT"; do
  [[ -f "$ROOT/$file" ]] || { echo "missing workspace controller declaration: $file" >&2; exit 1; }
done

if ! getent group mimibook-workspaces >/dev/null; then
  groupadd --system mimibook-workspaces
fi
if ! id mimibook-git >/dev/null 2>&1; then
  useradd --system --user-group --home-dir "$STATE_ROOT" --shell /usr/sbin/nologin mimibook-git
fi
usermod -a -G mimibook-workspaces mimibook-git
usermod -a -G mimibook-workspaces mimibook

install -d -m 0755 -o root -g root "$INSTALL_ROOT"
install -d -m 0750 -o root -g mimibook-workspaces "$CONFIG_ROOT"
install -d -m 0770 -o mimibook-git -g mimibook-workspaces "$GIT_ROOT" "$WORKSPACE_ROOT"
install -d -m 0750 -o mimibook-git -g mimibook-workspaces "$STATE_ROOT"
install -m 0755 -o root -g root "$ROOT/controller.py" "$INSTALL_ROOT/controller.py"
install -m 0755 -o root -g root "$ROOT/git-askpass.sh" "$INSTALL_ROOT/git-askpass.sh"
install -m 0755 -o root -g root "$ROOT/check-controller.sh" "$INSTALL_ROOT/check-controller.sh"
install -m 0640 -o root -g mimibook-workspaces "$ROOT/config.json" "$CONFIG_ROOT/workspaces.json"
install -m 0644 -o root -g root "$ROOT/$UNIT" "/etc/systemd/system/$UNIT"

# The deployment staging directory is root-only. Hand the verified bundle to
# the controller identity without widening access to that directory.
CONTROLLER_BUNDLE="$STATE_ROOT/bootstrap.bundle"
install -m 0640 -o mimibook-git -g mimibook-workspaces "$BUNDLE" "$CONTROLLER_BUNDLE"
trap 'rm -f "$CONTROLLER_BUNDLE"' EXIT
runuser -u mimibook-git -- env HOME="$STATE_ROOT" \
  python3 "$INSTALL_ROOT/controller.py" --config "$CONFIG_ROOT/workspaces.json" init --bundle "$CONTROLLER_BUNDLE"
rm -f "$CONTROLLER_BUNDLE"
trap - EXIT
systemd-analyze verify "/etc/systemd/system/$UNIT"
systemctl daemon-reload
systemctl enable "$UNIT"
systemctl restart "$UNIT"

for _ in $(seq 1 30); do
  if runuser -u mimibook -- python3 "$INSTALL_ROOT/controller.py" \
      --config "$CONFIG_ROOT/workspaces.json" request --json '{"operation":"health"}' >/dev/null 2>&1; then
    echo "Mimibook workspace controller converged without enabling chat"
    exit 0
  fi
  sleep 1
done
journalctl -u "$UNIT" -n 80 --no-pager >&2 || true
exit 1
