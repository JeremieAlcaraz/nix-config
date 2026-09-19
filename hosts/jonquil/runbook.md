# Runbook — Jonquil

## Objet

Reconstruire et vérifier le LXC Jonquil sans mélanger création de machine, miroir de code, runtime, données, backup, publication et inventaire Notion.

## Ordre de reconstruction

1. **Provision** — créer le CT 159 depuis l’inventaire avec `pve-ct-provider`.
2. **Mirror** — préparer les frontières vides, puis activer le profil Mutagen de l’issue #787.
3. **Apply** — installer et activer le runtime applicatif uniquement via #788.
4. **Restore** — importer ou restaurer PocketBase uniquement via #789 et #790.
5. **Publish** — configurer le service privé uniquement via #791.
6. **Check** — vérifier l’identité machine puis les capacités livrées séparément.

La fiche Notion reste une mutation distincte portée par #792.

## Préflight repository-only

```bash
just host-provision jonquil
just host-apply jonquil
just lxc-host-layout-check jonquil full
just inventory-guardrails
```

Ces commandes en dry-run ne contactent ni Proxmox, ni Tailscale, ni Notion.

## Provisioning

La déclaration Git doit être committée et poussée avant la demande d’approbation runtime. Après approbation explicite de la commande exacte uniquement :

```bash
LXC_TAILSCALE_AUTHKEY_FILE=/chemin/local/root-only \
just host-provision jonquil apply
```

Le fichier d’auth key doit être non vide, privé et temporaire. Sa valeur ne doit jamais apparaître dans Git, les arguments, les logs ou les commentaires d’issue.

Puis vérifier en lecture seule :

```bash
just host-check jonquil
```

## Miroir #787

Dry-runs repository-only :

```bash
just mimijob-live-prepare
just mimijob-sync-validate
just mimijob-sync-apply
just live-mirror-launchd hosts/marigold/services/mimijob-sync/live-mirror.json
just mimijob-sync-test
```

Après commit/push, l’activation du bootstrap Jonquil, de la session Mutagen et du LaunchAgent exige une approbation exacte séparée. Le profil `one-way-replica` traite Marigold comme alpha autoritative ; toute dérive dans `/srv/mimijob/repo` peut être écrasée ou supprimée. Les données, secrets, dépendances, caches et snapshots sont hors miroir ou explicitement ignorés.

### Validation live #787

La session `mimijob-jonquil` et le LaunchAgent dédié sont actifs. Create/update/delete, exclusions, autorité alpha, pause/reprise, rattrapage, reconnexion et récupération du daemon/controller ont été certifiés. `/srv/mimijob/repo` reste une beta reconstructible ; `/var/lib/mimijob` et `/var/cache/mimijob` restent hors miroir.

Aucun runtime applicatif, listener, donnée PocketBase, backup, Serve ou objet Notion n’a été ajouté. Le runtime demeure réservé à #788.

## Runtime #788

Dry-runs sans lecture de secret, SSH ou mutation :

```bash
just mimijob-clover-credential
just mimijob-runtime-apply
just mimijob-runtime-test
```

Après commit/push, une approbation exacte est requise pour transporter la clé Clover existante vers `/etc/mimijob/model-api-key`, puis installer les outils épinglés, les dépendances hors miroir et `mimijob.service`. Le démarrage normal utilise un répertoire de migrations vide et ne possède jamais `MIMIJOB_MIGRATION_APPROVED`.

Contrôles read-only et smoke borné :

```bash
just mimijob-runtime-check
just mimijob-runtime-smoke
```

L’import du snapshot, le backup, la publication Tailscale et Notion restent respectivement réservés à #789–#792.

## Données initiales #789

Le plan et les tests sont read-only :

```bash
just mimijob-data-plan
just mimijob-data-test
```

L’import réel reste bloqué jusqu’au commit/push de sa déclaration et à une approbation exacte distincte. Il transfère uniquement le snapshot épinglé, arrête `mimijob.service`, conserve le répertoire PocketBase courant sous `/var/lib/mimijob/rollbacks/`, promeut atomiquement la copie validée et certifie les volumes attendus après deux démarrages.

Après l’apply :

```bash
just mimijob-data-check
just host-check jonquil
```

Ne jamais supprimer le rollback avant le premier backup Restic et son restore isolé dans #790. Ne jamais exécuter une migration ou démarrer un second writer pendant l’import.

Import #789 certifié le 2026-09-18. Rollback retenu :

```text
/var/lib/mimijob/rollbacks/pre-initial-import-20260918T130847Z-38627
```

Les contrôles de données passent après deux redémarrages, après le smoke superviseur/enfants et avec Mutagen revenu actif.

## Backup et restore #790

Déclaration et dry-runs :

```bash
just mimijob-backup-test
just mimijob-backup-setup
just mimijob-restore-smoke
```

Les mutations sont volontairement séparées : installation des credentials/outils, premier backup, restore isolé, puis activation du timer. Aucune approbation d’une phase n’autorise la suivante.

```bash
# après approbations distinctes et matérialisation privée des credentials
just mimijob-backup-now MIMIJOB-BACKUP-NOW-JONQUIL
just mimijob-restore-smoke apply MIMIJOB-RESTORE-SMOKE-JONQUIL
just mimijob-backup-timer-activate MIMIJOB-BACKUP-TIMER-JONQUIL
just mimijob-backup-check
```

Le restore smoke utilise `/var/tmp/mimijob-restore-smoke.*` et `127.0.0.1:18092`, puis supprime le plaintext. Il ne remplace jamais `/var/lib/mimijob/pocketbase`.

### Certification backup #790 du 2026-09-18

- credential Restic dédié et configuration `gdrive_capsule` récupérables depuis 1Password, installés root-only en `0600` ;
- snapshot chiffré `5d683c5e7dac` créé dans `rclone:gdrive_capsule:mimijob` ;
- lecture intégrale des 2 packs sans erreur et dry-run de rétention `7 daily / 4 weekly` validé ;
- même snapshot restauré et validé sur `127.0.0.1:18092` avec migrations vides et `--automigrate=false` ;
- PID et inode de production inchangés, listener isolé fermé et plaintext temporaire supprimé ;
- timer actif et activé au boot, quotidien à `04:40 UTC` avec jusqu’à 10 minutes de jitter ;
- `spec.backup.configured: true` après toutes les preuves.

Voir [`services/mimijob/backup/README.md`](./services/mimijob/backup/README.md).

## Publication privée #791

Déclaration et tests repository-only :

```bash
just mimijob-publication-apply
just mimijob-publication-test
```

Après commit/push et approbation exacte séparée :

```bash
just mimijob-publication-apply apply MIMIJOB-TAILSCALE-JONQUIL
just mimijob-publication-check
```

La cible est exclusivement `svc:mimijob:443` vers `http://127.0.0.1:5174`, avec accès `autogroup:members`. PocketBase et l’assistant restent loopback-only derrière le proxy Vite same-origin. Funnel, `tailscale serve reset` et `tailscale up --reset` sont interdits.

Rollback ciblé, toujours précédé d’un nouveau plan et d’une approbation :

```bash
just ts-service-drain mimijob root@jonquil dry-run tailscale-ssh
```

Ne jamais réinitialiser la configuration Serve globale : les autres services du host doivent être préservés.

### Certification publication #791 du 2026-09-18

- policy ciblée appliquée pour `svc:mimijob:443`, accessible à `autogroup:members` ;
- service VIP routé vers Jonquil et pingable par son nom stable ;
- Serve HTTPS 443 cible exactement `http://127.0.0.1:5174` ;
- écran d’authentification, fallback SPA, PocketBase et assistant same-origin validés ;
- handshake Vite `vite-hmr` en WSS réussi et navigateur connecté sans erreur de page ou console ;
- `5174`, `8092` et `8093` restent loopback-only ;
- aucun Funnel et aucun reset global ;
- check de publication intégré à `just host-check jonquil`.

## État attendu après #786

- CT Jonquil présent et démarré uniquement après approbation dédiée ;
- identité Tailscale machine disponible pour SSH ;
- aucun miroir Mutagen ;
- aucun service Mimijob ou listener applicatif ;
- aucun transfert de données PocketBase ;
- aucun backup ou timer Restic ;
- aucun `tailscale serve`, Funnel ou VIP `svc:mimijob` ;
- aucune page Notion créée.

## Validation live #786

Jonquil a été provisionné le 17 septembre 2026 depuis l’archive Debian 12 épinglée, après commit/push et approbation dédiée. `just host-check jonquil` et les contrôles indépendants ont validé CTID, placement, ressources, rootfs ZFS, LXC non privilégié, nesting, TUN, lifecycle, hostname, OS, identité Tailscale et absence d’unités en échec.

La clé Tailscale one-shot a été révoquée et ses fichiers temporaires supprimés. La frontière est volontairement vide : aucun miroir, répertoire Mimijob, listener applicatif, service systemd, donnée, backup, Tailscale Serve ou page Notion n’a été créé.

## Rollback et échec

Le provider conserve un CT créé en échec pour diagnostic (`DESTROY_ON_FAIL=0`). Aucune commande de destruction n’est exposée. Toute suppression, recréation ou modification hors convergence déclarée exige une opération dédiée et une nouvelle approbation explicite.
