# Architecture et points d’entrée du dépôt

## Décision

Le dépôt `infra` est une source de vérité **host-first, inventory-first et multi-runtime**.

NixOS et nix-darwin sont deux modes de configuration parmi d’autres. Ils disposent d’une façade standard à la racine, mais ne portent ni l’inventaire global ni les opérations générales du parc.

## Responsabilités

### `hosts/<host>/inventory.yaml`

Source canonique pour les données stables d’une machine :

- identité et lifecycle ;
- type de machine et OS ;
- placement Proxmox ou plateforme externe ;
- ressources déclarées ;
- workloads et chemins propriétaires ;
- binding Notion Machines.

Une relation hyperviseur → guest est dérivée des inventaires unitaires. Elle ne doit pas être recopiée dans une table Nix, un fichier de configuration global ou un document maintenu manuellement.

### `hosts/<host>/`

Frontière propriétaire d’une machine nommée. Selon ses capacités, ce dossier contient :

- `configuration.nix` pour NixOS ou nix-darwin ;
- `services/<workload>/` pour les workloads ;
- `scripts/` pour provisionner, appliquer et vérifier la frontière machine ;
- `runbook.md` pour l’exploitation ;
- `secrets/` pour les secrets chiffrés propres au host.

### `justfile`

Façade opérationnelle principale du dépôt. Il expose les validations offline, les planners, les commandes host-specific et les orchestrations explicites.

`justfile` ne constitue pas une base de données de machines : les commandes qui ont besoin de l’inventaire doivent lire `hosts/*/inventory.yaml` ou une vue générée.

### `flake.nix`

Façade conventionnelle pour :

- `nixosConfigurations` ;
- `darwinConfigurations` ;
- `homeConfigurations` ;
- les shells d’outillage Nix.

Le fichier reste à la racine pour préserver les commandes `nix build .#...`, `nixos-rebuild --flake .#...` et `darwin-rebuild --flake .#...`. Son implémentation est déléguée à `nix/outputs.nix`.

Le flake ne doit pas devenir un inventaire parallèle. Il enregistre uniquement les systèmes qui possèdent réellement un output Nix.

### `nix/`

Sous-système Nix partagé :

```text
nix/
├── outputs.nix
├── dev-shell.nix
├── modules/
└── home/
```

Les configurations propres aux machines restent sous `hosts/<host>/configuration.nix`. Seuls les composants réutilisables et les assemblages de outputs vivent sous `nix/`.

### `ops/` et `scripts/`

- `ops/` : helpers réutilisables associés à un domaine d’infrastructure ;
- `scripts/` : orchestration, génération et validation transverses ;
- règles déclaratives partagées : dans le domaine qui les applique, par exemple `ops/tailscale/` pour les ACL et services Tailscale, `.sops.yaml` pour les secrets.

Un outil spécifique à une machine doit vivre sous `hosts/<host>/scripts/`.

## Pourquoi `config.nix` a été retiré

L’ancien `config.nix` se présentait comme un inventaire complet alors qu’il ne couvrait qu’une fraction de la flotte. Il dupliquait notamment :

- la liste des machines ;
- les relations entre hyperviseurs et guests ;
- des IP Tailscale ;
- des endpoints attachés à des hosts précis.

Ces données dérivaient progressivement des inventaires v1, créant deux sources de vérité concurrentes.

Les consommateurs ont été répartis selon leur véritable propriétaire :

- politique de scrape Myosotis : `hosts/myosotis/monitoring-targets.nix` ;
- identité des machines : `hosts/*/inventory.yaml` ;
- endpoint Loki des modules Nix : identité MagicDNS stable `myosotis` ;
- paramètres d’un profil de rollback Gitea : configuration locale au profil concerné.

## Environnement d’outillage

L’ancien `shell.nix` a été remplacé par le dev shell du flake :

```bash
nix develop
```

Ce shell est optionnel et limité aux outils liés à Nix, SOPS et Packer. Les opérations générales restent exposées par :

```bash
just --list
```

## Règles de racine

Les fichiers de racine doivent servir l’ensemble du dépôt ou être imposés par un outil standard :

- `README.md`, `AGENTS.md` ;
- `justfile` ;
- `flake.nix`, `flake.lock` ;
- fichiers de configuration transverses cachés, par exemple `.sops.yaml` ;
- fichiers conventionnels de dépôt tels que `.gitignore`.

Les plans, scripts, configurations de runtime et fichiers propres à une technologie doivent vivre dans leur sous-arbre propriétaire.

## Validation

```bash
just repository-architecture-check
just inventory-guardrails
```

Le contrôle vérifie notamment :

- l’absence des anciens points d’entrée `config.nix` et `shell.nix` ;
- la délégation du flake racine vers `nix/outputs.nix` ;
- la présence des sous-arbres Nix explicites ;
- l’absence de `projectConfig` dans les fichiers Nix actifs ;
- l’absence des anciens dossiers racine `modules/` et `home/`.

Ces validations sont offline et n’effectuent aucune mutation Nix, Proxmox, Tailscale ou Notion.
