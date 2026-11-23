#!/usr/bin/env python3
"""Installation ciblée du backup Beeper, dry-run par défaut ; timer inactif."""
import argparse
import hashlib
import json
from pathlib import Path
import shlex
import subprocess

HERE = Path(__file__).resolve().parent
# known_previous below lists the two historical backup.py versions deployed before the
# current one (2026-11-17, pre-#901). They are the only contents this setup may replace;
# any other existing file is a conflict. Verified 2026-11-23 on CT 136: all files conform.
TARGET = r'''
import fcntl,hashlib,json,os,pathlib,subprocess,sys
try:
 r=json.load(sys.stdin)
 assert os.geteuid()==0 and os.uname().nodename=='hyacinth'
 allowed={'/usr/local/libexec/hyacinth-beeper-backup','/etc/systemd/system/beeper-server-backup.service','/etc/systemd/system/beeper-server-backup.timer'}
 assert set(r['files'])==allowed
 def observe():
  values=[]
  for name,text in sorted(r['files'].items()):
   p=pathlib.Path(name)
   for ancestor in [p,*p.parents]: assert not ancestor.is_symlink()
   previous=hashlib.sha256(p.read_bytes()).hexdigest() if p.is_file() else None
   known_previous=name=='/usr/local/libexec/hyacinth-beeper-backup' and previous in ('3b7013a6d5f4c1580d0622b1efb03ea06e3660c8ea6924ae1117817b6d4b3626','5118e6bc41094e70084f636b3107927ecaea71ebe7a5459834de735aab2895d3')
   state='conform' if p.is_file() and p.read_text()==text and p.stat().st_mode & 0o777==0o644 else 'configuration-different' if known_previous else 'conflict' if p.exists() else 'absent'
   values.append({'path':name,'state':state,'actual_sha256':previous,'sha256':hashlib.sha256(text.encode()).hexdigest()})
  value={'files':values,'activation':'separate','blocked':any(v['state']=='conflict' for v in values)}
  value['sha256']=hashlib.sha256(json.dumps(value,sort_keys=True).encode()).hexdigest()
  return value
 current=observe()
 if r['phase']=='apply':
  pathlib.Path('/run/lock').mkdir(exist_ok=True)
  with open('/run/lock/hyacinth-beeper-backup.lock','a') as lock:
   fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
   assert observe()==r['expected'] and not current['blocked']
   changed=0
   for v in current['files']:
    if v['state'] in ('absent','configuration-different'):
     p=pathlib.Path(v['path']);p.parent.mkdir(parents=True,exist_ok=True)
     if v['state']=='configuration-different':
      import tempfile
      fd,temporary=tempfile.mkstemp(dir=p.parent);os.fchmod(fd,0o644)
      with os.fdopen(fd,'w') as stream:stream.write(r['files'][v['path']])
      os.replace(temporary,p)
     else:
      fd=os.open(p,os.O_CREAT|os.O_EXCL|os.O_WRONLY,0o644)
      with os.fdopen(fd,'w') as stream:stream.write(r['files'][v['path']])
     changed+=1
   if changed:subprocess.run(['systemctl','daemon-reload'],check=True,stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL)
   assert not observe()['blocked'] and all(v['state']=='conform' for v in observe()['files'])
   current={'state':'changed' if changed else 'unchanged','changed':changed,'timer':'not-activated-by-setup'}
 print(json.dumps(current))
except Exception:
 print('{"state":"refused","code":"backup-setup-unconfirmed"}');sys.exit(2)
'''


def invoke(phase, expected=None):
    files = {'/usr/local/libexec/hyacinth-beeper-backup': (HERE / 'backup.py').read_text(),
             **{'/etc/systemd/system/' + name: (HERE / name).read_text() for name in ('beeper-server-backup.service', 'beeper-server-backup.timer')}}
    result = subprocess.run(['ssh', '-o', 'BatchMode=yes', '-o', 'ConnectTimeout=10', '-o', 'StrictHostKeyChecking=yes', '-o', 'ForwardAgent=no', 'root@hyacinth', 'python3 -c ' + shlex.quote(TARGET)],
                            input=json.dumps({'phase': phase, 'files': files, 'expected': expected}), capture_output=True, text=True, timeout=30)
    return json.loads(result.stdout)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--apply', action='store_true')
    parser.add_argument('--plan-file', type=Path)
    parser.add_argument('--plan-sha256')
    args = parser.parse_args()
    try:
        if args.apply:
            assert args.plan_file
            plan = json.loads(args.plan_file.read_text())
            assert plan['sha256'] == args.plan_sha256
            value = invoke('apply', plan)
        else:
            value = invoke('plan')
        print(json.dumps(value, indent=2))
        return 2 if value.get('blocked') or value.get('state') == 'refused' else 0
    except Exception:
        print('{"state":"refused","code":"backup-setup-control-failed"}')
        return 2


if __name__ == '__main__':
    raise SystemExit(main())
