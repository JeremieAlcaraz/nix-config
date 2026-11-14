# Runbook - poppy (PBS non-NixOS)

## Contexte

- Hote: `poppy` (Proxmox Backup Server)
- Datastore principal: `capsule` -> `/backup-disk`
- Sync Drive: `rclone sync /backup-disk gdrive_capsule:proxmox`
- Schedule actuel: cron root a `04:00` (quotidien)

## Attention operations

- La commande `rclone sync` est potentiellement destructive cote destination (suppressions).
- Pour un controle sans risque, utiliser d'abord:
  - `hosts/poppy/scripts/verify-drive-target.sh` (read-only)
  - `hosts/poppy/scripts/test-drive-write.sh` (fichier marqueur minimal)

## Verification quotidienne (checklist)

1. Verifier l'etat PBS:
   - `proxmox-backup-manager datastore list`
   - `findmnt -T /backup-disk -o TARGET,SOURCE,FSTYPE,OPTIONS`
2. Verifier le planning:
   - `crontab -l | grep sync-capsule.sh`
3. Verifier logs du dernier run:
   - `tail -n 80 /var/log/rclone-sync.log`
   - verifier qu'il n'y a pas de boucle `0 B / 0 B` pendant des heures.
4. Verifier qu'il n'y a pas de sync Drive bloque ou en overlap:
   - `ps -eo pid,etimes,cmd | grep -E '[r]clone sync /backup-disk gdrive_capsule:proxmox'`
   - attendu: aucun process, ou un seul process recent pendant une fenetre de sync legitime.
5. Verifier la cible Drive attendue:
   - `./hosts/poppy/scripts/verify-drive-target.sh`
6. Verifier le monitoring node exporter:
   - `systemctl is-active prometheus-node-exporter`
   - `curl -fsS http://127.0.0.1:9100/metrics | head`

## Validation finale rebuild-ready

Cette recette sert de Definition of Done apres un rebuild, un `just poppy-apply`, ou une restauration importante. Les etapes de verification sont read-only; l'etape de convergence `just poppy-apply` est explicitement mutative.

### 1. Convergence depuis le depot

Depuis Marigold:

```bash
cd ~/infra
git pull --ff-only
just poppy-dry-run
# Etape mutative: applique la source de verite repo sur poppy.
just poppy-apply
./scripts/poppy/check.sh
```

Criteres OK:
- `just poppy-dry-run` termine sans erreur;
- `just poppy-apply` termine sans erreur;
- `./scripts/poppy/check.sh` termine par `[INFO] check completed` et ne signale aucun drift bloquant.

### 2. PBS et sync Drive

```bash
ssh poppy 'proxmox-backup-manager datastore list'
ssh poppy 'findmnt -T /backup-disk -o TARGET,SOURCE,FSTYPE,OPTIONS'
ssh poppy 'crontab -l | grep /root/sync-capsule.sh'
ssh poppy 'tail -n 80 /var/log/rclone-sync.log'
./hosts/poppy/scripts/verify-drive-target.sh
```

Criteres OK:
- datastore `capsule` visible;
- `/backup-disk` resolu par `findmnt`;
- cron quotidien `sync-capsule.sh` present;
- cible Drive `gdrive_capsule:proxmox` validee par le script read-only.

### 3. Monitoring

```bash
ssh poppy 'systemctl is-active prometheus-node-exporter'
ssh poppy 'curl -fsS http://127.0.0.1:9100/metrics | head'
ssh myosotis 'curl -fsS http://127.0.0.1:8428/api/v1/targets | jq -c '\'' .data.activeTargets[] | select(.labels.instance=="poppy:9100") | {health,lastError}'\'''
ssh myosotis 'curl -fsS "http://127.0.0.1:8428/api/v1/query?query=up{instance=\"poppy:9100\",job=\"node\"}" | jq -c .data.result'
```

Criteres OK:
- exporter actif;
- endpoint local repond;
- target VictoriaMetrics `poppy:9100` en `up`.

### 4. Services applicatifs et Tailscale

```bash
ssh poppy 'systemctl is-active garage.service memos.service inspiration.service imagia.service brand.service oss.service twenty.service mimifit-signed-url-resolver.service'
ssh poppy 'tailscale serve status --json | jq -r '\'' .Services | keys[]'\'''
for svc in memos twenty inspiration imagia; do
  curl -m 12 -fsS -I "https://${svc}host.tailnet.example/" | head -1
done
curl -m 12 -fsS https://host.tailnet.example/health
curl -m 12 -sS -I https://host.tailnet.example/ | head -5
```

Criteres OK:
- units actives;
- services Tailscale presents (`svc:memos`, `svc:twenty`, `svc:inspiration`, `svc:imagia`, `svc:mimifit-resolver`, `svc:s3`);
- URLs applicatives en HTTP 200/30x;
- health MimiFit resolver retourne `{"ok":true}`;
- `https://host.tailnet.example/` retourne HTTP 403 Garage attendu sans credentials.

### 5. Backups Restic et restore readiness

```bash
ssh poppy 'systemctl list-timers "*restic*" --no-pager'
just poppy-restic-status
ssh poppy 'ls -l /root/apps/restic/restic-restore-stack.sh /root/apps/restic/restic-smoke-restore-all.sh'
```

Criteres OK:
- timers Restic actifs pour les repos canoniques;
- `poppy-restic-status` liste des snapshots recents;
- scripts restore stack-aware presents.

Le test `restic-smoke-restore-all.sh` est plus lourd: le lancer seulement en fenetre de maintenance ou lors d'un exercice explicite.

### 6. Reinstall/cold-start documente

Verifier que les documents suivants restent coherents:

```bash
rg -n "Mode rebuild-ready|Validation finale rebuild-ready|poppy-dry-run|poppy-apply|poppy-check" hosts/poppy/README.md hosts/poppy/runbook.md
```

Criteres OK:
- README contient la procedure cold-start;
- ce runbook contient la recette de validation finale;
- l'index pointe vers les deux.

## Bruit systemd/ZFS

Poppy n'utilise actuellement pas ZFS pour PBS : le datastore `capsule` pointe vers `/backup-disk`, monté sur le filesystem root `ext4`.

Le flux `just poppy-apply` vérifie donc l'absence de pools ZFS et, si aucun pool n'existe, désactive les unités ZFS inutiles qui tiraient `systemd-udev-settle.service` en failed au boot. Le service `zfs-import-cache.service` est aussi masqué pour éviter que le bruit revienne.

Validation :

```bash
ssh poppy 'zpool status || true'
ssh poppy 'zfs list || true'
ssh poppy 'df -hT / /backup-disk'
ssh poppy 'systemctl --failed --no-pager'
```

Si un pool ZFS est ajouté un jour sur Poppy, il faudra d'abord retirer ce nettoyage du flux déclaratif puis démasquer/réactiver les unités ZFS nécessaires.

## Monitoring Node Exporter (poppy)

Etat cible:
- service systemd: `prometheus-node-exporter` actif et enabled,
- endpoint local: `http://127.0.0.1:9100/metrics` repond,
- scrape distant: `myosotis` voit `http://poppy:9100/metrics` en `health: up`.

Installation (declarative via repo):
- `just poppy-apply` (convergence idempotente: installe/active `prometheus-node-exporter` si absent)

Installation manuelle (fallback):
- `apt-get update && apt-get install -y prometheus-node-exporter`

Validation depuis myosotis:
- `curl -fsS http://127.0.0.1:8428/api/v1/targets | jq -c '.data.activeTargets[] | select(.labels.instance=="poppy:9100") | {health,lastError}'`
- `curl -fsS 'http://127.0.0.1:8428/api/v1/query?query=up{instance="poppy:9100",job="node"}' | jq -c .data.result`

## Garage S3 — memos storage backend

Garage S3 tourne en service standalone (`garage.service`).
L'endpoint public canonique est `https://host.tailnet.example` via Tailscale Service `svc:s3` (`poppy:3900`).
Memos utilise Garage comme storage backend pour les attachments (bucket `memos`).
Les credentials S3 sont stockes dans la DB memos, pas dans les env vars.

### Configuration S3 memos (API declarative)

Le storage S3 est configure via l'API Connect-RPC (et non env vars) :

```bash
# 1. Sign-in (necessite le mot de passe admin memos)
TOKEN=$(curl -s -X POST \
  -H "Content-Type: application/json" \
  -d '{"passwordCredentials":{"username":"jeremie","password":"<PASS>"}}' \
  http://localhost:5230/memos.api.v1.AuthService/SignIn \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['accessToken'])")

# 2. Configurer S3 (voir hosts/poppy/scripts/memos-storage-init.sh)
bash /root/apps/garage/memos-storage-init.sh --password "<PASS>"
```

Le script `memos-storage-init.sh` est deploye par `just poppy-apply`.
Il est idempotent (verification du storage type avant action) et utilise par defaut `https://host.tailnet.example`.

Rollback Tailscale cible si besoin: `ssh poppy 'tailscale serve --service=svc:s3 --https=443 off'`.
Ne pas utiliser `tailscale serve clear svc:s3`: cette commande peut supprimer toute la configuration serve de l'hote.

### Backup S3 memos (historique)

Ce flux legacy (`memos-s3-backup.timer`) est désormais désactivé en mode restic-only.
Les objets S3 doivent être restaurés via le flux stack-aware (garage-first).

### Status Garage

```bash
podman exec garage /garage bucket list
podman exec garage /garage key list
```

## Scripts backup versionnes (source de verite)

Scripts versionnes dans ce depot (et deployes via `just poppy-apply`):
- `hosts/poppy/scripts/sync-capsule.sh` documente le contenu attendu de `/root/sync-capsule.sh`; en pratique, le script runtime est genere par `scripts/poppy/apply-from-magnolia.sh` a partir des secrets non sensibles `sync.*`, puis installe par `hosts/poppy/bootstrap/apply-remote.sh`.
- `hosts/poppy/scripts/memos-backup.sh` -> `/root/apps/memos/scripts/backup.sh`
- `hosts/poppy/scripts/memos-upload-backups.sh` -> `/root/apps/memos/scripts/upload-backups.sh`
- `hosts/poppy/scripts/memos-backup-s3.sh` -> `/root/apps/memos/scripts/backup-s3.sh`
- `hosts/poppy/systemd/memos-backup.service` -> `/etc/systemd/system/memos-backup.service`
- `hosts/poppy/systemd/memos-backup.timer` -> `/etc/systemd/system/memos-backup.timer`
- `hosts/poppy/scripts/garage-bootstrap.sh` -> `/root/apps/garage/garage-bootstrap.sh`
- `hosts/poppy/scripts/memos-storage-init.sh` -> `/root/apps/garage/memos-storage-init.sh` (S3 config API)
- `hosts/poppy/scripts/memos-storage-migrate.sh` -> `/root/apps/memos/scripts/migrate-to-s3.sh` (migration DB->S3)

## Verification de cible Drive (read-only)

Script: `hosts/poppy/scripts/verify-drive-target.sh`

Ce script:
- verifie la presence de la remote `gdrive_capsule`,
- controle `root_folder_id`,
- liste les dossiers au niveau racine cible,
- verifie l'existence du dossier `proxmox/`.

## Test d'ecriture minimal

Script: `hosts/poppy/scripts/test-drive-write.sh`

Ce script:
- ecrit un unique fichier marqueur horodate dans `gdrive_capsule:proxmox/`,
- reliste le fichier pour confirmer la presence.

Variables utiles:
- `RCLONE_REMOTE` (defaut `gdrive_capsule`)
- `RCLONE_SUBPATH` (defaut `proxmox`)
- `TEST_PREFIX` (defaut `_codex-drive-target-test`)

## Incident: la sync part au mauvais endroit

1. Verifier le `root_folder_id` dans `rclone.conf`.
2. Verifier la destination dans `sync-capsule.sh`:
   - attendu: `gdrive_capsule:proxmox`
3. Executer `verify-drive-target.sh`.
4. Faire un test marqueur avec `test-drive-write.sh`.
5. Ne pas relancer un `rclone sync` complet tant que la cible n'est pas validee.

## Incident: token OAuth expire

Symptomes:
- erreurs 401/403 dans `rclone-sync.log`,
- demande de re-auth lors d'une commande `rclone config`.

Actions:
1. re-authentifier la remote selon la procedure interne,
2. verifier de nouveau avec `verify-drive-target.sh`,
3. tester avec `test-drive-write.sh`.

## Incident: sync Drive bloquee ou Restic `garage` en timeout

Symptomes:
- alerte Grafana `Restic snapshots scrape failed` pour `repo=garage`;
- `restic snapshots --repo rclone:gdrive_capsule:garage --json` echoue avec `context deadline exceeded`;
- `garage-restic-backup.service` en echec sur ouverture du repo Restic;
- `/var/log/rclone-sync.log` grossit fortement et boucle sur `0 B / 0 B`;
- plusieurs `rclone sync /backup-disk gdrive_capsule:proxmox` existent en meme temps, ou un process depasse la duree attendue.

Diagnostic read-only:

```bash
ssh poppy 'ps -eo pid,ppid,stat,etimes,lstart,cmd | grep -E "[r]clone sync /backup-disk gdrive_capsule:proxmox" || true'
ssh poppy 'tail -n 80 /var/log/rclone-sync.log'
ssh poppy 'grep -E "restic_snapshots_(scrape_success|count)" /var/lib/prometheus/node-exporter/restic_snapshots.prom || true'
ssh poppy 'RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "\047" | cut -d= -f2-)"; export RESTIC_PASSWORD; timeout 240 restic snapshots --repo rclone:gdrive_capsule:garage --json >/tmp/garage-snapshots-test.json'
```

Remediation:
1. confirmer qu'il s'agit bien de vieux `rclone sync` PBS -> Drive bloques;
2. arreter les vieux processus `rclone`/parents `/root/sync-capsule.sh` bloques;
3. verifier qu'il ne reste plus d'overlap;
4. relancer le test Restic `garage`;
5. relancer `restic-snapshots-metrics.service`;
6. verifier que `restic_snapshots_scrape_success{repo="garage"}` repasse a `1`.

Prevention attendue:
- `/root/sync-capsule.sh` prend un verrou `flock` dans `/run/poppy-sync-capsule.lock`;
- un nouveau cron echoue avec rc `75` si une sync est deja en cours, afin que l'overlap ne soit pas silencieux;
- la sync est bornee par `SYNC_TIMEOUT` (defaut: `18h`);
- `--progress` n'est pas utilise en cron pour eviter les logs bruyants.

## Rollback pragmatique

Si une modification de script/config degrade le comportement:
1. restaurer la derniere version connue du script `sync-capsule.sh`,
2. restaurer la derniere conf rclone valide,
3. valider via script read-only,
4. lancer seulement ensuite une synchro reelle.

## Prevention de mise en veille accidentelle

Poppy est un serveur installe sur du materiel de type laptop. Le 2026-07-05 et le 2026-07-06, il est devenu injoignable sans reboot: les journaux montraient `systemd-logind: Suspend key pressed short` puis une veille ACPI S3 (`PM: suspend entry (deep)`).

La source de verite installe donc un drop-in logind:

```text
/etc/systemd/logind.conf.d/10-server-no-suspend.conf
```

Comportement attendu:
- `HandleSuspendKey=ignore`
- `HandleHibernateKey=ignore`
- `HandleLidSwitch=ignore`
- `HandleLidSwitchExternalPower=ignore`
- `HandleLidSwitchDocked=ignore`
- `IdleAction=ignore`
- `sleep.target`, `suspend.target`, `hibernate.target` et `hybrid-sleep.target` sont masques comme garde-fou serveur.

Diagnostic:

```bash
journalctl --since "2026-07-01" --no-pager | grep -E "Suspend key pressed|Lid closed|PM: suspend|time jump detected"
systemd-analyze cat-config systemd/logind.conf | grep -E "Handle(Suspend|Hibernate|Lid)|IdleAction"
systemctl is-enabled sleep.target suspend.target hibernate.target hybrid-sleep.target
```

Rollback explicite si besoin de restaurer la veille:

```bash
systemctl unmask sleep.target suspend.target hibernate.target hybrid-sleep.target
chattr -i /etc/systemd/logind.conf.d/10-server-no-suspend.conf 2>/dev/null || true
chmod u+w /etc/systemd/logind.conf.d/10-server-no-suspend.conf 2>/dev/null || true
rm -f /etc/systemd/logind.conf.d/10-server-no-suspend.conf
systemctl daemon-reload
systemctl reload-or-restart systemd-logind.service
```

Ne pas faire ce rollback a la main sauf urgence; preferer modifier ce repo puis `just poppy-apply`.

## Politique secrets

- Ne jamais committer de token OAuth, refresh token, client secret, mots de passe.
- Versionner uniquement des exemples sanitises (`*.example`).
- Stocker les secrets hors git (SOPS/gestionnaire de secrets/variables runtime).

## Bootstrap depuis magnolia (SOPS + SSH)

Prerequis:
- `hosts/poppy/secrets/poppy.yaml` present et chiffre SOPS.
- acces SSH `root@poppy` fonctionnel.
- outils locaux: `sops`, `yq`, `ssh`, `scp`.

Commandes:
1. Dry-run (obligatoire):
   - `just poppy-dry-run`
2. Apply:
   - `just poppy-apply`
3. Verification post-apply:
   - `just poppy-check`
   - optionnel: `just poppy-tail-sync-log`

Ce que fait l'apply:
- decrypte localement `hosts/poppy/secrets/poppy.yaml` en temporaire securise,
- genere `rclone.conf` + `sync-capsule.sh` + ligne cron,
- genere les `.env` depuis templates + secrets SOPS,
- pousse compose/systemd/scripts via staging `/var/lib/poppy-deploy`,
- pousse et active les services/timers systemd applicatifs,
- applique de maniere idempotente avec backup legacy dans `/root/.bak/`.


## Twenty CRM

Twenty CRM tourne en service via `podman-compose` (4 containers).

### URLs
- **HTTPS**: `https://host.tailnet.example` (via Tailscale svc:twenty)
- **Local**: `http://poppy:3000`

### Containers
```bash
podman ps --format "{{.Names}} ({{.Status}})" | grep twenty
# twenty-server  twenty-worker  twenty-db  twenty-redis
```

### Configuration S3 (storage)
Twenty utilise Garage S3 comme backend storage (bucket `twenty`).
Les credentials sont dans SOPS (`apps.twenty.*`).

### Backup quotidien
Le flux legacy `twenty-backup.timer` est désactivé en mode restic-only.
Le backup Twenty est désormais assuré par `twenty-restic-backup.timer`.

### Logs
```bash
tail -f /var/log/twenty-backup.log
```

### Status systemd
```bash
systemctl status twenty.service
systemctl status twenty-restic-backup.timer
```

### Restoration
Voir `hosts/poppy/justfile` et `docs/reference/restore-strategy.md`:
- `just restore` (app-only, usage expert)
- `just restore-stack app=<memos|inspiration|twenty|imagia|brand|oss>` (recommande)
- `just restore-latest-ai app=imagia` (metadata/local state uniquement)

Validation non destructive :
```bash
just --justfile hosts/poppy/justfile snapshots
```

Smoke complet avec restores réels et redémarrages de services :
```bash
just --justfile hosts/poppy/justfile smoke-all
```
À lancer uniquement avec accord explicite.

Guide court incident: `hosts/poppy/URGENT_RESTORE.md`
Guide break-glass (secrets + recovery): `hosts/poppy/BREAK_GLASS.md`

Regle d'or:
- apps S3-dependantes (`memos`, `inspiration`, `twenty`, `brand`) => restaurer Garage d'abord. Brand dépend du bucket Garage `brand` pour les assets et du repo Restic `brand` pour PocketBase/`.local`. OSS Observatory n'a pas de dépendance Garage à ce stade; restaurer le repo `oss` suffit pour `/root/apps/oss/data`.

Checklist post-restore:
```bash
systemctl is-active garage.service memos.service inspiration.service imagia.service brand.service oss.service twenty.service
RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "'" | cut -d= -f2)"; export RESTIC_PASSWORD
for repo in memos inspiration imagia brand oss twenty; do
  echo "=== $repo ==="
  restic snapshots --repo "rclone:gdrive_capsule:$repo" --compact | tail -n 4
done
```

## Inspiration

`inspiration` est le service public canonique, exposé via `svc:inspiration` sur `poppy:3007`.

Ressources actives:
- runtime: `/root/apps/inspiration`, `inspiration.service`;
- URL: `https://host.tailnet.example/`;
- Garage: bucket `inspiration`, clé `inspiration-app`;
- Restic: `rclone:gdrive_capsule:inspiration`, `inspiration-restic-backup.timer`.

Validation:
```bash
jq '.services[] | select(.name=="inspiration")' ops/tailscale/services.json
curl -m 12 -sS -I https://host.tailnet.example/ | head -10
systemctl is-active inspiration.service inspiration-restic-backup.timer
```

## Imagia

`imagia` est le service public canonique issu de la migration `prompt-lib-img -> imagia`.
Le legacy `prompt-lib-img` a été purgé après validation explicite via l'issue #311.

Ressources actives:
- runtime: `/root/apps/imagia`, `imagia.service`;
- URL: `https://host.tailnet.example/`;
- Tailscale: `svc:imagia -> poppy:3008`;
- Garage: bucket `imagia`, clé `imagia-app`;
- Restic: `rclone:gdrive_capsule:imagia`, `imagia-restic-backup.timer`.

Ressources legacy supprimées:
- `/root/apps/prompt-lib-img`;
- `prompt-lib-img.service`;
- `prompt-lib-img-restic-backup.service` / `.timer`;
- script `/root/apps/restic/prompt-lib-img-restic-backup.sh`;
- bucket Garage `prompt-lib-img` et key `prompt-lib-img-app`;
- repo GDrive/Restic `gdrive_capsule:prompt-lib-img`;
- fichiers déclaratifs `hosts/poppy/apps/prompt-lib-img/` et units associées.

Registry Gitea:
- image canonique active: `host.tailnet.example/jeremiealcaraz/imagia:v0.1.9@sha256:553884e29cd9d41f927566a38dc0f5ce59e3d0c96963c4fb2cdff40e9b76750b`;
- les anciennes images registry `jeremiealcaraz/prompt-lib-img` (`v0.1.0` à `v0.1.6` et `main`) ont été purgées après validation de la migration. Elles ne sont plus référencées par le runtime Poppy ni par la configuration déclarative Imagia.

Validation:
```bash
jq '.services[] | select(.name=="imagia")' ops/tailscale/services.json
curl -m 12 -sS -I https://host.tailnet.example/ | head -10
ssh poppy 'systemctl is-active imagia.service imagia-restic-backup.timer'
ssh poppy 'podman ps --format "{{.Names}}" | grep -q "^imagia$"'
ssh poppy 'podman exec garage /garage bucket list | grep -q "^imagia$"'
ssh poppy '! podman exec garage /garage bucket list | grep -q "^prompt-lib-img$"'
ssh poppy '! rclone lsd gdrive_capsule: | grep -q " prompt-lib-img$"'
```

Restore:
```bash
just --justfile hosts/poppy/justfile restore-stack app=imagia
just --justfile hosts/poppy/justfile restore-latest-ai app=imagia
```

Note: certains snapshots initiaux du repo `imagia` ont été copiés pendant la migration et peuvent contenir l'ancien chemin `/root/apps/prompt-lib-img/.local`; les scripts de restore gèrent ce fallback vers `/root/apps/imagia/.local`.

## Brand

`brand` est le service Brand/Brandboard canonique sur Poppy.

Ressources actives:
- runtime: `/root/apps/brand`, `brand.service`;
- URL Tailscale: `https://host.tailnet.example/`;
- Tailscale: `svc:brand -> poppy:3009`;
- port local: `poppy:3009`;
- Garage: bucket `brand`, clé `brand-app`;
- Garage thumbnails: convention `s3://<bucket>/_thumbs/<object-key>.webp`, maintained by `garage-thumbnail-worker` in the Garage compose stack with the dedicated Garage key `thumbnail-worker`; manual backfill remains available via `/root/apps/garage/garage-thumbnail-backfill.sh`;
- endpoint website tailnet, désormais servi par Daisy/Lotus : `https://host.tailnet.example/<object-key>` ; son rôle canonique est défini dans `docs/reference/garage-endpoint-policy.md`;
- Restic app: `rclone:gdrive_capsule:brand`, `brand-restic-backup.timer`;
- Restic Garage: les objets du bucket `brand` sont sauvegardés par `garage-restic-backup.timer`.

Validation:
```bash
ssh poppy 'systemctl is-active brand.service brand-restic-backup.timer garage-restic-backup.timer'
ssh poppy 'podman ps --format "{{.Names}}" | grep -q "^brand-app$"'
ssh poppy 'podman ps --format "{{.Names}}" | grep -q "^brand-pocketbase$"'
ssh poppy 'podman exec garage /garage bucket list | grep -q "^brand$"'
curl -fsS -L https://host.tailnet.example/_thumbs/demo-assets/assets/cat-banner.png.webp -o /tmp/brand-thumb.webp && file /tmp/brand-thumb.webp
ssh lotus 'tailscale serve status --json | jq -e '\''.Services["svc:brand-assets"].Web["host.tailnet.example:443"].Handlers["/"].Proxy == "http://127.0.0.1:3902"'\'' >/dev/null'
```

Thumbnail worker:
```bash
ssh poppy 'podman ps --format "{{.Names}}" | grep -q "^garage-thumbnail-worker$"'
ssh poppy 'podman logs --tail=80 garage-thumbnail-worker'
ssh poppy 'podman exec garage-thumbnail-worker env | grep -E "^GARAGE_THUMBNAIL_BUCKETS="'
ssh poppy 'cd /root/apps/garage && /usr/local/bin/podman-compose -f compose.yml run --rm -e GARAGE_THUMBNAIL_RUN_ONCE=1 thumbnail-worker'
```

The worker uses `/root/apps/garage/thumbnail-worker/.env`, generated from SOPS by `just poppy-apply`, for credentials only (`S3_ACCESS_KEY_ID`, `S3_SECRET_ACCESS_KEY`). Non-secret runtime config such as bucket list, endpoint, interval, dimensions, and quality stays in `hosts/poppy/apps/garage/compose.yml`. It should use the dedicated Garage key `thumbnail-worker`, not any app-specific key.

Manual backfill remains available for one-off reconciliation:
```bash
ssh poppy 'BUCKET=brand /root/apps/garage/garage-thumbnail-backfill.sh'
```

Restore:
```bash
just --justfile hosts/poppy/justfile restore-stack app=brand
```

Règle: restore Garage first pour récupérer les assets du bucket `brand`, puis restore Brand pour PocketBase/`.local`, puis vérifier `brand.service`.

## J12Z content assets

`j12z-assets` est le bucket Garage canonique pour les images éditoriales de `j12zcontent`. Les consommateurs publics utilisent désormais `https://assets.jeremiealcaraz.com`; voir `docs/reference/garage-endpoint-policy.md`.

Ressources actives:
- Garage: bucket `j12z-assets`, clé `j12z-assets-app`;
- Tailscale assets Tailnet: `https://host.tailnet.example/<object-key>`;
- Tailscale: `svc:j12z-assets -> root@lotus:3902` depuis #497 ; anciennement `poppy:3902`;
- Garage website: `bucket website --allow j12z-assets`;
- Garage thumbnails: inclus dans `GARAGE_THUMBNAIL_BUCKETS` du `garage-thumbnail-worker`;
- Restic Garage: les objets du bucket `j12z-assets` sont sauvegardés par `garage-restic-backup.timer` via `/root/apps/garage/data`.

Validation:
```bash
ssh poppy 'podman exec garage /garage bucket list | grep -q "^j12z-assets$"'
ssh poppy 'podman exec garage /garage key info j12z-assets-app >/dev/null'
ssh lotus 'tailscale serve status --json | jq -e '\''.Services["svc:j12z-assets"].Web["host.tailnet.example:443"].Handlers["/"].Proxy == "http://127.0.0.1:3902"'\'' >/dev/null'
curl -fsS -L https://host.tailnet.example/blog/love-coins/cover.webp -o /tmp/j12z-cover.webp && file /tmp/j12z-cover.webp
ssh poppy 'podman exec garage-thumbnail-worker env | grep -q "^GARAGE_THUMBNAIL_BUCKETS=.*j12z-assets"'
ssh poppy 'systemctl is-active garage-restic-backup.timer'
```

Restore:
```bash
just --justfile hosts/poppy/justfile restore-stack app=garage
```

Règle: restore Garage first avant de valider les images `j12z-assets`; il n'y a pas de repo Restic applicatif séparé pour ces médias, le bucket vit dans le backup Garage global.

## STT model artifacts

`stt-models` est le bucket Garage canonique pour les modèles speech-to-text locaux, notamment le modèle WhisperKit CoreML utilisé par le repo `jeremiealcaraz/stt`.

Ressources actives:
- Garage: bucket privé `stt-models`, clé `stt-models-app`;
- Endpoint S3 Tailnet: `https://host.tailnet.example`;
- Layout canonique: `s3://stt-models/stt/models/whisperkit/large-v3-v20240930_626MB/...`;
- Manifest: `s3://stt-models/stt/manifests/whisperkit-large-v3-v20240930-626mb.json`;
- Restic Garage: les objets du bucket `stt-models` sont sauvegardés par `garage-restic-backup.timer` via `/root/apps/garage/data`.

Validation:
```bash
ssh poppy 'podman exec garage /garage bucket list | grep -q "stt-models"'
ssh poppy 'podman exec garage /garage key info stt-models-app >/dev/null'
ssh poppy 'podman exec garage /garage bucket info stt-models >/dev/null'
ssh poppy 'systemctl is-active garage-restic-backup.timer'
```

Usage côté repo STT:
```bash
cd ~/Downloads/stt
source .env.garage
just garage-sync
just garage-ls
just garage-restore
just garage-validate
```

Règle: ne jamais committer les `.mlmodelc` dans Git; le bucket `stt-models` est la source durable des artefacts lourds, Git ne conserve que scripts, docs et manifests.

### OSS Observatory

`oss` est le service OSS Observatory canonique sur Poppy.

- runtime: `/root/apps/oss`, `oss.service`;
- URL Tailscale: `https://host.tailnet.example/`;
- Tailscale: `svc:oss -> poppy:3010`;
- Restic: `rclone:gdrive_capsule:oss`, `oss-restic-backup.timer`;
- data: `/root/apps/oss/data` (PocketBase `pb_data`, migrations and hooks produced by the container/runtime);
- production dataset validated 2026-06-22: `8861` items, `204` tags after Aster enrichment/import.

Checks:

```bash
ssh poppy 'systemctl is-active oss.service oss-restic-backup.timer'
ssh poppy 'podman ps --format "{{.Names}}" | grep -Eq "^(oss|oss-ops)$"'
curl -fsS https://host.tailnet.example/ >/dev/null
curl -fsS https://host.tailnet.example/runtime-config.js
curl -fsS https://host.tailnet.example/health
curl -fsS https://host.tailnet.example/aster/status
curl -fsS 'https://host.tailnet.example/api/collections/items/records?perPage=1' | jq '.totalItems'
```

Restore:

```bash
just --justfile hosts/poppy/justfile restore-stack app=oss
```

Règle: le backup OSS arrête brièvement `oss.service` pour capturer un état PocketBase/SQLite cohérent, puis redémarre le service. Le restore remplace `/root/apps/oss/data` depuis le dernier snapshot sélectionné.

Bridge Aster production: `oss-ops` n'expose pas de shell arbitraire. Il accepte uniquement status/logs/refresh-resume/sync, appelle `hosts/aster/scripts/pi-task-run.sh` via Tailscale SSH vers Crocus, et collecte uniquement les artefacts allowlistés avant import. Aster Pi enrichment is configured through Clover (`clover/gpt-5.3-codex-spark`); if a Pi/provider failure reappears, re-apply `hosts/aster/scripts/configure-clover-provider.sh` from the infra repo before resuming. Smoke sync sans écriture:

```bash
curl -X POST https://host.tailnet.example/sync/aster \
  -H 'content-type: application/json' \
  -d '{"importDryRun":true}'
```

Real import after Aster completes:

```bash
curl -X POST https://host.tailnet.example/sync/aster \
  -H 'content-type: application/json' \
  -d '{}'
```

Monitoring/reporting validation on Myosotis:

```bash
ssh myosotis 'backup-weekly-report --stdout | grep -E "oss-restic-backup|oss :|oss scrape_success"'
ssh myosotis 'curl -fsG --data-urlencode "query=restic_snapshots_count{repo=\"oss\"}" http://127.0.0.1:8428/api/v1/query | jq -c .data.result'
ssh myosotis 'curl -fsG --data-urlencode "query=restic_snapshots_scrape_success{repo=\"oss\"}" http://127.0.0.1:8428/api/v1/query | jq -c .data.result'
```

## MimiFit signed-url resolver

Service privé qui génère des URLs S3 signées courtes pour les médias MimiFit, sans exposer de credentials Garage côté client.

### Runtime
- Service systemd: `mimifit-signed-url-resolver.service`
- Chemin: `/root/apps/mimifit-signed-url-resolver`
- Port local: `8787`
- Tailscale service: `https://host.tailnet.example`
- Bucket Garage canonique: `mimifit-media`
- Endpoint S3 public canonique pour URLs signées: `https://host.tailnet.example`
- Préfixe objet: `mimifit/debug`
- Secrets SOPS: `apps.mimifit.garage_access_key_id`, `apps.mimifit.garage_secret_access_key`, `apps.mimifit.resolver_bearer_token`

### Contrat API
```http
GET /signed-url?objectKey=images/<sha256>.<ext>&operation=get|put&expiresIn=300
Authorization: Bearer <token>
```

Contraintes appliquées par le service:
- bearer obligatoire;
- `operation` limité à `get|put`;
- `objectKey` limité au format `images/<sha256>.<ext>`;
- `expiresIn` clampé entre 60 et 900 secondes;
- logs sans secret ni URL signée complète.

### Tests opérateur
```bash
# Santé locale
ssh poppy 'curl -fsS http://127.0.0.1:8787/health'

# Santé via Tailscale service
curl -fsS https://host.tailnet.example/health

# Auth obligatoire: attendu 401
ssh poppy 'curl -sS -o /tmp/mimifit-noauth.json -w "%{http_code}\n" "http://127.0.0.1:8787/signed-url?objectKey=images/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg&operation=get"; cat /tmp/mimifit-noauth.json'

# Générer une URL PUT sans afficher le token
ssh poppy '''TOKEN=$(grep ^RESOLVER_BEARER_TOKEN= /root/apps/mimifit-signed-url-resolver/.env | cut -d= -f2-); curl -fsS -H "Authorization: Bearer $TOKEN" "http://127.0.0.1:8787/signed-url?objectKey=images/aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa.jpg&operation=put&expiresIn=300"'''
```

### Rotation secrets / convergence
1. Mettre à jour `hosts/poppy/secrets/poppy.yaml` via `sops` sous `apps.mimifit.*`.
2. Appliquer depuis ce dépôt: `just poppy-apply`.
3. Vérifier: `just poppy-check`.
4. Si le service Tailscale doit être recréé: `just ts-service-add mimifit-resolver poppy 8787`.

## Déploiement apps par image Gitea Registry immutable

La procédure standard release/rollback pour les apps Poppy est documentée dans:

- `hosts/poppy/docs/golden-recipe-gitea-registry-app.md` — recette complète pour agents;
- `hosts/poppy/docs/registry-strategy.md` — convention tag + digest et critères de conformité;
- `hosts/poppy/docs/auto-deploy-release-conf.md` — workflow auto-deploy quand `release.conf` change.

Rappels opératoires:
- ne jamais builder en production sur `poppy`;
- ne jamais déployer `latest`;
- `release.conf` doit contenir une image immutable `<tag>@sha256:<digest>`;
- rollback applicatif = revenir à un digest connu bon dans `release.conf`, puis appliquer/merger.

Validation rapide pour les apps déjà gérées par image immuable:
```bash
rg -n "@sha256:" hosts/poppy/apps/*/release.conf
for app in inspiration imagia; do
  rg -n "build:" "hosts/poppy/apps/${app}/compose.yml" && echo "[WARN] ${app} still has build" || true
done
```

## Migration restic-only (audit T01 — 2026-04-16)

Etat courant:
- Timers legacy désactivés: `memos-backup.timer`, `memos-s3-backup.timer`, `twenty-backup.timer`.
- Restore E2E validé sur les apps critiques et stratégie `garage-first` documentée pour les apps S3.

Vérification rapide:
```bash
just poppy-restic-status
ssh poppy 'curl -fsS http://127.0.0.1:9100/metrics | grep -E "restic_snapshots_count|restic_snapshots_scrape_success"'
```

## Rollback bootstrap

En cas de regression apres apply:
1. Se connecter sur `poppy`.
2. Restaurer le dernier backup legacy depuis `/root/.bak/` (fichiers nommés avec path encodé):
   - ex `cp /root/.bak/root__sync-capsule.sh.bak-<ts> /root/sync-capsule.sh && chmod 700 /root/sync-capsule.sh`
   - ex `cp /root/.bak/root__.config__rclone__rclone.conf.bak-<ts> /root/.config/rclone/rclone.conf`
3. Si besoin, re-appliquer:
   - `just poppy-apply`
4. Verifier la crontab:
   - `crontab -l | grep sync-capsule.sh`
5. Revalider la cible:
   - `just poppy-check`
