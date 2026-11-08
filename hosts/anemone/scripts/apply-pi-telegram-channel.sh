#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1
export COPY_EXTENDED_ATTRIBUTES_DISABLE=1
MODE="${1:-dry-run}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DIR="$ROOT/hosts/anemone/services/pi-telegram-channel"
source "$DIR/release.conf"
HOST="${PI_TELEGRAM_HOST:-anemone}"
AGENTS="${PI_TELEGRAM_AGENTS_SOURCE:-$HOME/c/agents}"
MIMIFIT="${PI_TELEGRAM_MIMIFIT_SOURCE:-$HOME/c/mimifit}"
PREFLIGHT_SHA="$(shasum -a 256 "$DIR/preflight.sh" | awk '{print $1}')"
RID="${PI_TELEGRAM_AGENTS_SOURCE_REF:0:12}-pre${PREFLIGHT_SHA:0:12}-node$PI_TELEGRAM_NODE_VERSION"
MRID="${PI_TELEGRAM_MIMIFIT_SOURCE_REF:0:12}"
case "$MODE" in
 dry-run) cat <<EOF
DRY RUN: deploy pi-telegram-channel on Anemone
  package commit: $PI_TELEGRAM_AGENTS_SOURCE_REF
  MimiFit commit: $PI_TELEGRAM_MIMIFIT_SOURCE_REF
  model: $PI_TELEGRAM_MODEL
  release: /opt/pi-telegram-channel/releases/$RID
  product: /opt/mimifit-pi/releases/$MRID
  service: pi-telegram-channel.service
  credentials prerequisite: three private files under /etc and /var/lib
  cutover: this command stages and validates but does not start the service
No host, token, service or data mutation was performed.
EOF
 exit 0;;
 stage) ;;
 *) echo "Usage: $0 [dry-run|stage]" >&2; exit 2;;
esac
[[ -f "$DIR/daemon.env" ]] || { echo "missing ignored deployment input: $DIR/daemon.env" >&2; exit 1; }
actual_daemon_env_sha="$(shasum -a 256 "$DIR/daemon.env" | awk '{print $1}')"
[[ "$actual_daemon_env_sha" == "$PI_TELEGRAM_DAEMON_ENV_SHA256" ]] || { echo "daemon.env checksum mismatch" >&2; exit 1; }
daemon_env_mode="$(stat -f '%Lp' "$DIR/daemon.env" 2>/dev/null || stat -c '%a' "$DIR/daemon.env")"
[[ "$daemon_env_mode" == 600 ]] || { echo "daemon.env mode must be 600" >&2; exit 1; }
for repo_ref in "$AGENTS:$PI_TELEGRAM_AGENTS_SOURCE_REF" "$MIMIFIT:$PI_TELEGRAM_MIMIFIT_SOURCE_REF"; do repo=${repo_ref%%:*}; ref=${repo_ref#*:}; git -C "$repo" cat-file -e "$ref^{commit}"; done
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT; mkdir -p "$tmp/pkg" "$tmp/product" "$tmp/config"
git -C "$AGENTS" archive "$PI_TELEGRAM_AGENTS_SOURCE_REF" harness/pi/packages/pi-telegram-channel | tar -xf - -C "$tmp/pkg" --strip-components=4
git -C "$MIMIFIT" archive "$PI_TELEGRAM_MIMIFIT_SOURCE_REF" .npmrc package.json pnpm-lock.yaml pnpm-workspace.yaml .pi apps/assistants/core apps/assistants/pi-web | tar -xf - -C "$tmp/product"
install -m 0755 "$DIR/preflight.sh" "$tmp/pkg/preflight.sh"
install -m 0600 "$DIR/daemon.env" "$tmp/config/daemon.env"
printf '\nPI_TELEGRAM_STALE_FAILURE_THRESHOLD=%s\n' "$PI_TELEGRAM_STALE_FAILURE_THRESHOLD" >>"$tmp/config/daemon.env"
install -m 0644 "$DIR/isolated-runtimes.json" "$DIR/pi-telegram-channel.service" "$tmp/config/"
install -m 0755 "$DIR/deploy-remote.sh" "$tmp/config/deploy-remote.sh"
tar -C "$tmp" -czf - pkg product config | tailscale ssh "root@$HOST" "set -euo pipefail; stage=\$(mktemp -d /opt/.pi-telegram-upload.XXXXXX); trap 'rm -rf \"\$stage\"' EXIT; tar -xzf - -C \"\$stage\"; RID='$RID' MRID='$MRID' NODE_VERSION='$PI_TELEGRAM_NODE_VERSION' NODE_ARCHIVE='$PI_TELEGRAM_NODE_ARCHIVE' NODE_SHA='$PI_TELEGRAM_NODE_SHA256' PI_VERSION='$PI_TELEGRAM_PI_VERSION' TSX_VERSION='$PI_TELEGRAM_TSX_VERSION' STAGE_DIR=\"\$stage\" bash \"\$stage/config/deploy-remote.sh\""
echo "Pi Telegram release staged and service left disabled/stopped."
