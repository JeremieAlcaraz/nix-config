#!/usr/bin/env bash
set -euo pipefail
ssh -o BatchMode=yes -o ConnectTimeout=10 root@tulip 'set -euo pipefail
  systemctl is-active --quiet gitea-large-runner.service
  /root/runners/gitea-large-runner/check-memory-available.sh
  /root/runners/gitea-large-runner/configure-standard-labels.sh check
  pgrep -x act_runner >/dev/null
  for command in buildah curl git jq nix node python3 rg shellcheck skopeo sudo; do
    command -v "$command" >/dev/null
  done
  nix --extra-experimental-features "nix-command flakes" --version >/dev/null
  ! command -v podman >/dev/null 2>&1
  ! command -v docker >/dev/null 2>&1
'
printf 'Tulip large-runner and ubuntu-latest host runner check OK\n'
