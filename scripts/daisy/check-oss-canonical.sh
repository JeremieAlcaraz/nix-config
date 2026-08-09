#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RELEASE_CONF="${ROOT}/hosts/cosmos/services/oss/release.conf"
LEGACY_PATH="hosts/poppy/apps/oss"

[[ -f "${RELEASE_CONF}" ]] || { echo "[ERROR] missing canonical OSS release contract: ${RELEASE_CONF}" >&2; exit 1; }
# shellcheck source=/dev/null
source "${RELEASE_CONF}"

[[ "${OSS_SOURCE_REF:-}" =~ ^[0-9a-f]{40}$ ]] || {
  echo "[ERROR] OSS_SOURCE_REF must be a full 40-character commit in ${RELEASE_CONF}" >&2
  exit 1
}

if [[ -n "${OSS_IMAGE:-}" ]]; then
  echo "[ERROR] native Daisy OSS release contract must not define OSS_IMAGE" >&2
  exit 1
fi

base_ref="${BASE_REF:-HEAD^}"
if git -C "${ROOT}" rev-parse --verify "${base_ref}" >/dev/null 2>&1; then
  changed="$(git -C "${ROOT}" diff --name-only "${base_ref}"...HEAD)"
  legacy_changed="$(grep -E "^${LEGACY_PATH//\//\\/}(/|$)" <<<"${changed}" | grep -v "^${LEGACY_PATH//\//\\/}/README\\.md$" || true)"
  if [[ -n "${legacy_changed}" ]]; then
    echo "[ERROR] legacy Poppy OSS path changed:" >&2
    printf '%s\n' "${legacy_changed}" >&2
    echo "        Use hosts/cosmos/services/oss and just oss-deploy instead." >&2
    exit 1
  fi
fi

echo "[OK] OSS production ownership is Daisy/cosmos; legacy Poppy path is guarded"
