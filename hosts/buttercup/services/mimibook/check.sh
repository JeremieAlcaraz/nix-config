#!/usr/bin/env bash
set -euo pipefail
trap 'printf "Mimibook runtime check failed at line %s\n" "$LINENO" >&2' ERR

SERVICE="mimibook.service"
BASE_URL="http://127.0.0.1:8765"
SOURCE_ROOT="/srv/mimibook/repo"
INSTALL_ROOT="/opt/infra/mimibook"
# shellcheck disable=SC1091
source "$INSTALL_ROOT/runtime-versions.conf"
# shellcheck disable=SC1091
source "$INSTALL_ROOT/source.env"
[[ "$PDF_REVIEW_SOURCE_COMMIT" =~ ^[0-9a-f]{40}$|^[0-9a-f]{64}$ ]] || { echo "invalid runtime source commit" >&2; exit 1; }

systemctl is-active --quiet "$SERVICE"
systemctl is-enabled --quiet "$SERVICE"
[[ "$(systemctl show -p User --value "$SERVICE")" == mimibook ]]
[[ "$(systemctl show -p Group --value "$SERVICE")" == mimibook ]]
[[ "$(systemctl show -p WorkingDirectory --value "$SERVICE")" == "$SOURCE_ROOT" ]]
systemctl cat "$SERVICE" | grep -Fq 'process-compose.mimibook.yaml'
systemctl cat "$SERVICE" | grep -Fq 'PDF_REVIEW_CHAT_ENABLED=true'
systemctl cat "$SERVICE" | grep -Fq 'PDF_REVIEW_PI_AGENT_DIR=/var/lib/mimibook/pi-agent'
# Pi uses Clover via models.json (key in /etc/mimibook/clover-api-key); no MiniMax identity may remain.
if grep -qi minimax /var/lib/mimibook/pi-agent/auth.json 2>/dev/null; then echo "stale MiniMax identity in pi-agent/auth.json" >&2; exit 1; fi
systemctl cat "$SERVICE" | grep -Fq 'EnvironmentFile=/opt/infra/mimibook/source.env'
systemctl cat "$SERVICE" | grep -Fq 'Environment=pnpm_config_store_dir=/var/cache/mimibook/pnpm-store'

[[ -f "$SOURCE_ROOT/.MIMIBOOK_MUTAGEN_MIRROR" ]]
[[ "$(stat -c '%U:%G:%a' "$SOURCE_ROOT/.MIMIBOOK_MUTAGEN_MIRROR")" == root:mimibook:444 ]]
[[ ! -e "$SOURCE_ROOT/.git" ]]
# Check the project pin as the service user, never from root's home.
cd "$SOURCE_ROOT"
python3 "$INSTALL_ROOT/check-package-managers.py" "$SOURCE_ROOT" "$PNPM_VERSION"
[[ "$($INSTALL_ROOT/node/bin/node --version)" == "v$NODE_VERSION" ]]
for cache in /var/cache/mimibook/corepack /var/cache/mimibook/pnpm-store; do
  [[ -z "$(find "$cache" -xdev \( ! -user mimibook -o ! -group mimibook \) -print -quit)" ]] || {
    echo "package-manager cache ownership drift: $cache" >&2; exit 1;
  }
  runuser -u mimibook -- test -w "$cache"
done
[[ "$(runuser -u mimibook -- env HOME=/srv/mimibook PATH="$INSTALL_ROOT/node/bin:/usr/bin:/bin" COREPACK_HOME=/var/cache/mimibook/corepack "$INSTALL_ROOT/node/bin/pnpm" --version)" == "$PNPM_VERSION" ]]
process_compose_output="$("$INSTALL_ROOT/bin/process-compose" version 2>&1)"
[[ "$process_compose_output" == *"v$PROCESS_COMPOSE_VERSION"* ]]
[[ "$("$INSTALL_ROOT/bin/just" --version)" == "just $JUST_VERSION" ]]
[[ "$("$INSTALL_ROOT/bin/typst" --version)" == "typst $TYPST_VERSION"* ]]
pandoc_output="$("$INSTALL_ROOT/bin/pandoc" --version)"
[[ "${pandoc_output%%$'\n'*}" == "pandoc $PANDOC_VERSION" ]]
poppler_output="$(pdftoppm -v 2>&1)"
[[ "${poppler_output%%$'\n'*}" == "pdftoppm version $POPPLER_VERSION"* ]]

health="$(curl -fsS --max-time 10 "$BASE_URL/__health")"
python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["status"]=="ok" and p["mode"]=="live" and p["books"]' <<<"$health"
curl -fsS --max-time 10 "$BASE_URL/" | grep -Fq 'Mimibook'
curl -fsS --max-time 10 "$BASE_URL/review/" | grep -Fq '/review/@vite/client'
curl -fsS --max-time 10 "$BASE_URL/cover/" | grep -Fq '/cover/@vite/client'
curl -fsS --max-time 10 "$BASE_URL/__cover-context" | python3 -c 'import json,sys; assert json.load(sys.stdin)'
curl -fsS --max-time 10 "$BASE_URL/__chat-capabilities" | python3 -c 'import json,sys; p=json.load(sys.stdin); assert p["chat"] is True; provider=next(x for x in p["providers"] if x["id"]=="pi-coding-agent"); luna=next(x for x in provider["models"] if x["id"]=="clover/gpt-5.6-luna"); assert luna["default"] is True; assert any(x["id"]=="clover/gpt-6-astra" for x in provider["models"])'
review_body="$(mktemp)"
cleanup() { rm -f "$review_body"; }
trap cleanup EXIT
review_status="$(curl -sS --max-time 10 -o "$review_body" -w '%{http_code}' "$BASE_URL/__review/inputs?pageCount=1")"
if [[ "$review_status" != 200 ]]; then
  echo "Review Core inputs check failed with HTTP $review_status: $(cat "$review_body")" >&2
  stat -c '%U:%G:%a %n' /var/lib/mimibook /var/lib/mimibook/*.sqlite 2>/dev/null >&2 || true
  journalctl -u "$SERVICE" -n 80 --no-pager | grep -E 'Review Core|sqlite|error|Error' >&2 || true
  exit 1
fi
rm -f "$review_body"
trap - EXIT
curl -fsS --max-time 10 "$BASE_URL/__review/proposals" \
  | python3 -c 'import json,sys; p=json.load(sys.stdin); assert isinstance(p["data"], list)'
if systemctl is-enabled --quiet mimibook-workspace-controller.service 2>/dev/null; then
  /opt/infra/mimibook/workspaces/check-controller.sh
fi

for port in 8765 8766 5173 5174; do
  listen="$(ss -H -ltn "sport = :$port")"
  grep -Fq "127.0.0.1:$port" <<<"$listen"
  if grep -Eq "(^|[[:space:]])(0\.0\.0\.0|\[::\]):$port" <<<"$listen"; then
    echo "Mimibook port $port is exposed beyond loopback" >&2
    exit 1
  fi
done

for command in 'dev:watch' 'apps/book-pdf-review/webapp' 'apps/book-cover' 'dev:proxy'; do
  pgrep -u mimibook -af "$command" >/dev/null || { echo "missing supervised process: $command" >&2; exit 1; }
done
if systemctl --failed --no-legend | grep -Fq "$SERVICE"; then
  echo "Mimibook is present in systemd failed units" >&2
  exit 1
fi
for runtime in docker podman nerdctl; do
  if command -v "$runtime" >/dev/null 2>&1; then
    echo "unexpected nested container runtime: $runtime" >&2
    exit 1
  fi
done

printf 'Mimibook live runtime check passed\n'
