#!/usr/bin/env python3
"""Navigateurs Playwright épinglés sur Jasmine, hors du checkout MimiRelation.

Modes : plan (hors ligne, défaut), apply, check. Les dépendances système (paquets Debian, Xvfb)
sont déclarées dans ../dev-shell.json (`extra_packages`) et posées par `just dev-shell jasmine apply`.
apply installe playwright-core sous un préfixe dédié puis télécharge les navigateurs dans
PLAYWRIGHT_BROWSERS_PATH. Ne redémarre aucun service et ne touche ni au checkout ni aux données.
"""
import argparse
import json
from pathlib import Path
import shlex
import subprocess
import sys

HERE = Path(__file__).resolve().parent
C = json.loads((HERE / 'playwright.json').read_text())
DEV_SHELL = json.loads((HERE.parent / 'dev-shell.json').read_text())
assert DEV_SHELL['environment']['PLAYWRIGHT_BROWSERS_PATH'] == C['browsers_path']

# Exécuté sur Jasmine (root).
REMOTE = r'''
import json, os, subprocess, sys
C = json.loads(sys.argv[1]); mode = sys.argv[2]
env = {**os.environ, 'PLAYWRIGHT_BROWSERS_PATH': C['browsers_path'],
       'PATH': '/opt/infra/mimirelation/node/bin:/usr/local/bin:/usr/bin:/bin'}
out = lambda *a: subprocess.run(a, check=True, capture_output=True, text=True, env=env).stdout.strip()
assert out('hostname') == 'jasmine'
pkg = os.path.join(C['prefix'], 'node_modules', C['package'])
cli = os.path.join(pkg, 'cli.js')
before = out('systemctl', 'show', 'mimirelation', '--property=MainPID,ActiveState')
if mode == 'apply':
    installed = json.load(open(os.path.join(pkg, 'package.json')))['version'] if os.path.exists(cli) else None
    if installed != C['version']:
        os.makedirs(C['prefix'], exist_ok=True)
        subprocess.run(['npm', 'install', '--no-audit', '--no-fund', '--prefix', C['prefix'],
                        C['package'] + '@' + C['version']], check=True, env=env)
    os.makedirs(C['browsers_path'], mode=0o755, exist_ok=True)
    subprocess.run(['node', cli, 'install', *C['browsers']], check=True, env=env)
    assert out('systemctl', 'show', 'mimirelation', '--property=MainPID,ActiveState') == before, \
        'mimirelation.service changed during install'
version = json.load(open(os.path.join(pkg, 'package.json')))['version']
assert version == C['version'], 'playwright-core drift: ' + version
probe = ("const {chromium}=require(" + json.dumps(pkg) + ");(async()=>{const b=await chromium.launch();"
         "const p=await b.newPage();await p.setContent('<title>PW_OK</title>');"
         "console.log(await p.title(), b.version());await b.close();})().catch(e=>{console.error(e);process.exit(1)})")
print(json.dumps({'mode': mode, 'playwright_core': version, 'browsers_path': C['browsers_path'],
                  'launch': out('node', '-e', probe), 'ruby_yaml': out('ruby', '-ryaml', '-e', 'print "ok"'),
                  'mimirelation_unchanged': out('systemctl', 'show', 'mimirelation',
                                                '--property=MainPID,ActiveState') == before}, indent=2))
'''


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('mode', nargs='?', default='plan', choices=['plan', 'apply', 'check'])
    mode = parser.parse_args().mode
    if mode == 'plan':
        print(json.dumps({'mode': 'plan', 'declaration': C}, indent=2))
        return 0
    command = ['tailscale', 'ssh', C['host'], shlex.join(['python3', '-', json.dumps(C), mode])]
    return subprocess.run(command, input=REMOTE.encode()).returncode


if __name__ == '__main__':
    sys.exit(main())
