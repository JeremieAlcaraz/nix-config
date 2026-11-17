#!/usr/bin/env bash
# Read-only Notion credential check on Hyacinth: never decrypts, writes, restarts or prints credentials.
# The value is converged from 1Password by `just hyacinth-env-secrets` (infra#902).
set -euo pipefail
set +x
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
case "${1:-check}" in
  check) ;;
  *) echo 'usage: notion-secrets.sh [check]  (values: just hyacinth-env-secrets)' >&2; exit 2 ;;
esac
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  'pct exec 113 -- /root/c/hermes-agent/venv/bin/python - check' <"$ROOT/hosts/hyacinth/scripts/notion-runtime.py"
