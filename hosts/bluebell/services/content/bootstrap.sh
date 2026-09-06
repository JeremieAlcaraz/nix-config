#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/runtime-versions.env"

for value in \
  "$GO_VERSION" "$GO_LINUX_AMD64_SHA256" \
  "$NODE_VERSION" "$NODE_LINUX_X64_SHA256" \
  "$AIR_VERSION" "$AIR_LINUX_AMD64_SHA256" \
  "$PROCESS_COMPOSE_VERSION" "$PROCESS_COMPOSE_LINUX_AMD64_SHA256"; do
  [[ -n "$value" ]] || { echo "incomplete runtime version contract" >&2; exit 1; }
done

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends \
  ca-certificates curl git iproute2 jq procps rsync tar xz-utils >/dev/null

workdir="$(mktemp -d)"
cleanup() { rm -rf "$workdir"; }
trap cleanup EXIT

download_verified() {
  local url="$1" sha256="$2" destination="$3"
  curl --fail --location --silent --show-error "$url" --output "$destination"
  printf '%s  %s\n' "$sha256" "$destination" | sha256sum --check --status
}

install_go() {
  local archive="$workdir/go.tar.gz"
  download_verified \
    "https://go.dev/dl/go${GO_VERSION}.linux-amd64.tar.gz" \
    "$GO_LINUX_AMD64_SHA256" \
    "$archive"
  rm -rf /usr/local/go
  tar -C /usr/local -xzf "$archive"
  ln -sfn /usr/local/go/bin/go /usr/local/bin/go
  ln -sfn /usr/local/go/bin/gofmt /usr/local/bin/gofmt
}

install_node() {
  local archive="$workdir/node.tar.xz"
  local target="/usr/local/lib/nodejs/node-v${NODE_VERSION}-linux-x64"
  download_verified \
    "https://nodejs.org/dist/v${NODE_VERSION}/node-v${NODE_VERSION}-linux-x64.tar.xz" \
    "$NODE_LINUX_X64_SHA256" \
    "$archive"
  install -d -m 0755 /usr/local/lib/nodejs
  rm -rf "$target"
  tar -C /usr/local/lib/nodejs -xJf "$archive"
  for binary in node npm npx corepack; do
    ln -sfn "$target/bin/$binary" "/usr/local/bin/$binary"
  done
}

install_air() {
  local archive="$workdir/air.tar.gz"
  local unpack="$workdir/air"
  download_verified \
    "https://github.com/air-verse/air/releases/download/v${AIR_VERSION}/air_${AIR_VERSION}_linux_amd64.tar.gz" \
    "$AIR_LINUX_AMD64_SHA256" \
    "$archive"
  install -d -m 0755 "$unpack"
  tar -C "$unpack" -xzf "$archive"
  install -m 0755 "$unpack/air" /usr/local/bin/air
}

install_process_compose() {
  local archive="$workdir/process-compose.tar.gz"
  local unpack="$workdir/process-compose"
  download_verified \
    "https://github.com/F1bonacc1/process-compose/releases/download/v${PROCESS_COMPOSE_VERSION}/process-compose_linux_amd64.tar.gz" \
    "$PROCESS_COMPOSE_LINUX_AMD64_SHA256" \
    "$archive"
  install -d -m 0755 "$unpack"
  tar -C "$unpack" -xzf "$archive"
  install -m 0755 "$unpack/process-compose" /usr/local/bin/process-compose
}

install_go
install_node
install_air
install_process_compose

if ! id contentdev >/dev/null 2>&1; then
  useradd --create-home --home-dir /srv/j12zcontent --shell /bin/bash contentdev
fi
install -d -m 0755 -o contentdev -g contentdev \
  /srv/j12zcontent \
  /srv/j12zcontent/repo \
  /var/lib/content \
  /var/lib/content/runtime \
  /var/cache/content
install -d -m 0755 -o root -g root /etc/content
install -m 0644 -o root -g root "$ROOT/runtime-versions.env" /etc/content/runtime-versions.env

printf 'content prerequisites converged for user contentdev\n'
