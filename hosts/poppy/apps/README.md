# Apps deployees sur Poppy

## Architecture

```
poppy (PBS Debian)
├── garage (podman S3 service)     :3900
├── memos (podman-compose)          :5230
├── inspiration (podman-compose)      :3007
├── imagia (podman-compose)         :3008
├── brand (podman-compose)          :3009
├── oss (podman-compose)            :3010
├── content (podman-compose)        :3011
├── documents (podman-compose)       :3013
├── twenty (podman-compose)         :3000
└── mimifit-signed-url-resolver     :8787
```

## Garage S3 (standalone)

- Chemin: `/root/apps/garage`
- Compose: `/root/apps/garage/compose.yml` (service `garage`)
- Config: `/root/apps/garage/garage-prod.toml` (depuis template + SOPS)
- Ports: `3900` (S3 API), `3903` (admin)
- URL publique Tailscale Service: `https://host.tailnet.example` (`svc:s3` -> `poppy:3900`)
- Donnees: `/root/apps/garage/data`
- Systemd: `garage.service` (demarre avant les apps)
- Buckets: `memos` (attachments memos), `inspiration` (assets inspiration), `twenty` (storage Twenty), `mimifit-media` (media MimiFit), `imagia`, `brand`
- Secrets Garage: dans `hosts/poppy/secrets/poppy.yaml` (SOPS, section `apps.garage`)
- Scripts:
  - `garage-bootstrap.sh` (creation buckets + cles, idempotent)
  - `memos-storage-init.sh` (config S3 memos via API + migration DB->S3)
- S3 memos: storage_type = S3 (bucket `memos`), credentials dans la DB memos
- S3 inspiration: bucket `inspiration`, credentials dans env vars
- S3 Twenty: bucket `twenty`, credentials dans `.env` (STORAGE_S3_* vars)
- S3 Brand: bucket `brand`, credentials dans `.env`; les objets sont couverts par le backup Garage global, PocketBase/`.local` par `brand-restic-backup.timer`

## Apps deployees

| App | Url HTTPS | Local port | Storage | Backup timer |
|-----|-----------|------------|---------|--------------|
| memos | https://host.tailnet.example | 5230 | Garage S3 | 05h30 |
| inspiration | https://host.tailnet.example | 3007 | Garage S3 | 02h50 |
| imagia | https://host.tailnet.example | 3008 | Garage S3 | 03h05 |
| brand | https://host.tailnet.example | 3009 | Garage S3 + PocketBase | 03h15 |
| oss | https://host.tailnet.example | 3010 | local PocketBase data | à définir |
| content | https://host.tailnet.example | 3011 | Git-backed j12z-content checkout | à définir |
| documents | https://host.tailnet.example | 3013 | local generated PDF artifacts | à définir |
| twenty | https://host.tailnet.example | 3000 | Garage S3 | 03h00 |
| mimifit-signed-url-resolver | (Tailscale service privé) | 8787 | Garage S3 presign GET/PUT | n/a |

## Runtime

- Toutes les apps tournent via `podman` / `podman-compose`.
- Garage est un service standalone accessible via host port `3900`.
- L'endpoint public canonique pour presigned URLs est `https://host.tailnet.example`.
- Memos, inspiration et Twenty se connectent a Garage via `host.containers.internal:3900` quand un endpoint interne est necessaire.
- Les réseaux Podman externes `memos_default` et `garage_default` sont créés idempotemment par `just poppy-apply` avant le démarrage de `memos.service`.
- Aucun conteneur applicatif ne doit rester sous `nerdctl`.

## Déploiement image immuable

Les apps Poppy qui sont gérées via Gitea Container Registry doivent suivre la recette standard:

- recette opératoire agent: `hosts/poppy/docs/golden-recipe-gitea-registry-app.md`;
- template de migration multi-apps: `hosts/poppy/docs/app-image-migration-template.md`;
- stratégie tag + digest: `hosts/poppy/docs/registry-strategy.md`;
- auto-déploiement sur `release.conf`: `hosts/poppy/docs/auto-deploy-release-conf.md`.

Contrat attendu:
- image pinée en `<registry>/<owner>/<app>:<tag>@sha256:<digest>`;
- `hosts/poppy/apps/<app>/release.conf` contient la référence immutable non secrète;
- `compose.yml` utilise `image:`, pas `build:`;
- rollback = remettre l'ancien digest dans `release.conf`, puis `just poppy-apply` ou merge PR auto-déployée.

### Content service layout

The `content` app is planned under `/root/apps/content` and versioned in `hosts/poppy/apps/content/`.

- Public URL: `https://host.tailnet.example`
- Tailscale service: `svc:content -> poppy:3011`
- Runtime mounts: `/root/apps/content/knowledge -> /data/knowledge:ro`, `/root/apps/content/surreal -> /data/surreal`
- Canonical content checkout: `j12z-content`
- Runtime image handoff: `hosts/poppy/apps/content/release.conf` provides pinned `CONTENT_IMAGE`
- Publish workflow: `content-publish.service` runs `/root/apps/content/scripts/content-pull-publish.sh` to clone/pull `j12z-content` and run `just validate`
- Status: service files are versioned/staged, but live Poppy apply and Tailscale serve wiring remain explicitly scoped future work.


### Documents service layout

The `documents` app is planned under `/root/apps/documents` and versioned in `hosts/poppy/apps/documents/`.

- Public URL: `https://host.tailnet.example`
- Tailscale service: `svc:documents -> poppy:3013`
- Runtime image handoff: `hosts/poppy/apps/documents/release.conf` provides pinned `DOCUMENTS_IMAGE`
- Runtime storage: `/root/apps/documents/generated -> /data/generated` for generated PDFs, covers, and metadata
- App environment: `GENERATED_ARTIFACTS_DIR=/data/generated`
- Port note: `3012` is already used by dashboard, so Documents reserves `3013`.
- Status: runtime files are versioned/staged; live Poppy apply/check wiring and Tailscale serve activation remain scoped to follow-up issues.

## Vérifications minimales

Depuis ce repo:
- `just poppy-check`

Depuis un shell root sur `poppy`:
- `find /root/apps -maxdepth 2 -type d`
- `find /root/apps -maxdepth 4 -type f \( -name 'compose*.yml' -o -name 'docker-compose*.yml' -o -name '*.env' -o -name 'backup*.sh' \)`
- `podman exec garage /garage bucket list` (verifier les buckets)
- `podman exec garage /garage key list` (verifier les cles S3)

## Restoration

Outil de restauration declaratif: `hosts/poppy/justfile` (commande `just restore`).
