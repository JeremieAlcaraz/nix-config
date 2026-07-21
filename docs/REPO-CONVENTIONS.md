# Conventions internes du repo infra

Ce dépôt s’appelle encore `infra`, mais il est la source de vérité de l’infra au sens large: NixOS, nix-darwin, hôtes Debian/Linux, Proxmox, services, runbooks et opérations.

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

## Où mettre quoi ?

| Besoin | Emplacement | Exemple |
| --- | --- | --- |
| Configuration NixOS d’une VM | `hosts/<host>/configuration.nix` | `hosts/mimosa/configuration.nix` |
| Hôte non-NixOS géré par runbook | `hosts/<host>/README.md`, `runbook.md` | `hosts/poppy/` |
| Template Debian Proxmox d’un hôte | `hosts/<host>/packer/` | `hosts/acacia/packer/` |
| Script spécifique à un hôte | `hosts/<host>/scripts/` | `hosts/poppy/scripts/` |
| Outil partagé multi-hôtes | `scripts/` ou `ops/<domain>/` | `scripts/tailscale/` |
| Règle déclarative transverse / policy | `policies/` | `policies/README.md` |
| Documentation transverse | `docs/` | `docs/SECRETS.md` |
| Planification/issue factory | `_factory/<epic>/` | `_factory/epic-acacia-debian-proxmox-packer-template/` |

## Règle pour Proxmox/Packer

- Un node Proxmox décrit uniquement sa propre capacité et sa politique ; chaque guest nommé possède son propre `hosts/<guest>/inventory.yaml`.
- Les relations hyperviseur→guest et workload→host sont dérivées des inventaires v1 (`spec.placement.hypervisor` et `spec.workloads`), jamais maintenues dans une table parallèle.
- Pour Daisy, `just daisy-guest-index` est la vue canonique et tous les alias app/host doivent échouer avant accès distant en cas d'incohérence.
- Si le build concerne un hôte précis, placer Packer sous `hosts/<host>/packer/`.
- Si un script Packer/Proxmox est réutilisable par plusieurs hôtes, le factoriser plus tard sous `ops/proxmox/` ou `scripts/proxmox/`.
- Les fichiers locaux contenant tokens/API credentials doivent rester ignorés (`*.pkrvars.hcl`, `*.auto.pkrvars.hcl`).
- Les fichiers `.example` sont autorisés et doivent rester secret-free.

## Règle pour les secrets

- Ne jamais versionner de secrets en clair.
- Utiliser `hosts/<host>/secrets/<host>.yaml` chiffré SOPS pour les secrets durables propres à un hôte, et `hosts/<host>/services/<workload>/secrets/` pour les secrets propres à un workload.
- Utiliser des variables d’environnement ou fichiers locaux ignorés pour les tokens temporaires Packer/Tailscale.

## Convention Acacia

`acacia` est une VM Debian dev sur Proxmox. Elle n’est pas une configuration NixOS, mais elle est bien un hôte infra: ses définitions vivent donc dans `hosts/acacia/`.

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
