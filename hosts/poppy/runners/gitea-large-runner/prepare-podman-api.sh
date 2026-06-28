#!/usr/bin/env bash
set -euo pipefail

PODMAN_SOCK="/run/podman/podman.sock"
DOCKER_COMPAT_SOCK="/var/run/docker.sock"

mkdir -p /run/podman

# A previous manual experiment left /var/run/docker.sock as a directory on
# Poppy. Convert only the harmless empty-directory case; fail loudly if it has
# contents so apply never deletes unknown long-lived state.
if [[ -d "${DOCKER_COMPAT_SOCK}" && ! -L "${DOCKER_COMPAT_SOCK}" ]]; then
  if find "${DOCKER_COMPAT_SOCK}" -mindepth 1 -print -quit | grep -q .; then
    echo "[ERROR] ${DOCKER_COMPAT_SOCK} is a non-empty directory; refusing to replace it" >&2
    exit 1
  fi
  rmdir "${DOCKER_COMPAT_SOCK}"
fi

if [[ -e "${DOCKER_COMPAT_SOCK}" && ! -S "${DOCKER_COMPAT_SOCK}" && ! -L "${DOCKER_COMPAT_SOCK}" ]]; then
  echo "[ERROR] ${DOCKER_COMPAT_SOCK} exists but is neither a socket nor symlink" >&2
  exit 1
fi

if [[ ! -e "${DOCKER_COMPAT_SOCK}" ]]; then
  ln -s "${PODMAN_SOCK}" "${DOCKER_COMPAT_SOCK}"
fi
