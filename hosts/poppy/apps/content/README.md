# Content service on Poppy

Planned production app layout for the J12Z content service exposed as:

```txt
https://host.tailnet.example/
svc:content
```

This app follows the existing Poppy convention: production service wiring lives in `~/code/infra`, while canonical Markdown content lives in `~/code/j12z-content` and is checked out or synced on Poppy as external runtime data.

## Poppy paths

```txt
/root/apps/content/
  compose.yml        # podman-compose app definition, copied from infra
  .env               # rendered env file, not committed
  knowledge/         # Git-backed j12z-content checkout mounted read-only at /data/knowledge
  surreal/           # derived/rebuildable SurrealDB state mounted at /data/surreal if enabled later
```

Container mount contract:

```txt
/root/apps/content/knowledge -> /data/knowledge  # read-only canonical Markdown checkout
/root/apps/content/surreal   -> /data/surreal    # derived/rebuildable data, not canonical content
```

The runtime must fail fast if:

```txt
/data/knowledge/index.md
```

is missing.

## Ports and Tailscale

Port `3010` is already used by `oss` on Poppy, so this service reserves:

```txt
host port:      3011
container port: 3334
Tailscale:      svc:content -> poppy:3011
URL:            https://host.tailnet.example/
```

The actual Tailscale serve/ACL change is applied by the dedicated service wiring task, not by this layout file alone.

## Image handoff

`compose.yml` expects `CONTENT_IMAGE` in `.env`.

`release.conf` and pinned digest auto-deploy wiring are handled by issue #102. Until then this folder is a layout/skeleton and must not be treated as deployed.

## Content publish workflow

Issue #97 owns the pull/publish workflow. Expected shape:

```txt
git -C /root/apps/content/knowledge pull --ff-only
just validate
restart or refresh content runtime if needed
```

Content-only edits should not require rebuilding the runtime image.
