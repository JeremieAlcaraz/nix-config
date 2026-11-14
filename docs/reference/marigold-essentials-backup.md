# Sauvegarde des essentiels de Marigold

## Objectif

Backup Restic chiffré des données locales essentielles du poste **marigold**.

Ce backup couvre les données personnelles/projets difficiles à reconstruire, pas les artefacts générés.

## Source de vérité

- Implémentation : `hosts/marigold/backups/marigold-essentials/`
- Inventaire global : `docs/reference/backups-inventory.md`
- LaunchAgent : `com.jeremie.backup-marigold-essentials`

## Sources sauvegardées

```text
~/c
~/tries
~/Documents/branding
```

## Repo Restic actif

```text
rclone:gdrive_backup:marigold-essentials
```

Le repo historique `rclone:gdrive_backup:dev-projects` a été copié, vérifié, puis purgé après validation.

## Tag

```text
marigold-essentials
```

## Snapshot de validation

```text
a560e04e  2026-07-12 19:38:12 +0200  marigold-essentials
```

Ce snapshot contient les trois sources listées ci-dessus.

## Rétention

Le prune conserve :

- 7 snapshots journaliers
- 4 snapshots hebdomadaires
- 12 snapshots mensuels

Voir `hosts/marigold/backups/marigold-essentials/prune.sh`.

## Exploitation

Depuis `hosts/marigold/backups/marigold-essentials/` :

```bash
# Installer ou réinstaller le LaunchAgent
./install-launchd.sh install

# Voir le statut launchd
./install-launchd.sh status

# Lancer un backup manuel
./backup.sh

# Lister les snapshots
RESTIC_PASSWORD_FILE=.env.password restic -r rclone:gdrive_backup:marigold-essentials snapshots --tag marigold-essentials

# Vérifier le repo
RESTIC_PASSWORD_FILE=.env.password restic -r rclone:gdrive_backup:marigold-essentials check
```

## Restore rapide

```bash
# Restaurer un fichier précis
./restore.sh file Users/jeremiealcaraz/Documents/branding/3.logo/logo.svg

# Restaurer un projet sous ~/c
./restore.sh project dotfiles

# Restaurer un dossier hors ~/c avec Restic direct
RESTIC_PASSWORD_FILE=.env.password restic -r rclone:gdrive_backup:marigold-essentials restore latest \
  --include ~/Documents/branding \
  --target ~/restored/branding-$(date +%Y%m%d-%H%M%S)
```

## Secrets

Ne pas versionner :

- `.env`
- `.env.password`
- `~/.config/rclone/rclone.conf`

Le `RESTIC_PASSWORD` doit rester dans le gestionnaire de secrets et être matérialisé localement uniquement pour le LaunchAgent.

## Ne pas modifier à la main

Ne pas éditer les fichiers dans le repo Restic Drive (`data/`, `index/`, `snapshots/`, `config`). Utiliser les commandes Restic.
