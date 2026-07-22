# Proxmox operations

Runbooks transverses pour les opérations Proxmox. Les définitions propres à un hôte restent dans `hosts/<host>/`.

Inventaires transverses :

- [`crocus-lxc-inventory.md`](./crocus-lxc-inventory.md) — état observé des conteneurs LXC hébergés par `crocus`, mapping vers noms de fleurs et lifecycle.
- [`crocus-guest-tags.md`](./crocus-guest-tags.md) — taxonomie et tags colorés appliqués à chaque CT, VM et template de `crocus`.

Outillage host-centric local-only :

- [`lxc-app-host/`](./lxc-app-host/) — scaffold v1, move local des déclarations Daisy, check de layout et helpers runtime partagés.
- [`qemu-host/`](./qemu-host/) — scaffold local-only d'une VM QEMU first-class avec scripts sûrs et template de secrets colocalisé.
- [`nixos-template-pair/`](./nixos-template-pair/) — contrat, contrôle de dérive et normalisation explicite des templates QEMU NixOS node-local `edelweiss` et `verbena`.

Les deux scaffolds créent uniquement `hosts/<host>/secrets/<host>.yaml.example`; le manifest chiffré doit être créé explicitement avec SOPS. Toutes les mutations sont locales au repo et explicitement opt-in.

Validation globale read-only avant opérations risquées, notamment avant un rename CT/Tailscale :

```bash
just crocus-lxc-check
```

Validation profonde optionnelle, qui appelle aussi les checks propres à chaque host quand ils existent :

```bash
just crocus-lxc-check-deep
```

Le check global ne renomme rien et n'exécute aucune commande Tailscale de reset/re-auth. Les divergences attendues avant migration sont remontées comme notes `rename pending`.

Flow de rename prudent pour #207 :

```bash
# Plan global, aucune mutation
just crocus-lxc-rename-plan

# Procédure détaillée pour un host, avec préchecks, snapshot, post-checks et rollback
just crocus-lxc-rename-dry-run aster

# Application ciblée Proxmox + hostname OS uniquement, jamais Tailscale
# Requiert une confirmation exacte old->new et un seul host.
just crocus-lxc-rename-apply aster 'ai-lxc->aster'
```

Le script `ops/proxmox/rename-crocus-lxc.sh` refuse les applications batch implicites. Il ne lance aucune commande Tailscale de mutation : le rename du node Tailscale reste une étape séparée et explicite via l'UI/API/admin workflow approuvé, après validation des services.

## Convention LXC — hosts first-class et noms de fleurs

Les conteneurs LXC long-lived doivent être traités comme des hosts first-class du repo, même s'ils s'exécutent sous un hyperviseur Proxmox comme `crocus`.

Convention cible :

- le dossier déclaratif vit sous `hosts/<flower>/`, au même niveau que les autres hosts ;
- `<flower>` est un nom de fleur en anglais, court et stable ;
- le hostname OS, le nom Proxmox et le nom Tailscale doivent converger vers ce nom de fleur ;
- le rôle métier ne doit pas être encodé dans le hostname (`reminderd`, `cliproxy-codex`, etc.) ;
- les anciens noms restent tracés dans `legacy_names` pendant et après migration ;
- le parent d'exécution Proxmox est déclaré dans `inventory.yaml`, pas dans l'arborescence du repo ;
- le chemin de provisioning est déclaré : les CT créés via le skill `/skill:pve-ct-provider` doivent indiquer le provider et son repo local.

Exemple minimal :

```yaml
host: calendula
legacy_names:
  - reminderd
role: personal reminder daemon
platform:
  type: proxmox-lxc
  provider: pve-ct-provider
  provider_repo: ~/code/pve-ct-provider
  proxmox_node: crocus
  ctid: 110
  template_id: 106
```

Cette convention évite une arborescence spéciale du type `hosts/crocus/containers/<name>/` : `crocus` reste le parent d'exécution, tandis que chaque LXC ayant une identité réseau et un cycle de vie propre reste opérable comme un host autonome.

Note de nommage : ne pas réutiliser un nom déjà porté par un node Proxmox ou un autre host du tailnet, même si le namespace technique diffère. Par exemple, si un node Proxmox s'appelle déjà `iris`, un CT ne doit pas être renommé `iris`.

Les exceptions doivent être explicites dans l'inventaire :

- `template` : CT de base sensible, arrêté, utilisé pour cloner ;
- `sandbox` : environnement de travail ou expérimentation, non-production ;
- `poc` / `archive-candidate` : expérimentation à conserver, déclarativiser ou supprimer après décision.

## Acacia — clone depuis template Ubuntu

Source de vérité détaillée: [`hosts/acacia/scripts/provision/README.md`](../../hosts/acacia/scripts/provision/README.md).

Sur `crocus`, le template seed validé est:

| VMID | Nom |
|---:|---|
| 131 | `template-ubuntu2404-acacia-seed` |

Créer une VM Acacia depuis le repo:

```bash
just acacia-create 120 acacia
just acacia-validate 120
```

Ou manuellement depuis `crocus`:

```bash
qm clone 131 120 --name acacia --full 1 --storage local-zfs
qm set 120 --cores 4 --memory 8192 --balloon 2048 --cpu host --agent enabled=1 --ipconfig0 ip=dhcp
qm start 120
```

## Tailscale post-clone

Dans la VM clonée:

```bash
curl -fsSL https://tailscale.com/install.sh | sh
sudo systemctl enable --now tailscaled
sudo tailscale up --ssh --hostname=<hostname> --advertise-tags=tag:newmachine
```

Pour Acacia:

```bash
sudo tailscale up --ssh --hostname=acacia --advertise-tags=tag:newmachine
```

## Debian LXC template with Tailscale SSH

On `crocus`, CT `106` is a Debian 13 LXC template prepared for clone-and-boot Tailscale access.

| CTID | Name | Purpose |
|---:|---|---|
| 106 | `seedling` | Debian LXC template with SSH, Tailscale, `/dev/net/tun`, and first-boot Tailscale auto-join |

Create a linked clone:

```bash
ssh crocus
NEWID=$(pvesh get /cluster/nextid)
pct clone 106 "$NEWID" --hostname my-new-ct --full 0
pct start "$NEWID"
```

Wait for Tailscale to join:

```bash
pct exec "$NEWID" -- tailscale status
pct exec "$NEWID" -- tailscale ip -4
```

Connect with Tailscale SSH:

```bash
tailscale ssh root@<tailscale-ip-or-magicdns-name>
```

Notes:

- The template embeds a reusable Tailscale auth key for clone-and-boot convenience. Treat CT `106` as sensitive.
- The clone runs `tailscale up --ssh --advertise-tags=tag:newmachine --hostname=$(hostname)` on first boot when it is not already authenticated.
- The clone regenerates `/etc/machine-id` and SSH host keys at first boot.
- If normal `ssh root@<tailscale-ip>` is rejected with `tailnet policy does not permit you`, use `tailscale ssh root@<tailscale-ip>`; Tailscale SSH policy is active for tagged nodes.
- To rotate the embedded key, generate a new reusable tagged auth key, replace `/etc/tailscale-template/authkey` in CT `106`, then refresh the ZFS `@__base__` snapshot used by linked clones.
