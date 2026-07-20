#!/usr/bin/env bash
set -euo pipefail
ssh -o BatchMode=yes -o ConnectTimeout=10 root@tulip '''set -e; systemctl is-active --quiet gitea-large-runner.service; /root/runners/gitea-large-runner/check-memory-available.sh; pgrep -x act_runner >/dev/null; ! command -v podman >/dev/null 2>&1; ! command -v docker >/dev/null 2>&1'''
printf 'Tulip runner check OK\n'
