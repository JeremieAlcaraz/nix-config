#!/usr/bin/env bash
set -euo pipefail

WORKSPACE=/srv/mimicontent
ROOT="$WORKSPACE/content"
tracked="$(git -C "$WORKSPACE" ls-files 'content/**/*.md' | LC_ALL=C sort | awk 'NR == 1 { first = $0 } END { print first }')"
[[ -n "$tracked" ]] || { echo "missing tracked Markdown fixture" >&2; exit 1; }
relative="${tracked#content/}"
[[ "$relative" != "$tracked" ]] || { echo "fixture escaped content/" >&2; exit 1; }
FIXTURE="$WORKSPACE/$tracked"
CREATE="$ROOT/.content-readonly-create.md"
[[ -f "$FIXTURE" ]] || { echo "missing tracked read-only fixture" >&2; exit 1; }
[[ ! -e "$CREATE" ]] || { echo "unexpected read-only create fixture" >&2; exit 1; }
status_before="$(git -C "$WORKSPACE" status --porcelain)"
before="$(sha256sum "$FIXTURE" | awk '{print $1}')"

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
    "http://127.0.0.1:5174/api/kiwi/file?path=$(urlencode "$path")")"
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
[[ "$(git -C "$WORKSPACE" status --porcelain)" == "$status_before" ]] || {
  echo "served checkout changed during read-only smoke" >&2
  exit 1
}
echo "Served MimiContent checkout remains read-only"
