#!/usr/bin/env python3
"""One-shot blind import of the approved 1Password field into workload SOPS."""
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile

ROOT = Path(__file__).resolve().parents[3]
MANIFEST = ROOT / 'hosts/hyacinth/services/hermes-gateway/secrets/hermes-gateway.yaml'


def capture(command):
    result = subprocess.run(command, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, check=False)
    if result.returncode:
        raise RuntimeError('protected subprocess failed')
    return result.stdout


def main():
    if not os.environ.get('TMUX'):
        print('Import requires the dedicated approved 1Password tmux session', file=sys.stderr)
        return 1
    os.umask(0o077)
    try:
        spec = importlib.util.spec_from_file_location('worker', ROOT / 'hosts/hyacinth/scripts/notion-runtime.py')
        worker = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(worker)
        item = json.loads(capture(['op', 'item', 'get', 'jbeecdn75mbal67ljkhubqi43a',
                                  '--vault', 'Personal', '--account', 'my.1password.eu', '--format', 'json']))
        fields = [f for f in item.get('fields', []) if f.get('id') == 'credential' and f.get('type') == 'CONCEALED']
        if len(fields) != 1:
            raise ValueError('ambiguous field')
        token = worker.validate(fields[0]['value'])
        data = json.loads(capture(['sops', '--decrypt', '--output-type', 'json', str(MANIFEST)]))
        data.pop('sops', None)
        notion = data.setdefault('notion', {})
        if notion.get('api_token') == token:
            print('SOPS Notion credential already converged; no change')
            return 0
        if notion.get('api_token'):
            raise ValueError('existing different credential; explicit rotation required')
        notion['api_token'] = token
        with tempfile.TemporaryDirectory(prefix='hyacinth-notion-import-') as private:
            os.chmod(private, 0o700)
            source = Path(private) / 'input.yaml'  # JSON is valid YAML, rendered as YAML by SOPS.
            source.write_text(json.dumps(data))
            os.chmod(source, 0o600)
            result = subprocess.run([sys.executable, str(ROOT / 'scripts/secrets/write-sops-manifest.py'),
                                     '--source', str(source), '--target', str(MANIFEST)],
                                    stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            if result.returncode:
                raise RuntimeError('encrypted manifest replacement refused')
        print('Approved 1Password field imported into SOPS; secret never displayed')
        return 0
    except Exception:
        print('Blind import refused; all secret/error details suppressed', file=sys.stderr)
        return 1


if __name__ == '__main__':
    raise SystemExit(main())
