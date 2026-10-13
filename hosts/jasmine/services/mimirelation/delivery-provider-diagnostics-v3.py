#!/usr/bin/env python3
"""Fixed Jasmine provider-only diagnosis. Original delivery code/receipts immutable.
No deploy, stop/start, DB, credential values, repair, shell or caller-chosen command.
"""
import base64, hashlib, json, pwd, subprocess, types
RUNNER_SHA='ce12a016fb1bcbe76461ed1694650b15862bae8eeb7ce9bd1c951d5544c59e90'
CODES={'provider_auth_refused','provider_rate_limited','provider_unavailable','provider_request_failed','capture_input_invalid','provider_timeout','capture_tool_missing','capture_fields_mismatch','private_credentials_unavailable','capture_acceptance_failed'}
KINDS={'provider','schema','timeout','acceptance'}
CODES.update({'provider_network_failed','provider_response_invalid','provider_no_output','sdk_contract_failed','sdk_module_unavailable'})
TYPES={'Error','TypeError','SyntaxError','RangeError','AbortError','TimeoutError','AI_APICallError','AI_RetryError','AI_NoOutputGeneratedError','AI_InvalidResponseDataError','AI_JSONParseError','AI_TypeValidationError','AI_InvalidToolInputError','AI_UnsupportedFunctionalityError','AI_InvalidArgumentError','OtherError'}
TECH={'ECONNREFUSED','ECONNRESET','ENOTFOUND','EAI_AGAIN','ETIMEDOUT','CERT_HAS_EXPIRED','UNABLE_TO_VERIFY_LEAF_SIGNATURE','UND_ERR_CONNECT_TIMEOUT','UND_ERR_SOCKET','ERR_MODULE_NOT_FOUND'}
STEPS={'unknown','tool_schema','provider_stream','tool_result','field_validation'}
SCRIPT='scripts/delivery-provider-acceptance.mjs'
CODES.update({'notes_tool_invalid','notes_fields_mismatch','acceptance_contract_failed','acceptance_script_missing'})

def details(diag):
    require(diag.get('step') in STEPS)
    for field,allowed in [('errorTypes',TYPES),('technicalCodes',TECH)]:
        require(isinstance(diag.get(field),list) and len(diag[field])<=4 and all(isinstance(v,str) and v in allowed for v in diag[field]))
    if 'caseNumber' in diag:require(type(diag['caseNumber']) is int and diag['caseNumber'] in (1,2))
    if 'assertions' in diag:require(isinstance(diag['assertions'],dict) and set(diag['assertions'])=={'bodyMatches','targetMatches'} and all(type(v) is bool for v in diag['assertions'].values()))
    return {k:diag[k] for k in ('step','caseNumber','errorTypes','technicalCodes','assertions') if k in diag}

def report(code,**extra):return dict(target='jasmine',ctid=157,code=code,originalAttemptUnchanged=True,activationAttempted=False,**extra)
def require(value):
    if not value:raise ValueError('diagnostic_input_refused')
def classify(completed):
    # Never forward stdout/stderr, messages, paths, stack, model arguments or keys.
    if len(completed.stdout)>16384 or len(completed.stderr)>16384:return report('diagnostic_output_refused')
    try:
        d=json.loads(completed.stdout)
        require(isinstance(d,dict) and set(d)<={'ok','fictional','pocketbaseConnected','effects','code','cases','diagnostic'})
        require(d.get('fictional') is True and d.get('pocketbaseConnected') is False and d.get('effects') is False)
        if d.get('ok') is True:
            require(completed.returncode==0 and set(d)=={'ok','fictional','pocketbaseConnected','effects','cases'} and d['cases']==2)
            return report('passed_now',historicalCauseProven=False,cases=2)
        require(d.get('ok') is False and completed.returncode==0)
        diag=d['diagnostic'];require(isinstance(diag,dict) and set(diag)<={'kind','code','httpStatus','step','caseNumber','errorTypes','technicalCodes','assertions'} and diag.get('kind') in KINDS and diag.get('code') in CODES)
        if 'httpStatus' in diag:require(type(diag['httpStatus']) is int and 400<=diag['httpStatus']<=599)
        return report(diag['code'],kind=diag['kind'],**details(diag),**({'httpStatus':diag['httpStatus']} if 'httpStatus' in diag else {}))
    except (ValueError,KeyError,TypeError):
        # Fixed startup classifications only; raw stderr is discarded.
        err=completed.stderr
        if b'does not provide an export named' in err:return report('sdk_export_unavailable')
        if b'ERR_MODULE_NOT_FOUND' in err or b'MODULE_NOT_FOUND' in err:return report('sdk_module_unavailable')
        if b'SyntaxError:' in err:return report('runtime_syntax_failure')
        if b'PermissionError' in err or b'EACCES' in err:return report('runtime_permission_refused')
        return report('diagnostic_report_unavailable')
def main(p, *, runner_factory=None, run=subprocess.run):
    # Offline test injection exists only as Python arguments, never in payload.
    require(isinstance(p,dict) and set(p)=={'runner','payload','diagnosticSource','diagnosticSourceSha256'})
    code=base64.b64decode(p['runner'],validate=True);require(hashlib.sha256(code).hexdigest()==RUNNER_SHA)
    payload=p['payload'];require(isinstance(payload,dict) and payload.get('phase')=='status' and 'browserPostflightPassed' not in payload)
    r=types.ModuleType('provider_readonly_library') if runner_factory is None else runner_factory()
    if runner_factory is None:exec(compile(code,'delivery-runner-v3','exec'),r.__dict__)
    doc=r.main(payload)
    require(doc.get('status')=='refused_before_stop' and doc.get('applicationStopIssued') is False and doc.get('snapshotValidated') is False)
    require(doc.get('planSha256')==payload['planSha256'] and doc.get('sourceSha256')==r.PLAN['sourceSha256'])
    require(doc.get('applicationActive') is True and doc.get('timerActive') is True)
    require(doc.get('diagnostic',{}).get('step')=='provider' and r.PLAN['provider']=='fictional-v1')
    raw=p['diagnosticSource'];require(isinstance(raw,str) and hashlib.sha256(raw.encode()).hexdigest()==p['diagnosticSourceSha256'])
    source=json.loads(raw);r.validate_source(source)
    require(set(source)==set(r.SOURCE) and SCRIPT in source)
    feature_script='scripts/'+r.PLAN['feature']+'-clover-acceptance.mjs';require(feature_script in source)
    require(all(source[n]==r.SOURCE[n] for n in source if n not in (SCRIPT,feature_script)))
    # Only the reviewed provider-only script may differ from the original source.
    # Original plan/source receipt is never rewritten. No activation needed.
    original_receipt=r.checked_file(r.work()/'receipt.json')
    r.H.SOURCE=source
    # Reuse readonly integrity gates, not apply preflight's ABSENT-destination gate:
    # this workflow explicitly requires an existing refused-before-stop receipt.
    r.H.verify_source();r.H.verify_secure_profile();r.config();r.previous_v2();r.schema();r.frontend_flags(r.PLAN['before'])
    require(r.H.state(r.H.BACKUP)=='inactive')
    account=pwd.getpwnam('mimirelation') if runner_factory is None else types.SimpleNamespace(pw_dir='/nonexistent')
    command=['/usr/sbin/runuser','-u','mimirelation','--','/usr/bin/env','-i','HOME='+account.pw_dir,'PATH=/opt/infra/mimirelation/node/bin:/usr/bin:/bin','CLOVER_API_KEY_FILE='+str(r.KEY),r.H.NODE,str(r.H.REPO/SCRIPT),'--feature='+r.PLAN['feature'],'--diagnostic-details']
    try:result=classify(run(command,cwd=str(r.H.REPO),env={},stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=150,check=False))
    except subprocess.TimeoutExpired:result=report('provider_timeout',kind='timeout')
    r.H.verify_source()  # Post-check drift does not certify or authorize deployment.
    require(r.checked_file(r.work()/'receipt.json')==original_receipt)
    return dict(result,planSha256=payload['planSha256'],sourceSha256=r.PLAN['sourceSha256'],diagnosticSourceSha256=p['diagnosticSourceSha256'],applicationActive=r.H.state(r.H.UNIT)=='active',timerActive=r.H.state(r.H.TIMER)=='active')
if __name__=='__main__':
    try:result=main(globals().get('APPROVED_DIAGNOSTIC',{}))
    except Exception:result=report('diagnostic_gate_refused')
    print(json.dumps(result))
