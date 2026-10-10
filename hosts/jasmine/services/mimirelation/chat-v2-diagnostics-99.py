#!/usr/bin/env python3
"""Read-only v2 preflight diagnosis. No mutation phase, traceback text or locals."""
import base64
import hashlib
import json
import re
import types

JOB_SHA = 'e69f855213d2167aca83ee1e8482398671144cf60c770ece2ce1c34030215331'
MANIFEST_SHA = '0e4cdbfdb4c7fc778c276093aefbbf582bc3d5a33bd73f1554c5c39d7baa9688'
KINDS = {'Refused', 'TimeoutError', 'URLError', 'ConnectionRefusedError', 'ConnectionResetError', 'IncompleteRead', 'KeyError', 'AttributeError', 'TypeError', 'ValueError', 'FileNotFoundError', 'PermissionError', 'OperationalError', 'NameError', 'OSError'}
FUNCTIONS = {'main', 'preflight', 'verify_chat_off', 'current_actions', 'verify_source', 'verify_secure_profile', 'verify_stage', 'request', 'run', 'state', 'no_symlink', 'require', 'db_open'}


def result(status, **fields):
    return dict(status=status, target='jasmine', ctid=157, readOnly=True, **fields)


def failure(error, helper=None):
    # Only static code coordinates; never format exception, traceback or locals.
    kind = type(error).__name__
    reason = 'unexpected_preflight_exception'
    if helper and isinstance(error, helper.Refused) and len(error.args) == 1:
        value = error.args[0]
        if isinstance(value, str) and re.fullmatch('[a-z_]{1,100}', value):
            reason = value
    frames = []
    tb = error.__traceback__
    while tb:
        code = tb.tb_frame.f_code
        unit = {'immutable-chat99-v2': 'job', 'chat99_inert_utilities': 'helper'}.get(code.co_filename)
        if unit and code.co_name in FUNCTIONS:
            frames.append(dict(unit=unit, function=code.co_name, line=tb.tb_lineno))
        tb = tb.tb_next
    return result('refused', reason=reason, kind=kind if kind in KINDS else 'OtherError', frames=frames[-12:])


def main(payload):
    if set(payload) != {'job', 'helper', 'manifest'}:
        raise ValueError()
    code = base64.b64decode(payload['job'], validate=True)
    if hashlib.sha256(code).hexdigest() != JOB_SHA or hashlib.sha256(payload['manifest'].encode()).hexdigest() != MANIFEST_SHA:
        raise ValueError()
    module = types.ModuleType('readonly_chat99_v2')
    module.APPROVED_MANIFEST_SHA = MANIFEST_SHA
    exec(compile(code, 'immutable-chat99-v2', 'exec'), module.__dict__)
    try:
        module.main({'helper': payload['helper'], 'manifest': payload['manifest'], 'phase': 'preflight'})
        return result('preflight_ready')
    except Exception as error:
        return failure(error, module.H)


if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception:
        print(json.dumps(result('refused', reason='diagnostic_input_refused', kind='OtherError', frames=[])))
