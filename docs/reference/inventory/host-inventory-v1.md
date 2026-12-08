# Contrat d’inventaire des hôtes v1

Schema canonique : [`schemas/host-inventory/v1.schema.json`](../../../schemas/host-inventory/v1.schema.json)

Exemples : [`docs/reference/inventory/examples/`](examples/)

Procédure agent réutilisable : `~/code/agents/skills/infra-host-inventory/SKILL.md`

## Objectif

Chaque machine long-lived gérée par le dépôt doit devenir un host first-class :

```text
hosts/<name>/
├── inventory.yaml
├── README.md
├── runbook.md
├── scripts/
└── services/
```

`inventory.yaml` décrit l'identité stable, le placement, l'OS, les ressources désirées, les workloads et les entrypoints de gestion. Il ne remplace ni la configuration NixOS, ni les scripts, ni les runbooks : il les relie dans un contrat commun et validable.

Le contrat v1 est identifié par :

```yaml
api_version: infra.jeremiealcaraz.com/v1
```

## Choix techniques

Les inventaires restent en YAML pour être lisibles et faciles à maintenir. Leur structure est définie en JSON Schema Draft 2020-12.

Le schéma utilise notamment :

- `required` pour les champs obligatoires ;
- `if` / `then` pour les contraintes propres à chaque `kind` ;
- `additionalProperties: false` pour refuser les champs inconnus ;
- `unevaluatedProperties: false` dans les opérations composées avec `allOf` ;
- `$defs` et `$ref` pour les contrats réutilisables.

Références officielles :

- [JSON Schema Draft 2020-12](https://json-schema.org/draft/2020-12/json-schema-core)
- [Conditional validation](https://json-schema.org/understanding-json-schema/reference/conditionals)
- [Objects and unevaluated properties](https://json-schema.org/understanding-json-schema/reference/object#unevaluated-properties)

## Racine du document

Chaque inventaire possède exactement quatre propriétés racine :

```yaml
api_version: infra.jeremiealcaraz.com/v1
kind: proxmox-lxc
metadata: {}
spec: {}
```

Les champs racine inconnus sont interdits.

## Kinds supportés

| Kind | Usage | Placement attendu |
|---|---|---|
| `physical` | ordinateur ou serveur physique géré directement | pas de parent obligatoire |
| `proxmox-node` | node physique membre du cluster Proxmox | `cluster` et `platform`, sans hyperviseur parent |
| `proxmox-qemu` | VM QEMU/KVM | `cluster`, `hypervisor`, `platform`, `vmid` |
| `proxmox-lxc` | conteneur LXC | `cluster`, `hypervisor`, `platform`, `ctid` |
| `template` | template QEMU ou LXC | `guest_type` et identifiant correspondant |
| `external-device` | appareil géré partiellement, par exemple Orchid | pas de ressources ou placement obligatoires |

Les objets Proxmox sont identifiés par le cluster et leur VMID/CTID. Le nom seul n'est pas suffisant pour réconcilier un état legacy. La convention cible donne néanmoins à chaque objet durable une identité canonique unique : `edelweiss` pour Muscari/VMID 101 et `verbena` pour Crocus/VMID 104. Git, `metadata.name` et le nom Proxmox convergent vers cette identité ; le rôle commun reste dans les tags. Aucun champ générique `runtime_name` n'est ajouté.

## Metadata

Exemple :

```yaml
metadata:
  name: anemone
  lifecycle: active
  environment: production
  description: Private native PocketBase host for MimiFit
  owner: jeremiealcaraz
  legacy_names: []
  tags:
    - daisy
    - pocketbase
```

### `metadata.name`

- doit correspondre au nom canonique du host ;
- utilise des minuscules ASCII, chiffres et tirets ;
- doit à terme correspondre au dossier `hosts/<name>/`, au hostname et à l'identité Tailscale attendue ;
- la vérification du nom de dossier appartient au validateur cross-file de #586.

### `metadata.lifecycle`

Valeurs autorisées :

```text
active
template
archived
retired
missing
```

Le lifecycle décrit la place de la machine dans son cycle de vie. Ce n'est pas l'état d'alimentation courant.

### `metadata.environment`

Valeurs autorisées :

```text
production
development
lab
sandbox
personal
none
```

`environment` décrit l'usage. Les deux dimensions restent séparées : Anemone est `active` + `production`, Seedling est `template` + `none`, et Poppy est `retired` + `none`. Le schéma impose `environment: none` lorsque `kind: template`.

## Spec

`spec` exige pour tous les kinds :

```yaml
spec:
  os: {}
  identity: {}
  access: {}
  management: {}
```

Les ressources et le placement sont requis selon le kind.

## Placement

### LXC

```yaml
placement:
  cluster: homelab
  hypervisor: daisy
  platform: proxmox
  ctid: 132
  template:
    host: seedling
    ctid: 106
    source_node: crocus
  clone: full
  storage: local-zfs
```

Un `proxmox-lxc` exige `ctid` et interdit `vmid`. Il déclare exactement une source de création :

- `template` pour un clone LXC existant, avec `clone: full|linked` ;
- `os_template` pour une archive `vztmpl` node-local, avec `clone: none`.

Pour les petits CT Daisy dont le disque est inférieur aux 100 Gio de Seedling, la reconstruction utilise une archive Debian versionnée afin d'éviter un faux contrat de clone impossible à réduire :

```yaml
placement:
  cluster: homelab
  hypervisor: daisy
  platform: proxmox
  ctid: 121
  os_template: local:vztmpl/debian-12-standard_12.12-1_amd64.tar.zst
  clone: none
  storage: local-zfs
```

### Configuration LXC

Un host `proxmox-lxc` déclare aussi les réglages nécessaires à une reconstruction fidèle :

```yaml
lxc:
  unprivileged: true
  features:
    nesting: true
  devices:
    tun: true
  network:
    bridge: vmbr0
    ipv4: dhcp
  onboot: true
  protection: false
  expected_state: running
  tags:
    - app
    - daisy
    - memos
    - violet
```

`unprivileged`, le stockage/rootfs et le réseau sont vérifiés mais ne sont pas modifiés à chaud lorsqu'une correction risquerait de casser le CT. Le provisioning échoue alors avec une demande de reconstruction ou d'opération dédiée. Les ressources, features, tags, `onboot`, `protection` et le device tun sont convergés par l'entrypoint explicite.

`expected_state` vaut `running` par défaut lorsqu'il est absent. La valeur explicite `stopped` permet de modéliser un CT volontairement en pause : le mode `check` vérifie alors Proxmox sans contacter le nœud Tailscale hors ligne, et un `apply` explicite laisse le CT arrêté.

### QEMU

```yaml
placement:
  cluster: homelab
  hypervisor: muscari
  platform: proxmox
  vmid: 100
  clone: none
  storage: local-lvm
```

Un `proxmox-qemu` exige `vmid` et interdit `ctid`.

Le démarrage automatique d'une VM peut être déclaré explicitement :

```yaml
qemu:
  onboot: true
```

`spec.qemu` est optionnel et réservé à `proxmox-qemu`. Son absence signifie
« non modélisé », pas `false`. La réconciliation détecte la dérive des valeurs
explicites. Pour LXC, le champ existant reste `spec.lxc.onboot`.

La convergence ciblée de ce seul réglage utilise :

```bash
just guest-onboot <host>                    # dry-run offline
just guest-onboot <host> check              # read-only
just guest-onboot <host> apply <host>:<id>   # après autorisation
```

Ce helper dérive la cible de l'inventaire, refuse les templates, guests verrouillés
ou arrêtés, utilise le digest Proxmox contre les écritures concurrentes et vérifie
que tous les autres paramètres et l'uptime sont préservés. Il ne change ni
`protection`, ni l'ordre de boot, ni l'état d'alimentation. Les reçus hors Git
(`~/.local/state/infra/guest-onboot/`, mode 0600) ne contiennent aucune configuration
VM brute pouvant exposer les secrets cloud-init. Après une réponse incertaine,
relire l'état et comparer le reçu avant toute nouvelle opération ; ne pas rejouer
l'apply automatiquement.

### Node Proxmox

```yaml
placement:
  cluster: homelab
  platform: proxmox
  location: home
```

Un node ne possède pas d'hyperviseur parent, de VMID ou de CTID.

### Template

```yaml
kind: template
metadata:
  lifecycle: template
spec:
  placement:
    cluster: homelab
    hypervisor: crocus
    platform: proxmox
    guest_type: lxc
    ctid: 106
```

`guest_type: lxc` exige `ctid`. `guest_type: qemu` exige `vmid`. Les workloads d'un template doivent être vides.

## Ressources

```yaml
resources:
  architecture: amd64
  cores: 2
  memory_mb: 2048
  swap_mb: 2048
  disk_gb: 100
  storage: local-zfs
```

`architecture` est toujours obligatoire lorsque `resources` est présent. Valeurs initiales :

```text
amd64
arm64
armv7
x86
unknown
```

Ces données décrivent la configuration désirée ou la capacité stable. Les mesures live comme la RAM utilisée ou l'espace disponible n'appartiennent pas à l'inventaire.

## Système d'exploitation

L'OS est distinct du support d'exécution. Une VM NixOS reste `kind: proxmox-qemu` : `spec.os` indique qu'elle exécute NixOS.

```yaml
os:
  family: linux
  distribution: nixos
  configuration:
    mode: nixos-flake
    source: configuration.nix
    flake_attribute: nixosConfigurations.magnolia
```

Familles v1 :

```text
linux
darwin
android
ios
other
```

Modes de configuration :

```text
nixos-flake
nix-darwin-flake
scripts
image
external
```

Les modes Nix exigent `source` et `flake_attribute`. `nixos-flake` impose `family: linux`, `distribution: nixos` et un attribut `nixosConfigurations.*`. `nix-darwin-flake` impose `family: darwin`, `distribution: macos` et un attribut `darwinConfigurations.*`. Le mode `scripts` exige un chemin source. `image` et `external` restent volontairement minimaux.

Exemple Debian géré par scripts :

```yaml
os:
  family: linux
  distribution: debian
  release: "12"
  configuration:
    mode: scripts
    source: scripts/apply.sh
```

## Identité

```yaml
identity:
  hostname: anemone
  tailscale_name: anemone
  tailscale_dns: host.tailnet.example
```

L'inventaire enregistre les identités attendues, pas l'adresse IP observée. Les IP LAN, Tailscale, uptime et états online/offline seront produits par la réconciliation read-only de #593.

## Accès

```yaml
access:
  ssh: tailscale-only
  administrators:
    - jeremiealcaraz
```

Valeurs SSH autorisées :

```text
tailscale-only
lan-only
public-key-only
disabled
manual
```

Ce champ exprime la frontière d'administration attendue. Il ne contient aucune clé ou credential. Lorsque `ssh: tailscale-only`, `identity.tailscale_name` est obligatoire afin que le host puisse être réconcilié.

## Workloads

```yaml
workloads:
  - name: mimifit
    source: services/mimifit
    runtime: native-systemd
    code_source: deployed
    ports:
      pocketbase: 8090
    data_paths:
      - /var/lib/mimifit
```

`source` est relatif au dossier du host et ne peut pas être absolu ou contenir `..`.

Runtimes v1 :

```text
native-systemd
native-launchd
process-compose
podman
nerdctl
nixos-service
nix-darwin-service
external
none
```

`code_source` est obligatoire : `remote` (checkout Git canonique sur le host, défaut des workspaces de dev), `mutagen` (édition sur le poste de dev et miroir Mutagen), `sync` (copie depuis le poste par un autre outil), `local` (développement directement sur le host), `deployed` (pas de workspace identifié) ou `unknown` (à vérifier). Politique : [code-source-models.md](../code-source-models.md) ; matrice générée : `hosts/code-sources.md`.

`data_paths` décrit les chemins persistants dans la machine. Il s'agit volontairement de chemins absolus runtime, contrairement aux chemins source du repo.

Les index transverses doivent être dérivés de ces champs. Par exemple, l'index Daisy sélectionne les inventaires `proxmox-lxc` actifs dont `spec.placement.hypervisor` vaut `daisy`, puis associe chaque `workloads[].name` à `metadata.name` et `workloads[].source`. Un doublon ou un chemin absent échoue fail-closed ; aucun mapping parallèle n'est versionné.

## Dépendances applicatives

L'extension optionnelle `spec.workloads[].dependencies` conserve l'API v1. Elle appartient au **consommateur** ; son identité est `metadata.name/workloads[].name`. Aucune table centrale manuelle ne doit la doubler.

```yaml
dependencies:
  coverage: partial
  notes: Clover confirmé ; Telegram externe à cet inventaire.
  evidence: [services/pi-telegram-channel/README.md]
  services:
    - target: clover/cliproxyapi
      purpose: Modèles IA du worker
      evidence: [services/pi-telegram-channel/README.md]
```

### Couverture et périmètre

- Champ absent : **non examiné**, compatible avec les anciens inventaires v1, jamais « aucune dépendance ».
- `unreviewed` : revue non faite ; `services` doit être vide, `evidence` peut être vide. C'est le défaut explicite des scaffolds, pas une certification.
- `partial` : revue commencée, au moins une preuve documentaire de revue ; notes obligatoires décrivant les inconnues, providers externes ou workloads absents. Les relations confirmées peuvent être présentes même si l'inventaire n'est pas exhaustif.
- `reviewed` : revue achevée dans le périmètre applicatif décrit par les notes, preuves obligatoires. `services: []` signifie **examiné sans dépendance à un autre workload** ; une liste non vide signifie **examiné avec dépendances**. Ne pas utiliser cet état lorsque des dépendances applicatives restent non identifiées.

Le périmètre est celui des appels/consommations de **workloads applicatifs déclarés**, pas de toutes les capacités d'une machine. DNS, Tailscale, SSH, hyperviseur, packages, chemins et processus internes au même workload ne deviennent pas artificiellement des fournisseurs. Par exemple, un controller Mutagen utilise SSH vers un host mais ne dépend pas de l'API de l'application qu'il réplique ; l'application conserve sa dernière réplique sans dépendre du controller.

Pour un SaaS/provider externe ou un service non modélisé, conserver `partial` et préciser la limite dans `notes` plutôt que créer une cible fictive. Une vraie nouvelle identité exige d'abord une déclaration dans le bon inventaire. Un host sans workload déclaré ne prouve pas qu'il n'exécute aucun service.

### Relations et preuves

- Sens unique **consommateur → fournisseur**, distinct de l'hébergement et du placement.
- Une cible unique par consommateur ; regrouper les usages dans `purpose` et les preuves dans `evidence`.
- Les références locales entre workloads différents sont valides. L'auto-référence à la même identité est refusée : ses processus restent internes au workload.
- Les cycles entre workloads sont autorisés : ces liens ne sont **ni un ordonnanceur de boot, ni un plan de déploiement/restauration**.
- Un workload retiré reste une identité résoluble tant qu'il est déclaré. Ses liens sont documentaires/historiques, pas une preuve de disponibilité. Ne pas migrer automatiquement les anciennes relations vers un remplaçant.
- Preuves : chemins relatifs au host ou `repo://` relatifs au dépôt, sans traversée hors du dépôt ni symlink sortant. Fichiers existants non secrets `.md`, `.nix`, `.json`, `.service`, `.template` ou `Caddyfile`. Aucun environnement privé, manifest de secrets ou état applicatif ; seul un `*.env.template` placeholder-only est admissible. Le validateur vérifie le chemin et le type, **pas la vérité de son contenu** : revue humaine obligatoire.

### Maintenance et migration

1. Lire README, runbook et déclarations publiques du workload ; confirmer les appels, pas simplement la présence d'un bucket ou d'un port.
2. À chaque ajout/changement, déclarer les liens prouvés, leur usage, leurs preuves et la couverture réelle. Documenter les cas non résolus dans `notes`.
3. Avant déplacement/renommage/retrait, rechercher les `dependencies.services[].target` entrants dans **tous** les inventaires ; adapter les consommateurs ou bloquer le retrait. Un déplacement de dossier nécessite aussi la révision des chemins de preuves.
4. Exécuter `just inventory-validate --strict` (résolution globale, doublons, preuves), puis `just fleet-index-generate` et `just fleet-index-check`.
5. Examiner `hosts/dependencies.md` : bilan dérivé de tous les hosts/workloads, avec notes de couverture ; `hosts/fleet.json` conserve les preuves et usages sans secret. Un champ absent y est projeté `unreviewed`, jamais `reviewed`.
6. Exécuter les guardrails offline. Les anciens inventaires sans le champ restent valides ; le test de migration vérifie que tous les workloads de la flotte actuelle sont explicitement couverts. Les nouveaux scaffolds restent inconnus jusqu'à une vraie revue.

La revue initiale #852 a vérifié les cinq relations historiques Atlas et élargi les liens documentés. Ses limites sont dans les notes des inventaires et le bilan généré : elles demandent acceptation en revue, pas un accès runtime ou aux secrets. Le consommateur Atlas est livré séparément (#3).

## Backup

```yaml
backup:
  required: true
  configured: false
```

Un backup requis mais non encore configuré reste représentable. Cela rend le manque explicite sans fabriquer une fausse conformité.

Quand `configured: true`, le schéma exige une stratégie et un runbook de restauration :

```yaml
backup:
  required: true
  configured: true
  strategy: restic
  source: backups/mimifit
  restore_runbook: services/mimifit/backup/README.md
  configuration: services/mimifit/backup/config.yaml
```

`configuration` référence la déclaration machine-readable utilisée pour converger le backup. Pour les CT Daisy Restic, elle contient uniquement le chemin runtime, le nom du repository et le calendrier ; le mot de passe et les credentials rclone restent hors Git.

Stratégies initiales :

```text
restic
native
snapshot
declarative-rebuild
external
none
```

## Secrets

```yaml
secrets:
  required: true
  provider: sops
  manifest: repo://hosts/anemone/services/mimifit/secrets/mimifit.yaml
```

L'inventaire référence uniquement la source ou le manifeste. Il ne contient jamais :

- token ;
- mot de passe ;
- auth key Tailscale ;
- clé privée ;
- valeur d'environnement sensible.

Providers v1 :

```text
sops
one-password
runtime-env
none
```

Le validateur impose la colocalisation : un manifest propre au host doit rester sous `hosts/<name>/secrets/`, et un manifest propre à un workload sous le `source` exact d'un workload déclaré, par exemple `hosts/<name>/services/<workload>/secrets/`. Un autre dossier `services/<nom>/secrets/` existant mais non déclaré est refusé. Seul un provider `sops` peut référencer `repo://secrets/common.yaml` hors du tree du propriétaire. Un template `one-password` (`.env.tpl`) ne contient que des références `op://` : il peut vivre n'importe où sous `hosts/<name>/`, à côté du code qui le consomme.

Contrats provider-specific :

```yaml
# Secret chiffré durable
secrets:
  required: true
  provider: sops
  manifest: repo://hosts/daisy/secrets/daisy.yaml

# Fichier runtime hors Git
secrets:
  required: true
  provider: runtime-env
  manifest: services/dashboard/secrets/dashboard.yaml.example
  documentation: services/dashboard/secrets/README.md

# 1Password via just env (op inject)
secrets:
  required: true
  provider: one-password
  manifest: services/dashboard/.env.tpl
```

Un README ne satisfait jamais `manifest`. `runtime-env` utilise un `.yaml.example` machine-readable plus une documentation `.md`. `one-password` désigne le template `.env.tpl` (ou `.env.<nom>.tpl`) versionné que la recette `just env` rend avec `op inject` (norme secrets des repos) ; le validateur exige au moins une référence et uniquement des références `op://agents/…`, jamais `Personal`. La documentation y est facultative. `none` interdit `manifest` et `documentation`.

### Plusieurs providers

Quand les secrets d'un host viennent de plusieurs sources, la liste `providers` remplace `provider`/`manifest` (les deux formes sont exclusives ; la forme simple reste valide) :

```yaml
secrets:
  required: true
  providers:
    - provider: sops
      manifest: repo://hosts/marigold/secrets/marigold.yaml
    - provider: one-password
      manifest: repo://hosts/marigold/backups/marigold-essentials/.env.tpl
```

Chaque entrée suit les mêmes contrats que la forme simple, `none` y est interdit, et une même paire provider + manifest ne peut apparaître qu'une fois (deux templates `one-password` distincts restent possibles). `required` vaut alors `true`. Les outils lisent les deux formes avec `secret_sources()` (validateur) et `secret_providers()` (matrice de certification). Le schéma bloque également les propriétés non déclarées et les commandes shell libres.

## Références de chemins

Deux formes sont autorisées.

### Chemin relatif au host

```yaml
entrypoint: scripts/check.sh
source: services/mimifit
runbook: runbook.md
```

Ces chemins sont résolus depuis `hosts/<name>/`.

### Chemin relatif à la racine du repo

```yaml
manifest: repo://hosts/anemone/secrets/anemone.yaml
entrypoint: repo://scripts/rebuild-all.sh
```

Le préfixe `repo://` évite les chemins `../../` ambigus. Les chemins absolus et toutes les traversées `..`, y compris `repo://../...`, sont refusés.

## Notion Machines

```yaml
notion:
  database: Machines
  page_id: 3a345368-aa31-8173-a17a-cdbaa97bee3b
```

`page_id` est l'identifiant stable. Depuis #594, les hosts synchronisés possèdent un binding unique et accessible. Un host qui n'a pas encore de page omet entièrement `spec.notion` jusqu'à la synchronisation : l'UUID nul `00000000-0000-0000-0000-000000000000` et les autres placeholders ne sont jamais des bindings valides. `just inventory-notion-check` compare en lecture seule la vue Machines avec Git ; `just inventory-notion-sync` produit un plan dry-run, et l'apply exige `Machines:<plan-hash>`.

Le synchroniseur gère uniquement `name`, `description`, `environment`, `status`, `type`, `nature`, `architecture`, `size_disk`, `vmid`, `tags` et `parent`. Les propriétés observées ou éditoriales comme les IP, applications, services, rôles, dossiers et SOP restent intactes. Les pages orphelines sont signalées mais ne sont jamais supprimées, archivées, déplacées ou réutilisées implicitement.

## Management et reproductibilité

La reproductibilité fait partie du contrat d'inventaire. Une machine doit indiquer comment la vérifier et comment la reconstruire.

```yaml
management:
  controller: marigold

  provisioning:
    entrypoint: scripts/provision.sh
    command: just anemone-provision
    provider: pve-ct-provider
    supports_dry_run: true
    idempotent: true
    requires_confirmation: true

  apply:
    entrypoint: scripts/apply.sh
    command: just anemone-apply
    provider: shell-scripts
    supports_dry_run: true
    idempotent: true
    requires_confirmation: true

  check:
    entrypoint: scripts/check.sh
    command: just anemone-check
    provider: shell-scripts
    read_only: true

  reconstruction:
    runbook: runbook.md
    restore_required: true
    restore_documentation: services/mimifit/backup/README.md
    sequence:
      - provision
      - apply
      - restore
      - check

  destruction:
    policy: explicit-user-approval
    automated: false
```

### Provisioning

Crée ou converge la frontière machine : VM/LXC, ressources, réseau, disque et template. Son `provider` décrit l'outil d'exécution, par exemple `pve-ct-provider`.

### Apply

Converge le contenu d'une machine existante : paquets, fichiers, unités systemd, permissions et configuration applicative. Son `provider` peut être `nixos-rebuild`, `darwin-rebuild` ou `shell-scripts`.

`placement.platform` et `management.*.provider` ont des responsabilités différentes : la première valeur décrit le support (`proxmox`), la seconde l'outil utilisé pour converger.

### Check

Doit être read-only. Le schéma impose :

```yaml
read_only: true
```

### Reconstruction

Décrit l'ordre nécessaire pour revenir d'une machine perdue à un service validé :

```text
provision → apply → restore → check
```

Si `restore_required: true`, le schéma exige :

- `restore_documentation` ;
- l'étape `restore` dans `sequence`.

Toute séquence doit contenir `check`.

### Destruction

La destruction n'expose volontairement aucune commande exécutable :

```yaml
destruction:
  policy: explicit-user-approval
  automated: false
```

Le contrat interdit ainsi de présenter la suppression comme une étape normale de convergence.

### Commandes autorisées

`command` est une interface stable sous forme de target `just` :

```yaml
command: just anemone-check
```

Les affectations d'environnement, pipes, substitutions shell et commandes arbitraires ne passent pas le pattern v1. Les paramètres simples restent autorisés :

```yaml
command: just host-check anemone
```

## État désiré contre état observé

### Dans l'inventaire

```yaml
metadata:
  lifecycle: active
  environment: production

spec:
  placement:
    platform: proxmox
    hypervisor: daisy
    ctid: 132
```

### Hors inventaire

```yaml
status: running
current_ip: 192.0.2.10
uptime: 123456
memory_used_mb: 512
available_observed: 957GiB
```

Ces observations vieillissent immédiatement. Elles doivent être générées depuis Proxmox, Tailscale et les checks plutôt que maintenues en double dans Git.

Un futur champ comme `desired_power_state` pourra être ajouté dans une version compatible si un besoin déclaratif réel est confirmé. Il ne doit pas être confondu avec une observation.

## Responsabilités du JSON Schema et du validateur

### Vérifié par le schéma v1

- types et valeurs autorisées ;
- champs obligatoires ;
- propriétés inconnues ;
- séparation lifecycle/environment ;
- OS et mode de configuration ;
- contraintes LXC/QEMU/template ;
- chemins absolus ou traversées `..` ;
- forme des commandes `just` ;
- check read-only ;
- destruction non automatisée ;
- documentation de restore obligatoire quand nécessaire.

### Vérifié plus tard par #586

Le JSON Schema ne peut pas vérifier seul :

- que `metadata.name` correspond au dossier `hosts/<name>/` ;
- que le parent/hyperviseur possède un inventaire ;
- que `(cluster, VMID)` est unique ;
- que les chemins référencés existent ;
- que les targets `just` existent ;
- que les scripts déclarés sont réellement read-only ou idempotents ;
- que le page ID Notion est unique et accessible ;
- qu'aucune valeur sensible n'est cachée dans une chaîne autorisée ;
- que Proxmox et Tailscale correspondent à la spec.

Ces contrôles cross-file et live appartiennent respectivement à #586, #593 et #594.

## Validation locale

### Contrat JSON Schema

```bash
just inventory-schema-check
```

Cette commande valide le métaschéma, les six exemples positifs et quatorze régressions négatives. `uvx` utilise `check-jsonschema` de manière éphémère ; aucun package Python n'est ajouté au repo.

### Inventaires du repository

```bash
just inventory-validate
```

Le validateur découvre uniquement les déclarations first-class `hosts/*/inventory.yaml`. Il applique :

- le schéma v1 ;
- l'égalité dossier / `metadata.name` ;
- l'existence du controller de management ;
- l'existence et le kind des hyperviseurs ;
- l'unicité `(cluster, VMID/CTID)` ;
- la cohérence des références de templates ;
- l'existence des chemins host-relative et `repo://` ;
- l'existence des targets `just` ;
- l'unicité des pages Notion ;
- le refus de clés sensibles inline.

Les inventaires historiques et imbriqués produisaient les warnings suivants pendant la période de compatibilité :

```text
WARN LEGACY_INVENTORY
WARN NESTED_INVENTORY
```

Un host v1 peut temporairement référencer un parent, controller ou template qui possède déjà un dossier `hosts/<name>/` mais pas encore d'inventaire v1. Le mode normal émet `WARN UNMIGRATED_RELATION` afin de permettre une migration host par host. Le mode strict exige que toute la relation soit v1. Depuis #592, les 41 inventaires first-class passent le mode strict avec `legacy=0`, `warn=0` et `fail=0`.

Le mode strict transforme ces warnings en erreurs :

```bash
just inventory-validate --strict
```

Le validateur est read-only et ne contacte ni Proxmox, ni Tailscale, ni Notion.

### Tests du validateur

```bash
just inventory-validator-test
```

Les tests construisent un fleet fixture temporaire de six kinds, puis vérifient les collisions d'identité, controllers ou parents invalides, relations temporairement non migrées, templates absents, chemins et targets manquants, pages Notion dupliquées, clés sensibles et modes legacy/strict.

Les fichiers `docs/reference/inventory/examples/*.yaml` restent des exemples de forme. Ils ne subissent pas les checks d'existence cross-file et ne sont pas traités comme des hosts déployés.

## Index et réconciliation de flotte

Les vues globales sont dérivées, jamais maintenues comme une seconde source de vérité :

```bash
just fleet-index-generate       # écrit hosts/README.md, hosts/fleet.json et hosts/dependencies.md
just fleet-index-check          # vérifie une génération sans diff
just fleet-reconciliation-test  # fixtures offline
just fleet-reconcile            # Proxmox + Tailscale read-only
```

`hosts/fleet.json` contient uniquement des données désirées non secrètes issues des inventaires. Le rapport live est écrit hors Git sous `${XDG_STATE_HOME:-~/.local/state}/infra/fleet-reconciliation/` par défaut.

La réconciliation classe chaque constat en `OK`, `DRIFT`, `OBSERVED`, `ALLOWLISTED` ou `FAIL`. Les réglages critiques non modélisés restent `OBSERVED`; ils ne deviennent jamais implicitement désirés. Les exceptions exactes et motivées vivent dans `scripts/inventory/reconciliation-exceptions.json` et référencent une issue de suivi.

## Guardrails continus

La commande offline canonique est :

```bash
just inventory-guardrails
```

Elle est exécutée par `.gitea/workflows/inventory-guardrails.yml` sur les PR et pushes pertinents. Elle agrège schéma, validation stricte, skeleton, génération sans diff, fixtures de réconciliation et Notion, contrats de secrets, promotions Daisy, sécurité LXC/QEMU et chemins obsolètes. Elle ne contacte ni SSH, ni Proxmox, ni Tailscale, ni Notion et n'exécute aucune commande Nix.

Les violations volontaires de fixtures prouvent notamment le refus d'un index périmé, d'un chemin `hosts/daisy/apps/<app>` actif et d'un check runtime mutatif. Voir `docs/reference/inventory/ci-guardrails.md`.

## Exemples disponibles

| Fichier | Kind représenté |
|---|---|
| `examples/proxmox-lxc.yaml` | Anemone |
| `examples/proxmox-qemu.yaml` | Magnolia |
| `examples/proxmox-node.yaml` | Daisy |
| `examples/physical.yaml` | Marigold |
| `examples/template.yaml` | Seedling |
| `examples/external-device.yaml` | Orchid |

Ces fichiers illustrent le contrat cible. Les inventaires déployés sous `hosts/` sont désormais tous au format v1 ; les exemples restent volontairement génériques.

## Compatibilité et migration

Le schéma a d'abord été ajouté parallèlement aux inventaires existants par #585, puis déployé progressivement.

Ordre réalisé et restant :

1. construire le validateur et les fixtures dans #586 ;
2. ajouter les helpers de scaffold dans #587 ;
3. migrer Anemone comme pilote dans #588 ;
4. migrer Daisy puis les autres hosts par vagues ;
5. supprimer le dernier format legacy dans #592 après validation stricte complète ;
6. faire converger les dossiers vers le skeleton kind-aware dans #612 avant l'index global.

## Skeleton kind-aware

Le layout est vérifié indépendamment du JSON Schema par `scripts/inventory/check-host-skeleton.py` :

```bash
just host-skeleton-check
just host-skeleton-test
```

Le linter exige `inventory.yaml` et `README.md` pour chaque host, ainsi qu'un `runbook.md` pour les lifecycle `active` et `template`. Il impose `services/<workload-name>` comme source de chaque workload, vérifie les entrypoints exécutables, refuse les capacités vides et bloque les checks purement statiques sur une frontière runtime opérable.

Les fichiers Nix restent kind-aware : `configuration.nix` n'est valide que pour `nixos-flake` ou `nix-darwin-flake`, et `hardware-configuration.nix` uniquement pour NixOS. Debian, Ubuntu, Proxmox et les appareils externes ne reçoivent aucun fichier Nix artificiel.

Les checks génériques de `scripts/inventory/check-host-runtime.sh` sont strictement read-only : ils interrogent Proxmox par node/VMID/CTID ou confirment l'identité d'un host physique. Un appareil externe conserve son checker spécifique. Les lifecycle `retired` et `missing` documentent explicitement leur frontière externe au lieu de simuler une disponibilité.

Une évolution compatible peut enrichir v1 sans casser les propriétés existantes. Une modification incompatible devra utiliser une nouvelle `api_version` et fournir une migration explicite.
