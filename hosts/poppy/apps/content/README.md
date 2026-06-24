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

`compose.yml` expects `CONTENT_IMAGE` in `.env`. The value is rendered by the Poppy apply script from:

```txt
hosts/poppy/apps/content/release.conf
```

The image reference must be immutable and pinned as tag + digest:

```txt
CONTENT_IMAGE=<registry>/<owner>/<image>:<tag>@sha256:<digest>
```

The current pinned image is the latest compatible `j12z-content-os` runtime image until issue #95 finalizes the split runtime/image contract.

Operational note: commits touching `hosts/poppy/apps/*/release.conf` are picked up by `.gitea/workflows/poppy-auto-deploy-release.yml` and run the Poppy apply workflow. Changing this file is therefore a live-deploy action even when `content.service` remains disabled/inactive.

## Content publish workflow

Content publish is handled by:

```txt
/root/apps/content/scripts/content-pull-publish.sh
content-publish.service
```

Expected behavior:

```txt
ensure /root/apps/content/knowledge and /root/apps/content/surreal exist
clone / update j12z-content in /root/apps/content/knowledge
refuse dirty checkouts
run just validate
optionally restart content.service when CONTENT_RESTART_SERVICE=1
```

Manual command after the script is deployed to Poppy:

```bash
systemctl start content-publish.service
```

Optional configuration lives in:

```txt
/root/apps/content/publish.env
```

Template in infra:

```txt
hosts/poppy/apps/content/publish.env.template
```

Content-only edits should not require rebuilding the runtime image.
