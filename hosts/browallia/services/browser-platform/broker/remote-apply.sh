#!/usr/bin/env bash
set -euo pipefail

PAYLOAD="${1:?payload path required}"
SOURCE_COMMIT="${2:?source commit required}"
# shellcheck source=/dev/null
source "$PAYLOAD/versions.env"

NODE_ROOT="/opt/node-v$NODE_VERSION-linux-x64"
NODE_ARCHIVE="node-v$NODE_VERSION-linux-x64.tar.xz"
NODE_URL="https://nodejs.org/dist/v$NODE_VERSION/$NODE_ARCHIVE"
release_id="${SOURCE_COMMIT:0:12}"
[[ "$release_id" =~ ^[0-9a-f]{7,12}$ ]] || release_id="manual-$(date -u +%Y%m%d%H%M%S)"
release_dir="/opt/browser-broker/releases/$release_id"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y build-essential ca-certificates curl python3 xz-utils

if [[ ! -x "$NODE_ROOT/bin/node" ]] || [[ "$("$NODE_ROOT/bin/node" --version 2>/dev/null || true)" != "v$NODE_VERSION" ]]; then
  tmp="$(mktemp -d)"
  trap 'rm -rf "$tmp"' EXIT
  curl -fsSL "$NODE_URL" -o "$tmp/$NODE_ARCHIVE"
  printf '%s  %s\n' "$NODE_LINUX_X64_SHA256" "$tmp/$NODE_ARCHIVE" | sha256sum -c -
  rm -rf "$NODE_ROOT"
  tar -xJf "$tmp/$NODE_ARCHIVE" -C /opt
fi
ln -sfn "$NODE_ROOT/bin/node" /usr/local/bin/node
ln -sfn "$NODE_ROOT/bin/npm" /usr/local/bin/npm
ln -sfn "$NODE_ROOT/bin/npx" /usr/local/bin/npx

getent passwd browser-broker >/dev/null || {
  useradd --system --home-dir /var/lib/browser-broker --shell /usr/sbin/nologin browser-broker
}
install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-broker
install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-broker/runtime
install -d -o browser-broker -g browser-broker -m 0700 /var/lib/browser-broker/runtime/e2e-clean
install -d -o browser-broker -g browser-broker -m 0750 /var/lib/browser-broker/artifacts
install -d -o root -g root -m 0755 /opt/browser-broker/releases
install -d -o root -g root -m 0755 "$release_dir"
cp -a "$PAYLOAD/release/." "$release_dir/"
chown -R root:root "$release_dir"
chmod 0755 "$release_dir"
(
  cd "$release_dir"
  "$NODE_ROOT/bin/npm" ci --omit=dev --ignore-scripts=false
)
ln -sfn "$release_dir" /opt/browser-broker/current

install -d -o root -g root -m 0750 /etc/browser-broker/clients
cat >/etc/browser-broker/runtime.env <<'EOF'
BROWSER_BROKER_HOST=127.0.0.1
BROWSER_BROKER_PORT=7333
BROWSER_BROKER_DB=/var/lib/browser-broker/browser-broker.sqlite
BROWSER_BROKER_LOG_LEVEL=info
BROWSER_BROKER_GLOBAL_TARGET_LIMIT=8
BROWSER_BROKER_CLIENT_TARGET_LIMIT=3
BROWSER_BROKER_E2E_CONTEXT_LIMIT=2
BROWSER_BROKER_MIN_AVAILABLE_MEMORY_MB=1024
BROWSER_BROKER_REAPER_INTERVAL_MS=30000
BROWSER_BROKER_CDP_VERSION_URL=http://127.0.0.1:9222/json/version
BROWSER_BROKER_AGENT_BROWSER_BIN=/opt/browser-broker/current/node_modules/agent-browser/bin/agent-browser-linux-x64
BROWSER_BROKER_CHROME_BIN=/usr/bin/google-chrome-stable
BROWSER_BROKER_RUNTIME_DIR=/var/lib/browser-broker/runtime
BROWSER_BROKER_ARTIFACT_DIR=/var/lib/browser-broker/artifacts
BROWSER_BROKER_COMMAND_TIMEOUT_MS=30000
EOF
chown root:browser-broker /etc/browser-broker/runtime.env
chmod 0640 /etc/browser-broker/runtime.env

install -m 0644 "$PAYLOAD/systemd/browser-broker.service" /etc/systemd/system/browser-broker.service
systemctl daemon-reload
systemctl enable --now browser-broker.service

client_file=/etc/browser-broker/clients/marigold.env
if [[ ! -s "$client_file" ]]; then
  tmp_client="$(mktemp /etc/browser-broker/clients/.marigold.XXXXXX)"
  runuser -u browser-broker -- env \
    BROWSER_BROKER_DB=/var/lib/browser-broker/browser-broker.sqlite \
    BROWSER_BROKER_HOST=127.0.0.1 \
    BROWSER_BROKER_PORT=7333 \
    "$NODE_ROOT/bin/node" "$release_dir/dist/src/cli/create-client.js" \
    --name marigold --scope contract:read >"$tmp_client"
  chown root:root "$tmp_client"
  chmod 0600 "$tmp_client"
  mv "$tmp_client" "$client_file"
fi

runuser -u browser-broker -- env \
  BROWSER_BROKER_DB=/var/lib/browser-broker/browser-broker.sqlite \
  BROWSER_BROKER_HOST=127.0.0.1 \
  BROWSER_BROKER_PORT=7333 \
  "$NODE_ROOT/bin/node" "$release_dir/dist/src/cli/set-client-scopes.js" \
  --name marigold \
  --scope contract:read \
  --scope profile:simple-read \
  --scope profile:recipe-authoring \
  --scope profile:e2e-clean \
  --scope profile:operator \
  --scope human-control:write
for client_name in petunia mimimacro; do
  runuser -u browser-broker -- env \
    BROWSER_BROKER_DB=/var/lib/browser-broker/browser-broker.sqlite \
    BROWSER_BROKER_HOST=127.0.0.1 \
    BROWSER_BROKER_PORT=7333 \
    "$NODE_ROOT/bin/node" "$release_dir/dist/src/cli/set-client-scopes.js" \
    --name "$client_name" \
    --scope contract:read \
    --scope profile:recipe-authoring \
    --if-exists
done

systemctl restart browser-broker.service
for _ in $(seq 1 30); do
  curl -fsS http://127.0.0.1:7333/health >/dev/null && break
  sleep 1
done
curl -fsS http://127.0.0.1:7333/health >/dev/null
systemctl is-active --quiet browser-broker.service
ss -ltnH | grep -Eq '127\.0\.0\.1:7333[[:space:]]'
if ss -ltnH | grep -Eq '(0\.0\.0\.0|\[::\]):7333[[:space:]]'; then
  echo 'Browser Broker must not listen on a wildcard address.' >&2
  exit 1
fi

printf '%s\n' 'Browser Broker runtime installed and healthy.'
