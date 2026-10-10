#!/usr/bin/env python3
"""Fixed-target read-only diagnostic. Only the immutable chat preflight runs.
No activate/finish, credentials, repair, changes to existing receipts or retries.
"""
import base64
import hashlib
import json
import re
import types

JOB_SHA='eff95f04d3a2904244ac6eeb7cd82f373f18b310728d3e3258f31e83fd8d8e05'
MANIFEST_SHA='0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688'


def main(payload):
    if set(payload) != {'job','helper','manifest'}:
        raise ValueError()
    code=base64.b64decode(payload['job'],validate=True)
    if hashlib.sha256(code).hexdigest()!=JOB_SHA or hashlib.sha256(payload['manifest'].encode()).hexdigest()!=MANIFEST_SHA:
        raise ValueError()
    module=types.ModuleType('readonly_chat99_diagnostic')
    module.__dict__['APPROVED_MANIFEST_SHA']=MANIFEST_SHA
    exec(compile(code,'immutable-chat99-preflight','exec'),module.__dict__)
    try:
        result=module.main({'helper':payload['helper'],'manifest':payload['manifest'],'phase':'preflight'})
        return {'status':'preflight_ready','target':'jasmine','ctid':157,'readOnly':True}
    except Exception as error:
        reason='unexpected_preflight_exception'
        if module.H and isinstance(error,module.H.Refused) and len(error.args)==1 and re.fullmatch('[a-z_]{1,100}',str(error.args[0])):
            reason=error.args[0]
        # Exception TYPE only for programming faults, never messages/paths/values.
        kind=type(error).__name__ if type(error).__name__ in {'KeyError','AttributeError','TypeError','ValueError','FileNotFoundError','PermissionError','OperationalError','Refused'} else 'OtherError'
        result={'status':'refused','target':'jasmine','ctid':157,'readOnly':True,'reason':reason,'kind':kind}
        if reason=='reviewed_source_drift':
            mismatches=[]
            for name,digest in module.H.SOURCE.items():
                p=module.H.REPO/name
                if any(part.is_symlink() for part in (p,*p.parents)) or not p.is_file() or hashlib.sha256(p.read_bytes()).hexdigest()!=digest:
                    mismatches.append(name)
            result['sourceMismatches']=mismatches
        return result


if __name__=='__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD',{}))))
    except Exception:
        print(json.dumps({'status':'refused','target':'jasmine','ctid':157,'readOnly':True,'reason':'diagnostic_input_refused','kind':'OtherError'}))
