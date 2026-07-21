#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'EOF'
Usage: runtime-file.sh --host NAME --destination /absolute/path [--mode 0600] [dry-run|apply]

Preserve an existing non-empty CT-local runtime file. On explicit apply, install
RUNTIME_FILE_SOURCE atomically only when the destination is absent, unless
RUNTIME_FILE_REPLACE=1 is also set. Secret values are never printed.
EOF
}

HOST=""
DESTINATION=""
FILE_MODE="0600"
MODE="dry-run"
while [[ $# -gt 0 ]]; do
  case "$1" in
    --host) HOST="${2:?missing host}"; shift 2 ;;
    --destination) DESTINATION="${2:?missing destination}"; shift 2 ;;
    --mode) FILE_MODE="${2:?missing mode}"; shift 2 ;;
    dry-run|apply) MODE="$1"; shift ;;
    --help|-h) usage; exit 0 ;;
    *) echo "Unknown argument: $1" >&2; usage >&2; exit 2 ;;
  esac
done

SOURCE="${RUNTIME_FILE_SOURCE:-}"
REPLACE="${RUNTIME_FILE_REPLACE:-0}"
[[ "$HOST" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid host" >&2; exit 2; }
[[ "$DESTINATION" =~ ^/[A-Za-z0-9._/-]+$ ]] || { echo "invalid destination" >&2; exit 2; }
[[ "$FILE_MODE" =~ ^0[0-7]{3}$ ]] || { echo "invalid file mode" >&2; exit 2; }
[[ "$REPLACE" == 0 || "$REPLACE" == 1 ]] || { echo "RUNTIME_FILE_REPLACE must be 0 or 1" >&2; exit 2; }

cat <<EOF
Runtime file plan
  host:        $HOST
  destination: $DESTINATION ($FILE_MODE)
  source:      $([[ -n "$SOURCE" ]] && echo configured || echo required-if-missing)
  replace:     $REPLACE
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: no SSH connection was opened and no secret was decrypted or transferred."
  exit 0
fi

if [[ "$REPLACE" == 0 ]] && tailscale ssh "root@$HOST" "test -s '$DESTINATION'"; then
  echo "Preserving existing runtime file on $HOST: $DESTINATION"
  exit 0
fi

[[ -n "$SOURCE" && -f "$SOURCE" && -s "$SOURCE" ]] || {
  echo "set RUNTIME_FILE_SOURCE to a non-empty local file" >&2
  exit 1
}

remote_dir="${DESTINATION%/*}"
remote_name="${DESTINATION##*/}"
tailscale ssh "root@$HOST" \
  "set -euo pipefail; umask 077; mkdir -p '$remote_dir'; tmp=\$(mktemp '$remote_dir/.${remote_name}.XXXXXX'); trap 'rm -f \"\$tmp\"' EXIT; cat >\"\$tmp\"; test -s \"\$tmp\"; chmod '$FILE_MODE' \"\$tmp\"; mv -f \"\$tmp\" '$DESTINATION'; trap - EXIT" \
  <"$SOURCE"

printf 'Runtime file installed atomically on %s: %s\n' "$HOST" "$DESTINATION"
