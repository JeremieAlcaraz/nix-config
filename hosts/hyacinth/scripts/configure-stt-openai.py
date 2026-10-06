#!/usr/bin/env python3
"""Active OpenAI whisper-1 pour l'audio uniquement. Clé via stdin, jamais argv/log.

La clé durable est dans 1Password. Ce helper garde des backups privés, écrit
atomiquement et conserve la configuration hors STT. Aucun restart du gateway.
"""
import argparse
import copy
import json
import os
from pathlib import Path
import re
import sys
import tempfile
import uuid

import yaml


class UniqueLoader(yaml.SafeLoader):
    pass


def unique_mapping(loader, node, deep=False):
    result = {}
    for k, v in node.value:
        key = loader.construct_object(k, deep=deep)
        if key in result:
            raise ValueError("duplicate YAML key")
        result[key] = loader.construct_object(v, deep=deep)
    return result


UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, unique_mapping)
PROMPT = "Notion. Créer une tâche dans la base de données Tasks de Notion."


def patch_config(text):
    before = yaml.load(text, Loader=UniqueLoader)
    if not isinstance(before, dict) or not isinstance(before.get("stt"), dict):
        raise ValueError("missing STT configuration")
    stt = copy.deepcopy(before["stt"])
    if stt.get("provider") not in ("local", "openai"):
        raise ValueError("unexpected STT provider")
    cfg = stt.get("openai", {})
    if not isinstance(cfg, dict) or cfg.get("api_key") or cfg.get("use_gateway"):
        raise ValueError("existing explicit credentials/gateway requires review")
    if cfg.get("base_url") not in (None, "", "https://api.openai.com/v1"):
        raise ValueError("unexpected OpenAI endpoint")
    stt.update(enabled=True, provider="openai", language="fr", prompt=PROMPT)
    stt["openai"] = {**cfg, "model": "whisper-1", "language": "fr", "base_url": "https://api.openai.com/v1"}
    # Preserve local settings for an explicit rollback; never automatic cloud fallback.
    tree = yaml.compose(text, Loader=UniqueLoader)
    entries = tree.value
    index = next(i for i, (k, _) in enumerate(entries) if k.value == "stt")
    start = entries[index][0].start_mark.index
    end = entries[index + 1][0].start_mark.index if index + 1 < len(entries) else len(text)
    updated = text[:start] + yaml.safe_dump({"stt": stt}, sort_keys=False, allow_unicode=True) + text[end:]
    expected = copy.deepcopy(before)
    expected["stt"] = stt
    if yaml.load(updated, Loader=UniqueLoader) != expected:
        raise ValueError("refusing changes outside STT")
    return updated


def patch_env(text, key):
    if not key.startswith("sk-") or len(key) < 30 or any(c.isspace() for c in key):
        raise ValueError("invalid key format")
    matches = list(re.finditer(r"(?m)^(?:export\s+)?VOICE_TOOLS_OPENAI_KEY\s*=.*$", text))
    if len(matches) > 1:
        raise ValueError("duplicate voice credential")
    line = "VOICE_TOOLS_OPENAI_KEY=" + key
    if matches:
        m = matches[0]
        previous = m.group().split("=", 1)[1].strip().strip("\"'")
        if previous != key:
            raise ValueError("existing voice credential differs; review required")
        return text
    return text + ("\n" if text and not text.endswith("\n") else "") + line + "\n"


def atomic_private(path, content, expected):
    if path.is_symlink() or not path.is_file() or path.read_text() != expected:
        raise ValueError("unexpected/concurrent runtime file")
    metadata = path.stat()
    backup = path.with_name(path.name + ".before-openai-stt-847-" + uuid.uuid4().hex)
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as f:
        f.write(expected)
        f.flush()
        os.fsync(f.fileno())
    fd, temporary = tempfile.mkstemp(prefix=".openai-stt-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as f:
            f.write(content)
            f.flush()
            os.fsync(f.fileno())
        os.chown(temporary, metadata.st_uid, metadata.st_gid)
        os.chmod(temporary, 0o600)
        if path.is_symlink() or path.read_text() != expected:
            raise ValueError("runtime changed concurrently")
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return str(backup)


def apply(home, key):
    config, env = home / "config.yaml", home / ".env"
    original_config, original_env = config.read_text(), env.read_text()
    updated_config, updated_env = patch_config(original_config), patch_env(original_env, key)
    result = {"provider": "openai", "model": "whisper-1", "language": "fr", "backups": []}
    # Credential first, provider last: a failure before activation leaves local STT in place.
    if updated_env != original_env:
        result["backups"].append(atomic_private(env, updated_env, original_env))
    if updated_config != original_config:
        result["backups"].append(atomic_private(config, updated_config, original_config))
    result["changed"] = bool(result["backups"])
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--home", type=Path, default=Path("/root/.local/state/hermes-runtime"))
    parser.add_argument("--apply", action="store_true")
    args = parser.parse_args()
    if not args.apply:
        text = (args.home / "config.yaml").read_text()
        print(json.dumps({"dry_run": True, "config_changed": patch_config(text) != text,
                          "credential_presence_checked_on_apply": True}))
        return
    key = sys.stdin.read().strip()
    try:
        print(json.dumps(apply(args.home, key)))
    except Exception as exc:
        # Never render an exception or YAML context that could contain credentials.
        print(json.dumps({"success": False, "error_type": type(exc).__name__}), file=sys.stderr)
        sys.exit(1)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        print(json.dumps({"success": False, "error_type": type(exc).__name__}), file=sys.stderr)
        sys.exit(1)
