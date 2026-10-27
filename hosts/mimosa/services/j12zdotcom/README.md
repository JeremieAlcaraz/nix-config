# j12z.com web service

Mimosa runs the J12Z Astro/Web and Core services. Hawthorn remains the public Caddy/Cloudflare gateway and proxies the main site to `mimosa:4321`.

## Runtime boundary

`webserver.nix` owns the application processes:

- Core/SurrealDB on their existing ports;
- Astro Node on the loopback-only `127.0.0.1:4324` upstream;
- cumulative immutable Astro assets on `0.0.0.0:4322`.

`content-releases.nix` owns the editorial fast-release boundary:

- Nginx on `0.0.0.0:4321`;
- immutable partial-SSG release storage;
- validation, activation, rollback, retention and targeted Cloudflare purge;
- authoritative static routing for article-owned routes.

No request evaluates MDX. The normal Astro application remains the fallback only for routes outside the active content boundary.

## Private Surrealist studio

The accepted architecture for `https://surrealist.jeremiealcaraz.com` is documented in [`surrealist-web.md`](./surrealist-web.md).

Surrealist Web remains a static, pinned workload on Mimosa. A dedicated Tailscale Service carries raw TCP 443 to a loopback Caddy listener, which serves the SPA and selectively proxies the required SurrealDB routes to `127.0.0.1:8000`. SurrealDB stays loopback-only, the existing `svc:j12z-surrealdb:8000` Desktop endpoint remains available, and no public Cloudflare Tunnel or Funnel is introduced.

The browser workflow uses a database-scoped `EDITOR` identity for `prod/j12z`; it never embeds or uses the SurrealDB `root` credentials.

The reproducible static package is defined by [`surrealist-web-package.nix`](./surrealist-web-package.nix) and exposed as the flake output `packages.x86_64-linux.surrealist-web`. [`surrealist-web.nix`](./surrealist-web.nix) owns the loopback Caddy listener, ACME certificate and DNS reconciliation. `ops/tailscale/services.json` owns the `svc:j12z-surrealist` declaration. The database-level `EDITOR` identity remains a separate story and is never embedded in these files.

The Cloudflare DNS-only A record points directly to the service TailVIP `192.0.2.20`. This avoids public recursive resolvers returning NXDOMAIN when following a CNAME to private MagicDNS. DNS is publicly resolvable, while network access remains restricted to the tailnet. Tailscale forwards TCP 443 without terminating TLS to Caddy on `127.0.0.1:8443`. If the Tailscale Service is recreated, verify its TailVIP and update `tailscaleServiceIPv4` in `surrealist-web.nix`.

### Database editor identity

`surrealist-editor.nix` reconciles the fixed user `surrealist_editor` as a database-level `EDITOR` on `prod/j12z`. It authenticates locally with the existing root runtime credential, receives the editor password through a systemd credential, and verifies database-level authentication after every reconciliation. Neither password is present in command arguments, logs, Nix expressions or SPA assets.

Surrealist connection fields:

```text
Protocol: wss
Hostname: surrealist.jeremiealcaraz.com
Namespace: prod
Database: j12z
Auth level: Database
Username: surrealist_editor
```

The **Sign in** button in the application header is for SurrealDB Cloud and is not used for this connection.

Copy the password to the macOS clipboard without printing it:

```bash
SOPS_AGE_KEY_FILE=~/.config/sops/age/key.txt \
  sops --decrypt --extract '["j12zdotcom_surrealist_editor"]["password"]' \
  hosts/mimosa/secrets/mimosa.yaml | tr -d '\n' | pbcopy
```

Rotation consists of changing only that SOPS value and deploying Mimosa. `restartUnits` reruns the idempotent `DEFINE USER OVERWRITE`; the previous password stops authenticating. For permanent revocation, first disable the reconciler declaratively, deploy that generation, then execute `REMOVE USER surrealist_editor ON DATABASE` as root. Removing the user while the reconciler remains enabled is temporary because the next service start recreates it.

### Operational validation

Run the non-secret endpoint smoke from a tailnet client:

```bash
./hosts/mimosa/services/j12zdotcom/scripts/surrealist-endpoint-smoke.sh
```

It checks the SPA, security headers, health/version routes, two WebSocket upgrades, the selective proxy boundary and public-DNS non-routability. It does not authenticate or mutate the database.

The import/export round-trip uses two ephemeral in-memory databases and synthetic data only. Build or locate the Linux SurrealDB 3.0.5 package on Magnolia, then run:

```bash
SURREAL_BIN=/nix/store/...-surrealdb-3.0.5/bin/surreal \
  ./hosts/mimosa/services/j12zdotcom/scripts/surrealist-import-export-smoke.sh
```

Production validation established these intentional limits:

- scoped schema-only export works with `EDITOR`;
- production import returns HTTP 403 to `EDITOR` and must not be bypassed with root browser credentials;
- GraphQL returns `NotConfigured` because no `DEFINE CONFIG GRAPHQL` policy has been approved;
- Functions, Parameters and analyzers are currently empty;
- avoid the Authentication view on SurrealDB 3.0.5 because passhash redaction is only guaranteed from 3.2.2.

The validated, PII-minimised query cookbook is [`surrealist-queries.md`](./surrealist-queries.md).

## Release filesystem

```text
/var/lib/j12zdotcom-content-incoming/   # writable only by the upload identity

/var/lib/j12zdotcom-content-releases/  # root-owned, outside the app home
├── releases/<release-id>/     # read-only after validation
│   ├── manifest.json
│   ├── route-manifest.json
│   └── public/
├── current -> releases/<release-id>/public
├── previous -> releases/<release-id>/public
├── state/
│   ├── active-release.json
│   └── activation.jsonl
└── lock
```

`current` and `previous` are replaced with same-filesystem atomic symlink renames. Live files are never updated in place.

## Trust and compatibility checks

Before a pointer can move, `content-release-control.py` verifies:

- static release schema `1.0.0`;
- source release schema `1.1.0`;
- content safety policy `1.0.0`;
- renderer contract version `1.0.0` and canonical repositories;
- full 40-character Git commits and SHA-256 fields;
- raw `route-manifest.json` checksum;
- release ID recomputed from the canonical identity object;
- equality between manifest and route-manifest route inventories;
- safe, unique route paths and URLs;
- exact physical file inventory under `public/`;
- file sizes and checksums;
- absence of symlinks, special files, missing files and untracked files;
- `previousReleaseId` equality with the actually active release.

The installed copy is validated again after staging, then made root-owned/read-only. Hashed `/_astro/` assets are copied into the cumulative immutable asset root before HTML becomes active; a hash collision at the same filename fails closed.

## Authoritative content routes

Once `state/active-release.json` exists, Nginx serves these routes only from `current`:

- `/blog/` and `/blog/<slug>/`;
- `/categories/` and article-derived category pages;
- `/theme/` and article-derived theme pages;
- `/atom/*`;
- `/search-index.json`;
- `/content-sitemap.xml`.

A missing path in that boundary returns `404`; it never falls back to stale article HTML in the application package. Before the first successful activation only, the absence of the state marker preserves the pre-migration Astro behavior.

Other files present in the active release (for example generated Mermaid diagrams, fonts or covers) are served statically when present. Missing non-content paths continue to Astro. Hawthorn keeps the existing long-lived immutable policy for `/_astro/`; HTML, JSON, XML and non-hashed assets remain revalidatable.

## Least-privilege staging

The `j12zdotcom-content-deploy` system user can write only to `/var/lib/j12zdotcom-content-incoming/`. Both upload and installed-release roots deliberately live outside `/var/lib/j12zdotcom`: the deployment identity receives no traversal access to the application database/backups, while the Astro/Core user cannot exploit its writable home directory to rename or delete root-owned releases. Only Nginx receives read access through the world-readable static release tree. Root-owned systemd oneshots cross the activation boundary.

From an administrator session, stage an artifact using an upload-temporary directory and rename it only after transfer completes:

```bash
release=/path/to/static-release
release_id="$(jq -r .releaseId "$release/manifest.json")"
case "$release_id" in
  (*[!0-9a-f]*|'') echo "invalid release ID" >&2; exit 1 ;;
esac

tmp="/var/lib/j12zdotcom-content-incoming/.${release_id}.upload"
final="/var/lib/j12zdotcom-content-incoming/${release_id}"

sudo -u j12zdotcom-content-deploy rm -rf -- "$tmp"
sudo -u j12zdotcom-content-deploy mkdir -m 0750 -- "$tmp"
sudo rsync -a --delete --chown=j12zdotcom-content-deploy:j12zdotcom-content \
  "$release/" "$tmp/"
sudo -u j12zdotcom-content-deploy mv -- "$tmp" "$final"
```

The future `j12zcontent#79` orchestration must implement the same complete-upload-then-rename contract rather than uploading directly into the final incoming directory.

## Validate and activate

Offline validation does not move any pointer:

```bash
sudo j12z-content-release validate \
  --source "/var/lib/j12zdotcom-content-incoming/$release_id"
```

Production activation from an administrator session:

```bash
sudo systemctl start "j12zdotcom-content-activate@${release_id}.service"
sudo systemctl status "j12zdotcom-content-activate@${release_id}.service"
```

The least-privilege deployment identity uses validating wrappers instead of unrestricted `systemctl` access:

```bash
sudo /run/current-system/sw/bin/j12z-content-activate "$release_id"
sudo /run/current-system/sw/bin/j12z-content-activation-status "$release_id"
```

The wrappers accept exactly one lowercase 64-character release ID before invoking the bounded template unit.

The unit:

1. validates the incoming artifact;
2. locks against concurrent activation/rollback;
3. rejects duplicate or out-of-order history;
4. stages and revalidates an immutable installed copy;
5. publishes required hashed assets;
6. atomically updates `previous`, then `current` and state;
7. runs local smoke tests through Nginx;
8. purges only changed/new/removed Cloudflare URLs, in batches of at most 100;
9. runs public smoke tests;
10. retains the active, previous and at least one additional recent release;
11. removes the consumed incoming upload.

Any failure after the pointer swap restores the old pointers and state. If a purge had begun, the controller attempts the same targeted purge after restoring the old origin.

## Status

```bash
sudo j12z-content-release status \
  --root /var/lib/j12zdotcom-content-releases

readlink /var/lib/j12zdotcom-content-releases/current
readlink /var/lib/j12zdotcom-content-releases/previous
sudo tail -n 20 /var/lib/j12zdotcom-content-releases/state/activation.jsonl
```

The status and JSONL audit log record release ID, source commit, renderer commit, previous release, result and affected purge URLs. Secret values are never logged.

## Rollback

```bash
sudo systemctl start j12zdotcom-content-rollback.service
sudo systemctl status j12zdotcom-content-rollback.service
```

Rollback validates both installed releases, atomically swaps `current` and `previous`, runs the same local/public checks and purges the exact affected URL set. A failed rollback restores the pre-operation pointers.

## Cloudflare credential

The activation units require two dedicated SOPS keys in `hosts/mimosa/secrets/mimosa.yaml`:

```yaml
j12zdotcom-content-cloudflare-token: <Cloudflare API token>
j12zdotcom-content-cloudflare-zone-id: <32-character zone ID>
```

The API token must be restricted to the `jeremiealcaraz.com` zone with only the **Cache Purge** permission. The existing Cloudflare Tunnel token is intentionally not reused.

Cloudflare's official API endpoint is:

```text
POST /client/v4/zones/{zone_id}/purge_cache
{"files":["https://jeremiealcaraz.com/blog/example/"]}
```

Single-file purge supports at most 100 URLs per request on non-Enterprise plans; the controller batches accordingly. It never calls `purge_everything`.

The Surrealist endpoint uses a different credential with DNS Edit permission. Because the same zone-level token is also required by Camellia, its canonical encrypted source is `cloudflare/jeremiealcaraz_dns_api_token` in `secrets/common.yaml`. Mimosa materializes it as a root-only SOPS secret; ACME and DNS reconciliation consume its file path and never embed the value in Nix or the SPA. Do not duplicate it in `hosts/mimosa/secrets/mimosa.yaml`.

## Monthly rose ticket refresh

`j12zdotcom-monthly-rose-tickets.timer` calls the idempotent Core endpoint once a day at 06:05 Europe/Paris, with up to 10 minutes of randomized delay. A daily safety trigger is intentional: the first successful run refreshes wallets for the current month, while later runs return `status=already-current`. This automatically recovers from a transient outage without waiting for the following month.

The service authenticates with `CRON_SECRET` when configured and otherwise reuses the existing internal `CORE_REMINDER_TRIGGER_SECRET`. The endpoint fails closed when neither secret exists. Secret values are never written to the journal. Nginx returns `404` for the public `/api/cron/tickets/monthly` path; only the local service calls Core directly on `127.0.0.1:3000`.

Read-only checks:

```bash
systemctl list-timers j12zdotcom-monthly-rose-tickets.timer --all --no-pager
systemctl status j12zdotcom-monthly-rose-tickets.timer --no-pager
journalctl -u j12zdotcom-monthly-rose-tickets.service -n 50 --no-pager
```

A failed request makes the oneshot fail and retry every 15 minutes, up to eight attempts per day. Mimosa's Promtail collector forwards the error journal entry for operational visibility. `Persistent=true` also catches up a missed timer after downtime.

Manual recovery uses the declared service rather than calling SurrealDB directly:

```bash
sudo systemctl start j12zdotcom-monthly-rose-tickets.service
sudo systemctl status j12zdotcom-monthly-rose-tickets.service --no-pager
```

After a recovery, verify the API log reports the expected month and wallet count. Re-running the service in the same month must report `status=already-current` and `updated=0`.

## Tests

Local controller tests:

```bash
python3 hosts/mimosa/services/j12zdotcom/content-release-control.test.py -v
```

Nix evaluation/build must run before deployment, with the actual Linux closure built on Magnolia:

```bash
nix eval --raw .#nixosConfigurations.mimosa.config.system.build.toplevel.drvPath
# On Magnolia:
nix build .#nixosConfigurations.mimosa.config.system.build.toplevel
```

The first NixOS switch installs Nginx and the controller. Later content activations do not require a NixOS switch and do not restart Astro, Core or SurrealDB.
