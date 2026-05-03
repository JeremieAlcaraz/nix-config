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

## Pourquoi `qemu-guest-agent` est explicite

Les images Ubuntu cloud ne fournissent pas forcément `qemu-guest-agent` installé. `qm set --agent enabled=1` active seulement le device côté Proxmox; il faut aussi le binaire/service dans le guest.

Le service `qemu-guest-agent.service` est `static`: `systemctl enable` peut afficher un warning normal. La validation utile est:

```bash
qm guest cmd <vmid> ping
qm guest cmd <vmid> network-get-interfaces
```
