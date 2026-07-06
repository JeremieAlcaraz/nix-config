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
  knowledge/         # full Git-backed j12z-content checkout used for pull/validate/export
  serve-root/        # generated filtered editorial tree mounted read-only at /data/knowledge
  kiwi-state/        # writable KiwiFS runtime state mounted at /data/knowledge/.kiwi
  surreal/           # derived/rebuildable SurrealDB state mounted at /data/surreal if enabled later
```

Container mount contract:

```txt
/root/apps/content/serve-root  -> /data/knowledge       # read-only filtered editorial tree for KiwiFS UI
/root/apps/content/kiwi-state  -> /data/knowledge/.kiwi # writable KiwiFS lock/search runtime state
/root/apps/content/surreal     -> /data/surreal         # derived/rebuildable data, not canonical content
```

The full canonical checkout remains outside the container mount at:

```txt
/root/apps/content/knowledge
```

It is used by `content-publish.service` for Git pull, validation, and export commands. The filtered `serve-root/` is regenerated after validation from the checkout's `.kiwiignore` policy.

The intended model is:

```txt
j12z-content/.kiwiignore  # filtering policy source of truth
serve-root/               # generated production runtime tree
```

Technical/generated repo paths such as `exports/`, `scripts/`, `tests/`, `contracts/`, `schemas/`, `requirements.txt`, and `justfile` remain in `knowledge/` but are not exposed in KiwiFS. Editorial paths such as `index.md`, `README.md`, `SCHEMA.md`, `audiences/`, `brand/`, `campaigns/`, `content/`, `decisions/`, `events/`, `offers/`, `pages/`, `templates/`, and `topics/` are copied into `serve-root/`.

## Runtime contract

The production image is runtime-only. It must not be treated as the canonical Markdown source of truth.

Runtime inputs:

```txt
CONTENT_IMAGE       # rendered from release.conf into /root/apps/content/.env
KIWIFS_ROOT         # /data/knowledge
KIWIFS_HOST         # 0.0.0.0
KIWIFS_PORT         # 3334
KIWIFS_SEARCH       # sqlite
```

Mount contract:

```txt
/data/knowledge       # read-only filtered editorial tree generated from j12z-content
/data/knowledge/.kiwi # writable KiwiFS lock/search runtime state
/data/surreal         # writable derived/rebuildable state, not canonical content
```

Startup safety:

```txt
CONTENT_OS_ALLOW_EMPTY_KNOWLEDGE=0
```

The runtime must fail fast if:

```txt
/data/knowledge/index.md
```

is missing. Empty-vault startup is reserved for explicit dev/test runs only by setting `CONTENT_OS_ALLOW_EMPTY_KNOWLEDGE=1`; production must keep the default refusal behavior.

The currently pinned image is built from the `kiwifs` repository and satisfies this contract: its entrypoint serves `KIWIFS_ROOT`, exposes port `3334`, and refuses missing `index.md` unless explicitly overridden. The previous `j12z-content-os` image lineage is retained only as documented rollback context.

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

The current pinned image is the compatible `kiwifs` runtime image verified against the external checkout contract. Any future image replacement must preserve the same `/data/knowledge` and `/data/surreal` contract.

Operational note: commits touching `hosts/poppy/apps/*/release.conf` are picked up by `.gitea/workflows/poppy-auto-deploy-release.yml` and run the Poppy apply workflow. Changing this file is therefore a live-deploy action even when `content.service` remains disabled/inactive.

## Content publish workflow

Content publish is handled by:

```txt
/root/apps/content/scripts/content-pull-publish.sh
content-publish.service
content-publish.timer
```

Publish trigger/status helpers are available at:

```txt
/root/apps/content/scripts/content-trigger-publish.sh
/root/apps/content/scripts/content-publish-status.sh
```

Expected behavior:

```txt
ensure /root/apps/content/knowledge, /root/apps/content/serve-root, and /root/apps/content/surreal exist
clone / update j12z-content in /root/apps/content/knowledge
refuse dirty checkouts
run just validate
rebuild /root/apps/content/serve-root from the checkout .kiwiignore filtering policy
optionally restart content.service when CONTENT_RESTART_SERVICE=1
```

The deploy flow enables `content-publish.timer`, which refreshes the checkout and filtered serve root shortly after boot and every 10 minutes. Manual command after the script is deployed to Poppy:

```bash
systemctl start content-publish.service
```

Agent/UI-oriented command after a Git-backed edit commit has been pushed:

```bash
/root/apps/content/scripts/content-trigger-publish.sh
```

It starts `content-publish.service` and then emits JSON status showing whether Poppy is published at `origin/main`, whether the service is active, and whether local/Tailnet KiwiFS checks pass.

Status-only command:

```bash
/root/apps/content/scripts/content-publish-status.sh
```

Example shape:

```json
{
  "ok": true,
  "published": true,
  "branch": "main",
  "poppy_head": "184a48b...",
  "origin_head": "184a48b...",
  "service_active": true,
  "local_tree_ok": true,
  "tailnet_tree_ok": true,
  "errors": []
}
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
