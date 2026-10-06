#!/usr/bin/env python3
"""Fixe les deux langues STT et, sur demande, ajoute Notion au lexique local.

Ne charge ni Hermes ni ses secrets.

Dry-run par défaut. Préserve le YAML (commentaires compris), refuse les structures
ambiguës et conserve une copie privée avant une écriture atomique. Aucun restart.
"""
import argparse
import copy
import json
import os
from pathlib import Path
import stat
import tempfile
import uuid

import yaml


class UniqueLoader(yaml.SafeLoader):
    pass


def unique_mapping(loader, node, deep=False):
    result = {}
    for key_node, value_node in node.value:
        key = loader.construct_object(key_node, deep=deep)
        if key in result:
            raise ValueError("duplicate YAML key")
        result[key] = loader.construct_object(value_node, deep=deep)
    return result


UniqueLoader.add_constructor(yaml.resolver.BaseResolver.DEFAULT_MAPPING_TAG, unique_mapping)


def child(node, key):
    if not isinstance(node, yaml.MappingNode):
        raise ValueError("expected YAML mapping")
    matches = [(k, v) for k, v in node.value if k.value == key]
    if len(matches) != 1:
        raise ValueError("missing or duplicate required key: " + key)
    return matches[0]


def patch(text, add_notion=False):
    before = yaml.load(text, Loader=UniqueLoader)
    if not isinstance(before, dict) or not isinstance(before.get("stt"), dict):
        raise ValueError("missing stt mapping")
    stt = before["stt"]
    if stt.get("provider") != "local" or not isinstance(stt.get("local"), dict):
        raise ValueError("requires explicit local STT provider and local mapping")
    if stt["local"].get("model") != "base":
        raise ValueError("refusing unexpected model; reviewed scope is base")
    root = yaml.compose(text, Loader=UniqueLoader)
    stt_key, stt_node = child(root, "stt")
    local_key, local_node = child(stt_node, "local")
    replacements = []
    for data, mapping, parent in [(stt, stt_node, stt_key), (stt["local"], local_node, local_key)]:
        if data.get("language") == "fr":
            continue
        if "language" in data:
            _, value = child(mapping, "language")
            if not isinstance(value, yaml.ScalarNode) or value.start_mark.line != value.end_mark.line:
                raise ValueError("language must be a single-line scalar")
            replacements.append((value.start_mark.index, value.end_mark.index, "fr"))
        else:
            # Only conventional block mappings; do not guess indentation or alter flow YAML.
            if mapping.flow_style:
                raise ValueError("flow mapping unsupported")
            end = text.find("\n", parent.end_mark.index)
            if end < 0 or text[parent.end_mark.index:end].strip() not in (":",):
                raise ValueError("requires a plain block mapping header")
            indent = mapping.value[0][0].start_mark.column if mapping.value else parent.start_mark.column + 2
            replacements.append((end + 1, end + 1, " " * indent + "language: fr\n"))
    prompt = None
    if add_notion:
        if stt.get("prompt"):
            raise ValueError("global STT prompt would override local initial_prompt; review required")
        previous = stt["local"].get("initial_prompt", "")
        if not isinstance(previous, str):
            raise ValueError("initial_prompt must be a string")
        import re
        prompt = previous if re.search(r"\bNotion\b", previous, re.IGNORECASE) else (
            previous.rstrip() + ", Notion" if previous.strip() else "Notion"
        )
        if prompt != previous:
            encoded = json.dumps(prompt, ensure_ascii=False)
            if "initial_prompt" in stt["local"]:
                _, value = child(local_node, "initial_prompt")
                if not isinstance(value, yaml.ScalarNode) or value.start_mark.line != value.end_mark.line:
                    raise ValueError("initial_prompt must be a single-line scalar for this patch")
                replacements.append((value.start_mark.index, value.end_mark.index, encoded))
            else:
                end = text.find("\n", local_key.end_mark.index)
                if local_node.flow_style or end < 0 or text[local_key.end_mark.index:end].strip() != ":":
                    raise ValueError("requires a plain local block mapping header")
                indent = local_node.value[0][0].start_mark.column
                replacements.append((end + 1, end + 1, " " * indent + "initial_prompt: " + encoded + "\n"))
    updated = text
    for start, end, replacement in sorted(replacements, reverse=True):
        updated = updated[:start] + replacement + updated[end:]
    expected = copy.deepcopy(before)
    expected["stt"]["language"] = "fr"
    expected["stt"]["local"]["language"] = "fr"
    if add_notion:
        expected["stt"]["local"]["initial_prompt"] = prompt
    if yaml.load(updated, Loader=UniqueLoader) != expected:
        raise ValueError("refusing changes beyond reviewed STT language/prompt keys")
    return updated


def apply(path, add_notion=False):
    if path.is_symlink():
        raise ValueError("config symlink unsupported")
    original = path.read_text()
    updated = patch(original, add_notion=add_notion)
    if updated == original:
        return {"changed": False, "language": "fr"}
    metadata = path.stat()
    if not stat.S_ISREG(metadata.st_mode):
        raise ValueError("config must be a regular file")
    backup = path.with_name(path.name + ".before-stt-847-" + uuid.uuid4().hex)
    # Both files may contain secrets: private permissions, never print their contents.
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        stream.write(original)
        stream.flush()
        os.fsync(stream.fileno())
    fd, temporary = tempfile.mkstemp(prefix=".stt-language-", dir=path.parent)
    try:
        with os.fdopen(fd, "w") as stream:
            stream.write(updated)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, stat.S_IMODE(metadata.st_mode) & 0o600)
        os.chown(temporary, metadata.st_uid, metadata.st_gid)
        if path.read_text() != original:
            raise ValueError("config changed concurrently; no activation")
        os.replace(temporary, path)
    finally:
        if os.path.exists(temporary):
            os.unlink(temporary)
    return {"changed": True, "language": "fr", "backup": str(backup)}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--apply", action="store_true")
    parser.add_argument("--add-notion", action="store_true", help="Ajoute Notion au lexique local sans remplacer les termes existants")
    args = parser.parse_args()
    if args.apply:
        print(json.dumps(apply(args.config, add_notion=args.add_notion)))
    else:
        original = args.config.read_text()
        print(json.dumps({"dry_run": True, "changed": patch(original, add_notion=args.add_notion) != original, "language": "fr"}))


if __name__ == "__main__":
    main()
