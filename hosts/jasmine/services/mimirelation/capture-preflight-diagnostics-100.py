#!/usr/bin/env python3
"""Fixed readonly diagnosis of immutable #100 preflight, no messages or locals."""
import base64, hashlib, json, re, types
JOB_SHA='2483fd70e47a425e63c52dce67eda73f2c86c3581d77102cea2406b9cb0d20bf'
MANIFEST_SHA='979478a2b043ef784f86de7918795a6164558d26d57724cd74713527301c52b1'
KINDS={'Refused','TimeoutError','URLError','ConnectionRefusedError','ConnectionResetError','IncompleteRead','KeyError','AttributeError','TypeError','ValueError','FileNotFoundError','PermissionError','OperationalError','NameError','OSError'}
FUNCTIONS={'main','preflight','configuration','verify_old_stage','verify_source','verify_secure_profile','verify_stage','request','run','state','no_symlink','require','db_open'}
def result(status,**fields):return dict(status=status,target='jasmine',ctid=157,readOnly=True,**fields)
def failure(error,helper=None):
    kind=type(error).__name__;reason='unexpected_preflight_exception'
    if helper and isinstance(error,getattr(helper,'Refused',())) and len(error.args)==1:
        value=error.args[0]
        if isinstance(value,str) and re.fullmatch('[a-z_]{1,100}',value):reason=value
    frames=[];tb=error.__traceback__
    while tb:
        code=tb.tb_frame.f_code
        unit={'immutable-capture100':'job','capture100_utilities':'helper'}.get(code.co_filename)
        if unit and code.co_name in FUNCTIONS:frames.append(dict(unit=unit,function=code.co_name,line=tb.tb_lineno))
        tb=tb.tb_next
    return result('refused',reason=reason,kind=kind if kind in KINDS else 'OtherError',frames=frames[-12:])
def main(payload):
    if set(payload)!={'job','helper','manifest','oldManifest'}:raise ValueError()
    code=base64.b64decode(payload['job'],validate=True)
    if hashlib.sha256(code).hexdigest()!=JOB_SHA or hashlib.sha256(payload['manifest'].encode()).hexdigest()!=MANIFEST_SHA:raise ValueError()
    module=types.ModuleType('readonly_capture100');module.APPROVED_MANIFEST_SHA=MANIFEST_SHA
    exec(compile(code,'immutable-capture100','exec'),module.__dict__)
    try:
        module.main({'helper':payload['helper'],'manifest':payload['manifest'],'oldManifest':payload['oldManifest'],'phase':'preflight'})
        return result('preflight_ready')
    except Exception as error:return failure(error,module.H)
if __name__=='__main__':
    try:print(json.dumps(main(globals().get('APPROVED_PAYLOAD',{}))))
    except Exception:print(json.dumps(result('refused',reason='diagnostic_input_refused',kind='OtherError',frames=[])))
