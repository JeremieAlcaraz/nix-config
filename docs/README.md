# Documentation infra

Ce dépôt décrit les machines, leurs workloads et leurs procédures selon une organisation **host-first**, avec plusieurs environnements d’exécution. Pour la vue générale et les commandes courantes, commencer par le [README du dépôt](../README.md).

## Points d’entrée

| Besoin | Référence |
| --- | --- |
| Comprendre l’organisation du dépôt | [Architecture](REPOSITORY-ARCHITECTURE.md) et [conventions](REPO-CONVENTIONS.md) |
| Décrire une machine ou un workload | [Contrat d’inventaire](inventory/HOST-INVENTORY-V1.md), puis `hosts/<host>/inventory.yaml` et le runbook du host |
| Déployer une configuration NixOS existante | [Workflow cache-first](../README.md#déployer-les-systèmes-nix) et variante pour une cible dans [AGENTS.md](../AGENTS.md) |
| Gérer les secrets | [Gestion des secrets](SECRETS.md) et règles du dépôt dans [AGENTS.md](../AGENTS.md#secrets-et-sécurité) |
| Mettre à jour Gitea sur Dandelion | [Procédure de mise à jour](SOP-GITEA-UPGRADE.md) et [aide courte](../_docs/how-to-update-gitea-on-dandelion.md) |
| Sauvegarder ou restaurer | [Inventaire des sauvegardes](backups/INVENTORY.md), [stratégie de restauration](backups/RESTORE-STRATEGY.md), [exploitation Restic Daisy](restic/RESTIC.md) et runbook du host |
| Publier un service Tailscale | [Services Tailscale](TAILSCALE-SERVICES.md) et procédure déclarative dans [AGENTS.md](../AGENTS.md#services-tailscale--méthode-obligatoire) |
| Utiliser la plateforme navigateur | [Architecture navigateur partagée](architecture/shared-browser-automation-platform.md) |

Les inventaires et runbooks des machines sont regroupés sous [`hosts/`](../hosts/). La façade opérationnelle du dépôt est `justfile` : `just --list` présente les commandes disponibles.

## Guides Nix

Le [guide de déploiement](DEPLOYMENT.md) présente le workflow cache-first, et le [guide du cache Magnolia](BINARY_CACHE_SETUP.md) ses sources de configuration et son diagnostic. Pour commencer, voir aussi le [README du dépôt](../README.md).

Pour Marigold, la [séparation `infra`/`dotfiles`](NIX-OR-DOT-SOC.md) indique où ajouter un paquet ou une configuration, et la [méthode de rétro-ingénierie des réglages macOS](MACOS-DEFAULTS-REVERSE.md) aide à les déclarer dans nix-darwin.

Le workflow du site jeremiealcaraz.com est documenté dans le dépôt `j12zdotcom`.

## Audits, plans et preuves

Les dossiers `architecture/`, `plans/`, `inventory/` et `backups/` contiennent aussi des propositions, audits et certifications datés. Leur présence documente une décision ou un état observé à une date donnée ; elle ne garantit pas que la procédure ou l’état décrits soient toujours actuels. Vérifier la date, le statut et les références associées avant de les appliquer.
