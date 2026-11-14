# Documentation infra

Ce dépôt décrit les machines, leurs workloads et leurs procédures selon une organisation **host-first**. Les inventaires et runbooks propres à chaque machine sont sous [`hosts/`](../hosts/) ; ce dossier rassemble ce qui concerne plusieurs machines. Pour la vue générale, commencer par le [README du dépôt](../README.md) ; `just --list` présente les commandes disponibles.

## Organisation

| Dossier | Contenu | Question à se poser |
| --- | --- | --- |
| [`start/`](start/) | Premiers pas | Par où commencer ? |
| [`guides/`](guides/) | Procédures pas à pas | Comment faire… ? |
| [`reference/`](reference/) | Contrats, conventions et politiques | Quelle est la règle ? |
| [`concepts/`](concepts/) | Explications d’architecture | Pourquoi est-ce organisé ainsi ? |
| [`decisions/`](decisions/) | Décisions et plans acceptés | Qu’a-t-on décidé, et quand ? |
| [`history/`](history/) | Audits, déploiements et certifications datés | Qu’a-t-on observé à une date donnée ? |

## Je veux…

| Besoin | Lire |
| --- | --- |
| Découvrir le dépôt | [Démarrer](start/getting-started.md), [architecture](concepts/repository-architecture.md), [conventions](reference/conventions.md) |
| Décrire une machine ou un workload | [Contrat d’inventaire v1](reference/inventory/host-inventory-v1.md), puis `hosts/<host>/inventory.yaml` et le runbook du host |
| Déployer une configuration NixOS | [Déployer NixOS](guides/nix-deployment.md), [cache binaire de Magnolia](guides/nix-binary-cache.md), [construire l’ISO](guides/build-iso.md) |
| Ajouter un paquet ou un réglage sur Marigold | [Infra ou dotfiles ?](concepts/infra-vs-dotfiles.md), [réglages macOS](guides/macos-defaults.md) |
| Gérer les secrets | [Gérer les secrets avec sops-nix](guides/secrets-sops.md) et les règles de [AGENTS.md](../AGENTS.md#secrets-et-sécurité) |
| Créer un CT d’application sur Daisy | [Créer un CT d’application](guides/daisy-app-ct.md), [modèles de code](reference/code-source-models.md) |
| Publier un service Tailscale | [Publier un service Tailscale](guides/tailscale-services.md) |
| Mettre à jour Gitea | [Mettre à jour Gitea sur Dandelion](guides/gitea-upgrade.md) |
| Sauvegarder ou restaurer | [Inventaire des sauvegardes](reference/backups-inventory.md), [stratégie de restauration](reference/restore-strategy.md), [Restic](guides/restic.md), [Gitea](guides/gitea-backup-restore.md) |
| Brancher une application sur MimiRemind | [Ajouter un consommateur](guides/mimiremind-consumer-onboarding.md), [consommateurs actuels](reference/mimiremind-consumers.md) |
| Configurer Pi ou les agents | [Contrat Pi](reference/pi-base-contract.md), [agents par hôte](reference/agents-by-host.md), [plateforme navigateur](concepts/browser-automation-platform.md) |

## Conventions de ce dossier

- Noms de fichiers en anglais et en `lower-kebab-case`, sans préfixe de type : le dossier indique déjà la nature du document.
- Documents datés nommés `AAAA-MM-JJ-sujet.md`, pour un tri chronologique.
- Un seul titre `#` par document, en français, avec une majuscule au premier mot seulement et sans emoji :
  - guide : verbe à l’infinitif (« Publier un service Tailscale ») ;
  - référence et concept : nom (« Politique des endpoints Garage ») ;
  - décision : « Décision — sujet » ;
  - historique : « Sujet — AAAA-MM-JJ ».
- Un document propre à une seule machine va dans `hosts/<host>/`, pas ici.
