import importlib.util,json,subprocess,types,unittest,base64,hashlib
from pathlib import Path
spec=importlib.util.spec_from_file_location('diagnostic',Path(__file__).with_name('delivery-provider-diagnostics-v2.py'));d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
class Tests(unittest.TestCase):
 def result(self,doc,exit=1,err=b'PRIVATE KEY'):
  if isinstance(doc.get('diagnostic'),dict):doc['diagnostic'].update(step='provider_stream',caseNumber=1,errorTypes=['TypeError'],technicalCodes=[])
  return types.SimpleNamespace(stdout=json.dumps(doc).encode(),stderr=err,returncode=exit)
 def test_codes_redaction(self):
  for code in d.CODES:
   r=d.classify(self.result(dict(ok=False,fictional=True,pocketbaseConnected=False,diagnostic=dict(kind='acceptance',code=code))))
   self.assertEqual(r['code'],code);self.assertNotIn('PRIVATE',json.dumps(r));self.assertFalse(r['activationAttempted'])
 def test_pass_not_historical_diagnosis(self):
  r=d.classify(self.result(dict(ok=True,fictional=True,pocketbaseConnected=False,cases=2),0));self.assertEqual(r['code'],'passed_now');self.assertFalse(r['historicalCauseProven'])
 def test_invalid_json_suppression(self):
  for doc in [{'key':'SECRET'},dict(ok=False,fictional=True,pocketbaseConnected=False,diagnostic=dict(kind='acceptance',code='SECRET')),dict(ok=True,fictional=True,pocketbaseConnected=False,cases=2,extra='SECRET')]:
   self.assertEqual(d.classify(self.result(doc))['code'],'diagnostic_report_unavailable')
  self.assertEqual(d.classify(types.SimpleNamespace(stdout=b'x'*17000,stderr=b'',returncode=1))['code'],'diagnostic_output_refused')
 def test_static_startup(self):
  for stderr,code in [(b'SyntaxError: module does not provide an export named PRIVATE','sdk_export_unavailable'),(b'ERR_MODULE_NOT_FOUND PRIVATE','sdk_module_unavailable'),(b'SyntaxError: PRIVATE','runtime_syntax_failure')]:
   self.assertEqual(d.classify(types.SimpleNamespace(stdout=b'',stderr=stderr,returncode=1))['code'],code)
 def test_full_readonly_scope_and_gate(self):
  calls=[];runner=Path(__file__).with_name('delivery-runner-v1.py').read_bytes();digest='a'*64;source='b'*64
  h=types.SimpleNamespace(NODE='/fixed/node',REPO=Path('/srv/mimirelation/repo'),BACKUP='backup',UNIT='unit',TIMER='timer',verify_source=lambda:calls.append('source'),verify_secure_profile=lambda:calls.append('profile'),state=lambda u:'inactive' if u=='backup' else 'active')
  doc=dict(status='refused_before_stop',applicationStopIssued=False,snapshotValidated=False,planSha256=digest,sourceSha256=source,applicationActive=True,timerActive=True,diagnostic={'step':'provider'})
  r=types.SimpleNamespace(SOURCE={d.SCRIPT:'c'*64,'server/chat/runtime.mjs':'d'*64},validate_source=lambda s:None,H=h,KEY=Path('/fixed/key'),PLAN={'sourceSha256':source,'provider':'capture','before':{}},main=lambda p:doc,config=lambda:calls.append('config'),previous=lambda:calls.append('previous'),schema=lambda:calls.append('schema'),frontend_flags=lambda p:calls.append('frontend'))
  raw=json.dumps({**r.SOURCE,d.SCRIPT:'e'*64});payload={'diagnosticSource':raw,'diagnosticSourceSha256':hashlib.sha256(raw.encode()).hexdigest(),'runner':base64.b64encode(runner).decode(),'payload':{'phase':'status','planSha256':digest}}
  def run(command,**kwargs):
   calls.append('provider');self.assertNotIn('shell',kwargs);self.assertFalse(kwargs['check']);self.assertEqual(command[-2:],['/srv/mimirelation/repo/scripts/capture-clover-acceptance.mjs','--diagnostic-details']);return self.result(dict(ok=False,fictional=True,pocketbaseConnected=False,diagnostic={'kind':'provider','code':'provider_auth_refused','httpStatus':401}))
  result=d.main(payload,runner_factory=lambda:r,run=run);self.assertEqual(result['httpStatus'],401);self.assertEqual(calls,['source','profile','config','previous','schema','frontend','provider','source'])
  self.assertEqual(h.SOURCE[d.SCRIPT],'e'*64);self.assertEqual(r.SOURCE[d.SCRIPT],'c'*64)
  original=dict(payload);bad=json.dumps({**r.SOURCE,'server/chat/runtime.mjs':'f'*64});payload.update(diagnosticSource=bad,diagnosticSourceSha256=hashlib.sha256(bad.encode()).hexdigest())
  with self.assertRaises(ValueError):d.main(payload,runner_factory=lambda:r,run=run)
  self.assertEqual(calls.count('provider'),1);payload=original
  doc['applicationStopIssued']=True
  with self.assertRaises(ValueError):d.main(payload,runner_factory=lambda:r,run=run)
  self.assertEqual(calls.count('provider'),1)
if __name__=='__main__':unittest.main()
