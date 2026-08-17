#!/usr/bin/env bash
# Ensure baseline packages required by the apply pipeline are present on wisteria.
# ops/proxmox/lxc-app-host/provision-host.sh only installs ca-certificates/curl/openssh-server;
# app-apply.sh (rsync) and install-iii.sh (jq) need more than that base image provides.
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: bootstrap-packages.sh [dry-run|apply]" >&2; exit 2 ;; esac

CT_HOST="host.tailnet.example"
PACKAGES="rsync jq curl ca-certificates"

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: would ensure packages present on ${CT_HOST}: ${PACKAGES}"
  exit 0
fi

tailscale ssh "root@${CT_HOST}" \
  "DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends ${PACKAGES}"
