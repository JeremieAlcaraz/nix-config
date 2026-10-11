#!/usr/bin/env python3
"""Fixed Jasmine CT157 #100. Native pinned approval only; never replay activation.
Reuse immutable #98 utility CODE only. No npm, migration, secret rotation or business probes.
"""
import base64, fcntl, hashlib, json, os, pwd, re, socket, types
from pathlib import Path
HELPER_SHA='dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113'
OLD_MANIFEST_SHA='c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631'
WORK=Path('/var/lib/mimirelation-capture-rollout/100-reviewed-capture')
STAGE=Path('/var/lib/mimirelation/capture-100/hooks')
ENV=Path('/etc/mimirelation/capture-100.env')
DROPIN=Path('/etc/systemd/system/mimirelation.service.d/80-reviewed-capture.conf')
KEY=Path('/etc/mimirelation/chat-99/clover-api-key')
ENV_TEXT='MIMIRELATION_CAPTURE=1\nVITE_MIMIRELATION_CAPTURE=1\nPOCKETBASE_HOOKS_DIR='+str(STAGE)+'\n'
DROPIN_TEXT='[Service]\nEnvironmentFile='+str(ENV)+'\n'
H=None
OLD_SOURCE={}
def output(status,**extra):return dict(status=status,target='jasmine',ctid=157,**extra)
def verify_old_stage():
    current=H.SOURCE
    try:
        H.SOURCE=OLD_SOURCE
        H.verify_stage()
    finally:H.SOURCE=current

def configuration():
    expected={
      '/etc/mimirelation/actions-98.env':'MIMIRELATION_ACTIONS=1\nVITE_MIMIRELATION_ACTIONS=1\nMIMIRELATION_REVIEWED_MIGRATIONS_DIR=/var/lib/mimirelation/actions-98/migrations\nPOCKETBASE_HOOKS_DIR=/var/lib/mimirelation/actions-98/hooks\n',
      '/etc/systemd/system/mimirelation.service.d/60-reviewed-actions.conf':'[Service]\nEnvironmentFile=/etc/mimirelation/actions-98.env\n',
      '/etc/mimirelation/chat-99-v3.env':'MIMIRELATION_CHAT=1\nVITE_MIMIRELATION_CHAT=1\nCLOVER_API_KEY_FILE='+str(KEY)+'\n',
      '/etc/systemd/system/mimirelation.service.d/76-reviewed-chat-v3.conf':'[Service]\nEnvironmentFile=/etc/mimirelation/chat-99-v3.env\n'}
    for name,text in expected.items():
        p=Path(name);H.no_symlink(p)
        H.require(p.is_file() and p.stat().st_uid==0 and p.read_text()==text,'existing_configuration_drift')
    H.no_symlink(KEY)
    info=KEY.stat()
    H.require(KEY.is_file() and info.st_uid==0 and info.st_mode&0o027==0,'unsafe_existing_clover_key')
    H.run(['runuser','-u','mimirelation','--','/usr/bin/test','-r',str(KEY)],'existing_clover_readability')

def fingerprints():
    result=H.fingerprints()
    with H.db_open() as db:
        for name in ('relation_proposals','relation_operations','_migrations','_collections'):
            rows=db.execute('SELECT * FROM "'+name+'" ORDER BY 1').fetchall()
            result[name]=hashlib.sha256(json.dumps(rows,default=str).encode()).hexdigest()
    return result

def hook_sources():
    result={Path(n).name:n for n in H.SOURCE if str(Path(n).parent)=='actions/pb_hooks'}
    H.require('domain.cjs' not in result,'ambiguous_hook_source')
    result['domain.cjs']='server/actions/domain.cjs'
    return result

def verify_hooks():
    H.no_symlink(STAGE)
    expected=hook_sources()
    H.require({p.name for p in STAGE.iterdir()}==set(expected),'capture_hook_extra_file')
    for name,source in expected.items():
        p=STAGE/name;H.no_symlink(p)
        H.require(p.is_file() and hashlib.sha256(p.read_bytes()).hexdigest()==H.SOURCE[source],'capture_hook_drift')

def preflight():
    H.verify_source();H.verify_secure_profile();configuration();verify_old_stage()
    H.require(H.state(H.TIMER)=='active' and H.state(H.BACKUP)=='inactive','backup_not_ready')
    H.require(H.run([H.NODE,'--version'],'node_version').strip()=='v22.23.3','node_version_drift')
    for p in (WORK,STAGE.parent,ENV,DROPIN):
        H.no_symlink(p);H.require(not p.exists(),'destination_exists_no_replay')
    # Actual running frontend flag, not an anonymous route heuristic.
    code,_,raw=H.request('/src/components/assistant/panel/AssistantPanel.tsx',{'Host':H.HOST},port=5173)
    H.require(code==200 and b'VITE_MIMIRELATION_CAPTURE' in raw,'capture_frontend_source_unavailable')
    H.require(not re.search(rb'"VITE_MIMIRELATION_CAPTURE"\s*:\s*"1"',raw),'capture_already_enabled')
    with H.db_open() as db:
        H.require(db.execute('SELECT count(*) FROM _migrations WHERE file=?',(H.NEW_MIGRATION,)).fetchone()[0]==1,'existing_action_schema_missing')
        for name in ('relation_operations','relation_proposals'):
            H.require(db.execute('SELECT listRule,viewRule,createRule,updateRule,deleteRule FROM _collections WHERE name=?',(name,)).fetchone()==(None,)*5,'existing_action_schema_drift')
    account=pwd.getpwnam('mimirelation');H.require(account.pw_uid and account.pw_gid,'unsafe_service_identity')
    return account

def checks(enabled=True):
    for port in (8170,8190,5173):H.require(H.request('/api/health',port=port)[0]==200,'health_unavailable')
    H.require(H.request('/assistant-api/chat',{'Host':H.HOST})[0]==404,'unexpected_chat_get')
    H.require(H.request('/assistant-api/chat',{'Host':H.HOST},{})[0]==401,'chat_identity_not_denied')
    code,_,raw=H.request('/src/components/assistant/panel/AssistantPanel.tsx',{'Host':H.HOST},port=5173)
    flag=bool(re.search(rb'"VITE_MIMIRELATION_CAPTURE"\s*:\s*"1"',raw))
    H.require(code==200 and flag==enabled,'frontend_capture_flag_drift')
    H.run([H.NODE,str(H.REPO/'scripts/check-vite-module-graph.mjs'),'--base=http://127.0.0.1:5173','--host='+H.HOST,'--minimum=20','--concurrency=4'],'module_graph',timeout=120)
    return {'health':True,'identityDenied':True,'frontendCaptureFlag':enabled,'moduleGraph':True}

def wait_checks(enabled):
    end=H.time.monotonic()+120
    while True:
        try:return checks(enabled)
        except H.Refused as e:
            H.require(H.time.monotonic()<end,e.args[0]);H.time.sleep(2)
        except (OSError,ValueError):
            H.require(H.time.monotonic()<end,'postflight_connection_timeout');H.time.sleep(2)

def rollback(doc):
    H.ctl('stop',H.UNIT);H.require(H.state(H.UNIT)=='inactive','rollback_not_stopped');H.no_writer()
    for p,text in ((DROPIN,DROPIN_TEXT),(ENV,ENV_TEXT)):
        H.no_symlink(p)
        if p.exists():
            H.require(p.stat().st_uid==0 and p.read_text()==text,'rollback_configuration_drift');p.unlink()
    # Preserve new stage and snapshot for diagnosis; never restore live business DB.
    configuration();verify_old_stage()
    H.run(['systemctl','daemon-reload'],'rollback_daemon_reload');H.ctl('start',H.UNIT)
    wait_checks(False);H.ctl('start',H.TIMER);H.require(H.state(H.TIMER)=='active','rollback_timer_unverified')
    doc.update(status='rolled_back_capture_off',rollbackVerified=True)

def activate():
    account=preflight();H.prepare_work()
    doc=output('preparing',applicationStopIssued=False,snapshotValidated=False);H.receipt(doc)
    try:
        # Real synthetic provider check BEFORE stopping writers; never connects to PB.
        raw=H.run(['runuser','-u','mimirelation','--','/usr/bin/env','-i','HOME='+account.pw_dir,'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin','CLOVER_API_KEY_FILE='+str(KEY),H.NODE,str(H.REPO/'scripts/capture-clover-acceptance.mjs')],'synthetic_capture_acceptance',timeout=150,cwd=str(H.REPO))
        accepted=json.loads(raw)
        H.require(accepted.get('ok') is True and accepted.get('pocketbaseConnected') is False and accepted.get('cases')==2,'synthetic_capture_acceptance_invalid')
        H.verify_source()
        H.ctl('stop',H.TIMER);H.require(H.state(H.BACKUP)=='inactive','backup_race')
        doc['applicationStopIssued']=True;H.receipt(doc)
        H.ctl('stop',H.UNIT);H.require(H.state(H.UNIT)=='inactive','application_not_stopped');H.no_writer()
        before=fingerprints();captured=H.capture()
        env=dict(os.environ,POCKETBASE_BINARY=H.PB,TMPDIR=str(WORK),COPYFILE_DISABLE='1')
        archive=WORK/'before-capture.tar.gz'
        report=json.loads(H.run([H.NODE,str(captured/'scripts/snapshot-pocketbase.mjs'),'--source',str(H.DATA),'--output',str(archive),'--runtime-metadata','/var/lib/mimirelation/runtime/pocketbase.json','--confirm-stopped'],'snapshot',env=env))
        restored=json.loads(H.run([H.NODE,str(captured/'scripts/validate-pocketbase-snapshot.mjs'),'--archive',str(archive)],'isolated_restore',env=env))
        H.require(report.get('ok') and restored.get('ok') and report['sha256']==restored['sha256'],'snapshot_not_validated')
        doc.update(snapshotValidated=True,archiveSha256=report['sha256']);H.receipt(doc)
        H.no_symlink(STAGE.parent);STAGE.parent.mkdir(mode=0o700);STAGE.mkdir(mode=0o700);H.chown_tree(STAGE.parent,account)
        for name,source in hook_sources().items():
            p=STAGE/name;H.new_file(p,(captured/source).read_text());os.chown(p,account.pw_uid,account.pw_gid)
        verify_hooks();H.verify_source();H.no_writer()
        H.require(before==fingerprints(),'business_accounts_or_schema_changed')
        H.new_file(ENV,ENV_TEXT);H.new_file(DROPIN,DROPIN_TEXT)
        H.run(['systemctl','daemon-reload'],'daemon_reload');H.ctl('start',H.UNIT)
        verified=wait_checks(True)
        doc.update(status='capture_started_pending_browser',internalChecks=verified,fictionalCloverPassed=True);H.receipt(doc);return doc
    except Exception as error:
        doc['error']=safe_reason(error)
        if doc['applicationStopIssued']:
            try:rollback(doc)
            except Exception:
                proof=H.contain();doc.update(status='failed_held_closed' if proof['verifiedClosed'] else 'containment_unverified',containment=proof)
        else:
            try:H.ctl('start',H.TIMER);doc['status']='refused_before_writer_stop'
            except Exception:doc['status']='timer_restore_unverified'
        H.receipt(doc);return doc

def safe_reason(error):
    return str(error.args[0]) if H and isinstance(error,H.Refused) and len(error.args)==1 and re.fullmatch('[a-z_]{1,100}',str(error.args[0])) else 'capture_job_uncategorized_failure'

def main(payload):
    global H,OLD_SOURCE
    os.umask(0o077)
    helper=base64.b64decode(payload['helper'],validate=True)
    if hashlib.sha256(helper).hexdigest()!=HELPER_SHA:raise ValueError('helper_mismatch')
    H=types.ModuleType('capture100_utilities');exec(compile(helper,'capture100_utilities','exec'),H.__dict__);H.WORK=WORK
    H.require(os.geteuid()==0 and socket.gethostname()=='jasmine','wrong_target')
    H.require(set(payload)<={'helper','manifest','oldManifest','phase','browserPostflightPassed'},'unexpected_payload')
    H.require(hashlib.sha256(payload['manifest'].encode()).hexdigest()==globals()['APPROVED_MANIFEST_SHA'],'manifest_mismatch')
    H.require(hashlib.sha256(payload['oldManifest'].encode()).hexdigest()==OLD_MANIFEST_SHA,'old_manifest_mismatch')
    H.SOURCE=json.loads(payload['manifest']);OLD_SOURCE=json.loads(payload['oldManifest'])
    phase=payload['phase'];H.require(phase in ('preflight','status','activate','finish'),'invalid_phase')
    if phase=='status':return H.read_receipt() if WORK.exists() else output('not_started')
    if phase=='preflight':preflight();return output('preflight_ready')
    H.no_symlink(Path('/run/mimirelation-actions-98.lock'))
    with open('/run/mimirelation-actions-98.lock','a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        if phase=='activate':return activate()
        doc=H.read_receipt();H.require(doc['status']=='capture_started_pending_browser' and payload.get('browserPostflightPassed') is True,'owner_browser_required')
        H.verify_source();H.verify_secure_profile();configuration();verify_old_stage();verify_hooks()
        H.require(ENV.read_text()==ENV_TEXT and DROPIN.read_text()==DROPIN_TEXT,'capture_configuration_drift')
        doc['internalChecks']=checks(True);H.ctl('start',H.TIMER);H.require(H.state(H.TIMER)=='active','backup_timer_unverified')
        doc['status']='complete';H.receipt(doc);return doc

if __name__=='__main__':
    try:print(json.dumps(main(globals().get('APPROVED_PAYLOAD',{}))))
    except Exception as error:print(json.dumps(output('refused',error=safe_reason(error))))
