#!/usr/bin/env python3
"""Génère schemas/remote-workspace/convergence-v1.schema.json (protocole #896).

Usage : generate-convergence-schema.py [--check]
Le schéma n'est pas édité à la main : modifier ce fichier puis régénérer.
"""
import argparse
import json
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
OUT = ROOT / 'schemas/remote-workspace/convergence-v1.schema.json'


def nullable(value):
    return {'anyOf': [value, {'type': 'null'}]}


def obj(properties, required=None):
    return {'type': 'object', 'additionalProperties': False, 'properties': properties,
            'required': list(properties) if required is None else required}


def render():
    s = {'type': 'string'}
    sha = {'type': 'string', 'pattern': '^[a-f0-9]{64}$'}
    integer = {'type': 'integer', 'minimum': 0}
    ref = lambda name: {'$ref': '#/$defs/' + name}
    # Fichiers gérés : métadonnées complètes. Profil vivant : propriété et droits seulement.
    stat = nullable(obj({k: integer for k in ['ino', 'mode', 'uid', 'gid', 'size', 'mtime_ns']}))
    ownership = nullable(obj({k: integer for k in ['uid', 'gid', 'mode']}))
    head = nullable(obj({'id': {'type': 'string', 'pattern': '^[a-f0-9]{32}$'},
                         'run': {'type': 'string', 'pattern': '^[a-f0-9]{32}$'},
                         'event': {'enum': ['started', 'confirmed', 'finished', 'reconciled']},
                         'resource': nullable(s), 'plan_sha256': sha}))
    observed = obj({'release_id': s, 'tree_sha256': sha, 'receipt': ref('stat'),
                    'health': {'enum': ['verified', 'not-run']},
                    'code': {'type': 'string', 'pattern': '^[a-z][a-z0-9-]+$'},
                    'current': ref('stat'), 'previous': ref('stat'), 'current_release': sha, 'previous_release': sha,
                    'file': ref('stat'), 'directory': ref('ownership'), 'settings': ref('ownership'),
                    'base_configured': {'type': 'boolean'},
                    'os': {'enum': ['debian', 'ubuntu', 'unsupported']},
                    'architecture': {'enum': ['x64', 'arm64', 'unsupported']},
                    'python': {'type': 'string', 'pattern': r'^[0-9]+\.[0-9]+\.[0-9]+$'}}, [])
    actions = {'enum': ['install', 'configure', 'adopt']}
    resource = obj({'id': s, 'state': {'enum': ['conform', 'absent', 'version-different', 'configuration-different', 'conflict', 'unknown']},
                    'observed': ref('observation'), 'action': actions,
                    'requires': {'type': 'array', 'items': s, 'uniqueItems': True},
                    'effects': {'type': 'array', 'items': s}})
    operation = obj({'id': s, 'action': actions, 'effects': {'type': 'array', 'items': s}})
    manifest = obj({'release_id': s, 'pi': s,
                    'node': obj({'version': s, 'sha256': obj({'x64': sha, 'arm64': sha}, [])}),
                    'base_build_sha256': sha, 'expected_skills': {'type': 'array', 'items': s},
                    'agents_rev': {'type': 'string', 'pattern': '^[a-f0-9]{40}$'},
                    'accounts': {'type': 'array', 'minItems': 1, 'items': obj({'user': s, 'agent_dir': s})},
                    'cli_path': s})
    common = {'api_version': {'const': 'infra.jeremiealcaraz.com/convergence/v1'}, 'host': s,
              'active_processes': {'const': 'unverified'}, 'activation': {'const': 'no-process-restart'}}
    plan = obj({**common, 'kind': {'const': 'Plan'}, 'capability': {'const': 'pi'}, 'source_sha256': sha,
                'desired': ref('manifest'), 'resources': {'type': 'array', 'items': ref('resource')},
                'operations': {'type': 'array', 'items': ref('operation')}, 'blocked': {'type': 'boolean'},
                'journal_head': ref('journalHead'), 'requires_reconciliation': {'type': 'boolean'}, 'sha256': sha})
    result = obj({**common, 'kind': {'const': 'Result'}, 'plan_sha256': sha,
                  'state': {'enum': ['changed', 'unchanged', 'blocked', 'failed', 'partial', 'unknown']},
                  'changed': integer, 'completed': {'type': 'array', 'items': s}, 'code': nullable(s)})
    schema = {'$schema': 'https://json-schema.org/draft/2020-12/schema',
              '$id': 'https://infra.jeremiealcaraz.com/schemas/remote-workspace/convergence-v1.schema.json',
              'title': 'Observed convergence protocol v1', 'oneOf': [plan, result],
              '$defs': {'stat': stat, 'ownership': ownership, 'observation': observed, 'resource': resource,
                        'manifest': manifest, 'operation': operation, 'journalHead': head}}
    return json.dumps(schema, ensure_ascii=False, indent=2) + '\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--check', action='store_true', help='échoue si le fichier versionné est périmé')
    args = parser.parse_args()
    text = render()
    if args.check:
        if OUT.read_text() != text:
            print('schéma de convergence périmé : python3 scripts/inventory/generate-convergence-schema.py', file=sys.stderr)
            return 1
        print('OK : schéma de convergence à jour')
        return 0
    OUT.write_text(text)
    print(f'OK : {OUT.relative_to(ROOT)} généré')
    return 0


if __name__ == '__main__':
    sys.exit(main())
