#!/usr/bin/env bash
set -euo pipefail

MODE="${1:-dry-run}"
CONFIRM="${2:-}"
case "$MODE" in
  dry-run|apply|rollback) ;;
  *) echo "Usage: migrate.sh [dry-run|apply|rollback] [confirmation]" >&2; exit 2 ;;
esac

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../../.." && pwd)"
SHARED="$ROOT/ops/mutagen/live-mirror"
CURRENT="$ROOT/hosts/marigold/services/content-sync/live-mirror.json"
LEGACY="$ROOT/hosts/marigold/services/content-sync/legacy-live-mirror.json"

"$SHARED/profile.py" validate "$CURRENT" --repo-root "$ROOT" >/dev/null
"$SHARED/profile.py" validate "$LEGACY" --repo-root "$ROOT" >/dev/null

cat <<EOF
Content Mutagen code-only migration
  mode:           $MODE
  legacy session: j12z-content-bluebell (preserved)
  new session:    j12z-content-code-bluebell
  beta:           root@bluebell:/srv/j12zcontent/repo
  excluded data:  /content (left untouched on beta)
EOF

if [[ "$MODE" == dry-run ]]; then
  echo "DRY RUN: historical profiles validated; #800 retired this migration because its alpha is a placeholder."
  exit 0
fi

# infra#800 replaced this migration with mimicontent-live-mirror.json. Both
# historical profiles point at ~/code/j12zcontent, now a Pi placeholder. Refuse
# even the former confirmation tokens so no operator can resume an unsafe writer.
echo "migration retired by infra#800: historical alpha ~/code/j12zcontent is invalid; use the canonical content-sync recipes" >&2
exit 1

if [[ "$MODE" == apply && "$CONFIRM" != content-code-only ]] \
  || [[ "$MODE" == rollback && "$CONFIRM" != restore-legacy ]]; then
  echo "explicit confirmation token required for $MODE" >&2
  exit 1
fi

rollback_to_legacy() {
  "$SHARED/launchd.sh" "$CURRENT" remove >/dev/null 2>&1 || true
  "$SHARED/live-mirror.sh" "$CURRENT" pause >/dev/null 2>&1 || true
  LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1 "$SHARED/apply.sh" "$LEGACY" apply
}

if [[ "$MODE" == rollback ]]; then
  rollback_to_legacy
  "$SHARED/live-mirror.sh" "$LEGACY" check
  echo "legacy Content mirror resumed; new session state and beta content were preserved"
  exit 0
fi

"$SHARED/launchd.sh" "$LEGACY" remove
"$SHARED/live-mirror.sh" "$LEGACY" pause
trap rollback_to_legacy ERR
LIVE_MIRROR_LEGACY_CONTROLLER_STOPPED=1 "$SHARED/apply.sh" "$CURRENT" apply
"$SHARED/live-mirror.sh" "$CURRENT" smoke
"$SHARED/live-mirror.sh" "$CURRENT" check
trap - ERR
echo "Content code-only mirror active; legacy session remains paused and preserved"
