#!/usr/bin/env python3
"""MimiRelation/Jasmine only. Fixed operations + declarative plans, never arbitrary shell.
Readonly inspection is disjoint from apply. Preserve all previous jobs/receipts.
"""
import base64, fcntl, hashlib, json, os, pwd, re, socket, types
from pathlib import Path
HELPER_SHA='dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113'
STAGE98_SHA='c7ad13b9ede307c182109753d560b446606d4fe33d5b8bb887020c8bb6a50631'
BASELINE99_SHA='0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688'
ROOT=Path('/var/lib/mimirelation-delivery')
ENV=Path('/etc/mimirelation/delivery.env')
DROPIN=Path('/etc/systemd/system/mimirelation.service.d/85-reviewed-delivery.conf')
KEY=Path('/etc/mimirelation/chat-99/clover-api-key')
FEATURES=('capture','notes','patch','query','reminders')
LEGACY_CAPTURE_PATHS=('/etc/mimirelation/capture-100.env','/etc/systemd/system/mimirelation.service.d/80-reviewed-capture.conf')
LOCK=Path('/run/mimirelation-actions-98.lock')
KINDS={'Refused','TimeoutError','URLError','ConnectionRefusedError','ConnectionResetError','IncompleteRead','KeyError','AttributeError','TypeError','ValueError','FileNotFoundError','PermissionError','OperationalError','NameError','OSError'}
H=None;PLAN={};SOURCE={};OLD={};BASELINE={};DIGEST='';STEP='input'

def out(status,**extra):return dict(status=status,target='jasmine',ctid=157,**extra)
def require(value,code):
    if not value:raise ValueError(code)
def sha(data):return hashlib.sha256(data).hexdigest()
def flag(feature):return 'MIMIRELATION_'+feature.upper()
def validate_plan(p):
    require(isinstance(p,dict) and set(p)=={'version','id','feature','sourceSha256','previous','before','after','provider'},'plan_fields_refused')
    require(p['version']==1 and isinstance(p['id'],str) and re.fullmatch('[a-z0-9][a-z0-9-]{1,63}',p['id']),'plan_identity_refused')
    require(p['feature'] in FEATURES and re.fullmatch('[a-f0-9]{64}',p['sourceSha256']),'plan_scope_refused')
    require(isinstance(p['before'],dict) and isinstance(p['after'],dict) and set(p['before'])==set(FEATURES)==set(p['after']),'feature_fields_refused')
    require(all(type(v) is bool for m in (p['before'],p['after']) for v in m.values()),'feature_values_refused')
    require(all(p['before'][f]==p['after'][f] for f in FEATURES if f!=p['feature']),'unrelated_feature_change_refused')
    previous=p['previous']
    require(isinstance(previous,dict) and (previous=={'kind':'actions98'} or (set(previous)=={'kind','digest'} and previous['kind']=='delivery' and re.fullmatch('[a-f0-9]{64}',previous['digest']))),'previous_identity_refused')
    require(p['provider'] in ('none','capture') and (p['provider']!='capture' or p['feature']=='capture'),'provider_refused')
    require(not(p['feature']=='capture' and p['after']['capture'] and p['provider']!='capture'),'capture_acceptance_required')
    return p

def validate_source(source):
    require(isinstance(source,dict) and 10<=len(source)<=500,'source_count_refused')
    exact={'package.json','package-lock.json','vite.config.ts','postcss.config.js','tailwind.config.js','index.html','process-compose.security.yml'}
    prefixes=('src/','server/','scripts/','pb_migrations/','security/pb_migrations/','actions/pb_hooks/','actions/pb_migrations/','vendor/chat-sdk/')
    for name,digest in source.items():
        require(isinstance(name,str) and re.fullmatch('[a-zA-Z0-9_./-]+',name) and not any(p.startswith('.') for p in Path(name).parts) and not name.startswith('/') and (name in exact or name.startswith(prefixes)) and Path(name).suffix in ('.ts','.tsx','.css','.mjs','.cjs','.js','.json','.html','.yml','.md','.tgz') and re.fullmatch('[a-f0-9]{64}',digest),'source_path_refused')
    mandatory={'package.json','package-lock.json','process-compose.security.yml','server/actions/domain.cjs','src/components/assistant/panel/AssistantPanel.tsx','scripts/snapshot-pocketbase.mjs','scripts/validate-pocketbase-snapshot.mjs','scripts/check-vite-module-graph.mjs'}
    require(mandatory<=set(source),'source_incomplete')

def diagnostics(error):
    kind=type(error).__name__;code='unexpected_exception'
    refused=getattr(H,'Refused',())
    if (isinstance(error,refused) or isinstance(error,ValueError)) and len(error.args)==1 and isinstance(error.args[0],str) and re.fullmatch('[a-z_]{1,100}',error.args[0]):code=error.args[0]
    frames=[];tb=error.__traceback__
    allowed={'delivery-runner-v1':'runner','delivery_utilities':'helper'}
    while tb:
        c=tb.tb_frame.f_code;unit=allowed.get(c.co_filename)
        if unit and re.fullmatch('[a-z_]{1,60}',c.co_name):frames.append(dict(unit=unit,function=c.co_name,line=tb.tb_lineno))
        tb=tb.tb_next
    return dict(step=STEP,kind=kind if kind in KINDS else 'OtherError',code=code,frames=frames[-8:])

def work(digest=None):return ROOT/(digest or DIGEST)
def hooks(digest=None):return work(digest)/'hooks'
def old_stage():
    source=H.SOURCE
    try:H.SOURCE=OLD;H.verify_stage()
    finally:H.SOURCE=source

def verify_hooks(digest,source):
    directory=hooks(digest);H.no_symlink(directory)
    expected={Path(n).name:d for n,d in source.items() if str(Path(n).parent)=='actions/pb_hooks'}
    require('domain.cjs' not in expected,'ambiguous_domain_source');expected['domain.cjs']=source['server/actions/domain.cjs']
    require({p.name for p in directory.iterdir()}==set(expected),'installed_hook_set_drift')
    for name,digest in expected.items():
        p=directory/name;H.no_symlink(p);require(p.is_file() and sha(p.read_bytes())==digest,'installed_hook_drift')

def env_text(digest,after):
    return ''.join(flag(f)+'='+str(int(after[f]))+'\nVITE_'+flag(f)+'='+str(int(after[f]))+'\n' for f in FEATURES)+'POCKETBASE_HOOKS_DIR='+str(hooks(digest))+'\n'
DROPIN_TEXT='[Service]\nEnvironmentFile='+str(ENV)+'\n'

def root_owned(p):return p.stat().st_uid==0

def baseline_config():
    return {
      '/etc/mimirelation/actions-98.env':'MIMIRELATION_ACTIONS=1\nVITE_MIMIRELATION_ACTIONS=1\nMIMIRELATION_REVIEWED_MIGRATIONS_DIR=/var/lib/mimirelation/actions-98/migrations\nPOCKETBASE_HOOKS_DIR=/var/lib/mimirelation/actions-98/hooks\n',
      '/etc/systemd/system/mimirelation.service.d/60-reviewed-actions.conf':'[Service]\nEnvironmentFile=/etc/mimirelation/actions-98.env\n',
      '/etc/mimirelation/chat-99-v3.env':'MIMIRELATION_CHAT=1\nVITE_MIMIRELATION_CHAT=1\nCLOVER_API_KEY_FILE='+str(KEY)+'\n',
      '/etc/systemd/system/mimirelation.service.d/76-reviewed-chat-v3.conf':'[Service]\nEnvironmentFile=/etc/mimirelation/chat-99-v3.env\n'}

def config():
    for directory in (KEY.parent,ENV.parent,DROPIN.parent,ROOT.parent):
        H.no_symlink(directory);require(root_owned(directory) and directory.is_dir() and directory.stat().st_mode&0o022==0,'unsafe_configuration_parent')
    for name,text in baseline_config().items():
        p=Path(name);H.no_symlink(p);require(p.is_file() and root_owned(p) and p.read_text()==text,'baseline_configuration_drift')
    H.no_symlink(KEY);s=KEY.stat();require(KEY.is_file() and root_owned(KEY) and s.st_mode&0o777==0o640,'existing_key_metadata_refused')
    require(root_owned(KEY.parent) and KEY.parent.stat().st_mode&0o027==0,'existing_key_directory_refused')
    # Never read a secret in the inspector or transport.
    H.run(['runuser','-u','mimirelation','--','/usr/bin/test','-r',str(KEY)],'key_readability')
    for name in LEGACY_CAPTURE_PATHS:
        p=Path(name);H.no_symlink(p);require(not p.exists(),'legacy_capture_state_refused')

def previous():
    if PLAN['previous']['kind']=='actions98':
        old_stage()
        for p in (ENV,DROPIN):H.no_symlink(p);require(not p.exists(),'unexpected_delivery_configuration')
        require(not any(PLAN['before'].values()),'baseline_features_refused')
        return BASELINE
    digest=PLAN['previous']['digest'];directory=work(digest);H.no_symlink(directory)
    receipt=json.loads((directory/'receipt.json').read_text());stored=json.loads((directory/'plan.json').read_text());source=json.loads((directory/'source.json').read_text())
    require(receipt['status']=='complete' and receipt['planSha256']==digest and sha((directory/'plan.json').read_bytes())==digest,'previous_receipt_refused')
    validate_plan(stored);validate_source(source)
    require(sha((directory/'source.json').read_bytes())==stored['sourceSha256'],'previous_source_refused')
    require(PLAN['before']==stored['after'],'before_features_drift')
    verify_hooks(digest,source)
    for p,text in ((ENV,env_text(digest,stored['after'])),(DROPIN,DROPIN_TEXT)):
        H.no_symlink(p);require(root_owned(p) and p.read_text()==text,'previous_configuration_drift')
    old_stage();return source

def schema():
    with H.db_open() as db:
        require(db.execute('SELECT count(*) FROM _migrations WHERE file=?',(H.NEW_MIGRATION,)).fetchone()[0]==1,'action_migration_missing')
        for name in ('relation_operations','relation_proposals'):
            require(db.execute('SELECT listRule,viewRule,createRule,updateRule,deleteRule FROM _collections WHERE name=?',(name,)).fetchone()==(None,)*5,'action_rules_drift')

def frontend_flags(expected):
    code,_,raw=H.request('/src/components/assistant/panel/AssistantPanel.tsx',{'Host':H.HOST},port=5173)
    require(code==200,'frontend_unavailable')
    for f in FEATURES:
        enabled=bool(re.search(('"VITE_'+flag(f)+'"\\s*:\\s*"1"').encode(),raw))
        require(enabled==expected[f],'frontend_feature_drift')

def preflight():
    global STEP
    STEP='source';H.verify_source()
    STEP='profile';H.verify_secure_profile()
    STEP='configuration';config()
    STEP='previous_stage';installed=previous()
    # v1 performs no installs or migrations. Reject their source drift explicitly.
    for name in set(installed)|set(SOURCE):
        if name in ('package.json','package-lock.json','process-compose.security.yml') or str(Path(name).parent) in ('pb_migrations','security/pb_migrations','actions/pb_migrations'):
            require(SOURCE.get(name)==installed.get(name),'installation_or_migration_change_refused')
    STEP='backup';require(H.state(H.TIMER)=='active' and H.state(H.BACKUP)=='inactive','backup_not_ready')
    STEP='destination';H.no_symlink(work());require(not work().exists(),'execution_already_exists_status_only')
    STEP='frontend';frontend_flags(PLAN['before'])
    STEP='schema';schema()
    STEP='service_identity';account=pwd.getpwnam('mimirelation');require(account.pw_uid and account.pw_gid,'service_identity_refused')
    return account

def fingerprint():
    data=H.fingerprints()
    with H.db_open() as db:
        for n in ('relation_proposals','relation_operations','_collections','_migrations'):
            data[n]=sha(json.dumps(db.execute('SELECT * FROM "'+n+'" ORDER BY 1').fetchall(),default=str).encode())
    return data

def checks(expected):
    require(H.state(H.UNIT)=='active','application_not_active')
    for port in (8170,8190,5173):require(H.request('/api/health',port=port)[0]==200,'health_unavailable')
    require(H.request('/assistant-api/chat',{'Host':H.HOST})[0]==404 and H.request('/assistant-api/chat',{'Host':H.HOST},{})[0]==401,'identity_profile_drift')
    frontend_flags(expected)
    H.run([H.NODE,str(H.REPO/'scripts/check-vite-module-graph.mjs'),'--base=http://127.0.0.1:5173','--host='+H.HOST,'--minimum=20','--concurrency=4'],'module_graph',timeout=120)
    return {'health':True,'identityDenied':True,'frontendFlags':True,'moduleGraph':True}

def wait_checks(expected):
    end=H.time.monotonic()+120
    while True:
        try:return checks(expected)
        except Exception:
            if H.time.monotonic()>=end:raise
            H.time.sleep(2)

def atomic_config(p,text):
    H.no_symlink(p);temp=p.with_name(p.name+'.delivery-'+DIGEST)
    H.new_file(temp,text);os.replace(temp,p)

def rollback(doc):
    global STEP
    STEP='rollback_stop';H.ctl('stop',H.UNIT);require(H.state(H.UNIT)=='inactive','rollback_not_stopped');H.no_writer()
    STEP='rollback_configuration'
    for p in (ENV,DROPIN):
        H.no_symlink(p)
        backup=work()/('before-'+p.name)
        previous_text=None
        if PLAN['previous']['kind']=='delivery':
            prior=json.loads((work(PLAN['previous']['digest'])/'plan.json').read_text())
            previous_text=env_text(PLAN['previous']['digest'],prior['after']) if p==ENV else DROPIN_TEXT
        if p.exists():require(root_owned(p) and p.read_text() in (env_text(DIGEST,PLAN['after']) if p==ENV else DROPIN_TEXT,previous_text),'rollback_configuration_drift')
        if backup.exists():atomic_config(p,backup.read_text())
        elif previous_text is None and p.exists():p.unlink()
    config();previous()
    H.run(['systemctl','daemon-reload'],'rollback_reload');H.ctl('start',H.UNIT)
    STEP='rollback_checks';wait_checks(PLAN['before']);H.ctl('start',H.TIMER);require(H.state(H.TIMER)=='active','rollback_timer_unverified')
    doc.update(status='rolled_back',rollbackVerified=True)

def prepare_work(account):
    H.no_symlink(ROOT)
    if not ROOT.exists():ROOT.mkdir(mode=0o700)
    s=ROOT.stat();require(root_owned(ROOT) and s.st_mode&0o067==0,'unsafe_delivery_directory')
    os.chown(ROOT,0,account.pw_gid);os.chmod(ROOT,0o710)
    H.no_symlink(work());work().mkdir(mode=0o700)

def apply():
    global STEP
    account=preflight();prepare_work(account)
    H.new_file(work()/'plan.json',RAW_PLAN);H.new_file(work()/'source.json',RAW_SOURCE)
    doc=out('preparing',planSha256=DIGEST,sourceSha256=PLAN['sourceSha256'],applicationStopIssued=False,snapshotValidated=False)
    H.receipt(doc)
    try:
        STEP='provider'
        if PLAN['provider']=='capture':
            result=json.loads(H.run(['runuser','-u','mimirelation','--','/usr/bin/env','-i','HOME='+account.pw_dir,'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin','CLOVER_API_KEY_FILE='+str(KEY),H.NODE,str(H.REPO/'scripts/capture-clover-acceptance.mjs')],'fictional_provider',timeout=150,cwd=str(H.REPO)))
            require(result.get('ok') is True and result.get('pocketbaseConnected') is False,'fictional_provider_refused')
        H.verify_source()
        STEP='stop';H.ctl('stop',H.TIMER);require(H.state(H.BACKUP)=='inactive','backup_race')
        doc['applicationStopIssued']=True;H.receipt(doc)
        H.ctl('stop',H.UNIT);require(H.state(H.UNIT)=='inactive','application_not_stopped');H.no_writer()
        before=fingerprint();captured=H.capture()
        STEP='snapshot';env=dict(os.environ,POCKETBASE_BINARY=H.PB,TMPDIR=str(work()),COPYFILE_DISABLE='1');archive=work()/'before.tar.gz'
        report=json.loads(H.run([H.NODE,str(captured/'scripts/snapshot-pocketbase.mjs'),'--source',str(H.DATA),'--output',str(archive),'--runtime-metadata','/var/lib/mimirelation/runtime/pocketbase.json','--confirm-stopped'],'snapshot',env=env))
        restored=json.loads(H.run([H.NODE,str(captured/'scripts/validate-pocketbase-snapshot.mjs'),'--archive',str(archive)],'isolated_restore',env=env))
        require(report.get('ok') and restored.get('ok') and report['sha256']==restored['sha256'],'snapshot_refused')
        doc.update(snapshotValidated=True,archiveSha256=report['sha256']);H.receipt(doc)
        STEP='stage';hooks().mkdir(mode=0o700)
        files={Path(n).name:n for n in SOURCE if str(Path(n).parent)=='actions/pb_hooks'};require('domain.cjs' not in files,'ambiguous_domain_source');files['domain.cjs']='server/actions/domain.cjs'
        for name,source in files.items():H.new_file(hooks()/name,(captured/source).read_text())
        # Parent remains root-owned; service gets traversal/read, never journal writes.
        os.chown(work(),0,account.pw_gid);os.chmod(work(),0o710)
        os.chown(hooks(),0,account.pw_gid);os.chmod(hooks(),0o750)
        for p in hooks().iterdir():os.chown(p,0,account.pw_gid);os.chmod(p,0o640)
        verify_hooks(DIGEST,SOURCE);H.verify_source();H.no_writer();require(before==fingerprint(),'business_or_schema_changed')
        STEP='configuration_write'
        for p in (ENV,DROPIN):
            if p.exists():H.new_file(work()/('before-'+p.name),p.read_text())
        atomic_config(ENV,env_text(DIGEST,PLAN['after']));atomic_config(DROPIN,DROPIN_TEXT)
        H.run(['systemctl','daemon-reload'],'daemon_reload');H.ctl('start',H.UNIT)
        STEP='postflight';verified=wait_checks(PLAN['after'])
        doc.update(status='pending_browser',internalChecks=verified,providerPassed=True);H.receipt(doc);return doc
    except Exception as error:
        doc['diagnostic']=diagnostics(error)
        if doc['applicationStopIssued']:
            try:rollback(doc)
            except Exception as recovery:
                doc['recoveryDiagnostic']=diagnostics(recovery);proof=H.contain();doc.update(status='held_closed' if proof['verifiedClosed'] else 'unknown',containment=proof)
        else:
            try:H.ctl('start',H.TIMER);require(H.state(H.TIMER)=='active','timer_unverified');doc['status']='refused_before_stop'
            except Exception as recovery:doc.update(status='unknown',recoveryDiagnostic=diagnostics(recovery))
        H.receipt(doc);return doc

def finish(browser):
    global STEP
    STEP='finish_journal';doc=H.read_receipt()
    require(doc['status']=='pending_browser','finish_state_status_only')
    require(doc['planSha256']==DIGEST and doc['sourceSha256']==PLAN['sourceSha256'],'finish_identity_refused')
    require(browser is True,'browser_proof_required')
    STEP='finish_source';H.verify_source();H.verify_secure_profile();config();old_stage();verify_hooks(DIGEST,SOURCE)
    require(ENV.read_text()==env_text(DIGEST,PLAN['after']) and DROPIN.read_text()==DROPIN_TEXT,'finish_configuration_drift')
    STEP='finish_checks';doc['internalChecks']=checks(PLAN['after'])
    STEP='finish_timer';doc['status']='finishing';H.receipt(doc)
    H.ctl('start',H.TIMER);require(H.state(H.TIMER)=='active','timer_unverified');doc['status']='complete';H.receipt(doc);return doc

RAW_PLAN='';RAW_SOURCE=''
def main(payload,host=None):
    global H,PLAN,SOURCE,OLD,BASELINE,DIGEST,RAW_PLAN,RAW_SOURCE,STEP
    require(set(payload)<={'phase','helper','stage98','baseline99','plan','source','planSha256','browserPostflightPassed'},'payload_refused')
    code=base64.b64decode(payload['helper'],validate=True);require(sha(code)==HELPER_SHA,'helper_refused')
    require(sha(payload['stage98'].encode())==STAGE98_SHA and sha(payload['baseline99'].encode())==BASELINE99_SHA,'baseline_refused')
    RAW_PLAN=payload['plan'];RAW_SOURCE=payload['source'];DIGEST=payload['planSha256']
    require(re.fullmatch('[a-f0-9]{64}',DIGEST) and sha(RAW_PLAN.encode())==DIGEST,'plan_digest_refused')
    PLAN=validate_plan(json.loads(RAW_PLAN));require(sha(RAW_SOURCE.encode())==PLAN['sourceSha256'],'source_digest_refused');SOURCE=json.loads(RAW_SOURCE);validate_source(SOURCE)
    OLD=json.loads(payload['stage98']);BASELINE=json.loads(payload['baseline99'])
    H=types.ModuleType('delivery_utilities');exec(compile(code,'delivery_utilities','exec'),H.__dict__);H.WORK=work();H.SOURCE=SOURCE
    if host is not None:host.install(H)  # offline tests only; payload cannot supply a host/adapter
    require(os.geteuid()==0 and socket.gethostname()=='jasmine','target_refused')
    phase=payload['phase'];require(phase in ('preflight','status','apply','finish'),'phase_refused')
    if phase=='status':
        H.no_symlink(work())
        if not work().exists():return out('not_started',planSha256=DIGEST)
        if not (work()/'receipt.json').is_file():return out('unknown',planSha256=DIGEST,diagnostic=dict(step='journal',kind='OtherError',code='receipt_missing_status_only',frames=[]))
        doc=H.read_receipt();doc['timerActive']=H.state(H.TIMER)=='active';doc['applicationActive']=H.state(H.UNIT)=='active';return doc
    if phase=='preflight':
        try:preflight();return out('ready',planSha256=DIGEST,sourceSha256=PLAN['sourceSha256'])
        except Exception as error:return out('refused',planSha256=DIGEST,diagnostic=diagnostics(error))
    os.umask(0o077);H.no_symlink(LOCK)
    with open(LOCK,'a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        try:return apply() if phase=='apply' else finish(payload.get('browserPostflightPassed'))
        except Exception as error:return out('refused',planSha256=DIGEST,diagnostic=diagnostics(error))
if __name__=='__main__':
    try:print(json.dumps(main(globals().get('APPROVED_PAYLOAD',{}))))
    except Exception as error:print(json.dumps(out('refused',diagnostic=diagnostics(error))))
