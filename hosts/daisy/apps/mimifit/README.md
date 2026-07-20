# MimiFit on Daisy

MimiFit est réservé à un CT LXC dédié sur le node applicatif Proxmox `daisy`.

## Host

- CTID : `132`
- Hostname fleur : `anemone`
- Node Proxmox : `daisy`
- LAN : `192.0.2.10`
- Tailscale : `192.0.2.20` / `host.tailnet.example`
- Ressources : 2 vCPU, 2 Gio RAM, 2 Gio swap
- Rootfs : full clone ZFS 100 Gio, allocation sparse

Le CT a d'abord été cloné vide depuis `seedling` CT106, puis migré sur `daisy`. Le script `provision.sh` conserve ce chemin de reconstruction tant qu'un template Daisy équivalent avec auto-enrôlement Tailscale n'est pas déclaré.

## État actuel

Cette étape fournit uniquement le host Debian de base :

- aucun PocketBase installé ;
- aucune donnée personnelle MimiFit ;
- aucun Tailscale Serve ou service `svc:*` ;
- aucun Docker, Podman, containerd ou runtime OCI.

PocketBase sera installé nativement et piloté par systemd dans une issue ultérieure.

## Commandes

```bash
cd ~/code/infra
just daisy-mimifit-provision
just daisy-mimifit-host-check
```

La future déclaration applicative restera dans ce dossier selon le golden path Daisy.
