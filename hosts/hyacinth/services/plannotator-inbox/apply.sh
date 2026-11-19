#!/usr/bin/env bash
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
host="${1:-root@hyacinth}"
[[ "$host" == root@hyacinth ]] || { echo 'Refusing unexpected host' >&2; exit 1; }
# Expected binary: the pinned Gitea release installed by scripts/install-plannotator.sh.
sha="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"])' "$here/../plannotator/release.json")"
[[ "$sha" =~ ^[a-f0-9]{64}$ ]] || { echo 'Invalid pinned Plannotator sha256' >&2; exit 1; }
ssh -o BatchMode=yes "$host" "hostname | grep -qx hyacinth && test \"\$(sha256sum /usr/local/bin/plannotator | cut -d' ' -f1)\" = $sha"
ssh -o BatchMode=yes "$host" 'python3 -c '\''import json,os,pathlib; p=pathlib.Path("/root/.plannotator/config.json"); p.parent.mkdir(mode=0o700,parents=True,exist_ok=True); d=json.loads(p.read_text()) if p.exists() else {}; a=d.get("inboxTailscaleAllow",[]); assert isinstance(a,list); d["inboxTailscaleAllow"]=list(dict.fromkeys(a+["you@example.com"])); tmp=p.with_name("config.json.infra-new"); fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600); f=os.fdopen(fd,"w"); json.dump(d,f,indent=2); f.write("\n"); f.close(); os.replace(tmp,p)'\'''
ssh -o BatchMode=yes "$host" 'install -m 0644 /dev/stdin /etc/systemd/system/plannotator-inbox.service' < "$here/plannotator-inbox.service"
ssh -o BatchMode=yes "$host" 'install -m 0755 /dev/stdin /usr/local/libexec/hyacinth-plannotator-inbox-backup' < "$here/backup.sh"
for unit in plannotator-inbox-backup.service plannotator-inbox-backup.timer; do
  ssh -o BatchMode=yes "$host" "install -m 0644 /dev/stdin /etc/systemd/system/$unit" < "$here/$unit"
done
ssh -o BatchMode=yes "$host" 'systemctl daemon-reload; systemctl enable --now plannotator-inbox-backup.timer'
ssh -o BatchMode=yes "$host" 'systemctl daemon-reload; systemctl enable plannotator-inbox.service; systemctl start plannotator-inbox.service; for i in 1 2 3 4 5 6 7 8 9 10; do if plannotator inbox status; then exit 0; fi; sleep 1; done; systemctl status plannotator-inbox.service --no-pager; exit 1'
