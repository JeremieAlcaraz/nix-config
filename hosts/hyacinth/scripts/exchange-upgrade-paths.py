#!/usr/bin/env python3
"""Linux atomic path exchange; self-test uses only a private synthetic sandbox."""
import argparse
import ctypes
import json
import os
from pathlib import Path
import sqlite3
import subprocess
import tempfile
import venv


def exchange(left, right):
    left, right = Path(left), Path(right)
    if left.parent.resolve() != right.parent.resolve():
        raise ValueError('exchange requires sibling paths on the same filesystem')
    libc = ctypes.CDLL(None, use_errno=True)
    rename = libc.renameat2  # Fail closed if the platform lacks atomic exchange.
    rename.argtypes = [ctypes.c_int, ctypes.c_char_p, ctypes.c_int, ctypes.c_char_p, ctypes.c_uint]
    rename.restype = ctypes.c_int
    if rename(-100, os.fsencode(left), -100, os.fsencode(right), 2):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def self_test():
    with tempfile.TemporaryDirectory(prefix='hermes-upgrade-swap.', dir='/var/tmp') as tmp:
        root = Path(tmp)
        active = root / 'source'
        release = root / 'release'
        parked = root / 'source.previous'
        runtime = root / 'runtime'
        previous = root / 'runtime.previous'
        for directory, name in ((active, 'old'), (release, 'new')):
            directory.mkdir()
            venv.EnvBuilder(with_pip=False).create(directory / 'venv')
            script = directory / 'venv/bin/probe'
            script.write_text(f'#!{directory}/venv/bin/python\nprint({name!r})\n')
            script.chmod(0o700)
        for directory in (runtime, previous):
            directory.mkdir(mode=0o700)
            with sqlite3.connect(directory / 'state.db') as db:
                db.execute('create table messages(value text)')
                db.execute('insert into messages values (?)', ('synthetic-history',))
                db.execute('pragma user_version=16')
        old_inode = active.stat().st_ino
        old_runtime_inode = runtime.stat().st_ino
        parked.symlink_to(release, target_is_directory=True)
        exchange(active, parked)
        exchange(runtime, previous)
        assert subprocess.check_output([str(active / 'venv/bin/probe')], text=True).strip() == 'new'
        with sqlite3.connect(runtime / 'state.db') as db:
            db.execute('pragma user_version=30')
        exchange(active, parked)
        exchange(runtime, previous)
        assert active.stat().st_ino == old_inode and runtime.stat().st_ino == old_runtime_inode
        assert subprocess.check_output([str(active / 'venv/bin/probe')], text=True).strip() == 'old'
        with sqlite3.connect(runtime / 'state.db') as db:
            assert db.execute('pragma user_version').fetchone()[0] == 16
            assert db.execute('select value from messages').fetchone()[0] == 'synthetic-history'
            assert db.execute('pragma integrity_check').fetchone()[0] == 'ok'
        print(json.dumps({'atomic_exchange': 'pass', 'venv_final_prefix': 'pass',
                          'original_source_and_runtime_inodes_restored': True,
                          'original_database_restored': True, 'data': 'synthetic-only'}))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--self-test', action='store_true', required=True)
    parser.parse_args()
    self_test()
