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
- Image: `ghcr.io/homarr-labs/homarr:v1.70.0@sha256:ff8b6a48b8efb81f485a20142fb4952c1a983a85f4664b29403b103dfd2f5608`
- Rollback image: `host.tailnet.example/jeremiealcaraz/dashboard:v0.1.6@sha256:82182bcb5b1de5384a67e227b9427ddd1fa73747ee1ee7ffe69b04a7e0644817`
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
