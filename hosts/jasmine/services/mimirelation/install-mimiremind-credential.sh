#!/usr/bin/env bash
set -euo pipefail

MIMIREMIND_URL="${MIMIREMIND_URL:-https://host.tailnet.example}"

if [[ -n "${MIMIREMIND_API_TOKEN:-}" ]]; then
  printf 'MIMIREMIND_URL=%s\nMIMIREMIND_API_TOKEN=%s\n' "$MIMIREMIND_URL" "$MIMIREMIND_API_TOKEN" \
    | tailscale ssh root@jasmine '
        set -euo pipefail
        install -d -m 0755 /etc/mimirelation
        tmp=$(mktemp /etc/mimirelation/.mimiremind.env.XXXXXX)
        trap "rm -f \"$tmp\"" EXIT
        cat > "$tmp"
        chown root:root "$tmp"
        chmod 0600 "$tmp"
        mv -f "$tmp" /etc/mimirelation/mimiremind.env
      '
  echo "MimiRemind credential installed on Jasmine without printing its value."
  exit 0
fi

[[ "$MIMIREMIND_URL" == 'https://host.tailnet.example' ]] || {
  echo 'MIMIREMIND_API_TOKEN is required when installing a non-canonical rollback URL' >&2
  exit 1
}
tailscale ssh root@jasmine 'bash -s' <<'REMOTE'
set -euo pipefail
url=https://host.tailnet.example
credential=/etc/mimirelation/mimiremind.env
[[ -f "$credential" ]] || {
  echo "missing existing $credential; provide MIMIREMIND_API_TOKEN for first install" >&2
  exit 1
}
[[ "$(stat -c '%U:%G:%a' "$credential")" == root:root:600 ]] || {
  echo "unsafe existing MimiRemind credential metadata" >&2
  exit 1
}
token="$(sed -n 's/^MIMIREMIND_API_TOKEN=//p' "$credential")"
[[ -n "$token" && "$token" != *$'\n'* ]] || {
  echo "existing MimiRemind token is missing or malformed" >&2
  exit 1
}
tmp=$(mktemp /etc/mimirelation/.mimiremind.env.XXXXXX)
trap 'rm -f "$tmp"' EXIT
printf 'MIMIREMIND_URL=%s\nMIMIREMIND_API_TOKEN=%s\n' "$url" "$token" >"$tmp"
unset token
chown root:root "$tmp"
chmod 0600 "$tmp"
mv -f "$tmp" "$credential"
REMOTE

echo "MimiRemind endpoint migrated on Jasmine while preserving the existing token privately."
