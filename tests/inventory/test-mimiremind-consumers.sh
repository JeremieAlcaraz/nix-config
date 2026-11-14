#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
AGENTS_ROOT="${AGENTS_ROOT:-$(cd "$ROOT/../agents" 2>/dev/null && pwd || true)}"
ASTER_SYNC="$ROOT/hosts/aster/scripts/sync-pi-runtime.sh"
ASTER_CHECK="$ROOT/hosts/aster/scripts/check.sh"
ASTER_RUN="$ROOT/hosts/aster/scripts/pi-task-run.sh"
ASTER_ENV="$ROOT/hosts/aster/services/ai-worker/pi-worker.env.example"
ASTER_CREDENTIAL="$ROOT/hosts/aster/scripts/install-mimiremind-credential.sh"
ASTER_SMOKE="$ROOT/hosts/aster/scripts/mimiremind-smoke.sh"
JASMINE_INSTALL="$ROOT/hosts/jasmine/services/mimirelation/install-mimiremind-credential.sh"
JASMINE_CHECK="$ROOT/hosts/jasmine/services/mimirelation/check-runtime.sh"
JASMINE_E2E="$ROOT/hosts/jasmine/services/mimirelation/mimiremind-e2e.sh"
LIVE_CHECK="$ROOT/scripts/mimiremind/check-consumers-live.sh"
DOC="$ROOT/docs/reference/mimiremind-consumers.md"

fail() { echo "MimiRemind consumer test failed: $*" >&2; exit 1; }

for script in "$ASTER_SYNC" "$ASTER_CHECK" "$ASTER_RUN" "$ASTER_CREDENTIAL" "$ASTER_SMOKE" "$JASMINE_INSTALL" "$JASMINE_CHECK" "$JASMINE_E2E" "$LIVE_CHECK"; do
  bash -n "$script"
done

for file in "$ASTER_SYNC" "$ASTER_CHECK"; do
  grep -Fq 'harness/pi/extensions/pi-mimiremind/index.ts' "$file" || fail "$file does not certify the renamed extension"
  grep -Fq 'extensions/reminderd' "$file" || fail "$file does not reject the legacy extension"
done
grep -Fq 'MIMIREMIND_SOURCE="pi-worker"' "$ASTER_RUN" || fail 'Aster launcher lacks stable consumer attribution'
grep -Fq 'MIMIREMIND_URL="https://host.tailnet.example"' "$ASTER_RUN" || fail 'Aster launcher lacks stable service URL'
grep -Fq 'source /etc/pi-worker/worker.env' "$ASTER_RUN" || fail 'Aster launcher does not load durable worker credentials'
grep -Fq 'source /etc/pi-worker/mimiremind.env' "$ASTER_RUN" || fail 'Aster launcher does not load its dedicated MimiRemind credential'
grep -Fq 'PROXMOX_CONFIG_PATH="${PROXMOX_CONFIG_PATH:-/etc/pi-worker/proxmox.env}"' "$ASTER_RUN" || fail 'Aster launcher permits pi-proxmox to write inside synchronized source'
grep -Fq '/etc/pi-worker/mimiremind.env' "$ASTER_ENV" || fail 'Aster worker template does not document the dedicated credential'
grep -Fq 'MIMIREMIND_SOURCE=pi-worker' "$ASTER_CREDENTIAL" || fail 'Aster credential installer lacks stable attribution'
grep -Fq "^MIMIREMIND_API_TOKEN=.+$" "$ASTER_CHECK" || fail 'Aster live check does not require the durable MimiRemind credential'
grep -Fq '"source":"pi-worker"' "$ASTER_SMOKE" || fail 'Aster API smoke lacks stable attribution'
grep -Fq 'DELETE' "$ASTER_SMOKE" || fail 'Aster API smoke does not cancel its controlled reminder'

grep -Fq 'https://host.tailnet.example' "$JASMINE_INSTALL" || fail 'Jasmine installer still defaults to a host-specific endpoint'
grep -Fq "sed -n 's/^MIMIREMIND_API_TOKEN=//p'" "$JASMINE_INSTALL" || fail 'Jasmine installer cannot migrate the endpoint without exporting the existing token'
grep -Fq 'MIMIREMIND_URL=https://host.tailnet.example' "$JASMINE_CHECK" || fail 'Jasmine runtime check does not enforce the stable endpoint'
grep -Fq '127.0.0.1:8181/health' "$JASMINE_CHECK" || fail 'Jasmine relay health is not checked'
grep -Fq "'/reminder-api'" "$JASMINE_CHECK" || fail 'Jasmine same-origin relay boundary is not checked'
grep -Fq 'mimiremind-live-smoke.mjs' "$JASMINE_E2E" || fail 'Jasmine idempotent live smoke is not wired'
grep -Fq 'source "$credential"' "$JASMINE_E2E" || fail 'Jasmine live smoke does not load its private credential'

grep -Fq 'root@aster https://host.tailnet.example/health allow' "$LIVE_CHECK" || fail 'Aster allow smoke missing'
grep -Fq 'just aster-mimiremind-smoke' "$LIVE_CHECK" || fail 'Aster authenticated API smoke missing'
grep -Fq 'root@jasmine https://host.tailnet.example/health allow' "$LIVE_CHECK" || fail 'Jasmine allow smoke missing'
grep -Fq 'root@anemone https://host.tailnet.example/health deny' "$LIVE_CHECK" || fail 'Anemone deny smoke missing'
grep -Fq 'root@acacia https://host.tailnet.example/health deny' "$LIVE_CHECK" || fail 'Acacia deny smoke missing'

for value in 'pi-local' 'pi-worker' 'mimirelation' 'Aucun profil Pi Telegram isolé n’est actuellement déployé'; do
  grep -Fq "$value" "$DOC" || fail "consumer classification missing: $value"
done

if [[ -n "$AGENTS_ROOT" && -d "$AGENTS_ROOT" ]]; then
  CONFIG="$AGENTS_ROOT/harness/pi/extensions/pi-mimiremind/config.ts"
  EXTENSION="$AGENTS_ROOT/harness/pi/extensions/pi-mimiremind/index.ts"
  PROFILE="$AGENTS_ROOT/harness/pi/packages/pi-telegram-channel/src/isolated/profile.ts"
  EXAMPLE="$AGENTS_ROOT/harness/pi/packages/pi-telegram-channel/config/isolated-runtimes.example.json"
  grep -Fq 'https://host.tailnet.example' "$CONFIG" || fail 'Pi extension lacks stable service default'
  grep -Fq 'MIMIREMIND_SOURCE' "$CONFIG" || fail 'Pi extension lacks consumer attribution configuration'
  grep -Fq 'source,' "$EXTENSION" || fail 'Pi create payload lacks consumer attribution'
  grep -Fq 'mimiremindSource' "$PROFILE" || fail 'isolated profile schema lacks explicit attribution'
  tools="$(jq -c '.profiles[] | select(.mimiremindSource != null) | .tools | sort' "$EXAMPLE")"
  [[ "$tools" == '["cancel_reminder","create_reminder","list_reminders","read"]' ]] || fail 'reminder-enabled Telegram profile has an unexpected tool grant'
  ! jq -e '.profiles[] | select(.mimiremindSource != null) | .tools[] | select(. == "bash")' "$EXAMPLE" >/dev/null || fail 'reminder-enabled Telegram profile grants bash'
fi

echo 'MimiRemind consumer declaration tests passed'
