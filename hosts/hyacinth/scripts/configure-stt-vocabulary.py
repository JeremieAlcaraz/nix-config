#!/usr/bin/env python3
"""#850 : bundle whitelisté, check readonly, install/enable/rollback gardés.

Jamais de restart, import Hermes, accès auth/.env, Git reset ou appel STT.
Installation = venv privé + payload immutable ; enable/rollback = clés plugin seules.
"""
from __future__ import annotations
import argparse
import copy
import hashlib
import fcntl
from functools import wraps
import io
import importlib.util
import json
import os
from pathlib import Path
import stat
import subprocess
import sys
import tarfile
import tempfile
import venv
import uuid

import yaml

NAME = "stt-vocabulary"
CORE_SHA = "83eef741bd07d5d39d5d5ecb4b9bba022c9544fb"
CORE_FILES = {
    "hermes_cli/plugins.py": "51c7fdd506b187c8713e706a7b264614902b28039e79875770e4b120180b423c",
    "hermes_cli/plugins_dispatch.py": "fd1185e23edb80234e3f816a2fbbf990cdab37a3bf5c3d98b38337c7dd50e330",
    "tools/transcription_command.py": "5ba1d9124bd21de32f1d2b4b69bc6d435bff8abf68a68e281dbff1642245ed9c",
    "agent/model_metadata.py": "b93bcdb69c2c182178fcc82eb618df72fe40fce28a900e1e276760858d8c5643",
    "tools/transcription_tools.py": "1b838d8e5d83a862cc3f6dceec899f2cacc0bc9748b0977546066eb3af903f90",
}
PLUGIN_FILES = ("__init__.py", "plugin.yaml", "bridge.py", "cold_probe.py")
COMPILER_FILES = ("vocabulary.py", "cli.py", "schema.yaml", "dictionary.example.yaml", "requirements.lock.txt", "assets/multilingual.tiktoken", "assets/WHISPER-LICENSE")
PAYLOAD_FILES = {"plugin/"+p for p in PLUGIN_FILES} | {"plugin/vocabulary/"+p for p in COMPILER_FILES}
PRIVATE_ENV = {"PATH": "/usr/bin:/bin", "HOME": "/nonexistent", "LANG": "C.UTF-8"}
PIP_ENV = {**PRIVATE_ENV, "PIP_CONFIG_FILE": os.devnull}


class SafetyError(ValueError):
    pass


class UniqueLoader(yaml.SafeLoader):
    pass


def mapping(loader, node, deep=False):
    result = {}
    for key_node, value_node in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if not isinstance(key, str) or key in result:
            raise SafetyError("yaml_duplicate_or_nonstring_key")
        result[key] = loader.construct_object(value_node, deep=deep)
    return result


UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, mapping)


def sha(raw):
    return hashlib.sha256(raw).hexdigest()


def native_contract(source):
    for relative, expected in CORE_FILES.items():
        if sha((source / relative).read_bytes()) != expected:
            raise SafetyError("native_contract_drift_re_review_required")
    return {"core_sha": CORE_SHA, "files_verified": len(CORE_FILES), "prompt_tokens": 223, "prompt_characters": 896}


def build_bundle(agents, destination):
    root = agents  # hermes-config checkout root (infra#902)
    files = {}
    for relative in PLUGIN_FILES:
        files["plugin/"+relative] = root / "plugins" / NAME / relative
    for relative in COMPILER_FILES:
        files["plugin/vocabulary/"+relative] = root / "vocabulary" / relative
    if any(path.is_symlink() or not path.is_file() for path in files.values()):
        raise SafetyError("bundle_source_not_regular")
    raw = {key: path.read_bytes() for key, path in files.items()}
    manifest = {"format_version": 1, "core_sha": CORE_SHA, "files": {k: sha(v) for k, v in raw.items()}}
    raw["manifest.json"] = json.dumps(manifest, sort_keys=True).encode()
    output = io.BytesIO()
    with tarfile.open(fileobj=output, mode="w") as archive:
        for key in sorted(raw):
            entry = tarfile.TarInfo(key); entry.size = len(raw[key]); entry.mode = 0o600
            archive.addfile(entry, io.BytesIO(raw[key]))
    contents = output.getvalue()
    if destination.exists() or destination.is_symlink():
        raise SafetyError("bundle_destination_exists")
    atomic(destination, contents, replace=False)
    return {"bundle_sha": sha(contents), "bytes": len(contents), "path": str(destination), "core_sha": CORE_SHA}


def unpack_bundle(contents, expected):
    if not expected or sha(contents) != expected or len(contents) > 2*1024*1024:
        raise SafetyError("bundle_hash_or_size_mismatch")
    with tarfile.open(fileobj=io.BytesIO(contents), mode="r:") as archive:
        entries = archive.getmembers()
        if len(entries) != len(PAYLOAD_FILES)+1 or {m.name for m in entries} != PAYLOAD_FILES | {"manifest.json"}:
            raise SafetyError("bundle_names_not_whitelisted")
        if any(not m.isfile() or m.size > 1024*1024 for m in entries):
            raise SafetyError("bundle_nonregular_or_oversized")
        raw = {m.name: archive.extractfile(m).read() for m in entries}  # Aucun extractall/traversal.
    manifest = json.loads(raw["manifest.json"])
    if (set(manifest) != {"format_version", "core_sha", "files"} or manifest["format_version"] != 1
            or manifest["core_sha"] != CORE_SHA or set(manifest["files"]) != PAYLOAD_FILES):
        raise SafetyError("bundle_manifest_invalid")
    if any(sha(raw[k]) != manifest["files"][k] for k in PAYLOAD_FILES):
        raise SafetyError("bundle_payload_invalid")
    return raw


def private_dir(path):
    if path.is_symlink():
        raise SafetyError("directory_symlink_refused")
    if not path.parent.exists():
        private_dir(path.parent)
    path.mkdir(mode=0o700, exist_ok=True)
    if not path.is_dir() or path.stat().st_mode & 0o077:
        raise SafetyError("directory_must_be_private")


def atomic(path, contents, *, replace):
    fd, tmp = tempfile.mkstemp(prefix=".stt-vocabulary-", dir=path.parent)
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(contents); stream.flush(); os.fsync(stream.fileno())
        if replace:
            os.replace(tmp, path)
        else:
            os.link(tmp, path)
        directory = os.open(path.parent, os.O_RDONLY)
        try: os.fsync(directory)
        finally: os.close(directory)
    finally:
        if os.path.exists(tmp): os.unlink(tmp)


def load_config(runtime, *, require_stt=True):
    path = runtime / "config.yaml"
    if path.is_symlink() or not path.is_file() or path.stat().st_mode & 0o077:
        raise SafetyError("config_must_be_private_regular_file")
    raw = path.read_bytes()
    config = yaml.load(raw, Loader=UniqueLoader)
    if not isinstance(config, dict): raise SafetyError("config_mapping_required")
    stt = config.get("stt", {}); section = stt.get("openai", {}) if isinstance(stt, dict) else {}
    if require_stt and (not isinstance(section, dict) or stt.get("provider") != "openai" or stt.get("language") != "fr"
            or section.get("model") != "whisper-1" or section.get("language") != "fr"):
        raise SafetyError("approved_stt_baseline_required")
    plugins = config.get("plugins", {})
    if not isinstance(plugins, dict): raise SafetyError("plugins_mapping_required")
    for field in ("enabled", "disabled"):
        values = plugins.get(field, [])
        if not isinstance(values, list) or any(not isinstance(v, str) or v == "*" for v in values):
            raise SafetyError("plugin_list_invalid")
    entries = plugins.get("entries", {})
    if not isinstance(entries, dict): raise SafetyError("plugin_entries_invalid")
    return raw, config


def configured_hook_conflicts(config):
    """Inventory declarations without loading Hermes or executing commands/webhooks.

    A fresh HOME cannot reproduce already approved config-owned callbacks. V1
    therefore refuses their declarations conservatively, even if not approved yet.
    Report only categories, never commands, endpoints or credentials.
    """
    hooks = config.get("hooks")
    if hooks is None: return []
    if not isinstance(hooks, dict): return ["hooks_unreviewed_shape"]
    conflicts = []
    if hooks.get("pre_transcription"):
        conflicts.append("shell_pre_transcription")
    outbound = hooks.get("outbound")
    if outbound is not None:
        if not isinstance(outbound, list):
            conflicts.append("outbound_unreviewed_shape")
        else:
            for target in outbound:
                if not isinstance(target, dict) or not isinstance(target.get("events"), list):
                    conflicts.append("outbound_unreviewed_shape")
                elif "pre_transcription" in target["events"]:
                    conflicts.append("outbound_pre_transcription")
    return sorted(set(conflicts))


def require_exclusive_config_hooks(config):
    if configured_hook_conflicts(config):
        raise SafetyError("configured_pre_transcription_hooks_need_review")


def check(runtime, source):
    contract = native_contract(source)
    raw, config = load_config(runtime)
    p = config.get("plugins", {})
    location = runtime / "plugins" / NAME
    return {"read_only": True, "native": contract, "config_sha": sha(raw),
            "installer_python": sys.version.split()[0],
            "ensurepip_available": importlib.util.find_spec("ensurepip") is not None,
            "uv_available": (Path("/root/.local/bin/uv").is_file()),
            "enabled": NAME in p.get("enabled", []) and NAME not in p.get("disabled", []),
            "other_enabled_plugins": [v for v in p.get("enabled", []) if v != NAME],
            "configured_hook_conflicts": configured_hook_conflicts(config),
            "plugin_installed": location.is_symlink(), "plugin_collision": location.exists() and not location.is_symlink(),
            "dictionary_present": (runtime / "vocabulary/dictionary.yaml").is_file(),
            "activation_done": False, "restart_done": False}


def guard(runtime, source, expected, confirmation, action, release_id):
    if action != "rollback": native_contract(source)
    raw, config = load_config(runtime, require_stt=action != "rollback")
    if sha(raw) != expected: raise SafetyError("config_changed_since_review")
    if action != "rollback": require_exclusive_config_hooks(config)
    if not release_id or len(release_id) != 64 or any(c not in "0123456789abcdef" for c in release_id):
        raise SafetyError("release_id_invalid")
    if confirmation != f"{action.upper()}:{release_id}:{expected}":
        raise SafetyError("exact_confirmation_required")
    return raw, config


def worker(release, dictionary, base_prompt):
    result = subprocess.run([str(release/".venv/bin/python"), "-I", "-B", str(release/"plugin/bridge.py")],
                            input=json.dumps({"dictionary_path": str(dictionary), "base_prompt": base_prompt}).encode(),
                            capture_output=True, env=PRIVATE_ENV, timeout=5)
    if result.returncode != 0: raise SafetyError("compiler_check_failed")
    report = json.loads(result.stdout)
    if (not isinstance(report.get("prompt"), str) or type(report.get("tokens")) is not int
            or not 0 < report["tokens"] <= 223 or len(report["prompt"]) > 896
            or report.get("selected_count", 0) < 1):
        raise SafetyError("compiler_empty_or_out_of_budget")
    return {key: report[key] for key in ("tokens", "characters", "selected_count", "excluded_count")}


def cold_probe(source, release, dictionary, config):
    # Ne jamais exécuter des hooks config pour les reproduire dans le probe.
    require_exclusive_config_hooks(config)
    # Discovery natif dans un HOME jetable : aucune auth/.env/cron copiée.
    with tempfile.TemporaryDirectory(prefix="stt-vocabulary-probe-") as temporary:
        home = Path(temporary)
        (home/".stt-vocabulary-probe").write_text("isolated\n")
        (home/"empty-bundled").mkdir(mode=0o700)
        (home/"plugins").mkdir(mode=0o700)
        (home/"plugins"/NAME).symlink_to(release/"plugin")
        original = config["stt"]
        stt = {"provider":"openai", "language":"fr", "prompt":original.get("prompt"),
               "openai":{"model":"whisper-1","language":"fr"}}
        isolated = {"stt":stt,"plugins":{"enabled":[NAME],"entries":{NAME:{"settings":{
            "dictionary_path":str(dictionary),"compiler_python":str(release/".venv/bin/python")}}}}}
        atomic(home/"config.yaml", json.dumps(isolated).encode(), replace=False)
        env = {**PRIVATE_ENV,"HOME":str(home),"HERMES_HOME":str(home),
               "HERMES_BUNDLED_PLUGINS":str(home/"empty-bundled")}
        result = subprocess.run([str(source/"venv/bin/python"),"-I","-B",str(release/"plugin/cold_probe.py")],
                                input=json.dumps({"source":str(source),"stt":stt}).encode(),
                                env=env,cwd=home,capture_output=True,timeout=20)
        if result.returncode != 0: raise SafetyError("isolated_native_probe_failed")
        report = json.loads(result.stdout)
        if report != {"ok":True,"hook_count":1,"model":"whisper-1","language_override":None,
                      "native_limiter_unchanged":True,"network_blocked":True,"backend_mocked":True}:
            raise SafetyError("isolated_native_probe_protocol")
        return report


def installed_release(runtime, release_id, *, require_ready=True):
    release = runtime / ".stt-vocabulary-releases" / release_id
    if release.is_symlink() or not release.is_dir(): raise SafetyError("release_missing")
    contents = (release/"bundle.tar").read_bytes()
    payload = unpack_bundle(contents, release_id)
    for relative in PAYLOAD_FILES:
        path = release/relative
        if path.is_symlink() or path.read_bytes() != payload[relative]:
            raise SafetyError("installed_payload_changed")
    if require_ready and not (release/".ready").is_file(): raise SafetyError("installation_incomplete")
    return release


def status(runtime, source):
    report = check(runtime, source)
    result = subprocess.run(["/bin/systemctl", "show", "hermes-gateway.service", "-p", "MainPID", "-p", "ActiveState", "-p", "SubState"],
                            capture_output=True, env=PRIVATE_ENV, timeout=10)
    if result.returncode: raise SafetyError("gateway_status_unavailable")
    report["gateway"] = {key: value for line in result.stdout.decode().splitlines() if "=" in line
                         for key, value in [line.split("=", 1)] if key in ("MainPID", "ActiveState", "SubState")}
    return report


def probe(runtime, source, release_id):
    """Full native discovery on CT, public test dictionary, no production opt-in."""
    native_contract(source)
    raw, config = load_config(runtime)
    require_exclusive_config_hooks(config)
    release = installed_release(runtime, release_id)
    with tempfile.TemporaryDirectory(prefix="stt-vocabulary-public-probe-") as temporary:
        dictionary = Path(temporary)/"dictionary.yaml"
        atomic(dictionary, (release/"plugin/vocabulary/dictionary.example.yaml").read_bytes(), replace=False)
        diagnostics = worker(release, dictionary, config["stt"].get("prompt") or "")
        diagnostics["native_probe"] = cold_probe(source, release, dictionary, config)
    if (runtime/"config.yaml").read_bytes() != raw: raise SafetyError("config_changed_during_probe")
    return {"probe": diagnostics, "public_fixture_only": True, "activation_done": False, "restart_done": False}


def runtime_lock(function):
    @wraps(function)
    def locked(runtime, *args, **kwargs):
        if runtime.is_symlink() or not runtime.is_dir() or runtime.stat().st_mode & 0o077:
            raise SafetyError("runtime_must_be_private_real_directory")
        flags = os.O_RDWR | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0)
        with os.fdopen(os.open(runtime/".stt-vocabulary.lock", flags, 0o600), "rb+") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX)
            return function(runtime, *args, **kwargs)
    return locked


@runtime_lock
def install(runtime, source, contents, bundle_sha, config_sha, confirmation, *, recover_incomplete=False):
    action = "install-recover" if recover_incomplete else "install"
    original, config = guard(runtime, source, config_sha, confirmation, action, bundle_sha)
    if NAME in config.get("plugins", {}).get("enabled", []):
        raise SafetyError("disable_before_install_or_update")
    payload = unpack_bundle(contents, bundle_sha)  # Tout vérifier avant création runtime.
    releases = runtime/".stt-vocabulary-releases"
    plugins = runtime/"plugins"
    destination = plugins/NAME
    if plugins.is_symlink(): raise SafetyError("plugins_directory_symlink_refused")
    if destination.exists() or destination.is_symlink():
        if not destination.is_symlink() or destination.resolve().parent.parent != releases.resolve():
            raise SafetyError("existing_plugin_not_owned")
    private_dir(releases)
    release = releases/bundle_sha
    if release.exists() and not (release/".ready").is_file() and recover_incomplete:
        # Explicit recovery: retain, never delete, a verified unpublished partial.
        installed_release(runtime, bundle_sha, require_ready=False)
        private_dir(release)
        if destination.is_symlink() and destination.resolve() == (release/"plugin").resolve():
            raise SafetyError("partial_release_is_published")
        release.rename(releases/(".failed-"+bundle_sha+"-"+uuid.uuid4().hex))
    if release.exists():
        installed_release(runtime, bundle_sha)
    else:
        private_dir(release)
        atomic(release/"bundle.tar", contents, replace=False)
        for relative, data in payload.items():
            path = release/relative; private_dir(path.parent); atomic(path, data, replace=False)
        # Jamais le venv du gateway. Stage privé non découvert avant publication du lien.
        ensurepip = importlib.util.find_spec("ensurepip") is not None
        uv = Path("/root/.local/bin/uv")
        if not ensurepip and not uv.is_file(): raise SafetyError("ensurepip_or_existing_uv_required")
        try:
            venv.EnvBuilder(with_pip=ensurepip).create(release/".venv")
        except SystemExit as exc:
            raise SafetyError("private_venv_creation_failed") from exc
        if ensurepip:
            command = [str(release/".venv/bin/python"), "-I", "-m", "pip", "--isolated",
                       "--disable-pip-version-check", "install", "--require-virtualenv", "--no-cache-dir", "--no-input",
                       "--only-binary=:all:", "--index-url", "https://pypi.org/simple",
                       "-r", str(release/"plugin/vocabulary/requirements.lock.txt")]
        else:
            command = [str(uv), "--no-config", "--no-cache", "pip", "install", "--python",
                       str(release/".venv/bin/python"), "--no-python-downloads", "--only-binary=:all:",
                       "--index-url", "https://pypi.org/simple", "-r", str(release/"plugin/vocabulary/requirements.lock.txt")]
        result = subprocess.run(command, env=PIP_ENV, capture_output=True, timeout=300)
        if result.returncode != 0: raise SafetyError("private_dependencies_install_failed")
        atomic(release/".ready", b"installed-not-enabled\n", replace=False)
    if (runtime/"config.yaml").read_bytes() != original: raise SafetyError("config_changed_during_install")
    plugins = runtime/"plugins"
    if plugins.is_symlink(): raise SafetyError("plugins_directory_symlink_refused")
    plugins.mkdir(mode=0o700, exist_ok=True)
    destination = plugins/NAME
    if destination.exists() or destination.is_symlink():
        if not destination.is_symlink() or destination.resolve().parent.parent != releases.resolve():
            raise SafetyError("existing_plugin_not_owned")
        if destination.resolve() == (release/"plugin").resolve():
            return {"installed": True, "changed": False, "release_id": bundle_sha, "enabled": False, "restart_done": False}
    temporary = plugins/(".stt-vocabulary-link-"+bundle_sha)
    if temporary.exists() or temporary.is_symlink(): raise SafetyError("temporary_link_collision")
    temporary.symlink_to(release/"plugin")
    try: os.replace(temporary, destination)
    finally:
        if temporary.is_symlink(): temporary.unlink()
    return {"installed": True, "changed": True, "release_id": bundle_sha, "enabled": False, "restart_done": False}


def patch_config(raw, updated_plugins):
    """Remplace seulement le bloc plugins. Autres sections/commentaires inchangés."""
    text = raw.decode(); before = yaml.load(text, Loader=UniqueLoader)
    tree = yaml.compose(text, Loader=UniqueLoader)
    pairs = [(k, v) for k, v in tree.value if k.value == "plugins"]
    block = yaml.safe_dump({"plugins": updated_plugins}, sort_keys=False, allow_unicode=True)
    if pairs:
        key, value = pairs[0]
        if tree.flow_style or key.start_mark.column != 0 or value.flow_style:
            raise SafetyError("plugins_plain_block_required")
        end = value.end_mark.index
        trailing = text[key.start_mark.index:end].splitlines(keepends=True)
        while trailing and (not trailing[-1].strip() or trailing[-1].lstrip().startswith("#")):
            end -= len(trailing.pop())
        updated = text[:key.start_mark.index] + block + text[end:]
    else:
        if tree.flow_style: raise SafetyError("config_plain_block_required")
        updated = text + ("" if text.endswith("\n") else "\n") + block
    expected = copy.deepcopy(before); expected["plugins"] = updated_plugins
    if yaml.load(updated, Loader=UniqueLoader) != expected: raise SafetyError("patch_outside_plugin_scope")
    return updated.encode()


@runtime_lock
def pause_name(runtime, source, release_id, *, proposal_id=None, config_sha=None, confirmation=None):
    native_contract(source)
    raw, config = load_config(runtime)
    require_exclusive_config_hooks(config)
    if NAME in config.get("plugins", {}).get("enabled", []): raise SafetyError("pause_requires_inactive_plugin")
    release = installed_release(runtime, release_id)
    if proposal_id is not None:
        if len(proposal_id)!=24 or any(c not in "0123456789abcdef" for c in proposal_id): raise SafetyError("proposal_id_invalid")
        if sha(raw)!=config_sha or confirmation!=f"PAUSE:{proposal_id}:{release_id}:{config_sha}":
            raise SafetyError("exact_pause_confirmation_required")
    program = '''import sys,json,copy
from pathlib import Path
sys.path.insert(0,sys.argv[1]); import vocabulary as v
path=Path(sys.argv[2]); action=sys.argv[3]
if action=='propose':
 d=v.load(path); t=next(t for t in d['terms'] if t['id']=='jeremie')
 assert t['status']=='active'
 p=v.make_proposal(path,'upsert',{**t,'status':'disabled'})
 v.save_proposal(p,path.parent/'pending')
 print(json.dumps({'proposal_id':p['id'],'base_sha':p['base_sha256'],'entry_id':'jeremie','before_status':'active','after_status':'disabled','dictionary_changed':False}))
else:
 p=json.loads((path.parent/'pending'/(sys.argv[4]+'.json')).read_text()); v._validate_proposal(p)
 assert p['target']==str(path) and p['kind']=='upsert'
 expected=copy.deepcopy(p['before']); t=next(t for t in expected['terms'] if t['id']=='jeremie')
 assert t['status']=='active'; t['status']='disabled'
 assert expected==p['after']
 print(json.dumps(v.apply_proposal(p,confirm=sys.argv[4])))
'''
    command=[str(release/".venv/bin/python"),"-I","-B","-c",program,str(release/"plugin/vocabulary"),str(runtime/"vocabulary/dictionary.yaml"),"apply" if proposal_id else "propose"]
    if proposal_id: command.append(proposal_id)
    result=subprocess.run(command,capture_output=True,env=PRIVATE_ENV,timeout=5)
    if result.returncode: raise SafetyError("pause_proposal_failed_or_stale")
    report=json.loads(result.stdout)
    report.update(config_sha=sha(raw),activation_done=False,restart_done=False)
    return report


APPROVED_STATIC_PROMPT = "Notion. Créer une tâche dans la base de données de Notion."
PREVIOUS_STATIC_PROMPT = "Notion. Créer une tâche dans la base de données Tasks de Notion."


def patch_static_prompt(raw):
    """Only the exact reviewed scalar, preserving everything else byte-for-byte."""
    before = yaml.load(raw, Loader=UniqueLoader)
    if before["stt"].get("prompt") == APPROVED_STATIC_PROMPT: return raw
    if before["stt"].get("prompt") != PREVIOUS_STATIC_PROMPT:
        raise SafetyError("static_prompt_not_reviewed")
    tree = yaml.compose(raw.decode(), Loader=UniqueLoader)
    stt = next(value for key, value in tree.value if key.value == "stt")
    prompt = next(value for key, value in stt.value if key.value == "prompt")
    if not isinstance(prompt, yaml.ScalarNode) or prompt.start_mark.line != prompt.end_mark.line:
        raise SafetyError("static_prompt_single_line_required")
    text = raw.decode()
    updated = text[:prompt.start_mark.index] + json.dumps(APPROVED_STATIC_PROMPT, ensure_ascii=False) + text[prompt.end_mark.index:]
    expected = copy.deepcopy(before); expected["stt"]["prompt"] = APPROVED_STATIC_PROMPT
    if yaml.load(updated, Loader=UniqueLoader) != expected:
        raise SafetyError("patch_outside_static_prompt_scope")
    return updated.encode()


@runtime_lock
def initialize(runtime, source, release_id, config_sha, proposal_id, contents, confirmation):
    if confirmation != f"INIT:{proposal_id}:{release_id}:{config_sha}":
        raise SafetyError("exact_initialization_confirmation_required")
    raw, config = guard(runtime, source, config_sha, f"INITIALIZE:{release_id}:{config_sha}", "initialize", release_id)
    if NAME in config.get("plugins", {}).get("enabled", []): raise SafetyError("initialization_requires_inactive_plugin")
    release = installed_release(runtime, release_id)
    proposal = json.loads(contents)
    target = runtime/"vocabulary/dictionary.yaml"
    if (proposal.get("id") != proposal_id or proposal.get("target") != str(target)
            or proposal.get("kind") != "init" or proposal.get("before") is not None or proposal.get("base_sha256") is not None):
        raise SafetyError("initialization_target_or_proposal_mismatch")
    updated = patch_static_prompt(raw)
    # Dedicated compiler validates the hash/diff/schema before any publication.
    validator = "import sys,json; sys.path.insert(0,sys.argv[1]); import vocabulary as v; p=json.load(sys.stdin); v._validate_proposal(p); print(json.dumps({'valid':True}))"
    result = subprocess.run([str(release/".venv/bin/python"), "-I", "-B", "-c", validator, str(release/"plugin/vocabulary")],
                            input=contents, capture_output=True, env=PRIVATE_ENV, timeout=5)
    if result.returncode or json.loads(result.stdout) != {"valid": True}: raise SafetyError("initialization_proposal_invalid")
    with tempfile.TemporaryDirectory(prefix="stt-vocabulary-init-check-") as temporary:
        candidate = Path(temporary)/"dictionary.yaml"
        atomic(candidate, yaml.safe_dump(proposal["after"], allow_unicode=True).encode(), replace=False)
        diagnostics = worker(release, candidate, APPROVED_STATIC_PROMPT)
        probe_config = copy.deepcopy(config); probe_config["stt"]["prompt"] = APPROVED_STATIC_PROMPT
        diagnostics["native_probe"] = cold_probe(source, release, candidate, probe_config)
    if (runtime/"config.yaml").read_bytes() != raw: raise SafetyError("config_changed_before_initialization")
    backup = runtime/("config.yaml.before-stt-vocabulary-init-"+config_sha)
    if updated != raw:
        if backup.exists() or backup.is_symlink():
            if backup.is_symlink() or backup.read_bytes() != raw: raise SafetyError("backup_collision")
        else: atomic(backup, raw, replace=False)
    private_dir(target.parent)
    writer = "import sys,json; from pathlib import Path; sys.path.insert(0,sys.argv[1]); import vocabulary as v; p=json.load(sys.stdin); v.save_proposal(p,Path(p['target']).parent/'pending'); print(json.dumps(v.apply_proposal(p,confirm=sys.argv[2])))"
    result = subprocess.run([str(release/".venv/bin/python"), "-I", "-B", "-c", writer, str(release/"plugin/vocabulary"), proposal_id],
                            input=contents, capture_output=True, env=PRIVATE_ENV, timeout=5)
    if result.returncode: raise SafetyError("dictionary_initialization_failed_or_stale")
    dictionary_result = json.loads(result.stdout)
    try:
        if (runtime/"config.yaml").read_bytes() != raw: raise SafetyError("config_changed_after_dictionary_initialization")
        if updated != raw: atomic(runtime/"config.yaml", updated, replace=True)
    except Exception as exc:
        # Two files are not a cross-file transaction. Never silently delete the approved master.
        raise SafetyError("dictionary_initialized_prompt_not_written_recheck_required") from exc
    return {"dictionary": dictionary_result, "static_prompt_changed": updated != raw, "compiler": diagnostics,
            "config_sha": sha(updated), "activation_done": False, "restart_done": False}


@runtime_lock
def switch(runtime, source, release_id, config_sha, confirmation, *, enable):
    action = "enable" if enable else "rollback"
    raw, config = guard(runtime, source, config_sha, confirmation, action, release_id)
    # Le rollback doit pouvoir désactiver même une release corrompue/manquante.
    release = installed_release(runtime, release_id) if enable else None
    if enable and (not (runtime/"plugins"/NAME).is_symlink() or (runtime/"plugins"/NAME).resolve() != (release/"plugin").resolve()):
        raise SafetyError("plugin_pointer_not_reviewed_release")
    plugins = copy.deepcopy(config.get("plugins", {}))
    diagnostics = None
    if enable:
        if any(name != NAME for name in plugins.get("enabled", [])):
            raise SafetyError("other_enabled_plugins_need_hook_review")
        prompt = config["stt"].get("prompt")
        if prompt is not None and not isinstance(prompt, str): raise SafetyError("static_prompt_invalid")
        diagnostics = worker(release, runtime/"vocabulary/dictionary.yaml", prompt or "")
        diagnostics["native_probe"] = cold_probe(source, release, runtime/"vocabulary/dictionary.yaml", config)
        entries = plugins.setdefault("entries", {})
        entry = entries.setdefault(NAME, {})
        if not isinstance(entry, dict): raise SafetyError("plugin_entry_invalid")
        # Ne pas écraser une config existante non revue de ce plugin.
        expected_settings = {"dictionary_path": str(runtime/"vocabulary/dictionary.yaml"),
                             "compiler_python": str(release/".venv/bin/python")}
        previous = entry.get("settings")
        if previous not in (None, expected_settings):
            # Update d'une release déjà gérée, après rollback et revue du config_sha.
            owned = isinstance(previous, dict) and set(previous) == set(expected_settings)
            owned = owned and previous.get("dictionary_path") == expected_settings["dictionary_path"]
            python = previous.get("compiler_python") if owned else None
            try:
                parts = Path(python).relative_to(runtime/".stt-vocabulary-releases").parts
                owned = (len(parts) == 4 and len(parts[0]) == 64 and all(ch in "0123456789abcdef" for ch in parts[0])
                         and parts[1:] == (".venv", "bin", "python"))
            except (TypeError, ValueError): owned = False
            if not owned: raise SafetyError("existing_settings_need_review")
        entry["settings"] = expected_settings
        plugins["enabled"] = list(dict.fromkeys([*plugins.get("enabled", []), NAME]))
        plugins["disabled"] = [n for n in plugins.get("disabled", []) if n != NAME]
    else:
        plugins["enabled"] = [n for n in plugins.get("enabled", []) if n != NAME]
        plugins["disabled"] = list(dict.fromkeys([*plugins.get("disabled", []), NAME]))
    updated = patch_config(raw, plugins)
    if updated == raw: return {"changed": False, "enabled": enable, "restart_done": False}
    backup = runtime/("config.yaml.before-stt-vocabulary-"+action+"-"+config_sha)
    if backup.exists() or backup.is_symlink():
        if backup.is_symlink() or backup.read_bytes() != raw: raise SafetyError("backup_collision")
    else: atomic(backup, raw, replace=False)
    if (runtime/"config.yaml").read_bytes() != raw: raise SafetyError("config_changed_before_switch")
    atomic(runtime/"config.yaml", updated, replace=True)
    return {"changed": True, "enabled": enable, "backup": str(backup), "compiler": diagnostics,
            "restart_done": False, "gateway_effective_state": "requires_separate_validation"}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["bundle", "check", "status", "probe", "pause-propose", "pause-apply", "initialize", "install", "enable", "rollback"])
    parser.add_argument("--runtime", type=Path, default=Path('/root/.local/state/hermes-runtime'))
    parser.add_argument("--source", type=Path, default=Path('/root/c/hermes-agent'))
    parser.add_argument("--hermes-config", "--agents", dest="agents", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--bundle-sha")
    parser.add_argument("--release-id")
    parser.add_argument("--config-sha")
    parser.add_argument("--confirm")
    parser.add_argument("--proposal-id")
    parser.add_argument("--recover-incomplete", action="store_true")
    args = parser.parse_args()
    try:
        if args.action == "bundle":
            if args.agents is None or args.output is None: raise SafetyError("bundle_paths_required")
            result = build_bundle(args.agents, args.output)
        elif args.action == "check": result = check(args.runtime, args.source)
        elif args.action == "status": result = status(args.runtime, args.source)
        elif args.action == "probe": result = probe(args.runtime, args.source, args.release_id)
        elif args.action == "pause-propose": result = pause_name(args.runtime,args.source,args.release_id)
        elif args.action == "pause-apply": result = pause_name(args.runtime,args.source,args.release_id,
                proposal_id=args.proposal_id,config_sha=args.config_sha,confirmation=args.confirm)
        elif args.action == "initialize":
            contents = sys.stdin.buffer.read(128*1024+1)
            if len(contents) > 128*1024: raise SafetyError("proposal_oversized")
            result = initialize(args.runtime, args.source, args.release_id, args.config_sha, args.proposal_id, contents, args.confirm)
        elif args.action == "install":
            contents = sys.stdin.buffer.read(2*1024*1024+1)
            result = install(args.runtime, args.source, contents, args.bundle_sha, args.config_sha, args.confirm,
                             recover_incomplete=args.recover_incomplete)
        else:
            result = switch(args.runtime, args.source, args.release_id, args.config_sha, args.confirm, enable=args.action=="enable")
        print(json.dumps(result, ensure_ascii=False))
    except Exception as exc:
        code = str(exc) if isinstance(exc, SafetyError) else "operation_failed_no_private_details"
        print(json.dumps({"success":False,"code":code}), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__": sys.exit(main())
