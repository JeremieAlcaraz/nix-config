#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
mkdir -p "$TMP/bin"
export COSMOS_FIXTURE_LOG="$TMP/calls" COSMOS_FIXTURE_FAIL=0
cat >"$TMP/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >>"$COSMOS_FIXTURE_LOG"
command="${*: -1}"
if [[ "$command" == *'oss-restic-backup.timer'* ]]; then exit "$COSMOS_FIXTURE_FAIL"; fi
if [[ "$command" == *'tar --no-same-owner'* || "$command" == *'cat >'* ]]; then cat >/dev/null; fi
EOF
cat >"$TMP/bin/sops" <<'EOF'
#!/usr/bin/env bash
exit 91
EOF
chmod +x "$TMP/bin/"*
export PATH="$TMP/bin:$PATH"
"$ROOT/hosts/cosmos/scripts/apply.sh" dry-run runtime >/dev/null
[[ ! -e "$COSMOS_FIXTURE_LOG" ]]
"$ROOT/hosts/cosmos/scripts/apply.sh" apply runtime >/dev/null
grep -Fq 'systemctl is-active --quiet oss-restic-backup.timer' "$COSMOS_FIXTURE_LOG"
grep -Fq '/opt/daisy-apps/oss/apply-runtime.sh' "$COSMOS_FIXTURE_LOG"
if grep -Eq 'apt-get|rclone-rollout|restic-install|sops' "$COSMOS_FIXTURE_LOG"; then exit 1; fi
: >"$COSMOS_FIXTURE_LOG"
export COSMOS_FIXTURE_FAIL=1
if "$ROOT/hosts/cosmos/scripts/apply.sh" apply runtime >/dev/null 2>&1; then
  echo 'runtime deploy accepted missing backup prerequisites' >&2; exit 1
fi
if grep -Fq 'apply-runtime.sh' "$COSMOS_FIXTURE_LOG"; then exit 1; fi
if "$ROOT/hosts/cosmos/scripts/apply.sh" dry-run invalid >/dev/null 2>&1; then exit 1; fi
printf 'Cosmos runtime deploy tests: no SOPS, preserved backup, fail-closed preflight and offline dry-run passed\n'
