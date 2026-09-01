# Cosmos

`cosmos` est le host LXC Daisy personnel et canonique d’OSS Observatory. Le checkout Marigold et Git restent les seules sources éditables ; Cosmos sert une réplique live reconstructible sous Process Compose tout en conservant ses données PocketBase et Aster hors miroir.

## Identity

- Hypervisor: `daisy`
- CTID: `127`
- Runtime: Debian 12 LXC
- Workload declaration: `services/oss/`
- Tailscale service: `svc:oss` → `cosmos:3010`; `svc:oss-ops` → `cosmos:8788`
- Miroir reconstructible : `/opt/daisy-apps/oss/mirror`
- Caches et runtime reconstructibles : `/opt/daisy-apps/oss/cache`, `/opt/daisy-apps/oss/runtime`
- Données durables sauvegardées : `/opt/daisy-apps/oss/data`

## Safe commands

```bash
just host-provision cosmos       # read-only provisioning plan
just host-provision cosmos check # remote read-only LXC drift check
just host-apply cosmos           # dry-run by default
just host-check cosmos           # read-only remote check
```

Cette déclaration conserve CT 127, l’identité `cosmos`, les services `svc:oss` et `svc:oss-ops`, le backup Restic et la page Notion existante. Les changements Git n’appliquent ni runtime, ni miroir, ni transfert de données, ni Tailscale, ni Notion. Voir [`runbook.md`](./runbook.md).
