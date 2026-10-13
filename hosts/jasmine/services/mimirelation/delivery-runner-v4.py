#!/usr/bin/env python3
"""MimiRelation/Jasmine only. Fixed operations + declarative plans, never arbitrary shell.
Readonly inspection is disjoint from apply. Preserve all previous jobs/receipts.
"""
import base64, fcntl, hashlib, json, os, pwd, re, socket, types
# V3 engine, same v2 declarative protocol: honor the original #98 service-owned
# migration directory. V2 execution and pins remain intact. No host chmod/chown.
# Current state is an explicitly reviewed observation, not an issue number.
# V1 and its receipts/pins remain immutable. No source installs or migrations.
from pathlib import Path
HELPER_SHA='dc152f55145273d9ab6f9e956cec1cde0aae403cef62c66bbfe82d6411260113'
ROOT=Path('/var/lib/mimirelation-delivery-v2')
MIGRATIONS=Path('/var/lib/mimirelation/actions-98/migrations')
HOOKS_BASE=Path('/var/lib')
EXPECTED_STATE={}; RAW_STATE=''
PROBE='scripts/delivery-provider-acceptance.mjs'
ENV=Path('/etc/mimirelation/delivery.env')
DROPIN=Path('/etc/systemd/system/mimirelation.service.d/85-reviewed-delivery.conf')
KEY=Path('/etc/mimirelation/chat-99/clover-api-key')
FEATURES=('capture','notes','patch','query','reminders')
LEGACY_CAPTURE_PATHS=('/etc/mimirelation/capture-100.env','/etc/systemd/system/mimirelation.service.d/80-reviewed-capture.conf')
LOCK=Path('/run/mimirelation-actions-98.lock')
KINDS={'Refused','TimeoutError','URLError','ConnectionRefusedError','ConnectionResetError','IncompleteRead','KeyError','AttributeError','TypeError','ValueError','FileNotFoundError','PermissionError','OperationalError','NameError','OSError'}
H=None;PLAN={};SOURCE={};DIGEST='';STEP='input'

def out(status,**extra):return dict(status=status,target='jasmine',ctid=157,**extra)
def require(value,code):
    if not value:raise ValueError(code)
def sha(data):return hashlib.sha256(data).hexdigest()
def flag(feature):return 'MIMIRELATION_'+feature.upper()
def validate_plan(p):
    require(isinstance(p,dict) and set(p)=={'version','id','feature','sourceSha256','stateSha256','previous','before','after','provider'},'plan_fields_refused')
    require(p['version']==2 and isinstance(p['id'],str) and re.fullmatch('[a-z0-9][a-z0-9-]{1,63}',p['id']),'plan_identity_refused')
    require(p['feature'] in FEATURES and re.fullmatch('[a-f0-9]{64}',p['sourceSha256']),'plan_scope_refused')
    require(isinstance(p['before'],dict) and isinstance(p['after'],dict) and set(p['before'])==set(FEATURES)==set(p['after']),'feature_fields_refused')
    require(all(type(v) is bool for m in (p['before'],p['after']) for v in m.values()),'feature_values_refused')
    require(all(p['before'][f]==p['after'][f] for f in FEATURES if f!=p['feature']),'unrelated_feature_change_refused')
    previous=p['previous']
    require(isinstance(previous,dict) and (previous=={'kind':'adopt'} or (set(previous)=={'kind','digest'} and previous['kind']=='head' and re.fullmatch('[a-f0-9]{64}',previous['digest']))),'previous_identity_refused')
    require(isinstance(p['stateSha256'],str) and re.fullmatch('[a-f0-9]{64}',p['stateSha256']),'state_digest_refused')
    refresh=p['before']==p['after']
    require(not refresh or (p['previous']['kind']=='head' and p['before'][p['feature']] is True),'refresh_requires_enabled_head')
    require(p['provider']==('fictional-v1' if p['after'][p['feature']] else 'none'),'provider_acceptance_required')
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
    allowed={'delivery-runner-v3':'runner','delivery_utilities':'helper'}
    while tb:
        c=tb.tb_frame.f_code;unit=allowed.get(c.co_filename)
        if unit and re.fullmatch('[a-z_]{1,60}',c.co_name):frames.append(dict(unit=unit,function=c.co_name,line=tb.tb_lineno))
        tb=tb.tb_next
    return dict(step=STEP,kind=kind if kind in KINDS else 'OtherError',code=code,frames=frames[-8:])

def work(digest=None):return ROOT/(digest or DIGEST)
def hooks(digest=None):return work(digest)/'hooks'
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
SECURITY_DROPIN_TEXT='# STAGED TEMPLATE ONLY — not installed, not activated by Mutagen.\n# After approved stopped snapshot/migration/credential provisioning, install as\n# /etc/systemd/system/mimirelation.service.d/50-reviewed-security.conf\n# Keep the original unit and /etc/mimirelation/mimiremind.env unchanged.\n[Service]\nEnvironmentFile=/etc/mimirelation/security.env\nExecStart=\nExecStart=/opt/infra/mimirelation/bin/process-compose --no-server -f process-compose.security.yml up -t=false\n'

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

# No observation contains env contents, key bytes, actor IDs or business data.
def canonical(value):return json.dumps(value,sort_keys=True,separators=(',',':'))+'\n'
def head_path():return ROOT/'head.json'
def migration_owner(p):
    # ONLY the fixed already-installed migration directory/files; no new paths.
    require(p==MIGRATIONS or p.parent==MIGRATIONS,'migration_path_refused')
    H.no_symlink(p);s=p.stat();account=pwd.getpwnam('mimirelation')
    require(account.pw_uid!=0 and account.pw_gid!=0,'service_identity_refused')
    return s.st_uid in (0,account.pw_uid) and s.st_gid in (0,account.pw_gid) and s.st_mode&0o022==0

def checked_file(p):
    H.no_symlink(p);s=p.stat()
    owner=migration_owner(p) if p.parent==MIGRATIONS else root_owned(p)
    require(p.is_file() and owner and s.st_mode&0o022==0,'unsafe_installed_file')
    require(s.st_size<=128000,'installed_file_too_large')
    return p.read_bytes()
def metadata(p):
    H.no_symlink(p);s=p.stat()
    return dict(uid=s.st_uid,gid=s.st_gid,mode=s.st_mode&0o777,device=s.st_dev,inode=s.st_ino,size=s.st_size)
def read_delivery_config():
    raw=checked_file(ENV).decode();entries={}
    for line in raw.splitlines():
        require('=' in line,'delivery_configuration_syntax_refused');k,v=line.split('=',1)
        require(k not in entries,'duplicate_configuration_refused');entries[k]=v
    expected={flag(f) for f in FEATURES}|{'VITE_'+flag(f) for f in FEATURES}|{'POCKETBASE_HOOKS_DIR'}
    require(set(entries)==expected,'delivery_configuration_fields_refused')
    for f in FEATURES:
        require(entries[flag(f)] in ('0','1') and entries[flag(f)]==entries['VITE_'+flag(f)],'configuration_flags_refused')
    directory=Path(entries['POCKETBASE_HOOKS_DIR'])
    require(re.fullmatch(r'(?:mimirelation-delivery(?:-v2)?/[a-f0-9]{64}|mimirelation-reviewed-deletion/[a-z0-9][a-z0-9-]{1,80})/hooks',str(directory.relative_to(HOOKS_BASE))) is not None,'installed_hooks_path_refused')
    return {f:entries[flag(f)]=='1' for f in FEATURES},directory

def observed_state():
    config();H.verify_secure_profile();schema()
    # Reject additional systemd overrides instead of blessing hidden precedence.
    expected_dropins={n for n in baseline_config() if n.endswith('.conf')}|{str(DROPIN),str(DROPIN.parent/'50-reviewed-security.conf')}
    actual_dropins=set(H.run(['systemctl','show','--property=DropInPaths','--value',H.UNIT],'service_dropins').split())
    require(actual_dropins==expected_dropins,'unreviewed_service_override')
    security_dropin=DROPIN.parent/'50-reviewed-security.conf'
    checked_file(security_dropin)  # metadata only plus bounded fixed profile text; no env/key value
    require([line.strip() for line in security_dropin.read_text().splitlines() if line.strip() and not line.lstrip().startswith('#')]==[line for line in SECURITY_DROPIN_TEXT.splitlines() if line and not line.startswith('#')],'security_dropin_drift')
    require(checked_file(DROPIN).decode()==DROPIN_TEXT,'delivery_dropin_drift')
    flags,directory=read_delivery_config();H.no_symlink(directory)
    require(directory.is_dir() and root_owned(directory) and directory.stat().st_mode&0o022==0,'unsafe_hooks_directory')
    files={};hook_entries=list(directory.iterdir())
    require(len(hook_entries)<=100,'installed_hook_count_refused')
    for p in hook_entries:
        require(re.fullmatch('[a-zA-Z0-9_-]+(?:\\.pb)?\\.(?:js|cjs)',p.name) is not None,'installed_hook_name_refused')
        files[p.name]=sha(checked_file(p))
    require({'domain.cjs','repository.cjs','relation-actions.pb.js'}<=set(files),'installed_hooks_incomplete')
    H.no_symlink(MIGRATIONS);require(MIGRATIONS.is_dir() and migration_owner(MIGRATIONS),'unsafe_migrations_directory')
    migration_entries=list(MIGRATIONS.iterdir());require(len(migration_entries)<=100,'installed_migration_count_refused')
    migrations={p.name:sha(checked_file(p)) for p in migration_entries}
    require(all(re.fullmatch('[0-9]+_[a-zA-Z0-9_-]+\\.js',n) for n in migrations),'installed_migration_name_refused')
    require(migrations.get(H.PROVISION)==H.PROVISION_SHA256,'existing_provision_source_drift')
    installation={}
    for n in ('package.json','package-lock.json','process-compose.security.yml'):
        p=H.REPO/n;H.no_symlink(p)
        require(p.is_file() and p.stat().st_size<=4*1024*1024,'installation_metadata_refused')
        installation[n]=sha(p.read_bytes())
    frontend_flags(flags)
    return dict(version=2,flags=flags,configuration={str(ENV):sha(checked_file(ENV)),str(DROPIN):sha(checked_file(DROPIN))},hooks=dict(directory=str(directory),files=files),migrations=migrations,installation=installation,keyMetadata=metadata(KEY))

def current_head():
    H.no_symlink(ROOT);H.no_symlink(head_path())
    if not ROOT.exists():return None
    require(root_owned(ROOT) and ROOT.stat().st_mode&0o027==0,'unsafe_delivery_directory')
    if not head_path().exists():return None
    raw=checked_file(head_path());head=json.loads(raw)
    require(set(head)=={'version','planSha256','stateSha256','state','history'} and head['version']==2 and sha(canonical(head['state']).encode())==head['stateSha256'],'head_identity_refused')
    require(re.fullmatch('[a-f0-9]{64}',head['planSha256']) is not None,'head_identity_refused')
    require(isinstance(head['history'],list) and 1<=len(head['history'])<=1000 and all(isinstance(d,str) and re.fullmatch('[a-f0-9]{64}',d) for d in head['history']) and len(set(head['history']))==len(head['history']) and head['history'][-1]==head['planSha256'],'head_history_refused')
    directory=work(head['planSha256']);receipt=json.loads(checked_file(directory/'receipt.json'))
    require(receipt['status']=='complete' and receipt['planSha256']==head['planSha256'],'head_receipt_refused')
    plan=validate_plan(json.loads(checked_file(directory/'plan.json')))
    require(sha(checked_file(directory/'plan.json'))==head['planSha256'] and receipt['sourceSha256']==plan['sourceSha256'] and sha(checked_file(directory/'source.json'))==plan['sourceSha256'],'head_receipt_refused')
    return head

def no_pending_execution():
    if not ROOT.exists():return
    entries=list(ROOT.iterdir());require(len(entries)<=1000,'journal_limit_refused')
    for directory in entries:
        if directory.name=='head.json' or directory.name==DIGEST:continue
        require(re.fullmatch('[a-f0-9]{64}',directory.name) is not None,'unknown_execution_status_only')
        H.no_symlink(directory);require(directory.is_dir() and root_owned(directory),'unsafe_execution_directory')
        receipt=json.loads(checked_file(directory/'receipt.json'))
        require(receipt.get('planSha256')==directory.name and receipt.get('status') in ('complete','rolled_back','refused_before_stop'),'unfinished_execution_status_only')

def previous_v2():
    no_pending_execution()
    actual=observed_state();require(actual==EXPECTED_STATE,'observed_state_drift')
    require(PLAN['before']==actual['flags'],'before_features_drift')
    head=current_head()
    if PLAN['previous']['kind']=='adopt':
        require(head is None,'adoption_already_complete')
        # A dangling v2 execution cannot be silently adopted or bypassed.
        if ROOT.exists():
            for directory in ROOT.iterdir():
                if directory.name!=DIGEST:
                    require(json.loads(checked_file(directory/'receipt.json')).get('status') in ('rolled_back','refused_before_stop'),'head_missing_status_only')
    else:
        require(head is not None and sha(canonical(head).encode())==PLAN['previous']['digest'],'head_changed_status_only')
        require(head['state']==actual,'head_state_drift')
        if PLAN['before']==PLAN['after']:
            prior=json.loads(checked_file(work(head['planSha256'])/'plan.json'))
            require(prior['sourceSha256']!=PLAN['sourceSha256'],'refresh_source_unchanged')
    for name in ('package.json','package-lock.json','process-compose.security.yml'):
        require(SOURCE.get(name)==actual['installation'][name],'installation_or_profile_change_refused')
    expected={Path(n).name:d for n,d in SOURCE.items() if str(Path(n).parent) in ('pb_migrations','security/pb_migrations','actions/pb_migrations')}
    require(len(expected)==sum(str(Path(n).parent) in ('pb_migrations','security/pb_migrations','actions/pb_migrations') for n in SOURCE),'ambiguous_migration_source')
    expected[H.PROVISION]=H.PROVISION_SHA256
    require(expected==actual['migrations'],'installation_or_migration_change_refused')
    if PLAN['provider']!='none':require(PROBE in SOURCE,'provider_script_missing')
    return SOURCE


def preserved_files():
    config();require(metadata(KEY)==EXPECTED_STATE['keyMetadata'],'key_metadata_changed_during_stop')
    H.no_symlink(MIGRATIONS);require(MIGRATIONS.is_dir() and migration_owner(MIGRATIONS),'unsafe_migrations_directory')
    require({p.name:sha(checked_file(p)) for p in MIGRATIONS.iterdir()}==EXPECTED_STATE['migrations'],'migrations_changed_during_stop')

def schema():
    with H.db_open() as db:
        require(db.execute('SELECT count(*) FROM _migrations WHERE file=?',(H.NEW_MIGRATION,)).fetchone()[0]==1,'action_migration_missing')
        for name in ('relation_operations','relation_proposals'):
            require(db.execute('SELECT listRule,viewRule,createRule,updateRule,deleteRule FROM _collections WHERE name=?',(name,)).fetchone()==(None,)*5,'action_rules_drift')
            require({'id','key','document'}<={row[1] for row in db.execute('PRAGMA table_info("'+name+'")')},'action_schema_incomplete')
            require(any(row[1]=='idx_'+name+'_key' and row[2]==1 for row in db.execute('PRAGMA index_list("'+name+'")')),'action_unique_index_missing')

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
    STEP='current_state';previous_v2()
    # Installed package/profile/migration compatibility was checked against state,
    # not SOURCE against itself and not an obsolete issue's source graph.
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
    H.new_file(temp,text);os.replace(temp,p);sync_directory(p.parent)

def rollback(doc):
    global STEP
    STEP='rollback_stop';H.ctl('stop',H.UNIT);require(H.state(H.UNIT)=='inactive','rollback_not_stopped');H.no_writer()
    STEP='rollback_configuration'
    for p in (ENV,DROPIN):
        H.no_symlink(p)
        backup=work()/('before-'+p.name)
        previous_text=None
        if backup.exists():
            require(sha(checked_file(backup))==EXPECTED_STATE['configuration'][str(p)],'rollback_backup_drift')
            previous_text=backup.read_text()
        if p.exists():require(root_owned(p) and p.read_text() in (env_text(DIGEST,PLAN['after']) if p==ENV else DROPIN_TEXT,previous_text),'rollback_configuration_drift')
        if backup.exists():atomic_config(p,backup.read_text())
        elif previous_text is None and p.exists():p.unlink()
    preserved_files();H.verify_source()
    flags,directory=read_delivery_config();require(flags==PLAN['before'] and str(directory)==EXPECTED_STATE['hooks']['directory'],'rollback_target_drift')
    require({p.name:sha(checked_file(p)) for p in directory.iterdir()}==EXPECTED_STATE['hooks']['files'],'rollback_hooks_drift')
    H.run(['systemctl','daemon-reload'],'rollback_reload');H.ctl('start',H.UNIT)
    STEP='rollback_checks';wait_checks(PLAN['before']);require(observed_state()==EXPECTED_STATE,'rollback_state_drift')
    H.ctl('start',H.TIMER);require(H.state(H.TIMER)=='active','rollback_timer_unverified')
    doc.update(status='rolled_back',rollbackVerified=True)

def sync_directory(directory):
    fd=os.open(directory,os.O_RDONLY|os.O_DIRECTORY)
    try:os.fsync(fd)
    finally:os.close(fd)

def durable_receipt(doc):
    H.original_receipt(doc);sync_directory(work())

def prepare_work(account):
    H.no_symlink(ROOT)
    if not ROOT.exists():ROOT.mkdir(mode=0o700)
    s=ROOT.stat();require(root_owned(ROOT) and s.st_mode&0o067==0,'unsafe_delivery_directory')
    os.chown(ROOT,0,account.pw_gid);os.chmod(ROOT,0o710)
    H.no_symlink(work());work().mkdir(mode=0o700);sync_directory(ROOT)

def apply():
    global STEP
    account=preflight();prepare_work(account)
    H.new_file(work()/'plan.json',RAW_PLAN);H.new_file(work()/'source.json',RAW_SOURCE);H.new_file(work()/'state.json',RAW_STATE)
    for p in (ENV,DROPIN):
        raw=checked_file(p);require(sha(raw)==EXPECTED_STATE['configuration'][str(p)],'preparation_configuration_drift')
        H.new_file(work()/('before-'+p.name),raw.decode())
    doc=out('preparing',planSha256=DIGEST,sourceSha256=PLAN['sourceSha256'],applicationStopIssued=False,snapshotValidated=False)
    H.receipt(doc)
    try:
        STEP='capture_source';captured=H.capture()
        # Freeze the reviewed app graph BEFORE executing its acceptance. The
        # service can read but cannot change this root-owned copy. Dependencies
        # remain the existing installation, not a new install or model-selected path.
        for base,dirs,files in os.walk(captured):
            os.chown(base,0,account.pw_gid);os.chmod(base,0o750)
            for name in files:os.chown(Path(base)/name,0,account.pw_gid);os.chmod(Path(base)/name,0o640)
        H.no_symlink(H.REPO/'node_modules');require((H.REPO/'node_modules').is_dir(),'installed_dependencies_missing')
        os.symlink(H.REPO/'node_modules',captured/'node_modules')
        os.chown(work(),0,account.pw_gid);os.chmod(work(),0o710)
        STEP='provider'
        if PLAN['provider']!='none':
            result=json.loads(H.run(['runuser','-u','mimirelation','--','/usr/bin/env','-i','HOME='+account.pw_dir,'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin','CLOVER_API_KEY_FILE='+str(KEY),H.NODE,str(captured/PROBE),'--feature='+PLAN['feature']],'fictional_provider',timeout=150,cwd=str(H.REPO)))
            failure_codes={'provider_auth_refused','provider_rate_limited','provider_unavailable','provider_network_failed','provider_timeout','acceptance_script_missing','acceptance_contract_failed'}
            code=result.get('code');require(result.get('ok') is True and result.get('fictional') is True and result.get('pocketbaseConnected') is False and result.get('effects') is False and type(result.get('cases')) is int and result['cases']>=2,code if isinstance(code,str) and code in failure_codes else 'acceptance_contract_failed')
        H.verify_source();previous_v2()
        STEP='stop';H.ctl('stop',H.TIMER);require(H.state(H.BACKUP)=='inactive','backup_race')
        doc['applicationStopIssued']=True;H.receipt(doc)
        H.ctl('stop',H.UNIT);require(H.state(H.UNIT)=='inactive','application_not_stopped');H.no_writer()
        before=fingerprint()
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
        # Revalidate the exact observed configuration after stopped restore/staging.
        for p in (ENV,DROPIN):require(sha(checked_file(p))==EXPECTED_STATE['configuration'][str(p)],'configuration_changed_during_stop')
        preserved_files()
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
    STEP='finish_journal';doc=json.loads(checked_file(work()/'receipt.json'))
    require(doc['status']=='pending_browser','finish_state_status_only')
    require(doc['planSha256']==DIGEST and doc['sourceSha256']==PLAN['sourceSha256'],'finish_identity_refused')
    require(browser is True,'browser_proof_required')
    STEP='finish_source';H.verify_source();H.verify_secure_profile();config();verify_hooks(DIGEST,SOURCE)
    previous_head=current_head()
    require((previous_head is None and PLAN['previous']['kind']=='adopt') or (previous_head is not None and PLAN['previous']['kind']=='head' and sha(canonical(previous_head).encode())==PLAN['previous']['digest']),'finish_head_drift')
    require(ENV.read_text()==env_text(DIGEST,PLAN['after']) and DROPIN.read_text()==DROPIN_TEXT,'finish_configuration_drift')
    STEP='finish_checks';doc['internalChecks']=checks(PLAN['after'])
    state=observed_state()
    for key in ('installation','migrations','keyMetadata'):require(state[key]==EXPECTED_STATE[key],'finish_invariant_drift')
    history=(previous_head['history'] if previous_head else [])+[DIGEST]
    require(len(history)<=1000,'head_history_limit_refused')
    STEP='finish_timer';doc['status']='finishing';H.receipt(doc)
    H.ctl('start',H.TIMER);require(H.state(H.TIMER)=='active','timer_unverified');doc['status']='complete';H.receipt(doc)
    STEP='finish_head'
    head=dict(version=2,planSha256=DIGEST,stateSha256=sha(canonical(state).encode()),state=state,history=history)
    fresh_head=current_head()
    require(fresh_head==previous_head,'finish_head_changed_status_only')
    atomic_config(head_path(),canonical(head));return doc

RAW_PLAN='';RAW_SOURCE=''
def main(payload,host=None):
    global H,PLAN,SOURCE,DIGEST,RAW_PLAN,RAW_SOURCE,STEP,EXPECTED_STATE,RAW_STATE
    STEP='input'
    require(set(payload)<={'phase','helper','plan','source','state','planSha256','browserPostflightPassed'},'payload_refused')
    code=base64.b64decode(payload['helper'],validate=True);require(sha(code)==HELPER_SHA,'helper_refused')
    if payload.get('phase')=='observe':
        H=types.ModuleType('delivery_utilities');exec(compile(code,'delivery_utilities','exec'),H.__dict__)
        if host is not None:host.install(H)
        require(os.geteuid()==0 and socket.gethostname()=='jasmine','target_refused')
        try:
            STEP='observation';state=observed_state();head=current_head()
            require(head is None or head['state']==state,'head_state_drift')
            return out('observed',state=state,stateSha256=sha(canonical(state).encode()),headSha256=sha(canonical(head).encode()) if head else None)
        except Exception as error:return out('refused',diagnostic=diagnostics(error))
    RAW_PLAN=payload['plan'];RAW_SOURCE=payload['source'];DIGEST=payload['planSha256']
    require(re.fullmatch('[a-f0-9]{64}',DIGEST) and sha(RAW_PLAN.encode())==DIGEST,'plan_digest_refused')
    PLAN=validate_plan(json.loads(RAW_PLAN));require(sha(RAW_SOURCE.encode())==PLAN['sourceSha256'],'source_digest_refused');SOURCE=json.loads(RAW_SOURCE);validate_source(SOURCE)
    RAW_STATE=payload['state'];require(sha(RAW_STATE.encode())==PLAN['stateSha256'],'state_digest_refused');EXPECTED_STATE=json.loads(RAW_STATE)
    H=types.ModuleType('delivery_utilities');exec(compile(code,'delivery_utilities','exec'),H.__dict__);H.WORK=work();H.SOURCE=SOURCE
    if host is not None:host.install(H)  # offline tests only; payload cannot supply a host/adapter
    H.original_receipt=H.receipt;H.receipt=durable_receipt
    require(os.geteuid()==0 and socket.gethostname()=='jasmine','target_refused')
    phase=payload['phase'];require(phase in ('preflight','status','apply','finish'),'phase_refused')
    if phase=='status':
        H.no_symlink(work())
        if not work().exists():return out('not_started',planSha256=DIGEST)
        if not (work()/'receipt.json').is_file():return out('unknown',planSha256=DIGEST,diagnostic=dict(step='journal',kind='OtherError',code='receipt_missing_status_only',frames=[]))
        doc=json.loads(checked_file(work()/'receipt.json'));require(doc.get('planSha256')==DIGEST and doc.get('sourceSha256')==PLAN['sourceSha256'],'journal_identity_refused');doc['timerActive']=H.state(H.TIMER)=='active';doc['applicationActive']=H.state(H.UNIT)=='active'
        if doc.get('status')=='complete':
            try:head=current_head();require(head is not None and DIGEST in head['history'],'completion_head_missing')
            except Exception as error:doc.update(status='unknown',diagnostic=diagnostics(error))
        return doc
    if phase=='preflight':
        try:preflight();return out('ready',planSha256=DIGEST,sourceSha256=PLAN['sourceSha256'])
        except Exception as error:return out('refused',planSha256=DIGEST,diagnostic=diagnostics(error))
    os.umask(0o077);H.no_symlink(LOCK)
    if LOCK.exists():require(root_owned(LOCK) and LOCK.is_file() and LOCK.stat().st_mode&0o077==0,'unsafe_lock')
    with open(LOCK,'a') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
        try:return apply() if phase=='apply' else finish(payload.get('browserPostflightPassed'))
        except Exception as error:return out('refused',planSha256=DIGEST,diagnostic=diagnostics(error))
if __name__=='__main__':
    try:print(json.dumps(main(globals().get('APPROVED_PAYLOAD',{}))))
    except Exception as error:print(json.dumps(out('refused',diagnostic=diagnostics(error))))
