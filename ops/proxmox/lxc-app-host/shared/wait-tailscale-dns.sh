#!/usr/bin/env bash
set -euo pipefail

ATTEMPTS="${TAILSCALE_DNS_ATTEMPTS:-30}"
SLEEP_SECONDS="${TAILSCALE_DNS_SLEEP_SECONDS:-2}"
HOSTS=()

# Backward-compatible legacy form: wait-tailscale-dns.sh <host> <attempts> <sleep>
if [[ $# -ge 2 && "${1:-}" != --* && "${2:-}" =~ ^[0-9]+$ ]]; then
  HOSTS=("$1")
  ATTEMPTS="$2"
  if [[ $# -ge 3 && "${3:-}" =~ ^[0-9]+$ ]]; then
    SLEEP_SECONDS="$3"
  fi
  shift $#
fi

while [[ $# -gt 0 ]]; do
  case "$1" in
    --attempts)
      ATTEMPTS="${2:?missing value for --attempts}"
      shift 2
      ;;
    --sleep)
      SLEEP_SECONDS="${2:?missing value for --sleep}"
      shift 2
      ;;
    *)
      HOSTS+=("$1")
      shift
      ;;
  esac
done

if [[ "${#HOSTS[@]}" -eq 0 ]]; then
  HOSTS=("host.tailnet.example")
fi

log() { printf '[wait-tailscale-dns] %s\n' "$*" >&2; }

host_resolves() {
  getent hosts "$1" >/dev/null 2>&1
}

all_hosts_resolve_once() {
  local host
  for host in "${HOSTS[@]}"; do
    if ! host_resolves "${host}"; then
      return 1
    fi
  done
  return 0
}

wait_for_dns() {
  local i
  for i in $(seq 1 "${ATTEMPTS}"); do
    if all_hosts_resolve_once; then
      log "all requested hostnames resolved: ${HOSTS[*]}"
      return 0
    fi
    sleep "${SLEEP_SECONDS}"
  done
  return 1
}

print_unresolved() {
  local host unresolved=()
  for host in "${HOSTS[@]}"; do
    if ! host_resolves "${host}"; then
      unresolved+=("${host}")
    fi
  done
  if [[ "${#unresolved[@]}" -gt 0 ]]; then
    log "unresolved hostnames: ${unresolved[*]}"
  fi
}

if wait_for_dns; then
  exit 0
fi

print_unresolved
log "requested hostnames did not resolve via Tailscale DNS; restarting local tailscaled once"
if ! command -v systemctl >/dev/null 2>&1; then
  log "systemctl is unavailable; cannot restart tailscaled"
else
  systemctl restart tailscaled.service || systemctl restart tailscaled || true
fi

sleep 5

if wait_for_dns; then
  exit 0
fi

print_unresolved
echo "requested hostnames did not resolve via Tailscale DNS: ${HOSTS[*]}" >&2
exit 1
