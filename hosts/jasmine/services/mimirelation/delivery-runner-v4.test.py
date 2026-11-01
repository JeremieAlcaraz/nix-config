"""Complete offline runner paths, fictional SQLite/files; host commands mocked."""
import base64, hashlib, importlib.util, json, shutil, sqlite3, tempfile, types, unittest
from contextlib import closing, ExitStack
from pathlib import Path
from unittest.mock import patch
HERE=Path(__file__).parent
spec=importlib.util.spec_from_file_location('current_delivery_v4',HERE/'delivery-runner-v4.py');r=importlib.util.module_from_spec(spec);spec.loader.exec_module(r)
AGENTS=Path.home()/'c/agents/harness/pi/extensions/pi-mimirelation-rollout';APP=Path.home()/'c/mimirelation'
def sha(b):return hashlib.sha256(b).hexdigest()
class Fixture:
 def __init__(self):
  self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name).resolve();self.stack=ExitStack();self.calls=[];self.fault=None;self.units={};self.receipts=[];self.mutations=False
  self.repo=self.root/'repo';self.db=self.root/'data.db';self.flags={f:f=='capture' for f in r.FEATURES}
  paths=set(json.loads((AGENTS/'capture-100-source.json').read_text()))|{r.PROBE,'scripts/notes-clover-acceptance.mjs','server/chat/notes.mjs'}
  self.source={}
  for n in sorted(paths):
   p=self.repo/n;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(('// Fictional immutable fixture: '+n+'\n').encode());self.source[n]=sha(p.read_bytes())
  (self.repo/'node_modules').mkdir()
  lib=self.root/'var/lib';lib.mkdir(parents=True)
  hooks=lib/'mimirelation-reviewed-deletion/fixture-cleanup/hooks';hooks.mkdir(parents=True)
  for n in self.source:
   if str(Path(n).parent)=='actions/pb_hooks':shutil.copyfile(self.repo/n,hooks/Path(n).name)
  # Actual current stage deliberately differs from the candidate, as after cleanup.
  (hooks/'domain.cjs').write_text('fictional installed deletion stage')
  migrations=lib/'mimirelation/actions-98/migrations';migrations.mkdir(parents=True)
  for n in self.source:
   if str(Path(n).parent) in ('pb_migrations','security/pb_migrations','actions/pb_migrations'):shutil.copyfile(self.repo/n,migrations/Path(n).name)
  (migrations/'1788084710_service_accounts.js').write_text('fictional-provision')
  etc=self.root/'etc';etc.mkdir(mode=0o700);dropins=etc/'systemd/system/mimirelation.service.d';dropins.mkdir(parents=True)
  key=etc/'key';key.write_text('FICTIONAL KEY NEVER READ');key.chmod(0o640)
  self.config={}
  for i,text in enumerate(r.baseline_config().values()):
   p=dropins/('config'+str(i)+'.conf') if i%2 else etc/('config'+str(i)+'.env');p.write_text(text);self.config[str(p)]=text
  for name,value in dict(ROOT=lib/'mimirelation-delivery-v2',ENV=etc/'delivery.env',DROPIN=dropins/'85-reviewed-delivery.conf',KEY=key,LOCK=self.root/'lock',MIGRATIONS=migrations,HOOKS_BASE=lib,LEGACY_CAPTURE_PATHS=[str(etc/'legacy.env')]).items():self.stack.enter_context(patch.object(r,name,value))
  self.stack.enter_context(patch.object(r,'baseline_config',lambda:self.config));self.stack.enter_context(patch.object(r,'root_owned',lambda p:True))
  self.stack.enter_context(patch.object(r.os,'geteuid',lambda:0));self.stack.enter_context(patch.object(r.socket,'gethostname',lambda:'jasmine'));self.stack.enter_context(patch.object(r.os,'chown',lambda *a:None))
  self.stack.enter_context(patch.object(r.pwd,'getpwnam',lambda _:types.SimpleNamespace(pw_uid=501,pw_gid=20,pw_dir=str(self.root))))
  r.ENV.write_text(''.join(r.flag(f)+'='+str(int(v))+'\nVITE_'+r.flag(f)+'='+str(int(v))+'\n' for f,v in self.flags.items())+'POCKETBASE_HOOKS_DIR='+str(hooks)+'\n')
  r.DROPIN.write_text(r.DROPIN_TEXT);(dropins/'50-reviewed-security.conf').write_text(r.SECURITY_DROPIN_TEXT)
  with closing(sqlite3.connect(self.db)) as db:
   db.execute('CREATE TABLE _migrations(file TEXT)');db.execute('INSERT INTO _migrations VALUES (?)',('1788084800_reviewed_actions.js',))
   db.execute('CREATE TABLE _collections(name TEXT,listRule TEXT,viewRule TEXT,createRule TEXT,updateRule TEXT,deleteRule TEXT)')
   for n in ('relation_operations','relation_proposals'):db.execute('INSERT INTO _collections(name) VALUES (?)',(n,))
   for n in ('relation_operations','relation_proposals','people','timeline_items','reminder_deliveries','relation_access','_superusers'):db.execute('CREATE TABLE '+n+'(id TEXT,key TEXT,document TEXT)')
   for n in ('relation_operations','relation_proposals'):db.execute('CREATE UNIQUE INDEX idx_'+n+'_key ON '+n+'(key)')
   db.commit()
  self.helper=base64.b64encode((HERE/'actions-rollout-98.py').read_bytes()).decode()
 def close(self):self.stack.close();self.temp.cleanup()
 def state(self,u):return self.units.get(u,'inactive' if u.endswith('-backup.service') else 'active')
 def ctl(self,a,u):
  if not self.mutations:raise AssertionError('readonly mutation')
  self.calls.append(a+':'+u);self.units[u]='inactive' if a=='stop' else 'active'
  if a=='start' and u=='mimirelation.service':self.flags=dict(r.PLAN['before'] if r.STEP.startswith('rollback') else r.PLAN['after'])
 def run(self,args,label,**kw):
  self.calls.append(label)
  if label=='execstart':return 'process-compose.security.yml'
  if label=='service_identity':return {'--property=User':'mimirelation','--property=Group':'mimirelation','--property=WorkingDirectory':str(self.repo)}[args[2]]
  if label=='service_dropins':return ' '.join([n for n in self.config if n.endswith('.conf')]+[str(r.DROPIN),str(r.DROPIN.parent/'50-reviewed-security.conf')]+([str(self.root/'unexpected.conf')] if self.fault=='override' else []))
  if label=='pocketbase_version':return 'pocketbase version 0.38.1'
  if label=='node_version':return 'v22.23.3'
  if label=='key_readability':return ''
  if not self.mutations:raise AssertionError('readonly process mutation '+label)
  if label=='fictional_provider':
   assert args[-1]=='--feature='+r.PLAN['feature'];assert r.PROBE in args[-2];assert str(r.work()/'reviewed-source') in args[-2]
   return json.dumps(dict(ok=self.fault not in ('provider','network','unsafe_provider_code'),fictional=True,pocketbaseConnected=self.fault=='pb',effects=False,cases=2,code='provider_network_failed' if self.fault=='network' else 'PRIVATE_SECRET' if self.fault=='unsafe_provider_code' else 'acceptance_contract_failed'))
  if label in ('snapshot','isolated_restore'):
   if label=='isolated_restore' and self.fault=='key_drift':r.KEY.write_text('FICTIONAL CHANGED KEY METADATA')
   return json.dumps(dict(ok=self.fault!='snapshot',sha256='a'*64))
  if label in ('daemon_reload','rollback_reload','module_graph'):return ''
  raise AssertionError('unexpected command '+label)
 def request(self,*args,**kw):
  if self.fault=='timeout':raise TimeoutError('PRIVATE ERROR CONTENT')
  if args[0]=='/api/health':return 200,{},b'{}'
  if args[0]=='/assistant-api/chat':return (401 if len(args)>2 else 404),{},b''
  return 200,{},json.dumps({'VITE_MIMIRELATION_'+f.upper():str(int(v)) for f,v in self.flags.items()}).encode()
 def install(self,H):
  H.REPO=self.repo;H.run=self.run;H.state=self.state;H.ctl=self.ctl;H.request=self.request;H.PROVISION_SHA256=sha(b'fictional-provision')
  H.db_open=lambda:closing(sqlite3.connect('file:'+str(self.db)+'?mode=ro',uri=True))
  H.no_writer=lambda:self.calls.append('no_writer') if self.state(H.UNIT)=='inactive' else (_ for _ in ()).throw(AssertionError('writer active'))
  original=H.receipt
  def receipt(doc):
   self.receipts.append(json.loads(json.dumps(doc)))
   if self.fault=='complete_receipt' and doc['status']=='complete':raise OSError('PRIVATE LOST RECEIPT')
   original(doc)
  H.receipt=receipt
  if not self.mutations:H.new_file=lambda *a:(_ for _ in ()).throw(AssertionError('readonly file mutation'))
 def observe(self):return r.main(dict(phase='observe',helper=self.helper),self)
 def plan(self,feature='notes',enabled=True,identity='fixture-notes'):
  obs=self.observe();assert obs['status']=='observed',obs
  state=r.canonical(obs['state']);source=json.dumps(self.source,sort_keys=True)+'\n'
  p=dict(version=2,id=identity,feature=feature,sourceSha256=sha(source.encode()),stateSha256=sha(state.encode()),previous={'kind':'adopt'} if obs['headSha256'] is None else {'kind':'head','digest':obs['headSha256']},before=obs['state']['flags'],after={**obs['state']['flags'],feature:enabled},provider='fictional-v1' if enabled else 'none')
  raw=r.canonical(p)
  return dict(helper=self.helper,plan=raw,source=source,state=state,planSha256=sha(raw.encode()))
 def invoke(self,p,phase='preflight',browser=False):return r.main({**p,'phase':phase,**({'browserPostflightPassed':True} if browser else {})},self)
class Tests(unittest.TestCase):
 def setUp(self):self.f=Fixture();self.addCleanup(self.f.close)
 def test_observe_and_preflight_readonly_real_files_and_sql_no_key_reads(self):
  before=self.f.db.read_bytes();original=Path.read_bytes
  def guarded(p):
   if p==r.KEY:raise AssertionError('secret read')
   return original(p)
  with patch.object(Path,'read_bytes',guarded):
   obs=self.f.observe();self.assertEqual(obs['status'],'observed');self.assertIsNone(obs['headSha256']);self.assertEqual(self.f.invoke(self.f.plan())['status'],'ready')
  self.assertFalse(r.ROOT.exists());self.assertEqual(before,self.f.db.read_bytes())
 def test_legacy_service_owned_migrations_are_supported_without_root_owner_mock(self):
  with patch.object(r,'root_owned',lambda p:not (p==r.MIGRATIONS or p.parent==r.MIGRATIONS)):
   p=self.f.plan();self.assertEqual(self.f.invoke(p)['status'],'ready')
   self.f.mutations=True;result=self.f.invoke(p,'apply');self.assertEqual(result['status'],'pending_browser',result)
   self.assertEqual(self.f.invoke(p,'finish',True)['status'],'complete')
 def test_foreign_migration_owner_refuses_before_any_write(self):
  with patch.object(r.pwd,'getpwnam',lambda _:types.SimpleNamespace(pw_uid=9876,pw_gid=9876,pw_dir=str(self.f.root))):
   self.assertEqual(self.f.observe()['diagnostic']['code'],'unsafe_migrations_directory');self.assertFalse(r.ROOT.exists())
 def test_group_or_world_writable_migration_directory_is_never_adoptable(self):
  for mode in (0o775,0o777):
   r.MIGRATIONS.chmod(mode)
   self.assertEqual(self.f.observe()['diagnostic']['code'],'unsafe_migrations_directory');self.assertFalse(r.ROOT.exists())
  r.MIGRATIONS.chmod(0o755)
 def test_legacy_permission_rule_does_not_apply_to_keys_or_config(self):
  with patch.object(r,'root_owned',lambda p:p!=r.KEY):
   self.assertEqual(self.f.observe()['diagnostic']['code'],'existing_key_metadata_refused')
  r.MIGRATIONS.joinpath('1788084800_reviewed_actions.js').chmod(0o666)
  self.assertEqual(self.f.observe()['diagnostic']['code'],'unsafe_installed_file')
 def test_complete_two_different_features_and_third_off_without_engine_edit(self):
  engine=sha((HERE/'delivery-runner-v4.py').read_bytes());before=self.f.db.read_bytes();self.f.mutations=True;plans=[]
  for feature,enabled,identity in [('notes',True,'fixture-notes'),('capture',False,'fixture-capture-off'),('capture',True,'fixture-capture-on'),('notes',False,'fixture-notes-off')]:
   p=self.f.plan(feature,enabled,identity);plans.append(p);self.assertEqual(self.f.invoke(p)['status'],'ready')
   result=self.f.invoke(p,'apply');self.assertEqual(result['status'],'pending_browser',result)
   self.assertEqual(self.f.state('mimirelation-restic-backup.timer'),'inactive')
   self.assertFalse(r.head_path().exists() and json.loads(r.head_path().read_text())['planSha256']==p['planSha256'])
   done=self.f.invoke(p,'finish',True);self.assertEqual(done['status'],'complete',done)
   self.assertEqual(self.f.observe()['state']['flags'][feature],enabled)
   self.assertEqual(self.f.invoke(p,'status')['status'],'complete')
  self.assertEqual(engine,sha((HERE/'delivery-runner-v4.py').read_bytes()));self.assertEqual(before,self.f.db.read_bytes())
  self.assertEqual(self.f.calls.count('fictional_provider'),2)
  for p in plans:self.assertEqual(self.f.invoke(p,'status')['status'],'complete')
 def test_source_refresh_preserves_flags_db_and_requires_new_source_and_browser(self):
  self.f.mutations=True;p=self.f.plan();self.assertEqual(self.f.invoke(p,'apply')['status'],'pending_browser');self.assertEqual(self.f.invoke(p,'finish',True)['status'],'complete')
  old=json.loads(p['plan']);db=self.f.db.read_bytes()
  noop=self.f.plan(identity='fixture-noop');self.assertEqual(self.f.invoke(noop)['diagnostic']['code'],'refresh_source_unchanged')
  file=self.f.repo/'server/chat/notes.mjs';file.write_text('fictional reviewed clarification correction');self.f.source['server/chat/notes.mjs']=sha(file.read_bytes())
  refresh=self.f.plan(identity='fixture-refresh');before=self.f.observe()['state']['flags'];self.assertEqual(self.f.invoke(refresh)['status'],'ready')
  pending=self.f.invoke(refresh,'apply');self.assertEqual(pending['status'],'pending_browser',pending);self.assertEqual(r.observed_state()['flags'],before)
  self.assertEqual(self.f.invoke(refresh,'finish')['diagnostic']['code'],'browser_proof_required');self.assertEqual(self.f.invoke(refresh,'finish',True)['status'],'complete')
  self.assertEqual(self.f.observe()['state']['flags'],before);self.assertEqual(db,self.f.db.read_bytes());self.assertEqual(self.f.calls.count('fictional_provider'),2)
  self.assertEqual(self.f.invoke(p,'status')['status'],'complete')
 def test_refresh_off_or_initial_adoption_is_refused(self):
  p=self.f.plan('capture',True)
  with self.assertRaisesRegex(ValueError,'refresh_requires_enabled_head'):self.f.invoke(p)
  self.f.mutations=True;q=self.f.plan();self.f.invoke(q,'apply');self.f.invoke(q,'finish',True)
  off=self.f.plan('patch',False,identity='fixture-off-refresh')
  with self.assertRaisesRegex(ValueError,'refresh_requires_enabled_head'):self.f.invoke(off)
 def test_late_configuration_drift_refuses_before_stop(self):
  p=self.f.plan();r.ENV.write_text(r.ENV.read_text().replace('MIMIRELATION_CAPTURE=1','MIMIRELATION_CAPTURE=0'))
  self.f.mutations=True;result=self.f.invoke(p,'apply');self.assertEqual(result['status'],'refused');self.assertNotIn('stop:mimirelation.service',self.f.calls)
 def test_unknown_override_cannot_be_blessed_by_observation(self):
  self.f.fault='override';result=self.f.observe();self.assertEqual(result['diagnostic']['code'],'unreviewed_service_override');self.assertFalse(r.ROOT.exists())
 def test_provider_failure_and_claimed_pb_connection_refuse_before_stop(self):
  for fault in ('provider','pb'):
   with self.subTest(fault=fault):
    f=Fixture()
    try:
     p=f.plan(identity='fixture-'+fault);f.mutations=True;f.fault=fault;result=f.invoke(p,'apply')
     self.assertEqual(result['status'],'refused_before_stop');self.assertNotIn('stop:mimirelation.service',f.calls)
     self.assertEqual(f.invoke(p)['diagnostic']['code'],'execution_already_exists_status_only')
    finally:f.close()
 def test_provider_refusal_allows_new_reviewed_intent_not_replay(self):
  p=self.f.plan();self.f.mutations=True;self.f.fault='provider';self.f.invoke(p,'apply');self.f.fault=None
  new=self.f.plan(identity='fixture-new-reviewed');self.assertEqual(self.f.invoke(new)['status'],'ready')
 def test_snapshot_failure_restores_exact_current_configuration_not_historical_100(self):
  p=self.f.plan();before=r.ENV.read_bytes();db=self.f.db.read_bytes();self.f.mutations=True;self.f.fault='snapshot'
  result=self.f.invoke(p,'apply');self.assertEqual(result['status'],'rolled_back',result);self.assertEqual(r.ENV.read_bytes(),before);self.assertEqual(self.f.db.read_bytes(),db);self.assertFalse(r.head_path().exists())
 def test_pending_operation_blocks_new_plan_even_if_timer_manually_resumed(self):
  p=self.f.plan();other=self.f.plan('query',True,'fixture-competing');self.f.mutations=True;self.f.invoke(p,'apply');self.f.units['mimirelation-restic-backup.timer']='active'
  self.assertEqual(self.f.invoke(other)['diagnostic']['code'],'unfinished_execution_status_only')
 def test_finish_requires_browser_and_unchanged_key_metadata(self):
  p=self.f.plan();self.f.mutations=True;self.f.invoke(p,'apply')
  self.assertEqual(self.f.invoke(p,'finish')['diagnostic']['code'],'browser_proof_required');self.assertFalse(r.head_path().exists())
  r.KEY.write_text('FICTIONAL REPLACEMENT LONGER');self.assertEqual(self.f.invoke(p,'finish',True)['diagnostic']['code'],'finish_invariant_drift');self.assertFalse(r.head_path().exists())
 def test_lost_completion_receipt_stays_finishing_status_only(self):
  p=self.f.plan();self.f.mutations=True;self.f.invoke(p,'apply');self.f.fault='complete_receipt'
  self.assertEqual(self.f.invoke(p,'finish',True)['status'],'refused');self.assertEqual(self.f.invoke(p,'status')['status'],'finishing');self.assertFalse(r.head_path().exists())
  self.assertEqual(self.f.invoke(p,'finish',True)['diagnostic']['code'],'finish_state_status_only')
 def test_lost_head_publication_never_claims_complete(self):
  p=self.f.plan();self.f.mutations=True;self.f.invoke(p,'apply');original=r.atomic_config
  def lost(path,text):
   if path==r.head_path():raise OSError('PRIVATE HEAD FAILURE')
   original(path,text)
  with patch.object(r,'atomic_config',lost):self.assertEqual(self.f.invoke(p,'finish',True)['status'],'refused')
  self.assertEqual(self.f.invoke(p,'status')['status'],'unknown')
  self.assertEqual(self.f.invoke(self.f.plan('query',True,identity='fixture-next'))['diagnostic']['code'],'head_missing_status_only')
 def test_stale_head_and_missing_installed_migration_refuse(self):
  p=self.f.plan();self.f.mutations=True;self.f.invoke(p,'apply');self.f.invoke(p,'finish',True);new=self.f.plan('query',True,'fixture-query')
  head=json.loads(r.head_path().read_text());head['stateSha256']='0'*64;r.head_path().write_text(r.canonical(head))
  self.assertEqual(self.f.invoke(new)['diagnostic']['code'],'head_identity_refused')
 def test_integrated_provider_code_is_bounded_without_another_tool(self):
  p=self.f.plan();self.f.mutations=True;self.f.fault='network'
  result=self.f.invoke(p,'apply');self.assertEqual(result['diagnostic']['code'],'provider_network_failed');self.assertNotIn('stop:mimirelation.service',self.f.calls)
 def test_key_drift_during_stop_never_restarts_an_unverified_profile(self):
  p=self.f.plan();self.f.mutations=True;self.f.fault='key_drift'
  result=self.f.invoke(p,'apply');self.assertEqual(result['status'],'held_closed');self.assertNotIn('start:mimirelation.service',self.f.calls)
 def test_observer_rejects_installation_symlink_before_any_secret_read(self):
  p=self.f.repo/'package.json';p.unlink();p.symlink_to(r.KEY);original=Path.read_bytes
  def guarded(path):
   if path.resolve()==r.KEY:raise AssertionError('secret read through symlink')
   return original(path)
  with patch.object(Path,'read_bytes',guarded):self.assertEqual(self.f.observe()['diagnostic']['code'],'symlink_path_refused')
 def test_schema_unique_index_is_an_invariant_not_an_adoptable_baseline(self):
  with closing(sqlite3.connect(self.f.db)) as db:db.execute('DROP INDEX idx_relation_operations_key');db.commit()
  result=self.f.observe();self.assertEqual(result['diagnostic']['code'],'action_unique_index_missing');self.assertFalse(r.ROOT.exists())
 def test_package_drift_is_not_an_implicit_install(self):
  p=self.f.plan();(self.f.repo/'package.json').write_text('{}');self.assertEqual(self.f.invoke(p)['diagnostic']['code'],'reviewed_source_drift');self.assertNotIn('fictional_provider',self.f.calls)
 def test_timeout_and_symlink_diagnostic_never_leak_private_message(self):
  self.f.fault='timeout';result=self.f.observe();self.assertEqual(result['diagnostic']['kind'],'TimeoutError');self.assertNotIn('PRIVATE',json.dumps(result))
  self.f.fault=None;r.ENV.unlink();r.ENV.symlink_to(self.f.root/'missing')
  self.assertEqual(self.f.observe()['status'],'refused')
 def test_plan_extra_fields_multiple_flags_noop_and_v1_refused(self):
  p=self.f.plan()
  for change in ({'host':'other'},{'shell':'id'},{'version':1},{'after':{f:True for f in r.FEATURES}},{'provider':'none'}):
   data=json.loads(p['plan']);data.update(change);raw=r.canonical(data)
   with self.assertRaises(ValueError):self.f.invoke({**p,'plan':raw,'planSha256':sha(raw.encode())})
if __name__=='__main__':unittest.main()
