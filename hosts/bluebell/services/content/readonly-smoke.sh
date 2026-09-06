#!/usr/bin/env bash
set -euo pipefail

WORKSPACE=/var/lib/content/repo
ROOT="$WORKSPACE/content"
LEGACY_ROOT=/srv/j12zcontent/repo/content
tracked="$(runuser -u contentdev -- git -C "$WORKSPACE" ls-files 'content/**/*.md' | LC_ALL=C sort | awk 'NR == 1 { first = $0 } END { print first }')"
[[ -n "$tracked" ]] || { echo "missing tracked Markdown fixture" >&2; exit 1; }
relative="${tracked#content/}"
[[ "$relative" != "$tracked" ]] || { echo "fixture escaped content/" >&2; exit 1; }
FIXTURE="$WORKSPACE/$tracked"
CREATE="$ROOT/.content-readonly-create.md"
[[ -f "$FIXTURE" ]] || { echo "missing tracked read-only fixture" >&2; exit 1; }
[[ ! -e "$CREATE" ]] || { echo "unexpected read-only create fixture" >&2; exit 1; }
before="$(sha256sum "$FIXTURE" | awk '{print $1}')"
legacy_status="$(find "$LEGACY_ROOT" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"

urlencode() {
  python3 -c 'import sys, urllib.parse; print(urllib.parse.quote(sys.argv[1], safe=""))' "$1"
}

request_must_fail() {
  local method="$1" path="$2" body="${3:-}"
  local code
  code="$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --request "$method" \
    --header 'Content-Type: text/markdown' \
    --data-binary "$body" \
    "http://127.0.0.1:3333/api/kiwi/file?path=$(urlencode "$path")")"
  [[ "$code" =~ ^[45][0-9][0-9]$ ]] || {
    echo "read-only request unexpectedly returned HTTP $code: $method" >&2
    exit 1
  }
}

request_must_fail PUT .content-readonly-create.md '# must not be created'
request_must_fail PUT "$relative" '# must not replace the tracked fixture'
request_must_fail DELETE "$relative"

after="$(sha256sum "$FIXTURE" | awk '{print $1}')"
[[ "$after" == "$before" ]] || { echo "read-only fixture checksum changed" >&2; exit 1; }
[[ ! -e "$CREATE" ]] || { echo "read-only create request wrote a file" >&2; exit 1; }
[[ -z "$(runuser -u contentdev -- git -C "$WORKSPACE" status --porcelain)" ]] || {
  echo "durable workspace became dirty during read-only smoke" >&2
  exit 1
}
[[ "$(find "$LEGACY_ROOT" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')" == "$legacy_status" ]] || {
  echo "legacy Mutagen rollback content changed during read-only smoke" >&2
  exit 1
}
echo "Content durable workspace and legacy rollback copy remain read-only"
