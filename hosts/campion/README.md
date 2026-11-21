# Campion

LXC Debian 12 non privilégié, dédié à `tsidp` pour le pilote OIDC de Proxmox
sur Crocus ([infra#910](https://host.tailnet.example/jeremiealcaraz/infra/issues/910)).
**Déclaré, pas encore provisionné.** Daisy / CT 162, 1 vCPU, 1 Gio de RAM,
512 Mio de swap, 16 Gio sur `local-zfs`.

Le CT et l'issuer privé ont des identités Tailscale distinctes : `campion`
pour l'administration, `crocus-idp` pour OIDC. Aucune exposition publique.
Voir le [runbook](runbook.md) et le [workload](services/tsidp/README.md).
