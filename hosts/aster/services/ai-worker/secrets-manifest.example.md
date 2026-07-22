# Example secrets manifest — aster

This file is an example only. The real manifest lives on `aster` at:

```txt
/etc/pi-worker/secrets-manifest.md
```

Do not put secret values in the manifest. Record only names, purpose and operational metadata.

| Env var | Purpose | Permission posture | Revoke / rotate where | Rotation procedure | Last rotated |
|---|---|---|---|---|---|
| `GITEA_TOKEN` | Repo and issue automation from pi tasks | Broad enough for useful infra automation; prefer a dedicated token when convenient | Gitea user settings / applications | Create replacement token, update `/etc/pi-worker/worker.env`, run a Gitea smoke test, revoke old token | `YYYY-MM-DD` |
| `OPENROUTER_API_KEY` | LLM provider for pi | Provider account key; may be broad | OpenRouter dashboard | Generate replacement key, update `/etc/pi-worker/worker.env`, run `/opt/pi/pi --list-models`, revoke old key | `YYYY-MM-DD` |
| `ANTHROPIC_API_KEY` | Optional LLM provider for pi | Provider account key; may be broad | Anthropic console | Generate replacement key, update `/etc/pi-worker/worker.env`, run a small pi smoke test, revoke old key | `YYYY-MM-DD` |
| `OPENAI_API_KEY` | Optional LLM provider for pi | Provider account key; may be broad | OpenAI dashboard | Generate replacement key, update `/etc/pi-worker/worker.env`, run a small pi smoke test, revoke old key | `YYYY-MM-DD` |

## Notes

- Add only secrets that actually exist on `aster`.
- Keep values in `/etc/pi-worker/worker.env`, never in this manifest.
- If a task-specific secret is injected into `/srv/pi-worker/runs/<run-id>/.env`, document it in the task notes only if needed, never in collected artifacts.
