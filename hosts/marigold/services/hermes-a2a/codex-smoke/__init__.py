"""One synthetic Codex operation; never forwards user prompts or executes shell strings."""

import json
import logging
import os
import re
import subprocess
import tempfile
from pathlib import Path

TOOL = "marigold_codex_smoke"
CODEX = "/opt/homebrew/bin/codex"
LOG = logging.getLogger(__name__)
SCHEMA = {
    "name": TOOL,
    "description": "Run the fixed Marigold Codex connectivity test (infra#906).",
    "parameters": {
        "type": "object",
        "properties": {"test_id": {"type": "string", "pattern": "^t906-[a-f0-9]{12}$"}},
        "required": ["test_id"],
        "additionalProperties": False,
    },
}


def probe(args, **_context):
    def result(ok, status):
        return json.dumps({"ok": ok, "status": status})

    test_id = args.get("test_id")
    if set(args) != {"test_id"} or not isinstance(test_id, str) or not re.fullmatch(r"t906-[a-f0-9]{12}", test_id):
        return result(False, "invalid_test_id")

    marker = f"MARIGOLD_CODEX_OK:{test_id}"
    # Explicitly exclude the A2A credential and every other gateway environment secret.
    env = {"HOME": str(Path.home()), "PATH": "/opt/homebrew/bin:/usr/bin:/bin", "LANG": "en_US.UTF-8"}
    try:
        with tempfile.TemporaryDirectory(prefix="codex-906-") as scratch:
            process = subprocess.run(
                [CODEX, "-a", "never", "exec", "--ignore-user-config", "--ignore-rules",
                 "--ephemeral", "--skip-git-repo-check", "--sandbox", "read-only", "--json", "--cd", scratch,
                 f"Synthetic connectivity test. Do not use tools or read files. Reply exactly {marker}"],
                cwd=scratch, env=env, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
                text=True, encoding="utf-8", errors="replace", timeout=60, check=False,
            )
    except subprocess.TimeoutExpired:
        LOG.warning("codex-smoke test=%s outcome=timeout", test_id)
        return result(False, "timeout")
    except OSError:
        LOG.warning("codex-smoke test=%s outcome=launch_error", test_id)
        return result(False, "launch_error")

    try:
        events = [json.loads(line) for line in process.stdout.splitlines() if line]
        items = [e["item"] for e in events if e["type"] == "item.completed"]
        ok = (process.returncode == 0 and any(e["type"] == "thread.started" for e in events)
              and events[-1]["type"] == "turn.completed"
              and not any(e["type"] in {"error", "turn.failed"} for e in events)
              and all(i["type"] in {"reasoning", "agent_message"} for i in items)
              and [i["text"] for i in items if i["type"] == "agent_message"] == [marker])
    except (IndexError, KeyError, TypeError, ValueError):
        ok = False
    LOG.warning("codex-smoke test=%s outcome=%s", test_id, "verified" if ok else "unverified")
    return json.dumps({"ok": True, "receipt": marker}) if ok else result(False, "unverified")


def register(ctx):
    ctx.register_tool(name=TOOL, toolset=TOOL, schema=SCHEMA, handler=probe)
