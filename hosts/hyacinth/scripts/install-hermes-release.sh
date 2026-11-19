#!/usr/bin/env bash
# Install the pinned Hermes release on the Hyacinth CT (fresh host or rebuild, infra#901):
# base apt tools, checksum-verified uv, source cloned from Gitea at the pinned commit and a
# frozen venv built at its final path (same recipe as prepare-upgrade.sh, #842).
# Idempotent: a present release with the right version is left untouched. Never touches
# HERMES_HOME, secrets or services, and never repoints an existing /root/c/hermes-agent.
# Needs the workspace Gitea access (configure-workspaces-git-access.sh) for the clone.
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
set -euo pipefail

CTID="${HYACINTH_CTID:-136}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
SHA=83eef741bd07d5d39d5d5ecb4b9bba022c9544fb
VERSION=0.21.5
UV_VERSION=0.12.23
UV_SHA256=9167d72b3319674b6303c4cbe071854bba13ebdf3d76b1a7cbdc175471fb66d6
SOURCE_URL="${HYACINTH_HERMES_AGENT_REMOTE:-gitea@host.tailnet.example:jeremiealcaraz/hermes-agent.git}"

[[ "$CTID" =~ ^[0-9]+$ ]] || { echo "invalid HYACINTH_CTID" >&2; exit 2; }
printf '[hyacinth-hermes-release] installing %s (%s) on CT %s\n' "$VERSION" "${SHA:0:12}" "$CTID"

ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" \
  "pct exec ${CTID} -- bash -s -- '$SHA' '$VERSION' '$UV_VERSION' '$UV_SHA256' '$SOURCE_URL'" <<'REMOTE'
set -euo pipefail
umask 077
SHA="$1" VERSION="$2" UV_VERSION="$3" UV_SHA256="$4" SOURCE_URL="$5"
RELEASE="/root/c/hermes-agent.releases/$SHA"
LINK=/root/c/hermes-agent
BASE_PYTHON=/usr/bin/python3.13

installed_version() {
  "$RELEASE/venv/bin/python" -I -c 'import importlib.metadata as m; print(m.version("hermes-agent"))' 2>/dev/null || true
}

if [ "$(installed_version)" = "$VERSION" ]; then
  echo "release already installed: $RELEASE"
else
  [ ! -e "$RELEASE" ] || { echo "incomplete release present at $RELEASE; inspect it, never overwritten" >&2; exit 1; }
  [ -x "$BASE_PYTHON" ] || { echo "missing $BASE_PYTHON" >&2; exit 1; }
  export DEBIAN_FRONTEND=noninteractive
  need=""
  for p in git curl ca-certificates; do dpkg -s "$p" >/dev/null 2>&1 || need="$need $p"; done
  if [ -n "$need" ]; then
    apt-get update -q
    # shellcheck disable=SC2086 # Intentional word splitting of the package list.
    apt-get install -y -q --no-install-recommends $need
  fi
  # Pinned uv in its own directory: an older uv already on the host is left alone.
  UV="/root/.local/share/infra-uv/$UV_VERSION/uv"
  if [ ! -x "$UV" ]; then
    tmp="$(mktemp -d)"
    curl -fsSL -o "$tmp/uv.tar.gz" \
      "https://github.com/astral-sh/uv/releases/download/$UV_VERSION/uv-x86_64-unknown-linux-gnu.tar.gz"
    echo "$UV_SHA256  $tmp/uv.tar.gz" | sha256sum -c --quiet
    tar -xzf "$tmp/uv.tar.gz" -C "$tmp"
    install -d -m 0755 "$(dirname "$UV")"
    install -m 0755 "$tmp/uv-x86_64-unknown-linux-gnu/uv" "$UV"
    rm -rf "$tmp"
  fi
  [ "$("$UV" --version | awk '{print $2}')" = "$UV_VERSION" ] || { echo "unexpected uv version" >&2; exit 1; }

  PRIVATE="$(mktemp -d /var/tmp/hermes-release-install.XXXXXX)"
  trap 'rm -rf "$PRIVATE"' EXIT
  git clone -q --no-checkout "$SOURCE_URL" "$PRIVATE/source"
  git -C "$PRIVATE/source" cat-file -e "$SHA^{commit}"
  mkdir -p -m 0700 /root/c/hermes-agent.releases
  mkdir -m 0700 "$RELEASE"
  git -C "$PRIVATE/source" archive "$SHA" | tar -xf - -C "$RELEASE"
  # Built in place at its final prefix: the venv is never moved afterwards.
  HOME="$PRIVATE/home" HERMES_HOME="$PRIVATE/home/.hermes" UV_PROJECT_ENVIRONMENT="$RELEASE/venv" \
    "$UV" --cache-dir "$PRIVATE/uv-cache" sync --project "$RELEASE" --frozen --python "$BASE_PYTHON" \
    --extra dev --extra messaging --extra anthropic --extra mcp
  [ "$(installed_version)" = "$VERSION" ] || { echo "installed version mismatch" >&2; exit 1; }
  (cd "$RELEASE"; env -i PATH="$RELEASE/venv/bin:/usr/bin:/bin" HOME="$PRIVATE/home" \
    HERMES_HOME="$PRIVATE/home/.hermes" "$RELEASE/venv/bin/python" -c 'import hermes_cli.main; import gateway.run')
  printf '{"candidate_sha":"%s","release":"%s","package_version":"%s","installed_by":"install-hermes-release.sh"}\n' \
    "$SHA" "$RELEASE" "$VERSION" > "$RELEASE/.infra-prepared.json"
  echo "installed $RELEASE"
fi

# Hermes resolves uv on PATH for on-demand dependencies (tools/lazy_deps.py): expose the
# pinned uv as /root/.local/bin/uv unless a regular file (CT113's older uv) is already there.
UV="/root/.local/share/infra-uv/$UV_VERSION/uv"
mkdir -p /root/.local/bin
if [ -x "$UV" ] && { [ ! -e /root/.local/bin/uv ] || [ -L /root/.local/bin/uv ]; }; then
  ln -sfn "$UV" /root/.local/bin/uv
fi

if [ -L "$LINK" ]; then
  [ "$(readlink "$LINK")" = "$RELEASE" ] || { echo "$LINK points to another release; switch only through the upgrade procedure" >&2; exit 1; }
elif [ -e "$LINK" ]; then
  echo "$LINK exists and is not a release link; refusing" >&2; exit 1
else
  ln -s "$RELEASE" "$LINK"
  echo "linked $LINK -> $RELEASE"
fi
REMOTE
