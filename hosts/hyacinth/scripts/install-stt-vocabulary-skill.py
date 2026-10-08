#!/usr/bin/env python3
"""#851: ship exactly three published skill files; never reset the live checkout."""
from __future__ import annotations
import argparse
import base64
import ctypes
import errno
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile

NAME='stt-vocabulary-maintenance'
PREFIX='harness/hermes-runtime/skills/productivity/'+NAME
FILES=('SKILL.md','scripts/vocabulary-maintenance.py','references/workflow.md')
LIMIT=256*1024

class SafetyError(ValueError): pass

def sha(raw):return hashlib.sha256(raw).hexdigest()
def encoded(value):return json.dumps(value,sort_keys=True,separators=(',',':')).encode()

def regular(path):
    if path.is_symlink() or not path.is_file():raise SafetyError('regular_file_required')

def git(agents,*args):
    result=subprocess.run(['git','--no-optional-locks','-c','core.fsmonitor=false','-c','core.untrackedCache=false',
                           '-C',str(agents),*args],capture_output=True,env={'PATH':'/usr/bin:/bin','HOME':'/nonexistent'},
                          stdin=subprocess.DEVNULL,timeout=10)
    if result.returncode:raise SafetyError('git_inspection_failed')
    return result.stdout

def bundle(agents,destination):
    """HEAD-owned published-source payload. Push remains an explicit operator action."""
    commit=git(agents,'rev-parse','HEAD').decode().strip()
    files={}
    for name in FILES:
        path=agents/PREFIX/name;regular(path)
        content=path.read_bytes()
        if git(agents,'show',f'HEAD:{PREFIX}/{name}')!=content:raise SafetyError('skill_not_committed_at_head')
        files[name]=base64.b64encode(content).decode()
    payload={'format':1,'source_commit':commit,'files':files}
    payload['id']=sha(encoded(payload));raw=encoded(payload)+b'\n'
    if len(raw)>LIMIT:raise SafetyError('bundle_oversized')
    unpack(raw)
    if destination.exists():
        regular(destination)
        if destination.read_bytes()!=raw:raise SafetyError('destination_exists_different')
    else:
        fd=os.open(destination,os.O_WRONLY|os.O_CREAT|os.O_EXCL,0o600)
        with os.fdopen(fd,'wb') as stream:stream.write(raw);stream.flush();os.fsync(stream.fileno())
    return {'bundle_id':payload['id'],'source_commit':commit,'bytes':len(raw),'skill_files':len(FILES)}

def unpack(raw):
    if len(raw)>LIMIT:raise SafetyError('bundle_oversized')
    payload=json.loads(raw)
    if (not isinstance(payload,dict) or set(payload)!={'format','source_commit','files','id'}
            or payload['format']!=1 or not isinstance(payload['files'],dict) or set(payload['files'])!=set(FILES)
            or not isinstance(payload['source_commit'],str) or not re.fullmatch(r'[a-f0-9]{40}',payload['source_commit'])
            or payload['id']!=sha(encoded({k:v for k,v in payload.items() if k!='id'}))):
        raise SafetyError('bundle_manifest_invalid')
    files={name:base64.b64decode(value,validate=True) for name,value in payload['files'].items()}
    if not files['SKILL.md'].startswith(('---\nname: '+NAME+'\n').encode()):raise SafetyError('skill_metadata_invalid')
    return payload,files

def tree_hash(directory):
    if not directory.exists():
        if directory.is_symlink():raise SafetyError('destination_symlink')
        return None
    if directory.is_symlink() or not directory.is_dir():raise SafetyError('destination_not_owned_directory')
    contents={}
    for path in directory.rglob('*'):
        if path.is_symlink():raise SafetyError('destination_contains_symlink')
        relative=str(path.relative_to(directory))
        if path.is_dir() and relative not in ('scripts','references'):raise SafetyError('existing_skill_differs_no_overwrite')
        if path.is_file():
            if relative not in FILES:raise SafetyError('existing_skill_differs_no_overwrite')
            contents[relative]=sha(path.read_bytes())
    return sha(encoded(contents))

def check(runtime,agents,raw):
    payload,files=unpack(raw)
    if runtime.is_symlink() or not runtime.is_dir():raise SafetyError('runtime_must_be_regular_directory')
    runtime=runtime.resolve();agents=agents.resolve()
    skills=runtime/'skills';expected=agents/'harness/hermes-runtime/skills'
    if not skills.is_symlink() or skills.resolve(strict=True)!=expected:raise SafetyError('real_agents_skill_checkout_required')
    category=expected/'productivity'
    if category.is_symlink() or not category.is_dir():raise SafetyError('category_must_exist_without_symlink')
    if category.stat().st_dev!=agents.stat().st_dev:raise SafetyError('skill_checkout_cross_device_staging_unsupported')
    if git(agents,'rev-parse','--show-toplevel').decode().strip()!=str(agents):raise SafetyError('wrong_git_checkout')
    head=git(agents,'rev-parse','HEAD').decode().strip();branch=git(agents,'symbolic-ref','--short','HEAD').decode().strip()
    dirty=git(agents,'status','--porcelain=v1','--untracked-files=no')
    config=runtime/'config.yaml';regular(config)
    dictionary=runtime/'vocabulary/dictionary.yaml'
    if dictionary.exists():regular(dictionary)
    destination=category/NAME
    current=tree_hash(destination);desired=sha(encoded({n:sha(data) for n,data in files.items()}))
    if current not in (None,desired):raise SafetyError('existing_skill_differs_no_overwrite')
    state={'bundle_id':payload['id'],'config_sha':sha(config.read_bytes()),
           'dictionary_sha':sha(dictionary.read_bytes()) if dictionary.exists() else None,
           'agents_head':head,'agents_branch':branch,'tracked_status_sha':sha(dirty),
           'destination_sha':current,'runtime':str(runtime),'agents':str(agents)}
    return {'read_only':True,'bundle_id':payload['id'],'source_commit':payload['source_commit'],
            'context_sha':sha(encoded(state)),'installed_files_match':current==desired,
            'agents_branch':branch,'tracked_dirty':bool(dirty),'activation_done':False,'restart_done':False,
            'recovery_certified':False,'source_published_verified':False,
            'gateway_skill_discovery':'not_probed','compiler_pointer_present':(runtime/'plugins/stt-vocabulary').is_symlink()}

def publish_directory(stage,destination):
    """Kernel-enforced no-replace, including an empty directory created concurrently.

    Linux: renameat2(RENAME_NOREPLACE), man7 rename(2).
    Darwin test host: renamex_np(RENAME_EXCL), SDK sys/stdio.h.
    No unsafe os.rename fallback on unsupported kernels/filesystems/platforms.
    """
    libc=ctypes.CDLL(None,use_errno=True)
    old=os.fsencode(stage);new=os.fsencode(destination)
    try:
        if sys.platform.startswith('linux'):
            operation=libc.renameat2
            operation.argtypes=[ctypes.c_int,ctypes.c_char_p,ctypes.c_int,ctypes.c_char_p,ctypes.c_uint]
            operation.restype=ctypes.c_int
            result=operation(-100,old,-100,new,1)  # AT_FDCWD, RENAME_NOREPLACE
        elif sys.platform=='darwin':
            operation=libc.renamex_np
            operation.argtypes=[ctypes.c_char_p,ctypes.c_char_p,ctypes.c_uint]
            operation.restype=ctypes.c_int
            result=operation(old,new,0x4)  # RENAME_EXCL
        else:raise SafetyError('atomic_noreplace_unsupported')
    except AttributeError as exc:raise SafetyError('atomic_noreplace_unsupported') from exc
    if result!=0:
        error=ctypes.get_errno()
        if error in (errno.EEXIST,errno.ENOTEMPTY):raise SafetyError('destination_appeared_no_overwrite')
        if error in (errno.ENOSYS,errno.EINVAL,errno.EOPNOTSUPP):raise SafetyError('atomic_noreplace_unsupported')
        raise SafetyError('atomic_noreplace_failed')


def install(runtime,agents,raw,context,confirmation):
    payload,files=unpack(raw)
    if confirmation!=f"INSTALL-SKILL:{payload['id']}:{context}":raise SafetyError('exact_install_confirmation_required')
    lock=runtime/'.stt-vocabulary-skill-install.lock'
    fd=os.open(lock,os.O_CREAT|os.O_RDWR|getattr(os,'O_NOFOLLOW',0),0o600)
    with os.fdopen(fd,'rb+') as handle:
        fcntl.flock(handle,fcntl.LOCK_EX)
        report=check(runtime,agents,raw)
        if report['context_sha']!=context:raise SafetyError('install_context_changed')
        if report['installed_files_match']:return {**report,'read_only':False,'changed':False}
        category=(runtime/'skills').resolve()/'productivity';destination=category/NAME
        stage=Path(tempfile.mkdtemp(prefix='.stt-skill-stage-',dir=agents.resolve()))
        try:
            for name,content in files.items():
                path=stage/name;path.parent.mkdir(parents=True,exist_ok=True)
                with path.open('xb') as stream:stream.write(content);stream.flush();os.fsync(stream.fileno())
                path.chmod(0o644)
            if check(runtime,agents,raw)['context_sha']!=context:raise SafetyError('install_context_changed_during_stage')
            if destination.exists() or destination.is_symlink():raise SafetyError('destination_appeared_no_overwrite')
            publish_directory(stage,destination)
            directory=os.open(category,os.O_RDONLY)
            try:os.fsync(directory)
            finally:os.close(directory)
        finally:
            if stage.exists():shutil.rmtree(stage)
        return {**check(runtime,agents,raw),'read_only':False,'changed':True,
                'note':'Only the new skill directory copied; no Git checkout/index/branch or config/dictionary changes.'}

def probe(source,raw):
    """Real native discovery in disposable HOME; no chat/model, no master access."""
    payload,files=unpack(raw)
    native=source/'tools/skills_tool.py';regular(native)
    python=source/'venv/bin/python'
    if not python.is_file():raise SafetyError('gateway_python_missing')
    code='''import json,os,socket,sys
from pathlib import Path
source=Path(sys.argv[1]);home=Path(sys.argv[2]);os.chdir(home)
def blocked(*args,**kwargs): raise RuntimeError('network_blocked_in_discovery_probe')
socket.socket.connect=blocked;socket.create_connection=blocked;socket.getaddrinfo=blocked
sys.path.insert(0,str(source))
from tools import skills_tool
name='stt-vocabulary-maintenance'
items=skills_tool._find_all_skills()
assert sum(x['name']==name for x in items)==1, 'native_discovery_failed'
view=json.loads(skills_tool.skill_view(name));assert view.get('success') is True
assert 'nouveau tour utilisateur' in view['content']
reference=json.loads(skills_tool.skill_view(name,file_path='references/workflow.md'))
assert reference.get('success') is True
print(json.dumps({'discovered':True,'main_viewed':True,'reference_viewed':True}))
'''
    with tempfile.TemporaryDirectory(prefix='stt-851-native-') as tmp:
        home=Path(tmp);directory=home/'skills/productivity'/NAME;directory.mkdir(parents=True)
        for name,data in files.items():
            path=directory/name;path.parent.mkdir(parents=True,exist_ok=True);path.write_bytes(data)
        result=subprocess.run([str(python),'-I','-B','-c',code,str(source),str(home)],capture_output=True,
                              env={'PATH':'/usr/bin:/bin','HOME':str(home),'HERMES_HOME':str(home),'LANG':'C.UTF-8'},timeout=20)
        if result.returncode:raise SafetyError('native_discovery_probe_failed')
        observed=json.loads(result.stdout)
        if observed!={'discovered':True,'main_viewed':True,'reference_viewed':True}:raise SafetyError('native_probe_invalid_output')
        return {**observed,'bundle_id':payload['id'],'native_skills_source_sha':sha(native.read_bytes()),
                'disposable_home':True,'network_blocked':True,'live_skill_installed':False,
                'real_agent_dialogue_tested':False,'activation_done':False,'restart_done':False}


def main():
    root=argparse.ArgumentParser(description=__doc__);root.add_argument('action',choices=['bundle','check','install','probe'])
    root.add_argument('--runtime',type=Path,default=Path('/root/.local/state/hermes-runtime'))
    root.add_argument('--agents',type=Path,default=Path('/root/c/agents'))
    root.add_argument('--source',type=Path,default=Path('/root/c/hermes-agent'))
    root.add_argument('--destination',type=Path);root.add_argument('--context');root.add_argument('--confirm')
    args=root.parse_args()
    try:
        if args.action=='bundle':
            if args.destination is None:raise SafetyError('destination_required')
            result=bundle(args.agents,args.destination)
        else:
            raw=sys.stdin.buffer.read(LIMIT+1)
            if args.action=='probe':result=probe(args.source,raw)
            else:result=check(args.runtime,args.agents,raw) if args.action=='check' else install(args.runtime,args.agents,raw,args.context,args.confirm)
        print(json.dumps(result));return 0
    except Exception as exc:
        print(json.dumps({'success':False,'code':str(exc) if isinstance(exc,SafetyError) else 'invalid_input_or_precondition'}));return 2

if __name__=='__main__':sys.exit(main())
