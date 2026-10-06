#!/usr/bin/env python3
"""A/B Whisper ponctuel #850 : quatre appels max, deux anciens fixtures autorisés.

Plan sans credentials/réseau ; run avec confirmation SHA, clé audio-only existante
lue en mémoire, endpoint fixe, zéro retry. Aucun opt-in ni maître personnel.
Transcripts conservés seulement en fichier privé /tmp, jamais dans stdout.
"""
import argparse
import hashlib
import importlib.util
import json
from pathlib import Path
import shlex
import sys
import tempfile
import time
import types
import urllib.error
import urllib.request
import uuid

if "CONTROL" not in globals():
    spec = importlib.util.spec_from_file_location("stt_control", Path(__file__).with_name("configure-stt-vocabulary.py"))
    CONTROL = importlib.util.module_from_spec(spec); spec.loader.exec_module(CONTROL)
c = CONTROL
RUNTIME = Path('/root/.local/state/hermes-runtime')
SOURCE = Path('/root/c/hermes-agent')
RESULTS_DIR = Path('/tmp')
AUDIO = [
    ('before', Path('/root/.local/state/hermes-runtime.previous-842/audio_cache/audio_527558bd390c.ogg')),
    ('after', RUNTIME/'cache/audio/audio_4d6294d11ad8.ogg'),
]


def prepare(release_id):
    import av
    c.native_contract(SOURCE)
    raw, config = c.load_config(RUNTIME)
    c.require_exclusive_config_hooks(config)
    release = c.installed_release(RUNTIME, release_id)
    document = c.yaml.safe_load((release/'plugin/vocabulary/dictionary.example.yaml').read_text())
    document['terms'].append({'id':'sony','canonical':'Sony','aliases':[],'profiles':['common'],
                             'priority':90,'pinned':False,'status':'active','source':'manual'})
    dictionary = c.yaml.safe_dump(document, allow_unicode=True).encode()
    base = config['stt'].get('prompt') or ''
    with tempfile.TemporaryDirectory(prefix='stt-850-ab-') as folder:
        path = Path(folder)/'dictionary.yaml'; c.atomic(path,dictionary,replace=False)
        result = c.subprocess.run([str(release/'.venv/bin/python'),'-I','-B',str(release/'plugin/bridge.py')],
                                 input=json.dumps({'dictionary_path':str(path),'base_prompt':base}).encode(),
                                 capture_output=True,env=c.PRIVATE_ENV,timeout=5)
        if result.returncode: raise c.SafetyError('compiler_failed')
        compiled = json.loads(result.stdout)
    if not 0 < compiled['tokens'] <= 223 or len(compiled['prompt']) > 896 or compiled['selected_count'] < 1:
        raise c.SafetyError('compiled_budget_invalid')
    inputs = []
    for label,path in AUDIO:
        if path.is_symlink() or not path.is_file() or not 1000 < path.stat().st_size < 25000000:
            raise c.SafetyError('previously_authorized_audio_missing_or_invalid')
        with av.open(str(path)) as audio:
            duration = audio.duration/av.time_base if audio.duration is not None else 0
        if not 0 < duration <= 120: raise c.SafetyError('audio_duration_over_limit')
        inputs.append({'case':label,'audio_sha':c.sha(path.read_bytes()),'duration_seconds':round(duration,6)})
    plan = {'release_id':release_id,'config_sha':c.sha(raw),'dictionary_sha':c.sha(dictionary),
            'base_prompt_sha':c.sha(base.encode()),'compiled_prompt_sha':c.sha(compiled['prompt'].encode()),
            'provider':'openai','model':'whisper-1','language':'fr','inputs':inputs,'max_requests':4,
            'max_uploaded_seconds':480,'published_usd_per_minute':0.006,'max_estimated_usd':0.048,
            'compiled_tokens':compiled['tokens'],'compiled_characters':len(compiled['prompt']),
            'selected_count':compiled['selected_count'],'personal_master_created':False}
    plan_id = c.sha(json.dumps(plan,sort_keys=True).encode())
    return plan,plan_id,base,compiled['prompt']


def read_audio_key():
    path = RUNTIME/'.env'
    if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o077:
        raise c.SafetyError('private_audio_credential_file_required')
    with path.open() as stream:
        for line in stream:
            if line.startswith('VOICE_TOOLS_OPENAI_KEY='):
                values = shlex.split(line.split('=',1)[1].strip())
                if len(values)==1 and values[0].startswith('sk-') and not any(x.isspace() for x in values[0]):
                    return values[0]
    raise c.SafetyError('audio_only_key_missing')


def request_transcription(key,audio,prompt):
    boundary='stt-850-'+uuid.uuid4().hex
    chunks=[]
    for name,value in {'model':'whisper-1','language':'fr','response_format':'json','prompt':prompt}.items():
        chunks.append((f'--{boundary}\r\nContent-Disposition: form-data; name="{name}"\r\n\r\n{value}\r\n').encode())
    chunks.extend([(f'--{boundary}\r\nContent-Disposition: form-data; name="file"; filename="voice.ogg"\r\nContent-Type: audio/ogg\r\n\r\n').encode(),audio,f'\r\n--{boundary}--\r\n'.encode()])
    request=urllib.request.Request('https://api.openai.com/v1/audio/transcriptions',data=b''.join(chunks),
        headers={'Authorization':'Bearer '+key,'Content-Type':'multipart/form-data; boundary='+boundary},method='POST')
    started=time.monotonic()
    with urllib.request.urlopen(request,timeout=90) as response: payload=json.loads(response.read())
    if not isinstance(payload.get('text'),str): raise c.SafetyError('invalid_api_response')
    return {'text':payload['text'],'elapsed_seconds':round(time.monotonic()-started,3)}


def run(plan,plan_id,base,compiled,confirmation):
    if confirmation != 'WHISPER-AB:'+plan_id: raise c.SafetyError('exact_plan_confirmation_required')
    output=RESULTS_DIR/('hermes-stt-850-ab-'+plan_id+'.json')
    if output.exists() or output.is_symlink(): raise c.SafetyError('results_exist_no_automatic_retry')
    key=read_audio_key()
    results={'plan':plan,'results':[]}
    c.atomic(output,json.dumps(results).encode(),replace=False)
    for (label,path),expected in zip(AUDIO,plan['inputs']):
        audio=path.read_bytes()
        if c.sha(audio)!=expected['audio_sha']: raise c.SafetyError('audio_changed_after_plan')
        for variant,prompt in [('static',base),('vocabulary',compiled)]:
            item={'case':label,'variant':variant}
            try: item.update(request_transcription(key,audio,prompt)); item['success']=True
            except urllib.error.HTTPError as exc: item.update(success=False,http_status=exc.code)
            except Exception: item.update(success=False,error='request_failed_no_private_details')
            results['results'].append(item)
            c.atomic(output,json.dumps(results,ensure_ascii=False).encode(),replace=True)
            if not item['success']: raise c.SafetyError('request_failed_stopped_no_retry')
    key=None
    summaries=[]
    for label,_ in AUDIO:
        a,b=[x for x in results['results'] if x['case']==label]
        summaries.append({'case':label,'identical_transcript':a['text']==b['text'],
                          'static_latency_seconds':a['elapsed_seconds'],'vocabulary_api_latency_seconds':b['elapsed_seconds'],
                          'static_terms':{t:t.casefold() in a['text'].casefold() for t in ('Notion','Tasks','Sony')},
                          'vocabulary_terms':{t:t.casefold() in b['text'].casefold() for t in ('Notion','Tasks','Sony')}})
    return {'plan_id':plan_id,'requests_completed':len(results['results']),'cases':summaries,
            'estimated_usd':round(sum(x['duration_seconds'] for x in plan['inputs'])*2/60*0.006,6),
            'private_results_path':str(output),'activation_done':False,'restart_done':False}


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('action',choices=['plan','run','review']);parser.add_argument('--release-id',required=True);parser.add_argument('--confirm')
    args=parser.parse_args()
    try:
        if args.action == 'review':
            confirmation = args.confirm or ''
            plan_id = confirmation.removeprefix('WHISPER-AB:')
            if confirmation != 'WHISPER-AB:'+plan_id or len(plan_id) != 64 or any(x not in '0123456789abcdef' for x in plan_id):
                raise c.SafetyError('exact_plan_confirmation_required')
            path = RESULTS_DIR/('hermes-stt-850-ab-'+plan_id+'.json')
            if path.is_symlink() or path.stat().st_mode & 0o077: raise c.SafetyError('private_results_required')
            result = json.loads(path.read_text())
            if result['plan']['release_id'] != args.release_id: raise c.SafetyError('results_release_mismatch')
            print(json.dumps(result,ensure_ascii=False)); return 0
        plan,plan_id,base,compiled=prepare(args.release_id)
        result={'plan':plan,'plan_id':plan_id,'no_api_calls':True} if args.action=='plan' else run(plan,plan_id,base,compiled,args.confirm)
        print(json.dumps(result,ensure_ascii=False))
    except Exception as exc:
        code=str(exc) if isinstance(exc,c.SafetyError) else 'operation_failed_no_private_details'
        print(json.dumps({'success':False,'code':code}),file=sys.stderr);return 2
    return 0

if __name__=='__main__': sys.exit(main())
