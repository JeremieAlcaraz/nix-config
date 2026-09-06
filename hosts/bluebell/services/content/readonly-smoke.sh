#!/usr/bin/env bash
set -euo pipefail

ROOT=/var/lib/content/repo/content
LEGACY_ROOT=/srv/j12zcontent/repo/content
FIXTURE="$ROOT/.content-readonly-smoke.md"
CREATE="$ROOT/.content-readonly-create.md"
[[ -f "$FIXTURE" ]] || { echo "missing synchronized read-only fixture" >&2; exit 1; }
[[ ! -e "$CREATE" ]] || { echo "unexpected read-only create fixture" >&2; exit 1; }
before="$(sha256sum "$FIXTURE" | awk '{print $1}')"
legacy_status="$(find "$LEGACY_ROOT" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')"

request_must_fail() {
  local method="$1" path="$2" body="${3:-}"
  local code
  code="$(curl --silent --output /dev/null --write-out '%{http_code}' \
    --request "$method" \
    --header 'Content-Type: text/markdown' \
    --data-binary "$body" \
    "http://127.0.0.1:3333/api/kiwi/file?path=$path")"
  [[ "$code" =~ ^[45][0-9][0-9]$ ]] || {
    echo "read-only request unexpectedly returned HTTP $code: $method $path" >&2
    exit 1
  }
}

request_must_fail PUT .content-readonly-create.md '# must not be created'
request_must_fail PUT .content-readonly-smoke.md '# must not replace the fixture'
request_must_fail DELETE .content-readonly-smoke.md

after="$(sha256sum "$FIXTURE" | awk '{print $1}')"
[[ "$after" == "$before" ]] || { echo "read-only fixture checksum changed" >&2; exit 1; }
[[ ! -e "$CREATE" ]] || { echo "read-only create request wrote a file" >&2; exit 1; }
[[ "$(find "$LEGACY_ROOT" -type f -print0 | sort -z | xargs -0 sha256sum | sha256sum | awk '{print $1}')" == "$legacy_status" ]] || {
  echo "legacy Mutagen rollback content changed during read-only smoke" >&2
  exit 1
}
echo "Content durable workspace and legacy rollback copy remain read-only"
