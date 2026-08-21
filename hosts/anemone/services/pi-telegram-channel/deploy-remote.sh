#!/usr/bin/env bash
set -euo pipefail
staging="${STAGE_DIR:?STAGE_DIR required}"
systemctl is-active --quiet pi-telegram-channel.service && { echo "refusing to replace active production service during stage" >&2; exit 1; }
id pi-telegram-channel >/dev/null 2>&1 || useradd --system --user-group --home-dir /nonexistent --shell /usr/sbin/nologin pi-telegram-channel
pkg=/opt/pi-telegram-channel/releases/$RID; product=/opt/mimifit-pi/releases/$MRID
rollback=/var/lib/pi-telegram-channel/rollback-pre-unified
if [[ ! -e "$rollback/READY" ]]; then
  previous_pkg="$(readlink -f /opt/pi-telegram-channel/current 2>/dev/null || true)"
  previous_product="$(readlink -f /opt/mimifit-pi/current 2>/dev/null || true)"
  [[ "$previous_pkg" == /opt/pi-telegram-channel/releases/* && -d "$previous_pkg" ]]
  [[ "$previous_product" == /opt/mimifit-pi/releases/* && -d "$previous_product" ]]
  install -d -o root -g root -m 0700 "$rollback"
  printf '%s\n' "$previous_pkg" >"$rollback/package-release"
  printf '%s\n' "$previous_product" >"$rollback/product-release"
  install -m 0600 /etc/pi-telegram-channel/daemon.env "$rollback/daemon.env"
  install -m 0600 /etc/pi-telegram-channel/isolated-runtimes.json "$rollback/isolated-runtimes.json"
  install -m 0600 /etc/systemd/system/pi-telegram-channel.service "$rollback/pi-telegram-channel.service"
  : >"$rollback/READY"
  chmod 0600 "$rollback/READY" "$rollback/package-release" "$rollback/product-release"
fi
if [[ ! -x "$pkg/node/bin/node" || ! -d "$pkg/node_modules/@earendil-works/pi-coding-agent" ]]; then
  rm -rf "$pkg"
  mkdir -p "$pkg"; cp -a "$staging/pkg/." "$pkg/"
  curl -fsSL "https://nodejs.org/dist/v$NODE_VERSION/$NODE_ARCHIVE" -o "$staging/node.tar.xz"
  echo "$NODE_SHA  $staging/node.tar.xz" | sha256sum -c -
  tar -xJf "$staging/node.tar.xz" -C "$staging"
  mv "$staging/node-v$NODE_VERSION-linux-x64" "$pkg/node"
  (cd "$pkg"; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/npm" pkg delete devDependencies; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/npm" pkg set "dependencies.tsx=$TSX_VERSION" "dependencies.@earendil-works/pi-coding-agent=$PI_VERSION"; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/npm" install --omit=dev --ignore-scripts --no-audit --no-fund)
  chmod 0755 "$pkg"/bin/* "$pkg/preflight.sh" "$pkg/node/bin/node"
fi
if [[ ! -f "$product/DEPLOY_READY" ]]; then
  rm -rf "$product"
  mkdir -p "$product"; cp -a "$staging/product/." "$product/"
  (cd "$product"; export CI=true; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/corepack" pnpm install --frozen-lockfile; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/corepack" pnpm --filter @mimifit/assistant-core build; PATH="$pkg/node/bin:$PATH" "$pkg/node/bin/corepack" pnpm install --prod --frozen-lockfile)
  test -f "$product/.pi/extensions/mimifit/index.ts"
  : >"$product/DEPLOY_READY"
fi
chown -R root:root "$pkg" "$product"; find "$pkg" "$product" -type d -exec chmod 0755 {} +
install -d -o root -g root -m 0755 /opt/pi-telegram-channel /opt/mimifit-pi
ln -sfn "$pkg" /opt/pi-telegram-channel/current.new; mv -Tf /opt/pi-telegram-channel/current.new /opt/pi-telegram-channel/current
ln -sfn "$product" /opt/mimifit-pi/current.new; mv -Tf /opt/mimifit-pi/current.new /opt/mimifit-pi/current
install -d -o root -g pi-telegram-channel -m 0750 /etc/pi-telegram-channel
install -m 0640 -o root -g pi-telegram-channel "$staging/config/daemon.env" /etc/pi-telegram-channel/daemon.env
install -m 0640 -o root -g pi-telegram-channel "$staging/config/isolated-runtimes.json" /etc/pi-telegram-channel/isolated-runtimes.json
install -m 0644 "$staging/config/pi-telegram-channel.service" /etc/systemd/system/pi-telegram-channel.service
install -d -o pi-telegram-channel -g pi-telegram-channel -m 0700 /var/lib/pi-telegram-channel/isolated/mimifit/agent
systemctl daemon-reload
/opt/pi-telegram-channel/current/node/bin/node --version | grep -qx "v$NODE_VERSION"
test -f /opt/mimifit-pi/current/.pi/extensions/mimifit/index.ts
systemd-analyze verify /etc/systemd/system/pi-telegram-channel.service
systemctl is-enabled pi-telegram-channel.service >/dev/null 2>&1 && systemctl disable pi-telegram-channel.service >/dev/null || true
! systemctl is-active --quiet pi-telegram-channel.service
