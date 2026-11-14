# Conventions du dépôt infra

Ce dépôt est la source de vérité de l’infra au sens large : NixOS, nix-darwin, hôtes Debian/Linux, Proxmox, services, runbooks et opérations. Son architecture est **host-first, inventory-first et multi-runtime** ; Nix est un backend de configuration, pas l’inventaire global.

Les responsabilités des points d’entrée sont détaillées dans [REPOSITORY-ARCHITECTURE.md](../concepts/repository-architecture.md). `justfile` porte l’interface opérationnelle générale, `hosts/*/inventory.yaml` porte l’inventaire et `flake.nix` reste une façade Nix minimale.

## Principe de rangement

Tout ce qui décrit ou opère **un hôte nommé** vit sous `hosts/<host>/`, même si cet hôte n’est pas NixOS.

```text
hosts/<host>/
├── README.md              # résumé, rôle, accès, commandes clés
├── runbook.md             # opérations courantes et dépannage
├── configuration.nix      # si hôte NixOS/nix-darwin
├── hardware-configuration.nix
├── inventory.yaml         # si inventaire non-secret utile à l’exploitation
├── packer/                # si template/VM Debian ou autre OS via Packer
├── scripts/               # scripts spécifiques à cet hôte
└── ...                    # modules/services propres à l’hôte
```

## Skeleton kind-aware obligatoire

Tous les hosts first-class possèdent `inventory.yaml` et `README.md`. Les hosts `active` ou `template` possèdent également un `runbook.md`. Les capacités supplémentaires n'existent que lorsqu'elles sont réelles :

| Capacité | Présence |
| --- | --- |
| `configuration.nix` | uniquement avec `nixos-flake` ou `nix-darwin-flake` |
| `hardware-configuration.nix` | uniquement avec `nixos-flake` |
| `scripts/` | lorsqu'un entrypoint ou une procédure host-specific existe |
| `services/<workload>/` | exactement une racine par workload déclaré |
| `secrets/` | uniquement lorsqu'un contrat de secrets host existe |

Chaque `spec.workloads[].source` vaut `services/<workload-name>`. Les fichiers de service, modules Nix, unités systemd, exemples de configuration et documentation propres au workload vivent sous cette racine. Les scripts qui créent, appliquent ou vérifient la frontière machine restent sous `hosts/<host>/scripts/`.

Le contrôle est automatisé :

```bash
just host-skeleton-check
just host-skeleton-test
just inventory-guardrails
```

`inventory-guardrails` est la commande offline canonique exécutée par Gitea Actions. Elle valide aussi le schéma v1 strict, les vues générées, les bindings Notion offline, les secrets, les chemins obsolètes et les aliases de compatibilité. Les contrôles live `fleet-reconcile` et `inventory-notion-check` restent manuels et read-only.

Les lifecycle `retired` et `missing` peuvent omettre le runbook lorsqu'aucune opération courante n'existe. Ils conservent néanmoins un README qui explique explicitement leur statut. Aucun dossier vide ou fichier Nix factice ne doit être créé pour satisfaire visuellement le skeleton.

## Où mettre quoi ?

| Besoin | Emplacement | Exemple |
| --- | --- | --- |
| Configuration NixOS d’une VM | `hosts/<host>/configuration.nix` | `hosts/mimosa/configuration.nix` |
| Module NixOS/Home Manager partagé | `nix/modules/` | `nix/modules/monitoring/node-exporter.nix` |
| Configuration Home Manager partagée | `nix/home/` | `nix/home/marigold.nix` |
| Assemblage des outputs Nix | `nix/outputs.nix` | appelé par le `flake.nix` racine |
| Hôte non-NixOS géré par runbook | `hosts/<host>/README.md`, `runbook.md` | `hosts/poppy/` |
| Template Debian Proxmox d’un hôte | `hosts/<host>/packer/` | `hosts/acacia/packer/` |
| Script spécifique à un hôte | `hosts/<host>/scripts/` | `hosts/poppy/scripts/` |
| Outil partagé multi-hôtes | `scripts/` ou `ops/<domain>/` | `scripts/tailscale/` |
| Règle déclarative transverse / policy | `ops/<domain>/` ou fichier de l’outil | `ops/tailscale/services.json`, `.sops.yaml` |
| Documentation transverse | `docs/` | `docs/guides/secrets-sops.md` |
| Planification/issue factory | `_factory/<epic>/` | `_factory/epic-acacia-debian-proxmox-packer-template/` |

## Supervision des processus d’un workload

Le dépôt est multi-runtime : choisir le superviseur selon les besoins réels du workload, sans imposer Process Compose à chaque hôte ni créer de fichier vide pour satisfaire une convention.

- Pour un service natif constitué d’un seul processus, une unité systemd est généralement suffisante. Les configurations NixOS peuvent déclarer cette unité en Nix.
- Pour une application composée de plusieurs processus liés, Process Compose est un choix adapté lorsque leur démarrage, leurs contrôles ou leur supervision commune apportent une valeur. Une unité systemd peut alors superviser Process Compose et assurer son démarrage sur la machine.
- Éviter de regrouper des workloads indépendants dans une instance commune par seul souci d’uniformité : choisir leur frontière de supervision et de redémarrage en fonction de leur cycle de vie, de leurs droits et de leurs besoins d’exploitation.

Lorsqu’infra est propriétaire du profil, le placer sous `hosts/<host>/services/<workload>/`, par exemple `process-compose.yml`. Si le profil autoritatif est maintenu dans le dépôt applicatif, le conserver à cet endroit et documenter dans le README du workload son emplacement, son mode de livraison et son utilisation effective. Ne pas maintenir une seconde copie éditable concurrente ; tout rendu ou copie déployée doit avoir une source clairement identifiée.

Le README ou runbook du workload précise le superviseur effectif, les principales commandes de statut et de diagnostic, et les frontières utiles entre processus, données et secrets. L’inventaire reste la référence pour l’identité, le placement et les workloads ; ses dépendances applicatives ne constituent pas automatiquement un ordre de démarrage. Les secrets ne figurent pas en clair dans les profils versionnés.

`ops/` accueille les outils et mécanismes réutilisables entre hôtes ; les profils propres à un workload restent dans leur emplacement propriétaire. `justfile` expose les opérations utiles sans devenir une seconde déclaration du runtime. L’ajout de Process Compose ne remplace pas les procédures existantes de déploiement, de sauvegarde ou de restauration.

Cette convention guide les nouveaux choix et les évolutions ciblées : elle ne demande pas de migrer les runtimes existants ni de déplacer leurs profils sans vérification de leurs consommateurs et de leur procédure de déploiement.

## Création d'un LXC durable

Utiliser le skill projet `.pi/skills/infra-create-lxc-host/SKILL.md`, découvert par Pi lancé à la racine d’`infra`, et le planner read-only :

```bash
just lxc-host-new <flower> <workload> <port>
```

Daisy est la cible par défaut. La déclaration Git complète, ses validations et son commit/push précèdent toujours l'approbation de `just host-provision <flower> apply`. Les CT éphémères relèvent du skill global `create-temp-lxc`, qui utilise une archive OS et une clé Tailscale à usage unique, sans dépendre de l’ancienne clé du template 106. Le moteur technique `pve-ct-provider` et les scripts de provisioning existants restent inchangés.

## Règle pour Proxmox/Packer

- Un node Proxmox décrit uniquement sa propre capacité et sa politique ; chaque guest nommé possède son propre `hosts/<guest>/inventory.yaml`.
- Les relations hyperviseur→guest et workload→host sont dérivées des inventaires v1 (`spec.placement.hypervisor` et `spec.workloads`), jamais maintenues dans une table parallèle.
- Pour Daisy, `just daisy-guest-index` est la vue canonique et tous les alias app/host doivent échouer avant accès distant en cas d'incohérence.
- Les aliases `daisy-app-*` restent supportés jusqu'au 2026-10-31. Leur retrait exige une issue séparée, zéro caller actif et une preuve de rollback ; ils ne doivent jamais recréer `hosts/daisy/apps/<app>`.
- Si le build concerne un hôte précis, placer Packer sous `hosts/<host>/packer/`.
- Si un script Packer/Proxmox est réutilisable par plusieurs hôtes, le factoriser plus tard sous `ops/proxmox/` ou `scripts/proxmox/`.
- Les fichiers locaux contenant tokens/API credentials doivent rester ignorés (`*.pkrvars.hcl`, `*.auto.pkrvars.hcl`).
- Les fichiers `.example` sont autorisés et doivent rester secret-free.

## Règle pour les secrets

- Ne jamais versionner de secrets en clair.
- Utiliser `hosts/<host>/secrets/<host>.yaml` chiffré SOPS pour les secrets durables propres à un hôte, et `hosts/<host>/services/<workload>/secrets/` pour les secrets propres à un workload.
- Utiliser des variables d’environnement ou fichiers locaux ignorés pour les tokens temporaires Packer/Tailscale.

## Convention Acacia

L’inventaire décrit `acacia` comme une VM de développement Ubuntu 24.04 sur Proxmox ; elle était arrêtée lors de l’audit, donc son OS courant n’a pas été vérifié par SSH. Le dossier Packer décrit séparément un projet de template Debian. Les deux déclarations vivent sous `hosts/acacia/` ; leur convergence reste à vérifier avant une reconstruction.

```text
hosts/acacia/
└── packer/
    ├── README.md
    ├── acacia.pkr.hcl
    ├── variables.pkr.hcl
    ├── acacia.pkrvars.hcl.example
    ├── http/preseed.cfg
    └── scripts/validate-acacia.sh
```
