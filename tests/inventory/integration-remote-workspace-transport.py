#!/usr/bin/env python3
"""Depuis le Mac : deux attaches SSH/PTY au seul ws862-lab, puis déconnexion.

Dry-run par défaut. Capture privée hors Git ; ne ferme/recrée aucun daemon.
Le fixture-root vient de integration-remote-workspace.py fixture.
"""
import argparse
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import shlex
import struct
import subprocess
import sys
import termios
import time

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / 'ops/remote-workspace'))
import workspace as w


def save(path, data):
    fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, 'wb') as handle:
        handle.write(data)


def call(args):
    result = subprocess.run(['ssh', '-n', '-o', 'BatchMode=yes', '-o', 'ForwardAgent=no', 'root@ws862-lab', *args],
                            capture_output=True, timeout=10)
    w.require(result.returncode == 0, 'transport-observation-failed')
    return json.loads(result.stdout)


def state():
    script = """import json,pathlib
pids=[]
for d in pathlib.Path('/proc').iterdir():
 if not d.name.isdigit():continue
 try:
  args=(d/'cmdline').read_bytes().split(b'\\0')
  if len(args)>1 and args[0].endswith(b'/tuios') and args[1]==b'daemon':pids.append(int(d.name))
 except OSError:pass
print(json.dumps({'daemon_pids':sorted(pids)}))
"""
    daemon = call(['python3', '-c', shlex.quote(script)])
    sessions = call(['/usr/local/bin/tuios', 'ls', '--json'])
    return daemon, sessions


def clients():
    return [row for row in call(['/usr/local/bin/tuios', 'list-clients', '--json']) if row.get('session') == 'alpha']


def prove(fixture_root, output):
    w.require(not output.exists() and not output.resolve().is_relative_to(ROOT), 'fresh-external-output-required')
    output.mkdir(parents=True, mode=0o700)
    value = w.controller(fixture_root, 'ws862-lab', 'alpha', 'terminal-plan')
    before, rows = state()
    ident = next(row['id'] for row in rows if row['name'] == 'alpha')
    w.require(bool(before['daemon_pids']) and not clients(), 'lab-occupied-or-daemon-unknown')
    proof = []
    for attempt in (1, 2):
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 35, 120, 0, 0))
        child = subprocess.Popen(value['mac_argv'], stdin=slave, stdout=slave, stderr=slave,
                                 env=dict(os.environ, TERM='xterm-256color'), start_new_session=True)
        os.close(slave)
        save(output / ('client-' + str(attempt) + '.json'), json.dumps({'owned_ssh_pid': child.pid}).encode())
        captured = bytearray()
        try:
            deadline = time.monotonic() + 3
            while time.monotonic() < deadline:
                ready, _, _ = select.select([master], [], [], .1)
                if ready:
                    try:
                        captured.extend(os.read(master, 65536))
                    except OSError:
                        break
            w.require(child.poll() is None and len(captured) > 100, 'pty-render-not-proven')
            w.require(len(clients()) == 1, 'attached-client-not-proven')
            proof.append({'attempt': attempt, 'bytes': len(captured), 'client_observed': True})
        finally:
            # Fermer uniquement notre SSH, y compris après un échec d'assertion.
            try:
                if child.poll() is None:
                    try:
                        os.write(master, b'\r~.')
                        child.wait(timeout=5)
                    except (OSError, subprocess.TimeoutExpired):
                        child.terminate()
                        try:
                            child.wait(timeout=3)
                        except subprocess.TimeoutExpired:
                            child.kill(); child.wait(timeout=3)
            finally:
                os.close(master)
                save(output / ('pty-attach-' + str(attempt) + '.bin'), bytes(captured))
        # La fermeture du canal SSH termine le client, pas la session/daemon.
        deadline = time.monotonic() + 5
        while clients() and time.monotonic() < deadline:
            time.sleep(.1)
        w.require(not clients(), 'owned-client-still-attached')
    after, rows = state()
    w.require(before == after and next(row['id'] for row in rows if row['name'] == 'alpha') == ident, 'daemon-or-session-recreated')
    result = {'ssh_pty_attach_and_resume': True, 'session_id': ident,
              'daemon_pids_unchanged': before['daemon_pids'], 'proofs': proof, 'agent_forwarding': False}
    save(output / 'proof.json', json.dumps(result, indent=2).encode())
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--fixture-root', type=Path)
    parser.add_argument('--output-dir', type=Path)
    parser.add_argument('--apply', action='store_true'); args = parser.parse_args()
    if not args.apply:
        print(json.dumps({'dry_run': True, 'target': 'ws862-lab', 'actions': ['attach', 'disconnect', 'attach', 'disconnect']})); return
    try:
        w.require(args.fixture_root is not None and args.output_dir is not None, 'fixture-and-output-required')
        print(json.dumps(prove(args.fixture_root, args.output_dir), indent=2))
    except Exception as error:
        code = str(error) if isinstance(error, w.cv.Refused) else type(error).__name__
        print(json.dumps({'state': 'failed', 'code': code})); sys.exit(2)


if __name__ == '__main__':
    main()
