#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${CONTENT_APP_DIR:-/root/apps/content}"
CHECKOUT_DIR="${CONTENT_CHECKOUT_DIR:-${APP_DIR}/knowledge}"
SERVE_ROOT_DIR="${CONTENT_SERVE_ROOT_DIR:-${APP_DIR}/serve-root}"
SERVICE_NAME="${CONTENT_SERVICE_NAME:-content.service}"
LOCAL_TREE_URL="${CONTENT_LOCAL_TREE_URL:-http://127.0.0.1:3011/api/kiwi/tree}"
TAILNET_TREE_URL="${CONTENT_TAILNET_TREE_URL:-https://host.tailnet.example/api/kiwi/tree}"
FETCH_REMOTE="${CONTENT_STATUS_FETCH_REMOTE:-1}"

json_bool() {
  if [[ "$1" == "1" ]]; then
    printf 'true'
  else
    printf 'false'
  fi
}

json_string() {
  python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$1"
}

ok=1
errors=()
service_active=0
checkout_exists=0
serve_root_exists=0
serve_root_filtered=0
local_tree_ok=0
tailnet_tree_ok=0
published=0
poppy_head=""
origin_head=""
branch=""

if [[ -d "${CHECKOUT_DIR}/.git" ]]; then
  checkout_exists=1
  if [[ "${FETCH_REMOTE}" == "1" ]]; then
    git -C "${CHECKOUT_DIR}" fetch origin >/dev/null 2>&1 || errors+=("git_fetch_failed")
  fi
  poppy_head="$(git -C "${CHECKOUT_DIR}" rev-parse --short=12 HEAD 2>/dev/null || true)"
  branch="$(git -C "${CHECKOUT_DIR}" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
  origin_head="$(git -C "${CHECKOUT_DIR}" rev-parse --short=12 origin/${branch:-main} 2>/dev/null || true)"
else
  errors+=("missing_checkout")
fi

if [[ -n "${poppy_head}" && -n "${origin_head}" && "${poppy_head}" == "${origin_head}" ]]; then
  published=1
else
  ok=0
  errors+=("checkout_not_at_origin")
fi

if [[ -f "${SERVE_ROOT_DIR}/index.md" ]]; then
  serve_root_exists=1
else
  ok=0
  errors+=("missing_serve_root")
fi

if [[ "${serve_root_exists}" == "1" ]]; then
  leak=0
  for path in justfile requirements.txt scripts tests contracts schemas; do
    if [[ -e "${SERVE_ROOT_DIR}/${path}" ]]; then
      leak=1
      break
    fi
  done
  missing=0
  for path in index.md audiences brand campaigns content events offers pages templates topics; do
    if [[ ! -e "${SERVE_ROOT_DIR}/${path}" ]]; then
      missing=1
      break
    fi
  done
  if [[ "${leak}" == "0" && "${missing}" == "0" ]]; then
    serve_root_filtered=1
  else
    ok=0
    errors+=("serve_root_not_filtered")
  fi
fi

if systemctl is-active "${SERVICE_NAME}" >/dev/null 2>&1; then
  service_active=1
else
  ok=0
  errors+=("service_inactive")
fi

if curl -m 12 -fsS "${LOCAL_TREE_URL}" >/dev/null 2>&1; then
  local_tree_ok=1
else
  ok=0
  errors+=("local_tree_failed")
fi

if curl -m 30 -fsS "${TAILNET_TREE_URL}" >/dev/null 2>&1; then
  tailnet_tree_ok=1
else
  ok=0
  errors+=("tailnet_tree_failed")
fi

printf '{\n'
printf '  "ok": %s,\n' "$(json_bool "${ok}")"
printf '  "published": %s,\n' "$(json_bool "${published}")"
printf '  "branch": %s,\n' "$(json_string "${branch}")"
printf '  "poppy_head": %s,\n' "$(json_string "${poppy_head}")"
printf '  "origin_head": %s,\n' "$(json_string "${origin_head}")"
printf '  "checkout_exists": %s,\n' "$(json_bool "${checkout_exists}")"
printf '  "serve_root_exists": %s,\n' "$(json_bool "${serve_root_exists}")"
printf '  "serve_root_filtered": %s,\n' "$(json_bool "${serve_root_filtered}")"
printf '  "service_active": %s,\n' "$(json_bool "${service_active}")"
printf '  "local_tree_ok": %s,\n' "$(json_bool "${local_tree_ok}")"
printf '  "tailnet_tree_ok": %s,\n' "$(json_bool "${tailnet_tree_ok}")"
printf '  "errors": ['
for i in "${!errors[@]}"; do
  if [[ "${i}" != "0" ]]; then
    printf ', '
  fi
  json_string "${errors[$i]}"
done
printf ']\n'
printf '}\n'

if [[ "${ok}" != "1" ]]; then
  exit 1
fi
