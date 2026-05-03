# Proxmox operations

Runbooks transverses pour les opérations Proxmox. Les définitions propres à un hôte restent dans `hosts/<host>/`.

## Acacia — clone depuis template Ubuntu

Source de vérité détaillée: [`hosts/acacia/provision/README.md`](../../hosts/acacia/provision/README.md).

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
