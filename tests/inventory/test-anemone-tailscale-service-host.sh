#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
RECONCILE="$ROOT/hosts/anemone/services/tailscale-service-host/reconcile.sh"
UNIT="$ROOT/hosts/anemone/services/tailscale-service-host/anemone-tailscale-service-host.service"
DEPLOY="$ROOT/hosts/anemone/scripts/configure-tailscale-service-host.sh"
SERVICES="$ROOT/ops/tailscale/services.json"
RUNBOOK="$ROOT/hosts/anemone/runbook.md"
HOST_CHECK="$ROOT/hosts/anemone/scripts/check.sh"
JUSTFILE="$ROOT/justfile"

fail() { echo "Anemone Tailscale service-host test failed: $*" >&2; exit 1; }

for file in "$RECONCILE" "$DEPLOY"; do
  [[ -x "$file" ]] || fail "$file is not executable"
  bash -n "$file"
done
[[ -f "$UNIT" ]] || fail "systemd unit is missing"

for directive in \
  'Wants=network-online.target tailscaled.service mimifit-pocketbase.service mimifit-pi-web.service caddy.service' \
  'After=network-online.target tailscaled.service mimifit-pocketbase.service mimifit-pi-web.service caddy.service' \
  'BindsTo=tailscaled.service' \
  'PartOf=tailscaled.service' \
  'RemainAfterExit=yes' \
  'Restart=on-failure' \
  'WantedBy=multi-user.target'; do
  grep -Fqx "$directive" "$UNIT" || fail "missing unit directive: $directive"
done

! grep -Eq 'tailscale (serve reset|up .*--reset|up --reset)' "$RECONCILE" "$DEPLOY" || fail "forbidden global reset found"
! grep -Fq 'serve drain' "$RECONCILE" || fail "boot reconciliation must not drain healthy connections"
# shellcheck disable=SC2016
grep -Fq '.services[$service].advertised != false' "$RECONCILE" || fail "advertised state is not verified"
grep -Fq 'ops/tailscale/services.json' "$DEPLOY" || fail "declarative inventory source is missing"
grep -Fq 'systemctl restart anemone-tailscale-service-host.service' "$DEPLOY" || fail "redeploy does not restart a stale revision"

grep -Fqx '      source: services/tailscale-service-host' "$ROOT/hosts/anemone/inventory.yaml" || fail "service directory is not declared as an Anemone workload"

for service in mimifit-pocketbase mimifit-assistant mimifit-web; do
  [[ "$(jq --arg service "$service" '[.services[] | select(.name == $service and .host == "root@anemone")] | length' "$SERVICES")" == 1 ]] \
    || fail "$service declaration missing or duplicated"
done

fake="$(mktemp -d)"
trap 'rm -rf "$fake"' EXIT
awk '/^service_host_check=.*cat <<'"'"'REMOTE'"'"'/{capture=1; next} capture && /^REMOTE$/{exit} capture' "$HOST_CHECK" >"$fake/remote-check.sh"
dash -n "$fake/remote-check.sh"
cat >"$fake/services.tsv" <<'EOF'
mimifit-pocketbase	8090	http
mimifit-assistant	8093	http
mimifit-web	8092	http
EOF
cat >"$fake/curl" <<'EOF'
#!/usr/bin/env bash
printf 'curl %s\n' "$*" >>"$FAKE_LOG"
exit 0
EOF
cat >"$fake/tailscale" <<'EOF'
#!/usr/bin/env bash
printf 'tailscale %s\n' "$*" >>"$FAKE_LOG"
if [[ "$1 $2" == 'status --json' ]]; then
  printf '%s\n' '{"BackendState":"Running","Self":{"Online":true}}'
elif [[ "$1 $2 $3" == 'serve get-config --all' ]]; then
  if [[ "${FAKE_ADVERTISED_FALSE:-0}" == 1 ]]; then
    advertised=',"advertised":false'
  else
    advertised=''
  fi
  printf '%s\n' "{\"version\":\"0.0.1\",\"services\":{\"svc:mimifit-pocketbase\":{\"endpoints\":{\"tcp:443\":\"http://127.0.0.1:8090\"}$advertised},\"svc:mimifit-assistant\":{\"endpoints\":{\"tcp:443\":\"http://127.0.0.1:8093\"}},\"svc:mimifit-web\":{\"endpoints\":{\"tcp:443\":\"http://127.0.0.1:8092\"}}}}"
fi
EOF
chmod +x "$fake/curl" "$fake/tailscale"
FAKE_LOG="$fake/calls.log" \
TAILSCALE_BIN="$fake/tailscale" \
CURL_BIN="$fake/curl" \
ANEMONE_TAILSCALE_SERVICES_FILE="$fake/services.tsv" \
ANEMONE_TAILSCALE_MAX_ATTEMPTS=1 \
ANEMONE_TAILSCALE_RETRY_SECONDS=0 \
  "$RECONCILE" >/dev/null

[[ "$(grep -c '^tailscale serve advertise svc:' "$fake/calls.log")" == 3 ]] || fail "expected exactly three targeted advertise calls"
[[ "$(grep -c '^tailscale serve --yes --bg --service=svc:' "$fake/calls.log")" == 3 ]] || fail "expected exactly three canonical serve calls"
for expected in \
  '--service=svc:mimifit-pocketbase --https=443 http://127.0.0.1:8090' \
  '--service=svc:mimifit-assistant --https=443 http://127.0.0.1:8093' \
  '--service=svc:mimifit-web --https=443 http://127.0.0.1:8092'; do
  grep -Fq -- "$expected" "$fake/calls.log" || fail "missing reconciliation call: $expected"
done
! grep -Eq 'serve (drain|reset)|up .*--reset' "$fake/calls.log" || fail "runtime invoked a forbidden command"
if FAKE_LOG="$fake/calls-false.log" \
  FAKE_ADVERTISED_FALSE=1 \
  TAILSCALE_BIN="$fake/tailscale" \
  CURL_BIN="$fake/curl" \
  ANEMONE_TAILSCALE_SERVICES_FILE="$fake/services.tsv" \
  ANEMONE_TAILSCALE_MAX_ATTEMPTS=1 \
  ANEMONE_TAILSCALE_RETRY_SECONDS=0 \
  "$RECONCILE" >/dev/null 2>&1; then
  fail "explicit advertised=false was accepted"
fi

plan="$($DEPLOY dry-run)"
grep -Fq 'No service, systemd, Tailscale, policy or application mutation was performed.' <<<"$plan" || fail "dry-run contract is incomplete"
if "$DEPLOY" apply WRONG >/dev/null 2>&1; then
  fail "deploy accepted an invalid confirmation"
fi

grep -Fqx 'anemone-tailscale-service-host-test:' "$JUSTFILE" || fail "focused test recipe is missing"
grep -Fqx 'anemone-tailscale-service-host mode='"'"'dry-run'"'"' confirmation='"'"''"'"':' "$JUSTFILE" || fail "deployment recipe is missing"
grep -Fq 'systemctl is-enabled --quiet anemone-tailscale-service-host.service' "$HOST_CHECK" || fail "host check does not require the reconciler"
# shellcheck disable=SC2016
grep -Fq '.services[$service].advertised != false' "$HOST_CHECK" || fail "host check does not validate advertisements"
! grep -Eq '(^|[[:space:]])yq([[:space:]]|$)' "$HOST_CHECK" || fail "host check must not depend on login-shell yq availability"
backup_contract="$(awk '
  /^  backup:$/ { in_backup=1; next }
  in_backup && /^  [a-z_]+:$/ { exit }
  in_backup { print }
' "$ROOT/hosts/anemone/inventory.yaml")"
grep -Fqx '    required: true' <<<"$backup_contract" || fail "backup required contract is missing"
grep -Fqx '    configured: true' <<<"$backup_contract" || fail "backup configured contract is missing"
grep -Fqx '    strategy: restic' <<<"$backup_contract" || fail "backup strategy contract is missing"
grep -Fq 'advertised": false' "$RUNBOOK" || fail "runbook diagnosis is missing"
grep -Fq 'just anemone-tailscale-service-host' "$RUNBOOK" || fail "runbook recovery command is missing"

printf 'Anemone Tailscale service-host tests passed: boot reconciliation, inventory, isolation and confirmation guardrails verified\n'
