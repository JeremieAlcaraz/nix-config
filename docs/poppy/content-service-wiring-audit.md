# Production content service ownership and wiring audit

Date: 2026-06-28

Issue: `infra#420` — `[TASK] Audit and preserve production content service wiring`

## Actual audit question

This audit is **not primarily about UI noise**.

The real question is:

```txt
Can we clarify the repository ownership model and archive old content-platform workspaces
without breaking the existing production service at https://host.tailnet.example/?
```

Target ownership model:

```txt
j12z-content = canonical Markdown content
kiwifs       = KiwiFS tool/runtime source: backend, UI, MCP, binary/image
infra        = production deployment and runtime wiring
```

This document records what production currently depends on, what is already aligned with the target model, what is still legacy/transitional, and what must happen before old repos/workspaces can be archived.

## Executive summary

Current state:

```txt
content source of truth  = already j12z-content ✅
production wiring        = already infra ✅
production runtime image = still j12z-content-os ⚠️
```

So the platform is only **partially consolidated**.

What this means:

- `j12z-content` is already the production content checkout.
- `infra` already owns the production service definition, publish flow, checks, and Tailscale wiring.
- `kiwifs` is now the clean development repo for the tool, but production does **not** yet run an image built from `kiwifs`.
- `content-os` cannot be fully retired while `hosts/poppy/apps/content/release.conf` still points to a `j12z-content-os` image.

## Current production dependency chain

```txt
infra release.conf
  -> CONTENT_IMAGE=gitea.../j12z-content-os:main@sha256:...
  -> content.service / compose.yml
  -> container named content
  -> KiwiFS runtime inside transitional j12z-content-os image
  -> /data/knowledge mounted from /root/apps/content/serve-root
  -> serve-root generated from j12z-content checkout
  -> svc:content / https://host.tailnet.example
```

Canonical content dependency:

```txt
content-publish.service
  -> content-pull-publish.sh
  -> CONTENT_REPO_URL=https://host.tailnet.example/jeremiealcaraz/j12z-content.git
  -> /root/apps/content/knowledge
  -> just validate
  -> /root/apps/content/serve-root
```

This is the key split:

```txt
content data is already j12z-content
runtime executable/image is still j12z-content-os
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

This part is already aligned with the target model: prod wiring belongs in `infra`.

## Runtime image still points to legacy naming

Current pinned image in `hosts/poppy/apps/content/release.conf`:

```txt
CONTENT_IMAGE=host.tailnet.example/jeremiealcaraz/j12z-content-os:main@sha256:6ec433621f11b5180d82b0a910632190aebf6349b7c09279e53a654450ac0207
```

This is the main blocker to fully archiving the old `content-os` / `j12z-content-os` world.

Important consequences:

- Do not delete or disable the old image lineage yet.
- Do not remove historical `j12z-content-os` repo/image references until a replacement runtime image exists.
- Do not edit `release.conf` casually: it is watched by deploy automation and is a live deployment lever.

## Production service contract to preserve

Any replacement runtime built from `~/code/kiwifs` must preserve the current external contract.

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
CONTENT_OS_ALLOW_EMPTY_KNOWLEDGE=0  # or replacement equivalent fail-fast behavior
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
/root/apps/content/serve-root  # generated runtime-served tree
content-publish.service        # pulls/validates/publishes content
content-trigger-publish.sh     # agent/UI publish trigger
content-publish-status.sh      # status JSON
```

## Current live smoke checks

This audit performed read-only checks against production:

```bash
curl -m 30 -fsS https://host.tailnet.example/api/kiwi/tree
curl -m 12 -fsS 'https://host.tailnet.example/api/kiwi/file?path=index.md'
```

Observed:

- the public API responds;
- `index.md` is readable;
- production currently exposes the expected editorial tree.

These checks prove the current service is alive before cleanup work, but they are not the main purpose of the audit.

## What is safe to clean now

Safe now:

```txt
- stop creating new planning/issues in content-os
- keep content-os as historical archive only
- keep j12z-content-ui as abandoned/historical only
- keep j12z-content-infra as historical/runtime experiment only
- continue content work in j12z-content
- continue KiwiFS tool work in kiwifs
- continue production wiring work in infra
```

Potentially safe local-only cleanup, after one final human confirmation:

```txt
~/code/content-os           -> ~/code/_archive-content-os
~/code/j12z-content-ui      -> ~/code/_archive-j12z-content-ui
~/code/j12z-content-infra   -> ~/code/_archive-j12z-content-infra
```

But this is local filesystem cleanup only. It must not imply deleting Gitea repos or container images.

## What is not safe to clean yet

Not safe yet:

```txt
- deleting/retiring the j12z-content-os Gitea repo if image/build history is still needed
- deleting old container images referenced by release.conf
- changing release.conf to a kiwifs image before a compatibility test
- removing serve-root filtering before an equivalent replacement exists
- changing svc:content or port 3011 casually
```

## Required migration before fully retiring content-os

To fully complete the cleanup, create and complete a dedicated production migration task:

```txt
[TASK] Build and wire content production runtime from kiwifs without changing service contract
```

That task must:

1. Build/publish an immutable image from `~/code/kiwifs`.
2. Verify it supports the existing runtime contract:

   ```txt
   KIWIFS_ROOT=/data/knowledge
   KIWIFS_HOST=0.0.0.0
   KIWIFS_PORT=3334
   read-only /data/knowledge with writable /data/knowledge/.kiwi
   fail-fast when index.md is missing
   ```

3. Test it locally or in staging with the existing `serve-root` layout.
4. Update `hosts/poppy/apps/content/release.conf` only after validation.
5. Preserve rollback to the current digest:

   ```txt
   host.tailnet.example/jeremiealcaraz/j12z-content-os:main@sha256:6ec433621f11b5180d82b0a910632190aebf6349b7c09279e53a654450ac0207
   ```

6. Run existing `scripts/poppy/check.sh` content checks after deployment.

## Existing guardrails

`scripts/poppy/check.sh` already contains useful content service checks:

```txt
content.service enabled/active
content podman container running
running image digest matches release.conf
full Git checkout exists
filtered serve-root exists
technical paths absent from serve-root
editorial paths present in serve-root
container serves filtered root
local tree on 127.0.0.1:3011 is filtered
local index.md is readable
content-publish-status JSON is healthy
svc:content proxies to 127.0.0.1:3011
HTTPS tree is filtered via Tailscale
HTTPS index.md is readable via Tailscale
```

These are the regression guardrails for any future production migration.

## Recommended next steps

Recommended order:

1. **Create the production runtime replacement issue** in `infra`:

   ```txt
   [TASK] Build and wire content production runtime from kiwifs without changing service contract
   ```

2. **Optionally archive local workspaces** by renaming them locally, not deleting repos/images:

   ```txt
   ~/code/content-os -> ~/code/_archive-content-os
   ~/code/j12z-content-ui -> ~/code/_archive-j12z-content-ui
   ~/code/j12z-content-infra -> ~/code/_archive-j12z-content-infra
   ```

3. After the `kiwifs` runtime image is live and rollback is documented, mark old Gitea repos/images as archived/deprecated.

4. Only then consider deletion or deeper cleanup.

## Bottom line

The repo model is clear now:

```txt
j12z-content = content
kiwifs       = tool/runtime source
infra        = production wiring
```

But production still has one legacy dependency:

```txt
release.conf -> j12z-content-os image
```

So the cleanup is not complete until that runtime image is replaced by a `kiwifs`-owned image with the same service contract.
