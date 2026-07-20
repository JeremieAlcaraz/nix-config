# Acacia — template Debian Proxmox déclarative

Objectif: générer une template Debian Proxmox reproductible pour la VM dev `acacia`, sans installation interactive ni commandes `qm` ad-hoc.

- Builder: Packer + plugin Proxmox
- OS: Debian cloud image template
- Provisioning: clone cloud template + shell Packer
- Inclus: DHCP, SSH, `qemu-guest-agent`, Tailscale tooling
- Secrets: aucun secret versionné

Issue: #143

## Fichiers

```text
hosts/acacia/packer/
├── acacia.pkr.hcl                 # définition Packer Proxmox
├── variables.pkr.hcl              # variables typées
├── acacia.pkrvars.hcl.example     # exemple local non-secret
├── http/preseed.cfg               # (legacy ISO path, non utilisé en mode clone)
└── scripts/validate-acacia.sh     # checks post-clone
```

## Pré-requis

Sur le poste qui lance Packer:

```bash
nix-shell
packer version
```

Sur Proxmox `crocus`:

- template base cloud présente: `template-debian12-cloud-base` (VMID 9000)
- storage: `local-zfs`
- bridge: `vmbr0`
- token API Proxmox dédié à Packer

## Configuration déclarative via SOPS (recommandé)

1) Ajouter les clés `acacia.packer.*` dans `hosts/acacia/secrets/acacia.yaml` (SOPS chiffré).

2) Générer le fichier local `acacia.pkrvars.hcl` depuis SOPS:

```bash
just packer-acacia-render-vars
```

Ou explicitement:

```bash
./hosts/acacia/packer/scripts/render-pkrvars-from-sops.sh hosts/acacia/secrets/acacia.yaml hosts/acacia/packer/acacia.pkrvars.hcl
```

Ne jamais commiter `acacia.pkrvars.hcl`.

Alternative manuelle (fallback):

```bash
cd hosts/acacia/packer
cp acacia.pkrvars.hcl.example acacia.pkrvars.hcl
$EDITOR acacia.pkrvars.hcl
```

## Build template

```bash
# Build depuis marigold (local)
just packer-acacia-build-from-sops

# Build depuis crocus (recommandé, fail-fast)
just packer-acacia-build-on-crocus
```

Ou directement:

```bash
cd hosts/acacia/packer
packer init .
packer validate -var-file=acacia.pkrvars.hcl .
packer build -var-file=acacia.pkrvars.hcl .
```

Résultat attendu: template Proxmox `template-debian12-acacia-dev`.

## Cloner acacia

Exemple depuis `crocus`:

```bash
qm clone 9100 120 --name acacia --full 1 --storage local-zfs
qm set 120 --cores 4 --memory 8192 --balloon 2048 --cpu host --ipconfig0 ip=dhcp
qm start 120
```

## Enrôler Tailscale

Dans la VM clonée:

```bash
sudo tailscale up --ssh --hostname=acacia --advertise-tags=tag:newmachine
```

Avec auth key:

```bash
sudo tailscale up --auth-key "$TS_AUTHKEY" --ssh --hostname=acacia --advertise-tags=tag:newmachine
```

## Validation

Depuis `crocus`:

```bash
hosts/acacia/packer/scripts/validate-acacia.sh 120
```

Checks attendus:

- VM running
- QEMU guest agent répond
- interface réseau avec IPv4 DHCP
- SSH accessible via IP LAN ou Tailscale
