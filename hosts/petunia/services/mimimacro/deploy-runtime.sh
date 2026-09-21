#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-RUNTIME-PETUNIA"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
DIR="$ROOT/hosts/petunia/services/mimimacro"
SOURCE="${MIMIMACRO_SOURCE:-$HOME/Downloads/mimimacro-poc}"
REMOTE_HOST="${PETUNIA_TAILSCALE_TARGET:-root@petunia}"

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro dedicated Hub runtime plan
  source:       $SOURCE at pushed main
  host:         $REMOTE_HOST
  service:      mimimacro.service (dedicated user)
  listener:     127.0.0.1:7331
  state:        /var/lib/mimimacro
  configuration:/etc/mimimacro
  binary:       /opt/mimimacro/bin/mimimacro
  state tool:   /opt/mimimacro/ops/state-bundle.py
  excludes:     secret install, state restore and Tailscale cutover
  confirmation: $CONFIRM
EOF
    exit 0
    ;;
  apply)
    [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; }
    ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac

[[ -z "$(git -C "$ROOT" status --porcelain --untracked-files=no)" ]] || { echo 'tracked infra files must be clean' >&2; exit 1; }
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse '@{upstream}')" ]] || { echo 'infra HEAD must be pushed' >&2; exit 1; }
[[ -z "$(git -C "$SOURCE" status --porcelain --untracked-files=no)" ]] || { echo 'tracked MimiMacro files must be clean' >&2; exit 1; }
[[ "$(git -C "$SOURCE" rev-parse HEAD)" == "$(git -C "$SOURCE" rev-parse '@{upstream}')" ]] || { echo 'MimiMacro HEAD must be pushed' >&2; exit 1; }
command -v go >/dev/null
command -v tailscale >/dev/null

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
(
  cd "$SOURCE"
  CGO_ENABLED=0 GOOS=linux GOARCH=amd64 go build -trimpath -ldflags='-s -w' -o "$stage/mimimacro" ./cmd/mimimacro
)
cp "$DIR/mimimacro.service" "$DIR/runtime.env" "$DIR/apply-runtime.sh" "$DIR/check-runtime.sh" "$DIR/check-continuity.sh" "$DIR/prepare-backup.sh" "$stage/"
cp "$SOURCE/scripts/state-bundle.py" "$stage/"
cp "$SOURCE/examples/bienici-basic.json" "$stage/bienici-basic.json"
cp "$SOURCE/examples/seloger-basic.json" "$stage/seloger-basic.json"
cp "$SOURCE/examples/bindings/bienici-basic.mimihome.json" "$stage/bienici-basic.mimihome.json"
cp "$SOURCE/examples/bindings/seloger-basic.mimihome.json" "$stage/seloger-basic.mimihome.json"
printf '%s\n' '{"archive":{"type":"jsonl"}}' >"$stage/consumers.json"
chmod 0755 "$stage/apply-runtime.sh" "$stage/check-runtime.sh" "$stage/check-continuity.sh" "$stage/prepare-backup.sh" "$stage/state-bundle.py" "$stage/mimimacro"

# shellcheck disable=SC2016 # Variables expand on the remote host.
COPYFILE_DISABLE=1 tar --no-xattrs -C "$stage" -czf - . | tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar --no-same-owner -xzf - -C "$stage"; chmod 0755 "$stage/apply-runtime.sh"; "$stage/apply-runtime.sh" "$stage"'
