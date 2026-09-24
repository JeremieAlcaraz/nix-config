#!/usr/bin/env bash
set -euo pipefail

HOST_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TARGET="${BROWALLIA_TARGET:-jeremie@browallia}"

"$HOST_DIR/scripts/check.sh"

# Every expansion in this single-quoted block belongs to the remote shell.
# shellcheck disable=SC2016
tailscale ssh "$TARGET" 'set -euo pipefail
  test "$(dpkg-query -W -f='\''${Version}'\'' kasmvncserver)" = 1.5.0-1
  dpkg-query -W google-chrome-stable xfce4 gnome-keyring >/dev/null
  systemctl is-enabled --quiet browser-gui.service
  systemctl is-active --quiet browser-gui.service
  systemctl is-active --quiet ssh qemu-guest-agent tailscaled
  test ! -e /etc/systemd/system/display-manager.service || ! systemctl is-active --quiet display-manager.service
  getent passwd browser >/dev/null
  test "$(getent passwd browser | cut -d: -f7)" = /bin/bash
  test "$(sudo stat -c %U:%G /var/lib/browser-platform/profiles/scraping)" = browser:browser-platform
  test "$(sudo stat -c %a /var/lib/browser-platform/profiles/scraping)" = 700
  test "$(sudo stat -c %a /etc/browser-platform/kasmvnc-viewer.env)" = 600
  test "$(sudo stat -c %a /etc/browser-platform/keyring-password)" = 640
  grep -q "interface: 127.0.0.1" /etc/kasmvnc/kasmvnc.yaml
  grep -q "websocket_port: 8443" /etc/kasmvnc/kasmvnc.yaml
  grep -q "allow_client_to_override_kasm_server_settings: false" /etc/kasmvnc/kasmvnc.yaml
  grep -q "\\\"RestoreOnStartup\\\": 1" /etc/opt/chrome/policies/managed/browser-platform.json
  pgrep -u browser -f "/usr/bin/Xvnc :0" >/dev/null
  chrome_pid="$(pgrep -u browser -f "chrome --user-data-dir=/var/lib/browser-platform/profiles/scraping" | head -1)"
  test -n "$chrome_pid"
  sudo cat "/proc/$chrome_pid/cmdline" | tr "\\0" " " | grep -q -- "--hide-crash-restore-bubble"
  sudo cat "/proc/$chrome_pid/cmdline" | tr "\\0" " " | grep -q -- "--restore-last-session"
  pgrep -u browser -f gnome-keyring-daemon >/dev/null
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:8443[[:space:]]"
  ! ss -ltnH | grep -Eq "(0\\.0\\.0\\.0|\\[::\\]):8443[[:space:]]"
  ss -ltnH | grep -Eq "127\\.0\\.0\\.1:9222[[:space:]]"
  ! ss -ltnH | grep -Eq "(0\\.0\\.0\\.0|\\[::\\]):9222[[:space:]]"
  test "$(curl -ksS -o /dev/null -w "%{http_code}" https://127.0.0.1:8443/)" = 401
  sudo bash -c '\''set -euo pipefail; source /etc/browser-platform/kasmvnc-viewer.env; test "$(curl -ksS -u "$KASMVNC_USERNAME:$KASMVNC_PASSWORD" -o /dev/null -w "%{http_code}" https://127.0.0.1:8443/)" = 200'\''
  curl -fsS http://127.0.0.1:9222/json/version | grep -q "Chrome/"
  xenv=(env HOME=/var/lib/browser-platform XAUTHORITY=/var/lib/browser-platform/.Xauthority DISPLAY=:0)
  sudo -u browser "${xenv[@]}" xprop -root >/dev/null
  window_id="$(sudo -u browser "${xenv[@]}" wmctrl -lx | awk '\''tolower($0) ~ /google-chrome/ {print $1; exit}'\'')"
  test -n "$window_id"
  sudo -u browser "${xenv[@]}" xprop -id "$window_id" _NET_WM_STATE | grep -q _NET_WM_STATE_MAXIMIZED_HORZ
  sudo -u browser "${xenv[@]}" xprop -id "$window_id" _NET_WM_STATE | grep -q _NET_WM_STATE_MAXIMIZED_VERT
  test -z "$(systemctl --failed --no-legend --plain)"'

printf '%s\n' 'Browallia Xfce, keyring, Chrome, loopback CDP and KasmVNC checks passed.'
