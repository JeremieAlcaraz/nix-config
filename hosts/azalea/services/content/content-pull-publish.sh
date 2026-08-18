#!/usr/bin/env bash
set -euo pipefail

APP_DIR="${CONTENT_APP_DIR:-/opt/daisy-apps/content}"
CHECKOUT_DIR="${CONTENT_CHECKOUT_DIR:-${APP_DIR}/knowledge}"
SERVE_ROOT_DIR="${CONTENT_SERVE_ROOT_DIR:-${APP_DIR}/serve-root}"
RELEASES_DIR="${CONTENT_RELEASES_DIR:-${APP_DIR}/serve-root-releases}"
SURREAL_DIR="${CONTENT_SURREAL_DIR:-${APP_DIR}/surreal}"
REPO_URL="${CONTENT_REPO_URL:-https://host.tailnet.example/jeremiealcaraz/j12zcontent.git}"
BRANCH="${CONTENT_BRANCH:-main}"
REQUESTED_COMMIT="${CONTENT_PUBLISH_COMMIT:-}"
SERVICE_NAME="${CONTENT_SERVICE_NAME:-content.service}"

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

atomic_symlink() {
  local target="$1" link="$2"
  python3 - "$target" "$link" <<'PYLINK'
import os, sys

target, link = sys.argv[1:]
tmp = f"{link}.tmp.{os.getpid()}"
try:
    os.unlink(tmp)
except FileNotFoundError:
    pass
os.symlink(target, tmp)
os.replace(tmp, link)
PYLINK
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --commit)
      [[ $# -ge 2 ]] || fail "--commit requires a full Git SHA"
      REQUESTED_COMMIT="$2"
      shift 2
      ;;
    *)
      fail "unknown argument: $1"
      ;;
  esac
done

if [[ -n "$REQUESTED_COMMIT" && ! "$REQUESTED_COMMIT" =~ ^[0-9a-f]{40}$ ]]; then
  fail "requested commit must be a full lowercase Git SHA"
fi

preflight_tailnet_dns() {
  if [[ -x /opt/daisy-apps/_shared/wait-tailscale-dns.sh ]]; then
    /opt/daisy-apps/_shared/wait-tailscale-dns.sh host.tailnet.example
  fi
}

command -v git >/dev/null 2>&1 || fail "missing git"
command -v just >/dev/null 2>&1 || fail "missing just"
command -v python3 >/dev/null 2>&1 || fail "missing python3"
command -v rsync >/dev/null 2>&1 || fail "missing rsync"
command -v curl >/dev/null 2>&1 || fail "missing curl"

preflight_tailnet_dns

mkdir -p "${APP_DIR}" "${SURREAL_DIR}" "${RELEASES_DIR}"

cleanup() {
  if [[ -n "${tmp_release:-}" && -d "${tmp_release}" ]]; then
    rm -rf "${tmp_release}"
  fi
}
trap cleanup EXIT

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
  git -C "${CHECKOUT_DIR}" remote set-url origin "${REPO_URL}"
  git -C "${CHECKOUT_DIR}" fetch origin "${BRANCH}"
  remote_commit="$(git -C "${CHECKOUT_DIR}" rev-parse "origin/${BRANCH}")"
  if [[ -n "${REQUESTED_COMMIT}" && "${remote_commit}" != "${REQUESTED_COMMIT}" ]]; then
    fail "requested commit ${REQUESTED_COMMIT} is not origin/${BRANCH} (${remote_commit})"
  fi
  git -C "${CHECKOUT_DIR}" checkout "${BRANCH}"
  git -C "${CHECKOUT_DIR}" reset --hard "${remote_commit}" >/dev/null
fi

log "validating content checkout"
just --justfile "${CHECKOUT_DIR}/justfile" --working-directory "${CHECKOUT_DIR}" validate

CONTENT_ROOT_DIR="${CONTENT_CONTENT_ROOT:-${CHECKOUT_DIR}/content}"
if [[ ! -f "${CHECKOUT_DIR}/index.md" ]]; then
  fail "validated checkout is missing repository index: ${CHECKOUT_DIR}/index.md"
fi

PUBLISHED_COMMIT="$(git -C "${CHECKOUT_DIR}" rev-parse HEAD)"
if [[ -n "${REQUESTED_COMMIT}" && "${PUBLISHED_COMMIT}" != "${REQUESTED_COMMIT}" ]]; then
  fail "checkout commit mismatch: expected ${REQUESTED_COMMIT}, got ${PUBLISHED_COMMIT}"
fi
PUBLISHED_HEAD="${PUBLISHED_COMMIT:0:12}"
RELEASE_DIR="${RELEASES_DIR}/${PUBLISHED_COMMIT}"
active_head=""
if [[ -f "${SERVE_ROOT_DIR}/.content-published-commit" ]]; then
  active_head="$(tr -d '\n' < "${SERVE_ROOT_DIR}/.content-published-commit")"
fi
if [[ -z "${REQUESTED_COMMIT}" && "${active_head}" == "${PUBLISHED_COMMIT}" ]]; then
  if curl -m 5 -fsS "http://127.0.0.1:3011/api/kiwi/tree" >/dev/null 2>&1 \
    && curl -m 5 -fsS "http://127.0.0.1:3011/raw/assets/mimicontent-logo.png" >/dev/null 2>&1; then
    log "release ${PUBLISHED_HEAD} is already active and healthy; nothing to publish"
    exit 0
  fi
  log "release ${PUBLISHED_HEAD} is active but unhealthy; rebuilding it"
fi
tmp_release="${RELEASES_DIR}/.${PUBLISHED_COMMIT}.tmp.$$"
rm -rf "${tmp_release}"
mkdir -p "${tmp_release}"

log "building filtered KiwiFS release ${PUBLISHED_HEAD} from .kiwiignore policy"
IGNORE_FILE="${CHECKOUT_DIR}/.kiwiignore"
if [[ ! -f "${IGNORE_FILE}" ]]; then
  fail "validated checkout is missing .kiwiignore policy: ${IGNORE_FILE}"
fi
log "source root: ${CONTENT_ROOT_DIR}; branding config: ${CONTENT_ROOT_DIR}/.kiwi/config.toml"
tmp_serve_root="${tmp_release}"
python3 - "${CONTENT_ROOT_DIR}" "${tmp_serve_root}" "${IGNORE_FILE}" "${ALWAYS_EXCLUDED_PATHS[@]}" <<'PYBUILDROOT'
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
cp "${CHECKOUT_DIR}/index.md" "${tmp_serve_root}/index.md"
if [[ -f "${CONTENT_ROOT_DIR}/.kiwi/config.toml" ]]; then
  cp "${CONTENT_ROOT_DIR}/.kiwi/config.toml" "${tmp_serve_root}/.kiwi/config.toml"
fi
for path in "${TECHNICAL_PATHS[@]}"; do
  if [[ -e "${tmp_serve_root}/${path}" ]]; then
    fail "technical path leaked into filtered serve-root: ${path}"
  fi
done
printf '%s\n' "${PUBLISHED_COMMIT}" > "${tmp_release}/.content-published-commit"
printf '%s\n' "${PUBLISHED_HEAD}" > "${tmp_release}/.content-published-head"
PUBLISHED_AT="$(date -u +"%Y-%m-%dT%H:%M:%SZ")"
printf '%s\n' "${PUBLISHED_AT}" > "${tmp_release}/.content-published-at"
python3 - "${tmp_release}" "${PUBLISHED_COMMIT}" "${PUBLISHED_AT}" > "${RELEASES_DIR}/${PUBLISHED_COMMIT}.manifest.json.tmp" <<'PYMANIFEST'
import hashlib, json, os, sys
from pathlib import Path
root = Path(sys.argv[1])
files = []
for path in sorted(root.rglob('*')):
    if path.is_file():
        rel = path.relative_to(root).as_posix()
        files.append({'path': rel, 'sha256': hashlib.sha256(path.read_bytes()).hexdigest()})
print(json.dumps({'schemaVersion': '1', 'commit': sys.argv[2], 'publishedAt': sys.argv[3], 'files': files}, sort_keys=True))
PYMANIFEST
mv "${RELEASES_DIR}/${PUBLISHED_COMMIT}.manifest.json.tmp" "${RELEASES_DIR}/${PUBLISHED_COMMIT}.manifest.json"
if [[ -e "${RELEASE_DIR}" ]]; then
  rm -rf "${RELEASE_DIR}"
fi
mv "${tmp_release}" "${RELEASE_DIR}"

previous_target="$(readlink -f "${SERVE_ROOT_DIR}" 2>/dev/null || true)"
if [[ -d "${SERVE_ROOT_DIR}" && ! -L "${SERVE_ROOT_DIR}" ]]; then
  legacy_dir="${RELEASES_DIR}/legacy-$(date -u +%Y%m%dT%H%M%SZ)-$$"
  mv "${SERVE_ROOT_DIR}" "${legacy_dir}"
  previous_target="${legacy_dir}"
fi
if [[ -n "${previous_target}" && -d "${previous_target}" && "${previous_target}" != "${RELEASE_DIR}" ]]; then
  atomic_symlink "${previous_target}" "${APP_DIR}/serve-root-previous"
fi
atomic_symlink "${RELEASE_DIR}" "${SERVE_ROOT_DIR}"

wait_for_tree() {
  for _ in $(seq 1 60); do
    if curl -m 2 -fsS "http://127.0.0.1:3011/api/kiwi/tree" >/dev/null; then
      return 0
    fi
    sleep 1
  done
  return 1
}

command -v systemctl >/dev/null 2>&1 || fail "content release requires systemctl"
log "restarting ${SERVICE_NAME} for release ${PUBLISHED_HEAD}"
if ! systemctl restart "${SERVICE_NAME}" || ! wait_for_tree; then
  log "release service did not become ready within 60 seconds"
  if [[ -n "${previous_target}" && -d "${previous_target}" ]]; then
    atomic_symlink "${previous_target}" "${SERVE_ROOT_DIR}"
    systemctl restart "${SERVICE_NAME}" || true
    wait_for_tree || true
  fi
  fail "release ${PUBLISHED_HEAD} failed service smoke; previous release restored"
fi

python3 - "${RELEASES_DIR}" <<'PYRETENTION'
import shutil, sys
from pathlib import Path
root = Path(sys.argv[1])
releases = sorted(
    (path for path in root.iterdir() if path.is_dir() and len(path.name) == 40 and all(c in '0123456789abcdef' for c in path.name)),
    key=lambda path: path.stat().st_mtime,
    reverse=True,
)
for path in releases[3:]:
    shutil.rmtree(path)
PYRETENTION
log "publish complete: ${CHECKOUT_DIR} -> ${SERVE_ROOT_DIR} (${PUBLISHED_HEAD})"
