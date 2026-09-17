#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-plan}"
CONFIRMATION="${2:-}"
SOURCE_REPO="https://host.tailnet.example/jeremiealcaraz/mimiremind.git"
SOURCE_COMMIT="bdfc0c532415246543e8be8d9926978734b94573"
EXPECTED_SHA256="6c6ce9cf148dccf9185524714c9fbb8e555e6b29a5071ad1481c136e37f12ee0"
TARGET_HOST="heather"
TARGET_PATH="/usr/local/bin/mimiremindctl"

[[ "$MODE" == plan || "$MODE" == apply ]] || { echo "usage: $0 [plan|apply] [confirmation]" >&2; exit 2; }
cat <<EOF
Heather mimiremindctl installation
  source:      $SOURCE_REPO@$SOURCE_COMMIT
  sha256:      $EXPECTED_SHA256
  destination: $TARGET_HOST:$TARGET_PATH
  service restart: none
EOF
[[ "$MODE" == plan ]] && exit 0
[[ "$CONFIRMATION" == "install:$EXPECTED_SHA256" ]] || { echo "exact confirmation required: install:$EXPECTED_SHA256" >&2; exit 2; }

work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
git clone --quiet "$SOURCE_REPO" "$work/source"
git -C "$work/source" checkout --quiet "$SOURCE_COMMIT"
[[ "$(git -C "$work/source" rev-parse HEAD)" == "$SOURCE_COMMIT" ]]
"$work/source/scripts/build-mimiremindctl.sh" "$work/build" >/dev/null
artifact="$work/build/mimiremindctl_linux_amd64"
actual="$(shasum -a 256 "$artifact" | awk '{print $1}')"
[[ "$actual" == "$EXPECTED_SHA256" ]] || { echo "artifact checksum mismatch" >&2; exit 1; }

cat "$artifact" | tailscale ssh "root@$TARGET_HOST" "set -euo pipefail
  tmp=\$(mktemp /usr/local/bin/.mimiremindctl.XXXXXX)
  trap 'rm -f \"\$tmp\"' EXIT
  cat >\"\$tmp\"
  echo '$EXPECTED_SHA256  '\"\$tmp\" | sha256sum -c - >/dev/null
  chown root:root \"\$tmp\"
  chmod 0755 \"\$tmp\"
  mv -f \"\$tmp\" '$TARGET_PATH'
  trap - EXIT
  test \"\$(sha256sum '$TARGET_PATH' | awk '{print \$1}')\" = '$EXPECTED_SHA256'
  '$TARGET_PATH' version"
printf 'mimiremindctl installed and verified on %s\n' "$TARGET_HOST"
