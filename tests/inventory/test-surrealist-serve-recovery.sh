#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
HELPER="$ROOT/hosts/mimosa/services/j12zdotcom/scripts/surrealist-serve-reconcile.sh"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
export RECOVERY_TEST_LOG="$work/calls"
export PATH="$work:$PATH"
cat >"$work/timeout" <<'EOF'
#!/usr/bin/env bash
exit "${BACKEND_RC:-0}"
EOF
cat >"$work/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
case "$*" in
  'serve status --json')
    if [[ "$CONFIG_PRESENT" == 1 ]]; then
      printf '%s\n' '{"Services":{"svc:j12z-surrealist":{"TCP":{"443":{"TCPForward":"127.0.0.1:8443"}}}}}'
    else
      printf '%s\n' '{}'
    fi ;;
  'debug prefs')
    if [[ "$ADVERTISEMENT_PRESENT" == 1 ]]; then
      printf '%s\n' '{"AdvertiseServices":["svc:j12z-surrealdb","svc:j12z-surrealist"]}'
    else
      printf '%s\n' '{"AdvertiseServices":["svc:j12z-surrealdb"]}'
    fi ;;
  *) printf '%s\n' "$*" >>"$RECOVERY_TEST_LOG" ;;
esac
EOF
chmod +x "$work/timeout" "$work/tailscale"
export CONFIG_PRESENT=1 ADVERTISEMENT_PRESENT=1
bash "$HELPER"
[[ ! -e "$RECOVERY_TEST_LOG" ]] # Un état sain ne provoque aucune écriture.
export ADVERTISEMENT_PRESENT=0
bash "$HELPER"
[[ "$(wc -l <"$RECOVERY_TEST_LOG" | tr -d ' ')" == 1 ]]
grep -Fxq 'serve advertise svc:j12z-surrealist' "$RECOVERY_TEST_LOG"
: >"$RECOVERY_TEST_LOG"
export CONFIG_PRESENT=0
bash "$HELPER"
[[ "$(wc -l <"$RECOVERY_TEST_LOG" | tr -d ' ')" == 2 ]]
grep -Fxq 'serve --yes --bg --service=svc:j12z-surrealist --tcp=443 tcp://127.0.0.1:8443' "$RECOVERY_TEST_LOG"
: >"$RECOVERY_TEST_LOG"
export BACKEND_RC=1
if bash "$HELPER"; then
  echo 'backend failure should fail reconciliation' >&2
  exit 1
fi
[[ ! -s "$RECOVERY_TEST_LOG" ]] # Backend indisponible : aucune mutation réseau.
printf '%s\n' 'Surrealist recovery behavior tests passed'
