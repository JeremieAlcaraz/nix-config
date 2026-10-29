#!/usr/bin/env python3
"""Pinned KasmVNC 1.5.0 Mac shortcut fix. Dry-run unless --apply; no service restart."""
import argparse
import hashlib
import json
import os
import socket
from pathlib import Path

ASSET='assets/ui-BOjwDkC7.js'
SOURCE_SHA='351b7a0b3b05261b8bff17419e28a8216f691e2eee1e6800842f4773a143c727'
PINS={
 'index.html':'e83beef3521001888e20a47a261165f9507acc1e5588f3ba2b384ac3d7a68844',
 'vnc.html':'e83beef3521001888e20a47a261165f9507acc1e5588f3ba2b384ac3d7a68844',
 'screen.html':'ebc7ba966637aad272693edfc1a9543f9eb25417cadf4d30a62ab190a036d0d7',
 'screen.bundle.js':'9e336607de8535c3eccc689661b20d345e1471e5bf2178bc3f66e1bb3ff7cdd7',
 ASSET:SOURCE_SHA,
}
VERSION='browallia-mac-shortcuts-v1'
GATE='if(Xr()&&this._translateShortcuts&&t!=="MetaLeft"&&t!=="MetaRight"&&e.metaKey&&!e.ctrlKey&&!e.altKey)'
SWALLOW='if(Xr()&&this._translateShortcuts&&(t==="MetaLeft"||t==="MetaRight")&&!e.ctrlKey&&!e.altKey){en(e);return}'
OLD='this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!0),this._sendKeyEvent(r,t,!0),en(e);return'
NEW='this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!0),this._sendKeyStroke(r,t),this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!1),en(e);return'

def digest(data):return hashlib.sha256(data).hexdigest()

def patch_keyboard(source):
 if source.count(GATE)!=1 or source.count(OLD)!=1:
  raise RuntimeError('UNEXPECTED_KEYBOARD_SOURCE')
 return source.replace(GATE,SWALLOW+GATE).replace(OLD,NEW)

def prepare(root):
 original={name:(root/name).read_bytes() for name in PINS}
 patched=dict(original)
 patched[ASSET]=patch_keyboard(original[ASSET].decode()).encode()
 for name in PINS:
  if name==ASSET:continue
  marker='./'+ASSET
  source=original[name].decode()
  if marker not in source:raise RuntimeError('MISSING_CLIENT_ASSET_REFERENCE')
  patched[name]=source.replace(marker,marker+'?'+VERSION).encode()
 return original,patched

def main():
 parser=argparse.ArgumentParser(description=__doc__)
 parser.add_argument('--apply',action='store_true')
 args=parser.parse_args()
 if socket.gethostname()!='browallia':raise RuntimeError('WRONG_HOST')
 root=Path('/usr/share/kasmvnc/www')
 backup=Path('/var/lib/browser-platform-recovery')/VERSION
 current={name:digest((root/name).read_bytes()) for name in PINS}
 if current!=PINS:
  receipt=backup/'receipt.json'
  if receipt.is_file() and json.loads(receipt.read_text()).get('patched')==current:
   print(json.dumps({'state':'already-applied','version':VERSION}));return
  raise RuntimeError('UNEXPLAINED_WEB_CLIENT_DRIFT')
 original,patched=prepare(root)
 report={'version':VERSION,'original':current,'patched':{k:digest(v) for k,v in patched.items()},'service_restart':False}
 if not args.apply:
  print(json.dumps({'state':'dry-run',**report},indent=2));return
 if os.geteuid()!=0:raise RuntimeError('ROOT_REQUIRED')
 # Keep a complete recovery copy before replacing any asset. Never replay a partial apply.
 backup.mkdir(mode=0o700,exist_ok=False)
 for name,data in original.items():
  target=backup/name
  target.parent.mkdir(mode=0o700,parents=True,exist_ok=True)
  with target.open('xb') as handle:handle.write(data)
  target.chmod(0o600)
 (backup/'plan.json').write_text(json.dumps(report,indent=2))
 if any((root/name).read_bytes()!=data for name,data in original.items()):
  raise RuntimeError('CONCURRENT_CLIENT_CHANGE')
 for name,data in patched.items():
  target=root/name
  temp=target.with_name(target.name+'.'+VERSION+'.tmp')
  with temp.open('xb') as handle:handle.write(data)
  temp.chmod(0o644)
  os.replace(temp,target)
 if any(digest((root/name).read_bytes())!=report['patched'][name] for name in PINS):
  raise RuntimeError('CLIENT_VERIFICATION_FAILED')
 (backup/'receipt.json').write_text(json.dumps(report,indent=2))
 print(json.dumps({'state':'applied',**report},indent=2))

if __name__=='__main__':main()
