#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
HOST="$ROOT/hosts/lavender"
PROFILES="$HOST/services/android-builder/run-profile.sh"
BUILD="$HOST/scripts/build.sh"
fail() { echo "Lavender Android builder test failed: $*" >&2; exit 1; }

[[ "$(yq -r '.spec.placement.ctid' "$HOST/inventory.yaml")" == 135 ]] || fail "unexpected CTID"
[[ "$(yq -r '.spec.resources.cores' "$HOST/inventory.yaml")" == 8 ]] || fail "unexpected CPU cap"
[[ "$(yq -r '.spec.resources.memory_mb' "$HOST/inventory.yaml")" == 12288 ]] || fail "unexpected memory cap"
[[ "$(yq -r '.spec.resources.disk_gb' "$HOST/inventory.yaml")" == 160 ]] || fail "unexpected disk size"
[[ "$(yq -r '.spec.workloads[0].ports | length' "$HOST/inventory.yaml")" == 0 ]] || fail "builder exposes an application port"

[[ -f "$HOST/services/android-builder/config.yaml.template" ]] || fail "runner config template is missing"
grep -Fq ':app:testLabUnitTest :app:compileLabAndroidTestKotlin' "$PROFILES" || fail "MimiFit unit and instrumentation compile tasks are missing"
[[ "$(grep -Fc './gradlew --no-daemon --no-watch-fs' "$PROFILES")" == 5 ]] || fail "MimiFit Gradle daemons can outlive the SSH build boundary"
grep -Fq ':app:assembleDebug' "$PROFILES" || fail "MimiFit debug build task is missing"
grep -Fq ':app:assembleLab' "$PROFILES" || fail "MimiFit lab build task is missing"
grep -Fq ':app:assembleLab :app:assembleLabAndroidTest' "$PROFILES" || fail "MimiFit LAB app/test APK profile is missing"
[[ "$(grep -Fc ':app:lintDebug' "$PROFILES")" == 1 ]] || fail "lint must have exactly one profile invocation"
grep -Fq '20m nix develop' "$PROFILES" || fail "lint timeout is not bounded"
grep -Fq 'nix develop -c bash -c' "$PROFILES" || fail "MimiFit profiles bypass the required flake"
grep -Fq 'project-*)' "$PROFILES" || fail "project-owned named profiles are not dispatched"
grep -Fq '"$WORKSPACE/scripts/lavender-build.sh" "$project_profile"' "$PROFILES" || fail "project-owned profile name is not forwarded"
grep -Fq 'flock' "$HOST/services/android-builder/run-locked.sh" || fail "capacity lock is missing"
grep -Fq -- '--close --nonblock --conflict-exit-code' "$HOST/services/android-builder/run-locked.sh" || fail "capacity conflicts are not deterministic"
grep -Fq 'run-managed.sh' "$PROFILES" || fail "profile commands bypass managed process-tree cleanup"
[[ "$(grep -Fc 'timeout --foreground' "$PROFILES")" == 7 ]] || fail "timeout may create process groups outside managed cancellation"
grep -Fq 'https://releases.nixos.org/nix/nix-2.35.1/install' "$HOST/scripts/apply.sh" || fail "Nix installer version is not pinned"
grep -Fq '34e0ef63ec1f3e552e15069660afd9a0a23f69009e340c33067595252888286c' "$HOST/scripts/apply.sh" || fail "Nix installer checksum is not pinned"
grep -Fq 'chown -R root:root' "$BUILD" || fail "source sync can preserve unsafe macOS ownership"
! grep -Fq 'rsync -az' "$BUILD" || fail "source sync requests unsupported ownership preservation from macOS rsync"

if rg -n '(^|[^A-Za-z])(installDebug|installRelease|adb[[:space:]]+(install|uninstall)|pm[[:space:]]+clear)([^A-Za-z]|$)' "$HOST" --glob '*.sh'; then
  fail "device-mutating Android command found"
fi
if rg -n '(docker|podman)[[:space:]]+(run|build|compose)' "$HOST" --glob '*.sh'; then
  fail "nested container build command found"
fi

"$HOST/scripts/provision.sh" dry-run >/dev/null
"$HOST/scripts/apply.sh" dry-run >/dev/null
if "$BUILD" >/dev/null 2>&1; then
  fail "build wrapper accepted a missing source directory"
fi
"$ROOT/tests/inventory/test-lavender-build-wrapper.sh" >/dev/null
"$ROOT/tests/inventory/test-lavender-multi-framework-matrix.sh" >/dev/null
"$ROOT/tests/inventory/test-lavender-failure-boundaries.sh" >/dev/null

printf 'Lavender Android builder tests: resources, safe profiles, wrapper modes, matrix fixtures and dry-runs passed\n'
