#!/usr/bin/env bash
set -euo pipefail
source "$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)/lib.sh"

packages=(
  com.tailscale.ipn
  com.termux
  com.termux.boot
  com.termux.api
  com.tpn.adbautoenable
)

section() {
  printf '\n== %s ==\n' "$*"
}

section "ADB control plane"
orchid_adb_connect
orchid_adb_shell echo ok | grep -qx ok
echo "OK: ADB shell works on $ORCHID_ADB_TARGET"

section "Installed packages"
for package in "${packages[@]}"; do
  if orchid_adb_shell pm list packages "$package" | grep -qx "package:$package"; then
    echo "OK: $package installed"
  else
    echo "WARN: $package not installed or not visible"
  fi
done

section "Battery/device-idle whitelist"
whitelist="$(orchid_adb_shell dumpsys deviceidle whitelist 2>/dev/null || true)"
for package in "${packages[@]}"; do
  if grep -q "[, ]$package," <<<"$whitelist" || grep -q "$package" <<<"$whitelist"; then
    echo "OK: $package is in device-idle whitelist"
  else
    echo "WARN: $package is not in device-idle whitelist"
  fi
done

section "App standby buckets"
cat <<'EOF'
Reference: lower is more active. 5=active on current Android builds; 10=working_set.
EOF
for package in "${packages[@]}"; do
  bucket="$(orchid_adb_shell am get-standby-bucket "$package" 2>/dev/null | tr -d '\r' || true)"
  echo "$package: ${bucket:-unknown}"
done

section "VPN/Tailscale network"
if orchid_adb_shell dumpsys connectivity | grep -q 'VPN:com.tailscale.ipn'; then
  echo "OK: Android reports an active Tailscale VPN network"
else
  echo "WARN: Android connectivity dump does not show active Tailscale VPN"
fi

if orchid_adb_shell ip addr show tun0 2>/dev/null | grep -q "$ORCHID_TAILSCALE_IP"; then
  echo "OK: tun0 has Orchid Tailscale IP $ORCHID_TAILSCALE_IP"
else
  echo "WARN: tun0 does not show $ORCHID_TAILSCALE_IP"
fi

section "External Tailscale reachability"
tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_DNS_NAME" || tailscale ping --until-direct=false -c 2 "$ORCHID_TAILSCALE_IP"

section "ADB/Termux smoke pointers"
echo "Run full validation: just orchid-smoke"
echo "Run recovery simulation: just orchid-smoke --simulate-termux-failure"
