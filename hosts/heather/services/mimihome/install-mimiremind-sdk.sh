#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-plan}"
CONFIRMATION="${2:-}"
SOURCE_REPO="https://host.tailnet.example/jeremiealcaraz/mimiremind.git"
SOURCE_COMMIT="f0cd3102d6361a0b9ea681b8495045712b0d93be"
EXPECTED_SHA256="c3d84dd25b2421be615516f0fcb460bf7816c94ad815e0141eb58b24e3716536"
REMOTE_HOST="root@heather"
REMOTE_ARTIFACT="/var/cache/mimihome/mimiremind-0.1.0.tgz"

[[ "$MODE" == plan || "$MODE" == apply ]] || { echo "usage: $0 [plan|apply] [confirmation]" >&2; exit 2; }
cat <<EOF
Heather MimiRemind TypeScript SDK installation
  source:      $SOURCE_REPO@$SOURCE_COMMIT
  package:     @jeremiealcaraz/mimiremind@0.1.0
  sha256:      $EXPECTED_SHA256
  destination: /var/cache/mimihome/deps-workspace/node_modules
  migration:   none
  credential activation: none
EOF
[[ "$MODE" == plan ]] && exit 0
[[ "$CONFIRMATION" == "install:$EXPECTED_SHA256" ]] || { echo "exact confirmation required: install:$EXPECTED_SHA256" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --quiet "$SOURCE_REPO" "$work/source"
git -C "$work/source" checkout --quiet "$SOURCE_COMMIT"
[[ "$(git -C "$work/source" rev-parse HEAD)" == "$SOURCE_COMMIT" ]]
(
  cd "$work/source"
  npm ci --ignore-scripts --no-audit --no-fund >/dev/null
  ./scripts/build-typescript-sdk.sh "$work/build" >/dev/null
)
artifact="$work/build/jeremiealcaraz-mimiremind-0.1.0.tgz"
actual="$(shasum -a 256 "$artifact" | awk '{print $1}')"
[[ "$actual" == "$EXPECTED_SHA256" ]] || { echo "SDK checksum mismatch: $actual" >&2; exit 1; }

cat "$artifact" | tailscale ssh "$REMOTE_HOST" "set -euo pipefail
  tmp=\$(mktemp /var/cache/mimihome/.mimiremind-sdk.XXXXXX)
  cleanup() { rm -f \"\$tmp\" '$REMOTE_ARTIFACT'; }
  trap cleanup EXIT
  cat >\"\$tmp\"
  echo '$EXPECTED_SHA256  '\"\$tmp\" | sha256sum -c - >/dev/null
  chown root:mimihome \"\$tmp\"
  chmod 0640 \"\$tmp\"
  mv -f \"\$tmp\" '$REMOTE_ARTIFACT'
  systemctl is-active --quiet mimihome.service
  systemctl stop mimihome.service
  restart_on_error() { rc=\$?; trap - ERR; systemctl start mimihome.service || true; exit \$rc; }
  trap restart_on_error ERR
  runuser -u mimihome -- env \
    HOME=/var/lib/mimihome \
    PATH=/opt/infra/mimihome/node/bin:/opt/infra/mimihome/bin:/usr/local/bin:/usr/bin:/bin \
    COREPACK_HOME=/opt/infra/mimihome/corepack \
    PNPM_STORE_DIR=/var/cache/mimihome/pnpm-store \
    /bin/sh -c \"cd /var/lib/mimihome && exec /opt/infra/mimihome/node/bin/pnpm store add '$REMOTE_ARTIFACT'\" >/dev/null
  /opt/infra/mimihome/install-runtime.sh
  test -f /var/cache/mimihome/deps-workspace/node_modules/@jeremiealcaraz/mimiremind/dist/index.js
  systemctl start mimihome.service
  trap - ERR
  for _ in \$(seq 1 45); do
    if curl -fsS --max-time 2 http://127.0.0.1:8091/health >/dev/null 2>&1 \
      && curl -fsS --max-time 2 http://127.0.0.1:5173/ >/dev/null 2>&1; then
      echo 'Mimihome SDK installed; assistant and web healthy'
      exit 0
    fi
    sleep 2
  done
  journalctl -u mimihome.service -n 120 --no-pager >&2
  exit 1"
