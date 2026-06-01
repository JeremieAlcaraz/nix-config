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
Il est idempotent (verification du storage type avant action).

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
- `hosts/poppy/scripts/moodboard-backup.sh` -> `/root/apps/moodboard/{backup-moodboard.sh,scripts/backup-moodboard.sh}`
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
- `just restore-stack app=<memos|moodboard|inspiration|twenty|vikunja|imagia>` (recommande)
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
- apps S3-dependantes (`memos`, `moodboard`, `inspiration`, `twenty`) => restaurer Garage d'abord.
- `vikunja`, `prompt-lib-img`, `imagia` => restore app-only metadata/local state.

Checklist post-restore:
```bash
systemctl is-active garage.service memos.service moodboard.service inspiration.service imagia.service twenty.service vikunja.service
RESTIC_PASSWORD="$(grep ^RESTIC_PASSWORD= /root/.config/restic/env | tr -d "'" | cut -d= -f2)"; export RESTIC_PASSWORD
for repo in memos vikunja moodboard inspiration imagia twenty prompt-lib-img; do
  echo "=== $repo ==="
  restic snapshots --repo "rclone:gdrive_capsule:$repo" --compact | tail -n 4
done
```

## Moodboard -> Inspiration (alias Tailscale)

Etat courant:
- runtime legacy retiré du live: `moodboard.service` est disabled/inactive depuis le 2026-06-01 après snapshot final `46537052`; les fichiers restent conservés dans `/root/apps/moodboard` pour archive/rollback exceptionnel;
- runtime cible: `inspiration.service` sur `/root/apps/inspiration`, port local `3007`, image `host.tailnet.example/jeremiealcaraz/inspiration:v0.4.12@sha256:d2ca71354258657b60251f39fc3b264a710dc0ac042a76f195a86ff809a0e0e2` via `INSPIRATION_IMAGE`;
- `svc:moodboard` est retiré côté Tailscale (alias public historique décommissionné le 2026-05-29);
- `svc:inspiration` pointe vers `poppy:3007`;
- bucket Garage actif: `inspiration`;
- bucket Garage legacy conservé sans suppression: `moodboard-dev`;
- repo restic/GDrive legacy conservé sans suppression: `rclone:gdrive_capsule:moodboard`;
- repo restic/GDrive actif cible: `rclone:gdrive_capsule:inspiration`;
- timer backup legacy: `moodboard-restic-backup.timer` disabled/inactive depuis le 2026-06-01;
- timer backup cible: `inspiration-restic-backup.timer` actif;
- URL historique retirée: `https://host.tailnet.example/` ne doit plus répondre sauf rollback explicite;
- URL cible active: `https://host.tailnet.example/`.

Observation ciblée validée le 2026-05-29:
- backup forcé `inspiration-restic-backup.service` OK;
- snapshot frais `140e4583` dans `rclone:gdrive_capsule:inspiration`;
- restore latest vers `/tmp` contient `/root/apps/inspiration`, `assets` et `.local`;
- `https://host.tailnet.example/` répond HTTP 200; `https://host.tailnet.example/` répondait encore HTTP 200 à ce stade pré-décommission;
- `inspiration.service`, `moodboard.service`, `inspiration-restic-backup.timer` et `moodboard-restic-backup.timer` actifs;
- `just poppy-check` OK.

Cleanup partiel validé le 2026-06-01: runtime et timer backup legacy Moodboard désactivés après snapshot final. Les suppressions destructives restent différées: ne pas supprimer `/root/apps/moodboard`, bucket `moodboard-dev`, repo `rclone:gdrive_capsule:moodboard` ou image registry Moodboard sans confirmation explicite séparée.

Validation non destructive:
```bash
jq '.services[] | select(.name=="inspiration")' ops/tailscale/services.json
! jq -e '.services[] | select(.name=="moodboard")' ops/tailscale/services.json >/dev/null
curl -m 12 -sS -I https://host.tailnet.example/ | head -10
! curl -m 12 -sS -I https://host.tailnet.example/ >/dev/null
```

Rollback Tailscale possible:
1. Redémarrer le backend legacy local seulement si rollback exceptionnel:
   ```bash
   ssh poppy 'systemctl enable --now moodboard.service'
   ```
2. Pour restaurer l'URL historique `moodboard`, republier explicitement le service vers le backend rollback:
   ```bash
   just ts-service-add moodboard poppy 3005 tag:newmachine
   ```
3. Pour re-pointer `inspiration` vers le backend rollback, utiliser seulement si `inspiration.service` pose problème:
   ```bash
   just ts-service-add inspiration poppy 3005 tag:newmachine
   ```
4. Verifier que `ops/tailscale/services.json` contient le service restauré avec le bon port.
5. Verifier HTTP:
   ```bash
   curl -m 12 -sS -I https://host.tailnet.example/ | head -10
   curl -m 12 -sS -I https://host.tailnet.example/ | head -10
   ```
6. Ne couper `inspiration.service` que si l'utilisateur confirme explicitement l'action runtime.

Ne pas toucher dans ce rollback:
- `/root/apps/moodboard`;
- `moodboard-dev`;
- `rclone:gdrive_capsule:moodboard`;
- image registry Moodboard;
- `inspiration.service` et données `inspiration`.

## Prompt-lib-img legacy / rollback-only

`prompt-lib-img` n'est plus le service public canonique. Il est conservé volontairement comme runtime **legacy / rollback-only** pour la migration vers Imagia. Ne pas l'arrêter, supprimer, désactiver ni nettoyer sans issue dédiée et confirmation explicite.

Déploiement déclaratif legacy dans `hosts/poppy/apps/prompt-lib-img` avec service systemd `prompt-lib-img.service`.
L’app utilise encore Garage S3 via le bucket legacy `prompt-lib-img`.

### Port et accès
- Local host: `http://poppy:3006`
- Tailscale VIP historique retiré: `https://host.tailnet.example` ne doit plus répondre sauf rollback explicite.
- Tailscale VIP canonique Imagia: `https://host.tailnet.example`

État migration Imagia actuel:
- `svc:prompt-lib-img` est retiré de Tailscale; rollback public possible avec `just ts-service-add prompt-lib-img poppy 3006 tag:newmachine`.
- `svc:imagia` pointe vers le runtime dédié `poppy:3008` / `http://127.0.0.1:3008`.
- Le runtime legacy reste `prompt-lib-img.service` dans `/root/apps/prompt-lib-img`, sur le port local `3006`, comme rollback technique.
- Le runtime canonique `imagia.service` tourne dans `/root/apps/imagia`, sur le port local `3008` (`3008:3006` côté container).
- Le bucket legacy reste `prompt-lib-img`; le runtime canonique utilise `GARAGE_BUCKET=imagia`.
- Le repo restic legacy reste `rclone:gdrive_capsule:prompt-lib-img`; le repo cible `rclone:gdrive_capsule:imagia` est actif avec `imagia-restic-backup.timer`.
- L'image cible `IMAGIA_IMAGE` pointe vers l'image canonique `host.tailnet.example/jeremiealcaraz/imagia`.

Stratégie dual-run Imagia décidée le 2026-05-31:
- port legacy réservé: `3006` pour `prompt-lib-img.service`;
- port Inspiration réservé: `3007` pour `inspiration.service`;
- port Imagia dédié: `3008` pour `imagia.service`;
- observation avant décision: `ss -ltnp` montre `3006` et `3007` en écoute, pas `3008`;
- T12 a créé `imagia.service` en parallèle sur `3008`, sans arrêter ni modifier `prompt-lib-img.service`;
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
ssh poppy 'systemctl status prompt-lib-img.service --no-pager'
ssh poppy 'systemctl status imagia.service --no-pager'
ssh poppy 'podman logs prompt-lib-img --tail=100'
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
- `prompt-lib-img.service`;
- `/root/apps/prompt-lib-img`;
- bucket Garage `prompt-lib-img`;
- repo restic `rclone:gdrive_capsule:prompt-lib-img`;
- `prompt-lib-img-restic-backup.timer`;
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
  - timer: `prompt-lib-img-restic-backup.timer`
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

## Migration restic-only (audit T01 — 2026-04-16)

Constat audite:
- timers legacy actifs: `memos-backup.timer`, `memos-s3-backup.timer`, `backup-moodboard.timer`, `twenty-backup.timer`.
- timer casse: `vikunja-backup.timer` (`unit not found`).
- restic: repos `*-bak` existants et lisibles, mais pas de timers backup restic par app.
- Drive: coexistence `app` + `app-bak` pour les 4 apps.

Strategie validee (ordre):
1. Reconfigurer restic vers les repos canoniques `gdrive_capsule:memos|vikunja|moodboard|twenty`.
2. Activer des timers backup restic par app (et garder `restic-prune.timer`).
3. Desactiver les timers/services legacy applicatifs.
4. Valider par tests E2E restore: Twenty puis Vikunja.

Etat courant (2026-04-17):
- Timers restic actifs: `garage-restic-backup.timer`, `memos-restic-backup.timer`, `vikunja-restic-backup.timer`, `moodboard-restic-backup.timer`, `twenty-restic-backup.timer`, `restic-prune.timer`.
- Timers legacy desactives: `memos-backup.timer`, `memos-s3-backup.timer`, `backup-moodboard.timer`, `twenty-backup.timer`.
- `vikunja-backup.timer` legacy: absent/casse (not-found).
- Tests restore E2E valides: Twenty + Vikunja.

Plan cleanup legacy Drive (.bak) — apres validation finale:
```bash
# 1) Inventaire (read-only)
for p in memos memos-bak vikunja vikunja-bak moodboard moodboard-bak twenty twenty-bak; do
  echo "=== $p ==="
  rclone lsf "gdrive_capsule:${p}" --max-depth 1 | head -n 20
done

# 2) Safety tag avant suppression (copie manifeste)
TS=$(date +%Y%m%d-%H%M%S)
mkdir -p /root/cleanup-manifests
for p in memos-bak vikunja-bak moodboard-bak twenty-bak; do
  rclone lsf -R "gdrive_capsule:${p}" > "/root/cleanup-manifests/${p}-${TS}.txt"
done

# 3) Suppression controlee (uniquement legacy, jamais canonical)
# rclone purge "gdrive_capsule:memos-bak"
# rclone purge "gdrive_capsule:vikunja-bak"
# rclone purge "gdrive_capsule:moodboard-bak"
# rclone purge "gdrive_capsule:twenty-bak"

# 4) Verification post-cleanup
for p in memos vikunja moodboard twenty; do
  restic snapshots --repo "rclone:gdrive_capsule:${p}" --compact | tail -n 4
done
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
