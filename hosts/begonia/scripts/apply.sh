#!/usr/bin/env bash
# Begonia n'a pas de convergence host propre : le workspace passe par le module
# commun (`just workspace plan|apply begonia mimicompo`, infra#862) et le runtime
# applicatif MimiCompo est livré par infra#873. Ce script n'effectue aucune mutation.
set -euo pipefail
case "${1:-dry-run}" in
  dry-run|apply)
    echo 'begonia: no host-level convergence; use `just workspace plan begonia mimicompo` (infra#862) and the MimiCompo runtime from infra#873.'
    ;;
  *) echo 'usage: apply.sh [dry-run|apply]' >&2; exit 2 ;;
esac
