# Acacia provisioning

Issue: #149

Golden path sans Packer pour éviter les attentes opaques sur SSH.

## Principe

1. Construire un template seed Ubuntu 24.04 cloud sur Proxmox (`VMID 131` par défaut).
2. Installer `qemu-guest-agent` hors-ligne dans l'image avec `virt-customize`.
3. Injecter la clé publique Mac de Jérémie via cloud-init.
4. Démarrer le seed, vérifier QGA + IPv4 + SSH, puis convertir en template.
5. Cloner `acacia` depuis ce template.

## Clé SSH

Par défaut les scripts utilisent:

```bash
~/code/dotfiles/ssh/public/id_ed25519_jeremie_mac.pub
```

Override possible:

```bash
SSH_PUBLIC_KEY_FILE=/path/to/key.pub just acacia-create
```

## Commandes

```bash
# Recrée le template seed Ubuntu cloud sain (VMID 131)
just acacia-build-template

# Crée acacia depuis le template seed
just acacia-create 120 acacia

# Vérifie QGA, IPv4 privée et port SSH
just acacia-validate 120
```

## Tailscale post-clone

Après création d'une VM depuis le template Ubuntu Acacia sur `crocus` (`VMID 131` par défaut), enrôler la VM manuellement dans Tailscale:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo systemctl enable --now tailscaled
sudo tailscale up --ssh --hostname=<hostname> --advertise-tags=tag:newmachine
```

Pour Acacia:

```bash
sudo tailscale up --ssh --hostname=acacia --advertise-tags=tag:newmachine
```

## Pré-requis Mutagen pour le runtime miroir j12z

Le workflow de dev j12z validé est:

```text
Marigold -> Mutagen -> Acacia /srv/j12zdotcom/repo -> process-compose/HMR
```

Acacia doit rester un **miroir runtime**, pas un poste de travail Git.

Pré-requis côté Acacia:

- `/srv/j12zdotcom/repo` existe;
- le user SSH utilisé depuis Marigold peut écrire dans ce dossier;
- les services `j12z-dev-runtime`, Caddy et cloudflared restent gérés par les scripts/provisions Acacia;
- les secrets/env runtime restent locaux à Acacia et ne sont pas synchronisés par Mutagen.

La commande ergonomique `j12z-sync` vit dans `dotfiles`. Les pré-requis host sont résumés dans [`../../../docs/J12Z_ACACIA_MUTAGEN.md`](../../../docs/J12Z_ACACIA_MUTAGEN.md).

## Pourquoi `qemu-guest-agent` est explicite

Les images Ubuntu cloud ne fournissent pas forcément `qemu-guest-agent` installé. `qm set --agent enabled=1` active seulement le device côté Proxmox; il faut aussi le binaire/service dans le guest.

Le service `qemu-guest-agent.service` est `static`: `systemctl enable` peut afficher un warning normal. La validation utile est:

```bash
qm guest cmd <vmid> ping
qm guest cmd <vmid> network-get-interfaces
```
