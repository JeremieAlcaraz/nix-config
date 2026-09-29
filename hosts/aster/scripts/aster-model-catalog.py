#!/usr/bin/env python3
"""Discover and persist the model used by the Aster stars enrichment run."""

from __future__ import annotations

import argparse
import json
import os
import re
import shlex
import tempfile
import urllib.error
import urllib.request
from datetime import datetime, timezone
from pathlib import Path

PROVIDER = "clover"
DEFAULT_API_URL = "https://host.tailnet.example/v1"
LEGACY_DEFAULTS = {"clover/gpt-5.3-codex-spark"}
SAFE_MODEL_ID = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._:/-]{0,199}$")


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def model_ref(model_id: str) -> str:
    return f"{PROVIDER}/{model_id}"


def is_luna(model_id: str, name: str = "") -> bool:
    normalized = re.sub(r"[^a-z0-9]", "", f"{model_id} {name}".lower())
    return normalized.startswith("gpt6") and "luna" in normalized


def parse_catalog(payload: object) -> list[dict[str, str]]:
    rows = payload.get("data", []) if isinstance(payload, dict) else payload
    if not isinstance(rows, list):
        raise ValueError("Clover model response does not contain a model list")

    models: dict[str, dict[str, str]] = {}
    for row in rows:
        if isinstance(row, str):
            model_id, name = row, row
        elif isinstance(row, dict):
            model_id = str(row.get("id", "")).strip()
            name = str(row.get("name") or row.get("display_name") or model_id).strip()
        else:
            continue
        if not SAFE_MODEL_ID.fullmatch(model_id) or "image" in model_id.lower():
            continue
        models[model_id] = {
            "id": model_ref(model_id),
            "provider": PROVIDER,
            "modelId": model_id,
            "name": name or model_id,
        }
    if not models:
        raise ValueError("Clover returned no safe model identifiers")
    return [models[key] for key in sorted(models, key=str.casefold)]


def fetch_catalog(api_url: str, key_path: Path) -> list[dict[str, str]]:
    api_key = key_path.read_text().strip()
    if not api_key:
        raise ValueError(f"Clover API key is empty: {key_path}")
    request = urllib.request.Request(
        f"{api_url.rstrip('/')}/models",
        headers={"Authorization": f"Bearer {api_key}", "Accept": "application/json"},
    )
    try:
        with urllib.request.urlopen(request, timeout=20) as response:
            payload = json.load(response)
    except urllib.error.HTTPError as error:
        raise RuntimeError(f"Clover model catalog returned HTTP {error.code}") from error
    except urllib.error.URLError as error:
        raise RuntimeError(f"Clover model catalog unavailable: {error.reason}") from error
    return parse_catalog(payload)


def read_env_value(path: Path, name: str) -> str | None:
    if not path.exists():
        return None
    prefix = f"{name}="
    for line in path.read_text().splitlines():
        if not line.startswith(prefix):
            continue
        value = line[len(prefix) :].strip()
        try:
            parsed = shlex.split(value)
        except ValueError:
            return value.strip("'\"")
        return parsed[0] if parsed else ""
    return None


def write_env_value(path: Path, name: str, value: str) -> None:
    existing = path.read_text().splitlines() if path.exists() else []
    lines = [line for line in existing if not line.startswith(f"{name}=")]
    lines.append(f"{name}={value}")
    mode = path.stat().st_mode & 0o777 if path.exists() else 0o600
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile("w", dir=path.parent, prefix=f".{path.name}.", delete=False) as handle:
        handle.write("\n".join(lines) + "\n")
        temporary = Path(handle.name)
    temporary.chmod(mode)
    os.replace(temporary, path)


def luna_default(models: list[dict[str, str]]) -> str:
    matches = [model["id"] for model in models if is_luna(model["modelId"], model["name"])]
    if len(matches) != 1:
        raise ValueError(f"expected exactly one GPT-6 Luna model, found {len(matches)}")
    return matches[0]


def update_pi_config(harness: Path, api_url: str, key_path: Path, models: list[dict[str, str]], selected: str) -> None:
    models_path = harness / "models.json"
    payload = json.loads(models_path.read_text()) if models_path.exists() else {"providers": {}}
    providers = payload.setdefault("providers", {})
    provider = providers.setdefault(PROVIDER, {})
    provider.update({"baseUrl": api_url, "api": "openai-responses", "apiKey": f"!cat {key_path}"})
    provider["models"] = [
        {"id": model["modelId"], "name": f"{model['name']} via Clover", "reasoning": True, "input": ["text"]}
        for model in models
    ]
    models_path.write_text(json.dumps(payload, indent=2) + "\n")
    models_path.chmod(0o600)

    settings_path = harness / "settings.json"
    settings = json.loads(settings_path.read_text()) if settings_path.exists() else {}
    settings["defaultProvider"] = PROVIDER
    settings["defaultModel"] = selected.split("/", 1)[1]
    enabled = [entry for entry in settings.get("enabledModels", []) if not str(entry).startswith(f"{PROVIDER}/")]
    settings["enabledModels"] = [selected, *enabled]
    settings_path.write_text(json.dumps(settings, indent=2) + "\n")
    settings_path.chmod(0o600)


def catalog_payload(models: list[dict[str, str]], env_path: Path) -> dict[str, object]:
    selected = read_env_value(env_path, "PI_ENRICH_MODEL")
    default = luna_default(models)
    return {
        "models": models,
        "selectedModel": selected,
        "defaultModel": default,
        "fetchedAt": utc_now(),
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("command", choices=("catalog", "get", "set", "bootstrap"))
    parser.add_argument("--run-dir", required=True, type=Path)
    parser.add_argument("--model")
    parser.add_argument("--api-url", default=os.environ.get("ASTER_CLOVER_URL", DEFAULT_API_URL))
    parser.add_argument("--key-path", type=Path, default=Path(os.environ.get("ASTER_CLOVER_KEY_PATH", "/etc/pi-worker/clover-api-key")))
    parser.add_argument("--harness", type=Path, default=Path(os.environ.get("ASTER_PI_HARNESS_DIR", "/srv/pi-worker/runtime/agents/harness/pi")))
    args = parser.parse_args()
    env_path = args.run_dir / ".env"

    if args.command == "get":
        print(json.dumps({"selectedModel": read_env_value(env_path, "PI_ENRICH_MODEL")}))
        return 0

    models = fetch_catalog(args.api_url, args.key_path)
    payload = catalog_payload(models, env_path)
    available = {model["id"] for model in models}

    if args.command == "catalog":
        print(json.dumps(payload))
        return 0

    selected = args.model or read_env_value(env_path, "PI_ENRICH_MODEL")
    if args.command == "bootstrap" and (not selected or selected in LEGACY_DEFAULTS):
        selected = str(payload["defaultModel"])
    if not selected or selected not in available:
        raise SystemExit("selected model is not present in the current Clover catalog")

    write_env_value(env_path, "PI_ENRICH_MODEL", selected)
    update_pi_config(args.harness, args.api_url, args.key_path, models, selected)
    payload["selectedModel"] = selected
    print(json.dumps(payload))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
