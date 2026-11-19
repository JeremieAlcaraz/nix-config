#!/usr/bin/env bash
# Plannotator Inbox on Hyacinth: config allow-list, unit, backup script and timer.
# Default target: CT113 named hyacinth (Proxmox node crocus, via pct exec).
# HYACINTH_CTID=<other> targets the recreation rehearsal CT (infra#901), which must be
# named hyacinth-rehearsal; there the backup timer is never enabled (it would write
# Restic snapshots as host "hyacinth") and HYACINTH_START=0 leaves the inbox stopped.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
CTID="${HYACINTH_CTID:-113}"
PROXMOX_NODE="${HYACINTH_PROXMOX_NODE:-crocus}"
[[ "$CTID" =~ ^[0-9]+$ ]] || { echo 'invalid HYACINTH_CTID' >&2; exit 2; }
[[ -z "${1:-}" || "$1" == root@hyacinth ]] || { echo 'Refusing unexpected host' >&2; exit 1; }
name=hyacinth; [[ "$CTID" == 113 ]] || name=hyacinth-rehearsal
# shellcheck disable=SC2029 # Validated values are intentionally expanded before remote pct execution.
ct() { ssh -o BatchMode=yes -o ConnectTimeout=10 "$PROXMOX_NODE" "pct exec ${CTID} -- bash -c $(printf '%q' "$1")"; }
# /dev/stdin is not readable by install(1) through pct exec (unprivileged CT): stage via cat.
put() { ct "set -e; t=\$(mktemp); cat >\"\$t\"; install -D -m $1 \"\$t\" $2; rm -f \"\$t\""; }
# Expected binary: the pinned Gitea release installed by scripts/install-plannotator.sh.
sha="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["sha256"])' "$here/release.json")"
[[ "$sha" =~ ^[a-f0-9]{64}$ ]] || { echo 'Invalid pinned Plannotator sha256' >&2; exit 1; }
ct "hostname | grep -qx $name && test \"\$(sha256sum /usr/local/bin/plannotator | cut -d' ' -f1)\" = $sha"
ct 'python3 -c '\''import json,os,pathlib; p=pathlib.Path("/root/.plannotator/config.json"); p.parent.mkdir(mode=0o700,parents=True,exist_ok=True); d=json.loads(p.read_text()) if p.exists() else {}; a=d.get("inboxTailscaleAllow",[]); assert isinstance(a,list); d["inboxTailscaleAllow"]=list(dict.fromkeys(a+["you@example.com"])); tmp=p.with_name("config.json.infra-new"); fd=os.open(tmp,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600); f=os.fdopen(fd,"w"); json.dump(d,f,indent=2); f.write("\n"); f.close(); os.replace(tmp,p)'\'''
put 0644 /etc/systemd/system/plannotator-inbox.service < "$here/plannotator-inbox.service"
put 0755 /usr/local/libexec/hyacinth-plannotator-inbox-backup < "$here/backup.sh"
for unit in plannotator-inbox-backup.service plannotator-inbox-backup.timer; do
  put 0644 "/etc/systemd/system/$unit" < "$here/$unit"
done
ct 'systemctl daemon-reload'
if [[ "$name" == hyacinth ]]; then
  ct 'systemctl enable --now plannotator-inbox-backup.timer'
else
  echo "rehearsal CT ${CTID}: plannotator-inbox-backup.timer left disabled until cutover"
fi
if [[ "${HYACINTH_START:-1}" == 0 ]]; then
  echo "HYACINTH_START=0: plannotator-inbox.service installed, neither enabled nor started"
  exit 0
fi
ct 'systemctl enable plannotator-inbox.service; systemctl start plannotator-inbox.service; for i in 1 2 3 4 5 6 7 8 9 10; do if plannotator inbox status; then exit 0; fi; sleep 1; done; systemctl status plannotator-inbox.service --no-pager; exit 1'
