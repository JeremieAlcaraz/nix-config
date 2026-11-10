#!/usr/bin/env python3
"""Add the stars worker's Clover model without changing other Pi providers."""
import json
import os
import sys
import tempfile
from pathlib import Path

path = Path(sys.argv[1])
payload = json.loads(path.read_text()) if path.exists() else {}
payload.setdefault("providers", {})["clover"] = {
    "baseUrl": "https://host.tailnet.example/v1",
    "api": "openai-responses",
    "apiKey": "!cat /etc/pi-worker/clover-api-key",
    "models": [{"id": "gpt-6-luna", "name": "GPT-6 Luna via Clover", "reasoning": True, "input": ["text"]}],
}
mode = path.stat().st_mode & 0o777 if path.exists() else 0o600
with tempfile.NamedTemporaryFile("w", dir=path.parent, delete=False) as f:
    json.dump(payload, f, indent=2, ensure_ascii=False)
    f.write("\n")
    temp = Path(f.name)
temp.chmod(mode)
os.replace(temp, path)
