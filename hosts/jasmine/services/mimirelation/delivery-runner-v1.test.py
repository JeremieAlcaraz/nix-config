import base64, hashlib, importlib.util, json, shutil, sqlite3, tempfile, types, unittest
from contextlib import closing, ExitStack
from pathlib import Path
from unittest.mock import patch
HERE=Path(__file__).parent
spec=importlib.util.spec_from_file_location('delivery',HERE/'delivery-runner-v1.py');r=importlib.util.module_from_spec(spec);spec.loader.exec_module(r)
AGENTS=Path.home()/'c/agents/harness/pi/extensions/pi-mimirelation-rollout';APP=Path.home()/'c/mimirelation'
FLAGS={f:False for f in r.FEATURES}
def sha(b):return hashlib.sha256(b).hexdigest()
# Offline source bytes must not depend on a mutable/HMR app checkout. This only
# changes fixtures, never the executed v1 runner, reviewed manifests or pins.
def fixture_bytes(name):return ('// Fictional reviewed fixture: '+name+'\n').encode()
def serialized(x):return json.dumps(x,sort_keys=True)+'\n'
def plan(identity='story-100-capture',before=None,previous=None):
 return dict(version=1,id=identity,feature='capture',sourceSha256='0'*64,previous=previous or {'kind':'actions98'},before=before or dict(FLAGS),after={**(before or FLAGS),'capture':True},provider='capture')
class Host:
 def __init__(self,tmp,source):
  self.repo=tmp/'repo';self.stage=tmp/'stage98';self.db=tmp/'data.db';self.calls=[];self.fault=None;self.flags=dict(FLAGS);self.versions={};self.source=source;self.mutations=False;self.units={};self.receipts=[]
  for name in source:
   p=self.repo/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(fixture_bytes(name))
  # Representative old installed stage, deliberately DIFFERENT from candidate hooks.
  self.old=dict(source);self.old['server/actions/domain.cjs']=sha(b'old-domain')
  for name in source:
   parent=str(Path(name).parent)
   if parent in ('pb_migrations','security/pb_migrations','actions/pb_migrations'):relative='migrations/'+Path(name).name
   elif parent=='actions/pb_hooks':relative='hooks/'+Path(name).name
   else:continue
   p=self.stage/relative;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes((self.repo/name).read_bytes())
  (self.stage/'hooks/domain.cjs').write_bytes(b'old-domain')
  (self.stage/'migrations/1788084710_service_accounts.js').write_bytes(b'fictional-provision')
  with closing(sqlite3.connect(self.db)) as db:
   db.execute('CREATE TABLE _migrations (file TEXT)');db.execute('INSERT INTO _migrations VALUES (?)',('1788084800_reviewed_actions.js',))
   db.execute('CREATE TABLE _collections(name TEXT,listRule TEXT,viewRule TEXT,createRule TEXT,updateRule TEXT,deleteRule TEXT)')
   for n in ('relation_operations','relation_proposals'):db.execute('INSERT INTO _collections(name) VALUES (?)',(n,))
   for n in ('relation_operations','relation_proposals','people','timeline_items','reminder_deliveries','relation_access','_superusers'):db.execute('CREATE TABLE '+n+'(id TEXT,key TEXT,document TEXT)')
   db.commit()
 def run(self,args,label,**kwargs):
  self.calls.append(label)
  if label=='execstart':return 'process-compose.security.yml'
  if label=='service_identity':return {'--property=User':'mimirelation','--property=Group':'mimirelation','--property=WorkingDirectory':str(self.repo)}[args[2]]
  if label=='pocketbase_version':return 'pocketbase version 0.38.1'
  if label=='node_version':return 'v22.23.3'
  if label=='key_readability':return ''
  if self.mutations:
   if label=='fictional_provider':return json.dumps({'ok':self.fault!='provider','pocketbaseConnected':False})
   if label in ('snapshot','isolated_restore'):
    return json.dumps({'ok':self.fault!='snapshot','sha256':'a'*64})
   if label in ('daemon_reload','rollback_reload','module_graph'):return ''
  raise AssertionError('Unexpected process operation: '+label)
 def state(self,unit):self.calls.append('state');return self.units.get(unit,'inactive' if unit.endswith('-backup.service') else 'active')
 def ctl(self,action,unit):
  self.calls.append(action+':'+unit);self.units[unit]='inactive' if action=='stop' else 'active'
  if action=='start' and unit=='mimirelation.service':self.flags=dict(r.PLAN['before'] if r.STEP.startswith('rollback') else r.PLAN['after'])
 def no_writer(self):
  self.calls.append('no_writer');assert self.state('mimirelation.service')=='inactive'
 def request(self,*args,**kwargs):
  self.calls.append('request')
  if self.fault=='timeout':raise TimeoutError('PRIVATE MESSAGE MUST NEVER APPEAR')
  if args[0]=='/api/health':return 200,{},b'{}'
  if args[0]=='/assistant-api/chat':return (401 if len(args)>2 else 404),{},b''
  return 200,{},json.dumps({'VITE_MIMIRELATION_'+f.upper():str(int(v)) for f,v in self.flags.items()}).encode()
 def forbid(self,*args,**kwargs):raise AssertionError('Readonly path attempted mutation')
 def install(self,H):
  H.REPO=self.repo;H.STAGE=self.stage;H.run=self.run;H.state=self.state;H.request=self.request
  H.PROVISION_SHA256=sha(b'fictional-provision');H.db_open=lambda:closing(sqlite3.connect('file:'+str(self.db)+'?mode=ro',uri=True))
  H.prepare_work=self.forbid;r.OLD=self.old;r.BASELINE=dict(self.old)
  if self.mutations:
   H.ctl=self.ctl;H.no_writer=self.no_writer
   original=H.receipt
   def journal(doc):
    self.receipts.append(json.loads(json.dumps(doc)))
    if self.fault=='finish_receipt' and doc['status']=='complete':raise OSError('PRIVATE LOST RECEIPT')
    return original(doc)
   H.receipt=journal
  else:H.ctl=self.forbid;H.new_file=self.forbid
class Fixture:
 def __init__(self):
  self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name).resolve();self.stack=ExitStack()
  source={n:sha(fixture_bytes(n)) for n in json.loads((AGENTS/'capture-100-source.json').read_bytes())};self.manifest=serialized(source).encode();self.host=Host(self.root,source)
  key=self.root/'key';key.write_text('FICTIONAL SECRET NEVER READ');key.chmod(0o640)
  self.config={}
  for i,text in enumerate(r.baseline_config().values()):
   p=self.root/f'config{i}';p.write_text(text);self.config[str(p)]=text
  overrides={'ROOT':self.root/'deliveries','ENV':self.root/'delivery.env','DROPIN':self.root/'delivery.conf','KEY':key,'LOCK':self.root/'delivery.lock','LEGACY_CAPTURE_PATHS':[str(self.root/'legacy.env'),str(self.root/'legacy.conf')]}
  for name,value in overrides.items():self.stack.enter_context(patch.object(r,name,value))
  self.stack.enter_context(patch.object(r,'baseline_config',lambda:self.config));self.stack.enter_context(patch.object(r,'root_owned',lambda p:True))
  self.stack.enter_context(patch.object(r.os,'geteuid',lambda:0));self.stack.enter_context(patch.object(r.socket,'gethostname',lambda:'jasmine'))
  self.stack.enter_context(patch.object(r.pwd,'getpwnam',lambda name:types.SimpleNamespace(pw_uid=501,pw_gid=20,pw_dir=str(self.root))))
  self.payload=dict(helper=base64.b64encode((HERE/'actions-rollout-98.py').read_bytes()).decode(),stage98=(AGENTS/'actions-98-source.json').read_text(),baseline99=(AGENTS/'chat-99-source.json').read_text(),source=self.manifest.decode())
 def invoke(self,p=None,phase='preflight'):
  p=p or plan();p['sourceSha256']=sha(self.manifest);raw=serialized(p)
  return r.main({**self.payload,'plan':raw,'planSha256':sha(raw.encode()),'phase':phase},self.host)
 def close(self):self.stack.close();self.temp.cleanup()
class Tests(unittest.TestCase):
 def setUp(self):self.f=Fixture();self.addCleanup(self.f.close)
 def test_complete_main_preflight_reads_real_files_stage_and_sql_no_mutation(self):
  before=self.f.host.db.read_bytes()
  result=self.f.invoke();self.assertEqual(result['status'],'ready');self.assertIn('key_readability',self.f.host.calls)
  self.assertFalse(r.ROOT.exists());self.assertFalse(r.ENV.exists());self.assertEqual(self.f.host.db.read_bytes(),before)
 def test_timeout_has_step_type_and_no_private_message(self):
  self.f.host.fault='timeout';result=self.f.invoke();self.assertEqual(result['status'],'refused')
  self.assertEqual(result['diagnostic']['step'],'frontend');self.assertEqual(result['diagnostic']['kind'],'TimeoutError');self.assertNotIn('PRIVATE',json.dumps(result));self.assertFalse(r.ROOT.exists())
 def test_writable_configuration_parent_refuses_before_mutation(self):
  self.f.root.chmod(0o702)
  try:self.assertEqual(self.f.invoke()['diagnostic']['code'],'unsafe_configuration_parent');self.assertFalse(r.ROOT.exists())
  finally:self.f.root.chmod(0o700)
 def test_missing_key_identified_without_reading_contents(self):
  r.KEY.unlink();result=self.f.invoke();self.assertEqual(result['diagnostic']['step'],'configuration');self.assertEqual(result['diagnostic']['kind'],'FileNotFoundError')
 def test_permission_error_typed_without_message(self):
  with patch.object(r,'baseline_config',side_effect=PermissionError('PRIVATE')):
   d=self.f.invoke()['diagnostic'];self.assertEqual(d['step'],'configuration');self.assertEqual(d['kind'],'PermissionError');self.assertNotIn('PRIVATE',json.dumps(d))
 def test_schema_error_identifies_sqlite_stage(self):
  with closing(sqlite3.connect(self.f.host.db)) as db:db.execute('DROP TABLE _collections');db.commit()
  d=self.f.invoke()['diagnostic'];self.assertEqual(d['step'],'schema');self.assertEqual(d['kind'],'OperationalError')
 def test_current_source_drift_does_not_masquerade_as_installed_stage_drift(self):
  (self.f.host.repo/'server/actions/domain.cjs').write_text('changed')
  d=self.f.invoke()['diagnostic'];self.assertEqual(d['step'],'source');self.assertEqual(d['code'],'reviewed_source_drift')
 def test_unrelated_flag_host_shell_secret_fields_refused(self):
  for change in ({'host':'other'},{'shell':'id'},{'secret':'value'},{'after':{**FLAGS,'capture':True,'notes':True}}):
   p=plan();p.update(change)
   with self.assertRaises(ValueError):self.f.invoke(p)
 def test_existing_execution_is_status_only(self):
  p=plan();p['sourceSha256']=sha(self.f.manifest);d=sha(serialized(p).encode());(r.ROOT/d).mkdir(parents=True)
  result=self.f.invoke(p);self.assertEqual(result['diagnostic']['code'],'execution_already_exists_status_only')
  self.assertEqual(self.f.invoke(p,'status')['status'],'unknown')
 def test_new_migration_refused_without_install(self):
  source=json.loads(self.f.manifest);name='pb_migrations/999_new.js';(self.f.host.repo/name).write_text('fictional')
  source[name]=sha(b'fictional');self.f.manifest=serialized(source).encode();self.f.payload['source']=self.f.manifest.decode()
  d=self.f.invoke()['diagnostic'];self.assertEqual(d['code'],'installation_or_migration_change_refused')
 def test_two_distinct_plans_use_same_runner_and_second_installed_graph(self):
  p=plan();first=self.f.invoke(p);d=first['planSha256'];directory=r.work(d);directory.mkdir(parents=True)
  p['sourceSha256']=sha(self.f.manifest);(directory/'plan.json').write_text(serialized(p));(directory/'source.json').write_bytes(self.f.manifest)
  (directory/'receipt.json').write_text(json.dumps({'status':'complete','planSha256':d}))
  directory.joinpath('hooks').mkdir()
  for n in json.loads(self.f.manifest):
   if str(Path(n).parent)=='actions/pb_hooks':shutil.copyfile(self.f.host.repo/n,directory/'hooks'/Path(n).name)
  shutil.copyfile(self.f.host.repo/'server/actions/domain.cjs',directory/'hooks/domain.cjs')
  r.ENV.write_text(r.env_text(d,p['after']));r.DROPIN.write_text(r.DROPIN_TEXT)
  self.f.host.flags=p['after'];second=plan('story-101-fixture',before=p['after'],previous={'kind':'delivery','digest':d})
  self.assertEqual(self.f.invoke(second)['status'],'ready')
 def apply_fixture(self,p=None):
  self.f.host.mutations=True
  with patch.object(r.os,'chown',lambda *a:None):return self.f.invoke(p,'apply')
 def test_apply_journal_snapshot_stage_and_manual_finish(self):
  result=self.apply_fixture();self.assertEqual(result['status'],'pending_browser')
  calls=self.f.host.calls;self.assertLess(calls.index('fictional_provider'),calls.index('stop:mimirelation.service'));self.assertIn('isolated_restore',calls)
  self.assertTrue(r.ENV.exists());self.assertTrue(r.hooks().exists());self.assertEqual(self.f.host.state('mimirelation-restic-backup.timer'),'inactive')
  self.assertTrue(any(d.get('applicationStopIssued') for d in self.f.host.receipts))
  p=plan();p['sourceSha256']=sha(self.f.manifest);raw=serialized(p)
  result=r.main({**self.f.payload,'plan':raw,'planSha256':sha(raw.encode()),'phase':'finish','browserPostflightPassed':True},self.f.host)
  self.assertEqual(result['status'],'complete');self.assertEqual(self.f.host.state('mimirelation-restic-backup.timer'),'active')
 def test_provider_failure_before_writer_stop_is_not_replayed(self):
  self.f.host.fault='provider';result=self.apply_fixture();self.assertEqual(result['status'],'refused_before_stop');self.assertNotIn('stop:mimirelation.service',self.f.host.calls)
  self.assertFalse(r.ENV.exists());self.assertEqual(self.f.invoke()['diagnostic']['code'],'execution_already_exists_status_only')
 def test_snapshot_failure_rolls_back_without_database_restore(self):
  self.f.host.fault='snapshot';before=self.f.host.db.read_bytes();result=self.apply_fixture()
  self.assertEqual(result['status'],'rolled_back');self.assertFalse(r.ENV.exists());self.assertEqual(self.f.host.db.read_bytes(),before)
 def test_finish_lost_receipt_is_finishing_status_only_not_replay(self):
  self.apply_fixture();self.f.host.fault='finish_receipt';p=plan();p['sourceSha256']=sha(self.f.manifest);raw=serialized(p)
  payload={**self.f.payload,'plan':raw,'planSha256':sha(raw.encode()),'phase':'finish','browserPostflightPassed':True}
  self.assertEqual(r.main(payload,self.f.host)['status'],'refused')
  result=self.f.invoke(phase='status');self.assertEqual(result['status'],'finishing');self.assertTrue(result['timerActive'])
  self.assertEqual(r.main(payload,self.f.host)['diagnostic']['code'],'finish_state_status_only')
 def test_finish_without_browser_proof_never_resumes_timer(self):
  self.apply_fixture();result=self.f.invoke(phase='finish');self.assertEqual(result['status'],'refused');self.assertEqual(result['diagnostic']['code'],'browser_proof_required');self.assertEqual(self.f.host.state('mimirelation-restic-backup.timer'),'inactive')
 def test_inspection_cannot_accept_test_host_from_payload(self):
  payload={**self.f.payload,'host':'injected'}
  with self.assertRaises(ValueError):r.main(payload,self.f.host)
if __name__=='__main__':unittest.main()
