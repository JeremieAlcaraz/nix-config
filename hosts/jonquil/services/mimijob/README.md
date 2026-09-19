# Mimijob sur Jonquil

## Rôle

Héberger le workspace live privé de suivi des offres d’emploi avec une boucle HMR rapide, sans transformer Jonquil en checkout éditable.

```text
Marigold ~/Downloads/mimijob
  -> Mutagen one-way-replica
  -> Jonquil /srv/mimijob/repo
  -> systemd -> Process Compose
       -> PocketBase 127.0.0.1:8092
       -> assistant  127.0.0.1:8093
       -> Vite HMR  127.0.0.1:5174
```

## Frontières des issues

- infra #786 : identité, inventaire et provisioning du LXC uniquement ;
- infra #787 : miroir Mutagen et marqueur root-owned ;
- infra #788 : versions épinglées, systemd, Process Compose et récupération ;
- infra #789 : import atomique du snapshot PocketBase ;
- infra #790 : backup Restic et restore isolé ;
- infra #791 : `svc:mimijob` et Tailscale Serve privé ;
- infra #792 : fiche Notion Machines.

#788 déclare un runtime development-shaped supervisé : systemd maintient Process Compose, qui supervise PocketBase, l’assistant Pi et Vite. Les outils sont épinglés sous `/opt/infra/mimijob`, les dépendances vivent sous `/var/cache/mimijob` et le code reste la réplique Mutagen non éditable.

## Chemins prévus

- miroir reconstructible : `/srv/mimijob/repo` ;
- état durable : `/var/lib/mimijob` ;
- base PocketBase : `/var/lib/mimijob/pocketbase` ;
- état agent Pi : `/var/lib/mimijob/agent` ;
- caches et dépendances : `/var/cache/mimijob` et chemins exclus du miroir.

## Sécurité

- tous les listeners applicatifs resteront sur loopback ;
- aucune migration ne sera exécutée au démarrage ou au HMR ;
- `.git`, `.env*`, secrets, `pb_data`, `node_modules`, caches, builds et logs seront exclus du miroir ;
- aucun secret durable n’est déclaré ou transporté par #786 ;
- aucune publication publique ou Funnel n’est autorisé.

## Runtime #788

```bash
just mimijob-clover-credential
just mimijob-runtime-apply
just mimijob-runtime-check
just mimijob-runtime-smoke
```

Les commandes de mutation restent dry-run ou bloquées avant approbation explicite. Le service écoute uniquement sur `127.0.0.1:5174`, `127.0.0.1:8092` et `127.0.0.1:8093`. Le credential modèle transite par systemd, l’état Pi ne contient aucun `auth.json`, et le démarrage normal ne dispose d’aucune autorisation de migration.

Le runtime peut créer un socle PocketBase vide pour son healthcheck mais n’importe aucune donnée personnelle. Le snapshot validé, son rollback et les migrations explicites appartiennent à #789.

Pour ce workspace personnel déjà protégé par Tailscale, une auto-session peut masquer l’écran de connexion tout en conservant le JWT PocketBase et les règles owner-scoped. L’email et le mot de passe du propriétaire sont chargés comme credentials systemd root-only ; `/api/dev-session` les échange côté serveur et aucune valeur n’entre dans Git ou le navigateur.

### Certification live du 2026-09-18

- service `mimijob.service` actif et activé au boot ;
- Node `22.23.1`, pnpm `10.32.1`, Process Compose `1.116.0` et PocketBase `0.40.3` vérifiés ;
- healthchecks PocketBase, assistant et Vite réussis sur loopback ;
- routage PocketBase et assistant vérifié via l’origine Vite ;
- HMR configuré pour `wss://host.tailnet.example:443` et reload local observé ;
- credential Clover installé en `root:root 0600`, consommé par `LoadCredential`, Luna annoncée par Clover ;
- état Pi durable sans `auth.json`, auth SDK transitoire sous `/run/mimijob` ;
- service fonctionnel avec Mutagen en pause ;
- redémarrage systemd et récupération indépendante de Vite, assistant et PocketBase réussis ;
- aucun import personnel, migration applicative, superuser, backup, Serve ou objet Notion créé.

## Import initial #789

Le snapshot source est épinglé par nom et par trois digests distincts : archive, manifeste externe et `data.db`. Sa validation vérifie le manifeste interne, les chemins du tar, les types de fichiers, `PRAGMA quick_check`, les volumes logiques, l’owner scope et les relations sans afficher de donnée personnelle.

```bash
just mimijob-data-plan     # validation locale, aucun SSH
just mimijob-data-test     # garde-fous repository-only
just mimijob-data-check    # certification distante read-only après import
```

L’apply exige un token de confirmation exact séparé. Il valide d’abord le snapshot, arrête tout le service pour éliminer le writer, vérifie la fermeture des trois ports, conserve l’ancien répertoire comme rollback, promeut la copie fraîche par renommage sur le même filesystem, puis valide les données avant et après un second redémarrage.

L’opération est one-shot via `/var/lib/mimijob/initial-import.json`. En cas d’échec avant certification, le trap supprime la promotion incomplète, restaure l’ancien répertoire et redémarre le service. Aucun backup Restic ou service Tailscale n’appartient à #789.

### Certification des données du 2026-09-18

- snapshot `mimijob-pocketbase-20260917T164906Z.tar.gz` importé avec les trois digests épinglés ;
- 1 utilisateur, 1 superuser existant, 5 offres, 1 socle, 1 profil actif par défaut, 1 analyse et 0 proposition vérifiés ;
- owner scope, relations et règles API PocketBase validés sans afficher de donnée personnelle ;
- service et ports arrêtés avant promotion, puis données validées après deux démarrages ;
- runtime et données revalidés après récupération systemd et de chaque enfant ;
- rollback pré-import conservé sous `/var/lib/mimijob/rollbacks/pre-initial-import-20260918T130847Z-38627` ;
- aucune migration, nouveau superuser, sauvegarde Restic, publication Tailscale, mutation Proxmox ou Notion exécutée.

La première tentative a rejeté les métadonnées AppleDouble macOS sur GNU tar avant l’arrêt du writer ou toute mutation canonique. Le validateur portable exclut désormais uniquement ces membres dans l’archive déjà épinglée.

## Backup #790

La déclaration Restic dédiée vit sous [`backup/`](./backup/README.md). Elle sauvegarde uniquement une copie cohérente de `/var/lib/mimijob/pocketbase` vers `rclone:gdrive_capsule:mimijob`, avec une rétention de 7 snapshots quotidiens et 4 hebdomadaires.

### Certification backup du 2026-09-18

- snapshot chiffré `5d683c5e7dac` dans `rclone:gdrive_capsule:mimijob` ;
- 2 packs sur 2 vérifiés intégralement sans erreur ;
- rétention 7 daily / 4 weekly et dry-run validés ;
- même snapshot restauré sain sur `127.0.0.1:18092` avec migrations vides et `--automigrate=false` ;
- PID et inode de production inchangés, plaintext temporaire supprimé ;
- timer quotidien de `04:40 UTC` actif et enabled avec jusqu’à 10 minutes de jitter ;
- `backup.configured: true` dans l’inventaire après certification.

La publication privée #791 est désormais débloquée mais reste une mutation séparée.

## Publication privée #791

La déclaration cible le service Tailscale `svc:mimijob` et l’URL stable `https://host.tailnet.example`. HTTPS 443 est routé uniquement vers Vite sur `http://127.0.0.1:5174` ; PocketBase `8092` et l’assistant `8093` restent loopback-only et sont accessibles uniquement via le proxy same-origin existant.

```bash
just mimijob-publication-apply
just mimijob-publication-test
```

L’apply réel exige un commit poussé et la confirmation exacte `MIMIJOB-TAILSCALE-JONQUIL`. Il synchronise seulement `svc:mimijob`, conserve les autres services et endpoints Serve, interdit Funnel et ne touche ni au runtime, ni aux données, ni au backup, ni à Proxmox ou Notion.

### Certification publication du 2026-09-18

- policy limitée à `autoApprovers.services[svc:mimijob] = [tag:newmachine]` et `autogroup:members -> svc:mimijob:443` ;
- VIP `192.0.2.20` et IPv6 Tailscale associé, routés vers Jonquil ;
- Serve HTTPS 443 cible exactement `http://127.0.0.1:5174` ;
- ping du service répond depuis Jonquil et HTTPS sert l’écran d’authentification ;
- SPA `/offres`, PocketBase `/api/health` et assistant `/api/models` passent par la même origine ;
- Vite confirme `connected` et le handshake WSS `vite-hmr` réussit ;
- ports `5174`, `8092` et `8093` toujours loopback-only ;
- aucun Funnel, runtime, donnée, backup, Proxmox ou objet Notion modifié ;
- contrôle de publication intégré au check hôte.
