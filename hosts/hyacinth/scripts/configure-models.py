#!/usr/bin/env python3
"""Converge le routage des modèles Hermes de Hyacinth vers hermes-models.json.

S'exécute dans le CT avec le Python du venv Hermes (ruamel.yaml). Ne lit pas `.env`,
ne charge pas Hermes, ne redémarre rien.

Clés gérées, et elles seules : `model`, `fallback_providers`, `providers.<déclarés>`
et `auxiliary.<tâche déclarée>.{provider,model,base_url,fallback_chain}`. Les autres
fournisseurs, tâches et réglages (timeouts, clés API) sont conservés tels quels.

Le plan affiche une empreinte (config observée + déclaration) ; `--apply` exige cette
empreinte et refuse toute dérive. Copie privée avant écriture atomique.
"""
import argparse
import base64
import copy
import hashlib
import io
import json
import os
from pathlib import Path
import stat
import tempfile
import uuid

from ruamel.yaml import YAML

SCHEMA = "hyacinth-hermes-models/v1"
AUX_KEYS = ("provider", "model", "base_url", "fallback_chain")


def yaml_rt():
    y = YAML()
    y.preserve_quotes = True
    y.width = 4096
    y.indent(mapping=2, sequence=4, offset=2)
    return y


def plain(node):
    """Structure Python pure, pour comparer sans les métadonnées ruamel."""
    if isinstance(node, dict):
        return {str(k): plain(v) for k, v in node.items()}
    if isinstance(node, list):
        return [plain(v) for v in node]
    return node


def load_declaration(raw):
    decl = json.loads(raw)
    if decl.get("schema") != SCHEMA:
        raise ValueError("unexpected declaration schema")
    for key in ("providers", "model", "fallback_providers", "auxiliary"):
        if key not in decl:
            raise ValueError("declaration missing " + key)
    names = set(decl["providers"])
    routes = [decl["model"]] + decl["fallback_providers"] + decl["auxiliary"]["route"].get("fallback_chain", [])
    routes.append(decl["auxiliary"]["route"])
    for route in routes:
        if route["provider"] not in names:
            raise ValueError("route uses undeclared provider: " + route["provider"])
    return decl


def desired(config, decl):
    """Copie de `config` où seules les clés gérées prennent leur valeur déclarée."""
    target = copy.deepcopy(config)
    target["model"] = copy.deepcopy(decl["model"])
    target["fallback_providers"] = copy.deepcopy(decl["fallback_providers"])
    providers = target.get("providers")
    if providers is None:
        providers = target["providers"] = {}
    if not isinstance(providers, dict):
        raise ValueError("providers must be a mapping")
    for name, entry in decl["providers"].items():
        providers[name] = copy.deepcopy(entry)
    auxiliary = target.get("auxiliary")
    if not isinstance(auxiliary, dict):
        raise ValueError("auxiliary must be a mapping")
    route = decl["auxiliary"]["route"]
    for task in decl["auxiliary"]["tasks"]:
        current = auxiliary.get(task)
        if not isinstance(current, dict):
            raise ValueError("auxiliary task missing or not a mapping: " + task)
        for key in AUX_KEYS:
            if key in route:
                current[key] = copy.deepcopy(route[key])
            elif key in current:
                del current[key]
    return target


def unmanaged(config, decl):
    """Tout ce que l'outil n'a pas le droit de modifier."""
    rest = plain(config)
    rest.pop("model", None)
    rest.pop("fallback_providers", None)
    for name in decl["providers"]:
        rest.get("providers", {}).pop(name, None)
    for task in decl["auxiliary"]["tasks"]:
        for key in AUX_KEYS:
            rest.get("auxiliary", {}).get(task, {}).pop(key, None)
    return rest


def changes(before, after, decl):
    paths = []
    for key in ("model", "fallback_providers"):
        if plain(before.get(key)) != plain(after.get(key)):
            paths.append(key)
    for name in decl["providers"]:
        if plain((before.get("providers") or {}).get(name)) != plain(after["providers"][name]):
            paths.append("providers." + name)
    for task in decl["auxiliary"]["tasks"]:
        if plain(before["auxiliary"][task]) != plain(after["auxiliary"][task]):
            paths.append("auxiliary." + task)
    return paths


def plan(text, decl_raw):
    decl = load_declaration(decl_raw)
    y = yaml_rt()
    config = y.load(text)
    if not isinstance(config, dict):
        raise ValueError("config must be a mapping")
    out = io.StringIO()
    y.dump(config, out)
    if out.getvalue() != text:
        raise ValueError("YAML round-trip is not byte-stable; refusing to rewrite")
    target = desired(config, decl)
    if unmanaged(target, decl) != unmanaged(config, decl):
        raise ValueError("refusing changes beyond managed model keys")
    out = io.StringIO()
    y.dump(target, out)
    updated = out.getvalue()
    if plain(YAML(typ="safe").load(updated)) != plain(target):
        raise ValueError("rendered YAML does not match the desired state")
    fingerprint = hashlib.sha256(
        hashlib.sha256(text.encode()).digest() + hashlib.sha256(decl_raw.encode()).digest()
    ).hexdigest()
    return {"fingerprint": fingerprint, "changes": changes(config, target, decl)}, updated


def apply(path, decl_raw, expected):
    if path.is_symlink():
        raise ValueError("config symlink unsupported")
    metadata = path.stat()
    if not stat.S_ISREG(metadata.st_mode):
        raise ValueError("config must be a regular file")
    original = path.read_text()
    result, updated = plan(original, decl_raw)
    if result["fingerprint"] != expected:
        raise ValueError("plan fingerprint mismatch; config or declaration drifted, re-run dry-run")
    if updated == original:
        return {**result, "changed": False}
    backup = path.with_name(path.name + ".before-models-" + uuid.uuid4().hex[:12])
    # Les deux fichiers peuvent contenir des secrets : permissions privées, contenu jamais affiché.
    fd = os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
    with os.fdopen(fd, "w") as stream:
        stream.write(original)
        stream.flush()
        os.fsync(stream.fileno())
    fd, temporary = tempfile.mkstemp(prefix=".models-", dir=path.parent)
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


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--config", type=Path, required=True)
    parser.add_argument("--declaration-b64", required=True)
    parser.add_argument("--apply", metavar="FINGERPRINT")
    args = parser.parse_args()
    decl_raw = base64.b64decode(args.declaration_b64).decode()
    if args.apply:
        print(json.dumps(apply(args.config, decl_raw, args.apply)))
    else:
        result, _ = plan(args.config.read_text(), decl_raw)
        print(json.dumps({"dry_run": True, **result}))


if __name__ == "__main__":
    main()
