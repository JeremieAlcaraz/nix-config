# Dashboard on Freesia

Freesia owns the Homarr-style operational dashboard restored from former `poppy` into Daisy CT125.

## Runtime

- Proxmox node: `daisy`
- CTID: `125`
- CT hostname: `freesia`
- LAN IP observed: `192.0.2.10`
- Tailscale IP observed: `192.0.2.20`
- Tailscale DNS observed: `host.tailnet.example`
- Public service: `svc:dashboard` / `https://host.tailnet.example/`
- Runtime: rootful Podman inside the CT; kept as an explicit Homarr containerized exception after #509
- Image: `host.tailnet.example/jeremiealcaraz/dashboard:homarr-2.12.0-issue-1-r2@sha256:fc9532a5be85c30cbaf31785f021be234b230493e50fd93b65de24cbd0affb27` (fork based on Homarr 2.12.0)
- Rollback image: `host.tailnet.example/jeremiealcaraz/dashboard:v0.1.9@sha256:74af7305a02662f43c6c6aa595d57e5cf39d9e3d8b5dffda34cc84e584eb67ef` — **only with the pre-upgrade data restored** (see below)
- Local app port: `7575`

The CT uses the flower hostname `freesia`; the application name remains only the Tailscale service name `svc:dashboard`.

## Native runtime decision

#509 evaluated Homarr native feasibility and kept Dashboard containerized on purpose.

Rationale:

- The current official Homarr installation documentation recommends Docker/Docker Compose as the supported installation path.
- The published release tarballs are useful build artifacts, but running them directly requires reconstructing the container entrypoint: Node 24, nginx, Redis, SQLite migrations, `/appdata` layout, generated `AUTH_SECRET`, and nginx templating.
- That would replace one well-known upstream container contract with a locally maintained, reverse-engineered runtime contract.
- The service is isolated in the dedicated flower CT `freesia`; no other Daisy app shares this container runtime.

Decision: keep Homarr as a pinned containerized exception for now. Revisit only if Homarr documents a first-class Linux/native install path or if the dashboard is replaced by a simpler native app.

#525 upgraded the accepted exception from the restored custom image to upstream Homarr `v1.70.0`, pinned by the linux/amd64 manifest digest. The side-by-side preflight ran the new image against a copy of `/opt/daisy-apps/dashboard/appdata` before the production restart.

## Mise à jour Homarr 2.12.0 (dashboard#1, 2026-11-07)

Le fork `jeremiealcaraz/dashboard` est passé de la base 1.70.0 (`v0.1.9`) à Homarr 2.12.0 en conservant les descriptions Cmd+K, le `Containerfile`, la publication Gitea et les adaptations de routage/nginx. L'assistant IA reste désactivé par défaut.

Répétition avant bascule, sur copies indépendantes et réseau Podman interne (`NO_EXTERNAL_CONNECTION=true`) :

- restauration de `v0.1.9` sur une copie pré-migration : santé 200, SQLite intègre ;
- migration 2.12.0 : intégrité OK, apps/intégration/médias/utilisateur identiques, positions desktop conservées ;
- un défaut upstream omettait les sections legacy `dynamic` du layout mobile généré ; corrigé dans le fork (image r2) avec tests de régression.

Bascule : sauvegarde cohérente service arrêté dans `/opt/daisy-apps/dashboard-upgrade-issue-1/cutover-backup-20261107T100259Z/` (`appdata`, `runtime.env` en 600, `release.conf`), puis `release.conf` épinglé sur l'image r2. Vérification post-bascule avec `verify-upgrade-copy.py` (même dossier) : OK. La sauvegarde initiale de l'essai reste dans `.../dashboard-upgrade-issue-1/backup/`.

### Retour arrière

Une image v1 ne doit jamais ouvrir une base déjà migrée en v2.

```bash
ssh root@freesia
systemctl stop dashboard.service
B=/opt/daisy-apps/dashboard-upgrade-issue-1/cutover-backup-20261107T100259Z
mv /opt/daisy-apps/dashboard/appdata /opt/daisy-apps/dashboard/appdata-v2-failed-$(date -u +%Y%m%dT%H%M%SZ)
cp -a "$B/appdata" /opt/daisy-apps/dashboard/appdata
cp -a "$B/release.conf" /opt/daisy-apps/dashboard/release.conf
systemctl start dashboard.service
```

Puis vérifier santé, HTTPS et le board authentifié. Les modifications faites après la bascule ne figurent pas dans la sauvegarde.

## Data

- Persistent path in CT: `/opt/daisy-apps/dashboard/appdata`
- Container mount: `/appdata`
- Restic repo: `rclone:gdrive_capsule:dashboard`
- Restored snapshot: `229491a2`
- Restored snapshot date: `2026-07-05T01:21:54Z`
- Pre-upgrade backup snapshot before #525: `c225aebb` from `2026-07-13T09:35:31Z`
- Former source path: `/root/apps/dashboard/appdata`

Secrets and app runtime variables live only on the CT in `/opt/daisy-apps/dashboard/.env` and are not committed. The non-secret image reference lives in `/opt/daisy-apps/dashboard/release.conf`; keep `DASHBOARD_IMAGE` out of `.env` so systemd and process-compose have a single source of truth.

## Backups

Dashboard is backed up automatically from the `freesia` CT using a Daisy-managed restic timer:

- Service: `dashboard-restic-backup.service`
- Timer: `dashboard-restic-backup.timer`
- Schedule: daily around `03:20 UTC` with `RandomizedDelaySec=5m`
- Source: `/opt/daisy-apps/dashboard/appdata`
- Repo: `rclone:gdrive_capsule:dashboard`
- Snapshot host: `freesia`
- Tags: `dashboard`, `daisy`
- Retention: `--keep-daily 7 --prune`

Status check:

```bash
just daisy-app-restic-status dashboard freesia
```

Manual run:

```bash
ssh root@freesia 'systemctl start dashboard-restic-backup.service'
```

## Tailscale cutover

Applied on 2026-07-10:

- canonical service: `svc:dashboard -> root@freesia:7575`;
- public URL: `https://host.tailnet.example/`;
- former `poppy:3012` target replaced in `ops/tailscale/services.json`.

## Contrôles de disponibilité des applications

Les points de statut Homarr sont calculés depuis Freesia (`192.0.2.20`), dont l’identité Tailscale est taguée. Un accès autorisé à `autogroup:members` pour le navigateur de Jérémie ne suffit donc pas à autoriser les contrôles du dashboard.

`ops/tailscale/services.json` déclare explicitement Freesia dans `accessSources` pour `mimihome`, `mimijob` et `mimiremind`. Conserver cette source lors des mises à jour ; si Freesia change d’identité Tailscale, mettre à jour ces trois déclarations avant de synchroniser la policy via le golden path. Les contrôles sont relancés chaque minute.

Pour Surrealist, garder `https://surrealist.jeremiealcaraz.com/` : son certificat
exige ce nom. Depuis le 27 octobre 2026, le DNS public est un A vers le TailVIP
`192.0.2.20`. Le CNAME précédent vers MagicDNS provoquait `ENOTFOUND` depuis
Homarr malgré un backend accessible. La correction est déclarée dans
`hosts/mimosa/services/j12zdotcom/surrealist-web.nix`. Aucun contournement TLS ni
entrée statique dans le conteneur Homarr n'est nécessaire.

Les liens applicatifs sont :

- `https://host.tailnet.example/`
- `https://host.tailnet.example/`
- `https://host.tailnet.example/dashboard` (la racine `/` renvoie `404`).

## Checks

From the repo:

```bash
just daisy-app-check dashboard freesia
```

Inside or via SSH to the CT:

```bash
systemctl is-active dashboard.service
curl -s -o /dev/null -w 'health=%{http_code}\n' http://127.0.0.1:7575/api/health/live
curl -s -o /dev/null -w 'local=%{http_code}\n' http://127.0.0.1:7575/
curl -s -L http://127.0.0.1:7575/ | grep -i 'Log in to your account\|Login'
podman inspect dashboard --format '{{range .Config.Env}}{{println .}}{{end}}' | grep '^DASHBOARD_IMAGE=' && echo 'unexpected stale image env'
tailscale status --self
```

External smoke test:

```bash
curl -s -o /dev/null -w 'http=%{http_code} verify=%{ssl_verify_result}\n' https://host.tailnet.example/
```

Expected result: HTTP `200` or redirect (`30x`), TLS `verify=0`.

Authenticated board smoke is intentionally not automated in this repo because Dashboard credentials are secret and may require a browser/session workflow. When credentials are available through the established secret workflow, manually verify that logging in renders the home board after image upgrades.
