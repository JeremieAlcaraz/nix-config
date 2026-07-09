#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WIZARD="$ROOT/hosts/orchid/scripts/setup-wizard.sh"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

pass=0
fail=0

make_fake_adb() {
  local mode="$1"
  cat > "$TMP/adb" <<'SH'
#!/usr/bin/env bash
mode="${FAKE_ADB_MODE:-usb-present}"
if [[ "$1" == "devices" ]]; then
  echo 'List of devices attached'
  case "$mode" in
    no-devices) ;;
    network-present) echo 'orchid:5555 device product:AsteroidsEEA model:A059 device:Asteroids transport_id:1' ;;
    usb-missing-apps|usb-present) echo 'USB123 device product:AsteroidsEEA model:A059 device:Asteroids transport_id:1' ;;
    *) echo "$mode device product:AsteroidsEEA model:A059 device:Asteroids transport_id:1" ;;
  esac
  exit 0
fi
if [[ "$1" == "-s" ]]; then
  shift 2
fi
if [[ "$1" == "shell" ]]; then
  shift
  case "$*" in
    'getprop ro.product.model') echo 'A059'; exit 0 ;;
    'getprop ro.product.device') echo 'Asteroids'; exit 0 ;;
    'getprop ro.product.manufacturer') echo 'Nothing'; exit 0 ;;
    'getprop ro.build.version.release') echo '16'; exit 0 ;;
    pm\ list\ packages*)
      if [[ "$mode" == "usb-missing-apps" ]]; then
        exit 0
      fi
      pkg="${*: -1}"
      echo "package:$pkg"
      exit 0
      ;;
    dumpsys\ deviceidle\ whitelist*) exit 0 ;;
    am\ set-standby-bucket*) exit 0 ;;
  esac
fi
echo "fake adb: $*" >&2
exit 0
SH
  chmod +x "$TMP/adb"
  export FAKE_ADB_MODE="$mode"
}

assert_contains() {
  local file="$1" needle="$2"
  if ! grep -Fq -- "$needle" "$file"; then
    echo "Expected output to contain: $needle" >&2
    echo "--- output ---" >&2
    cat "$file" >&2
    return 1
  fi
}

assert_not_contains() {
  local file="$1" needle="$2"
  if grep -Fq -- "$needle" "$file"; then
    echo "Expected output not to contain: $needle" >&2
    echo "--- output ---" >&2
    cat "$file" >&2
    return 1
  fi
}

run_case() {
  local name="$1" expected_rc="$2" mode="$3"
  shift 3
  local out="$TMP/${name//[^A-Za-z0-9_.-]/_}.log"
  make_fake_adb "$mode"
  set +e
  PATH="$TMP:$PATH" "$WIZARD" "$@" >"$out" 2>&1
  local rc=$?
  set -e
  if [[ "$rc" != "$expected_rc" ]]; then
    echo "not ok - $name (expected rc $expected_rc, got $rc)" >&2
    cat "$out" >&2
    fail=$((fail + 1))
    return 0
  fi
  if "check_$name" "$out"; then
    echo "ok - $name"
    pass=$((pass + 1))
  else
    echo "not ok - $name" >&2
    fail=$((fail + 1))
  fi
}

check_no_device() {
  assert_contains "$1" "No usable adb device detected."
  assert_contains "$1" "just orchid-setup-wizard"
}

check_usb_only_rejects_network_adb() {
  assert_contains "$1" "network ADB"
  assert_contains "$1" "--usb-only was requested"
}

check_require_apps_blocks_missing_apps() {
  assert_contains "$1" "com.termux missing or not visible"
  assert_contains "$1" "--require-apps was requested"
}

check_skip_termux_refresh() {
  assert_contains "$1" "Skipping Termux refresh because --skip-termux-refresh was provided."
  assert_contains "$1" "Skipping final validation because --skip-validation was provided."
  assert_not_contains "$1" "Would run termux/bootstrap.sh over SSH"
}

check_usb_present_happy_path() {
  assert_contains "$1" "Using adb serial: USB123"
  assert_contains "$1" "Device matches Orchid expectation"
  assert_contains "$1" "com.termux installed"
  assert_contains "$1" "Skipping final validation because --skip-validation was provided."
}

run_case no_device 1 no-devices --yes --skip-validation
run_case usb_only_rejects_network_adb 1 network-present --yes --dry-run --usb-only --skip-validation
run_case require_apps_blocks_missing_apps 1 usb-missing-apps --yes --require-apps --skip-validation
run_case skip_termux_refresh 0 usb-present --yes --dry-run --skip-termux-refresh --skip-validation
run_case usb_present_happy_path 0 usb-present --yes --dry-run --skip-termux-refresh --skip-validation

printf '\n%d passed, %d failed\n' "$pass" "$fail"
[[ "$fail" == 0 ]]
