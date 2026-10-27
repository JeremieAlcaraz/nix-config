#!/usr/bin/env bash
set -euo pipefail

# Le backend TLS exige son SNI ; vérifier le socket sans modifier la base.
timeout 5 bash -c '</dev/tcp/127.0.0.1/8443'

# Réconcilier uniquement ce service, sans drain ni reset du nœud.
if ! tailscale serve status --json | jq -e '.Services["svc:j12z-surrealist"].TCP["443"].TCPForward == "127.0.0.1:8443"' >/dev/null; then
  tailscale serve --yes --bg --service=svc:j12z-surrealist --tcp=443 tcp://127.0.0.1:8443
fi
if ! tailscale debug prefs | jq -e '(.AdvertiseServices // []) | index("svc:j12z-surrealist") != null' >/dev/null; then
  tailscale serve advertise svc:j12z-surrealist
fi
