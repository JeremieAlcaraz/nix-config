#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.env"

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl git iproute2 jq procps rsync sqlite3 tar xz-utils >/dev/null

workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT

download_verified() {
  local url="$1" sha256="$2" destination="$3"
  curl --fail --location --silent --show-error "$url" --output "$destination"
  printf '%s  %s\n' "$sha256" "$destination" | sha256sum --check --status
}

node_archive="$workdir/node.tar.xz"
node_target="/usr/local/lib/nodejs/node-v${NODE_VERSION}-linux-x64"
download_verified "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" "$NODE_LINUX_X64_SHA256" "$node_archive"
install -d -m 0755 /usr/local/lib/nodejs
rm -rf "$node_target"
tar -C /usr/local/lib/nodejs -xJf "$node_archive"
for binary in node npm npx corepack; do
  ln -sfn "$node_target/bin/$binary" "/usr/local/bin/$binary"
done

pc_archive="$workdir/process-compose.tar.gz"
pc_unpack="$workdir/process-compose"
download_verified "https://github.com/F1bonacc1/process-compose/releases/download/v${PROCESS_COMPOSE_VERSION}/process-compose_linux_amd64.tar.gz" "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" "$pc_archive"
install -d -m 0755 "$pc_unpack"
tar -C "$pc_unpack" -xzf "$pc_archive"
install -m 0755 "$pc_unpack/process-compose" /usr/local/bin/process-compose

if ! id oss >/dev/null 2>&1; then
  useradd --create-home --home-dir /opt/daisy-apps/oss/runtime/home --shell /bin/bash oss
fi
install -d -m 0755 -o oss -g oss \
  /opt/daisy-apps/oss/mirror \
  /opt/daisy-apps/oss/cache/npm \
  /opt/daisy-apps/oss/cache/xdg \
  /opt/daisy-apps/oss/runtime/bin \
  /opt/daisy-apps/oss/runtime/home
install -d -m 0750 -o oss -g oss /opt/daisy-apps/oss/data /opt/daisy-apps/oss/data/pb_data /opt/daisy-apps/oss/data/aster
install -d -m 0755 -o root -g root /etc/oss-live
install -m 0644 -o root -g root "$ROOT/runtime-versions.env" /etc/oss-live/runtime-versions.env

printf 'OSS personal-live prerequisites converged for user oss\n'
