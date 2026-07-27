#!/usr/bin/env bash
set -euo pipefail

systemctl is-active garage.service garage-thumbnail-worker.service >/dev/null
curl -s -o /dev/null -w 's3=%{http_code}\n' --max-time 5 http://127.0.0.1:3900/ | grep -Eq 's3=(403|400|200)'
curl -s -o /dev/null -w 'admin=%{http_code}\n' --max-time 5 http://127.0.0.1:3903/ | grep -Eq 'admin=(400|403|200)'
podman exec garage /garage bucket list | grep -E 'memos|twenty|inspiration|imagia|brand|j12z-assets|tts-models' >/dev/null
podman exec garage /garage key list | grep -E 'tts-models-app' >/dev/null
curl -fsS --max-time 10 -H 'Host: host.tailnet.example' http://127.0.0.1:3902/_thumbs/demo-assets/assets/cat-banner.png.webp >/dev/null
printf 'garage and thumbnail worker check OK\n'
