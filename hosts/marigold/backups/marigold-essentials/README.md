# Marigold essentials backup

Backup automatisé des essentiels de **marigold** vers Google Drive via **Restic + rclone**.

## Objectif

- Sauvegarder les données locales essentielles de marigold avec Restic.
- Exclure les artefacts build inutiles (`node_modules`, `target`, `dist`, `.venv`…).
- Envoyer vers Google Drive dans un repo Restic chiffré.
- Garder des backups incrémentaux, dédupliqués, avec historique rotatif.

## Scope actuel

Sources actives :

- `~/c`
- `~/tries`
- `~/Documents/branding`

## Stack

- [Restic](https://restic.net/) — backup incrémental avec déduplication
- [rclone](https://rclone.org/) — transport vers Google Drive

## Repository distant

Repo Restic actif :

```text
rclone:gdrive_backup:marigold-essentials
```

Le dossier historique `rclone:gdrive_backup:dev-projects` a été copié, vérifié, puis purgé après validation. Le repo actif est uniquement `marigold-essentials`.

## Snapshot de validation

Le premier snapshot validé avec les trois sources est :

```text
a560e04e  marigold-essentials  2026-07-12 19:38:12 +0200
```

## Usage rapide

```bash
# Premier backup
./backup.sh

# Voir les snapshots
restic -r rclone:gdrive_backup:marigold-essentials snapshots --tag marigold-essentials

# Pruner l'historique
./prune.sh
```

## Exclusions

Voir `.restic-ignore` — les dossiers exclus incluent :
`node_modules`, `target`, `dist`, `.venv`, `__pycache__`, `result` (Nix), `.cache`, `.DS_Store`…

## Historique conservé

- 7 snapshots journaliers
- 4 hebdomadaires
- 12 mensuels
