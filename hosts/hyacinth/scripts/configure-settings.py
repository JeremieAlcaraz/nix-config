#!/usr/bin/env python3
"""Converge les réglages Hermes de Hyacinth vers hermes-settings.yaml.

S'exécute dans le CT avec le Python du venv Hermes (ruamel.yaml). Ne lit pas `.env`,
ne redémarre rien. Clés gérées, et elles seules : chaque feuille déclarée sous
`settings` (un mapping non vide est parcouru, toute autre valeur est une feuille).
Le reste du fichier est conservé tel quel.

Refus : clé inconnue de Hermes hors `outside_hermes_schema`, clé au nom de secret,
clé gérée par hermes-models.json. Le plan affiche une empreinte (config observée +
déclaration) ; `--apply` exige cette empreinte et refuse toute dérive. Copie privée
avant écriture atomique.
"""
import argparse
import base64
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import re
import stat
import sys
import tempfile
import uuid

from ruamel.yaml import YAML

SCHEMA = "hyacinth-hermes-settings/v1"
HERMES_SOURCE = "/root/c/hermes-agent"
MODEL_ROOTS = ("model", "providers", "fallback_providers")
MODEL_AUX_KEYS = ("provider", "model", "base_url", "fallback_chain")
SECRET_NAME = re.compile(r"(^|_)(api_key|key|token|secret|password)(_|$)")


def yaml_rt():
    y = YAML()
    y.preserve_quotes = True
    y.width = 4096
    y.indent(mapping=2, sequence=4, offset=2)
    return y


def plain(node):
    if isinstance(node, dict):
        return {str(k): plain(v) for k, v in node.items()}
    if isinstance(node, list):
        return [plain(v) for v in node]
    return node


def leaves(node, prefix=()):
    """(chemin, valeur) pour chaque feuille déclarée."""
    for key, value in node.items():
        path = prefix + (str(key),)
        if isinstance(value, dict) and value:
            yield from leaves(value, path)
        else:
            yield path, value


def load_declaration(raw, known_key):
    decl = YAML(typ="safe").load(raw)
    if not isinstance(decl, dict) or decl.get("schema") != SCHEMA:
        raise ValueError("unexpected declaration schema")
    settings = decl.get("settings")
    if not isinstance(settings, dict) or not settings:
        raise ValueError("declaration has no settings")
    extra = set(decl.get("outside_hermes_schema") or [])
    paths = []
    for path, value in leaves(settings):
        dotted = ".".join(path)
        if path[0] in MODEL_ROOTS or (path[0] == "auxiliary" and len(path) == 3 and path[2] in MODEL_AUX_KEYS):
            raise ValueError("managed by hermes-models.json: " + dotted)
        if SECRET_NAME.search(path[-1]):
            raise ValueError("secret-like key refused: " + dotted)
        if dotted not in extra and not known_key(dotted):
            raise ValueError("unknown Hermes key: " + dotted)
        paths.append((path, value))
    unused = extra - {".".join(p) for p, _ in paths}
    if unused:
        raise ValueError("outside_hermes_schema lists undeclared keys: " + ", ".join(sorted(unused)))
    return paths


def lookup(config, path):
    node = config
    for key in path:
        if not isinstance(node, dict) or key not in node:
            return None
        node = node[key]
    return node


def desired(config, paths):
    target = copy.deepcopy(config)
    for path, value in paths:
        node = target
        for key in path[:-1]:
            if key not in node:
                node[key] = {}
            node = node[key]
            if not isinstance(node, dict):
                raise ValueError("not a mapping in config: " + ".".join(path))
        node[path[-1]] = copy.deepcopy(value)
    return target


def unmanaged(config, paths):
    rest = plain(config)
    for path, _ in paths:
        parent = lookup(rest, path[:-1]) if len(path) > 1 else rest
        if isinstance(parent, dict):
            parent.pop(path[-1], None)
        # Sections vidées (ou créées) par les clés gérées : ignorées des deux côtés.
        for depth in range(len(path) - 1, 0, -1):
            holder = lookup(rest, path[:depth - 1]) if depth > 1 else rest
            if isinstance(holder, dict) and holder.get(path[depth - 1]) == {}:
                del holder[path[depth - 1]]
    return rest


def plan(text, decl_raw, known_key):
    paths = load_declaration(decl_raw, known_key)
    y = yaml_rt()
    config = y.load(text) if text.strip() else {}
    if not isinstance(config, dict):
        raise ValueError("config must be a mapping")
    if text.strip():
        out = io.StringIO()
        y.dump(config, out)
        if out.getvalue() != text:
            raise ValueError("YAML round-trip is not byte-stable; refusing to rewrite")
    target = desired(config, paths)
    if unmanaged(target, paths) != unmanaged(config, paths):
        raise ValueError("refusing changes beyond declared settings")
    out = io.StringIO()
    y.dump(target, out)
    updated = out.getvalue()
    if plain(YAML(typ="safe").load(updated)) != plain(target):
        raise ValueError("rendered YAML does not match the desired state")
    changes = []
    for path, value in paths:
        before = plain(lookup(config, path))
        if before != plain(value):
            changes.append({"key": ".".join(path), "from": before, "to": plain(value)})
    fingerprint = hashlib.sha256(
        hashlib.sha256(text.encode()).digest() + hashlib.sha256(decl_raw.encode()).digest()
    ).hexdigest()
    return {"fingerprint": fingerprint, "managed": len(paths), "changes": changes}, updated


def apply(path, decl_raw, expected, known_key):
    if path.is_symlink():
        raise ValueError("config symlink unsupported")
    metadata = path.stat()
    if not stat.S_ISREG(metadata.st_mode):
        raise ValueError("config must be a regular file")
    original = path.read_text()
    result, updated = plan(original, decl_raw, known_key)
    if result["fingerprint"] != expected:
        raise ValueError("plan fingerprint mismatch; config or declaration drifted, re-run dry-run")
    if not result["changes"]:
        return {**result, "changed": False}
    backup = path.with_name(path.name + ".before-settings-" + uuid.uuid4().hex[:12])
    # config.yaml peut contenir des secrets : permissions privées, contenu jamais affiché.
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        stream.write(original)
        stream.flush()
        os.fsync(stream.fileno())
    fd, temporary = tempfile.mkstemp(prefix=".settings-", dir=path.parent)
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
    return {**result, "changed": True, "backup": str(backup)}


def hermes_key_checker():
    """Le vérificateur de `hermes config set` de la version installée."""
    sys.path.insert(0, HERMES_SOURCE)
    from hermes_cli.config import _validate_config_key
    return lambda dotted: _validate_config_key(dotted)[0]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--declaration-b64", required=True)
    parser.add_argument("--apply", metavar="FINGERPRINT")
    args = parser.parse_args()
    decl_raw = base64.b64decode(args.declaration_b64).decode()
    known_key = hermes_key_checker()
    if args.apply:
        print(json.dumps(apply(args.config, decl_raw, args.apply, known_key), ensure_ascii=False))
    else:
        result, _ = plan(args.config.read_text(), decl_raw, known_key)
        print(json.dumps({"dry_run": True, **result}, ensure_ascii=False))


if __name__ == "__main__":
    main()
