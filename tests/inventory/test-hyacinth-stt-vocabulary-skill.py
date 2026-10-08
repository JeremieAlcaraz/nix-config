#!/usr/bin/env python3
"""#851 targeted shipping tests. No SSH, actual private fixture Git checkout."""
import base64
import hashlib
import importlib.util
import json
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest import mock

ROOT=Path(__file__).resolve().parents[2]
SOURCE=ROOT/'hosts/hyacinth/scripts/install-stt-vocabulary-skill.py'
spec=importlib.util.spec_from_file_location('skill_delivery',SOURCE);c=importlib.util.module_from_spec(spec);spec.loader.exec_module(c)

class DeliveryTests(unittest.TestCase):
    def setUp(self):
        self.temp=tempfile.TemporaryDirectory();self.root=Path(self.temp.name).resolve()
        self.agents=self.root/'agents';self.agents.mkdir();self.runtime=self.root/'runtime';self.runtime.mkdir(mode=0o700)
        self.skill=self.agents/c.PREFIX;self.skill.parent.mkdir(parents=True)
        (self.runtime/'skills').symlink_to(self.agents/'harness/hermes-runtime/skills')
        (self.runtime/'config.yaml').write_text('stt: {provider: openai}\n')
        (self.runtime/'vocabulary').mkdir();(self.runtime/'vocabulary/dictionary.yaml').write_text('private fixture untouched\n')
        self.config=(self.runtime/'config.yaml').read_bytes();self.dictionary=(self.runtime/'vocabulary/dictionary.yaml').read_bytes()
        self.git('init','-b','review/existing-skill-patches');self.git('config','user.email','fixture@example.invalid');self.git('config','user.name','Fixture')
        (self.agents/'other.txt').write_text('old\n');self.git('add','other.txt');self.git('commit','-m','fixture')
        self.files={'SKILL.md':('---\nname: '+c.NAME+'\n---\n# Fixture\n').encode(),
                    'scripts/vocabulary-maintenance.py':b'# Fixture code\n','references/workflow.md':b'# Fixture procedure\n'}
        self.raw=self.payload();self.initial_branch=self.git('branch','--show-current')
    def tearDown(self):self.temp.cleanup()
    def git(self,*args):return subprocess.check_output(['git','-C',str(self.agents),*args],stderr=subprocess.DEVNULL)
    def payload(self,**updates):
        value={'format':1,'source_commit':self.git('rev-parse','HEAD').decode().strip(),
               'files':{n:base64.b64encode(v).decode() for n,v in self.files.items()}}
        value.update(updates);value['id']=c.sha(c.encoded(value));return c.encoded(value)
    def check(self):return c.check(self.runtime,self.agents,self.raw)
    def install(self,check=None):
        check=check or self.check()
        return c.install(self.runtime,self.agents,self.raw,check['context_sha'],f"INSTALL-SKILL:{check['bundle_id']}:{check['context_sha']}")
    def test_check_no_writes_and_no_recovery_or_discovery_claim(self):
        before=list(self.runtime.iterdir());report=self.check()
        self.assertTrue(report['read_only']);self.assertFalse(report['installed_files_match'])
        self.assertFalse(report['source_published_verified']);self.assertFalse(report['recovery_certified'])
        self.assertEqual(list(self.runtime.iterdir()),before);self.assertFalse(self.skill.exists())
    def test_install_preserves_dirty_review_branch_and_other_ignored_skill(self):
        (self.agents/'other.txt').write_text('unrelated edited\n')
        other=self.skill.parent/'other-skill';other.mkdir();(other/'SKILL.md').write_text('untracked live skill\n')
        head=self.git('rev-parse','HEAD');report=self.install();self.assertTrue(report['changed'])
        self.assertEqual(self.git('branch','--show-current'),self.initial_branch);self.assertEqual(self.git('rev-parse','HEAD'),head)
        self.assertEqual((self.agents/'other.txt').read_text(),'unrelated edited\n');self.assertEqual((other/'SKILL.md').read_text(),'untracked live skill\n')
        self.assertTrue(report['tracked_dirty']);self.assertFalse(report['activation_done']);self.assertFalse(report['restart_done'])
        self.assertEqual((self.runtime/'config.yaml').read_bytes(),self.config)
        self.assertEqual((self.runtime/'vocabulary/dictionary.yaml').read_bytes(),self.dictionary)
        for name,data in self.files.items():self.assertEqual((self.skill/name).read_bytes(),data)
        self.assertFalse(list(self.agents.glob('.stt-skill-stage-*')))
    def test_changed_context_during_stage_cleans_only_owned_stage(self):
        initial=self.check();calls=0
        def changed(*args):
            nonlocal calls
            calls+=1
            if calls==1:return initial
            stages=list(self.agents.glob('.stt-skill-stage-*'))
            self.assertEqual(len(stages),1);self.assertFalse(self.skill.exists())
            raise c.SafetyError('fixture_context_changed')
        with mock.patch.object(c,'check',side_effect=changed):
            with self.assertRaises(c.SafetyError):self.install(initial)
        self.assertFalse(self.skill.exists());self.assertFalse(list(self.agents.glob('.stt-skill-stage-*')))
        self.assertEqual((self.runtime/'config.yaml').read_bytes(),self.config)

    def test_concurrent_empty_destination_is_not_replaced(self):
        original=c.publish_directory;created=[]
        def concurrent(stage,destination):
            destination.mkdir();created.append(destination.stat().st_ino)
            return original(stage,destination)
        with mock.patch.object(c,'publish_directory',side_effect=concurrent):
            with self.assertRaisesRegex(c.SafetyError,'destination_appeared_no_overwrite'):self.install()
        self.assertEqual(self.skill.stat().st_ino,created[0]);self.assertEqual(list(self.skill.iterdir()),[])
        self.assertFalse(list(self.agents.glob('.stt-skill-stage-*')))
        self.assertEqual((self.runtime/'config.yaml').read_bytes(),self.config)
        self.assertEqual((self.runtime/'vocabulary/dictionary.yaml').read_bytes(),self.dictionary)

    def test_atomic_publication_never_replaces_file_or_dangling_link(self):
        for kind in ('file','symlink'):
            with self.subTest(kind=kind):
                stage=self.agents/'stage';stage.mkdir();(stage/'SKILL.md').write_text('new\n')
                destination=self.agents/'destination'
                if kind=='file':destination.write_text('original\n')
                else:destination.symlink_to(self.agents/'missing')
                with self.assertRaisesRegex(c.SafetyError,'destination_appeared_no_overwrite'):
                    c.publish_directory(stage,destination)
                if kind=='file':self.assertEqual(destination.read_text(),'original\n')
                else:self.assertTrue(destination.is_symlink())
                self.assertTrue(stage.is_dir());destination.unlink();(stage/'SKILL.md').unlink();stage.rmdir()

    def test_atomic_publication_unsupported_never_falls_back_to_rename(self):
        stage=self.agents/'stage';stage.mkdir();destination=self.agents/'destination'
        with mock.patch.object(c.sys,'platform','unsupported'),mock.patch.object(c.os,'rename') as rename:
            with self.assertRaisesRegex(c.SafetyError,'atomic_noreplace_unsupported'):c.publish_directory(stage,destination)
        rename.assert_not_called();self.assertTrue(stage.exists());self.assertFalse(destination.exists())

    def test_linux_binding_flags_and_unsupported_filesystem_fail_closed(self):
        stage=self.agents/'stage';stage.mkdir();destination=self.agents/'destination'
        operation=mock.Mock(return_value=-1);libc=mock.Mock(renameat2=operation)
        with mock.patch.object(c.sys,'platform','linux'),mock.patch.object(c.ctypes,'CDLL',return_value=libc),\
             mock.patch.object(c.ctypes,'get_errno',return_value=c.errno.EOPNOTSUPP),mock.patch.object(c.os,'rename') as rename:
            with self.assertRaisesRegex(c.SafetyError,'atomic_noreplace_unsupported'):c.publish_directory(stage,destination)
        self.assertEqual(operation.call_args.args[0],-100);self.assertEqual(operation.call_args.args[-1],1)
        rename.assert_not_called();self.assertTrue(stage.exists());self.assertFalse(destination.exists())

    def test_idempotence(self):
        self.install();self.assertFalse(self.install()['changed'])
    def test_bad_confirmation_no_lock_no_files(self):
        r=self.check()
        with self.assertRaises(c.SafetyError):c.install(self.runtime,self.agents,self.raw,r['context_sha'],'oui')
        self.assertFalse(self.skill.exists());self.assertFalse((self.runtime/'.stt-vocabulary-skill-install.lock').exists())
    def test_stale_config_dictionary_or_git_context(self):
        r=self.check();(self.runtime/'config.yaml').write_text('changed\n')
        with self.assertRaises(c.SafetyError):self.install(r)
        self.assertFalse(self.skill.exists())
    def test_existing_different_file_and_extra_file_refused(self):
        self.install();(self.skill/'SKILL.md').write_text('live modification\n')
        with self.assertRaisesRegex(c.SafetyError,'no_overwrite'):self.check()
        (self.skill/'SKILL.md').write_bytes(self.files['SKILL.md']);(self.skill/'extra.txt').write_text('keep\n')
        with self.assertRaisesRegex(c.SafetyError,'no_overwrite'):self.check()
    def test_symlink_destination_category_or_runtime_skills_refused(self):
        self.skill.symlink_to(self.root)
        with self.assertRaises(c.SafetyError):self.check()
        self.skill.unlink();(self.runtime/'skills').unlink();(self.runtime/'skills').mkdir()
        with self.assertRaisesRegex(c.SafetyError,'real_agents'):self.check()
    def test_manifest_tamper_extra_path_and_oversize(self):
        obj=json.loads(self.raw);obj['files']['SKILL.md']='BAD'
        with self.assertRaises(c.SafetyError):c.unpack(c.encoded(obj))
        with self.assertRaises(c.SafetyError):c.unpack(self.payload(files={**obj['files'],'../outside':'QQ=='}))
        with self.assertRaises(c.SafetyError):c.unpack(b' '* (c.LIMIT+1))
    def test_bundle_requires_committed_source_and_is_private(self):
        self.skill.mkdir()
        for name,data in self.files.items():
            p=self.skill/name;p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(data)
        destination=self.root/'bundle.json'
        with self.assertRaises(c.SafetyError):c.bundle(self.agents,destination)
        self.git('add','.');self.git('commit','-m','fixture skill')
        report=c.bundle(self.agents,destination);self.assertEqual(destination.stat().st_mode&0o777,0o600)
        self.assertEqual(report['source_commit'],self.git('rev-parse','HEAD').decode().strip())
        (self.skill/'SKILL.md').write_text('uncommitted\n')
        with self.assertRaises(c.SafetyError):c.bundle(self.agents,self.root/'another.json')
    def test_native_probe_is_disposable_scrubs_env_and_blocks_network(self):
        source=self.root/'hermes';(source/'tools').mkdir(parents=True);(source/'tools/skills_tool.py').write_text('# native fixture\n')
        (source/'venv/bin').mkdir(parents=True);(source/'venv/bin/python').write_text('# mock executable\n')
        with mock.patch.object(c.subprocess,'run',return_value=subprocess.CompletedProcess([],0,b'{"discovered":true,"main_viewed":true,"reference_viewed":true}',b'')) as run:
            report=c.probe(source,self.raw)
        self.assertFalse(report['live_skill_installed']);self.assertFalse(report['real_agent_dialogue_tested'])
        self.assertEqual(set(run.call_args.kwargs['env']),{'PATH','HOME','HERMES_HOME','LANG'})
        self.assertIn('socket.socket.connect=blocked',run.call_args.args[0][4])
        self.assertFalse(Path(run.call_args.kwargs['env']['HOME']).exists())
        self.assertEqual((self.runtime/'config.yaml').read_bytes(),self.config)

    def test_no_bulk_sync_or_restart_commands(self):
        shell=(SOURCE.with_suffix('.sh')).read_text()
        self.assertIn('pct exec 113',shell);self.assertIn('/usr/bin/python3 -I -B',shell)
        self.assertNotIn('rsync',shell);self.assertNotIn('systemctl',shell);self.assertNotIn('git reset',SOURCE.read_text())

if __name__=='__main__':unittest.main()
