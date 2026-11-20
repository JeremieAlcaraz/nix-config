#!/usr/bin/env bash
# Build the declared release at its final prefix; never switch an existing live link.
# --verify is read-only; --stage builds without linking, even when the active pin differs.
set -euo pipefail

MODE="${1:---install}"
case "$MODE" in --install|--verify|--stage|--plan) ;; *) echo 'usage: install-hermes-release.sh [--install|--verify|--stage|--plan]' >&2; exit 2 ;; esac
[[ $# -le 1 ]] || exit 2
CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
PIN="$(dirname "$0")/../services/hermes-gateway/release.json"
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo 'invalid HYACINTH_CTID' >&2; exit 2; }
# Strict allowlists also make these values safe to pass through the SSH shell.
values=$(python3 - "$PIN" <<'PY'
import json, re, sys
with open(sys.argv[1]) as f:
    pin = json.load(f)
fields = {
    'commit': r'[0-9a-f]{40}', 'version': r'[0-9]+\.[0-9]+\.[0-9]+',
    'source': r'gitea@gitea-workspaces\.tailnet-example\.ts\.net:jeremiealcaraz/hermes-agent\.git',
    'uv_version': r'[0-9]+\.[0-9]+\.[0-9]+', 'uv_sha256': r'[0-9a-f]{64}',
    'python_version': r'3\.[0-9]+\.[0-9]+', 'python_build': r'[0-9]{8}',
    'python_sha256': r'[0-9a-f]{64}',
}
if not isinstance(pin, dict) or set(pin) != fields.keys() | {'extras'}:
    sys.exit('invalid Hermes release fields')
for key, pattern in fields.items():
    if not isinstance(pin[key], str) or not re.fullmatch(pattern, pin[key]):
        sys.exit(f'invalid Hermes release field: {key}')
extras = pin['extras']
if not isinstance(extras, list) or not all(isinstance(x, str) and re.fullmatch(r'[a-z][a-z0-9-]*', x) for x in extras) or len(set(extras)) != len(extras):
    sys.exit('invalid Hermes release extras')
print(*(pin[key] for key in fields), ','.join(extras))
PY
)
read -r SHA VERSION SOURCE_URL UV_VERSION UV_SHA256 PY_VERSION PY_BUILD PY_SHA256 EXTRAS <<< "$values"
printf '[hyacinth-hermes-release] %s: Hermes %s (%s), Python %s, CT %s\n' "$MODE" "$VERSION" "${SHA:0:12}" "$PY_VERSION" "$CTID"
[[ "$MODE" != --plan ]] || exit 0

# shellcheck disable=SC2029 # validated parameters intentionally expanded locally
ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" \
  "pct exec $CTID -- bash -s -- '$MODE' '$SHA' '$VERSION' '$SOURCE_URL' '$UV_VERSION' '$UV_SHA256' '$PY_VERSION' '$PY_BUILD' '$PY_SHA256' '$EXTRAS'" <<'REMOTE'
set -euo pipefail
umask 077
MODE="$1" SHA="$2" VERSION="$3" SOURCE_URL="$4" UV_VERSION="$5" UV_SHA256="$6"
PY_VERSION="$7" PY_BUILD="$8" PY_SHA256="$9" EXTRAS="${10}"
RELEASE="/root/c/hermes-agent.releases/$SHA"
LINK=/root/c/hermes-agent
UV="/root/.local/share/infra-uv/$UV_VERSION/uv"
fail() { printf '%s\n' "$*" >&2; exit 1; }

verify() {
  [[ -d "$RELEASE" && ! -L "$RELEASE" ]] || return 1
  (cd "$RELEASE"; env -i PATH=/usr/bin:/bin HOME=/nonexistent HERMES_HOME=/nonexistent/.hermes \
    ./venv/bin/python -I -c 'import sys; from hermes_cli.version_info import get_version_info; v = get_version_info(); assert (v.base_version, v.commit) == tuple(sys.argv[1:3]); assert ".".join(map(str, sys.version_info[:3])) == sys.argv[3]' \
    "$VERSION" "$SHA" "$PY_VERSION")
}

if [[ "$MODE" != --stage ]]; then
  if [[ -L "$LINK" ]]; then
    [[ "$(readlink "$LINK")" == "$RELEASE" ]] || fail "$LINK points to another release; stage first and use a controlled upgrade"
  elif [[ -e "$LINK" || "$MODE" == --verify ]]; then
    fail "$LINK is not the declared release link"
  fi
fi
if verify; then
  echo "verified installed release: $RELEASE"
  [[ "$MODE" != --verify ]] || exit 0
elif [[ "$MODE" == --verify || -e "$RELEASE" || -L "$RELEASE" ]]; then
  fail "release identity or installation mismatch at $RELEASE; never overwritten"
else
  PRIVATE="$(mktemp -d /var/tmp/hermes-release-install.XXXXXX)"
  trap 'rm -rf -- "$PRIVATE"' EXIT
  if [[ ! -x "$UV" ]]; then
    curl -fsSL -o "$PRIVATE/uv.tar.gz" "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-x86_64-unknown-linux-gnu.tar.gz"
    echo "$UV_SHA256  $PRIVATE/uv.tar.gz" | sha256sum -c --quiet
    tar -xzf "$PRIVATE/uv.tar.gz" -C "$PRIVATE"
    install -d -m 0755 "$(dirname "$UV")"
    install -m 0755 "$PRIVATE/uv-x86_64-unknown-linux-gnu/uv" "$UV"
  fi
  [[ "$("$UV" --version | awk '{print $2}')" == "$UV_VERSION" ]] || fail 'unexpected uv version'

  git clone -q --no-checkout --single-branch --branch main "$SOURCE_URL" "$PRIVATE/source"
  git -C "$PRIVATE/source" merge-base --is-ancestor "$SHA^{commit}" HEAD
  curl -fsSL -o "$PRIVATE/python.tar.gz" "https://github.com/astral-sh/python-build-standalone/releases/download/$PY_BUILD/cpython-$PY_VERSION+$PY_BUILD-x86_64-unknown-linux-gnu-install_only.tar.gz"
  echo "$PY_SHA256  $PRIVATE/python.tar.gz" | sha256sum -c --quiet
  mkdir -p -m 0700 /root/c/hermes-agent.releases
  mkdir -m 0700 "$RELEASE" "$PRIVATE/home"
  git -C "$PRIVATE/source" archive "$SHA" | tar -xf - -C "$RELEASE"
  tar -xzf "$PRIVATE/python.tar.gz" -C "$RELEASE"
  IFS=, read -r -a extras <<< "$EXTRAS"
  extra_args=()
  for extra in "${extras[@]}"; do extra_args+=(--extra "$extra"); done
  (
    cd "$RELEASE"
    export HOME="$PRIVATE/home" HERMES_HOME="$PRIVATE/home/.hermes" UV_PROJECT_ENVIRONMENT="$RELEASE/venv"
    "$UV" --cache-dir "$PRIVATE/uv-cache" sync --frozen --python "$RELEASE/python/bin/python${PY_VERSION%.*}" "${extra_args[@]}"
    ./venv/bin/python scripts/write_install_stamp.py --output "$RELEASE/install-stamp.json" --commit "$SHA" --base-version "$VERSION" --source infra --update-mechanism external
    ./venv/bin/python -I -c 'import hermes_cli.main; import gateway.run'
  )
  verify || fail 'installed release identity mismatch'
  echo "installed $RELEASE"
fi

[[ "$MODE" != --stage ]] || exit 0
[[ -x "$UV" && "$("$UV" --version | awk '{print $2}')" == "$UV_VERSION" ]] || fail 'pinned uv unavailable'
mkdir -p /root/.local/bin
if [[ ! -e /root/.local/bin/uv || -L /root/.local/bin/uv ]]; then
  ln -sfn "$UV" /root/.local/bin/uv
fi
if [[ ! -L "$LINK" && ! -e "$LINK" ]]; then
  ln -s "$RELEASE" "$LINK"
fi
[[ -L "$LINK" && "$(readlink "$LINK")" == "$RELEASE" ]] || fail 'release link changed during install'
REMOTE
