#!/usr/bin/env bash
set -euo pipefail

PROJECT="${1:-}"
PROFILE="${2:-}"
BUILD_ID="${3:-manual-$(date -u +%Y%m%dT%H%M%SZ)}"
ROOT="/var/lib/android-builder/workspaces"
WORKSPACE="$ROOT/$PROJECT"

[[ "$PROJECT" =~ ^[a-zA-Z0-9._-]+$ ]] || { echo "invalid project name" >&2; exit 2; }
[[ "$BUILD_ID" =~ ^[a-zA-Z0-9._-]+$ ]] || { echo "invalid build id" >&2; exit 2; }
[[ -d "$WORKSPACE" ]] || { echo "missing workspace: $WORKSPACE" >&2; exit 1; }

export HOME=/root
export ANDROID_BUILD_ID="$BUILD_ID"
export NIX_CONFIG=$'experimental-features = nix-command flakes\nsandbox = false'
export GRADLE_USER_HOME=/var/lib/android-builder/caches/gradle
export npm_config_cache=/var/lib/android-builder/caches/npm
export PUB_CACHE=/var/lib/android-builder/caches/pub
export MIMIFIT_DEBUG_KEYSTORE=/var/lib/android-builder/keystores/mimifit-debug.keystore
install -d -m 0755 "$GRADLE_USER_HOME" "$npm_config_cache" "$PUB_CACHE"

case "$PROFILE" in
  mimifit-test)
    command=(timeout --foreground --signal=TERM --kill-after=2m 30m nix develop -c bash -c 'cd apps/android && ./gradlew --no-daemon --no-watch-fs :app:testLabUnitTest :app:compileLabAndroidTestKotlin')
    ;;
  mimifit-debug)
    command=(timeout --foreground --signal=TERM --kill-after=2m 45m nix develop -c bash -c 'cd apps/android && ./gradlew --no-daemon --no-watch-fs :app:assembleDebug')
    ;;
  mimifit-lab)
    command=(timeout --foreground --signal=TERM --kill-after=2m 45m nix develop -c bash -c 'cd apps/android && ./gradlew --no-daemon --no-watch-fs :app:assembleLab')
    ;;
  mimifit-lab-test-apks)
    command=(timeout --foreground --signal=TERM --kill-after=2m 45m nix develop -c bash -c 'cd apps/android && ./gradlew --no-daemon --no-watch-fs :app:assembleLab :app:assembleLabAndroidTest')
    ;;
  mimifit-lint)
    # Intentionally one bounded attempt. Never retry a wedged lint automatically.
    command=(timeout --foreground --signal=TERM --kill-after=2m 20m nix develop -c bash -c 'cd apps/android && ./gradlew --no-daemon --no-watch-fs :app:lintDebug')
    ;;
  project)
    [[ -x "$WORKSPACE/scripts/lavender-build.sh" ]] || {
      echo "project profile requires scripts/lavender-build.sh in the synced repository" >&2
      exit 1
    }
    command=(timeout --foreground --signal=TERM --kill-after=2m 2h "$WORKSPACE/scripts/lavender-build.sh")
    ;;
  project-*)
    project_profile="${PROFILE#project-}"
    [[ "$project_profile" =~ ^[a-z0-9][a-z0-9._-]*$ ]] || {
      echo "invalid project-owned profile: $project_profile" >&2
      exit 2
    }
    [[ -x "$WORKSPACE/scripts/lavender-build.sh" ]] || {
      echo "project profile requires scripts/lavender-build.sh in the synced repository" >&2
      exit 1
    }
    command=(timeout --foreground --signal=TERM --kill-after=2m 2h "$WORKSPACE/scripts/lavender-build.sh" "$project_profile")
    ;;
  *)
    echo "unknown profile: $PROFILE" >&2
    echo "expected: mimifit-test, mimifit-debug, mimifit-lab, mimifit-lab-test-apks, mimifit-lint, project, project-<name>" >&2
    exit 2
    ;;
esac

printf 'Lavender build: id=%s project=%s profile=%s\n' "$BUILD_ID" "$PROJECT" "$PROFILE"
cd "$WORKSPACE"
# Keep the lock holder and the complete toolchain in one managed process group.
# An SSH disconnect, timeout or explicit cancellation terminates every descendant.
ANDROID_BUILDER_JOB_ID="$BUILD_ID" \
  "/opt/android-builder/run-managed.sh" \
  "/opt/android-builder/run-locked.sh" "${command[@]}"
