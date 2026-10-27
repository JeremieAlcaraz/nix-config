# Gitea 28.2.0 — déploiement du 27 octobre 2026

Issue : https://host.tailnet.example/jeremiealcaraz/infra/issues/855

Configuration : `25acf1c5`, Gitea 1.26.0 → 28.2.0 sur Dandelion (Daisy CT 134).

## Sauvegarde avant upgrade

- Restic cohérent `3540de74`, 2026-10-27 17:17:44 CET : `/var/lib/gitea`, dump PostgreSQL et manifeste.
- Restore intégral : 17.950 GiB, 126138 fichiers/répertoires, 94471 fichiers dans l'état Gitea, 157 dépôts.
- Chargement du dump dans une base jetable : 112 tables ; `pg_restore_list=ok`.
- `gitea-restic-check.service` terminé avec `Result=success`, aucun problème structurel, 5 % des packs relus.
- Snapshot Proxmox `pre-gitea-28-2-0-20261027`, Gitea et PostgreSQL arrêtés proprement ; tâche terminée `OK` avant le switch. Snapshot conservé.

## Déploiement et vérifications

- Builds Dandelion et Dandelion-stage réussis sur Magnolia.
- Closure de production : `/nix/store/3vys2w0l6b7l655fhmpds8hhfils3dqk-nixos-system-dandelion-24.11.20250630.50ab793`.
- Copie explicite de la closure depuis `http://magnolia:5000` : évite de reconstruire les dérivations locales dans le LXC dont le sandbox Nix ne fonctionne pas.
- `/etc/nixos` de Magnolia contient des changements locaux ; préservés. Build effectué dans `/tmp/infra-gitea-upgrade`, synchronisé au commit publié.
- Simulation d'activation : seul Gitea doit redémarrer.
- Switch effectué sur Dandelion ; migrations 331 à 357 terminées. Avertissement de type SQL `action_artifact.status` (BIGINT/INTEGER) pendant la migration, sans échec.
- Ancien `/var/lib/gitea/custom/public/css` déplacé vers `/var/lib/gitea/custom/legacy-public-css-pre-28` (conservé). Le header utilise déjà `/assets/custom/custom.css` et les thèmes `/assets/css`. Redémarrage suivant sans erreur d'asset ancien.
- HTTPS `https://host.tailnet.example/` : HTTP 200.
- API HTTPS : `{"version":"28.2.0"}`.
- Lecture Git SSH `git ls-remote origin HEAD` réussie après migration.
- Gitea, PostgreSQL et timer de backup actifs ; runner `gitea-large-runner` actif sur Tulip.
- Validation visuelle avec session authentifiée et exécution d'un nouveau workflow CI non réalisées. Les vérifications HTTPS ci-dessus sont des contrôles HTTP.

## Retour arrière

Le snapshot Proxmox conserve l'état complet pré-migration. Il inclut PostgreSQL et Gitea arrêtés : après restauration, démarrer le CT puis vérifier/démarrer explicitement `postgresql` et `gitea`. Une restauration perdrait les écritures réalisées depuis le snapshot ; ne pas la déclencher automatiquement.

Restic `3540de74` constitue la copie indépendante restaurée et vérifiée. Le rollback du binaire seul est insuffisant après migration du schéma.
