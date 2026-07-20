#!/usr/bin/env bash
set -euo pipefail

APP="${1:-}"
CT_HOST="${2:-}"
ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"

[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid app name: ${APP:-<empty>}" >&2; exit 2; }
if [[ -n "$CT_HOST" && ! "$CT_HOST" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "invalid CT host: $CT_HOST" >&2
  exit 2
fi

if [[ -n "$CT_HOST" && -d "$ROOT/hosts/$CT_HOST/services/$APP" ]]; then
  printf '%s\n' "$ROOT/hosts/$CT_HOST/services/$APP"
  exit 0
fi

legacy="$ROOT/hosts/daisy/apps/$APP"
if [[ -d "$legacy" ]]; then
  printf '%s\n' "$legacy"
  exit 0
fi

if [[ -n "$CT_HOST" ]]; then
  echo "no declaration found for app $APP on host $CT_HOST" >&2
  exit 1
fi

matches=()
while IFS= read -r candidate; do
  [[ -n "$candidate" ]] && matches+=("$candidate")
done < <(find "$ROOT/hosts" -mindepth 3 -maxdepth 3 -type d -path "*/services/$APP" -print | sort)

case "${#matches[@]}" in
  1) printf '%s\n' "${matches[0]}" ;;
  0) echo "no declaration found for app $APP${CT_HOST:+ on host $CT_HOST}" >&2; exit 1 ;;
  *) echo "ambiguous declarations for app $APP: ${matches[*]}" >&2; exit 1 ;;
esac
