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
4. Verifier la cible Drive attendue:
   - `./hosts/poppy/scripts/verify-drive-target.sh`
5. Verifier le monitoring node exporter:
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
ssh poppy 'systemctl is-active garage.service memos.service vikunja.service inspiration.service imagia.service twenty.service mimifit-signed-url-resolver.service'
ssh poppy 'tailscale serve status --json | jq -r '\'' .Services | keys[]'\'''
for svc in memos vikunja twenty inspiration imagia; do
  curl -m 12 -fsS -I "https://${svc}host.tailnet.example/" | head -1
done
curl -m 12 -fsS https://host.tailnet.example/health
curl -m 12 -sS -I https://host.tailnet.example/ | head -5
```

Criteres OK:
- units actives;
- services Tailscale presents (`svc:memos`, `svc:vikunja`, `svc:twenty`, `svc:inspiration`, `svc:imagia`, `svc:mimifit-resolver`, `svc:s3`);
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
rg -n "Mode rebuild-ready|Validation finale rebuild-ready|poppy-dry-run|poppy-apply|poppy-check" hosts/poppy/README.md hosts/poppy/runbook.md hosts/poppy/INDEX.md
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
- `hosts/poppy/scripts/sync-capsule.sh` -> `/root/sync-capsule.sh`
- `hosts/poppy/scripts/memos-backup.sh` -> `/root/apps/memos/scripts/backup.sh`
- `hosts/poppy/scripts/memos-upload-backups.sh` -> `/root/apps/memos/scripts/upload-backups.sh`
- `hosts/poppy/scripts/memos-backup-s3.sh` -> `/root/apps/memos/scripts/backup-s3.sh`
- `hosts/poppy/systemd/memos-backup.service` -> `/etc/systemd/system/memos-backup.service`
- `hosts/poppy/systemd/memos-backup.timer` -> `/etc/systemd/system/memos-backup.timer`
- `hosts/poppy/scripts/vikunja-backup.sh` -> `/root/apps/vikunja/scripts/backup.sh`
- `hosts/poppy/scripts/vikunja-upload-backups.sh` -> `/root/apps/vikunja/scripts/upload-backups.sh`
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

## Rollback pragmatique

Si une modification de script/config degrade le comportement:
1. restaurer la derniere version connue du script `sync-capsule.sh`,
2. restaurer la derniere conf rclone valide,
3. valider via script read-only,
4. lancer seulement ensuite une synchro reelle.

## Politique secrets

- Ne jamais committer de token OAuth, refresh token, client secret, mots de passe.
- Versionner uniquement des exemples sanitises (`*.example`).
- Stocker les secrets hors git (SOPS/gestionnaire de secrets/variables runtime).

## Bootstrap depuis magnolia (SOPS + SSH)

Prerequis:
- `secrets/poppy.yaml` present et chiffre SOPS.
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
- decrypte localement `secrets/poppy.yaml` en temporaire securise,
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
systemctl status twenty-backup.timer
```

### Restoration
Voir `hosts/poppy/justfile` et `docs/backups/RESTORE-STRATEGY.md`:
- `just restore` (app-only, usage expert)
- `just restore-stack app=<memos|inspiration|twenty|vikunja|imagia>` (recommande)
- `just restore-latest-ai app=<prompt-lib-img|imagia>` (metadata/local state uniquement)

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
- apps S3-dependantes (`memos`, `inspiration`, `twenty`) => restaurer Garage d'abord.
- `vikunja`, `prompt-lib-img`, `imagia` => restore app-only metadata/local state.

Checklist post-restore:
```bash
systemctl is-active garage.service memos.service inspiration.service imagia.service twenty.service vikunja.service
RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "'" | cut -d= -f2)"; export RESTIC_PASSWORD
for repo in memos vikunja inspiration imagia twenty prompt-lib-img; do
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

## Prompt-lib-img legacy / rollback-only

`prompt-lib-img` n'est plus le service public canonique. Le cleanup final Imagia a désactivé le runtime et le timer backup legacy; les fichiers déclaratifs, données locales, bucket Garage et repo Restic restent conservés pour rollback/restauration manuelle.

Déploiement déclaratif legacy dans `hosts/poppy/apps/prompt-lib-img` avec service systemd `prompt-lib-img.service`.
L’app utilise encore Garage S3 via le bucket legacy `prompt-lib-img`.

### Port et accès
- Local host: `http://poppy:3006`
- Tailscale VIP historique retiré: `https://host.tailnet.example` ne doit plus répondre sauf rollback explicite.
- Tailscale VIP canonique Imagia: `https://host.tailnet.example`

État migration Imagia actuel:
- `svc:prompt-lib-img` est retiré de Tailscale; rollback public possible avec `just ts-service-add prompt-lib-img poppy 3006 tag:newmachine`.
- `svc:imagia` pointe vers le runtime dédié `poppy:3008` / `http://127.0.0.1:3008`.
- Le runtime legacy `prompt-lib-img.service` reste présent mais désactivé/inactif dans `/root/apps/prompt-lib-img`; il peut être redémarré manuellement seulement pour rollback technique.
- Le runtime canonique `imagia.service` tourne dans `/root/apps/imagia`, sur le port local `3008` (`3008:3006` côté container).
- Le bucket legacy reste `prompt-lib-img`; le runtime canonique utilise `GARAGE_BUCKET=imagia`.
- Le repo restic legacy reste `rclone:gdrive_capsule:prompt-lib-img` sans timer actif; le repo cible `rclone:gdrive_capsule:imagia` est actif avec `imagia-restic-backup.timer`.
- L'image cible `IMAGIA_IMAGE` pointe vers l'image canonique `host.tailnet.example/jeremiealcaraz/imagia`.

Stratégie dual-run Imagia décidée le 2026-05-31:
- port legacy `3006` libéré en fonctionnement normal; réservé seulement si rollback manuel de `prompt-lib-img.service`;
- port Inspiration réservé: `3007` pour `inspiration.service`;
- port Imagia dédié: `3008` pour `imagia.service`;
- observation avant décision: `ss -ltnp` montre `3006` et `3007` en écoute, pas `3008`;
- T12 a créé `imagia.service` en parallèle sur `3008`; T24 a ensuite arrêté/désactivé `prompt-lib-img.service` après observation;
- T14/#291 a basculé `svc:imagia` vers `3008`;
- rollback après cutover: repointer `svc:imagia` vers `poppy:3006` avec `just ts-service-add imagia poppy 3006 tag:newmachine`.

### Commandes utiles
```bash
# Déployer
just poppy-dry-run
just poppy-apply

# Restaurer le service Tailscale historique si rollback public (golden path)
just ts-service-add prompt-lib-img poppy 3006 tag:newmachine

# Restaurer l'alias Imagia vers le legacy si rollback (golden path)
just ts-service-add imagia poppy 3006 tag:newmachine

# Rebasculer l'alias Imagia vers le runtime dédié (golden path)
just ts-service-add imagia poppy 3008 tag:newmachine

# Vérifier le service legacy et le runtime cible local
ssh poppy 'systemctl is-enabled prompt-lib-img.service; systemctl is-active prompt-lib-img.service'  # attendu: disabled/inactive
ssh poppy 'systemctl status imagia.service --no-pager'
ssh poppy 'podman ps --format '{{.Names}}' | grep -q '^prompt-lib-img$' && podman logs prompt-lib-img --tail=100 || true'
ssh poppy 'podman logs imagia --tail=100'
ssh poppy 'curl -fsS http://127.0.0.1:3008/api/health'
ssh poppy 'tailscale serve status --json'
curl -m 12 -sS -I https://host.tailnet.example/ | head -10
curl -m 8 -sS -I https://host.tailnet.example/ | head -10  # attendu: timeout/erreur tant que l'alias public legacy est retiré
```

### Rollback de l'alias Tailscale Imagia uniquement

Objectif: retirer ou restaurer seulement `svc:imagia`, sans toucher au service historique `prompt-lib-img`. Depuis le retrait de l'alias public legacy, restaurer `svc:prompt-lib-img` est une action de rollback séparée et explicite.

Retirer l'alias `imagia`:
1. Supprimer l'entrée `imagia` de `ops/tailscale/services.json`.
2. Synchroniser la policy ACL:
   ```bash
   python3 scripts/tailscale/ts-policy-sync.py --apply
   ```
3. Nettoyer le serve local sur `poppy` pour cet alias uniquement:
   ```bash
   ssh poppy 'tailscale serve clear svc:imagia || true'
   ```
4. Si nécessaire, supprimer le VIP service object `svc:imagia` via l'API Tailscale. Ne pas recréer `svc:prompt-lib-img` sauf rollback public explicite.
5. Vérifier:
   ```bash
   curl -m 8 -sS -I https://host.tailnet.example/ | head -5
   curl -m 8 -sS -I https://host.tailnet.example/ | head -10
   ssh poppy 'tailscale serve status --json'
   ```
   Attendu: `imagia` ne répond plus ou n'apparaît plus; `prompt-lib-img` reste retiré publiquement et doit time out sauf si l'alias legacy a été restauré explicitement.

Restaurer l'alias `imagia` vers le runtime legacy:
```bash
just ts-service-add imagia poppy 3006 tag:newmachine
curl -m 12 -sS -I https://host.tailnet.example/ | head -10
curl -m 8 -sS -I https://host.tailnet.example/ | head -10  # attendu: timeout sauf rollback public legacy
```

Restaurer aussi l'URL publique historique `prompt-lib-img` seulement si rollback explicite:
```bash
just ts-service-add prompt-lib-img poppy 3006 tag:newmachine
```

Ne pas toucher pour ce rollback d'alias:
- fichiers rollback `prompt-lib-img.service` et `/root/apps/prompt-lib-img`;
- bucket Garage `prompt-lib-img`;
- repo restic `rclone:gdrive_capsule:prompt-lib-img`;
- unit/timer `prompt-lib-img-restic-backup.*` présents mais désactivés;
- image registry `prompt-lib-img` / `PROMPT_LIB_IMG_IMAGE`.

### Garage (bucket/key)
Le bootstrap Garage gère aussi `prompt-lib-img`:
- bucket legacy actif: `prompt-lib-img`
- key dédiée legacy: `prompt-lib-img-app`
- secrets SOPS: `apps.prompt_lib_img.garage_access_key_id` + `apps.prompt_lib_img.garage_secret_access_key`

Migration Imagia:
- bucket canonique cible: `imagia`
- key dédiée cible: `imagia-app`
- secrets SOPS: `apps.imagia.garage_bucket`, `apps.imagia.garage_access_key_id`, `apps.imagia.garage_secret_access_key`
- provisioning effectué le 2026-05-31 via Garage: bucket `imagia` créé et key `imagia-app` créée avec permissions `RWO` sur `imagia`.
- copie objets effectuée le 2026-05-31 en copy-only depuis `prompt-lib-img`: `imagia` contient `223` objets / `109.832 MiB` (`115167466 Byte`), avec `rclone check --one-way --size-only` OK.
- env cible préparé dans `hosts/poppy/apps/imagia/.env.template`: `GARAGE_BUCKET=imagia`, credentials `apps.imagia.*`, `IMAGIA_IMAGE` temporairement pointée vers l'image legacy pinée jusqu'au rename registry.
- garde-fou: `prompt-lib-img` / `prompt-lib-img-app` restent les credentials legacy actifs tant que le runtime/env n'est pas basculé. `API_PORT` Imagia n'est pas fixé ici; le port dual-run est décidé séparément avant création de `imagia.service`.

### Backup
- Objets S3 Garage: couverts par `garage-restic-backup.timer` (repo `rclone:gdrive_capsule:garage`).
- Métadonnées locales legacy (`/root/apps/prompt-lib-img/.local`):
  - script: `/root/apps/restic/prompt-lib-img-restic-backup.sh`
  - timer: `prompt-lib-img-restic-backup.timer` désactivé après cleanup Imagia
  - repo: `rclone:gdrive_capsule:prompt-lib-img`
- Métadonnées locales Imagia (`/root/apps/imagia/.local`):
  - script: `/root/apps/restic/imagia-restic-backup.sh`
  - timer: `imagia-restic-backup.timer`
  - repo: `rclone:gdrive_capsule:imagia`
  - prune: `restic-prune.timer` inclut `imagia` dans la fenêtre quotidienne.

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
1. Mettre à jour `secrets/poppy.yaml` via `sops` sous `apps.mimifit.*`.
2. Appliquer depuis ce dépôt: `just poppy-apply`.
3. Vérifier: `just poppy-check`.
4. Si le service Tailscale doit être recréé: `just ts-service-add mimifit-resolver poppy 8787`.

## Déploiement apps par image Gitea Registry immutable

La procédure standard release/rollback pour les apps Poppy est documentée dans:

- `docs/poppy/golden-recipe-gitea-registry-app.md` — recette complète pour agents;
- `docs/poppy/registry-strategy.md` — convention tag + digest et critères de conformité;
- `docs/poppy/auto-deploy-release-conf.md` — workflow auto-deploy quand `release.conf` change.

Rappels opératoires:
- ne jamais builder en production sur `poppy`;
- ne jamais déployer `latest`;
- `release.conf` doit contenir une image immutable `<tag>@sha256:<digest>`;
- rollback applicatif = revenir à un digest connu bon dans `release.conf`, puis appliquer/merger.

Validation rapide pour les apps déjà gérées par image immuable:
```bash
rg -n "@sha256:" hosts/poppy/apps/*/release.conf
for app in inspiration imagia prompt-lib-img; do
  rg -n "build:" "hosts/poppy/apps/${app}/compose.yml" && echo "[WARN] ${app} still has build" || true
done
```

## Migration restic-only (audit T01 — 2026-04-16)

Etat courant:
- Repos canoniques actifs: `gdrive_capsule:garage`, `gdrive_capsule:memos`, `gdrive_capsule:vikunja`, `gdrive_capsule:inspiration`, `gdrive_capsule:imagia`, `gdrive_capsule:twenty`, `gdrive_capsule:prompt-lib-img`.
- Timers restic actifs: `garage-restic-backup.timer`, `memos-restic-backup.timer`, `vikunja-restic-backup.timer`, `inspiration-restic-backup.timer`, `imagia-restic-backup.timer`, `twenty-restic-backup.timer`, `restic-prune.timer`, `restic-snapshots-metrics.timer`. `prompt-lib-img-restic-backup.timer` est désactivé depuis le cleanup Imagia.
- Timers legacy désactivés: `memos-backup.timer`, `memos-s3-backup.timer`, `twenty-backup.timer`.
- `vikunja-backup.timer` legacy: absent/cassé (`not-found`).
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
