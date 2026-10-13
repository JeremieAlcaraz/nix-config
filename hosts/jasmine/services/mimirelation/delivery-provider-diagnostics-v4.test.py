import base64, importlib.util, json, subprocess, types, unittest
from pathlib import Path
HERE=Path(__file__).parent
spec=importlib.util.spec_from_file_location('diag',HERE/'delivery-provider-diagnostics-v4.py');d=importlib.util.module_from_spec(spec);spec.loader.exec_module(d)
spec=importlib.util.spec_from_file_location('fixtures',HERE/'delivery-runner-v4.test.py');fixtures=importlib.util.module_from_spec(spec);spec.loader.exec_module(fixtures)
def completed(data):return types.SimpleNamespace(stdout=json.dumps(data).encode(),stderr=b'',returncode=0)
def failure():return dict(ok=False,fictional=True,pocketbaseConnected=False,effects=False,code='acceptance_contract_failed',diagnostic=dict(kind='acceptance',code='notes_fields_mismatch',step='field_validation',caseNumber=1,errorTypes=['Error'],technicalCodes=[],assertions=dict(bodyMatches=False,targetMatches=True)))
class Tests(unittest.TestCase):
 def test_bounded_assertions_no_payloads(self):
  result=d.classify(completed(failure()));self.assertEqual(result['code'],'notes_fields_mismatch');self.assertEqual(result['assertions'],dict(bodyMatches=False,targetMatches=True))
  bad=failure();bad['diagnostic']['body']='PRIVATE';self.assertEqual(d.classify(completed(bad))['code'],'diagnostic_report_unavailable')
 def test_full_refused_receipt_gate_source_graph_and_no_mutation(self):
  f=fixtures.Fixture();self.addCleanup(f.close);p=f.plan();f.mutations=True;f.fault='provider';f.invoke(p,'apply');f.fault=None
  original=fixtures.r.checked_file(fixtures.r.work()/'receipt.json');db=f.db.read_bytes();before=list(f.calls)
  class Proxy:
   def main(self,payload):return fixtures.r.main(payload,f)
   def __getattr__(self,name):return getattr(fixtures.r,name)
  payload=dict(runner=base64.b64encode((HERE/'delivery-runner-v4.py').read_bytes()).decode(),payload={**p,'phase':'status'},diagnosticSource=p['source'],diagnosticSourceSha256=fixtures.sha(p['source'].encode()))
  commands=[]
  def run(args,**kwargs):commands.append(args);return completed(failure())
  result=d.main(payload,runner_factory=Proxy,run=run)
  self.assertEqual(result['code'],'notes_fields_mismatch');self.assertEqual(original,fixtures.r.checked_file(fixtures.r.work()/'receipt.json'));self.assertEqual(db,f.db.read_bytes())
  self.assertEqual(f.calls.count('stop:mimirelation.service'),before.count('stop:mimirelation.service'));self.assertEqual(commands[0][-2:],['--feature=notes','--diagnostic-details'])
 def test_no_success_claim_from_failed_or_pb_connected_report(self):
  for update in ({'pocketbaseConnected':True},{'effects':True},{'fictional':False}):
   data=failure();data.update(update);self.assertEqual(d.classify(completed(data))['code'],'diagnostic_report_unavailable')
 def test_success_is_current_only_not_historical_cause(self):
  result=d.classify(completed(dict(ok=True,fictional=True,pocketbaseConnected=False,effects=False,cases=2)))
  self.assertEqual(result['code'],'passed_now');self.assertFalse(result['historicalCauseProven'])
if __name__=='__main__':unittest.main()
