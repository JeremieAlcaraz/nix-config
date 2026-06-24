#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${CONTENT_APP_DIR:-/root/apps/content}"
CHECKOUT_DIR="${CONTENT_CHECKOUT_DIR:-${APP_DIR}/knowledge}"
SERVE_ROOT_DIR="${CONTENT_SERVE_ROOT_DIR:-${APP_DIR}/serve-root}"
SURREAL_DIR="${CONTENT_SURREAL_DIR:-${APP_DIR}/surreal}"
REPO_URL="${CONTENT_REPO_URL:-https://host.tailnet.example/jeremiealcaraz/j12z-content.git}"
BRANCH="${CONTENT_BRANCH:-main}"
RESTART_SERVICE="${CONTENT_RESTART_SERVICE:-0}"
SERVICE_NAME="${CONTENT_SERVICE_NAME:-content.service}"
EDITORIAL_PATHS=(
  index.md
  audiences
  brand
  campaigns
  content
  events
  offers
  pages
  templates
  topics
)
TECHNICAL_PATHS=(
  justfile
  requirements.txt
  scripts
  tests
  contracts
  schemas
)

log() {
  printf '[content-publish] %s\n' "$*"
}

fail() {
  printf '[content-publish] ERROR: %s\n' "$*" >&2
  exit 1
}

command -v git >/dev/null 2>&1 || fail "missing git"
command -v just >/dev/null 2>&1 || fail "missing just"
command -v rsync >/dev/null 2>&1 || fail "missing rsync"

mkdir -p "${APP_DIR}" "${SURREAL_DIR}"

if [[ -e "${CHECKOUT_DIR}" && ! -d "${CHECKOUT_DIR}" ]]; then
  fail "checkout path exists but is not a directory: ${CHECKOUT_DIR}"
fi

if [[ ! -d "${CHECKOUT_DIR}/.git" ]]; then
  if [[ -d "${CHECKOUT_DIR}" && -n "$(find "${CHECKOUT_DIR}" -mindepth 1 -maxdepth 1 -print -quit)" ]]; then
    fail "checkout path is non-empty and not a Git checkout: ${CHECKOUT_DIR}"
  fi
  tmp_checkout="${CHECKOUT_DIR}.tmp.$$"
  rm -rf "${tmp_checkout}"
  log "cloning ${REPO_URL}#${BRANCH} into ${CHECKOUT_DIR}"
  git clone --branch "${BRANCH}" "${REPO_URL}" "${tmp_checkout}"
  rm -rf "${CHECKOUT_DIR}"
  mv "${tmp_checkout}" "${CHECKOUT_DIR}"
else
  log "updating existing checkout ${CHECKOUT_DIR}"
  if ! git -C "${CHECKOUT_DIR}" diff --quiet || ! git -C "${CHECKOUT_DIR}" diff --cached --quiet; then
    fail "checkout has uncommitted changes; refusing to publish"
  fi
  git -C "${CHECKOUT_DIR}" fetch origin "${BRANCH}"
  git -C "${CHECKOUT_DIR}" checkout "${BRANCH}"
  git -C "${CHECKOUT_DIR}" pull --ff-only origin "${BRANCH}"
fi

log "validating content checkout"
just --justfile "${CHECKOUT_DIR}/justfile" --working-directory "${CHECKOUT_DIR}" validate

if [[ ! -f "${CHECKOUT_DIR}/index.md" ]]; then
  fail "validated checkout is missing index.md: ${CHECKOUT_DIR}/index.md"
fi

log "building filtered KiwiFS serve root ${SERVE_ROOT_DIR}"
for path in "${EDITORIAL_PATHS[@]}"; do
  if [[ ! -e "${CHECKOUT_DIR}/${path}" ]]; then
    fail "validated checkout is missing editorial path for serve-root: ${path}"
  fi
done

tmp_serve_root="${SERVE_ROOT_DIR}.tmp.$$"
rm -rf "${tmp_serve_root}"
mkdir -p "${tmp_serve_root}"
for path in "${EDITORIAL_PATHS[@]}"; do
  cp -a "${CHECKOUT_DIR}/${path}" "${tmp_serve_root}/"
done
# The container mounts kiwi-state at /data/knowledge/.kiwi. The mount target
# must already exist inside the read-only parent bind mount.
mkdir -p "${tmp_serve_root}/.kiwi"
for path in "${TECHNICAL_PATHS[@]}"; do
  if [[ -e "${tmp_serve_root}/${path}" ]]; then
    fail "technical path leaked into filtered serve-root: ${path}"
  fi
done
mkdir -p "${SERVE_ROOT_DIR}"
rsync -a --delete "${tmp_serve_root}/" "${SERVE_ROOT_DIR}/"
rm -rf "${tmp_serve_root}"
PUBLISHED_COMMIT="$(git -C "${CHECKOUT_DIR}" rev-parse HEAD)"
PUBLISHED_HEAD="$(git -C "${CHECKOUT_DIR}" rev-parse --short=12 HEAD)"
printf '%s\n' "${PUBLISHED_COMMIT}" > "${SERVE_ROOT_DIR}/.content-published-commit"
printf '%s\n' "${PUBLISHED_HEAD}" > "${SERVE_ROOT_DIR}/.content-published-head"
date -Is > "${SERVE_ROOT_DIR}/.content-published-at"

if [[ "${RESTART_SERVICE}" == "1" ]]; then
  command -v systemctl >/dev/null 2>&1 || fail "CONTENT_RESTART_SERVICE=1 requires systemctl"
  log "restarting ${SERVICE_NAME}"
  systemctl restart "${SERVICE_NAME}"
else
  log "not restarting ${SERVICE_NAME}; set CONTENT_RESTART_SERVICE=1 to restart after publish"
fi

log "publish complete: ${CHECKOUT_DIR} -> ${SERVE_ROOT_DIR}"
