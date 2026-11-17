"""Protocole de convergence v1 : plans purs, préconditions et journal borné (#896).

Les modules fournissent leurs observations et opérations ; aucune commande issue du
YAML n'est exécutée. Les dates de lecture ne participent pas à l'empreinte du plan.
"""
from __future__ import annotations

import hashlib
import json
import os
import re
from pathlib import Path
import tempfile
import uuid

API = 'infra.jeremiealcaraz.com/convergence/v1'
STATES = {'conform', 'absent', 'version-different', 'configuration-different', 'conflict', 'unknown'}


class Refused(ValueError):
    pass


def require(ok, code):
    if not ok:
        raise Refused(code)


def digest(value):
    return hashlib.sha256(json.dumps(value, sort_keys=True, separators=(',', ':')).encode()).hexdigest()


def plan(host, desired, resources, source_sha256, journal_head=None, capability='pi'):
    """Trie le graphe des ressources ; les preuves ne contiennent aucune valeur de settings."""
    by_id = {r['id']: r for r in resources}
    require(len(by_id) == len(resources), 'duplicate-resource')
    ordered, visiting, visited = [], set(), set()

    def visit(key):
        require(key in by_id, 'missing-prerequisite')
        require(key not in visiting, 'cyclic-prerequisites')
        if key in visited:
            return
        r = by_id[key]
        require(r['state'] in STATES, 'invalid-observation')
        visiting.add(key)
        for dependency in r['requires']:
            visit(dependency)
        visiting.remove(key)
        visited.add(key)
        ordered.append(r)

    for key in by_id:
        visit(key)
    blocked = any(r['state'] in ('conflict', 'unknown') for r in ordered)
    operations = [{'id': r['id'], 'action': r['action'], 'effects': r['effects']}
                  for r in ordered if r['state'] not in ('conform', 'conflict', 'unknown')]
    require(all(o['action'] in ('install', 'configure', 'adopt') for o in operations), 'invalid-operation')
    value = {'api_version': API, 'kind': 'Plan', 'host': host, 'capability': capability,
             'source_sha256': source_sha256, 'desired': desired, 'resources': ordered,
             'operations': operations, 'blocked': blocked, 'activation': 'no-process-restart',
             'active_processes': 'unverified', 'journal_head': journal_head,
             'requires_reconciliation': bool(journal_head and journal_head['event'] not in ('finished', 'reconciled'))}
    value['sha256'] = digest(value)
    return value


def valid_plan(value):
    require(isinstance(value, dict) and value.get('api_version') == API and value.get('kind') == 'Plan', 'invalid-plan')
    require(value.get('sha256') == digest({k: v for k, v in value.items() if k != 'sha256'}), 'invalid-plan-digest')
    return value


def result(value, state, changed=0, completed=None, code=None):
    return {'api_version': API, 'kind': 'Result', 'host': value['host'], 'plan_sha256': value['sha256'],
            'state': state, 'changed': changed, 'completed': completed or [], 'code': code,
            'active_processes': 'unverified', 'activation': 'no-process-restart'}


class Journal:
    """128 événements techniques au maximum ; pas de données, settings ou exceptions brutes."""
    def __init__(self, directory):
        self.path = Path(directory) / 'events.jsonl'

    def read(self):
        require(not self.path.parent.is_symlink() and not self.path.is_symlink(), 'journal-symlink')
        if not self.path.exists():
            return []
        require(self.path.stat().st_size <= 262144, 'journal-too-large')
        try:
            events = [json.loads(line) for line in self.path.read_text().splitlines()]
        except (UnicodeError, json.JSONDecodeError):
            raise Refused('invalid-journal') from None
        require(len(events) <= 128, 'invalid-journal')
        require(all(isinstance(e, dict) and set(e) == {'id', 'run', 'event', 'resource', 'plan_sha256'} for e in events), 'invalid-journal')
        for e in events:
            require(all(isinstance(e[k], str) and re.fullmatch(r'[a-f0-9]{32}', e[k]) for k in ('id', 'run')), 'invalid-journal-id')
            require(e['event'] in ('started', 'confirmed', 'finished', 'reconciled'), 'invalid-journal-event')
            require(isinstance(e['plan_sha256'], str) and re.fullmatch(r'[a-f0-9]{64}', e['plan_sha256']), 'invalid-journal-plan')
            require(e['resource'] is None or isinstance(e['resource'], str) and re.fullmatch(r'[a-zA-Z0-9][a-zA-Z0-9./-]{0,250}', e['resource']), 'invalid-journal-resource')
        return events

    def head(self):
        events = self.read()
        return events[-1] if events else None

    def record(self, run, event, plan_sha256, resource=None):
        events = self.read()[-127:]
        events.append({'id': uuid.uuid4().hex, 'run': run, 'event': event,
                       'resource': resource, 'plan_sha256': plan_sha256})
        self.path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
        fd, name = tempfile.mkstemp(dir=self.path.parent, prefix='.events-')
        try:
            with os.fdopen(fd, 'w') as handle:
                handle.write(''.join(json.dumps(e, sort_keys=True) + '\n' for e in events))
                handle.flush()
                os.fsync(handle.fileno())
            os.replace(name, self.path)
            directory = os.open(self.path.parent, os.O_RDONLY)
            try:
                os.fsync(directory)
            finally:
                os.close(directory)
        finally:
            Path(name).unlink(missing_ok=True)
