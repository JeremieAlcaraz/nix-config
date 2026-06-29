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
  README.md
  SCHEMA.md
  audiences
  brand
  campaigns
  content
  decisions
  events
  offers
  pages
  templates
  topics
)
TECHNICAL_PATHS=(
  AGENTS.md
  justfile
  requirements.txt
  exports
  scripts
  tests
  contracts
  schemas
  .venv
  __pycache__
)
ALWAYS_EXCLUDED_PATHS=(
  .git
  .githooks
  .kiwi
  .kiwiignore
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
command -v python3 >/dev/null 2>&1 || fail "missing python3"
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

log "building filtered KiwiFS serve root ${SERVE_ROOT_DIR} from .kiwiignore policy"
IGNORE_FILE="${CHECKOUT_DIR}/.kiwiignore"
if [[ ! -f "${IGNORE_FILE}" ]]; then
  fail "validated checkout is missing .kiwiignore policy: ${IGNORE_FILE}"
fi
for path in "${EDITORIAL_PATHS[@]}"; do
  if [[ ! -e "${CHECKOUT_DIR}/${path}" ]]; then
    fail "validated checkout is missing editorial path for serve-root: ${path}"
  fi
done

tmp_serve_root="${SERVE_ROOT_DIR}.tmp.$$"
rm -rf "${tmp_serve_root}"
mkdir -p "${tmp_serve_root}"
python3 - "${CHECKOUT_DIR}" "${tmp_serve_root}" "${IGNORE_FILE}" "${ALWAYS_EXCLUDED_PATHS[@]}" <<'PYBUILDROOT'
import fnmatch
import os
import shutil
import sys
from pathlib import Path

src = Path(sys.argv[1]).resolve()
dst = Path(sys.argv[2]).resolve()
ignore_file = Path(sys.argv[3]).resolve()
always_excluded = set(sys.argv[4:])

class Rule:
    def __init__(self, pattern, negate=False, dir_only=False, rooted=False):
        self.pattern = pattern
        self.negate = negate
        self.dir_only = dir_only
        self.rooted = rooted
        self.has_slash = "/" in pattern

    def matches(self, rel, is_dir):
        clean = rel.strip("/")
        if self.rooted or self.has_slash:
            return fnmatch.fnmatchcase(clean, self.pattern) or clean.startswith(self.pattern + "/")
        parts = clean.split("/")
        if self.dir_only and not is_dir:
            parts = parts[:-1]
        return any(fnmatch.fnmatchcase(part, self.pattern) for part in parts)


def parse_rule(raw):
    line = raw.strip()
    if not line or line.startswith("#"):
        return None
    negate = False
    if line.startswith("!"):
        negate = True
        line = line[1:].strip()
        if not line or line.startswith("#"):
            return None
    line = line.replace("\\", "/")
    rooted = line.startswith("/")
    line = line.lstrip("/")
    dir_only = line.endswith("/")
    line = line.rstrip("/").strip("/")
    if not line:
        return None
    return Rule(line, negate=negate, dir_only=dir_only, rooted=rooted)

rules = []
with ignore_file.open() as fh:
    for raw in fh:
        rule = parse_rule(raw)
        if rule is not None:
            rules.append(rule)


def hidden(rel):
    return any(part.startswith(".") for part in rel.split("/") if part)


def ignored(rel, is_dir):
    first = rel.split("/", 1)[0]
    if first in always_excluded or hidden(rel):
        return True
    state = False
    for rule in rules:
        if rule.matches(rel, is_dir):
            state = not rule.negate
    return state

for root, dirs, files in os.walk(src):
    root_path = Path(root)
    rel_root = root_path.relative_to(src).as_posix()
    if rel_root == ".":
        rel_root = ""

    kept_dirs = []
    for name in dirs:
        rel = f"{rel_root}/{name}".strip("/")
        if not ignored(rel, True):
            kept_dirs.append(name)
            (dst / rel).mkdir(parents=True, exist_ok=True)
    dirs[:] = kept_dirs

    for name in files:
        rel = f"{rel_root}/{name}".strip("/")
        if ignored(rel, False):
            continue
        source = root_path / name
        target = dst / rel
        if source.is_symlink():
            continue
        target.parent.mkdir(parents=True, exist_ok=True)
        shutil.copy2(source, target)
PYBUILDROOT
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
date -u +"%Y-%m-%dT%H:%M:%SZ" > "${SERVE_ROOT_DIR}/.content-published-at"

if [[ "${RESTART_SERVICE}" == "1" ]]; then
  command -v systemctl >/dev/null 2>&1 || fail "CONTENT_RESTART_SERVICE=1 requires systemctl"
  log "restarting ${SERVICE_NAME}"
  systemctl restart "${SERVICE_NAME}"
else
  log "not restarting ${SERVICE_NAME}; set CONTENT_RESTART_SERVICE=1 to restart after publish"
fi

log "publish complete: ${CHECKOUT_DIR} -> ${SERVE_ROOT_DIR}"
