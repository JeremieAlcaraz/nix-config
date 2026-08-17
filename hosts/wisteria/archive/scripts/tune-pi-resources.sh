#!/usr/bin/env bash
# TASK-PIIII-008: size the pi worker's microVM down from the 2048 MiB default,
# leaving headroom in wisteria's 2048 MiB LXC for the iii engine, the OS, and
# a future second worker.
#
# Sizing lives in the worker's OWN manifest (iii.worker.yaml `resources:`
# section, schema: crates/iii-worker/src/cli/worker_manifest.rs in
# iii-hq/iii), not in engine config or an env var. Only takes effect when the
# worker's VM next boots (`iii worker restart`).
set -euo pipefail
MODE="${1:-dry-run}"
case "$MODE" in dry-run|apply) ;; *) echo "Usage: tune-pi-resources.sh [dry-run|apply]" >&2; exit 2 ;; esac

CT_HOST="host.tailnet.example"
MANIFEST="/root/.iii/workers-bundle/pi/iii.worker.yaml"
CONFIG="/opt/daisy-apps/iiiobservability/config.yaml"
TARGET_MEMORY_MB=1024
TARGET_CPUS=2

if [[ "$MODE" == dry-run ]]; then
  cat <<EOF
DRY RUN: would size the pi worker's microVM on ${CT_HOST}
  - patch ${MANIFEST}: resources.memory=${TARGET_MEMORY_MB} resources.cpus=${TARGET_CPUS} (idempotent, skipped if already present)
  - iii worker restart pi (VM sizing only applies on next boot)
No SSH connection was opened and no remote mutation was performed.
EOF
  exit 0
fi

tailscale ssh "root@${CT_HOST}" "MANIFEST='${MANIFEST}' TARGET_MEMORY_MB='${TARGET_MEMORY_MB}' TARGET_CPUS='${TARGET_CPUS}' python3 -" <<'REMOTE'
import os

manifest = os.environ["MANIFEST"]
memory_mb = os.environ["TARGET_MEMORY_MB"]
cpus = os.environ["TARGET_CPUS"]

with open(manifest) as f:
    content = f.read()

if "resources:" in content:
    print(f"resources: block already present in {manifest}, leaving as-is")
else:
    content = content.rstrip("\n") + f"\n\nresources:\n  cpus: {cpus}\n  memory: {memory_mb}\n"
    with open(manifest, "w") as f:
        f.write(content)
    print(f"appended resources: cpus={cpus} memory={memory_mb} to {manifest}")
REMOTE

tailscale ssh "root@${CT_HOST}" "/root/.local/bin/iii --config '${CONFIG}' worker restart pi"

echo "Verifying the pi worker VM booted with the new sizing..."
tailscale ssh "root@${CT_HOST}" "ps aux | grep -F -- '--rootfs /root/.iii/managed/pi ' | grep -v grep | grep -oE -- '--ram [0-9]+|--vcpus [0-9]+'"
