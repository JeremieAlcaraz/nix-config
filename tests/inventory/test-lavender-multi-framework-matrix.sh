#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MATRIX="$ROOT/hosts/lavender/scripts/multi-framework-matrix.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail() { echo "Lavender multi-framework matrix test failed: $*" >&2; exit 1; }

make_repo() {
  local name="$1" fault="$2"
  local repo="$TMP/$name"
  mkdir -p "$repo/.git" "$repo/$(dirname "$fault")"
  printf 'valid source\n' > "$repo/$fault"
}
make_repo mimifit android/app/src/main/java/org/librefit/ui/models/UiExerciseDC.kt
make_repo crosspaste-android app/src/commonMain/kotlin/com/crosspaste/ui/NavigationEvent.kt
make_repo phone-snippet app/lib/main.dart
make_repo create-t3-turbo apps/expo/app.config.ts

FAKE_BUILD="$TMP/fake-build.sh"
cat > "$FAKE_BUILD" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
mode="" destination="" build_id="" result=""
while [[ $# -gt 0 ]]; do
  case "$1" in
    --artifact-mode) mode="$2"; shift 2 ;;
    --destination) destination="$2"; shift 2 ;;
    --build-id) build_id="$2"; shift 2 ;;
    --result-json) result="$2"; shift 2 ;;
    *) break ;;
  esac
done
repo="$1"; profile="$2"
[[ "$mode" != pull ]] || rm -rf "$destination"
status=succeeded; code=0
if grep -Rqs 'deliberately invalid' "$repo" --exclude-dir=.git; then
  status=failed
  code=23
elif [[ "$mode" == pull ]]; then
  mkdir -p "$destination/dist"
  python3 - "$destination/dist/app.apk" "$repo" <<'PY'
import os,sys,zipfile
path,repo=sys.argv[1:]
with zipfile.ZipFile(path,"w") as z:
    z.writestr("AndroidManifest.xml",b"binary-manifest-fixture")
    if os.path.exists(os.path.join(repo,"apps/expo/app.config.ts")):
        z.writestr("lib/arm64-v8a/libfixture.so",b"fixture")
PY
fi
mkdir -p "$(dirname "$result")"
python3 - "$result" "$build_id" "$status" "$code" "$mode" "$destination" <<'PY'
import json,sys
path,bid,status,code,mode,dest=sys.argv[1:]
json.dump({"buildId":bid,"status":status,"exitCode":int(code),"artifactMode":mode,
           "artifactDir":dest if mode=="pull" and status=="succeeded" else None,
           "remoteDir":"/remote/fixture","deviceOperationPerformed":False},open(path,"w"))
PY
exit "$code"
EOF
chmod +x "$FAKE_BUILD" "$MATRIX"

OUTPUT="$TMP/output"
LAVENDER_BUILD_SCRIPT="$FAKE_BUILD" \
MATRIX_RUN_ID=test-matrix \
MATRIX_OUTPUT_DIR="$OUTPUT" \
MIMIFIT_REPO="$TMP/mimifit" \
CROSSPASTE_REPO="$TMP/crosspaste-android" \
FLUTTER_REPO="$TMP/phone-snippet" \
EXPO_REPO="$TMP/create-t3-turbo" \
  "$MATRIX" >/dev/null

[[ "$(jq '.scenarios | length' "$OUTPUT/matrix-summary.json")" == 16 ]] || fail "scenario count"
[[ "$(jq '.artifacts | length' "$OUTPUT/artifact-manifest.json")" == 4 ]] || fail "artifact count"
[[ "$(jq '[.scenarios[] | select(.scenario == "broken" and .result.status == "failed")] | length' "$OUTPUT/matrix-summary.json")" == 4 ]] || fail "broken scenarios"
[[ "$(jq '[.artifacts[] | select(.androidManifestPresent == true and (.sha256 | length) == 64)] | length' "$OUTPUT/artifact-manifest.json")" == 4 ]] || fail "artifact manifest"
[[ "$(jq '[.artifacts[] | select(.framework == "expo-react-native")][0].abis == ["arm64-v8a"]' "$OUTPUT/artifact-manifest.json")" == true ]] || fail "Expo ABI"
find "$OUTPUT/artifacts" -type f -name old.apk | grep -q . && fail "stale artifact survived"
printf 'Lavender multi-framework matrix fixture passed: 16 scenarios and verified manifests\n'
