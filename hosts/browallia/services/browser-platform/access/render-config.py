#!/usr/bin/env python3
"""Render private Caddy configuration; never print the backend credential."""
import argparse
import base64
import json
import os
from pathlib import Path

HOST = 'host.tailnet.example'
LOGIN = 'you@example.com'

def configuration(authorization):
    deny = {'handler': 'static_response', 'status_code': 403, 'body': 'Access denied'}
    return {
        'admin': {'disabled': True, 'config': {'persist': False}},
        'apps': {'http': {'servers': {'browser': {
            'listen': ['unix//run/browser-access/proxy.sock'],
            'automatic_https': {'disable': True},
            'routes': [
                {'match': [{'not': [{'header': {'X-Forwarded-Host': [HOST]}}]}], 'handle': [deny]},
                {'match': [{'not': [{'header': {'Tailscale-User-Login': [LOGIN]}}]}], 'handle': [deny]},
                {'match': [{'header': {'Upgrade': ['websocket']}, 'not': [{'header': {'Origin': ['https://' + HOST]}}]}], 'handle': [deny]},
                {'match': [{'method': ['POST', 'PUT', 'PATCH', 'DELETE'], 'not': [{'header': {'Origin': ['https://' + HOST]}}]}], 'handle': [deny]},
                {'handle': [{
                    'handler': 'reverse_proxy',
                    'upstreams': [{'dial': '127.0.0.1:8443'}],
                    # Preserve the existing loopback TLS trust boundary.
                    'transport': {'protocol': 'http', 'tls': {'insecure_skip_verify': True}},
                    'headers': {'request': {'set': {'Authorization': [authorization], 'Host': [HOST]}},
                                'response': {'delete': ['WWW-Authenticate']}},
                    'handle_response': [{'match': {'status_code': [401]}, 'routes': [
                        {'handle': [{'handler': 'static_response', 'status_code': 503,
                                     'body': 'Browser access temporarily unavailable'}]}
                    ]}],
                }]},
            ],
        }}}},
    }

def main():
    parser = argparse.ArgumentParser()
    parser.add_argument('--credentials', type=Path, required=True)
    parser.add_argument('--output', type=Path, required=True)
    args = parser.parse_args()
    settings = dict(line.split('=', 1) for line in args.credentials.read_text().splitlines()
                    if line.startswith(('KASMVNC_USERNAME=', 'KASMVNC_PASSWORD=')))
    pair = settings['KASMVNC_USERNAME'] + ':' + settings['KASMVNC_PASSWORD']
    authorization = 'Basic ' + base64.b64encode(pair.encode()).decode()
    fd = os.open(args.output, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, 'w') as handle:
        json.dump(configuration(authorization), handle)
    args.output.chmod(0o600)

if __name__ == '__main__':
    main()
