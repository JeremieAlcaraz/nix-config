#!/usr/bin/env bash
set -euo pipefail

[[ "$(hostname)" == petunia ]]
[[ "$(stat -c '%U:%G:%a' /var/lib/mimimacro/destinations/mimihome.json)" == mimimacro:mimimacro:600 ]]
find /var/lib/mimimacro/runs -type f -name '*.json' -print -quit | grep -q .
token=$(cat /etc/mimimacro/api-token)
base=http://127.0.0.1:7331
host=host.tailnet.example
curl -fsS --max-time 5 -H "Host: $host" -H "Authorization: Bearer $token" "$base/v1/destinations" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); m=next(x for x in d["destinations"] if x["id"]=="mimihome"); ok=m["connected"] is True and m["configured"] is True; print("destination continuity:", {k:m.get(k) for k in ("id","configured","connected","expiresAt")}, file=sys.stderr) if not ok else None; raise SystemExit(0 if ok else 1)'

payload=$(mktemp)
trap 'rm -f "$payload"' EXIT
python3 - "$payload" <<'PY'
import json, sys
from pathlib import Path
recipe=json.loads(Path('/var/lib/mimimacro/recipes/seloger-basic.json').read_text())
payload={
  'recipe': recipe,
  'url': 'https://www.seloger.com/annonce/location/occitanie/herault-34/montpellier-34000/26LGBM5DPFRD',
  'data': {
    'title': 'Studio à louer',
    'price': 406,
    'location': 'Montpellier 34080',
    'phone': '09 74 99 37 69 · 09 78 46 42 00',
  },
  'raw': {
    'title': 'Studio à louer',
    'price': '406 €',
    'location': 'Montpellier 34080',
    'phone': '09 74 99 37 69 · 09 78 46 42 00',
  },
  'trace': [],
  'durationMs': 1,
  'consumers': [],
  'destinations': ['mimihome'],
}
Path(sys.argv[1]).write_text(json.dumps(payload))
PY
curl -fsS --max-time 15 -X POST -H "Host: $host" -H "Authorization: Bearer $token" -H 'Content-Type: application/json' --data-binary "@$payload" "$base/v1/captures" \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); m=d.get("destinations",{}).get("mimihome",{}); ok=d.get("status")=="ok" and d.get("source")=="active_tab" and m.get("status")=="ok" and m.get("replayed") is True and m.get("importStatus")=="accepted"; print("replay continuity:", {"captureStatus":d.get("status"),"source":d.get("source"),**{k:m.get(k) for k in ("status","replayed","importStatus","code","error")}}, file=sys.stderr) if not ok else None; raise SystemExit(0 if ok else 1)'
printf '%s\n' 'MimiMacro continuity check passed: restored credential, history and accepted MimiHome replay are intact on Petunia.'
