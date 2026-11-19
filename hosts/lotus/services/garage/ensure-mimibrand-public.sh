#!/usr/bin/env bash
set -euo pipefail

mode=${1:-dry-run}
case "$mode" in dry-run|apply|check) ;; *) echo 'Usage: ensure-mimibrand-public.sh [dry-run|apply|check]' >&2; exit 2 ;; esac

if [[ "$mode" == dry-run ]]; then
  printf '%s\n' 'Lotus: dedicated mimibrand-public bucket, website enabled, read/write for existing brand-app only (no ownership grant). No objects copied.'
  exit 0
fi

ssh -o BatchMode=yes -o ConnectTimeout=10 root@lotus "bash -s -- $mode" <<'REMOTE'
set -euo pipefail
mode=$1
bucket=mimibrand-public
key=brand-app
garage() { podman exec garage /garage "$@" 2>/dev/null; }
garage key info "$key" >/dev/null
buckets=$(garage bucket list)
if ! awk -v b="$bucket" 'NR>1 && $3==b {found=1} END{exit !found}' <<<"$buckets"; then
  [[ "$mode" == apply ]] || { echo 'Dedicated bucket not found.' >&2; exit 1; }
  garage bucket create "$bucket" >/dev/null
fi
info=$(garage bucket info "$bucket")
if ! awk -v b="$bucket" '/^Global alias:/ {aliases++; if ($NF==b && NF==3) matchName++} /^Global aliases:/ {extra++} END {exit !(aliases==1 && matchName==1 && !extra)}' <<<"$info"; then
  echo 'Unexpected bucket aliases; refusing to change the bucket.' >&2
  exit 1
fi
if ! awk '/^Permissions/{p=1;next} p && NF && !($1=="RW" && $3=="brand-app" && NF==3) {exit 1}' <<<"$info"; then
  echo 'Unexpected existing bucket grant; refusing to change it.' >&2
  exit 1
fi
if [[ "$mode" == apply ]]; then
  garage bucket allow --read --write "$bucket" --key "$key" >/dev/null
  garage bucket website --allow "$bucket" >/dev/null
fi
info=$(garage bucket info "$bucket")
awk '/^Website access:/ && $NF=="true" {website=1} /^Permissions/{p=1;next} p && NF {if ($1=="RW" && $3=="brand-app" && NF==3) matches++; else bad=1} END {exit !(website && matches==1 && !bad)}' <<<"$info"
code=$(curl -sS -o /dev/null -w '%{http_code}' --max-time 10 -H "Host: $host.tailnet.example" http://127.0.0.1:3902/images/does-not-exist.png)
[[ "$code" == 404 ]]
echo 'Dedicated Garage website bucket and brand-app RW grant verified.'
REMOTE
