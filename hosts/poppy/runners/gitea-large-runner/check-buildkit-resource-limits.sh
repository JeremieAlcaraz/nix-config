#!/usr/bin/env bash
set -euo pipefail

MAX_MEMORY_BYTES="${MAX_MEMORY_BYTES:-12884901888}" # 12 GiB
MAX_CPUS="${MAX_CPUS:-4}"

CONTAINER_CLI="${CONTAINER_CLI:-}"
if [[ -z "${CONTAINER_CLI}" ]]; then
  if command -v podman >/dev/null 2>&1; then
    CONTAINER_CLI="podman"
  elif command -v docker >/dev/null 2>&1; then
    CONTAINER_CLI="docker"
  else
    echo "[ERROR] podman or docker is required" >&2
    exit 1
  fi
fi

mapfile -t buildkit_ids < <("${CONTAINER_CLI}" ps -a --filter 'name=buildx_buildkit' --format '{{.ID}}')

if [[ "${#buildkit_ids[@]}" -eq 0 ]]; then
  echo "[INFO] no buildx_buildkit containers found"
  exit 0
fi

inspect_json="$(mktemp)"
trap 'rm -f "${inspect_json}"' EXIT
"${CONTAINER_CLI}" inspect "${buildkit_ids[@]}" > "${inspect_json}"

python3 - "${MAX_MEMORY_BYTES}" "${MAX_CPUS}" "${inspect_json}" <<'PY'
import json
import sys

max_memory = int(sys.argv[1])
max_cpus = float(sys.argv[2])
inspect_path = sys.argv[3]
with open(inspect_path, encoding="utf-8") as fh:
    containers = json.load(fh)
failed = False

for container in containers:
    name = container.get("Name", "<unknown>").lstrip("/")
    host = container.get("HostConfig") or {}
    memory = int(host.get("Memory") or 0)
    nano_cpus = int(host.get("NanoCpus") or 0)
    cpu_quota = int(host.get("CpuQuota") or 0)
    cpu_period = int(host.get("CpuPeriod") or 0)

    cpu_limit = None
    if nano_cpus > 0:
        cpu_limit = nano_cpus / 1_000_000_000
    elif cpu_quota > 0 and cpu_period > 0:
        cpu_limit = cpu_quota / cpu_period

    if memory <= 0 or memory > max_memory:
        print(f"[ERROR] {name}: memory limit is {memory}, expected 1..{max_memory}", file=sys.stderr)
        failed = True
    else:
        print(f"[OK] {name}: memory limit {memory} <= {max_memory}")

    if cpu_limit is None or cpu_limit > max_cpus:
        observed = "unlimited" if cpu_limit is None else f"{cpu_limit:g}"
        print(f"[ERROR] {name}: CPU limit is {observed}, expected <= {max_cpus:g}", file=sys.stderr)
        failed = True
    else:
        print(f"[OK] {name}: CPU limit {cpu_limit:g} <= {max_cpus:g}")

sys.exit(1 if failed else 0)
PY
