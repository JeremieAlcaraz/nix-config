#!/usr/bin/env bash
set -euo pipefail
export COPYFILE_DISABLE=1

SOURCE_DIR="${1:-}"
PROFILE="${2:-mimifit-test}"
TARGET="${LAVENDER_TARGET:-root@lavender}"

[[ -n "$SOURCE_DIR" ]] || { echo "Usage: build.sh SOURCE_DIR [PROFILE]" >&2; exit 2; }
SOURCE_DIR="$(cd "$SOURCE_DIR" && pwd)"
[[ -d "$SOURCE_DIR/.git" ]] || { echo "source is not a Git checkout: $SOURCE_DIR" >&2; exit 1; }

case "$PROFILE" in
  mimifit-test|mimifit-debug|mimifit-lab|mimifit-lint|project) ;;
  *) echo "unsupported profile: $PROFILE" >&2; exit 2 ;;
esac

project="$(basename "$SOURCE_DIR" | tr -cs 'A-Za-z0-9._-' '-')"
project="${project%-}"
remote_dir="/var/lib/android-builder/workspaces/$project"
artifact_dir="$SOURCE_DIR/.lavender-artifacts/$PROFILE"

printf '[lavender-build] syncing %s to %s:%s\n' "$SOURCE_DIR" "$TARGET" "$remote_dir"
ssh -o BatchMode=yes "$TARGET" "install -d -m 0755 $(printf '%q' "$remote_dir")"
rsync -az --delete \
  --exclude '.DS_Store' \
  --exclude '._*' \
  --exclude '.lavender-artifacts/' \
  --exclude '.dart_tool/' \
  --exclude '.expo/' \
  --exclude '.gradle/' \
  --exclude '**/.gradle/' \
  --exclude '**/build/' \
  --exclude 'node_modules/' \
  "$SOURCE_DIR/" "$TARGET:$remote_dir/"

printf '[lavender-build] running profile %s\n' "$PROFILE"
ssh -o BatchMode=yes "$TARGET" \
  "/opt/android-builder/run-profile.sh $(printf '%q' "$project") $(printf '%q' "$PROFILE")"

rm -rf "$artifact_dir"
mkdir -p "$artifact_dir"
for relative in \
  android/app/build/outputs \
  android/app/build/reports \
  android/app/build/test-results \
  build/app/outputs \
  dist; do
  if ssh -o BatchMode=yes "$TARGET" "test -e $(printf '%q' "$remote_dir/$relative")"; then
    mkdir -p "$artifact_dir/$(dirname "$relative")"
    rsync -az "$TARGET:$remote_dir/$relative" "$artifact_dir/$(dirname "$relative")/"
  fi
done

printf '[lavender-build] artifacts: %s\n' "$artifact_dir"
