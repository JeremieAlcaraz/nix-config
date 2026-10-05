#!/usr/bin/env python3
import hashlib
import importlib.util
import io
import os
from pathlib import Path
import subprocess
import tarfile
import tempfile
import unittest
from unittest.mock import patch

REPO=Path(__file__).resolve().parents[2]
SPEC=importlib.util.spec_from_file_location('updater',REPO/'hosts/hyacinth/scripts/ntn-updater.py')
U=importlib.util.module_from_spec(SPEC);SPEC.loader.exec_module(U)


class UpdateTests(unittest.TestCase):
    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory();self.addCleanup(self.tmp.cleanup)
        self.root=Path(self.tmp.name).resolve();(self.root/'releases').mkdir()
        self.patcher=patch.object(U,'ROOT',self.root);self.patcher.start();self.addCleanup(self.patcher.stop)

    def release(self,name):
        p=self.root/'releases'/name;p.mkdir();(p/'ntn').write_bytes(b'\x7fELFfake-'+name.encode());return p

    def candidate(self,name):
        p=self.root/('candidate-'+name);p.mkdir();(p/'ntn').write_bytes(b'\x7fELFfake-'+name.encode());return p

    def test_stable_only(self):
        self.assertEqual(U.version('v1.2.3'),(1,2,3))
        for value in ('v1.2.3-beta','latest','../bad','v1.2.3;bad','1.2'):
            with self.assertRaises(ValueError):U.version(value)

    def test_atomic_promotion_retains_previous(self):
        old=self.release('v1.0.0');U.atomic_link(self.root/'current',old)
        self.assertEqual(U.promote(self.candidate('v1.1.0'),'v1.1.0'),'v1.0.0')
        self.assertEqual(U.release_for(self.root/'previous'),old)
        self.assertEqual(U.release_for(self.root/'current').name,'v1.1.0')
        self.assertTrue((old/'ntn').is_file())
        self.assertEqual(list(self.root.glob('.link-*')),[])

    def test_failed_link_replace_keeps_active(self):
        old=self.release('v1.0.0');U.atomic_link(self.root/'current',old)
        with patch.object(U.os,'replace',side_effect=OSError('fake')):
            with self.assertRaises(OSError):U.atomic_link(self.root/'current',self.root/'missing')
        self.assertEqual(U.release_for(self.root/'current'),old)
        self.assertEqual(list(self.root.glob('.link-*')),[])

    def test_late_promotion_failure_restores_both_pointers(self):
        current=self.release('v2.0.0');previous=self.release('v1.0.0')
        U.atomic_link(self.root/'current',current);U.atomic_link(self.root/'previous',previous)
        real=U.atomic_link;calls=[]
        def fail_once(link,target):
            calls.append(link.name)
            if len(calls)==2:raise OSError('fake current promotion failure')
            return real(link,target)
        with patch.object(U,'atomic_link',side_effect=fail_once),self.assertRaises(OSError):
            U.promote(self.candidate('v3.0.0'),'v3.0.0')
        self.assertEqual(U.release_for(self.root/'current'),current)
        self.assertEqual(U.release_for(self.root/'previous'),previous)

    def test_nonoverlap_lock_skips_network(self):
        import fcntl,sys
        with open(self.root/'update.lock','a') as lock:
            fcntl.flock(lock,fcntl.LOCK_EX|fcntl.LOCK_NB)
            with patch.object(U.os,'geteuid',return_value=0),patch.object(U.platform,'node',return_value='hyacinth'), \
                 patch.object(U.platform,'machine',return_value='x86_64'),patch.object(sys,'argv',['updater','update']), \
                 patch.object(U,'download') as download:
                self.assertEqual(U.main(),1);download.assert_not_called()

    def test_unmanaged_binary_and_external_symlink_refused(self):
        p=self.root/'current';p.write_text('unmanaged')
        with self.assertRaises(ValueError):U.release_for(p)
        p.unlink();p.symlink_to(self.root)
        with self.assertRaises(ValueError):U.release_for(p)

    def test_existing_release_never_overwritten(self):
        old=self.release('v1.0.0');candidate=self.candidate('v1.0.0');(candidate/'ntn').write_bytes(b'changed')
        with self.assertRaises(ValueError):U.promote(candidate,'v1.0.0')
        self.assertEqual((old/'ntn').read_bytes(),b'\x7fELFfake-v1.0.0')

    def test_checksum_verified_before_extraction(self):
        archive=self.root/f'ntn-{U.TARGET}.tar.gz';checksum=self.root/(archive.name+'.sha256')
        data=b'\x7fELFfake'
        with tarfile.open(archive,'w:gz') as tar:
            member=tarfile.TarInfo(f'ntn-{U.TARGET}/ntn');member.size=len(data);tar.addfile(member,io.BytesIO(data))
        checksum.write_text('0'*64+'  '+archive.name)
        with self.assertRaises(ValueError):U.unpack(archive,checksum,self.root/'binary')
        self.assertFalse((self.root/'binary').exists())
        checksum.write_text(hashlib.sha256(archive.read_bytes()).hexdigest()+'  '+archive.name)
        U.unpack(archive,checksum,self.root/'binary')
        self.assertEqual((self.root/'binary').read_bytes(),data)

    def test_symlink_archive_member_refused(self):
        archive=self.root/f'ntn-{U.TARGET}.tar.gz';checksum=self.root/(archive.name+'.sha256')
        with tarfile.open(archive,'w:gz') as tar:
            m=tarfile.TarInfo(f'ntn-{U.TARGET}/ntn');m.type=tarfile.SYMTYPE;m.linkname='/etc/passwd';tar.addfile(m)
        checksum.write_text(hashlib.sha256(archive.read_bytes()).hexdigest()+'  '+archive.name)
        with self.assertRaises(ValueError):U.unpack(archive,checksum,self.root/'binary')

    def test_no_update_without_valid_probe(self):
        old=self.release('v1.0.0');U.atomic_link(self.root/'current',old)
        def fake_download(url,path,limit):path.write_text('v1.1.0' if url.endswith('latest.txt') else 'fake')
        def fake_unpack(archive,checksum,output):output.write_bytes(b'\x7fELFfake')
        with patch.object(U,'download',side_effect=fake_download),patch.object(U,'unpack',side_effect=fake_unpack),patch.object(U,'probe',side_effect=RuntimeError('fake auth failure')):
            with self.assertRaises(RuntimeError):U.update()
        self.assertEqual(U.release_for(self.root/'current'),old)
        self.assertEqual(list(self.root.glob('.candidate-*')),[])

    def test_unchanged_still_probes_under_service_sandbox(self):
        old=self.release('v1.0.0');U.atomic_link(self.root/'current',old)
        def fake_download(url,path,limit):path.write_text('v1.0.0')
        with patch.object(U,'download',side_effect=fake_download),patch.object(U,'probe') as probe:
            result=U.update();probe.assert_called_once()
        self.assertEqual(result['status'],'unchanged');self.assertEqual(result['probes'],'passed')
        self.assertEqual(U.release_for(self.root/'current'),old)

    def test_auto_downgrade_refused(self):
        old=self.release('v2.0.0');U.atomic_link(self.root/'current',old)
        def fake_download(url,path,limit):path.write_text('v1.0.0')
        with patch.object(U,'download',side_effect=fake_download),self.assertRaises(ValueError):U.update()
        self.assertEqual(U.release_for(self.root/'current'),old)

    def test_rollback_probes_previous_then_swaps(self):
        old=self.release('v1.0.0');current=self.release('v2.0.0')
        U.atomic_link(self.root/'previous',old);U.atomic_link(self.root/'current',current)
        with patch.object(U,'probe') as probe:
            result=U.rollback();probe.assert_called_once()
        self.assertEqual(result['version'],'v1.0.0')
        self.assertEqual(U.release_for(self.root/'previous'),current)

    def test_download_failure_preserves_current(self):
        old=self.release('v1.0.0');U.atomic_link(self.root/'current',old)
        with patch.object(U,'download',side_effect=RuntimeError('fake interruption')),self.assertRaises(RuntimeError):U.update()
        self.assertEqual(U.release_for(self.root/'current'),old)

    def test_dry_run_has_no_remote_or_download(self):
        result=subprocess.run(['bash',str(REPO/'hosts/hyacinth/scripts/ntn-setup.sh'),'dry-run'],capture_output=True,text=True)
        self.assertEqual(result.returncode,0);self.assertIn('no download/SSH/secret/mutation',result.stdout)

    def test_timer_and_runtime_protection(self):
        unit=(REPO/'hosts/hyacinth/services/hermes-gateway/systemd/ntn-update.service').read_text()
        timer=(REPO/'hosts/hyacinth/services/hermes-gateway/systemd/ntn-update.timer').read_text()
        self.assertIn('ReadWritePaths=/opt/ntn',unit);self.assertIn('TimeoutStartSec=5min',unit)
        self.assertIn('RandomizedDelaySec=30min',timer);self.assertIn('Persistent=true',timer)
        self.assertNotIn('hermes-gateway.service',unit)


if __name__=='__main__':unittest.main()
