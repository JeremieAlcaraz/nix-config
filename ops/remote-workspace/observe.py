"""Sonde SSH fixe : présence de composants, jamais leur contenu ni secrets."""
import json
import os
from pathlib import Path
import shutil
import sys

request = json.load(sys.stdin)
results = {}
for cap in request['capabilities']:
    state = {'state': 'unverified'}
    if cap == 'remote-access':
        state = {'state': 'reachable', 'scope': 'SSH non interactif seulement'}
    elif cap in ('pi', 'hermes', 'tuios', 'git'):
        declared = request.get('executables', {}).get(cap, [])
        found = all(Path(p).is_file() and os.access(p, os.X_OK) for p in declared) if declared else bool(shutil.which(cap))
        state = {'state': 'present' if found else 'not-on-path',
                 'scope': 'Présence sur PATH ou aux chemins déclarés ; version, profil et droits non certifiés'}
    elif cap == 'workspace':
        roots = [w['checkout'] for w in request['workspaces']]
        state = {'state': 'present' if roots and all(p and Path(p).is_dir() for p in roots) else 'unverified',
                 'scope': 'Présence des checkouts déclarés ; canonicalité et autonomie non certifiées'}
    elif cap == 'gitea-api':
        paths = [w['api_config'] for w in request['workspaces']]
        state = {'state': 'metadata-present' if paths and all(p and Path(p).is_file() for p in paths) else 'unverified',
                 'scope': 'Métadonnées seulement ; aucun credential lu ni requête API'}
    elif cap == 'workspace-backup':
        state = {'state': 'unverified', 'scope': 'Utiliser le contrat de sauvegarde du workspace et une restauration isolée'}
    results[cap] = state
print(json.dumps({'observations': results, 'certified': False, 'effects': []}))
