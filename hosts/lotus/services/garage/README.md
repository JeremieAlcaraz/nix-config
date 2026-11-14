# Garage on Daisy

Garage is the S3-compatible object store restored from former `poppy` and hosted in a dedicated lightweight LXC CT on `daisy`.

The canonical role of every S3, tailnet website, and public asset hostname is defined in `docs/reference/garage-endpoint-policy.md`. Update that policy before introducing another Garage endpoint or alias.

## Runtime

- Proxmox node: `daisy`
- CTID: `120`
- CT hostname: `lotus`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Runtime: rootful Podman inside the CT; accepted containerized exception documented in `docs/reference/containerized-runtime-exceptions.md`
- Image: `docker.io/dxflrs/garage:v2.2.0`
- Persistent path: `/opt/daisy-apps/garage/data`
- Config path: `/opt/daisy-apps/garage/garage-prod.toml`

## Ports inside CT

| Port | Purpose |
| ---: | --- |
| 3900 | S3 API |
| 3901 | Garage RPC |
| 3902 | S3 web endpoint |
| 3903 | Admin API |
| 3904 | K2V API |

## Runtime decision

Garage remains containerized for now because it is foundational S3/object-storage infrastructure for Daisy apps, tailnet website endpoints, and the upstream of the J12Z public asset origin. Its restore is healthy and isolated in the dedicated flower CT `lotus`; native migration should be a dedicated storage task with explicit S3 API, website endpoint, bucket compatibility, backup, and rollback validation.

## Restore source

- Restic repo: `rclone:gdrive_capsule:garage`
- Latest restored snapshot during migration: `e8af85ac` from 2026-07-06
- Source path in backup: `/root/apps/garage/data`

## Commands

Plan the package/service bootstrap, then apply only with approval:

```bash
just daisy-garage-bootstrap
just daisy-garage-bootstrap apply
```

Plan secret rendering without decrypting, then apply only with approval:

```bash
just daisy-garage-render-secrets
just daisy-garage-render-secrets apply
```

Restore from restic, dry-run by default:

```bash
just daisy-garage-restore
just daisy-garage-restore apply
```

Ensure the dedicated Pocket TTS model backup bucket and key:

```bash
just daisy-garage-ensure-tts-models
```

Check live service:

```bash
just daisy-garage-check
```

## Isolated Inspiration development bucket

Inspiration's live-like local workflow uses a dedicated `inspiration-dev` bucket and the `inspiration-dev-app` key. The key receives read/write access only to that bucket; it is never granted access to the production `inspiration` bucket.

Review the repository-only plan:

```bash
just garage-inspiration-dev
```

After explicit runtime approval, create or converge the remote bucket/key and write credentials to a local `0600` runtime file:

```bash
just garage-inspiration-dev apply
```

Read-only checks and credential refresh are available separately:

```bash
just garage-inspiration-dev check
just garage-inspiration-dev credentials
```

By default the credential file is stored outside Git under `~/.local/state/inspiration/dev-live/s3.env`. The helper never prints the secret. Production data is seeded through Inspiration's read-only HTTP API, not through production S3 credentials.

Rollback is explicit and only valid after the development bucket has been emptied:

```bash
ssh root@lotus 'podman exec garage /garage bucket deny --read --write inspiration-dev --key inspiration-dev-app'
ssh root@lotus 'podman exec garage /garage key delete --yes inspiration-dev-app'
ssh root@lotus 'podman exec garage /garage bucket delete --yes inspiration-dev'
rm -f ~/.local/state/inspiration/dev-live/s3.env
```

Imagia uses the same fail-closed helper for a production-shaped development bucket:

```bash
./hosts/lotus/services/garage/ensure-imagia-dev.sh dry-run
./hosts/lotus/services/garage/ensure-imagia-dev.sh apply
./hosts/lotus/services/garage/ensure-imagia-dev.sh check
./hosts/lotus/services/garage/ensure-imagia-dev.sh credentials
```

It creates `imagia-dev` and `imagia-dev-app`, grants that key read/write access only to `imagia-dev`, and writes credentials to `~/.local/state/imagia/dev-live/s3.env`. Production bucket `imagia` is never granted to the development key.

Brand uses the same fail-closed helper through a dedicated wrapper:

```bash
./hosts/lotus/services/garage/ensure-brand-dev.sh dry-run
./hosts/lotus/services/garage/ensure-brand-dev.sh apply
./hosts/lotus/services/garage/ensure-brand-dev.sh check
./hosts/lotus/services/garage/ensure-brand-dev.sh credentials
```

It creates `brand-dev` and `brand-dev-app`, grants that key read/write access only to `brand-dev`, and writes credentials to `~/.local/state/brand/dev-live/s3.env`. Production `brand` access is explicitly tested from the Brand repository before the workflow is considered healthy.

Brand rollback, after emptying the development bucket:

```bash
ssh root@lotus 'podman exec garage /garage bucket deny --read --write brand-dev --key brand-dev-app'
ssh root@lotus 'podman exec garage /garage key delete --yes brand-dev-app'
ssh root@lotus 'podman exec garage /garage bucket delete --yes brand-dev'
rm -f ~/.local/state/brand/dev-live/s3.env
```

## MimiFit PocketBase media LAB bucket

MimiFit #167 uses an isolated PocketBase-owned file bucket for synthetic and explicitly approved rehearsal traffic:

```bash
just garage-mimifit-pocketbase-lab              # repository-only plan
just garage-mimifit-pocketbase-lab apply        # create/converge bucket + scoped key
just garage-mimifit-pocketbase-lab check
just garage-mimifit-pocketbase-lab credentials
```

The helper creates `mimifit-pocketbase-files-lab` and `mimifit-pocketbase-files-lab-app`. The key has read/write access only to this LAB bucket. Credentials are written mode `0600` to `~/.local/state/mimifit-pocketbase/dev-live/s3.env` and never printed. PocketBase owns object names and lifecycle; the older `mimifit-media` vault is only a possible migration source.

The LAB gate empties all objects after verification but retains the isolated bucket/key for deterministic reruns. Garage data is covered by `garage-restic-backup.timer`; official PocketBase backups do not contain S3-hosted uploaded files.

## MimiFit PocketBase production media bucket

Issue MimiFit #168 owns the separately approved production workflow:

```bash
just garage-mimifit-pocketbase-prod
just garage-mimifit-pocketbase-prod apply MIMIFIT-POCKETBASE-PROD
just garage-mimifit-pocketbase-prod check
just garage-mimifit-pocketbase-prod credentials MIMIFIT-POCKETBASE-PROD
```

The workflow creates `mimifit-pocketbase-files-prod` and the scoped key
`mimifit-pocketbase-files-prod-app` on `lotus`. It fails closed if that key is
granted on any other bucket. Credentials are rendered only to
`~/.local/state/mimifit-pocketbase/prod-live/s3.env` with mode `0600` and are
then transferred into Anemone's SOPS-backed workload secret workflow.

The production bucket must remain empty until synthetic PocketBase certification
passes. Personal catalogue media is imported only during the separately approved
#164 canonical cutover. Never reuse `mimifit-pocketbase-files-lab` or
`mimifit-media` for PocketBase production-owned files.

## Social Media Factory assets

Social Media Factory owns the private `social-media-factory-assets` bucket and uses the dedicated `social-media-factory-app` key. The key has read/write access to its own bucket, read-only access to `brand`, no owner or bucket-creation permission, and no grant on any third bucket. The application server is the only S3 client; browsers receive same-origin proxied content and never receive these credentials.

Repository-only planning is the default and performs no SSH connection:

```bash
just garage-social-media-factory
```

After reviewing that plan, runtime convergence and local credential rendering require the exact approval token:

```bash
just garage-social-media-factory apply SMF-GARAGE-APPLY
```

The command creates or converges the bucket and key, explicitly removes write/owner permission from the Brand grant, grants the existing thumbnail worker read/write access to the owned bucket, adds the bucket to the worker's reconciled list, restarts the worker, and writes the application credentials to `~/.local/state/social-media-factory/garage/s3.env` with mode `0600`. It fails before mutation when an existing application key has any undeclared bucket grant.

Read-only checks and separately approved credential refresh are available as:

```bash
just garage-social-media-factory check
just garage-social-media-factory credentials SMF-GARAGE-CREDENTIALS
```

Synthetic certification is a distinct mutation gate because it uploads and removes a unique object in the owned bucket:

```bash
just garage-social-media-factory certify SMF-GARAGE-CERTIFY
```

Certification checks an upload/download SHA-256 round trip, owned-bucket listing, an existing Brand read, denied Brand write, denied access to `inspiration`, creation of `_thumbs/<source-key>.webp`, and explicit cleanup of the owned synthetic original and thumbnail. It never deletes from Brand. A Brand write unexpectedly succeeding is treated as a critical incident and stops certification.

Garage Restic backs up the complete `/opt/daisy-apps/garage/data` tree, so the bucket is included without a bucket-specific backup job. During restore, restore Garage metadata and object data first, confirm both declared grants, then render the application credentials and restart thumbnail reconciliation. See `backup/README.md`.

Rollback is destructive and is never automatic. First stop application writes and confirm the bucket is empty. Never delete the bucket while it contains objects and never modify or delete the `brand` bucket.

Read-only empty-bucket gate using the local application credentials:

```bash
set -a
source ~/.local/state/social-media-factory/garage/s3.env
set +a
aws --endpoint-url "$GARAGE_S3_ENDPOINT" --region garage s3api list-objects-v2 \
  --bucket "$GARAGE_UPLOAD_BUCKET" --max-keys 1 --query 'KeyCount'
# Continue only when the result is exactly 0.
```

After a separate approval for these exact destructive commands:

```bash
ssh root@lotus bash -s <<'REMOTE'
set -euo pipefail
garage=(podman exec -e RUST_LOG=error garage /garage)
source /opt/daisy-apps/garage/thumbnail-worker.env
worker_key_id="$S3_ACCESS_KEY_ID"
"${garage[@]}" bucket deny --read --write --owner social-media-factory-assets --key social-media-factory-app
"${garage[@]}" bucket deny --read --write --owner brand --key social-media-factory-app
"${garage[@]}" bucket deny --read --write --owner social-media-factory-assets --key "$worker_key_id"
"${garage[@]}" key delete --yes social-media-factory-app
"${garage[@]}" bucket delete --yes social-media-factory-assets
REMOTE
rm -f ~/.local/state/social-media-factory/garage/s3.env
```

Finally revert the repository declaration from `GARAGE_THUMBNAIL_BUCKETS`; then, with separate runtime approval, run `just daisy-garage-render-secrets apply` and restart `garage-thumbnail-worker.service`. The order prevents the worker from retaining a grant or scanning a deleted bucket.

## Backups

The `tts-models` bucket stores private Pocket TTS model artifacts mirrored by the `tts` project under the same `kyutai/...` object layout as its local `models/` tree. It is private and should only be accessed through the dedicated `tts-models-app` key.

Garage is backed up automatically from the `lotus` CT using a Daisy-managed restic timer:

- Service: `garage-restic-backup.service`
- Timer: `garage-restic-backup.timer`
- Schedule: daily around `01:20 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/garage/data`
- Repo: `rclone:gdrive_capsule:garage`
- Snapshot host: `lotus`
- Tags: `garage`, `daisy`
- Retention: `--keep-daily 7 --prune`

Status check:

```bash
just daisy-app-restic-status garage lotus
```

Bounded manual run (follows an existing invocation and never kills it on timeout):

```bash
./hosts/daisy/scripts/app-restic-run.sh garage lotus 1800
```

## Current status

Garage is restored and running inside CT `120` on `daisy`.

Validated:

- `garage.service` active in CT;
- S3 API on `127.0.0.1:3900` returns HTTP 403 for unauthenticated root request, which proves reachability;
- Admin API on `127.0.0.1:3903` returns HTTP 400 for unauthenticated root request;
- bucket list contains expected buckets including `memos`, `twenty`, `mimifit-media`, `inspiration`, `imagia`, `brand`, `j12z-assets`, and `tts-models`.

## Thumbnail reconciliation

Lotus runs `garage-thumbnail-worker.service` as a native systemd companion to the Podman-backed Garage service. The worker scans the declared buckets every 300 seconds and creates missing WebP previews using this stable convention:

```text
s3://<bucket>/<source-key> -> s3://<bucket>/_thumbs/<source-key>.webp
```

The worker uses a dedicated Garage key rendered from the encrypted compatibility manifest into `/opt/daisy-apps/garage/thumbnail-worker.env` with mode `0600`. Its Python environment is pinned under `/opt/daisy-apps/garage/thumbnail-worker-venv`; ImageMagick performs the resize to a maximum dimension of 512 pixels.

Useful checks:

```bash
ssh root@lotus 'systemctl status garage-thumbnail-worker.service --no-pager'
ssh root@lotus 'journalctl -u garage-thumbnail-worker.service -n 80 --no-pager'
ssh root@lotus 'systemctl restart garage-thumbnail-worker.service'
```

A newly uploaded image can take up to one reconciliation interval to receive its thumbnail. The original object remains authoritative for copy and download operations.

## Tailscale cutover

Applied on 2026-07-09:

- canonical authenticated S3 API service: `svc:s3 -> root@lotus:3900`;
- tailnet S3 API URL: `https://host.tailnet.example/`;
- `svc:garage` was retired from the declared services because `s3` is the stable functional name and `garage` is only the implementation.

Garage-native website endpoints were cut over from dead `poppy:3902` to Lotus on 2026-07-13:

- `svc:brand-assets -> root@lotus:3902` selects the Garage bucket `brand` through alias `brand-assets`;
- `svc:j12z-assets -> root@lotus:3902` selects the Garage bucket `j12z-assets`.

These are canonical read endpoints inside the tailnet. Tailscale membership provides network authentication, so object reads do not require S3 credentials. Use `svc:s3` instead for authenticated S3 API operations.

The `.ts.net` website endpoints are not public Internet origins: public DNS resolvers do not publish their MagicDNS records. J12Z public exports no longer consume the internal hostname. Their canonical public origin is:

```text
https://assets.jeremiealcaraz.com/<object-key>
```

A dedicated locally managed Cloudflare tunnel terminates on Hawthorn. Hawthorn proxies to `lotus:3902` and preserves `Host: host.tailnet.example`, which keeps Garage's hostname-based bucket selection intact. The former `https://jeremiealcaraz.com/media/<object-key>` compatibility route was removed after j12zcontent #74 and j12zdotcom #1207 migrated to the canonical hostname. See `hosts/hawthorn/README.md` and infra issues #601/#603.

Smoke expectations:

```text
https://host.tailnet.example/ -> HTTP 403 inside the tailnet
https://host.tailnet.example/blog/love-coins/cover.webp -> HTTP 200 inside the tailnet
https://host.tailnet.example/_thumbs/demo-assets/assets/cat-banner.png.webp -> HTTP 200 inside the tailnet
https://assets.jeremiealcaraz.com/blog/love-coins/cover.webp -> HTTP 200 from the public Internet
```

HTTP 403 on the unauthenticated S3 root proves API reachability. Public editorial delivery must be validated separately through the Hawthorn hostname.
