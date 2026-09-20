#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM="MIMIMACRO-RUNTIME-HEATHER"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
DIR="$ROOT/hosts/heather/services/mimimacro"
SOURCE="${MIMIMACRO_SOURCE:-$HOME/Downloads/mimimacro-poc}"
REMOTE_HOST="${HEATHER_TAILSCALE_TARGET:-root@heather}"

case "$MODE" in
  dry-run)
    cat <<EOF
MimiMacro temporary Hub runtime plan
  source:       $SOURCE at pushed main
  host:         $REMOTE_HOST
  service:      mimimacro.service (dedicated user)
  listener:     127.0.0.1:7331
  state:        /var/lib/mimimacro
  configuration:/etc/mimimacro
  binary:       /opt/mimimacro/bin/mimimacro
  includes:     Bien'ici and SeLoger recipes plus MimiHome bindings
  excludes:     Playwright worker, AI provider, Tailscale publication and final LXC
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
cp "$DIR/mimimacro.service" "$DIR/runtime.env" "$DIR/apply-runtime.sh" "$DIR/check-runtime.sh" "$stage/"
cp "$SOURCE/examples/bienici-basic.json" "$stage/bienici-basic.json"
cp "$SOURCE/examples/seloger-basic.json" "$stage/seloger-basic.json"
cp "$SOURCE/examples/bindings/bienici-basic.mimihome.json" "$stage/bienici-basic.mimihome.json"
cp "$SOURCE/examples/bindings/seloger-basic.mimihome.json" "$stage/seloger-basic.mimihome.json"
printf '%s\n' '{"archive":{"type":"jsonl"}}' >"$stage/consumers.json"
chmod 0755 "$stage/apply-runtime.sh" "$stage/check-runtime.sh" "$stage/mimimacro"

COPYFILE_DISABLE=1 tar -C "$stage" -czf - . | tailscale ssh "$REMOTE_HOST" \
  'set -euo pipefail; stage=$(mktemp -d); trap '\''rm -rf "$stage"'\'' EXIT; tar --no-same-owner -xzf - -C "$stage"; chmod 0755 "$stage/apply-runtime.sh"; "$stage/apply-runtime.sh" "$stage"'
