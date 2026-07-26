#!/usr/bin/env bash
set -euo pipefail
[[ "${1:-}" == run ]] || { echo "Usage: camellia.sh run" >&2; exit 2; }
: "${CERTIFICATION_PLAN:?}" "${CERTIFICATION_LEDGER:?}" "${CERTIFICATION_OBSERVED:?}"
SSH_BIN="${SSH_BIN:-ssh}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
TS_DEVICE_FIND="${TS_DEVICE_FIND:-$ROOT/scripts/tailscale/ts-device-find.py}"
TS_DEVICE_DELETE="${TS_DEVICE_DELETE:-$ROOT/scripts/tailscale/ts-device-delete.py}"
CADDYFILE="$ROOT/hosts/camellia/services/j12z-admin/Caddyfile.certification"
ALERT_DIR="$ROOT/hosts/camellia/services/j12z-admin"
SECRETS_FILE="$ROOT/hosts/camellia/secrets/camellia.yaml"
SOURCE_NODE="$(jq -r .adapter.source_node "$CERTIFICATION_PLAN")"; SOURCE_CTID="$(jq -r .adapter.source_vmid "$CERTIFICATION_PLAN")"
TEMP_CTID="$(jq -r .adapter.temporary_object_id "$CERTIFICATION_PLAN")"; TEMP_NAME="$(jq -r .adapter.temporary_name "$CERTIFICATION_PLAN")"; STORAGE="$(jq -r .adapter.storage "$CERTIFICATION_PLAN")"
PRODUCTION_NODE="$(jq -r .adapter.production_node "$CERTIFICATION_PLAN")"; PRODUCTION_CTID="$(jq -r .adapter.production_ctid "$CERTIFICATION_PLAN")"
HOST="$(jq -r .host "$CERTIFICATION_PLAN")"; PLAN_HASH="$(jq -r .plan_hash "$CERTIFICATION_PLAN")"; STATE_DIR="$(dirname "$CERTIFICATION_LEDGER")"
EVIDENCE_DIR="$STATE_DIR/evidence/$HOST-$PLAN_HASH"; WORK_DIR="$STATE_DIR/work/$HOST-$PLAN_HASH"; CROCUS_PREFIX="/tmp/camellia-cert-$PLAN_HASH"
[[ "$HOST" == camellia && "$SOURCE_NODE" == crocus && "$SOURCE_CTID" == 106 && "$TEMP_CTID" == 9114 && "$TEMP_NAME" == camellia-cert && "$PRODUCTION_CTID" == 114 ]] || exit 1
[[ -f "$CADDYFILE" && -f "$SECRETS_FILE" ]] || exit 1
umask 077; mkdir -p "$EVIDENCE_DIR"
OWNS_TEMP=false; OWNS_DEVICE=false; OWNS_WORK=false; DEVICE_ID=""
remote(){ "$SSH_BIN" -o BatchMode=yes "root@$1" "$2"; }
atomic(){ local t; t="$(mktemp "$STATE_DIR/.ledger.XXXXXX")"; jq "$1" "$CERTIFICATION_LEDGER" >"$t"; chmod 600 "$t"; mv "$t" "$CERTIFICATION_LEDGER"; }
resources(){ remote "$SOURCE_NODE" "pvesh get /cluster/resources --type vm --output-format=json"; }
storage(){ remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/storage/$STORAGE/content --content rootdir --output-format=json"; }
exists(){ resources|jq -e --arg id "lxc/$TEMP_CTID" 'any(.[];.id==$id)' >/dev/null; }
status(){ remote "$SOURCE_NODE" "pct status '$TEMP_CTID'"|awk -F': ' '/^status:/{print $2}'; }
volume(){ storage|jq -e --arg f "subvol-$TEMP_CTID-" 'any(.[];(.volid//"")|contains($f))' >/dev/null; }
observe(){
 local r d t; r="$(mktemp)"; d="$(mktemp)"; resources >"$r"||echo '[]'>"$r"; python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$d" 2>/dev/null||true; t="$(mktemp "$STATE_DIR/.obs.XXXXXX")"
 jq -n --arg host "$HOST" --arg id "lxc/$TEMP_CTID" --arg work "$WORK_DIR" --slurpfile c "$r" --rawfile dev "$d" --argjson w "$([[ -e "$WORK_DIR" ]]&&echo true||echo false)" '($dev|if length>0 then try fromjson catch null else null end) as $d|{host:$host,resources:{proxmox_objects:[($c[0][]?|select(.id==$id)|{id:.id,name:(.name//"")})],volumes:[],snapshots:[],tailscale_auth_keys:[],tailscale_routes:[],tailscale_devices:(if $d then [{id:$d.id,name:$d.hostname}]else[]end),restore_paths:[],databases:[],buckets:[],temporary_users:[],secret_files:[],local_artifacts:(if $w then[{path:$work}]else[]end)}}' >"$t"
 chmod 600 "$t"; mv "$t" "$CERTIFICATION_OBSERVED"; rm -f "$r" "$d"
}
cleanup(){
 if [[ "$OWNS_TEMP" == true ]]&&exists;then remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'systemctl disable --now camellia-cert-upstream.service >/dev/null 2>&1||true; systemctl stop caddy >/dev/null 2>&1||true; rm -rf /srv/j12z-admin-cert /etc/caddy/Caddyfile /etc/systemd/system/camellia-cert-upstream.service /usr/local/bin/camellia-cert-upstream.py'" >/dev/null 2>&1||true; [[ "$(status||true)" == running ]]&&remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null 2>&1||true; for _ in $(seq 1 12);do [[ "$(status||true)" != running ]]&&break;sleep 5;done; [[ "$(status||true)" == running ]]&&remote "$SOURCE_NODE" "pct stop '$TEMP_CTID'" >/dev/null; remote "$SOURCE_NODE" "pct destroy '$TEMP_CTID' --purge 1 --destroy-unreferenced-disks 1" >/dev/null;fi
 if [[ "$OWNS_DEVICE" == true ]];then python3 "$TS_DEVICE_DELETE" --device-id "$DEVICE_ID" --expect-hostname "$TEMP_NAME" --apply >"$EVIDENCE_DIR/device-delete.log" 2>&1||{ observe;return 1;};fi
 remote "$SOURCE_NODE" "rm -f '$CROCUS_PREFIX'-*" >/dev/null 2>&1||true; [[ "$OWNS_WORK" == true ]]&&rm -rf "$WORK_DIR"||true; observe; jq -e '.resources.proxmox_objects==[] and .resources.tailscale_devices==[] and .resources.local_artifacts==[]' "$CERTIFICATION_OBSERVED" >/dev/null; volume&&return 1;return 0
}
finish(){ local rc=$? cr=0;trap - EXIT;cleanup||cr=$?;if ((rc==0&&cr!=0));then rc=$cr;fi;exit "$rc";};trap finish EXIT

# Structural-only secret proof: names and SOPS metadata, never values.
yq -e '.camellia.cloudflare_env and .camellia.cert_alert_env and .sops' "$SECRETS_FILE" >/dev/null
source_cfg="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")"; [[ "$(remote "$SOURCE_NODE" "pct status '$SOURCE_CTID'"|awk '{print $2}')" == stopped ]]||exit 1
exists&&exit 1;volume&&exit 1; p="$(mktemp)";python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME" --allow-zero >"$p";[[ ! -s "$p" ]]||exit 1;rm -f "$p"
prod_cfg="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json"|jq 'del(.digest)')";prod_status="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'"|awk '{print $2}')";prod_runtime="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- systemctl show caddy -p MainPID -p ActiveState -p SubState --no-pager")"
mkdir -p "$WORK_DIR";OWNS_WORK=true
cat >"$WORK_DIR/upstream.py" <<'PY'
from http.server import BaseHTTPRequestHandler,HTTPServer
class H(BaseHTTPRequestHandler):
 def do_GET(self):
  code=200 if self.path=="/api/health" else 401 if self.path=="/api/me/wallet" else 404
  self.send_response(code);self.send_header("Content-Type","application/json");self.end_headers();self.wfile.write((b'{"ok":true}' if code==200 else b'{"error":"unauthorized"}'))
 def log_message(self,*args):pass
HTTPServer(("127.0.0.1",13000),H).serve_forever()
PY
cat >"$WORK_DIR/upstream.service" <<'EOF'
[Unit]
Description=Camellia certification upstream
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/camellia-cert-upstream.py
Restart=always
[Install]
WantedBy=multi-user.target
EOF
atomic ".baseline={source_ctid:$SOURCE_CTID,temporary_ctid:$TEMP_CTID,production_ctid:$PRODUCTION_CTID} | .phases.preflight=\"PASS\" | .phases.synthetic_secrets=\"PASS\" | .owned_resources.proxmox_objects+=[{id:\"lxc/$TEMP_CTID\",name:\"$TEMP_NAME\"}] | .owned_resources.local_artifacts+=[{path:\"$WORK_DIR\"}]"
remote "$SOURCE_NODE" "pct clone '$SOURCE_CTID' '$TEMP_CTID' --hostname '$TEMP_NAME' --full 1 --storage '$STORAGE'" >/dev/null;OWNS_TEMP=true;remote "$SOURCE_NODE" "pct set '$TEMP_CTID' --cores 1 --memory 1024 --swap 2048 --onboot 0 --protection 0 --tags 'admin;camellia-cert;crocus;ct'" >/dev/null;remote "$SOURCE_NODE" "pct start '$TEMP_CTID'" >/dev/null;atomic '.phases.clone="PASS"|.phases.start="PASS"'
for _ in $(seq 1 24);do remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- true" >/dev/null 2>&1&&break;sleep 5;done
ip="";for _ in $(seq 1 48);do ip="$(remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'tailscale ip -4 2>/dev/null|tail -1'"||true)";[[ -n "$ip" ]]&&break;sleep 5;done;[[ -n "$ip" ]]||exit 1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test \"\$(hostname)\" = camellia-cert;tailscale status --json'" >"$EVIDENCE_DIR/tailscale.json";d="$(python3 "$TS_DEVICE_FIND" --hostname "$TEMP_NAME")";DEVICE_ID="$(jq -r .id<<<"$d")";OWNS_DEVICE=true;atomic ".owned_resources.tailscale_devices+=[{id:\"$DEVICE_ID\",name:\"$TEMP_NAME\"}]|.phases.boot=\"PASS\"|.phases.tailscale_join=\"PASS\""
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'export DEBIAN_FRONTEND=noninteractive;apt-get update&&apt-get install -y --no-install-recommends caddy python3 curl'" >"$EVIDENCE_DIR/bootstrap.log" 2>&1
printf '<!doctype html><h1>camellia certification</h1>' >"$WORK_DIR/index.html";printf 'asset' >"$WORK_DIR/asset.txt"
for pair in "$CADDYFILE:/etc/caddy/Caddyfile:0644" "$WORK_DIR/upstream.py:/usr/local/bin/camellia-cert-upstream.py:0755" "$WORK_DIR/upstream.service:/etc/systemd/system/camellia-cert-upstream.service:0644" "$WORK_DIR/index.html:/srv/j12z-admin-cert/releases/bootstrap/index.html:0644" "$WORK_DIR/asset.txt:/srv/j12z-admin-cert/releases/bootstrap/assets/asset.txt:0644";do src="${pair%%:*}";rest="${pair#*:}";dst="${rest%:*}";mode="${rest##*:}";stage="$CROCUS_PREFIX-$(basename "$src")";scp -q "$src" "root@$SOURCE_NODE:$stage";remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- mkdir -p \"\$(dirname '$dst')\";pct push '$TEMP_CTID' '$stage' '$dst' --perms '$mode';rm -f '$stage'";done
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'ln -sfn /srv/j12z-admin-cert/releases/bootstrap /srv/j12z-admin-cert/current;systemctl daemon-reload;systemctl enable --now camellia-cert-upstream.service;caddy validate --config /etc/caddy/Caddyfile;systemctl restart caddy;for i in \$(seq 1 30);do curl -fsS http://127.0.0.1:18080/&&exit 0;sleep 1;done;exit 1'" >"$EVIDENCE_DIR/start.log" 2>&1
remote "$SOURCE_NODE" "pct exec '$TEMP_CTID' -- sh -lc 'test \"\$(curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:18080/)\" = 200;test \"\$(curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:18080/api/health)\" = 200;test \"\$(curl -sS -o /dev/null -w %{http_code} http://127.0.0.1:18080/api/me/wallet)\" = 401;curl -fsSI http://127.0.0.1:18080/|grep -qi x-robots-tag;curl -fsS http://127.0.0.1:18080/assets/asset.txt|grep -q asset'" >"$EVIDENCE_DIR/health.log" 2>&1;atomic '.phases.runtime_apply="PASS"|.phases.health="PASS"'
prod_after="$(remote "$PRODUCTION_NODE" "pvesh get /nodes/$PRODUCTION_NODE/lxc/$PRODUCTION_CTID/config --output-format=json"|jq 'del(.digest)')";prod_status_after="$(remote "$PRODUCTION_NODE" "pct status '$PRODUCTION_CTID'"|awk '{print $2}')";prod_runtime_after="$(remote "$PRODUCTION_NODE" "pct exec '$PRODUCTION_CTID' -- systemctl show caddy -p MainPID -p ActiveState -p SubState --no-pager")";[[ "$prod_cfg" == "$prod_after"&&"$prod_status" == "$prod_status_after"&&"$prod_runtime" == "$prod_runtime_after" ]]||exit 1
source_after="$(remote "$SOURCE_NODE" "pvesh get /nodes/$SOURCE_NODE/lxc/$SOURCE_CTID/config --output-format=json")";[[ "$source_cfg" == "$source_after" ]]||exit 1;atomic '.phases.production_immutable="PASS"|.phases.source_immutable="PASS"'
remote "$SOURCE_NODE" "pct shutdown '$TEMP_CTID' --timeout 60" >/dev/null;for _ in $(seq 1 12);do [[ "$(status||true)" == stopped ]]&&break;sleep 5;done;[[ "$(status||true)" == stopped ]]||exit 1;atomic '.phases.shutdown="PASS"';echo 'Camellia full-clone synthetic Caddy checks passed; cleanup will now run'
