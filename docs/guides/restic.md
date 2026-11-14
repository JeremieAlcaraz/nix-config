# Sauvegarder avec Restic et rclone

## Exploitation des backups applicatifs Daisy

Les workloads déclarés sous `hosts/<guest>/services/<app>/backup/config.yaml` utilisent le socle partagé `hosts/daisy/scripts/app-restic-*.sh`.

Chaque service installé par `just daisy-app-restic-install` possède désormais :

- un cache Restic persistant `/root/.cache/restic`, `root:root` et mode `0700` ;
- `HOME=/root`, `XDG_CACHE_HOME=/root/.cache` et `RESTIC_CACHE_DIR=/root/.cache/restic` explicites ;
- une progression JSON normalisée dans `/var/lib/<app>-restic-backup/progress.json` ;
- un résultat final mode `0600` dans `/var/lib/<app>-restic-backup/status.json` avec snapshot, volumes et durée ;
- des lignes de journal périodiques et bornées, sans chemins de fichiers ni URL du repository.

Inspection :

```bash
just daisy-app-restic-status garage lotus
```

Déclenchement synchrone borné :

```bash
./hosts/daisy/scripts/app-restic-run.sh garage lotus 1800
```

Le déclencheur utilise `systemctl start --no-block`. Si le service est déjà actif, il suit l'invocation existante. À expiration du délai, il retourne `timed_out_but_running` et laisse le backup systemd continuer : il ne tue jamais Restic et ne démarre jamais une seconde invocation.

États de sortie : `completed`, `snapshot_succeeded_prune_failed`, `failed` et `timed_out_but_running`. La progression est envoyée sur stderr et le résultat JSON final sur stdout.

### Taille et nettoyage du cache

Le monitoring signale un cache partagé supérieur à **1 GiB** comme seuil d'investigation, sans suppression automatique. Inspecter d'abord :

```bash
ssh root@<host> 'du -sh /root/.cache/restic && RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic restic cache --repo rclone:gdrive_capsule:<app>'
```

Après avoir vérifié qu'aucun backup Restic/rclone n'est actif et que les entrées proposées sont d'anciens caches de repositories, le nettoyage explicite supporté est :

```bash
ssh root@<host> 'RESTIC_PASSWORD_FILE=/root/.config/restic/password RESTIC_CACHE_DIR=/root/.cache/restic restic cache --cleanup --max-age 30 --repo rclone:gdrive_capsule:<app>'
```

Ne jamais remplacer cette commande par un `rm -rf /root/.cache/restic` automatisé.

### Verrous et échec du prune

Un snapshot réussi suivi d'un échec de `forget --prune` n'est pas une réussite complète : le status final devient `snapshot_succeeded_prune_failed`, le service sort avec le code `4`, et systemd ne relance pas automatiquement tout le backup (`RestartPreventExitStatus=4`). Après un prune réussi, `locks.json` est remplacé atomiquement par un diagnostic mode `0600` avec `lock_count=0`, afin qu'un ancien incident ne reste pas visible comme un lock actif.

Le diagnostic de verrous est en lecture seule par défaut :

```bash
just daisy-app-restic-locks garage lotus
```

Il liste l'âge, l'hôte, le PID, le caractère exclusif et la présence éventuelle du processus propriétaire, sans afficher le repository ni les arguments de processus. Un verrou local ancien sans processus correspondant est seulement classé `stale_candidate` ; il n'est jamais supprimé automatiquement.

La remédiation refuse d'agir si un processus `restic`/`rclone` tourne, si un verrou appartient à un autre hôte, si un verrou n'est pas assez ancien ou si l'ensemble fourni diffère du diagnostic. Lorsque tous les verrous sont des candidats locaux périmés, le rapport fournit l'ensemble exact et un token de confirmation :

```bash
just daisy-app-restic-locks garage lotus \
  rclone:gdrive_capsule:garage unlock <LOCK_IDS_CSV> \
  <CONFIRMATION_FROM_DIAGNOSIS>
```

Cette commande utilise `restic unlock` sans `--remove-all`, puis vérifie qu'aucun verrou ne subsiste.

## Rollout fleet-wide du contrat partagé

Le rollout est dérivé des inventories et strictement sériel :

```bash
just daisy-restic-fleet-rollout plan
just daisy-restic-fleet-rollout audit
just daisy-restic-fleet-rollout apply violet memos ROLL-OUT-RESTIC-violet-memos
```

Il n'existe volontairement aucun `all apply`. L'application refuse un service actif, un processus Restic/rclone ou un repository verrouillé. Les workloads en pause et les implémentations custom sont classifiés mais jamais modifiés. Les preuves datées sont conservées dans [`DAISY-ROLLOUT-2026-07-31.md`](../history/rollouts/2026-07-31-daisy-restic.md).

## Historique : migration depuis Poppy

## Pourquoi restic change la donne ici

| Problème actuel | Ce que restic apporte |
|---|---|
| Pas de versioning (fichiers écrasés à chaque run) | Snapshots horodatés, prune automatique |
| Scripts customs par app (5 scripts différents) | 1 binary, même interface pour tout |
| Dedup manuel impossible | Dedup natif (stockage Drive limité = c'est bien) |
| Restore = commandes manuelles | `restic restore latest --target /` |

## Concrètement sur Poppy

```bash
# Installer
apt-get install restic  # ou binaire unique

# repositories principaux (un par app)
restic --repo rclone:gdrive_capsule:memos/       backup /root/apps/memos/data
restic --repo rclone:gdrive_capsule:inspiration/ backup /root/apps/inspiration
restic --repo rclone:gdrive_capsule:imagia/      backup /root/apps/imagia/.local
restic --repo rclone:gdrive_capsule:brand/       backup /root/apps/brand
restic --repo rclone:gdrive_capsule:oss/         backup /root/apps/oss/data
restic --repo rclone:gdrive_capsule:twenty/      backup /root/apps/twenty/data

# Voir l'historique
restic --repo rclone:gdrive_capsule:twenty/ snapshots

# Restore une version
restic --repo rclone:gdrive_capsule:twenty/ restore latest --target /tmp/restore-twenty/
```

## Les gains concrets

- **Versioning automatique** : 7 snapshots conservés par défaut (configurable)
- **Dedup** : si 95% des données sont identiques entre 2 backups, seul le delta est uploadé → экономия места на Drive
- **1 outil pour tout** : plus de `pg_dump`, `tar.gz`, `rclone copy`, tout passe par restic
- **Checksums + encryption** : les données sur Drive sont chiffrées par restic (option `--password-command`)
- **Restore sélectif** : on peut restaurer un fichier précis, pas besoin de tout dezipper
- **Prune automatique** : `restic forget --keep-daily 7 --prune` dans un cron

## Exploitation cible (restic-only)

- Repos canoniques: `memos`, `inspiration`, `imagia`, `brand`, `twenty`
- Timers legacy: désactivés progressivement après fenêtre de rollback
- Restore recommandé:
  - apps S3 dépendantes (`memos`, `inspiration`, `twenty`, `brand`) => restore stack-aware (Garage first). Brand sauvegarde PocketBase/`.local` dans son repo dédié, et ses objets du bucket Garage `brand` via le backup Garage global.

## Les points d'attention

| Concern | Solution |
|---|---|
| RAM (restic load index in memory) | Fonctionne bien sur Poppy (2 Go RAM, les volumes sont petits) |
| Nécessite apt/install | 1 ligne dans `apply-remote.sh` |
| Encryption des secrets restic | `RESTIC_PASSWORD` dans SOPS |
| Restore sans arrêter le service | `systemctl stop <app>.service` avant restore |
| Pas de fichier "latest" lisible | Les snapshots sont dans le repo, pas en fichier plain |

## Nettoyage legacy

Les checks opérationnels doivent cibler les repos canoniques `gdrive_capsule:<app>`. Les anciens repos de transition ne doivent pas être réintroduits dans les scripts, timers ou commandes de statut.

## Ce que je te recommande

**Oui, restic + rclone est le bon choix pour Poppy parce que :**
1. On a plusieurs apps avec des formats de backup différents → restic unifie
2. Le storage Drive est limité → dedup compense
3. Le versioning résout le problème de "latest only"
4. Restore interactif propre avec `just restore`

Ca vaut le coup de refondre les backups autour de restic plutôt que de patcher les scripts existants.
