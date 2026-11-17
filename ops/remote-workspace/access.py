#!/usr/bin/env python3
"""Preuves Git/HTTP en lecture seule, sans agent SSH du Mac ni secret émis.

Le fichier API est un document Tea au format JSON (sous-ensemble de YAML), avec
un seul login Pi-Issues pour l'origine attendue. Aucune création/rotation de clé.
"""
import json
import os
import re
import stat
import urllib.error
import urllib.request
from urllib.parse import quote, urlsplit
from workspace import Target, require, run, ssh_command
import convergence as cv


def private_file(value, target=None, secret=True):
    target = target or Target()
    p = target.check_chain(value)
    fd = os.open(p, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    with os.fdopen(fd, 'rb') as f:
        s = os.fstat(f.fileno())
        require(stat.S_ISREG(s.st_mode) and s.st_uid == os.geteuid(), 'credential-owner-or-type')
        require(stat.S_IMODE(s.st_mode) == 0o600 if secret else not (s.st_mode & 0o022), 'credential-mode')
        require(s.st_size <= 1024 * 1024, 'credential-size')
        return f.read()


class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, req, fp, code, msg, headers, newurl):
        return None


def api_read(p):
    config = json.loads(private_file(p['access']['api_config']))
    entries = [e for e in config['logins'] if e.get('name') == 'Pi-Issues']
    require(len(entries) == 1, 'api-login-selection')
    login = entries[0]
    base = p['access']['api_origin'].rstrip('/')
    require(login['url'].rstrip('/') == base, 'credential-origin-mismatch')
    u = urlsplit(base)
    require(u.scheme == 'https' or u.scheme == 'http' and u.hostname in ('127.0.0.1', 'localhost', '::1'), 'insecure-api-origin')
    token = login['token']
    require(isinstance(token, str) and re.fullmatch(r'[A-Za-z0-9_-]{20,512}', token), 'invalid-api-token')
    repo = p['origin'].split(':', 1)[1][:-4]
    parts = repo.split('/')
    require(len(parts) == 2 and all(x not in ('.', '..') for x in parts), 'invalid-api-repository')
    url = base + '/api/v1/repos/' + '/'.join(quote(x, safe='') for x in parts)
    request = urllib.request.Request(url, headers={'Authorization': 'token ' + token, 'Accept': 'application/json'})
    # Pas de proxy hérité, redirection, cookie ou repli vers un autre compte.
    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}), NoRedirect())
    with opener.open(request, timeout=15) as response:
        require(response.status == 200, 'api-read-refused')
        data = json.loads(response.read(1024 * 1024))
    require(data.get('full_name') == repo, 'api-repository-mismatch')
    issues_url = url + '/issues?state=all&limit=1'
    request = urllib.request.Request(issues_url, headers={'Authorization': 'token ' + token, 'Accept': 'application/json'})
    with opener.open(request, timeout=15) as response:
        require(response.status == 200 and isinstance(json.loads(response.read(1024 * 1024)), list), 'issues-read-refused')
    return {'state': 'verified', 'repository_matches': True, 'issues_read': True,
            'write_permissions': 'unverified', 'mutation_probe': False}


def inspect(p):
    result = {'host': p['host'], 'project': p['project'], 'mac_agent': False,
              'requested_operations': p['access']['requested_operations'], 'git': {'state': 'unknown'},
              'api': {'state': 'unknown'}, 'credentials_distributed': False}
    try:
        private_file(p['access']['ssh_key'])
        private_file(p['access']['known_hosts'], secret=False)
        out = run(['git', '-c', 'core.sshCommand=' + __import__('shlex').join(ssh_command(p['access'])),
                   'ls-remote', '--exit-code', '--', p['origin'], 'HEAD'], timeout=30)
        require(re.fullmatch(rb'[a-f0-9]{40,64}\s+HEAD\n', out), 'unexpected-git-proof')
        result['git'] = {'state': 'verified', 'read': True, 'write': 'unverified'}
    except (cv.Refused, OSError, ValueError, KeyError, TypeError):
        pass
    try:
        result['api'] = api_read(p)
    except (cv.Refused, OSError, ValueError, KeyError, TypeError, urllib.error.URLError):
        pass
    return result
