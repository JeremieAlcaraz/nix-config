#!/usr/bin/env bash
set -euo pipefail

if [ "$#" -lt 3 ] || [ "$#" -gt 5 ]; then
  echo "Usage: $0 <host> <service> <port> [mode] [transport]" >&2
  echo "Modes: http (default), https-insecure, tls-terminated-tcp, tcp" >&2
  echo "Transports: ssh (default), tailscale-ssh" >&2
  exit 1
fi

HOST="$1"
SERVICE="$2"
PORT="$3"
MODE="${4:-http}"
TRANSPORT="${5:-ssh}"
SVC="svc:${SERVICE#svc:}"

case "$TRANSPORT" in
  ssh) REMOTE_SHELL=(ssh) ;;
  tailscale-ssh) REMOTE_SHELL=(tailscale ssh) ;;
  *) echo "ERROR: unsupported remote transport: $TRANSPORT" >&2; exit 2 ;;
esac

echo "Configuring Tailscale service ${SVC} on ${HOST} -> 127.0.0.1:${PORT}"

# Run the resilient sequence on the target host:
# 1) pre-check local backend
# 2) drain+advertise to clear stale pending states
# 3) serve --service
# 4) if approval warning appears, retry drain+advertise+serve once
"${REMOTE_SHELL[@]}" "$HOST" bash -s -- "$PORT" "$SVC" "$HOST" "$MODE" <<'REMOTE'
set -euo pipefail

PORT="$1"
SVC="$2"
HOST_NAME="$3"
MODE="$4"

if [[ "$(id -u)" -ne 0 ]] && command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
  TAILSCALE=(sudo -n tailscale)
else
  TAILSCALE=(tailscale)
fi

# HTTP modes accept any response (including auth-gated 4xx). Raw TCP mode
# deliberately checks only the socket: a TLS backend may reject probes whose
# SNI does not match its private custom domain.
case "${MODE}" in
  unix)
    HTTP_CODE=$(sudo -n curl --unix-socket "$PORT" -o /dev/null -s -w "%{http_code}" --max-time 5 http://localhost/ || true)
    ;;
  http|tls-terminated-tcp)
    CHECK_URL="http://127.0.0.1:${PORT}"
    CURL_FLAGS=()
    HTTP_CODE=$(curl "${CURL_FLAGS[@]}" -o /dev/null -s -w "%{http_code}" --max-time 5 "${CHECK_URL}" || true)
    ;;
  https-insecure)
    CHECK_URL="https://127.0.0.1:${PORT}"
    CURL_FLAGS=(-k)
    HTTP_CODE=$(curl "${CURL_FLAGS[@]}" -o /dev/null -s -w "%{http_code}" --max-time 5 "${CHECK_URL}" || true)
    ;;
  tcp)
    if timeout 5 bash -c "</dev/tcp/127.0.0.1/${PORT}" >/dev/null 2>&1; then
      HTTP_CODE=200
    else
      HTTP_CODE=000
    fi
    ;;
  *)
    echo "ERROR: unsupported Tailscale serve mode for ${SVC}: ${MODE}" >&2
    exit 1
    ;;
esac
if [[ -z "${HTTP_CODE}" || "${HTTP_CODE}" == "000" ]]; then
  echo "ERROR: backend not reachable on ${HOST_NAME}:127.0.0.1:${PORT}" >&2
  exit 1
fi

"${TAILSCALE[@]}" serve drain "${SVC}" >/dev/null 2>&1 || true
"${TAILSCALE[@]}" serve advertise "${SVC}" >/dev/null 2>&1 || true

case "${MODE}" in
  unix)
    SERVE_ARGS=(--https=443 "unix:${PORT}")
    ;;
  http)
    SERVE_ARGS=(--https=443 "http://127.0.0.1:${PORT}")
    ;;
  https-insecure)
    SERVE_ARGS=(--https=443 "https+insecure://127.0.0.1:${PORT}")
    ;;
  tls-terminated-tcp)
    SERVE_ARGS=(--tls-terminated-tcp=443 "127.0.0.1:${PORT}")
    ;;
  tcp)
    SERVE_ARGS=(--tcp=443 "tcp://127.0.0.1:${PORT}")
    ;;
  *)
    echo "ERROR: unsupported Tailscale serve mode for ${SVC}: ${MODE}" >&2
    exit 1
    ;;
esac

set +e
OUT="$("${TAILSCALE[@]}" serve --yes --bg --service="${SVC}" "${SERVE_ARGS[@]}" 2>&1)"
SERVE_RC=$?
set -e
echo "${OUT}"

if echo "${OUT}" | grep -qi 'approval from an admin is required'; then
  "${TAILSCALE[@]}" serve drain "${SVC}" >/dev/null 2>&1 || true
  "${TAILSCALE[@]}" serve advertise "${SVC}" >/dev/null 2>&1 || true
  "${TAILSCALE[@]}" serve --yes --bg --service="${SVC}" "${SERVE_ARGS[@]}"
elif [[ "${SERVE_RC}" -ne 0 ]]; then
  echo "ERROR: tailscale serve failed for ${SVC} with exit code ${SERVE_RC}" >&2
  exit "${SERVE_RC}"
fi
REMOTE

echo "Service status on ${HOST}:"
"${REMOTE_SHELL[@]}" "$HOST" "tailscale serve status --json"
