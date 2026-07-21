#!/usr/bin/env bash
set -euo pipefail

APP="${1:-}"
CT_HOST="${2:-}"
ROOT="${INFRA_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)}"
INDEX_HELPER="${DAISY_GUEST_INDEX_HELPER:-$ROOT/scripts/inventory/derive-daisy-guest-index.py}"

[[ "$APP" =~ ^[a-z][a-z0-9-]*$ ]] || { echo "invalid app name: ${APP:-<empty>}" >&2; exit 2; }
if [[ -n "$CT_HOST" && ! "$CT_HOST" =~ ^[a-z][a-z0-9-]*$ ]]; then
  echo "invalid CT host: $CT_HOST" >&2
  exit 2
fi
[[ -x "$INDEX_HELPER" ]] || { echo "missing Daisy guest index helper: $INDEX_HELPER" >&2; exit 1; }

index_output="$("$INDEX_HELPER" --root "$ROOT" --hypervisor daisy --format tsv)"
matches=()
while IFS=$'\t' read -r workload host relative_path _ctid _state; do
  [[ -n "$workload" ]] || continue
  if [[ "$workload" == "$APP" ]]; then
    matches+=("$host|$relative_path")
  fi
done <<<"$index_output"

if ((${#matches[@]} == 0)); then
  echo "no active Daisy workload named $APP is declared by a first-class inventory" >&2
  exit 1
fi

owner_list=""
for match in "${matches[@]}"; do
  owner="${match%%|*}"
  if [[ " $owner_list " != *" $owner "* ]]; then
    owner_list="${owner_list:+$owner_list }$owner"
  fi
done

if [[ -n "$CT_HOST" ]]; then
  exact=()
  for match in "${matches[@]}"; do
    [[ "${match%%|*}" == "$CT_HOST" ]] && exact+=("$match")
  done
  if ((${#exact[@]} == 0)); then
    printf 'workload %s belongs to Daisy host(s) %s, not %s\n' "$APP" "$owner_list" "$CT_HOST" >&2
    exit 1
  fi
  if ((${#exact[@]} != 1)); then
    printf 'ambiguous Daisy workload %s on %s: %s\n' "$APP" "$CT_HOST" "${exact[*]}" >&2
    exit 1
  fi
  printf '%s\n' "$ROOT/${exact[0]#*|}"
  exit 0
fi

if ((${#matches[@]} != 1)); then
  printf 'ambiguous Daisy workload %s; candidate owners: %s\n' "$APP" "$owner_list" >&2
  exit 1
fi
printf '%s\n' "$ROOT/${matches[0]#*|}"
