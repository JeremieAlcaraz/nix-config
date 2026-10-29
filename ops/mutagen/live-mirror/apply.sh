#!/usr/bin/env bash
set -euo pipefail

PROFILE="${1:-}"
MODE="${2:-dry-run}"
[[ -n "$PROFILE" ]] || { echo "usage: $0 <profile.json> [dry-run|apply]" >&2; exit 2; }
[[ "$MODE" == dry-run || "$MODE" == apply ]] || { echo "usage: $0 <profile.json> [dry-run|apply]" >&2; exit 2; }
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck disable=SC1091
source "$ROOT/lib.sh"
live_mirror_load_profile "$PROFILE"
if [[ "$MODE" == apply ]]; then
  live_mirror_assert_active_profile
fi
"$ROOT/profile.py" validate "$LIVE_MIRROR_PROFILE" --repo-root "$LIVE_MIRROR_REPO_ROOT" >/dev/null
"$ROOT/bootstrap.sh" "$MODE"

if [[ "$MODE" == dry-run ]]; then
  "$ROOT/launchd.sh" "$LIVE_MIRROR_PROFILE" dry-run
  cat <<EOF
DRY RUN: profile $LIVE_MIRROR_ID validated. No download, SSH, Tailscale, Mutagen, mirror or LaunchAgent mutation occurred.
Runtime apply would create or resume only session $LIVE_MIRROR_SESSION_NAME in $LIVE_MIRROR_STATE_ROOT.
EOF
  exit 0
fi

if [[ "$LIVE_MIRROR_COMPATIBILITY_STRATEGY" != new && "${LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED:-0}" != 1 ]]; then
  cat >&2 <<EOF
live-mirror[$LIVE_MIRROR_ID]: refusing compatibility cutover without confirmation that the legacy LaunchAgent/controller is stopped.
Inspect alpha and beta, boot out the legacy controller, then rerun with LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1 after explicit approval.
No session terminate, reset or recreation will be performed.
EOF
  exit 1
fi

"$ROOT/live-mirror.sh" "$LIVE_MIRROR_PROFILE" start
"$ROOT/launchd.sh" "$LIVE_MIRROR_PROFILE" apply
"$ROOT/live-mirror.sh" "$LIVE_MIRROR_PROFILE" check
