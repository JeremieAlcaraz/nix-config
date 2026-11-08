#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SERVICE="$ROOT/hosts/anemone/services/pi-telegram-channel"
RELEASE="$SERVICE/release.conf"
STAGE="$ROOT/hosts/anemone/scripts/apply-pi-telegram-channel.sh"
PREPARE="$ROOT/hosts/anemone/scripts/prepare-pi-telegram-update.sh"
CUTOVER="$ROOT/hosts/anemone/scripts/cutover-pi-telegram-channel.sh"
CHECK="$SERVICE/check.sh"
EXPECTED_REF="262c355ad287c1f0c841783a01770086227c8324"
EXPECTED_MIMIFIT_REF="37307d7a6e3515e9e5b8c9dc9cd8baced45d33ae"
EXPECTED_PI_VERSION="1.4.0"
EXPECTED_ENV_SHA="7efe9ac3b223258b4e08f3b1b40887f231ac31b83eb610294a3550f0452490b2"

fail() { echo "Anemone Pi Telegram runtime test failed: $*" >&2; exit 1; }

for script in "$STAGE" "$PREPARE" "$CUTOVER" "$CHECK"; do
  bash -n "$script"
done

# shellcheck disable=SC1090
source "$RELEASE"
[[ "$PI_TELEGRAM_AGENTS_SOURCE_REF" == "$EXPECTED_REF" ]] || fail "hardened agents source is not pinned"
[[ "$PI_TELEGRAM_MIMIFIT_SOURCE_REF" == "$EXPECTED_MIMIFIT_REF" ]] || fail "MimiFit product source is not pinned"
[[ "$PI_TELEGRAM_PI_VERSION" == "$EXPECTED_PI_VERSION" ]] || fail "Pi runtime version is not the fleet version"
grep -Fq 'harness/pi/packages/pi-telegram-channel | tar -xf - -C "$tmp/pkg" --strip-components=4' "$STAGE" || fail "stage does not archive the harness package path"
[[ "$PI_TELEGRAM_DAEMON_ENV_SHA256" == "$EXPECTED_ENV_SHA" ]] || fail "daemon input checksum is not pinned"
[[ "$PI_TELEGRAM_STALE_FAILURE_THRESHOLD" == 3 ]] || fail "stale failure threshold is not declared"

grep -Fq 'actual_daemon_env_sha=' "$STAGE" || fail "stage does not verify daemon.env"
grep -Fq 'actual_daemon_env_sha=' "$PREPARE" || fail "prepare does not verify daemon.env"
grep -Fq 'daemon_env_mode=' "$STAGE" || fail "stage does not verify strict daemon.env permissions"
grep -Fq 'daemon_env_mode=' "$PREPARE" || fail "prepare does not verify strict daemon.env permissions"
grep -Fq 'refusing to stop the production poller' "$PREPARE" || fail "stop guard is not fail-closed"
grep -Fq 'PI_TELEGRAM_STALE_FAILURE_THRESHOLD=%s' "$STAGE" || fail "stage does not render the threshold"
grep -Fq '.polling.consecutiveFailures' "$CUTOVER" || fail "cutover does not require hardened health"
grep -Fq '.polling.consecutiveFailures' "$CHECK" || fail "production check does not require hardened health"
git -C "$ROOT" check-ignore -q hosts/anemone/services/pi-telegram-channel/daemon.env || fail "daemon.env is not ignored"

sandbox="$(mktemp -d)"
trap 'rm -rf "$sandbox"' EXIT
mkdir -p "$sandbox/hosts/anemone/scripts" "$sandbox/hosts/anemone/services/pi-telegram-channel" "$sandbox/bin"
install -m 0755 "$PREPARE" "$sandbox/hosts/anemone/scripts/prepare-pi-telegram-update.sh"
install -m 0644 "$RELEASE" "$sandbox/hosts/anemone/services/pi-telegram-channel/release.conf"
cat >"$sandbox/bin/tailscale" <<'EOF'
#!/usr/bin/env bash
echo "tailscale must not run before daemon.env validation" >&2
exit 97
EOF
chmod +x "$sandbox/bin/tailscale"

set +e
missing_output="$(PATH="$sandbox/bin:$PATH" "$sandbox/hosts/anemone/scripts/prepare-pi-telegram-update.sh" stop MIMIFIT-PI-TELEGRAM-CUTOVER 2>&1)"
missing_rc=$?
set -e
[[ "$missing_rc" == 1 ]] || fail "missing daemon.env did not fail before remote stop"
grep -Fq 'missing ignored deployment input' <<<"$missing_output" || fail "missing input error is unclear"
! grep -Fq 'tailscale must not run' <<<"$missing_output" || fail "remote stop ran before missing-input rejection"

printf 'not-production-input\n' >"$sandbox/hosts/anemone/services/pi-telegram-channel/daemon.env"
chmod 0600 "$sandbox/hosts/anemone/services/pi-telegram-channel/daemon.env"
set +e
mismatch_output="$(PATH="$sandbox/bin:$PATH" "$sandbox/hosts/anemone/scripts/prepare-pi-telegram-update.sh" stop MIMIFIT-PI-TELEGRAM-CUTOVER 2>&1)"
mismatch_rc=$?
set -e
[[ "$mismatch_rc" == 1 ]] || fail "wrong daemon.env checksum did not fail before remote stop"
grep -Fq 'checksum mismatch; refusing to stop' <<<"$mismatch_output" || fail "checksum error is unclear"
! grep -Fq 'tailscale must not run' <<<"$mismatch_output" || fail "remote stop ran before checksum rejection"

printf 'Anemone Pi Telegram runtime tests passed: pin, input guard, threshold and hardened health contract verified\n'
