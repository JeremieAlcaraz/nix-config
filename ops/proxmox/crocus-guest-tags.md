# Tags Proxmox — crocus

Les tags rendent la vue Proxmox de `crocus` lisible sans encoder le rôle dans le hostname. Ils s'appliquent à chaque CT, VM et template local.

Proxmox attribue par défaut une couleur déterministe à chaque texte de tag : la palette est donc visible et stable sans override `tag-style`. C'est le même mécanisme que les tags existants des CT Daisy.

## Convention

Chaque guest porte :

1. `crocus` — hyperviseur ;
2. `ct` ou `vm` — type ;
3. un lifecycle : `template`, `archived`, `sandbox`, `lab` ou `production` ;
4. son identité florale, quand il en possède une ;
5. des tags de rôle/workload uniquement quand ils aident à filtrer (`matrix`, `bridge`, `gateway`, `monitoring`, etc.).

Les tags sont des valeurs Proxmox séparées par des points-virgules. Le set effectif de tags constitue l'allow-list visible de l'interface ; aucun `tag-style` manuel n'est nécessaire tant que la coloration déterministe reste suffisante.

## Inventaire

| VMID | Guest | Tags |
|---:|---|---|
| 104 | `template-minimal-nixos` | `crocus;vm;template;nixos` |
| 106 | `seedling` | `crocus;ct;template;seedling` |
| 107 | `hawthorn` | `crocus;vm;production;hawthorn;gateway` |
| 108 | `myosotis` | `crocus;vm;production;myosotis;monitoring` |
| 109 | `foxglove` | `crocus;ct;archived;foxglove;surrealdb` |
| 110 | `calendula` | `crocus;ct;production;calendula;reminderd` |
| 111 | `snowdrop` | `crocus;vm;sandbox;snowdrop;ubuntu` |
| 112 | `aster` | `crocus;ct;sandbox;aster;ai` |
| 136 | `hyacinth` | `crocus;ct;hermes;hyacinth;lab;runner` |
| 113 | `hyacinth-retired` | arrêté, `onboot 0` — ancienne production, suppression après validation (infra#901) |
| 114 | `camellia` | `crocus;ct;production;camellia;admin` |
| 115 | `clover` | `crocus;ct;production;clover;codex;proxy` |
| 116 | `bellflower` | `crocus;ct;production;bellflower;bridge;gmessages;matrix` |
| 117 | `fuchsia` | `crocus;ct;production;fuchsia;bridge;meta;matrix` |
| 118 | `larkspur` | `crocus;ct;production;larkspur;matrix` |
| 119 | `carnation` | `crocus;ct;production;carnation;bridge;instagram;matrix` |
| 131 | `template-ubuntu2404-ssh-from-mac-ready` | `crocus;vm;template;ubuntu` |
| 133 | `acacia` | `crocus;vm;production;acacia;dev` |

## Changement

Avant de changer une taxonomie, inventorier les guests (`pvesh get /cluster/resources --type vm`), préserver les tags Daisy, puis appliquer les tags explicitement avec `pct set <ctid> --tags '<tag;...>'` ou `qm set <vmid> --tags '<tag;...>'`.
