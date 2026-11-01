#!/usr/bin/env bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
tailscale ssh jeremie@browallia 'sudo apt-get install -y caddy >/dev/null && sudo systemctl disable --now caddy'
tailscale ssh jeremie@browallia 'sudo install -d -m 0755 /usr/local/libexec/browser-platform'
tailscale ssh jeremie@browallia 'sudo tee /usr/local/libexec/browser-platform/render-access-config.py >/dev/null' < "$ROOT/render-config.py"
tailscale ssh jeremie@browallia 'sudo tee /etc/systemd/system/browser-access.service >/dev/null' < "$ROOT/browser-access.service"
tailscale ssh jeremie@browallia 'sudo systemctl daemon-reload && sudo systemctl enable --now browser-access.service'
