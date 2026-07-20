#!/usr/bin/env bash
set -euo pipefail

PORT="${DOCUMENTS_PORT:-3013}"
HEALTH_URL="http://127.0.0.1:${PORT}/api/health"
ROOT_URL="http://127.0.0.1:${PORT}/"
GENERATED_URL="http://127.0.0.1:${PORT}/api/generated"
ENV_FILE="${DOCUMENTS_ENV_FILE:-/opt/daisy-apps/documents/.env}"
EXPECTED_GENERATED_DIR="${DOCUMENTS_GENERATED_DIR:-/opt/daisy-apps/documents/generated}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if ! systemctl is-active --quiet documents.service; then
  echo "documents.service is not active" >&2
  systemctl status documents.service --no-pager -l >&2 || true
  exit 1
fi

if ! systemctl is-active --quiet documents-proxy.service; then
  echo "documents-proxy.service is not active" >&2
  systemctl status documents-proxy.service --no-pager -l >&2 || true
  exit 1
fi

if [[ ! -f "$ENV_FILE" ]]; then
  echo "Documents environment file is missing: $ENV_FILE" >&2
  exit 1
fi

configured_generated_dir="$(sed -n 's/^GENERATED_ARTIFACTS_DIR=//p' "$ENV_FILE" | tail -1)"
if [[ "$configured_generated_dir" != "$EXPECTED_GENERATED_DIR" ]]; then
  echo "Unexpected GENERATED_ARTIFACTS_DIR: ${configured_generated_dir:-unset}" >&2
  echo "Expected: $EXPECTED_GENERATED_DIR" >&2
  exit 1
fi

if [[ ! -d "$EXPECTED_GENERATED_DIR" ]]; then
  echo "Generated artifacts directory is missing: $EXPECTED_GENERATED_DIR" >&2
  exit 1
fi

if [[ ! -w "$EXPECTED_GENERATED_DIR" ]]; then
  echo "Generated artifacts directory is not writable: $EXPECTED_GENERATED_DIR" >&2
  exit 1
fi

echo "Checking Documents health endpoint: ${HEALTH_URL}"
health_code="$(curl -s -o "$TMP_DIR/health.out" -w '%{http_code}' --max-time 12 "${HEALTH_URL}")"
if [[ "$health_code" != "200" ]]; then
  echo "Unexpected health HTTP status: ${health_code}" >&2
  head -40 "$TMP_DIR/health.out" >&2 || true
  exit 1
fi

echo "Checking Documents root endpoint: ${ROOT_URL}"
root_code="$(curl -s -o "$TMP_DIR/root.out" -w '%{http_code}' --max-time 12 "${ROOT_URL}")"
case "$root_code" in
  200|301|302|307|308) ;;
  *)
    echo "Unexpected root HTTP status: ${root_code}" >&2
    head -40 "$TMP_DIR/root.out" >&2 || true
    exit 1
    ;;
esac

echo "Checking generated artifacts contract: ${GENERATED_URL}"
curl -fsS --max-time 12 "$GENERATED_URL" >"$TMP_DIR/generated.json"
api_artifact_count="$(python3 - "$TMP_DIR/generated.json" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as handle:
    payload = json.load(handle)
if payload.get("object") != "list" or not isinstance(payload.get("data"), list):
    raise SystemExit("Malformed /api/generated response")
print(len(payload["data"]))
PY
)"
metadata_count="$(find "$EXPECTED_GENERATED_DIR" -mindepth 2 -maxdepth 2 -type f -name metadata.json | wc -l | tr -d ' ')"

if [[ "$api_artifact_count" != "$metadata_count" ]]; then
  echo "Generated artifact mismatch: api=$api_artifact_count metadata=$metadata_count" >&2
  exit 1
fi

while IFS= read -r -d '' metadata; do
  artifact_dir="$(dirname "$metadata")"
  if [[ ! -s "$artifact_dir/document.pdf" ]]; then
    echo "Generated artifact is missing document.pdf: $artifact_dir" >&2
    exit 1
  fi
done < <(find "$EXPECTED_GENERATED_DIR" -mindepth 2 -maxdepth 2 -type f -name metadata.json -print0)

if [[ "$api_artifact_count" == "0" ]]; then
  echo "WARN: no generated artifacts yet; the Documents Restic snapshot is expected to contain 0 B until the first document is generated"
else
  echo "Generated artifacts are persistent and coherent: count=$api_artifact_count"
fi

if command -v podman >/dev/null 2>&1 && podman ps --format '{{.Names}}' 2>/dev/null | grep -qx 'documents'; then
  echo "Unexpected running Podman container: documents" >&2
  exit 1
fi

if ! pgrep -af 'tsx server/prod.ts' >/dev/null; then
  echo "Documents native Node process not found" >&2
  exit 1
fi

echo "OK: Documents native runtime returned health=${health_code} root=${root_code} generated=${api_artifact_count}"
