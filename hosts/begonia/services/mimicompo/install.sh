#!/usr/bin/env bash
set -euo pipefail
[[ $(hostname -s) == begonia && $(id -u) == 0 && $(uname -m) == x86_64 ]]
base=/opt/infra/mimicompo
repo=/srv/mimicompo-dev/mimicompo
unit=/etc/systemd/system/mimicompo.service
# Do not adopt unowned state, replace unknown binaries, or interrupt a live editor.
if [[ -e $unit ]]; then
  cmp -s mimicompo.service "$unit" && cmp -s process-compose.yaml "$base/process-compose.yaml" || { echo 'Runtime drift: review before replacing live service' >&2; exit 1; }
  systemctl is-active --quiet mimicompo && systemctl is-enabled --quiet mimicompo
  echo 'Managed runtime already active; no restart.'; exit
fi
[[ ! -e $base && ! -e /var/lib/mimicompo && ! -e /var/lib/private/mimicompo ]]
[[ -z $(ss -H -ltn '( sport = :5173 or sport = :8090 )') ]]
[[ -z $(git -C "$repo" status --porcelain) && -x $repo/node_modules/.bin/vite && -f $repo/src/routeTree.gen.ts ]]
grep -Fxq 'PB_VERSION="0.39.10"' "$repo/pb/download.sh"
fetch() { curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --max-time 150 "$1" -o "$2"; printf '%s  %s\n' "$3" "$2" | sha256sum -c --status; }
fetch https://github.com/F1bonacc1/process-compose/releases/download/v1.116.0/process-compose_linux_amd64.tar.gz pc.tgz f3550750dd17c3d0d5e378aa6239b87ee8405dd0eeb460a83b8cc03ef48a87fb
fetch https://github.com/pocketbase/pocketbase/releases/download/v0.39.10/pocketbase_0.39.10_linux_amd64.zip pb.zip 67f68c8041dbb6a35fd7af5997ffc5063a7a7b96bf9df810360788f9e9975408
python3 - <<'PY'
import tarfile, zipfile, shutil
with zipfile.ZipFile('pb.zip') as z, z.open('pocketbase') as src, open('pocketbase','xb') as out: shutil.copyfileobj(src,out)
with tarfile.open('pc.tgz') as t:
    m, = [e for e in t if e.isfile() and e.name in ('process-compose','./process-compose')]
    with t.extractfile(m) as src, open('process-compose','xb') as out: shutil.copyfileobj(src,out)
PY
chmod 0755 pocketbase process-compose
./pocketbase --version | grep -F '0.39.10'
./process-compose --no-server --dry-run -f process-compose.yaml >/dev/null
install -d -m 0755 "$base" "$base/checkout" "$repo/node_modules/.vite" "$repo/node_modules/.vite-temp"
install -m 0755 pocketbase process-compose "$base/"
install -m 0644 process-compose.yaml "$base/"
install -m 0644 mimicompo.service "$unit"
systemctl daemon-reload
systemctl enable --now mimicompo.service
