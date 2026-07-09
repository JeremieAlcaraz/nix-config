#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

YES=0
DRY_RUN=0
USB_ONLY=0
REQUIRE_APPS=0
SKIP_TERMUX_REFRESH=0
SKIP_VALIDATION=0
ADB_SERIAL="${ORCHID_BOOTSTRAP_ADB_SERIAL:-}"
EXPECTED_ADB_MODEL="$(orchid_fact adb_model)"
MANUAL_BOOTSTRAP="$ORCHID_DIR/.work/bootstrap/termux-bootstrap-manual.sh"
REQUIRED_PACKAGES=(
  com.termux
  com.termux.api
  com.termux.boot
  com.tailscale.ipn
)
BATTERY_PACKAGES=(
  com.termux
  com.termux.api
  com.termux.boot
  com.tailscale.ipn
  "$ORCHID_ADB_PACKAGE"
)

usage() {
  cat <<USAGE
Usage: $0 [--yes] [--dry-run] [--serial SERIAL]

Guided first-time bootstrap wizard for Orchid.

The wizard is intentionally safe and idempotent. It verifies the connected
Android device, checks required apps, prepares/reuses the Termux SSH key,
applies ADB-visible runtime exemptions, and either refreshes Termux over SSH or
writes a manual bootstrap script for first-time Termux setup.

Options:
  --yes                  Do safe non-destructive actions without prompting.
  --dry-run              Print what would happen without mutating phone/local state.
  --serial S             Use a specific adb serial. Defaults to ORCHID_BOOTSTRAP_ADB_SERIAL
                         or auto-selects when a single adb device is available.
  --usb-only             Refuse network ADB serials such as orchid:5555.
  --require-apps         Stop when required Android apps are missing.
  --skip-termux-refresh  Do not run the Termux package/key/boot-script refresh over SSH.
  --skip-validation      Do not run final tailscale/check validation.

Environment:
  ORCHID_BOOTSTRAP_ADB_SERIAL  adb serial override
  ORCHID_SSH_KEY               local private key path; default from facts.json
USAGE
}

has_gum() { command -v gum >/dev/null 2>&1; }

style() {
  local kind="$1"; shift
  if has_gum; then
    case "$kind" in
      h) gum style --bold --foreground 212 --border rounded --padding '0 1' "$*" ;;
      ok) gum style --foreground 42 "OK: $*" ;;
      warn) gum style --foreground 214 "WARN: $*" ;;
      err) gum style --foreground 196 "FAIL: $*" ;;
      info|*) gum style --foreground 245 "$*" ;;
    esac
  else
    case "$kind" in
      h) printf '\n== %s ==\n' "$*" ;;
      ok) printf 'OK: %s\n' "$*" ;;
      warn) printf 'WARN: %s\n' "$*" ;;
      err) printf 'FAIL: %s\n' "$*" ;;
      info|*) printf '%s\n' "$*" ;;
    esac
  fi
}

confirm() {
  local prompt="$1"
  if [[ "$YES" == 1 ]]; then
    return 0
  fi
  if has_gum; then
    gum confirm "$prompt"
  else
    read -r -p "$prompt [y/N] " answer
    [[ "$answer" =~ ^[Yy]$ ]]
  fi
}

run_cmd() {
  if [[ "$DRY_RUN" == 1 ]]; then
    printf '+ %q' "$1"; shift; printf ' %q' "$@"; printf '\n'
  else
    "$@"
  fi
}

fail_actionable() {
  style err "$1"
  shift || true
  if [[ $# -gt 0 ]]; then
    printf '%s\n' "$@" >&2
  fi
  exit 1
}

parse_args() {
  while [[ $# -gt 0 ]]; do
    case "$1" in
      --yes|-y)
        YES=1; shift ;;
      --dry-run)
        DRY_RUN=1; shift ;;
      --usb-only)
        USB_ONLY=1; shift ;;
      --require-apps)
        REQUIRE_APPS=1; shift ;;
      --skip-termux-refresh)
        SKIP_TERMUX_REFRESH=1; shift ;;
      --skip-validation)
        SKIP_VALIDATION=1; shift ;;
      --serial)
        [[ $# -ge 2 ]] || fail_actionable "--serial requires a value"
        ADB_SERIAL="$2"; shift 2 ;;
      -h|--help|help)
        usage; exit 0 ;;
      *)
        fail_actionable "Unknown argument: $1" "Run: $0 --help" ;;
    esac
  done
}

adb_for_serial() {
  adb -s "$ADB_SERIAL" "$@"
}

select_adb_device() {
  style h "1. ADB device detection"
  orchid_require_adb || exit 1

  local devices
  devices="$(adb devices -l | awk 'NR>1 && $2=="device" {print $0}')"
  if [[ -z "$devices" ]]; then
    fail_actionable \
      "No usable adb device detected." \
      "Connect Orchid over USB, unlock it, accept the Android debugging prompt, then rerun:" \
      "  just orchid-setup-wizard" \
      "" \
      "Current adb devices output:" \
      "$(adb devices -l)"
  fi

  if [[ -n "$ADB_SERIAL" ]]; then
    if ! awk -v s="$ADB_SERIAL" '$1==s && $2=="device" {found=1} END{exit !found}' <<<"$devices"; then
      fail_actionable "Requested adb serial is not available as a ready device: $ADB_SERIAL" "$(adb devices -l)"
    fi
  else
    local count
    count="$(wc -l <<<"$devices" | tr -d ' ')"
    if [[ "$count" == 1 ]]; then
      ADB_SERIAL="$(awk 'NR==1 {print $1}' <<<"$devices")"
    elif has_gum; then
      ADB_SERIAL="$(printf '%s\n' "$devices" | gum choose --header 'Select Orchid adb device' | awk '{print $1}')"
    else
      fail_actionable "Multiple adb devices detected; rerun with --serial SERIAL." "$devices"
    fi
  fi

  if [[ "$ADB_SERIAL" == *:* ]]; then
    if [[ "$USB_ONLY" == 1 ]]; then
      fail_actionable \
        "Selected adb serial looks like network ADB, but --usb-only was requested: $ADB_SERIAL" \
        "Connect Orchid over USB and rerun, or omit --usb-only for repair flows over Tailscale ADB."
    fi
    style warn "Selected adb serial looks like network ADB ($ADB_SERIAL), not USB. This is fine for repair flows, but first bootstrap should usually use USB."
  fi

  style ok "Using adb serial: $ADB_SERIAL"
}

check_model() {
  style h "2. Device identity"
  local model device manufacturer release
  model="$(adb_for_serial shell getprop ro.product.model | tr -d '\r')"
  device="$(adb_for_serial shell getprop ro.product.device | tr -d '\r')"
  manufacturer="$(adb_for_serial shell getprop ro.product.manufacturer | tr -d '\r')"
  release="$(adb_for_serial shell getprop ro.build.version.release | tr -d '\r')"
  style info "manufacturer: ${manufacturer:-unknown}"
  style info "model: ${model:-unknown}"
  style info "device: ${device:-unknown}"
  style info "android: ${release:-unknown}"

  if [[ "$model" == "$EXPECTED_ADB_MODEL" || "$device" == "$EXPECTED_ADB_MODEL" || "$model" == *"Nothing Phone"* ]]; then
    style ok "Device matches Orchid expectation ($EXPECTED_ADB_MODEL / Nothing Phone)."
  else
    style warn "Device does not look exactly like Orchid (expected ADB model $EXPECTED_ADB_MODEL)."
    confirm "Continue anyway?" || exit 1
  fi
}

check_android_packages() {
  style h "3. Required Android apps"
  local package missing=0
  for package in "${REQUIRED_PACKAGES[@]}"; do
    if adb_for_serial shell pm list packages "$package" | tr -d '\r' | grep -qx "package:$package"; then
      style ok "$package installed"
    else
      style warn "$package missing or not visible"
      missing=1
    fi
  done
  if [[ "$missing" == 1 ]]; then
    cat <<'EOF'
Install missing apps manually, then rerun the wizard:
- Termux: https://f-droid.org/packages/com.termux/
- Termux:API: https://f-droid.org/packages/com.termux.api/
- Termux:Boot: https://f-droid.org/packages/com.termux.boot/
- Tailscale: Play Store or F-Droid-compatible source
EOF
    if [[ "$REQUIRE_APPS" == 1 ]]; then
      fail_actionable "Required Android apps are missing and --require-apps was requested."
    fi
    if [[ "$YES" == 1 ]]; then
      style warn "Continuing because --yes was provided, but bootstrap may be incomplete until missing apps are installed."
    else
      confirm "Continue despite missing Android apps?" || exit 1
    fi
  fi
}

ensure_ssh_key() {
  style h "4. Local SSH key"
  if [[ -f "$ORCHID_SSH_KEY" && -f "$ORCHID_SSH_KEY.pub" ]]; then
    style ok "SSH key exists: $ORCHID_SSH_KEY"
    return
  fi
  style warn "SSH key is missing: $ORCHID_SSH_KEY"
  if confirm "Generate a new ed25519 key for Orchid?"; then
    run_cmd ssh-keygen -t ed25519 -N '' -f "$ORCHID_SSH_KEY" -C "orchid-termux"
    style ok "Generated SSH key: $ORCHID_SSH_KEY"
  else
    fail_actionable "SSH key is required for Termux bootstrap." "Create it or set ORCHID_SSH_KEY, then rerun."
  fi
}

write_manual_bootstrap() {
  mkdir -p "$(dirname "$MANUAL_BOOTSTRAP")"
  local pub
  pub="$(cat "$ORCHID_SSH_KEY.pub")"
  {
    printf 'export ORCHID_SSH_PUBLIC_KEY=%q\n' "$pub"
    cat "$ORCHID_DIR/termux/bootstrap.sh"
  } > "$MANUAL_BOOTSTRAP"
  chmod 700 "$MANUAL_BOOTSTRAP"
  style ok "Wrote manual Termux bootstrap script: $MANUAL_BOOTSTRAP"
}

refresh_termux_over_ssh() {
  style h "5. Termux bootstrap / refresh"
  if [[ "$SKIP_TERMUX_REFRESH" == 1 ]]; then
    style warn "Skipping Termux refresh because --skip-termux-refresh was provided."
    return 0
  fi

  if orchid_tcp_check "$ORCHID_SSH_HOST" "$ORCHID_SSH_PORT" 3 >/dev/null 2>&1 || \
    orchid_tcp_check "$ORCHID_SSH_FALLBACK_HOST" "$ORCHID_SSH_PORT" 3 >/dev/null 2>&1; then
    style ok "Termux SSH is reachable; refreshing packages, key, and boot script over SSH."
    local pub
    pub="$(cat "$ORCHID_SSH_KEY.pub")"
    if [[ "$DRY_RUN" == 1 ]]; then
      style info "Would run termux/bootstrap.sh over SSH with ORCHID_SSH_PUBLIC_KEY."
    else
      local escaped_pub remote_cmd
      escaped_pub="$(printf '%q' "$pub")"
      remote_cmd="tmp=\$HOME/.orchid-bootstrap.sh; cat > \$tmp; ORCHID_SSH_PUBLIC_KEY=$escaped_pub sh \$tmp; rm -f \$tmp"
      orchid_ssh_base "$remote_cmd" < "$ORCHID_DIR/termux/bootstrap.sh"
    fi
  else
    style warn "Termux SSH is not reachable yet; generating manual bootstrap instructions."
    write_manual_bootstrap
    cat <<EOF
Manual first-time Termux step:

1. Open Termux on Orchid.
2. Copy/paste the contents of:
   $MANUAL_BOOTSTRAP
3. When it prints DONE, rerun:
   just orchid-setup-wizard

The script is idempotent: it installs openssh/termux-api/tmux, adds your public
key once, installs ~/.termux/boot/start-sshd, starts sshd, and creates tmux
session '$ORCHID_TMUX_SESSION'.
EOF
  fi
}

apply_runtime_exemptions() {
  style h "6. Runtime and battery exemptions visible through ADB"
  local package
  for package in "${BATTERY_PACKAGES[@]}"; do
    if adb_for_serial shell pm list packages "$package" | tr -d '\r' | grep -qx "package:$package"; then
      style info "Whitelisting $package in device-idle and setting standby bucket active"
      if [[ "$DRY_RUN" != 1 ]]; then
        adb_for_serial shell dumpsys deviceidle whitelist +"$package" >/dev/null 2>&1 || true
        adb_for_serial shell am set-standby-bucket "$package" active >/dev/null 2>&1 || true
      fi
    fi
  done
  cat <<'EOF'
Manual Android settings still matter:
- Set Tailscale battery usage to Unrestricted.
- Set Termux, Termux:API, and Termux:Boot battery usage to Unrestricted.
- Open Termux:Boot once after install.
- Enable Tailscale Always-on VPN if desired.
EOF
}

validate() {
  style h "7. Validation"
  if [[ "$SKIP_VALIDATION" == 1 ]]; then
    style warn "Skipping final validation because --skip-validation was provided."
    return 0
  fi

  style info "Checking Tailscale DNS resolution for orchid..."
  tailscale ip "$ORCHID_TAILSCALE_DNS_NAME" >/dev/null 2>&1 && style ok "tailscale ip $ORCHID_TAILSCALE_DNS_NAME works" || style warn "tailscale ip $ORCHID_TAILSCALE_DNS_NAME failed"

  if "$ORCHID_SCRIPT_DIR/check.sh"; then
    style ok "orchid-check passed"
  else
    style warn "orchid-check did not pass yet. This can be normal before Tailscale/ADB/Termux are fully paired."
  fi

  cat <<EOF
Next recommended validation once ADB/Tailscale pairing is complete:

  just orchid-adb-status
  just orchid-smoke
  just orchid-smoke --simulate-termux-failure
EOF
}

main() {
  parse_args "$@"
  style h "Orchid first-time Android bootstrap wizard"
  select_adb_device
  check_model
  check_android_packages
  ensure_ssh_key
  refresh_termux_over_ssh
  apply_runtime_exemptions
  validate
  style ok "Wizard completed. It is safe to rerun."
}

main "$@"
