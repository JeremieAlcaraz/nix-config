# Production content service wiring audit

Date: 2026-06-28

Issue: `infra#420` — `[TASK] Audit and preserve production content service wiring`

## Goal

Preserve the current production behavior for:

```txt
https://host.tailnet.example/
svc:content
```

while the content platform ownership is clarified around:

```txt
~/code/j12z-content  # canonical Markdown content
~/code/kiwifs        # KiwiFS tool/backend/UI/binary
~/code/infra         # production runtime/deployment
```

This audit is documentation-only. It does not change `release.conf`, does not restart services, does not change Tailscale serve, and does not archive any old repository.

## Live smoke result

Public URL checks from this audit:

```bash
curl -m 30 -fsS https://host.tailnet.example/api/kiwi/tree
curl -m 12 -fsS 'https://host.tailnet.example/api/kiwi/file?path=index.md'
```

Observed tree root children:

```txt
audiences
brand
campaigns
content
events
index.md
offers
pages
templates
topics
```

Observed technical paths absent from public tree:

```txt
justfile
requirements.txt
scripts
tests
contracts
schemas
```

`index.md` is readable over HTTPS and returns the current J12Z Content Operating System index frontmatter/body.

Note: `HEAD /` returned `405` because the service allows `OPTIONS, GET`; use `GET`/API checks for health.

## Infra-owned files

Current production wiring lives in `~/code/infra`:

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

## Current runtime contract

Runtime app path on Poppy:

```txt
/root/apps/content
```

Expected layout:

```txt
/root/apps/content/compose.yml
/root/apps/content/.env
/root/apps/content/knowledge/   # full Git-backed j12z-content checkout
/root/apps/content/serve-root/  # filtered editorial tree served by KiwiFS
/root/apps/content/kiwi-state/  # writable KiwiFS runtime state mounted at .kiwi
/root/apps/content/surreal/     # derived/rebuildable state if enabled later
/root/apps/content/scripts/
```

Container mount contract from `hosts/poppy/apps/content/compose.yml`:

```txt
./serve-root -> /data/knowledge:ro
./kiwi-state -> /data/knowledge/.kiwi
./surreal    -> /data/surreal
```

Runtime environment:

```txt
KIWIFS_ROOT=/data/knowledge
KIWIFS_HOST=0.0.0.0
KIWIFS_PORT=3334
KIWIFS_SEARCH=sqlite
CONTENT_OS_ALLOW_EMPTY_KNOWLEDGE=0
```

Host/container ports:

```txt
host:      3011
container: 3334
public:    svc:content -> https://host.tailnet.example
```

## Current image source

Current pinned image in `hosts/poppy/apps/content/release.conf`:

```txt
host.tailnet.example/jeremiealcaraz/j12z-content-os:main@sha256:6ec433621f11b5180d82b0a910632190aebf6349b7c09279e53a654450ac0207
```

This is intentionally transitional. It is still the production-compatible runtime image until a future dedicated migration replaces it.

Important: changing `hosts/poppy/apps/content/release.conf` is a live-deploy action. `.gitea/workflows/poppy-auto-deploy-release.yml` watches release files and runs the Poppy apply workflow.

## Publish flow

`content-publish.service` runs:

```txt
/root/apps/content/scripts/content-pull-publish.sh
```

Default publish configuration from `publish.env.template`:

```txt
CONTENT_REPO_URL=https://host.tailnet.example/jeremiealcaraz/j12z-content.git
CONTENT_BRANCH=main
CONTENT_APP_DIR=/root/apps/content
CONTENT_CHECKOUT_DIR=/root/apps/content/knowledge
CONTENT_SERVE_ROOT_DIR=/root/apps/content/serve-root
CONTENT_SURREAL_DIR=/root/apps/content/surreal
CONTENT_RESTART_SERVICE=0
CONTENT_SERVICE_NAME=content.service
```

Publish script behavior:

1. clone or fast-forward pull `j12z-content` into `knowledge/`;
2. refuse dirty checkouts;
3. run `just validate` in the checkout;
4. verify `index.md` exists;
5. rebuild `serve-root/` from editorial paths only;
6. create `.kiwi/` inside `serve-root` so `kiwi-state` can be mounted there;
7. verify technical paths did not leak into `serve-root`;
8. write `.content-published-*` markers;
9. do **not** restart `content.service` unless `CONTENT_RESTART_SERVICE=1`.

Editorial paths copied into `serve-root`:

```txt
index.md
audiences
brand
campaigns
content
events
offers
pages
templates
topics
```

Technical paths explicitly excluded from `serve-root`:

```txt
justfile
requirements.txt
scripts
tests
contracts
schemas
```

This serve-root filtering is why production is cleaner than local `just kiwi` currently is.

## Apply workflow notes

`scripts/poppy/apply-from-magnolia.sh` stages content files and services for Poppy:

```txt
compose.yml
.env rendered from release.conf
.kiwi/config.toml
publish.env.template
content-pull-publish.sh
content-publish-status.sh
content-trigger-publish.sh
content.service
content-publish.service
```

`hosts/poppy/bootstrap/apply-remote.sh` installs the content files/services, but current dry-run and non-dry-run flow intentionally does **not** enable or start `content.service` / `content-publish.service` inside the generic systemd enable block. The service must be managed by a dedicated content task/runbook to avoid accidental deploy changes.

## Existing checks

`scripts/poppy/check.sh` already contains content checks for:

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

These checks are the main regression guard before and after any future production migration.

## What must not break

Future cleanup/archive work must not remove or change production dependencies until a dedicated migration verifies replacements:

- do not delete the transitional `j12z-content-os` image reference while `release.conf` still points to it;
- do not change `release.conf` casually; it can trigger live deploy;
- do not remove `content-pull-publish.sh` serve-root filtering without replacing it with equivalent KiwiFS ignore support or another audited filter;
- do not mount the full `knowledge/` checkout directly into `/data/knowledge` in production unless `.kiwiignore` or equivalent is implemented and validated;
- do not change port `3011` or `svc:content` without Tailscale and smoke-test updates;
- do not archive/delete old repos until production image/runtime references have been mapped or replaced.

## Recommended next steps

1. Keep production as-is while local cleanup continues.
2. Create a follow-up infra issue to document the exact current live state from Poppy host commands, if deeper SSH verification is needed.
3. Before changing runtime image source, create a dedicated issue such as:

   ```txt
   [TASK] Wire content production runtime to kiwifs image without changing service contract
   ```

   Acceptance must include preserving:

   ```txt
   /data/knowledge mount contract
   serve-root filtering
   port 3011
   svc:content routing
   content-publish workflow
   rollback to current digest
   ```

4. Only after production wiring is understood and replacement image flow exists, archive/deprecate old local workspaces and old Gitea repos.

## Cleanup implication

It is safe to treat these local workspaces as historical from a development-model perspective:

```txt
~/code/content-os
~/code/j12z-content-ui
~/code/j12z-content-infra
```

But it is **not** safe to delete/retire the old `j12z-content-os` production image lineage until `hosts/poppy/apps/content/release.conf` no longer points to it and the replacement has passed the checks above.
