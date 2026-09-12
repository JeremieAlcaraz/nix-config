#!/usr/bin/env bash
set -euo pipefail

if [[ "$#" -lt 2 || "$#" -gt 4 ]]; then
  echo "Usage: $0 <host> <url> [allow|deny] [ssh|tailscale-ssh]" >&2
  exit 2
fi

HOST="$1"
URL="$2"
EXPECTATION="${3:-allow}"
TRANSPORT="${4:-tailscale-ssh}"

case "$EXPECTATION" in
  allow|deny) ;;
  *) echo "ERROR: expectation must be allow or deny" >&2; exit 2 ;;
esac
case "$TRANSPORT" in
  ssh) REMOTE_SHELL=(ssh) ;;
  tailscale-ssh) REMOTE_SHELL=(tailscale ssh) ;;
  *) echo "ERROR: transport must be ssh or tailscale-ssh" >&2; exit 2 ;;
esac

URL_HOST="${URL#*://}"
URL_HOST="${URL_HOST%%/*}"
URL_HOST="${URL_HOST%%:*}"

set +e
"${REMOTE_SHELL[@]}" "$HOST" sh -s -- "$URL" "$URL_HOST" <<'REMOTE'
set -u
URL="$1"
URL_HOST="$2"
printf 'source-host: '
hostname
if command -v tailscale >/dev/null 2>&1; then
  printf 'source-ip: '
  tailscale ip -4
fi
if command -v getent >/dev/null 2>&1; then
  printf 'destination: '
  getent ahostsv4 "$URL_HOST" | awk 'NR == 1 { print $1 }'
fi
curl --noproxy '*' -fsS --max-time 12 "$URL"
REMOTE
rc=$?
set -e

if [[ "$EXPECTATION" == "allow" ]]; then
  [[ "$rc" -eq 0 ]] || {
    echo "ERROR: expected $HOST to reach $URL (curl exit $rc)" >&2
    exit 1
  }
  echo
  echo "ALLOW verified from $HOST"
else
  [[ "$rc" -ne 0 ]] || {
    echo "ERROR: expected $HOST to be denied access to $URL" >&2
    exit 1
  }
  echo "DENY verified from $HOST (curl exit $rc)"
fi
