#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
BUILD_SCRIPT="${LAVENDER_BUILD_SCRIPT:-$ROOT/hosts/lavender/scripts/build.sh}"
RUN_ID="${MATRIX_RUN_ID:-matrix-$(date -u +%Y%m%dT%H%M%SZ)}"
OUTPUT_DIR="${MATRIX_OUTPUT_DIR:-/tmp/lavender-android-matrix-$RUN_ID}"
MIMIFIT_REPO="${MIMIFIT_REPO:-$HOME/c/mimifit}"
CROSSPASTE_REPO="${CROSSPASTE_REPO:-$HOME/c/crosspaste-android}"
FLUTTER_REPO="${FLUTTER_REPO:-$HOME/c/phone-snippet}"
EXPO_REPO="${EXPO_REPO:-$HOME/c/create-t3-turbo}"

usage() {
  cat <<'EOF'
Usage: multi-framework-matrix.sh

Environment overrides:
  MATRIX_RUN_ID, MATRIX_OUTPUT_DIR, LAVENDER_BUILD_SCRIPT
  MIMIFIT_REPO, CROSSPASTE_REPO, FLUTTER_REPO, EXPO_REPO

Runs serial build-only test/lint, artifact pull, and deliberately broken builds
for MimiFit, Gradle/Compose, Flutter, and Expo/React Native. Never installs or
launches an application.
EOF
}
[[ "${1:-}" != "--help" && "${1:-}" != "-h" ]] || { usage; exit 0; }
[[ $# -eq 0 ]] || { usage >&2; exit 2; }

for command in jq python3 rsync file shasum unzip; do
  command -v "$command" >/dev/null 2>&1 || { echo "missing required command: $command" >&2; exit 127; }
done
[[ -x "$BUILD_SCRIPT" ]] || { echo "Lavender build script is not executable: $BUILD_SCRIPT" >&2; exit 1; }

mkdir -p "$OUTPUT_DIR/results" "$OUTPUT_DIR/artifacts" "$OUTPUT_DIR/faults"
events="$OUTPUT_DIR/scenarios.ndjson"
artifact_events="$OUTPUT_DIR/artifacts.ndjson"
: > "$events"
: > "$artifact_events"

record_scenario() {
  local project="$1" framework="$2" scenario="$3" profile="$4" mode="$5" result="$6"
  jq -nc \
    --arg project "$project" --arg framework "$framework" --arg scenario "$scenario" \
    --arg profile "$profile" --arg mode "$mode" --slurpfile result "$result" \
    '{project:$project,framework:$framework,scenario:$scenario,profile:$profile,artifactMode:$mode,result:$result[0]}' \
    >> "$events"
}

run_success() {
  local project="$1" framework="$2" repo="$3" scenario="$4" profile="$5" mode="$6"
  local result="$OUTPUT_DIR/results/$project-$scenario.json"
  local destination="$OUTPUT_DIR/artifacts/$project-$scenario"
  local args=(--artifact-mode "$mode" --build-id "$RUN_ID-$project-$scenario" --result-json "$result")
  [[ "$mode" == pull ]] && args+=(--destination "$destination")
  "$BUILD_SCRIPT" "${args[@]}" "$repo" "$profile"
  [[ "$(jq -r '.status' "$result")" == succeeded ]] || { echo "$project $scenario did not succeed" >&2; exit 1; }
  [[ "$(jq -r '.deviceOperationPerformed' "$result")" == false ]] || { echo "$project $scenario performed a device operation" >&2; exit 1; }
  if [[ "$mode" == none ]]; then
    [[ "$(jq -r '.artifactDir' "$result")" == null ]] || { echo "$project $scenario exposed an artifact directory in build-only mode" >&2; exit 1; }
  else
    validate_artifacts "$project" "$framework" "$scenario" "$result" "$destination"
  fi
  record_scenario "$project" "$framework" "$scenario" "$profile" "$mode" "$result"
}

validate_artifacts() {
  local project="$1" framework="$2" scenario="$3" result="$4" destination="$5"
  local build_id
  build_id="$(jq -r '.buildId' "$result")"
  local count=0 artifact
  while IFS= read -r artifact; do
    [[ -f "$artifact" ]] || { echo "missing artifact: $artifact" >&2; exit 1; }
    file "$artifact" | grep -Eq 'Zip archive data|Android package' || { file "$artifact" >&2; exit 1; }
    unzip -tqq "$artifact"
    count=$((count + 1))
    python3 - "$artifact" "$project" "$framework" "$scenario" "$build_id" >> "$artifact_events" <<'PY'
import hashlib, json, os, sys, zipfile
path, project, framework, scenario, build_id = sys.argv[1:]
with open(path, "rb") as stream:
    digest = hashlib.sha256(stream.read()).hexdigest()
with zipfile.ZipFile(path) as archive:
    names = archive.namelist()
    if "AndroidManifest.xml" not in names:
        raise SystemExit(f"{path}: AndroidManifest.xml is missing")
    manifest = archive.read("AndroidManifest.xml")
    abis = sorted({name.split("/")[1] for name in names if name.startswith("lib/") and len(name.split("/")) > 2})
if framework == "expo-react-native" and abis != ["arm64-v8a"]:
    raise SystemExit(f"{path}: expected Expo arm64-v8a only, got {abis}")
print(json.dumps({
    "buildId": build_id,
    "project": project,
    "framework": framework,
    "scenario": scenario,
    "path": os.path.abspath(path),
    "kind": "apk" if path.lower().endswith(".apk") else "android-archive",
    "sizeBytes": os.path.getsize(path),
    "sha256": digest,
    "androidManifestPresent": True,
    "androidManifestSizeBytes": len(manifest),
    "androidManifestSha256": hashlib.sha256(manifest).hexdigest(),
    "abis": abis,
}, separators=(",", ":")))
PY
  done < <(find "$destination" -type f \( -name '*.apk' -o -name '*.aab' -o -name '*.aar' \) | sort)
  [[ "$count" -gt 0 ]] || { echo "$project $scenario produced no Android artifact" >&2; exit 1; }
}

inject_failure() {
  local framework="$1" checkout="$2" fault_path="$3"
  local target="$checkout/$fault_path"
  [[ -f "$target" ]] || { echo "fault target does not exist: $target" >&2; exit 1; }
  case "$framework" in
    flutter) printf '\nthis is deliberately invalid Dart syntax !!!\n' >> "$target" ;;
    expo-react-native) printf '\nthis is deliberately invalid TypeScript syntax !!!\n' >> "$target" ;;
    compose-nix|gradle-compose) printf '\nthis is deliberately invalid Kotlin syntax !!!\n' >> "$target" ;;
    *) echo "unsupported fault framework: $framework" >&2; exit 2 ;;
  esac
}

run_broken() {
  local project="$1" framework="$2" repo="$3" profile="$4" fault_path="$5"
  local checkout="$OUTPUT_DIR/faults/$project"
  local destination="$OUTPUT_DIR/artifacts/$project-broken"
  local result="$OUTPUT_DIR/results/$project-broken.json"
  rm -rf "$checkout" "$destination"
  mkdir -p "$checkout" "$destination"
  rsync -a --delete \
    --exclude '.lavender-artifacts/' --exclude '.dart_tool/' --exclude '.expo/' \
    --exclude '.gradle/' --exclude '**/.gradle/' --exclude '**/build/' --exclude 'node_modules/' \
    "$repo/" "$checkout/"
  [[ -d "$checkout/.git" ]] || { echo "$project fault checkout lost Git metadata" >&2; exit 1; }
  inject_failure "$framework" "$checkout" "$fault_path"
  printf 'stale artifact that must disappear\n' > "$destination/old.apk"
  set +e
  "$BUILD_SCRIPT" --artifact-mode pull --destination "$destination" \
    --build-id "$RUN_ID-$project-broken" --result-json "$result" \
    "$checkout" "$profile"
  local code=$?
  set -e
  [[ "$code" -ne 0 ]] || { echo "$project broken build unexpectedly succeeded" >&2; exit 1; }
  [[ "$(jq -r '.status' "$result")" == failed ]] || { echo "$project broken result is not failed" >&2; exit 1; }
  [[ "$(jq -r '.exitCode' "$result")" == "$code" ]] || { echo "$project broken exit code was not propagated" >&2; exit 1; }
  [[ ! -e "$destination" ]] || { echo "$project broken build retained stale artifacts" >&2; exit 1; }
  [[ "$(jq -r '.deviceOperationPerformed' "$result")" == false ]] || { echo "$project broken build performed a device operation" >&2; exit 1; }
  record_scenario "$project" "$framework" broken "$profile" pull "$result"
}

matrix_rows() {
  cat <<EOF
mimifit|compose-nix|$MIMIFIT_REPO|mimifit-test|mimifit-lint|mimifit-debug|android/app/src/main/java/org/librefit/ui/models/UiExerciseDC.kt
crosspaste|gradle-compose|$CROSSPASTE_REPO|project-test|project-lint|project-debug|app/src/commonMain/kotlin/com/crosspaste/ui/NavigationEvent.kt
phone-snippet|flutter|$FLUTTER_REPO|project-test|project-lint|project-debug|app/lib/main.dart
create-t3-turbo|expo-react-native|$EXPO_REPO|project-test|project-lint|project-debug|apps/expo/app.config.ts
EOF
}

while IFS='|' read -r project framework repo test_profile lint_profile debug_profile fault_path; do
  [[ -d "$repo/.git" ]] || { echo "$project repository is not a Git checkout: $repo" >&2; exit 1; }
  printf '[matrix] %s test build-only\n' "$project"
  run_success "$project" "$framework" "$repo" test "$test_profile" none
  printf '[matrix] %s lint build-only\n' "$project"
  run_success "$project" "$framework" "$repo" lint "$lint_profile" none
  printf '[matrix] %s debug artifact pull\n' "$project"
  run_success "$project" "$framework" "$repo" debug "$debug_profile" pull
  printf '[matrix] %s deliberately broken build\n' "$project"
  run_broken "$project" "$framework" "$repo" "$debug_profile" "$fault_path"
done < <(matrix_rows)

jq -s --arg runId "$RUN_ID" --arg generatedAt "$(date -u +%Y-%m-%dT%H:%M:%SZ)" \
  '{runId:$runId,generatedAt:$generatedAt,deviceOperationPerformed:false,scenarios:.}' \
  "$events" > "$OUTPUT_DIR/matrix-summary.json"
jq -s '{artifacts:.}' "$artifact_events" > "$OUTPUT_DIR/artifact-manifest.json"

scenario_count="$(jq '.scenarios | length' "$OUTPUT_DIR/matrix-summary.json")"
artifact_count="$(jq '.artifacts | length' "$OUTPUT_DIR/artifact-manifest.json")"
[[ "$scenario_count" == 16 ]] || { echo "expected 16 scenarios, got $scenario_count" >&2; exit 1; }
[[ "$artifact_count" -ge 4 ]] || { echo "expected at least 4 artifacts, got $artifact_count" >&2; exit 1; }
printf 'Lavender multi-framework matrix passed: %s scenarios, %s verified artifacts, output=%s\n' \
  "$scenario_count" "$artifact_count" "$OUTPUT_DIR"
