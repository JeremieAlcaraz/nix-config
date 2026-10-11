import importlib.util, unittest
from pathlib import Path
from types import SimpleNamespace
from unittest.mock import patch
spec=importlib.util.spec_from_file_location('capture100',Path(__file__).with_name('capture-rollout-100.py'))
job=importlib.util.module_from_spec(spec);spec.loader.exec_module(job)
class Refused(Exception):pass
def require(value,code):
 if not value:raise Refused(code)
class Tests(unittest.TestCase):
 def test_old_stage_uses_original_manifest_and_restores_current_even_on_failure(self):
  current={'new':'digest'};old={'old':'digest'};seen=[]
  def verify():seen.append(job.H.SOURCE);raise Refused('drift')
  with patch.object(job,'H',SimpleNamespace(SOURCE=current,verify_stage=verify)),patch.object(job,'OLD_SOURCE',old):
   with self.assertRaises(Refused):job.verify_old_stage()
   self.assertEqual(seen,[old]);self.assertIs(job.H.SOURCE,current)
 def test_new_hooks_are_explicit_and_domain_is_not_overridable(self):
  with patch.object(job,'H',SimpleNamespace(SOURCE={'actions/pb_hooks/repository.cjs':'x','server/actions/domain.cjs':'y'},require=require)):
   self.assertEqual(job.hook_sources(),{'repository.cjs':'actions/pb_hooks/repository.cjs','domain.cjs':'server/actions/domain.cjs'})
   job.H.SOURCE['actions/pb_hooks/domain.cjs']='z'
   with self.assertRaises(Refused):job.hook_sources()
 def test_safe_reason_never_exports_raw_messages(self):
  with patch.object(job,'H',SimpleNamespace(Refused=Refused)):
   self.assertEqual(job.safe_reason(Refused('backup_race')),'backup_race')
   for e in (Refused('secret token value'),RuntimeError('private data'),Refused('x','y')):self.assertEqual(job.safe_reason(e),'capture_job_uncategorized_failure')
 def test_fixed_destinations_and_no_install_or_migration_or_key_provision(self):
  text=Path(__file__).with_name('capture-rollout-100.py').read_text()
  self.assertEqual(str(job.STAGE),'/var/lib/mimirelation/capture-100/hooks')
  for forbidden in ['H.NPM','npm ci','provision_key','credential','H.DATA.rename','H.validate_schema(']:self.assertNotIn(forbidden,text)
  self.assertLess(text.index("'synthetic_capture_acceptance',timeout"),text.index("H.ctl('stop',H.TIMER);H.require"))
  self.assertLess(text.index("'isolated_restore',env"),text.index('STAGE.parent.mkdir'))
  self.assertNotIn('db.execute(',text[text.index('def rollback'):text.index('def activate')])
if __name__=='__main__':unittest.main()
