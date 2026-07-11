#!/usr/bin/env bash
set -euo pipefail

systemctl is-active garage.service >/dev/null
curl -s -o /dev/null -w 's3=%{http_code}\n' --max-time 5 http://127.0.0.1:3900/ | grep -Eq 's3=(403|400|200)'
curl -s -o /dev/null -w 'admin=%{http_code}\n' --max-time 5 http://127.0.0.1:3903/ | grep -Eq 'admin=(400|403|200)'
podman exec garage /garage bucket list | grep -E 'memos|twenty|inspiration|imagia|brand|j12z-assets|tts-models' >/dev/null
podman exec garage /garage key list | grep -E 'tts-models-app' >/dev/null
printf 'garage check OK\n'
