#!/usr/bin/env bash
set -euo pipefail

PODMAN_SOCK="${PODMAN_SOCK:-/run/podman/podman.sock}"
DOCKER_COMPAT_SOCK="${DOCKER_COMPAT_SOCK:-/var/run/docker.sock}"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILDKIT_CHECK="${BUILDKIT_CHECK:-${SCRIPT_DIR}/check-buildkit-resource-limits.sh}"

mkdir -p "$(dirname "${PODMAN_SOCK}")"
mkdir -p "$(dirname "${DOCKER_COMPAT_SOCK}")"

ensure_docker_compat_socket() {
  if [[ -L "${DOCKER_COMPAT_SOCK}" ]]; then
    local target
    target="$(readlink "${DOCKER_COMPAT_SOCK}")"
    if [[ "${target}" == "${PODMAN_SOCK}" ]]; then
      return 0
    fi
    echo "[ERROR] ${DOCKER_COMPAT_SOCK} is a symlink to ${target}, expected ${PODMAN_SOCK}; refusing to replace it" >&2
    exit 1
  fi

  # A previous manual experiment left /var/run/docker.sock as a directory on
  # Poppy. Convert only the harmless empty-directory case; fail loudly if it has
  # contents so apply never deletes unknown long-lived state.
  if [[ -d "${DOCKER_COMPAT_SOCK}" ]]; then
    if find "${DOCKER_COMPAT_SOCK}" -mindepth 1 -print -quit | grep -q .; then
      echo "[ERROR] ${DOCKER_COMPAT_SOCK} is a non-empty directory; refusing to replace it" >&2
      exit 1
    fi
    rmdir "${DOCKER_COMPAT_SOCK}"
  fi

  if [[ -S "${DOCKER_COMPAT_SOCK}" ]]; then
    return 0
  fi

  if [[ -e "${DOCKER_COMPAT_SOCK}" ]]; then
    echo "[ERROR] ${DOCKER_COMPAT_SOCK} exists but is neither a socket nor the expected symlink" >&2
    exit 1
  fi

  ln -s "${PODMAN_SOCK}" "${DOCKER_COMPAT_SOCK}"
}

ensure_docker_compat_socket

if [[ "${1:-}" == "--require-podman-socket" ]]; then
  if [[ ! -S "${PODMAN_SOCK}" ]]; then
    echo "[ERROR] ${PODMAN_SOCK} is not an active socket" >&2
    exit 1
  fi
fi

if [[ -x "${BUILDKIT_CHECK}" ]]; then
  CONTAINER_CLI="${CONTAINER_CLI:-podman}" "${BUILDKIT_CHECK}" --fix
fi
