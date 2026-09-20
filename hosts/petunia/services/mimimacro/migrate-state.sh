#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-STATE-PETUNIA"
SOURCE_HOST="${MIMIMACRO_SOURCE_HOST:-root@heather}"
TARGET_HOST="${PETUNIA_TAILSCALE_TARGET:-root@petunia}"
SOURCE_REPO="${MIMIMACRO_SOURCE:-$HOME/Downloads/mimimacro-poc}"
TOOL="$SOURCE_REPO/scripts/state-bundle.py"

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro state migration plan
  source:       $SOURCE_HOST:/var/lib/mimimacro
  target:       $TARGET_HOST:/var/lib/mimimacro
  portable:     recipes, bindings, history, runs, archive and consumers
  secret path:  destinations streamed separately without local persistence
  excluded:     /etc/mimimacro/api-token (installed by its dedicated workflow)
  consistency:  stop Heather during snapshot, then restart it; no VIP cutover
  target rule:  target state must be absent or empty
  confirmation: $CONFIRM
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ -x "$TOOL" ]] || { echo "missing executable state tool: $TOOL" >&2; exit 1; }
command -v tailscale >/dev/null
stage=$(mktemp -d)
source_stopped=0
source_restarted=0
cleanup() {
  rm -rf "$stage"
  if [[ "$source_stopped" == 1 && "$source_restarted" == 0 ]]; then
    tailscale ssh "$SOURCE_HOST" 'systemctl start mimimacro.service' >/dev/null 2>&1 || true
  fi
}
trap cleanup EXIT

tailscale ssh "$TARGET_HOST" 'set -e; if [ -d /var/lib/mimimacro ] && find /var/lib/mimimacro -mindepth 1 -print -quit | grep -q .; then echo "target MimiMacro state is not empty" >&2; exit 1; fi'
tailscale ssh "$SOURCE_HOST" 'set -e; systemctl is-active --quiet mimimacro.service; systemctl stop mimimacro.service'
source_stopped=1
# shellcheck disable=SC2016 # Variables expand on the remote host.
tailscale ssh "$SOURCE_HOST" 'set -e; cd /var/lib/mimimacro; { for path in recipes bindings history runs archive.jsonl consumers.json; do [ ! -e "$path" ] || printf "%s\n" "$path"; done; } | tar -czf - -T -' >"$stage/source.tar.gz"
mkdir "$stage/source"
tar --no-xattrs -xzf "$stage/source.tar.gz" -C "$stage/source"
python3 "$TOOL" export "$stage/source" "$stage/mimimacro-state.tar.gz"
python3 "$TOOL" verify "$stage/mimimacro-state.tar.gz" >/dev/null

bundle_stage="$stage/transfer"
mkdir "$bundle_stage"
cp "$TOOL" "$bundle_stage/state-bundle.py"
cp "$stage/mimimacro-state.tar.gz" "$bundle_stage/"
# shellcheck disable=SC2016 # Variables expand on the remote host.
COPYFILE_DISABLE=1 tar --no-xattrs -C "$bundle_stage" -czf - . | tailscale ssh "$TARGET_HOST" \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar --no-same-owner -xzf - -C "$stage"; if ! id -u mimimacro >/dev/null 2>&1; then useradd --system --home-dir /var/lib/mimimacro --shell /usr/sbin/nologin mimimacro; fi; python3 "$stage/state-bundle.py" verify "$stage/mimimacro-state.tar.gz" >/dev/null; python3 "$stage/state-bundle.py" restore "$stage/mimimacro-state.tar.gz" /var/lib/mimimacro; chown -R mimimacro:mimimacro /var/lib/mimimacro; chmod 0700 /var/lib/mimimacro'

tailscale ssh "$SOURCE_HOST" 'set -e; cd /var/lib/mimimacro; test -d destinations; tar -czf - destinations' | tailscale ssh "$TARGET_HOST" \
  'set -e; tar --no-same-owner -xzf - -C /var/lib/mimimacro; chown -R mimimacro:mimimacro /var/lib/mimimacro/destinations; find /var/lib/mimimacro/destinations -type d -exec chmod 0700 {} +; find /var/lib/mimimacro/destinations -type f -exec chmod 0600 {} +'

tailscale ssh "$SOURCE_HOST" 'systemctl start mimimacro.service'
source_restarted=1
printf '%s\n' 'MimiMacro portable state and destination credential copied to Petunia; Heather resumed and remains the active service host.'
