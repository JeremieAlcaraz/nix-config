#!/usr/bin/env bash
# shellcheck disable=SC2034 # This sourced library exports profile fields to callers.
set -euo pipefail

LIVE_MIRROR_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
LIVE_MIRROR_REPO_ROOT="$(cd "$LIVE_MIRROR_ROOT/../../.." && pwd)"
LIVE_MIRROR_PROFILE_TOOL="$LIVE_MIRROR_ROOT/profile.py"
LIVE_MIRROR_COMMON_IGNORES="$LIVE_MIRROR_ROOT/common-ignores.txt"

live_mirror_load_profile() {
  local profile="${1:?profile path required}"
  [[ -f "$profile" ]] || { echo "live-mirror: profile not found: $profile" >&2; return 1; }
  LIVE_MIRROR_PROFILE="$(cd "$(dirname "$profile")" && pwd)/$(basename "$profile")"
  local values=() value
  while IFS= read -r value; do
    values+=("$value")
  done < <(
    "$LIVE_MIRROR_PROFILE_TOOL" export "$LIVE_MIRROR_PROFILE" \
      --repo-root "$LIVE_MIRROR_REPO_ROOT"
  )
  [[ "${#values[@]}" -eq 18 ]] || {
    echo "live-mirror: invalid profile export" >&2
    return 1
  }
  LIVE_MIRROR_ID="${values[0]}"
  LIVE_MIRROR_SOURCE="${values[1]}"
  LIVE_MIRROR_REMOTE_NODE="${values[2]}"
  LIVE_MIRROR_REMOTE_HOST="${values[3]}"
  LIVE_MIRROR_REMOTE_PATH="${values[4]}"
  LIVE_MIRROR_OWNER="${values[5]}"
  LIVE_MIRROR_GROUP="${values[6]}"
  LIVE_MIRROR_MARKER_NAME="${values[7]}"
  LIVE_MIRROR_MARKER_SOURCE="${values[8]}"
  LIVE_MIRROR_SESSION_NAME="${values[9]}"
  LIVE_MIRROR_STATE_ROOT="${values[10]}"
  LIVE_MIRROR_LOG_DIRECTORY="${values[11]}"
  LIVE_MIRROR_LAUNCH_AGENT_LABEL="${values[12]}"
  LIVE_MIRROR_COMPATIBILITY_STRATEGY="${values[13]}"
  LIVE_MIRROR_LEGACY_CONTROLLER="${values[14]}"
  LIVE_MIRROR_LEGACY_STATE_DIRECTORY="${values[15]}"
  LIVE_MIRROR_LEGACY_SESSION_NAME="${values[16]}"
  LIVE_MIRROR_LEGACY_LAUNCH_AGENT_LABEL="${values[17]}"
  LIVE_MIRROR_REMOTE="$LIVE_MIRROR_REMOTE_HOST:$LIVE_MIRROR_REMOTE_PATH"
  LIVE_MIRROR_MUTAGEN_DATA_DIRECTORY="$LIVE_MIRROR_STATE_ROOT/mutagen"
  LIVE_MIRROR_KNOWN_HOSTS="$LIVE_MIRROR_STATE_ROOT/ssh_known_hosts"
  export LIVE_MIRROR_PROFILE LIVE_MIRROR_ID LIVE_MIRROR_KNOWN_HOSTS
  export MUTAGEN_DATA_DIRECTORY="$LIVE_MIRROR_MUTAGEN_DATA_DIRECTORY"
  export MUTAGEN_SSH_PATH="${LIVE_MIRROR_MUTAGEN_SSH_PATH:-$LIVE_MIRROR_ROOT/openssh}"
}

live_mirror_assert_active_profile() {
  # A host-owned retirement declaration blocks all ordinary reactivation paths.
  local retired
  retired="$(dirname "$LIVE_MIRROR_PROFILE")/retired.json"
  [[ -e "$retired" ]] || return 0
  python3 - "$retired" "$LIVE_MIRROR_ID" <<'PY'
import json
from pathlib import Path
import sys
record = json.loads(Path(sys.argv[1]).read_text())
if record.get('state') != 'retired' or record.get('profile') != sys.argv[2]:
    raise SystemExit('live-mirror: invalid retirement declaration; refusing activation')
raise SystemExit('live-mirror: controller retired; activation requires an explicit reviewed rollback')
PY
}

live_mirror_profile_ignores() {
  "$LIVE_MIRROR_PROFILE_TOOL" ignores "$LIVE_MIRROR_PROFILE" \
    --repo-root "$LIVE_MIRROR_REPO_ROOT" \
    --common-ignores "$LIVE_MIRROR_COMMON_IGNORES"
}
