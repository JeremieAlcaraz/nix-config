import copy
from concurrent.futures import ThreadPoolExecutor
import importlib.util
import io
import json
from pathlib import Path
import subprocess
import tarfile
import tempfile
import threading
import unittest
from unittest.mock import patch

SCRIPT = Path(__file__).resolve().parents[2]/"hosts/hyacinth/scripts/configure-stt-vocabulary.py"
spec = importlib.util.spec_from_file_location("stt_vocabulary_control", SCRIPT)
c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)

CONFIG = '''# Keep this comment and private data.
stt:
  provider: openai
  language: fr
  prompt: "Notion. Créer une tâche."\n  openai:
    model: whisper-1
    language: fr
private_other_section:
  credential: NEVER-PRINT-THIS
'''.encode()


class ControlTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(); self.addCleanup(self.temp.cleanup)
        self.root = Path(self.temp.name)
        self.runtime = self.root/"runtime"; self.runtime.mkdir(mode=0o700)
        self.config = self.runtime/"config.yaml"; self.config.write_bytes(CONFIG); self.config.chmod(0o600)
        self.source = self.root/"source"; self.source.mkdir()
        self.agents = self.root/"agents"
        for path in c.PLUGIN_FILES:
            p=self.agents/"harness/hermes-runtime/plugins/stt-vocabulary"/path
            p.parent.mkdir(parents=True,exist_ok=True); p.write_bytes(b"public-plugin\n")
        for path in c.COMPILER_FILES:
            p=self.agents/"harness/hermes-runtime/vocabulary"/path
            p.parent.mkdir(parents=True,exist_ok=True); p.write_bytes(b"public-compiler\n")
        self.bundle = self.root/"bundle.tar"
        self.info = c.build_bundle(self.agents, self.bundle)
        self.contents = self.bundle.read_bytes(); self.id = self.info["bundle_sha"]
        self.native = patch.object(c,"native_contract",return_value={"core_sha":c.CORE_SHA})
        self.native.start(); self.addCleanup(self.native.stop)
        self.pip = patch.object(c.subprocess,"run",return_value=subprocess.CompletedProcess([],0,b"",b""))
        self.pip_mock = self.pip.start(); self.addCleanup(self.pip.stop)
        self.venv = patch.object(c.venv.EnvBuilder,"create",side_effect=lambda path:path.mkdir(mode=0o700))
        self.venv.start(); self.addCleanup(self.venv.stop)

    def approval(self, action):
        revision=c.sha(self.config.read_bytes())
        return revision, f"{action.upper()}:{self.id}:{revision}"

    def install(self):
        revision, confirmation=self.approval("install")
        return c.install(self.runtime,self.source,self.contents,self.id,revision,confirmation)

    def switch(self, enable):
        revision, confirmation=self.approval("enable" if enable else "rollback")
        with patch.object(c,"worker",return_value={"tokens":40,"characters":80,"selected_count":3,"excluded_count":0}), patch.object(c,"cold_probe",return_value={"ok":True}):
            return c.switch(self.runtime,self.source,self.id,revision,confirmation,enable=enable)

    def test_check_is_read_only(self):
        before = sorted(str(p) for p in self.runtime.rglob("*"))
        result=c.check(self.runtime,self.source)
        self.assertTrue(result["read_only"])
        self.assertFalse(result["enabled"])
        self.assertEqual(sorted(str(p) for p in self.runtime.rglob("*")),before)
        self.assertEqual(self.config.read_bytes(),CONFIG)
        self.pip_mock.assert_not_called()

    def test_config_owned_hook_conflicts_are_reported_and_block_mutations(self):
        cases = [
            ({"pre_transcription": [{"command": "PRIVATE-COMMAND"}]}, "shell_pre_transcription"),
            ({"outbound": [{"url": "https://PRIVATE-ENDPOINT", "events": ["pre_transcription"]}]}, "outbound_pre_transcription"),
            (["malformed"], "hooks_unreviewed_shape"),
            ({"outbound": [{"events": "pre_transcription"}]}, "outbound_unreviewed_shape"),
        ]
        self.install()
        for hooks, category in cases:
            with self.subTest(category=category):
                document = yaml_load(CONFIG); document["hooks"] = hooks
                raw = c.yaml.safe_dump(document).encode(); self.config.write_bytes(raw)
                report = c.check(self.runtime, self.source)
                self.assertIn(category, report["configured_hook_conflicts"])
                self.assertNotIn("PRIVATE-", json.dumps(report))
                with self.assertRaisesRegex(c.SafetyError, "configured_pre_transcription_hooks_need_review"):
                    self.install()
                with self.assertRaisesRegex(c.SafetyError, "configured_pre_transcription_hooks_need_review"):
                    self.switch(True)
                with self.assertRaisesRegex(c.SafetyError, "configured_pre_transcription_hooks_need_review"):
                    c.cold_probe(self.source, self.root/"release", self.root/"dictionary.yaml", document)
                self.assertEqual(self.config.read_bytes(), raw)
                # Config-owned conflicts must never make rollback unavailable.
                self.switch(False)
                self.assertEqual(yaml_load(self.config.read_bytes())["hooks"], hooks)

    def test_unrelated_config_hooks_do_not_block_vocabulary(self):
        document = yaml_load(CONFIG)
        document["hooks"] = {"pre_transcription": [], "post_tool_call": [{"command": "true"}],
                             "outbound": [{"url": "https://private", "events": ["post_tool_call"]}]}
        self.config.write_bytes(c.yaml.safe_dump(document).encode())
        self.assertEqual(c.check(self.runtime, self.source)["configured_hook_conflicts"], [])
        self.install()
        self.switch(True)
        self.assertEqual(yaml_load(self.config.read_bytes())["hooks"], document["hooks"])

    def test_public_probe_does_not_create_personal_dictionary_or_enable(self):
        self.install()
        paths = []
        def public_worker(release, dictionary, base):
            paths.append(dictionary)
            self.assertEqual(dictionary.read_bytes(), b"public-compiler\n")
            return {"tokens": 40, "selected_count": 3}
        with patch.object(c, "worker", side_effect=public_worker), patch.object(c, "cold_probe", return_value={"ok": True}):
            report = c.probe(self.runtime, self.source, self.id)
        self.assertTrue(report["public_fixture_only"])
        self.assertFalse(report["activation_done"])
        self.assertFalse(paths[0].exists())
        self.assertFalse((self.runtime/"vocabulary/dictionary.yaml").exists())
        self.assertEqual(self.config.read_bytes(), CONFIG)

    def test_static_prompt_patch_changes_only_reviewed_scalar(self):
        raw = CONFIG.replace("Notion. Créer une tâche.".encode(), c.PREVIOUS_STATIC_PROMPT.encode())
        updated = c.patch_static_prompt(raw)
        before = yaml_load(raw); after = yaml_load(updated)
        before["stt"]["prompt"] = c.APPROVED_STATIC_PROMPT
        self.assertEqual(before, after)
        self.assertIn(b"NEVER-PRINT-THIS", updated)
        self.assertTrue(updated.startswith(b"# Keep this comment"))
        self.assertEqual(c.patch_static_prompt(updated), updated)
        with self.assertRaises(c.SafetyError): c.patch_static_prompt(CONFIG)

    def init_fixture(self):
        self.install()
        self.config.write_bytes(CONFIG.replace("Notion. Créer une tâche.".encode(), c.PREVIOUS_STATIC_PROMPT.encode()))
        proposal = {"id": "a"*24, "target": str(self.runtime/"vocabulary/dictionary.yaml"),
                    "kind": "init", "before": None, "base_sha256": None, "after": {"fixture": True}}
        revision = c.sha(self.config.read_bytes())
        confirmation = f"INIT:{proposal['id']}:{self.id}:{revision}"
        return proposal, revision, confirmation

    def test_initialize_requires_exact_confirmation_and_expected_target(self):
        p, revision, confirmation = self.init_fixture()
        with self.assertRaises(c.SafetyError):
            c.initialize(self.runtime, self.source, self.id, revision, p["id"], json.dumps(p).encode(), "wrong")
        p["target"] = "/unreviewed/dictionary.yaml"
        with self.assertRaises(c.SafetyError):
            c.initialize(self.runtime, self.source, self.id, revision, p["id"], json.dumps(p).encode(), confirmation)
        self.assertFalse((self.runtime/"vocabulary").exists())

    def test_initialize_validates_before_writing_and_keeps_plugin_inactive(self):
        p, revision, confirmation = self.init_fixture()
        calls = []
        def process(command, **kwargs):
            calls.append(command)
            self.assertEqual(kwargs["env"], c.PRIVATE_ENV)
            if len(calls) == 1: return subprocess.CompletedProcess([], 0, b'{"valid":true}', b'')
            c.atomic(self.runtime/"vocabulary/dictionary.yaml", b"fixture: true\n", replace=False)
            return subprocess.CompletedProcess([], 0, b'{"changed":true}', b'')
        self.pip_mock.side_effect = process
        with patch.object(c, "worker", return_value={"tokens":50}), patch.object(c, "cold_probe", return_value={"ok":True}):
            result = c.initialize(self.runtime, self.source, self.id, revision, p["id"], json.dumps(p).encode(), confirmation)
        self.assertFalse(result["activation_done"])
        self.assertTrue(result["static_prompt_changed"])
        self.assertEqual(yaml_load(self.config.read_bytes())["stt"]["prompt"], c.APPROVED_STATIC_PROMPT)
        self.assertNotIn(c.NAME, yaml_load(self.config.read_bytes()).get("plugins", {}).get("enabled", []))
        self.assertEqual((self.runtime/"vocabulary/dictionary.yaml").stat().st_mode & 0o777, 0o600)

    def test_invalid_initialization_proposal_writes_neither_file(self):
        p, revision, confirmation = self.init_fixture()
        raw = self.config.read_bytes()
        self.pip_mock.return_value = subprocess.CompletedProcess([], 2, b'', b'PRIVATE ERROR')
        with self.assertRaisesRegex(c.SafetyError, "initialization_proposal_invalid"):
            c.initialize(self.runtime, self.source, self.id, revision, p["id"], json.dumps(p).encode(), confirmation)
        self.assertEqual(self.config.read_bytes(), raw)
        self.assertFalse((self.runtime/"vocabulary").exists())

    def test_pause_name_requires_inactive_plugin_and_exact_confirmation(self):
        self.install()
        revision=c.sha(self.config.read_bytes())
        with self.assertRaisesRegex(c.SafetyError,'exact_pause_confirmation_required'):
            c.pause_name(self.runtime,self.source,self.id,proposal_id='a'*24,config_sha=revision,confirmation='wrong')
        document=yaml_load(CONFIG);document['plugins']={'enabled':[c.NAME]}
        self.config.write_bytes(c.yaml.safe_dump(document).encode())
        with self.assertRaisesRegex(c.SafetyError,'pause_requires_inactive_plugin'):
            c.pause_name(self.runtime,self.source,self.id)

    def test_pause_propose_isolated_worker_does_not_touch_config(self):
        self.install();self.pip_mock.reset_mock()
        self.pip_mock.return_value=subprocess.CompletedProcess([],0,b'{"proposal_id":"aaaaaaaaaaaaaaaaaaaaaaaa","dictionary_changed":false}',b'')
        report=c.pause_name(self.runtime,self.source,self.id)
        self.assertFalse(report['dictionary_changed']);self.assertFalse(report['activation_done'])
        self.assertEqual(self.config.read_bytes(),CONFIG)
        self.assertEqual(self.pip_mock.call_args.kwargs['env'],c.PRIVATE_ENV)

    def test_pack_is_whitelisted_deterministic_and_verified(self):
        (self.agents/"harness/hermes-runtime/vocabulary/dictionary.yaml").write_text("PERSONAL DATA")
        second=self.root/"second.tar"; c.build_bundle(self.agents,second)
        self.assertEqual(second.read_bytes(),self.contents)
        raw=c.unpack_bundle(self.contents,self.id)
        self.assertEqual(set(raw),c.PAYLOAD_FILES|{"manifest.json"})
        self.assertNotIn(b"PERSONAL DATA",self.contents)
        for contents,digest in [(self.contents+b"corrupt",self.id),(self.contents,"bad")]:
            with self.assertRaises(c.SafetyError): c.unpack_bundle(contents,digest)

    def test_archive_traversal_symlink_duplicate_rejected(self):
        raw=c.unpack_bundle(self.contents,self.id)
        for kind in ("traversal","symlink","duplicate"):
            output=io.BytesIO()
            with tarfile.open(fileobj=output,mode="w") as archive:
                for n,(name,data) in enumerate(raw.items()):
                    entry=tarfile.TarInfo(("../../config.yaml" if kind=="traversal" else "manifest.json") if n==1 and kind!="symlink" else name)
                    entry.size=len(data)
                    if n==1 and kind=="symlink": entry.type=tarfile.SYMTYPE; entry.linkname="/root/.env"; entry.size=0
                    archive.addfile(entry,io.BytesIO(data) if entry.isfile() else None)
            contents=output.getvalue()
            with self.subTest(kind=kind),self.assertRaises(c.SafetyError):
                c.unpack_bundle(contents,c.sha(contents))

    def test_missing_or_stale_confirmation_refuses_install(self):
        revision, confirmation=self.approval("install")
        for digest,token in [(revision,None),(revision,"ENABLE:wrong"),("0"*64,confirmation)]:
            with self.subTest(digest=digest),self.assertRaises(c.SafetyError):
                c.install(self.runtime,self.source,self.contents,self.id,digest,token)
        self.assertFalse((self.runtime/".stt-vocabulary-releases").exists())
        self.assertEqual(self.config.read_bytes(),CONFIG)
        self.pip_mock.assert_not_called()

    def test_install_private_env_never_enables_or_touches_checkout(self):
        result=self.install()
        self.assertFalse(result["enabled"]); self.assertFalse(result["restart_done"])
        self.assertEqual(self.config.read_bytes(),CONFIG)
        pointer=self.runtime/"plugins/stt-vocabulary"
        self.assertTrue(pointer.is_symlink())
        release=c.installed_release(self.runtime,self.id)
        self.assertEqual(pointer.resolve(),(release/"plugin").resolve())
        for path in release.rglob("*"):
            self.assertEqual(path.stat().st_mode&0o077,0)
        command=self.pip_mock.call_args.args[0]
        self.assertEqual(command[0],str(release/".venv/bin/python"))
        self.assertIn("--isolated",command)
        self.assertNotIn("/root/c/hermes-agent/venv",str(command))
        self.assertEqual(self.pip_mock.call_args.kwargs["env"],c.PIP_ENV)
        self.assertEqual(c.PIP_ENV["PIP_CONFIG_FILE"],"/dev/null")
        self.assertIn("--only-binary=:all:",command)
        self.assertFalse(self.install()["changed"])

    def test_active_plugin_requires_disable_before_update(self):
        parsed=yaml_load(CONFIG); parsed["plugins"]={"enabled":[c.NAME]}
        self.config.write_text(c.yaml.safe_dump(parsed,sort_keys=False))
        with self.assertRaises(c.SafetyError): self.install()
        self.pip_mock.assert_not_called()

    def test_enable_only_changes_own_plugin_keys_and_rollback(self):
        self.install(); before=yaml_load(self.config.read_bytes())
        enabled=self.switch(True)
        self.assertTrue(enabled["enabled"]); self.assertFalse(enabled["restart_done"])
        after=yaml_load(self.config.read_bytes())
        self.assertEqual({k:v for k,v in after.items() if k!="plugins"},before)
        self.assertEqual(after["plugins"]["enabled"],[c.NAME])
        self.assertEqual(after["plugins"]["entries"][c.NAME]["settings"]["dictionary_path"],str(self.runtime/"vocabulary/dictionary.yaml"))
        self.assertEqual(Path(enabled["backup"]).read_bytes(),CONFIG)
        self.assertEqual(Path(enabled["backup"]).stat().st_mode&0o777,0o600)
        self.assertFalse(self.switch(True)["changed"])
        self.assertFalse(self.switch(False)["enabled"])
        disabled=yaml_load(self.config.read_bytes())
        self.assertEqual(disabled["stt"],before["stt"])
        self.assertIn(c.NAME,disabled["plugins"]["disabled"])

    def test_reviewed_update_after_rollback_preserves_dictionary_and_stt(self):
        self.install(); self.switch(True); self.switch(False)
        old_id=self.id
        source=self.agents/"harness/hermes-runtime/plugins/stt-vocabulary/__init__.py"
        source.write_bytes(source.read_bytes()+b"new reviewed version\n")
        path=self.root/"update.tar"; info=c.build_bundle(self.agents,path)
        self.id=info["bundle_sha"]; self.contents=path.read_bytes()
        self.assertNotEqual(self.id,old_id)
        self.install(); self.switch(True)
        config=yaml_load(self.config.read_bytes())
        settings=config["plugins"]["entries"][c.NAME]["settings"]
        self.assertIn(self.id,settings["compiler_python"])
        self.assertEqual(settings["dictionary_path"],str(self.runtime/"vocabulary/dictionary.yaml"))
        self.assertEqual(config["stt"],yaml_load(CONFIG)["stt"])

    def test_concurrent_enable_requests_share_lock_and_reject_stale_revision(self):
        self.install(); revision,confirmation=self.approval("enable")
        started=threading.Event(); finish=threading.Event()
        def slow(*args):
            started.set(); finish.wait(3)
            return {"tokens":40,"characters":80,"selected_count":3,"excluded_count":0}
        def enable():
            try: return c.switch(self.runtime,self.source,self.id,revision,confirmation,enable=True)["changed"]
            except c.SafetyError: return False
        with patch.object(c,"worker",side_effect=slow),patch.object(c,"cold_probe",return_value={"ok":True}),ThreadPoolExecutor(max_workers=2) as pool:
            first=pool.submit(enable)
            try:
                self.assertTrue(started.wait(2)); second=pool.submit(enable)
            finally: finish.set()
            self.assertEqual([first.result(timeout=3),second.result(timeout=3)].count(True),1)
        self.assertEqual(yaml_load(self.config.read_bytes())["plugins"]["enabled"],[c.NAME])

    def test_failed_compiler_or_other_enabled_plugin_never_enables(self):
        self.install(); before=self.config.read_bytes()
        revision, confirmation=self.approval("enable")
        with patch.object(c,"worker",side_effect=c.SafetyError("compiler_failed")),self.assertRaises(c.SafetyError):
            c.switch(self.runtime,self.source,self.id,revision,confirmation,enable=True)
        self.assertEqual(self.config.read_bytes(),before)
        cfg=yaml_load(before); cfg["plugins"]={"enabled":["other"]}
        self.config.write_text(c.yaml.safe_dump(cfg))
        with self.assertRaises(c.SafetyError): self.switch(True)
        self.assertEqual(yaml_load(self.config.read_bytes())["plugins"]["enabled"],["other"])

    def test_rollback_works_after_missing_release_core_drift_and_changed_stt(self):
        self.install(); self.switch(True)
        release=self.runtime/".stt-vocabulary-releases"/self.id
        (release/"bundle.tar").unlink()
        cfg=yaml_load(self.config.read_bytes()); cfg["stt"]["provider"]="local"
        self.config.write_text(c.yaml.safe_dump(cfg))
        with patch.object(c,"native_contract",side_effect=c.SafetyError("new_core")):
            self.switch(False)
        self.assertEqual(yaml_load(self.config.read_bytes())["stt"]["provider"],"local")

    def test_payload_tampering_refuses_enable(self):
        self.install()
        target=self.runtime/".stt-vocabulary-releases"/self.id/"plugin/__init__.py"
        target.write_text("modified")
        with self.assertRaises(c.SafetyError): self.switch(True)
        self.assertEqual(self.config.read_bytes(),CONFIG)

    def test_symlink_and_shared_config_refused(self):
        self.config.chmod(0o644)
        with self.assertRaises(c.SafetyError): c.check(self.runtime,self.source)
        self.config.chmod(0o600)
        self.config.rename(self.runtime/"real-config")
        self.config.symlink_to(self.runtime/"real-config")
        with self.assertRaises(c.SafetyError): c.check(self.runtime,self.source)

    def test_patch_preserves_other_comments_sections_and_entries(self):
        original=CONFIG+b'''plugins:
  enabled: []
  entries:
    other:
      settings: {keep: yes}
# NEXT COMMENT MUST SURVIVE
next_section:
  keep: true
'''
        before=yaml_load(original)
        plugins=copy.deepcopy(before["plugins"]); plugins["enabled"]=[c.NAME]
        updated=c.patch_config(original,plugins)
        self.assertIn(b"# NEXT COMMENT MUST SURVIVE",updated)
        after=yaml_load(updated)
        self.assertEqual(after["plugins"]["entries"],before["plugins"]["entries"])
        self.assertEqual(after["private_other_section"],before["private_other_section"])
        self.assertEqual(after["next_section"],before["next_section"])
        self.assertTrue(updated.startswith(CONFIG))

    def test_duplicate_yaml_flow_plugin_and_wrong_baseline_refused(self):
        for contents in [CONFIG+b"stt: {}\n",CONFIG+b"plugins: {enabled: []}\n"]:
            with self.subTest(contents=contents),self.assertRaises(c.SafetyError):
                if b"stt: {}" in contents:
                    self.config.write_bytes(contents); c.load_config(self.runtime)
                else: c.patch_config(contents,{"enabled":[c.NAME]})
        self.config.write_bytes(CONFIG.replace(b"whisper-1",b"another-model"))
        with self.assertRaises(c.SafetyError): c.load_config(self.runtime)

    def test_source_hash_drift_is_detected(self):
        self.native.stop()
        path=self.source/"test.py"; path.write_bytes(b"reviewed")
        with patch.object(c,"CORE_FILES",{"test.py":c.sha(b"reviewed")}):
            self.assertEqual(c.native_contract(self.source)["files_verified"],1)
            path.write_bytes(b"changed")
            with self.assertRaises(c.SafetyError): c.native_contract(self.source)

    def test_cold_probe_isolates_config_env_cwd_and_never_copies_credentials(self):
        expected={"ok":True,"hook_count":1,"model":"whisper-1","language_override":None,
                  "native_limiter_unchanged":True,"network_blocked":True,"backend_mocked":True}
        self.pip_mock.return_value=subprocess.CompletedProcess([],0,json.dumps(expected).encode(),b"")
        release=self.root/"release"
        self.assertEqual(c.cold_probe(self.source,release,self.root/"dictionary.yaml",yaml_load(CONFIG)),expected)
        call=self.pip_mock.call_args
        self.assertNotIn("NEVER-PRINT",call.kwargs["input"].decode())
        self.assertNotEqual(call.kwargs["env"]["HERMES_HOME"],str(self.runtime))
        self.assertEqual(call.kwargs["env"]["HOME"],call.kwargs["env"]["HERMES_HOME"])
        self.assertEqual(str(call.kwargs["cwd"]),call.kwargs["env"]["HOME"])
        self.assertFalse(Path(call.kwargs["cwd"]).exists())
        self.assertNotIn("VOICE_TOOLS_OPENAI_KEY",call.kwargs["env"])

    def test_foreign_plugin_collision_refused_before_installing_dependencies(self):
        (self.runtime/"plugins/stt-vocabulary").mkdir(parents=True)
        with self.assertRaises(c.SafetyError): self.install()
        self.pip_mock.assert_not_called()
        self.assertFalse((self.runtime/".stt-vocabulary-releases").exists())

    def test_uv_installs_into_only_the_private_venv_without_ensurepip(self):
        original = c.Path.is_file
        with patch.object(c.importlib.util, "find_spec", return_value=None), patch.object(
                c.Path, "is_file", autospec=True,
                side_effect=lambda p: True if p == c.Path("/root/.local/bin/uv") else original(p)):
            self.install()
        command = self.pip_mock.call_args.args[0]
        self.assertEqual(command[0], "/root/.local/bin/uv")
        self.assertIn("--no-config", command)
        self.assertIn("--no-python-downloads", command)
        self.assertIn("--only-binary=:all:", command)
        self.assertEqual(command[command.index("--python")+1], str(self.runtime/".stt-vocabulary-releases"/self.id/".venv/bin/python"))
        self.assertEqual(self.pip_mock.call_args.kwargs["env"], c.PIP_ENV)
        self.assertEqual(self.config.read_bytes(), CONFIG)

    def test_incomplete_recovery_requires_explicit_confirmation_and_retains_old_stage(self):
        self.pip_mock.return_value = subprocess.CompletedProcess([], 1, b"", b"")
        with self.assertRaises(c.SafetyError): self.install()
        revision, old_confirmation = self.approval("install")
        with self.assertRaisesRegex(c.SafetyError, "exact_confirmation_required"):
            c.install(self.runtime, self.source, self.contents, self.id, revision, old_confirmation, recover_incomplete=True)
        self.pip_mock.return_value = subprocess.CompletedProcess([], 0, b"", b"")
        result = c.install(self.runtime, self.source, self.contents, self.id, revision,
                           f"INSTALL-RECOVER:{self.id}:{revision}", recover_incomplete=True)
        self.assertTrue(result["installed"])
        failed = list((self.runtime/".stt-vocabulary-releases").glob(".failed-*"))
        self.assertEqual(len(failed), 1)
        self.assertEqual((failed[0]/"bundle.tar").read_bytes(), self.contents)
        self.assertEqual(self.config.read_bytes(), CONFIG)

    def test_incomplete_recovery_refuses_changed_payload(self):
        self.pip_mock.return_value = subprocess.CompletedProcess([], 1, b"", b"")
        with self.assertRaises(c.SafetyError): self.install()
        release = self.runtime/".stt-vocabulary-releases"/self.id
        (release/"plugin/__init__.py").write_text("unreviewed")
        revision, _ = self.approval("install")
        with self.assertRaisesRegex(c.SafetyError, "installed_payload_changed"):
            c.install(self.runtime, self.source, self.contents, self.id, revision,
                      f"INSTALL-RECOVER:{self.id}:{revision}", recover_incomplete=True)
        self.assertTrue(release.exists())
        self.assertFalse(list(release.parent.glob(".failed-*")))

    def test_partial_dependency_install_never_publishes_plugin(self):
        self.pip_mock.return_value=subprocess.CompletedProcess([],1,b"",b"SECRET diagnostic")
        with self.assertRaises(c.SafetyError): self.install()
        self.assertFalse((self.runtime/"plugins/stt-vocabulary").exists())
        self.assertEqual(self.config.read_bytes(),CONFIG)
        with self.assertRaises(c.SafetyError): self.install()


def yaml_load(text): return c.yaml.load(text,Loader=c.UniqueLoader)


if __name__=="__main__": unittest.main()
