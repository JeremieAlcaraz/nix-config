# Secrets policy — aster pi worker

`aster` is a trusted remote worker. It is allowed to be useful and powerful, including holding broad credentials when that is the practical option.

The safety boundary is not strict least privilege. The boundary is:

- secrets live outside the repo;
- durable secrets are documented by name, purpose and revocation path;
- temporary task secrets stay inside one run workspace;
- artifact collection is allowlisted and scanned;
- credentials can be revoked or rotated when a run leaks too much context.

## Permission posture

Prefer scoped tokens when convenient, but do not block useful automation just because a broad credential is required.

If a broad credential is used, it must be:

1. stored only on `aster`, not committed;
2. listed in a manifest without its value;
3. revocable from a known dashboard, CLI or account page;
4. replaceable by updating the worker env file;
5. excluded from task artifacts.

## Secret classes

### Durable worker secrets

Durable worker secrets are credentials that make the long-lived worker useful across tasks.

Examples:

- `GITEA_TOKEN` for repository and issue automation;
- `OPENROUTER_API_KEY`, `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, or similar LLM provider keys;
- service credentials used by multiple long-running pi tasks.

Store them on `aster` only:

```txt
/etc/pi-worker/worker.env
/etc/pi-worker/secrets-manifest.md
```

The manifest contains names and operational metadata only, never values.

### Temporary task secrets

Temporary task secrets are credentials needed by one run only.

Store them under the run workspace:

```txt
/srv/pi-worker/runs/<run-id>/.env
```

They must be removed with the workspace cleanup.

## Run workspace convention

Use this layout for #223 orchestration:

```txt
/srv/pi-worker/runs/<run-id>/
  input/          # copied task input, not secrets by default
  work/           # mutable working tree / scratch space
  artifacts/      # only directory collected back to marigold by default
  logs/           # logs; collect only safe summaries unless explicitly requested
  .env            # temporary task secrets, never collected
```

Collect by allowlist, not by copying the whole run directory.

Allowed default collection:

```txt
artifacts/
logs/safe-summary.*
```

Never collect by default:

```txt
.env
*.env
*.key
*.pem
id_rsa*
secrets*
credentials*
*/.config/op/*
*/.aws/credentials
*/.ssh/*
```

## Artifact leak checks

Before copying artifacts back to `marigold`, #223 should scan the selected artifact set. A simple first-pass scanner can block obvious leaks:

```bash
rg -n --hidden --no-ignore \
  '([A-Z0-9_]*(TOKEN|SECRET|PASSWORD|API_KEY)[A-Z0-9_]*=|sk-[A-Za-z0-9_-]{20,}|ghp_[A-Za-z0-9_]{20,}|glpat-[A-Za-z0-9_-]{20,}|AIza[0-9A-Za-z_-]{20,})' \
  /srv/pi-worker/runs/<run-id>/artifacts
```

If it matches, do not copy automatically. Inspect, redact or explicitly override.

## Rotation checklist

For each durable secret, keep enough metadata to rotate quickly:

1. find the secret name in `/etc/pi-worker/secrets-manifest.md`;
2. revoke or rotate it at the documented provider location;
3. update `/etc/pi-worker/worker.env` on `aster`;
4. restart/re-run only the affected worker/task process;
5. re-run the affected task or smoke test;
6. record the rotation date in the manifest.

The repo stores only examples. The real manifest remains on `aster`.
