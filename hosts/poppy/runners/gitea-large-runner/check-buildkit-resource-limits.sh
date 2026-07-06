#!/usr/bin/env bash
set -euo pipefail

MAX_MEMORY_BYTES="${MAX_MEMORY_BYTES:-12884901888}" # 12 GiB
MAX_MEMORY_HUMAN="${MAX_MEMORY_HUMAN:-12g}"
MAX_CPUS="${MAX_CPUS:-4}"
FIX_BUILDKIT_LIMITS="${FIX_BUILDKIT_LIMITS:-0}"

usage() {
  cat <<'EOF'
Usage: check-buildkit-resource-limits.sh [--fix]

Checks that buildx_buildkit* containers are bounded by MAX_MEMORY_BYTES and
MAX_CPUS. With --fix, first applies MAX_MEMORY_HUMAN/MAX_CPUS to every matching
BuildKit container using docker/podman update, then verifies the result.
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --fix)
      FIX_BUILDKIT_LIMITS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "[ERROR] unknown argument: $1" >&2
      usage >&2
      exit 2
      ;;
  esac
done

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

if [[ "${FIX_BUILDKIT_LIMITS}" == "1" ]]; then
  for id in "${buildkit_ids[@]}"; do
    name="$("${CONTAINER_CLI}" inspect --format '{{.Name}}' "${id}" | sed 's#^/##')"
    echo "[INFO] applying BuildKit limits to ${name}: memory=${MAX_MEMORY_HUMAN}, cpus=${MAX_CPUS}"
    "${CONTAINER_CLI}" update --memory "${MAX_MEMORY_HUMAN}" --cpus "${MAX_CPUS}" "${id}" >/dev/null
  done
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
