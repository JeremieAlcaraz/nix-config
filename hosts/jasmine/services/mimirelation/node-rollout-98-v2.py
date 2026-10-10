#!/usr/bin/env python3
"""New separately approved Node attempt; original failed receipt stays immutable.
Python3.11.2-compatible explicit extraction; no extractall/filter fallback.
Original pinned implementation reused as code, never as execution consent.
"""
import base64
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import tarfile
import types

ORIGINAL_SHA = 'd81ea6ddd82d4d51d02ae3497c342b5d9a1fa967258a51203b6a130fbaa7160c'
ORIGINAL_WORK = Path('/var/lib/mimirelation-node-rollout/98-node-22.23.3')
WORK = Path('/var/lib/mimirelation-node-rollout/98-node-22.23.3-v2')
STAGED = Path('/opt/infra/mimirelation/node-staged-98-v2')
N = None


def extract_distribution(archive, destination):
    """Use only verified file bytes/modes and internal links; no UID/GID/PAX paths.
    Complete member prevalidation occurs before creating anything. Links last.
    Explicit chmod neutralizes restrictive process umask while preserving no-writes
    for group/other; original tar owner/timestamps are deliberately ignored.
    """
    members = N.safe_members(archive)
    directories = set()
    for m in members:
        p = destination / m.name
        directories.update(parent for parent in p.parents if parent != destination and parent.is_relative_to(destination))
        if m.isdir():
            directories.add(p)
    for directory in sorted(directories, key=lambda p: (len(p.parts), str(p))):
        directory.mkdir(mode=0o755, exist_ok=False)
        directory.chmod(0o755)
    for m in members:
        if not m.isfile():
            continue
        p = destination / m.name
        with archive.extractfile(m) as source, p.open('xb') as output:
            shutil.copyfileobj(source, output, 1024 * 1024)
        p.chmod(m.mode & 0o755)
        N.H.require(p.stat().st_size == m.size, 'extracted_size_mismatch')
    for m in members:
        if m.issym():
            os.symlink(m.linkname, destination / m.name)


def eligible_original(observed):
    H = N.H
    receipt_path = ORIGINAL_WORK / 'receipt.json'
    archive = ORIGINAL_WORK / 'node.tar.xz'
    H.no_symlink(receipt_path)
    H.no_symlink(archive)
    H.require(receipt_path.is_file() and receipt_path.stat().st_uid == 0 and receipt_path.stat().st_mode & 0o077 == 0, 'unsafe_original_receipt')
    doc = json.loads(receipt_path.read_text())
    H.require(doc.get('status') == 'refused_before_writer_stop' and doc.get('applicationStopIssued') is False and doc.get('snapshotValidated') is False and doc.get('error') == 'node_upgrade_failed' and doc.get('previousVersion') == observed and doc.get('targetVersion') == 'v' + N.VERSION and doc.get('target') == 'jasmine' and doc.get('ctid') == 157, 'original_attempt_not_eligible')
    H.require(archive.is_file() and archive.stat().st_uid == 0 and archive.stat().st_mode & 0o077 == 0 and archive.stat().st_size <= 128 * 1024**2, 'unsafe_original_archive')
    H.no_symlink(ORIGINAL_WORK / 'distribution')
    H.require((ORIGINAL_WORK / 'distribution').is_dir() and not any((ORIGINAL_WORK / 'distribution').iterdir()), 'original_extraction_not_empty')
    H.require(not Path('/opt/infra/mimirelation/node-staged-98').exists(), 'original_stage_exists')


def stage():
    """Reuse only checksum-verified bytes from the refused preparation. Never
    modify/remove the original archive, extraction directory or receipt.
    """
    H = N.H
    source_path = ORIGINAL_WORK / 'node.tar.xz'
    archive_path = WORK / 'node.tar.xz'
    digest = hashlib.sha256()
    total = 0
    with source_path.open('rb') as source, archive_path.open('xb') as output:
        for chunk in iter(lambda: source.read(1024 * 1024), b''):
            total += len(chunk)
            H.require(total <= 128 * 1024**2, 'archive_size_limit')
            digest.update(chunk)
            output.write(chunk)
        output.flush()
        os.fsync(output.fileno())
    H.require(digest.hexdigest() == N.ARCHIVE_SHA, 'node_archive_checksum_mismatch')
    extraction = WORK / 'distribution'
    extraction.mkdir(mode=0o700)
    with tarfile.open(archive_path, 'r:xz') as archive:
        extract_distribution(archive, extraction)
    extracted = extraction / N.TOP
    N.tree_proof(extracted)
    H.require(N.version(extracted) == 'v' + N.VERSION, 'staged_node_version_mismatch')
    H.require(not STAGED.exists(), 'node_destination_race')
    extracted.rename(STAGED)
    H.require(N.version(STAGED) == 'v' + N.VERSION, 'staged_node_version_mismatch')
    npm_version = H.run(['/usr/bin/env', '-i', 'HOME=/srv/mimirelation', 'PATH=' + str(STAGED / 'bin') + ':/usr/bin:/bin', str(STAGED / 'bin/npm'), '--version'], 'staged_npm_version').strip()
    H.require(re.fullmatch(r'\d+\.\d+\.\d+', npm_version), 'npm_version_invalid')
    return N.tree_proof(STAGED)


def main(payload):
    global N
    code = base64.b64decode(payload.get('originalJob', ''), validate=True)
    if hashlib.sha256(code).hexdigest() != ORIGINAL_SHA:
        raise ValueError('original_job_mismatch')
    N = types.ModuleType('pinned_node_implementation')
    exec(compile(code, 'pinned-node-original-implementation', 'exec'), N.__dict__)
    N.WORK = WORK
    N.STAGED = STAGED
    baseline_preflight = N.preflight
    def corrected_preflight(login):
        observed = baseline_preflight(login)
        eligible_original(observed)
        return observed
    N.preflight = corrected_preflight
    N.stage = stage
    allowed = {'originalJob', 'helper', 'sourceManifest', 'phase', 'ownerLogin', 'browserPostflightPassed'}
    if set(payload) - allowed:
        raise ValueError('unexpected_payload')
    return N.main({k: v for k, v in payload.items() if k != 'originalJob'})


if __name__ == '__main__':
    try:
        print(json.dumps(main(globals().get('APPROVED_PAYLOAD', {}))))
    except Exception as error:
        safe_error = error.args[0] if N and N.H and isinstance(error, N.H.Refused) else 'corrected_node_job_refused_or_locked'
        print(json.dumps({'status': 'refused', 'target': 'jasmine', 'ctid': 157, 'error': safe_error}))
