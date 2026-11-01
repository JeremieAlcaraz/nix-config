#!/usr/bin/env python3
"""Real Mac attach/detach proof. Discard terminal contents; never type into Pi."""
import fcntl
import json
import os
from pathlib import Path
import pty
import select
import struct
import subprocess
import termios
import time

PROBE = '''import json,subprocess
from pathlib import Path
s=next(s for s in json.loads(subprocess.run(['/root/.local/bin/tuios','ls','--json'],check=True,capture_output=True,text=True).stdout) if s['name']=='mimirelation')
pids=[]
for p in Path('/proc').iterdir():
 if not p.name.isdigit():continue
 try:
  if (p/'comm').read_text().strip()=='pi' and (p/'cwd').resolve()==Path('/srv/mimirelation-dev/mimirelation'):pids.append(int(p.name))
 except (PermissionError,FileNotFoundError,ProcessLookupError):pass
print(json.dumps({'id':s['id'],'piPids':sorted(pids),'windows':[w['id'] for w in s['windows']],'mainPid':subprocess.run(['systemctl','show','mimirelation','-p','MainPID','--value'],check=True,capture_output=True,text=True).stdout.strip()}))
'''


def snapshot():
    result = subprocess.run(['tailscale', 'ssh', 'root@host.tailnet.example', 'python3 -'],
                            input=PROBE, text=True, capture_output=True, check=True)
    return json.loads(result.stdout)


def main():
    before = snapshot()
    assert before['piPids'], 'No running Pi process to preserve'
    results = []
    for attempt in range(2):
        master, slave = pty.openpty()
        fcntl.ioctl(slave, termios.TIOCSWINSZ, struct.pack('HHHH', 36, 120, 0, 0))
        process = subprocess.Popen([str(Path.home() / '.local/bin/mimirelation')], stdin=slave,
                                   stdout=slave, stderr=slave,
                                   env=dict(os.environ, TERM='xterm-256color'))
        os.close(slave)
        count = 0
        started = time.monotonic()
        try:
            while time.monotonic() - started < 20:
                ready, _, _ = select.select([master], [], [], 0.2)
                if ready:
                    try:
                        count += len(os.read(master, 65536))
                    except OSError:
                        break
                if count > 2000 and time.monotonic() - started > 5:
                    break
            assert process.poll() is None and count > 2000, 'Terminal did not attach: exit=' + str(process.poll()) + ', bytes=' + str(count)
        finally:
            process.terminate()  # Only this local client. No pane or daemon is killed.
            try:
                process.wait(timeout=5)
            except subprocess.TimeoutExpired:
                process.kill()
                process.wait()
            os.close(master)
        assert snapshot() == before, 'Session, pane, Pi process or service changed'
        results.append({'attempt': attempt + 1, 'terminalBytesDiscarded': count, 'sameSessionAndPi': True})
    state = Path.home() / '.local/state/infra/mimirelation-dev'
    state.mkdir(parents=True, exist_ok=True)
    result = {'before': before, 'attachments': results, 'verified': True}
    (state / 'access-proof.json').write_text(json.dumps(result, indent=2) + '\n')
    print(json.dumps(result, indent=2))


if __name__ == '__main__':
    main()
