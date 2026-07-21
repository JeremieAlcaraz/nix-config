# Audit de la flotte infra — 2026-07-20

> Mise à jour du 2026-07-21 : Whitelily a ensuite été arrêtée puis déprovisionnée dans #609. Les lignes ci-dessous décrivent l'état observé au moment de l'audit et restent conservées comme preuve historique.

Issue : [#584 — Audit the managed machine fleet and record inventory gaps](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/584)

Epic : [#583 — Standardize declarative host inventory across the infra fleet](http://host.tailnet.example:3000/jeremiealcaraz/infra/issues/583)

## Objectif

Établir une photographie vérifiable de la flotte avant de définir le schéma d'inventaire `infra.jeremiealcaraz.com/v1` et avant de déplacer les déclarations des CT Daisy.

Cet audit répond à quatre questions :

1. quelles machines existent réellement ;
2. où elles sont représentées dans le repo ;
3. si leurs identités Proxmox, Tailscale et Notion concordent ;
4. quelle action déclarative doit être prise sans modifier le runtime.

## Périmètre et sécurité

Inspection réalisée le 2026-07-20 depuis `marigold`.

Sources consultées :

- dossiers `hosts/*` et inventaires YAML du repo ;
- `flake.nix` pour les configurations NixOS et nix-darwin ;
- API Proxmox en lecture seule via `pvesh get /cluster/resources` et `/nodes` ;
- `tailscale status --json` local en lecture seule ;
- data source Notion `machine (dB)` (`1a845368-aa31-80b3-b5bc-000bfbde5938`) via une requête read-only ;
- inventaires transverses existants sous `ops/proxmox/`.

Aucune action n'a été effectuée sur :

- l'état ou la configuration des CT/VM ;
- les services systemd ou les workloads ;
- les données applicatives ;
- les identités Proxmox, OS ou Tailscale ;
- Tailscale Serve ;
- les pages Notion Machines.

## Résumé exécutif

### État observé

| Source | Résultat |
|---|---:|
| Nodes Proxmox online | 4 |
| Ressources Proxmox | 33 |
| QEMU | 10 |
| LXC | 23 |
| Ressources running | 28 |
| Ressources stopped | 5 |
| Templates Proxmox | 3 |
| Dossiers top-level `hosts/<name>/` | 23 |
| Inventaires top-level `hosts/*/inventory.yaml` | 13 |
| Configurations NixOS/nix-darwin sans inventaire | 7 |
| CT Daisy sans dossier host first-class | 13 |
| Entrées Notion Machines | 41 |
| Nœuds Tailscale nommés visibles | 36 |
| Nœuds Tailscale online | 33 |
| Nœuds Tailscale offline | 3 |

### Principaux constats

1. **Le modèle Crocus et le modèle Daisy divergeaient au moment de l'audit.** Ce constat historique a été résolu par #588, #589, #590 et #591 : les 13 guests Daisy sont first-class et l'index app→host est dérivé de leurs inventaires v1.
2. **Anemone existe bien comme machine indépendante.** CT132 est running sur Daisy, online dans Tailscale et présent dans Notion, mais absent de `hosts/anemone/`.
3. **Aucun guest QEMU actif n'a encore d'inventaire YAML v1-compatible.** Les sept guests actifs ont un dossier repo, mais pas de `inventory.yaml`.
4. **Deux nodes Proxmox sont absents du tree.** `iris` et `muscari` existent live, dans Tailscale et Notion, mais pas sous `hosts/`.
5. **Notion contient des erreurs d'identité importantes.** `bellflower` et `carnation` ont des VMID/IP croisés ou hérités de l'ancien bridge ; les templates NixOS sont dupliqués avec un VMID erroné.
6. **Gardenia dérive du déclaratif.** Le repo et Notion l'indiquent running/active, tandis que Proxmox le montre stopped et Tailscale offline.
7. **Tulip manque dans Notion.** CT130 est running et online, mais n'a aucune entrée Machines.
8. **Le type Notion des LXC n'est pas fiable.** 21 des 22 LXC présents dans Notion sont typés `server`; seul `anemone` est typé `container:lxc`.
9. **Un ancien node Tailscale subsiste.** `tmp-gmessages-bridge` est offline depuis le 2026-07-05 et ne correspond plus à une ressource Proxmox actuelle.
10. **`rhizanthella` est orphelin.** Notion le marque active avec parent Crocus, mais il est absent du repo, de Proxmox et de Tailscale.

> Mise à jour #592 : les écarts d'inventaire statique décrits ci-dessous ont été normalisés en v1 le 2026-07-21. Le résultat, les classifications et les exceptions runtime sont consignés dans [`FLEET-NORMALIZATION-2026-07-21.md`](./FLEET-NORMALIZATION-2026-07-21.md). Les tableaux suivants restent l'observation historique de l'audit initial.

## Nodes Proxmox

| Node | Proxmox | Tailscale | Notion | Repo | Inventaire | Décision proposée |
|---|---|---|---|---|---|---|
| `crocus` | online | online | active | `hosts/crocus/` partiel | absent | compléter comme `proxmox-node` |
| `daisy` | online | online | active | `hosts/daisy/` | présent, ancien format | migrer vers v1 et retirer les détails guests |
| `iris` | online | online | active | absent | absent | créer `hosts/iris/` |
| `muscari` | online | online | active | absent | absent | créer `hosts/muscari/` |

`crocus` ne possède actuellement qu'un `runbook.md` au niveau host. `daisy` est le seul node Proxmox disposant d'un inventaire top-level, mais ce fichier mélange identité de l'hyperviseur et inventaire détaillé de ses guests.

## Guests QEMU et templates

| ID | Nom | Parent | Runtime | Repo host | Inventaire | Tailscale | Notion |
|---:|---|---|---|---|---|---|---|
| 100 | `magnolia` | `muscari` | running | oui | non | `192.0.2.20` online | active / VMID 100 |
| 101 | `template-minimal-nixos` | `muscari` | stopped template | non | non | — | entrée correspondante invalide |
| 102 | `whitelily` | `muscari` | running | oui | non | `192.0.2.20` online | active / VMID 102 |
| 103 | `mimosa` | `iris` | running | oui | non | `192.0.2.20` online | active / VMID 103 |
| 104 | `template-minimal-nixos` | `crocus` | stopped template | non | non | — | entrée correspondante invalide |
| 105 | `dandelion` | `muscari` | running | oui | non | `192.0.2.20` online | active / VMID 105 |
| 107 | `hawthorn` | `crocus` | running | oui | non | `192.0.2.20` online | active / VMID 107 |
| 108 | `myosotis` | `crocus` | running | oui | non | `192.0.2.20` online | active / VMID 108 |
| 111 | `ubuntu-vm-config` | `crocus` | stopped | non | non | — | absent |
| 133 | `acacia` | `crocus` | running | oui, scaffold incomplet | non | `192.0.2.20` online | active / VMID 133 |

Les guests QEMU actifs sont présents dans le tree, généralement via `configuration.nix` ou Packer, mais aucun ne possède encore le contrat d'inventaire commun. `acacia` ne possède ni `README.md` top-level ni inventaire : sa documentation est actuellement limitée à `hosts/acacia/packer/`.

Les deux templates live s'appellent tous les deux `template-minimal-nixos`, ce qui implique que l'identité canonique devra inclure le parent ou une autre clé stable en plus du nom d'affichage.

> Résolution #599 : les identités canoniques retenues sont `edelweiss` pour Muscari/VMID 101 et `verbena` pour Crocus/VMID 104. Les inventaires first-class existent sous `hosts/edelweiss/` et `hosts/verbena/`; le rôle commun est porté par le tag `nixos-minimal-template`, sans champ alias `runtime_name`. L'apply explicitement approuvé a été exécuté le 2026-07-21 : les deux objets Proxmox portent désormais ces noms, restent stopped avec `template: 1`, bootent sur `scsi0;net0` et n'ont plus d'ISO attachée. Le tableau ci-dessus conserve l'observation historique de l'audit initial.

## LXC Crocus

| ID | Nom | Runtime | Repo host | Inventaire | Tailscale | Notion |
|---:|---|---|---|---|---|---|
| 106 | `seedling` | stopped template | oui | oui | non attendu | template / VMID 106 |
| 110 | `calendula` | running | oui | oui | `192.0.2.20` online | active / VMID 110 |
| 112 | `aster` | running | oui | oui | `192.0.2.20` online | active / VMID 112 |
| 113 | `hyacinth` | running | oui | oui | `192.0.2.20` online | active / VMID 113 |
| 114 | `camellia` | running | oui | oui | `192.0.2.20` online | active / VMID 114 |
| 115 | `clover` | running | oui | oui | `192.0.2.20` online | active / VMID 115 |
| 116 | `bellflower` | running | oui | oui | `192.0.2.20` online | **VMID 119 erroné** |
| 117 | `fuchsia` | running | oui | oui | `192.0.2.20` online | active / VMID 117 |
| 118 | `larkspur` | running | oui | oui | `192.0.2.20` online | active / VMID 118 |
| 119 | `carnation` | running | oui | oui | `192.0.2.20` online | **VMID 116 et IP obsolète erronés** |

### Foxglove

`hosts/foxglove/inventory.yaml` et Notion déclarent CT109 inactive/stopped, mais CT109 est absent du cluster Proxmox. Cette dérive est déjà documentée dans `ops/proxmox/crocus-lxc-inventory.md`.

Décision proposée : conserver temporairement `foxglove` avec un lifecycle `archived` ou `missing`, sans essayer de démarrer ou recréer CT109 dans cet epic.

### Erreur Bellflower/Carnation dans Notion

État live fiable :

| Nom | CTID | IP Tailscale actuelle |
|---|---:|---|
| `bellflower` | 116 | `192.0.2.20` |
| `carnation` | 119 | `192.0.2.20` |

État Notion observé :

| Entrée | VMID Notion | IP Notion | Interprétation |
|---|---:|---|---|
| `bellflower` | 119 | `192.0.2.20` | données actuelles de Carnation |
| `carnation` | 116 | `192.0.2.20` | ancien `tmp-gmessages-bridge` |

La correction doit être réalisée dans l'issue Notion dédiée, avec dry-run et sans suppression implicite.

## LXC Daisy

| ID | Nom | Workload | Runtime | Repo host | Tailscale | Notion | Décision proposée |
|---:|---|---|---|---|---|---|---|
| 120 | `lotus` | Garage | running | absent, nested Daisy | online | active / 120 | promouvoir, exception stateful |
| 121 | `violet` | Memos | running | absent, nested Daisy | online | active / 121 | promouvoir |
| 122 | `zinnia` | Inspiration | running | absent, nested Daisy | online | active / 122 | promouvoir |
| 123 | `dahlia` | Imagia | running | absent, nested Daisy | online | active / 123 | promouvoir |
| 124 | `peony` | Brand | running | absent, nested Daisy | online | active / 124 | promouvoir |
| 125 | `freesia` | Dashboard | running | absent, nested Daisy | online | active / 125 | promouvoir, exception containerisée |
| 126 | `gardenia` | Twenty | **stopped** | absent, nested Daisy | **offline** | **active / 126** | promouvoir puis traiter la dérive séparément |
| 127 | `cosmos` | OSS | running | absent, nested Daisy | online | active / 127 | promouvoir |
| 128 | `azalea` | Content | running | absent, nested Daisy | online | active / 128 | promouvoir |
| 129 | `lily` | Documents | running | absent, nested Daisy | online | active / 129 | promouvoir |
| 130 | `tulip` | Gitea runner | running | absent, nested Daisy | online | **absent** | promouvoir et créer l'entrée Notion |
| 131 | `primrose` | cal-worker | running | absent, nested Daisy | online | active / 131 | promouvoir |
| 132 | `anemone` | MimiFit | running | absent, nested Daisy | online | active / 132 | pilote de promotion #588 |

### Représentation actuelle

Les faits concernant ces CT sont centralisés dans :

```text
hosts/daisy/inventory.yaml
```

Les workloads sont rangés dans :

```text
hosts/daisy/apps/<app>/
```

`anemone` possède en plus un second inventaire spécifique :

```text
hosts/daisy/apps/mimifit/inventory.yaml
```

Il existe donc déjà une duplication partielle entre l'inventaire Daisy et l'inventaire MimiFit. Les autres CT n'ont pas d'inventaire unitaire équivalent.

La cible reste :

```text
hosts/<flower>/inventory.yaml
hosts/<flower>/services/<workload>/
```

La promotion doit être repository-only : pas de migration Proxmox, pas de copie de données et pas de redémarrage implicite.

## Machines gérées hors guests Proxmox

| Nom | Nature | Repo | Inventaire | Tailscale | Notion | Observation |
|---|---|---|---|---|---|---|
| `marigold` | Mac nix-darwin | oui | non | online | active | inventaire v1 à ajouter |
| `orchid` | smartphone Android | oui | non | offline au moment de l'audit | active | offline non suffisant pour conclure à une dérive |
| `poppy` | ancien serveur | oui | oui, ancien format | absent | inactive | conserver comme retired/decommissioned |
| `iphone-12` | ancien smartphone | non | non | absent | inactive | entrée Notion historique |

## Couverture du repo

### Dossiers avec inventaire top-level

```text
aster
bellflower
calendula
camellia
carnation
clover
daisy
foxglove
fuchsia
hyacinth
larkspur
poppy
seedling
```

Ces 13 inventaires utilisent plusieurs formes historiques. Aucun ne porte encore `api_version: infra.jeremiealcaraz.com/v1`.

### Dossiers sans inventaire top-level

```text
acacia
crocus
dandelion
hawthorn
magnolia
marigold
mimosa
myosotis
orchid
whitelily
```

Sept de ces dossiers contiennent une configuration NixOS ou nix-darwin :

```text
dandelion
hawthorn
magnolia
marigold
mimosa
myosotis
whitelily
```

La présence d'une configuration Nix ne remplace pas l'inventaire d'identité et de placement : les deux documents ont des responsabilités différentes.

### Machines live absentes de `hosts/`

```text
anemone
azalea
cosmos
dahlia
freesia
gardenia
iris
lily
lotus
muscari
peony
primrose
tulip
violet
zinnia
```

Les treize fleurs applicatives sont des CT Daisy. `iris` et `muscari` sont des nodes Proxmox physiques.

Éléments Proxmox spéciaux également absents :

```text
template-minimal-nixos sur muscari, VMID 101
template-minimal-nixos sur crocus, VMID 104
ubuntu-vm-config sur crocus, VMID 111
```

Le schéma v1 devra permettre de les classer sans forcer artificiellement un lifecycle de serveur de production.

## État Tailscale

Les identités attendues des guests actifs correspondent globalement à leurs noms Proxmox.

Dérives ou exceptions observées :

| Nom | État | Observation |
|---|---|---|
| `gardenia` | offline depuis le 2026-07-12 | cohérent avec le CT Proxmox stopped et désormais déclaré `expected_state: stopped`; la vue Notion reste à réconcilier par #594 |
| `orchid` | offline | appareil mobile ; observation seulement |
| `tmp-gmessages-bridge` | offline depuis le 2026-07-05 | identité legacy restante après renommage vers `bellflower` |

Aucune commande Tailscale n'a été exécutée sur un host distant et aucune identité n'a été supprimée ou renommée.

## État Notion Machines

### Couverture positive

- Les quatre nodes Proxmox sont présents.
- Tous les guests QEMU actifs sont présents.
- Tous les LXC Crocus déclarés, y compris Foxglove historique, sont présents.
- Douze des treize CT Daisy sont présents avec le bon parent Daisy.
- Anemone possède déjà une page stable et un type `container:lxc`.

### Dérives à corriger

| Priorité | Dérive | Action ultérieure |
|---|---|---|
| haute | `bellflower` contient VMID/IP de Carnation | corriger VMID 116 et IP `192.0.2.20` |
| haute | `carnation` contient VMID 116 et l'ancienne IP `tmp-gmessages-bridge` | corriger VMID 119 et IP `192.0.2.20` |
| haute | deux entrées `nixos-minimal-iso`, toutes deux VMID 102 | rattacher aux templates 101/muscari et 104/crocus ou recréer proprement |
| haute | `tulip` absent | créer depuis l'inventaire repo après promotion |
| moyenne | Gardenia marquée active alors que CT stopped | distinguer lifecycle désiré et état observé |
| moyenne | 21 LXC typés `server` | normaliser vers `container:lxc` |
| moyenne | `rhizanthella` active, parent Crocus, mais absente partout ailleurs | identifier puis archiver ou documenter |
| faible | `seedling` est type `server` avec status template | normaliser le type template/LXC |

Les deux entrées `nixos-minimal-iso` utilisent en outre VMID 102, déjà attribué à `whitelily` dans le cluster. Cela confirme que l'unicité doit être validée par couple `(scope Proxmox, VMID)` et non par VMID Notion seul.

La cible préparée par #599 réutilise ces deux pages stables : page `28d45368-aa31-805d-af91-ccd7cff4a000` → `edelweiss` / Muscari / VMID 101, et page `2f145368-aa31-8085-a972-e023be3f80a0` → `verbena` / Crocus / VMID 104. La synchronisation Notion reste une mutation séparée sous #594 ; aucune page n'est modifiée par le workflow de normalisation Proxmox.

## État désiré et état observé

Plusieurs fichiers mélangent actuellement les deux concepts :

```yaml
status: running
lan_ip: 192.168.1.x
tailscale_ip: 100.x.y.z
available_observed: "~957GiB"
```

Constat historique : `hosts/daisy/inventory.yaml` déclarait Gardenia `status: running`, alors que le CT était stopped. #590 a introduit `spec.lxc.expected_state: stopped` et #591 a converti Daisy en inventaire v1 d'hyperviseur sans état guest dupliqué. Le contrat réserve désormais :

- `metadata.lifecycle` et `spec.*` à l'intention versionnée ;
- un rapport généré à l'état live ;
- éventuellement des attentes comme `desired_power_state`, sans présenter une observation périmée comme vérité.

## Classification des écarts

| Catégorie | Machines ou objets | Traitement prévu |
|---|---|---|
| nested au mauvais niveau | tous les CT Daisy | résolu par #588, #589, #590 et index finalisé par #591 |
| hyperviseur absent du tree | `iris`, `muscari` | #592 |
| host présent sans inventaire | QEMU actifs, Marigold, Orchid, Crocus | #592 |
| objet spécial non classifié | templates 101/104, `ubuntu-vm-config` 111 | #592 |
| absent de Notion | `tulip` | #594 |
| Notion incorrect | Bellflower, Carnation, templates NixOS, types LXC | #594 |
| runtime divergent | `gardenia` | issue opérationnelle séparée ; ne pas démarrer dans cet epic |
| déclaré mais absent live | `foxglove` | conserver archived/missing |
| Notion orphelin | `rhizanthella` | investiguer avant toute suppression |
| Tailscale legacy | `tmp-gmessages-bridge` | documenter puis retirer seulement avec accord explicite |
| historique retiré | `poppy`, `iphone-12` | conserver explicitement retired/inactive |

## Contraintes à reporter dans le schéma v1

L'audit impose les propriétés suivantes pour #585 :

1. `kind` doit distinguer physical, proxmox-node, proxmox-qemu, proxmox-lxc et template.
2. L'identité stable d'un guest Proxmox doit inclure parent + VMID ; le nom seul n'est pas toujours unique pour les templates.
3. Chaque host first-class doit référencer son parent et chaque parent doit exister.
4. Les workloads doivent pointer vers un chemin réel sous le host invité.
5. Les états observés ne doivent pas être stockés comme spécification durable.
6. Les machines retired, archived ou missing doivent rester représentables sans être considérées comme erreurs runtime.
7. Les IDs de pages Notion doivent être stables et les suppressions interdites par défaut.
8. Les IP DHCP/Tailscale observées doivent être vérifiées par réconciliation plutôt que copiées dans plusieurs inventaires.
9. L'unicité VMID doit être évaluée dans le scope du cluster, tout en permettant des noms de templates identiques sur plusieurs nodes.
10. Les secrets, tokens, auth keys et mots de passe restent exclus du schéma.

## Ordre de migration recommandé

1. Définir et tester le schéma v1 sur fixtures (#585, #586).
2. Extraire les helpers réutilisables sans toucher au runtime (#587).
3. Promouvoir Anemone comme pilote repository-only (#588).
4. Promouvoir les CT Daisy simples (#589).
5. Promouvoir les CT stateful/exception (#590).
6. Réduire l'inventaire Daisy et maintenir les alias (#591).
7. Normaliser nodes, QEMU, templates et machines non-Proxmox (#592).
8. Générer l'index et la réconciliation read-only (#593).
9. Corriger/synchroniser Notion avec dry-run (#594).
10. Installer skill, rules et garde-fous CI (#595, #596).

## Critère de sortie de l'audit

Chaque machine connue appartient maintenant à une catégorie explicite :

- déjà first-class mais à migrer vers v1 ;
- first-class sans inventaire ;
- nested à promouvoir ;
- parent/hyperviseur à créer ;
- objet spécial à classifier ;
- historique/retired ;
- divergence live ;
- orphelin à investiguer.

Aucun déplacement de fichier applicatif ou changement runtime n'est requis pour clôturer #584.
