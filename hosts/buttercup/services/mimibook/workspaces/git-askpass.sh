#!/usr/bin/env bash
set -euo pipefail
case "${1:-}" in
  *Username*) printf '%s\n' "${GITEA_USERNAME:?missing GITEA_USERNAME}" ;;
  *Password*) printf '%s\n' "${GITEA_TOKEN:?missing GITEA_TOKEN}" ;;
  *) exit 1 ;;
esac
