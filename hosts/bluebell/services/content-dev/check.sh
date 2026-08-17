#!/usr/bin/env bash
set -euo pipefail

[[ "$(hostname -s)" == bluebell ]] || { echo "unexpected hostname: $(hostname -s)" >&2; exit 1; }
[[ -r /etc/content-dev/runtime-versions.env ]] || { echo "missing runtime version contract" >&2; exit 1; }
# shellcheck disable=SC1091
source /etc/content-dev/runtime-versions.env

for command in go gofmt node npm npx corepack air process-compose git jq rsync; do
  command -v "$command" >/dev/null 2>&1 || { echo "missing command: $command" >&2; exit 1; }
done

go version | grep -Fq "go${GO_VERSION} linux/amd64"
[[ "$(node --version)" == "v${NODE_VERSION}" ]]
air -v 2>&1 | grep -Fq "${AIR_VERSION}"
process-compose version 2>&1 | grep -Fq "v${PROCESS_COMPOSE_VERSION}"

id contentdev >/dev/null 2>&1
for directory in /srv/j12zcontent/repo /var/lib/content-dev /var/cache/content-dev; do
  [[ -d "$directory" ]] || { echo "missing directory: $directory" >&2; exit 1; }
  [[ "$(stat -c '%U:%G' "$directory")" == contentdev:contentdev ]] || {
    echo "unexpected ownership: $directory" >&2
    exit 1
  }
done

marker=/srv/j12zcontent/repo/.CONTENT_DEV_MUTAGEN_MIRROR
[[ -r "$marker" ]] || { echo "missing runtime mirror marker: $marker" >&2; exit 1; }
[[ "$(stat -c '%U:%G:%a' "$marker")" == root:contentdev:444 ]] || {
  echo "unsafe runtime mirror marker ownership or mode" >&2
  exit 1
}

if systemctl --failed --no-legend | grep -q .; then
  systemctl --failed --no-pager >&2
  exit 1
fi

printf 'content-dev prerequisite check OK: Go %s, Node %s, Air %s, Process Compose %s\n' \
  "$GO_VERSION" "$NODE_VERSION" "$AIR_VERSION" "$PROCESS_COMPOSE_VERSION"
