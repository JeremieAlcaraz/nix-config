#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

PACKAGE="$(orchid_fact adb_auto_enable.package)"
UPSTREAM_COMMIT="$(orchid_fact adb_auto_enable.upstream_commit)"
PATCHED_COMMIT="$(orchid_fact adb_auto_enable.patched_commit)"
PATCH_FILE="$ORCHID_DIR/$(orchid_fact adb_auto_enable.patch_path)"
DEFAULT_REPO="$(orchid_fact adb_auto_enable.repo_http)"
REPO_URL="${ORCHID_ADB_AUTO_ENABLE_REPO:-$DEFAULT_REPO}"
WORK_DIR="${ORCHID_ADB_AUTO_ENABLE_WORK_DIR:-$ORCHID_DIR/.work/adb-auto-enable}"
APK_DIR="${ORCHID_ADB_AUTO_ENABLE_APK_DIR:-$ORCHID_DIR/.work/apks}"
BUILD_TYPE="${ORCHID_ADB_AUTO_ENABLE_BUILD_TYPE:-debug}"

usage() {
  cat <<USAGE
Usage: $0 [--clean]

Clone the pinned Orchid adb-auto-enable fork, verify the versioned patch, and
build a local APK. Generated files stay under hosts/orchid/.work/ and are not
committed.

Environment overrides:
  ORCHID_ADB_AUTO_ENABLE_REPO       default: $DEFAULT_REPO
  ORCHID_ADB_AUTO_ENABLE_WORK_DIR   default: $WORK_DIR
  ORCHID_ADB_AUTO_ENABLE_APK_DIR    default: $APK_DIR
  ORCHID_ADB_AUTO_ENABLE_BUILD_TYPE default: debug
  JAVA_HOME, ANDROID_HOME, ANDROID_SDK_ROOT
USAGE
}

require_cmd() {
  command -v "$1" >/dev/null 2>&1 || {
    echo "Missing required command: $1" >&2
    exit 1
  }
}

maybe_set_android_env() {
  if [[ -z "${JAVA_HOME:-}" && -d /opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home ]]; then
    export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
  fi
  if [[ -n "${JAVA_HOME:-}" ]]; then
    export PATH="$JAVA_HOME/bin:$PATH"
  fi
  if [[ -z "${ANDROID_HOME:-}" && -d /opt/homebrew/share/android-commandlinetools ]]; then
    export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
  fi
  export ANDROID_SDK_ROOT="${ANDROID_SDK_ROOT:-${ANDROID_HOME:-}}"
}

verify_android_env() {
  maybe_set_android_env
  require_cmd git
  require_cmd shasum
  require_cmd diff
  require_cmd java
  if [[ -z "${ANDROID_HOME:-}" || ! -d "$ANDROID_HOME" ]]; then
    cat >&2 <<'ERR'
ANDROID_HOME is not set or does not exist.

On marigold, install/configure with:
  brew install openjdk@17 android-commandlinetools
  export JAVA_HOME=/opt/homebrew/opt/openjdk@17/libexec/openjdk.jdk/Contents/Home
  export ANDROID_HOME=/opt/homebrew/share/android-commandlinetools
  export ANDROID_SDK_ROOT=$ANDROID_HOME
  sdkmanager 'platforms;android-34' 'build-tools;34.0.0'
ERR
    exit 1
  fi
}

clone_or_update() {
  mkdir -p "$(dirname "$WORK_DIR")" "$APK_DIR"
  if [[ ! -d "$WORK_DIR/.git" ]]; then
    rm -rf "$WORK_DIR"
    git clone "$REPO_URL" "$WORK_DIR"
  else
    git -C "$WORK_DIR" remote set-url origin "$REPO_URL"
  fi
  git -C "$WORK_DIR" fetch --tags origin
  git -C "$WORK_DIR" checkout --detach "$PATCHED_COMMIT"
  git -C "$WORK_DIR" clean -fdx
  git -C "$WORK_DIR" reset --hard "$PATCHED_COMMIT" >/dev/null
}

verify_patch() {
  local generated
  generated="$(mktemp)"
  git -C "$WORK_DIR" diff "$UPSTREAM_COMMIT" "$PATCHED_COMMIT" -- \
    app/src/main/java/com/tpn/adbautoenable/AdbConfigService.java \
    app/src/main/java/com/tpn/adbautoenable/WebServer.java > "$generated"

  if ! diff -u "$PATCH_FILE" "$generated" >/dev/null; then
    echo "Versioned patch does not match patched repo diff." >&2
    echo "Patch file: $PATCH_FILE" >&2
    diff -u "$PATCH_FILE" "$generated" >&2 || true
    exit 1
  fi
  rm -f "$generated"
}

build_apk() {
  local gradle_task source_apk output_apk sha_file short_commit
  short_commit="${PATCHED_COMMIT:0:12}"
  case "$BUILD_TYPE" in
    debug)
      gradle_task=assembleDebug
      source_apk="$WORK_DIR/app/build/outputs/apk/debug/app-debug.apk"
      ;;
    release)
      gradle_task=assembleRelease
      source_apk="$WORK_DIR/app/build/outputs/apk/release/app-release-unsigned.apk"
      ;;
    *)
      echo "Unsupported build type: $BUILD_TYPE" >&2
      exit 2
      ;;
  esac

  chmod +x "$WORK_DIR/gradlew"
  (cd "$WORK_DIR" && ./gradlew "$gradle_task")
  [[ -f "$source_apk" ]] || { echo "APK not found: $source_apk" >&2; exit 1; }

  output_apk="$APK_DIR/${PACKAGE}-orchid-${short_commit}-${BUILD_TYPE}.apk"
  cp "$source_apk" "$output_apk"
  sha_file="$output_apk.sha256"
  shasum -a 256 "$output_apk" | tee "$sha_file"
  printf '\nBuilt APK: %s\nSHA256: %s\n' "$output_apk" "$sha_file"
}

case "${1:-}" in
  --help|-h|help)
    usage
    ;;
  --clean)
    rm -rf "$WORK_DIR" "$APK_DIR"
    verify_android_env
    clone_or_update
    verify_patch
    build_apk
    ;;
  '')
    verify_android_env
    clone_or_update
    verify_patch
    build_apk
    ;;
  *)
    echo "Unknown argument: $1" >&2
    usage >&2
    exit 2
    ;;
esac
