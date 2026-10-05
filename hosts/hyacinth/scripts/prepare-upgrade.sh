#!/usr/bin/env bash
# Build a pinned release at its definitive path; never update active source/runtime.
set -euo pipefail
umask 077
export COPYFILE_DISABLE=1
SHA=83eef741bd07d5d39d5d5ecb4b9bba022c9544fb
SOURCE="${HYACINTH_REHEARSAL_SOURCE:-$HOME/.local/state/infra/hermes-upgrade-842/source}"
if [[ "$#" == 1 && "$1" == --test-swap ]]; then
  DIR="$(ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 113 -- mktemp -d /var/tmp/hermes-upgrade-swap.XXXXXX')"
  [[ "$DIR" =~ ^/var/tmp/hermes-upgrade-swap\.[[:alnum:]]{6}$ ]] || exit 1
  trap 'ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- rm -rf -- '\''$DIR'\''"' EXIT
  tar --no-xattrs -C hosts/hyacinth/scripts -cf - exchange-upgrade-paths.py | ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- tar -xf - -C '$DIR'"
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- systemd-run --wait --pipe --collect --unit=hermes-upgrade-swap-842-$$ -p MemoryMax=128M -p CPUQuota=50% -p RuntimeMaxSec=45 /root/c/hermes-agent/venv/bin/python '$DIR/exchange-upgrade-paths.py' --self-test"
  exit
fi
if [[ "$#" == 1 && "$1" == --inspect ]]; then
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- sh -c 'systemctl show hermes-gateway.service -p MainPID -p ActiveState; systemctl list-units --all \"hermes-upgrade-prepare-842-*\" --no-pager; test ! -f /root/c/hermes-agent.releases/$SHA/.infra-prepared.json || python3 -m json.tool /root/c/hermes-agent.releases/$SHA/.infra-prepared.json'"
  exit
fi
[[ "$#" == 1 && "$1" == --prepare ]] || { echo 'Usage: prepare-upgrade.sh --prepare|--inspect|--test-swap (no activation)' >&2; exit 2; }
echo 'Archiving the clean pinned candidate (no active source update).'
[[ "$(git -C "$SOURCE" rev-parse HEAD)" == "$SHA" && -z "$(git -C "$SOURCE" status --porcelain)" ]] || exit 1
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
git -C "$SOURCE" archive "$SHA" > "$STAGE/source.tar"
DIGEST="$(shasum -a 256 "$STAGE/source.tar" | awk '{print $1}')"
cat > "$STAGE/prepare.sh" <<'REMOTE'
#!/usr/bin/env bash
set -euo pipefail
umask 077
SHA="$1"
DIGEST="$2"
ARCHIVE="$3"
RELEASE="/root/c/hermes-agent.releases/$SHA"
[[ "$SHA" == 83eef741bd07d5d39d5d5ecb4b9bba022c9544fb ]] || exit 2
[[ "$(sha256sum "$ARCHIVE" | awk '{print $1}')" == "$DIGEST" ]] || exit 1
[[ ! -e "$RELEASE" && ! -L "$RELEASE" ]] || { echo 'Release exists; inspect it instead of overwriting.' >&2; exit 1; }
BEFORE="$(systemctl show hermes-gateway.service -p MainPID -p ActiveState)"
BASE_PYTHON="$(/root/c/hermes-agent/venv/bin/python -I -c 'import sys,os; print(os.path.realpath(sys._base_executable))')"
[[ "$BASE_PYTHON" != /root/c/hermes-agent/* ]] || { echo 'Base interpreter must live outside active source.' >&2; exit 1; }
mkdir -p -m 700 /root/c/hermes-agent.releases
mkdir -m 700 "$RELEASE"
tar -xf "$ARCHIVE" -C "$RELEASE"
PRIVATE="$(mktemp -d /var/tmp/hermes-upgrade-prepare.XXXXXX)"
trap 'rm -rf "$PRIVATE"' EXIT
mkdir "$PRIVATE/home"
UV="$(command -v uv || true)"
[[ -n "$UV" ]] || UV=/root/.local/bin/uv
# Build in-place at its final release prefix. The venv is never moved.
HOME="$PRIVATE/home" HERMES_HOME="$PRIVATE/home/.hermes" UV_PROJECT_ENVIRONMENT="$RELEASE/venv" \
  UV_TOOL_DIR="$PRIVATE/uv-tools" "$UV" --cache-dir "$PRIVATE/uv-cache" tool run --from 'uv==0.12.23' \
  uv --cache-dir "$PRIVATE/uv-cache" sync --project "$RELEASE" --frozen --python "$BASE_PYTHON" \
  --extra dev --extra messaging --extra anthropic --extra mcp
HOME="$PRIVATE/home" HERMES_HOME="$PRIVATE/home/.hermes" \
  "$RELEASE/venv/bin/python" -I -c 'import importlib.metadata; assert importlib.metadata.version("hermes-agent") == "0.21.5"'
(cd "$RELEASE"; env -i PATH="$RELEASE/venv/bin:/usr/bin:/bin" HOME="$PRIVATE/home" \
  HERMES_HOME="$PRIVATE/home/.hermes" "$RELEASE/venv/bin/python" -c 'import hermes_cli.main; import gateway.run')
[[ "$(systemctl show hermes-gateway.service -p MainPID -p ActiveState)" == "$BEFORE" ]] || exit 1
printf '{"candidate_sha":"%s","archive_sha256":"%s","release":"%s","package_version":"0.21.5","activated":false}\n' \
  "$SHA" "$DIGEST" "$RELEASE" > "$RELEASE/.infra-prepared.json"
echo "Prepared $RELEASE; production source/runtime/service unchanged."
REMOTE
echo 'Creating private staging directory on CT113.'
REMOTE_DIR="$(ssh -o BatchMode=yes -o ConnectTimeout=10 crocus 'pct exec 113 -- mktemp -d /var/tmp/hermes-upgrade-prepare.XXXXXX')"
[[ "$REMOTE_DIR" =~ ^/var/tmp/hermes-upgrade-prepare\.[[:alnum:]]{6}$ ]] || exit 1
cleanup() {
  rm -rf "$STAGE"
  ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- rm -rf -- '$REMOTE_DIR'" || echo 'WARNING: staging cleanup failed' >&2
}
trap cleanup EXIT
echo 'Transferring the verified source archive and preparation helper.'
tar --no-xattrs -C "$STAGE" -cf - . | ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- tar -xf - -C '$REMOTE_DIR'"
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus \
  "pct exec 113 -- systemd-run --wait --pipe --collect --unit=hermes-upgrade-prepare-842-$$ -p MemoryMax=512M -p CPUQuota=50% -p RuntimeMaxSec=180 bash '$REMOTE_DIR/prepare.sh' '$SHA' '$DIGEST' '$REMOTE_DIR/source.tar'"
