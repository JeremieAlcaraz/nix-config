# daisy - Proxmox VE application node

## Statut

`daisy` n'est **pas** un hôte NixOS et n'est **pas** piloté par `nixos-rebuild`.

Ce dossier existe pour la déclaration, la traçabilité et la reproductibilité opérationnelle :

- identité machine et rôle cible ;
- inventaire Proxmox/Tailscale ;
- conventions de placement des futurs CT LXC ;
- runbook de vérification.

## Rôle

`daisy` est le nouveau node Proxmox VE applicatif principal. Il remplace la capacité applicative perdue avec la mort de `poppy` et devient le node préféré pour installer de nouveaux services.

Stratégie cible :

- héberger les anciens workloads `poppy` restaurés/reconstruits ;
- privilégier des **CT LXC dédiés et ultra légers** par app/service important ;
- garder l'hôte PVE propre : pas d'apps directement sur l'hôte ;
- dans les CT, préférer `process-compose` quand possible ;
- utiliser Podman ou nerdctl seulement en seconde intention, ou quand c'est déjà le modèle déclaré/nécessaire.

PBS n'est pas le rôle de `daisy` et aucun PBS temporaire n'est prévu : `muscari` reste un node PVE.

## Identité machine validée

Validation effectuée après réinstallation ZFS : 2026-07-08.

- Hostname : `daisy`
- Rôle : Proxmox VE application node
- OS base : Debian / Proxmox VE
- PVE : `pve-manager/9.1.1/42db4a6cf33dac83`
- Kernel : `6.17.2-1-pve`
- CPU : AMD Ryzen 7 7730U, 8 cores / 16 threads
- RAM : ~32 GB
- Disque : NVMe ~1 TB
- Tailscale IPv4 : `192.0.2.20`
- Tailscale DNS : `host.tailnet.example`

## Stockage

Installation cible retenue : ZFS single-disk.

- Pool ZFS : `rpool`
- État observé : `ONLINE`
- Storage Proxmox principal : `local-zfs`
- Capacité disponible observée : ~957 GiB / ~980 GB

`local-zfs` est actif sur `daisy`; le problème initial où seule une racine ~100 GB était visible venait d'une installation LVM-thin et a été corrigé par réinstallation ZFS.

`pbs-poppy` a été retiré du cluster avec son ancien job de backup. Aucun PBS de remplacement n'est prévu : `muscari` reste un node Proxmox VE et la reprise repose sur les backups applicatifs, Restic et les reconstructions déclaratives.

## Monitoring

`prometheus-node-exporter` est installé et actif sur `daisy`.

- Service : `prometheus-node-exporter`
- Endpoint local : `http://127.0.0.1:9100/metrics`
- Target depuis le tailnet : `http://daisy:9100/metrics`
- Déclaration scrape : `config.nix` → `tailscale.monitoredHosts`

## Golden path apps

- Documentation : `docs/daisy/app-ct-golden-path.md`
- Déclarations historiques en migration : `hosts/daisy/apps/`
- Scaffold canonique : `ops/proxmox/lxc-app-host/`
- Template de compatibilité : `hosts/daisy/apps/_template/`

Commandes principales :

```bash
just lxc-host-scaffold <host> <app> <ctid> daisy <port>
just lxc-host-migrate-daisy-app <host> <app>
just lxc-host-layout-check <host>
just daisy-app-new <app> <port>
just daisy-app-check <app> [ct-host]
just daisy-app-apply <app> [ct-host] [dry-run|apply]
just daisy-app-logs <app> <ct-host> [unit]
just daisy-service-add <service> <ct-host> <port> [dry-run|apply] [mode]
```

Les commandes de mutation sont en dry-run par défaut quand c'est pertinent. Elles ne créent pas de CT automatiquement. `daisy-app-apply` synchronise les fichiers déclaratifs du repo en préservant les secrets, les répertoires de données persistantes courants et les fichiers d'environnement restic distants.

## Source de vérité

- Inventaire global : `config.nix`
- Inventaire hyperviseur local : `hosts/daisy/inventory.yaml`
- Inventaires des CT promus : `hosts/<flower>/inventory.yaml` avec workloads sous `hosts/<flower>/services/`
- Runbook : `hosts/daisy/runbook.md`
- Exceptions runtime containerisées : `docs/daisy/containerized-runtime-exceptions.md`
- Golden path apps : `docs/daisy/app-ct-golden-path.md`
- Check read-only : `hosts/daisy/scripts/check.sh`

## Garde-fous

- Ne pas installer d'app directement sur l'hôte PVE.
- Ne pas migrer de workload sur `daisy` avant inventaire ex-`poppy` et choix explicite de placement.
- Ne pas configurer PBS sur `daisy`.
- Ne pas modifier les services Tailscale `svc:*` hors golden path déclaratif du repo.
