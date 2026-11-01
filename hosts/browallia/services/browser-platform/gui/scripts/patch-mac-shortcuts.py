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
PREVIOUS_VERSIONS=('browallia-mac-shortcuts-v2','browallia-mac-shortcuts-v1')
VERSION='browallia-mac-shortcuts-v3'
GATE='if(Xr()&&this._translateShortcuts&&t!=="MetaLeft"&&t!=="MetaRight"&&e.metaKey&&!e.ctrlKey&&!e.altKey)'
SWALLOW='if(Xr()&&this._translateShortcuts&&(t==="MetaLeft"||t==="MetaRight")&&!e.ctrlKey&&!e.altKey){en(e);return}'
OLD='this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!0),this._sendKeyEvent(r,t,!0),en(e);return'
NEW='this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!0),this._sendKeyStroke(r,t),this._sendKeyEvent(O.XK_Control_L,"ControlLeft",!1),en(e);return'
OLD_SCHEDULER='_scheduleRfbKeySend(){if(this._rfbKeyQueue.length===0)return;const e=t=>{if(t-this._lastSendTime>bA){for(;this._rfbKeyQueue.length>0;){const i=this._rfbKeyQueue.shift();j("onkeyevent "+(i.down?"down":"up")+", keysym: "+i.keysym,", code: "+i.code),this.onkeyevent(i.keysym,i.code,i.down)}this._lastSendTime=t}this._rfbKeyQueue.length>0&&requestAnimationFrame(e)};requestAnimationFrame(e)}'
# KasmVNC 1.5.0 rejects a key-down less than 1000/rate_limit ms after
# the previous accepted event (including releases). Draining a whole frame
# drops translated shortcuts. Keep one sender and emit one event per interval.
NEW_SCHEDULER='_scheduleRfbKeySend(){if(this._rfbKeySendScheduled||this._rfbKeyQueue.length===0)return;this._rfbKeySendScheduled=!0;const next=()=>{this._rfbKeyQueue.length>0?requestAnimationFrame(send):this._rfbKeySendScheduled=!1},send=()=>{const now=performance.now();if(now-this._lastSendTime<=bA){requestAnimationFrame(send);return}const item=this._rfbKeyQueue.shift();this._lastSendTime=now;let result;try{result=this.onkeyevent(item.keysym,item.code,item.down)}catch(error){Be("Keyboard delivery failed"),next();return}if(result&&typeof result.then==="function")Promise.resolve(result).catch(()=>Be("Keyboard delivery failed")).then(()=>{this._lastSendTime=performance.now();next()});else next()};requestAnimationFrame(send)}'
OLD_CLIPBOARD='checkLocalClipboard(){this.clipboardUp&&this.clipboardSeamless&&this._resendClipboardNextUserDrivenEvent&&(this._resendClipboardNextUserDrivenEvent=!1,this.clipboardBinary?navigator.clipboard.read().then(e=>{this.clipboardPasteDataFrom(e)},e=>{j("No data in clipboard: "+e)}):navigator.clipboard&&navigator.clipboard.readText&&navigator.clipboard.readText().then((function(e){this.clipboardPasteFrom(e)}).bind(this)).catch(function(){return j("Failed to read system clipboard")}))}'
NEW_CLIPBOARD='checkLocalClipboard(force=!1){if(!this.clipboardUp||!this.clipboardSeamless)return Promise.resolve(!1);if(this._clipboardSyncPromise)return this._clipboardSyncPromise;if(!force&&!this._resendClipboardNextUserDrivenEvent)return Promise.resolve(!0);this._resendClipboardNextUserDrivenEvent=!1;const pending=(async()=>{try{if(this.clipboardBinary)await this.clipboardPasteDataFrom(await navigator.clipboard.read());else this.clipboardPasteFrom(await navigator.clipboard.readText());return!0}catch(error){this._resendClipboardNextUserDrivenEvent=!0;j("Failed to synchronize system clipboard");return!1}})();this._clipboardSyncPromise=pending;pending.then(()=>{this._clipboardSyncPromise===pending&&(this._clipboardSyncPromise=null)});return pending}'
OLD_KEY_HANDLER='_handleKeyEvent(e,t,r){this.sendKey(e,t,r)}'
NEW_KEY_HANDLER='_handleKeyEvent(e,t,r){const mods=this._clipboardShortcutModifiers||(this._clipboardShortcutModifiers={});if(["ControlLeft","ControlRight","ShiftLeft","ShiftRight","AltLeft","AltRight","MetaLeft","MetaRight"].includes(t))mods[t]=r;const paste=r&&t==="KeyV"&&(mods.ControlLeft||mods.ControlRight)&&!mods.ShiftLeft&&!mods.ShiftRight&&!mods.AltLeft&&!mods.AltRight&&!mods.MetaLeft&&!mods.MetaRight;if(paste&&this.clipboardUp&&this.clipboardSeamless)return this.checkLocalClipboard(!0).then(()=>this.sendKey(e,t,r));this.sendKey(e,t,r)}'

def digest(data):return hashlib.sha256(data).hexdigest()

def patch_keyboard(source):
 if source.count(GATE)!=1 or any(source.count(marker)!=1 for marker in (OLD,OLD_SCHEDULER,OLD_CLIPBOARD,OLD_KEY_HANDLER)):
  raise RuntimeError('UNEXPECTED_KEYBOARD_SOURCE')
 return source.replace(GATE,SWALLOW+GATE).replace(OLD,NEW).replace(OLD_SCHEDULER,NEW_SCHEDULER).replace(OLD_CLIPBOARD,NEW_CLIPBOARD).replace(OLD_KEY_HANDLER,NEW_KEY_HANDLER)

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
 source_root=root
 if current!=PINS:
  receipt=backup/'receipt.json'
  if receipt.is_file() and json.loads(receipt.read_text()).get('patched')==current:
   print(json.dumps({'state':'already-applied','version':VERSION}));return
  recognized=False
  for version in PREVIOUS_VERSIONS:
   previous_receipt=backup.parent/version/'receipt.json'
   if previous_receipt.is_file() and json.loads(previous_receipt.read_text()).get('patched')==current:
    recognized=True
    break
  if not recognized:
   raise RuntimeError('UNEXPLAINED_WEB_CLIENT_DRIFT')
  previous=backup.parent/'browallia-mac-shortcuts-v1'
  if {name:digest((previous/name).read_bytes()) for name in PINS}!=PINS:
   raise RuntimeError('PREVIOUS_UPSTREAM_BACKUP_DRIFT')
  source_root=previous
 _,patched=prepare(source_root)
 original={name:(root/name).read_bytes() for name in PINS}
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
