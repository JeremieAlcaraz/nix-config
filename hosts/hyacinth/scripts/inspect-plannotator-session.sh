#!/usr/bin/env bash
# Read-only metadata for a supplied session; never print tokens, document or feedback.
set -euo pipefail
if [[ "$#" != 1 || ! "$1" =~ ^pln_[A-Za-z0-9_-]+$ ]]; then
  echo 'usage: inspect-plannotator-session.sh pln_<session-id>' >&2
  exit 2
fi
# shellcheck disable=SC2029 # The session ID is restricted to a safe alphabet above.
ssh -o BatchMode=yes -o ConnectTimeout=10 crocus "pct exec 113 -- python3 - $1" <<'PY'
import hashlib,json,subprocess,sys,urllib.error,urllib.request
from pathlib import Path
sid=sys.argv[1]
root=Path('/root/.local/state/hermes-runtime/plannotator-sessions')
p=root/(sid+'.json')
report={'session_found':p.exists(),'declared_binary_exists':Path('/usr/local/bin/plannotator').is_file()}
if p.exists():
    data=json.loads(p.read_text())
    report['session_metadata']={key:data.get(key) for key in ('created_at','expires_at','status','target_kind')}
for suffix in ('stdout','stderr'):
    path=root/'logs'/(sid+'.'+suffix+'.log')
    if path.exists():
        text=path.read_text(errors='replace')
        report[suffix]={'bytes':path.stat().st_size,
                        'modified_epoch':path.stat().st_mtime,
                        'signals':{word:word.lower() in text.lower() for word in ('Fetching:','EADDRINUSE','timeout','another Plannotator','Downloading','listening')}}
info=Path('/usr/local/share/plannotator/build-info')
if info.exists():
    report['build']={key:value for line in info.read_text().splitlines() if '=' in line
                     for key,value in [line.split('=',1)] if key in ('version','git_ref','built_at')}
wrapper=Path('/usr/local/bin/hermes-plannotator-annotate')
if wrapper.exists():report['wrapper_sha256']=hashlib.sha256(wrapper.read_bytes()).hexdigest()
try:
    with urllib.request.urlopen('http://127.0.0.1:19432/',timeout=5) as response:
        report['local_http_status']=response.status
        report['headers']={name:response.headers.get(name) for name in ('Content-Security-Policy','Cache-Control')}
except Exception as exc:report['http_error_type']=type(exc).__name__
try:
    request=urllib.request.Request('http://127.0.0.1:19432/',headers={'Host':'host.tailnet.example'})
    with urllib.request.urlopen(request,timeout=5) as response:report['proxy_host_http_status']=response.status
except urllib.error.HTTPError as exc:report['proxy_host_http_status']=exc.code
except Exception as exc:report['proxy_host_error_type']=type(exc).__name__
try:
    result=subprocess.run(['tailscale','debug','prefs'],capture_output=True,text=True,timeout=5,check=True)
    report['service_advertised']='svc:plannotator' in (json.loads(result.stdout).get('AdvertiseServices') or [])
except Exception as exc:report['tailscale_error_type']=type(exc).__name__
print(json.dumps(report))
PY
