#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: migrate-daisy-app.sh --host NAME --app NAME [--mode dry-run|apply] [--root PATH]

Plan or perform a local-only move:
  hosts/daisy/apps/<app> -> hosts/<host>/services/<app>

Default mode is dry-run. Apply never contacts Proxmox, Tailscale, SSH, systemd,
or application services. Reference updates remain explicit review work.
EOF
}

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "${SCRIPT_DIR}/../../.." && pwd)"
HOST=""
APP=""
MODE="dry-run"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing value for --host}"; shift 2 ;;
    --app) APP="${2:?missing value for --app}"; shift 2 ;;
    --mode) MODE="${2:?missing value for --mode}"; shift 2 ;;
    --root) ROOT="$(cd "${2:?missing value for --root}" && pwd)"; shift 2 ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

for value in "$HOST" "$APP"; do
  if [[ ! "$value" =~ ^[a-z][a-z0-9-]*$ ]]; then
    echo "Invalid or missing host/app name: ${value:-<empty>}" >&2
    exit 2
  fi
done
case "$MODE" in dry-run|apply) ;; *) echo "Invalid mode: $MODE" >&2; exit 2 ;; esac

SOURCE="$ROOT/hosts/daisy/apps/$APP"
HOST_DIR="$ROOT/hosts/$HOST"
TARGET="$HOST_DIR/services/$APP"
INVENTORY="$HOST_DIR/inventory.yaml"

[[ -d "$SOURCE" ]] || { echo "Missing Daisy app source: $SOURCE" >&2; exit 1; }
[[ -d "$HOST_DIR" ]] || { echo "Missing target host directory: $HOST_DIR" >&2; exit 1; }
[[ -f "$INVENTORY" ]] || { echo "Missing target host inventory: $INVENTORY" >&2; exit 1; }
[[ ! -e "$TARGET" ]] || { echo "Refusing to overwrite target: $TARGET" >&2; exit 1; }

if ! grep -Eq "^[[:space:]]+source:[[:space:]]+services/${APP}[[:space:]]*$" "$INVENTORY"; then
  echo "Target inventory does not declare workload source services/$APP" >&2
  exit 1
fi

sensitive="$(find "$SOURCE" -type f \( \
  -name '.env' -o \
  -name '.env.local' -o \
  -name '.env.production' -o \
  -name '*.key' -o \
  -name '*.pem' \
\) -print -quit)"
if [[ -n "$sensitive" ]]; then
  echo "Refusing to move potential runtime secret: $sensitive" >&2
  exit 1
fi

cat <<EOF
$(printf '%s' "$MODE" | tr '[:lower:]' '[:upper:]'): local Daisy declaration move
  source: hosts/daisy/apps/$APP
  target: hosts/$HOST/services/$APP

No remote command will run.
No Proxmox, Tailscale, service, package, or data state will change.
References in justfile/docs/scripts are not rewritten automatically.
EOF

if [[ "$MODE" != "apply" ]]; then
  cat <<EOF

Apply explicitly with:
  $0 --host $HOST --app $APP --mode apply
EOF
  exit 0
fi

mkdir -p "$HOST_DIR/services"
if [[ -n "$(git -C "$ROOT" ls-files -- "hosts/daisy/apps/$APP" 2>/dev/null)" ]]; then
  git -C "$ROOT" mv "hosts/daisy/apps/$APP" "hosts/$HOST/services/$APP"
else
  mv "$SOURCE" "$TARGET"
fi

cat <<EOF

Moved repository files locally.
Required follow-up before commit:
1. Update justfile and documentation references explicitly.
2. Run: rg 'hosts/daisy/apps/$APP|daisy-app-.*$APP' .
3. Run: just inventory-validate
4. Run the existing app checks before and after any future runtime apply.
EOF
