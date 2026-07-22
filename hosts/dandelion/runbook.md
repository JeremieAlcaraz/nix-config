# Runbook — Dandelion

Dandelion is NixOS VM 105 on Muscari and runs Gitea from `services/gitea/`. Persistent state lives under `/var/lib/gitea`; the backup module and custom assets are colocated with the workload.

## Read-only checks

```bash
just host-check dandelion
nix flake check --no-build
```

The host check queries Proxmox only. Application checks and backup inspection must remain read-only.

## Deployment

Follow the repository deployment rule: build the Dandelion closure on Magnolia so it is available through the binary cache, then run `nixos-rebuild switch --flake .#dandelion` on Dandelion. Do not deploy another host directly from Marigold.

## Recovery

Recreate the VM only with explicit approval, deploy the NixOS closure, restore Gitea using `docs/GITEA-BACKUP-RESTORE.md` and `docs/backups/RESTORE-STRATEGY.md`, then verify repositories, users, runners and HTTP access.
