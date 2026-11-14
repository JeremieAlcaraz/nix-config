# Audit de la propriété et du câblage du service Content en production

Date: 2026-06-28
Last updated: 2026-06-28

Related issues:

- `infra#420` — `[TASK] Audit and preserve production content service wiring`
- `infra#421` — `[TASK] Build and wire content production runtime from kiwifs without changing service contract`
- `infra#423` — `[TASK] Archive deprecated content-platform workspaces under ~/code/_archive`

## Actual audit question

This audit is **not primarily about UI noise**.

The real question is:

```txt
Can we clarify the repository ownership model and archive old content-platform workspaces
without breaking the existing production service at https://host.tailnet.example/?
```

## Current answer

Yes. The production service is now aligned with the target ownership model:

```txt
j12z-content = canonical Markdown content
kiwifs       = KiwiFS tool/runtime source: backend, UI, MCP, binary/image
infra        = production deployment and runtime wiring
```

Current state:

```txt
content source of truth  = j12z-content ✅
production wiring        = infra ✅
production runtime image = kiwifs ✅
local old workspaces     = archived under ~/code/_archive ✅
```

## Current production dependency chain

```txt
infra release.conf
  -> CONTENT_IMAGE=gitea.../kiwifs:v0.20.1-content-runtime.10@sha256:...
  -> content.service / compose.yml
  -> container named content
  -> KiwiFS runtime built from the kiwifs repository
  -> /data/knowledge mounted from /root/apps/content/serve-root
  -> serve-root generated from j12z-content checkout using .kiwiignore policy
  -> svc:content / https://host.tailnet.example
```

Canonical content dependency:

```txt
content-publish.service
  -> content-pull-publish.sh
  -> CONTENT_REPO_URL=https://host.tailnet.example/jeremiealcaraz/j12z-content.git
  -> /root/apps/content/knowledge
  -> just validate
  -> j12z-content/.kiwiignore filtering policy
  -> /root/apps/content/serve-root
```

This is the key split:

```txt
content data is j12z-content
runtime executable/image is kiwifs
production orchestration is infra
```

## Infra-owned production files

Production content wiring lives in `~/code/infra`:

```txt
hosts/poppy/apps/content/README.md
hosts/poppy/apps/content/compose.yml
hosts/poppy/apps/content/release.conf
hosts/poppy/apps/content/publish.env.template
hosts/poppy/systemd/content.service
hosts/poppy/systemd/content-publish.service
hosts/poppy/scripts/content-pull-publish.sh
hosts/poppy/scripts/content-publish-status.sh
hosts/poppy/scripts/content-trigger-publish.sh
hosts/poppy/bootstrap/apply-remote.sh
scripts/poppy/apply-from-magnolia.sh
scripts/poppy/check.sh
hosts/poppy/inventory.yaml
.gitea/workflows/poppy-auto-deploy-release.yml
```

## Historical Poppy runtime image

Historical pinned image from the former Poppy container runtime in `hosts/poppy/apps/content/release.conf`:

```txt
CONTENT_IMAGE=host.tailnet.example/jeremiealcaraz/kiwifs:v0.20.1-content-runtime.10@sha256:6852f966734820d0ebebc24e0f278e78ad21e32c16db4c77b900ea9151520ffb
```

Rollback image retained in `release.conf` comments:

```txt
host.tailnet.example/jeremiealcaraz/j12z-content-os:main@sha256:6ec433621f11b5180d82b0a910632190aebf6349b7c09279e53a654450ac0207
```

The old standalone `jeremiealcaraz/kiwifs` and `j12z-content-os` image lineages are no longer active production sources. Active KiwiFS/Content work lives in `j12zcontent`; these image references remain historical rollback/audit context only and should not be used for new Daisy native builds.

## Production service contract preserved

Container/service:

```txt
container name: content
host port:      3011
container port: 3334
Tailscale:      svc:content
public URL:     https://host.tailnet.example
```

Environment:

```txt
KIWIFS_ROOT=/data/knowledge
KIWIFS_HOST=0.0.0.0
KIWIFS_PORT=3334
KIWIFS_SEARCH=sqlite
CONTENT_OS_ALLOW_EMPTY_KNOWLEDGE=0
```

Mount contract:

```txt
/root/apps/content/serve-root  -> /data/knowledge:ro
/root/apps/content/kiwi-state  -> /data/knowledge/.kiwi
/root/apps/content/surreal     -> /data/surreal
```

Publish contract:

```txt
/root/apps/content/knowledge   # full j12z-content checkout
/root/apps/content/serve-root  # generated runtime-served tree derived from j12z-content/.kiwiignore
content-publish.service        # pulls/validates/publishes content
content-trigger-publish.sh     # agent/UI publish trigger
content-publish-status.sh      # status JSON
```

## Local archive state

Deprecated local workspaces were moved out of active `~/code/` into the shared archive directory:

```txt
~/code/_archive/content-os
~/code/_archive/j12z-content-ui
~/code/_archive/j12z-content-infra
```

Active workspaces are:

```txt
~/code/j12z-content
~/code/kiwifs
~/code/infra
```

This was local filesystem archival only. It did not delete or archive remote Gitea repositories or registry images.

## What is safe now

Safe:

```txt
- continue content work in j12z-content
- continue KiwiFS tool/runtime work in kiwifs
- continue production wiring work in infra
- read historical context from ~/code/_archive/* when needed
- keep old Gitea repos/images as historical rollback/context for now
```

## What is still not safe to do casually

Not safe without a new explicit issue:

```txt
- deleting old local archive directories
- deleting/retiring the j12z-content-os Gitea repo
- deleting registry images, especially the rollback digest
- changing release.conf outside a deployment task
- removing serve-root filtering or bypassing the .kiwiignore-derived publish policy
- changing svc:content or port 3011
```

## Existing guardrails

`scripts/poppy/check.sh` verifies the content service contract, including:

```txt
content.service enabled/active
content podman container running
running image digest matches release.conf
full Git checkout exists
filtered serve-root exists
.kiwiignore-filtered technical/generated paths absent from serve-root
editorial paths present in serve-root
container serves filtered root
local tree on 127.0.0.1:3011 is filtered
local index.md is readable
content-publish-status JSON is healthy
svc:content proxies to 127.0.0.1:3011
HTTPS tree is filtered via Tailscale
HTTPS index.md is readable via Tailscale
```

These checks passed after the `kiwifs` runtime migration and after local workspace archival.

## Recommended next steps

No immediate production cleanup is required.

Future optional tasks:

1. Let the `kiwifs` runtime image run for a while before considering deeper cleanup.
2. Later, create a dedicated issue to decide whether old Gitea repos should be marked archived.
3. Later, create a dedicated issue to decide registry retention/purge policy.
4. Return to lower-priority KiwiFS UX/content workflow tasks.

## Bottom line

The content platform repo model is now operationally clear:

```txt
j12z-content = content
kiwifs       = tool/runtime source
infra        = production wiring
_archive     = local historical context only
```

Production currently serves content via a `kiwifs` image while reading canonical Markdown content published from `j12z-content`.
