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

## Restic backup canary

The portable backup is declared by `services/gitea/gitea-restic-backup.nix` and writes coherent snapshots to `rclone:gdrive:gitea-restic`. The historical 02:00 archive timer remains enabled during the canary; do not remove archives or disable it before three automatic Restic runs and a validated restore.

Read-only status:

```bash
ssh dandelion 'systemctl list-timers "gitea-restic-*" --all --no-pager'
ssh dandelion 'sudo journalctl -u gitea-restic-backup.service -n 100 --no-pager'
```

Explicit backup and smoke restore:

```bash
ssh dandelion 'sudo systemctl start gitea-restic-backup.service'
ssh dandelion 'sudo gitea-restic-restore-smoke'
```

The backup preflights Google Drive before stopping Gitea and always attempts to restart the service through its exit trap. Prune and repository checks run in separate units outside Gitea downtime.

## Actions runner isolation

The standard `ubuntu-latest` queue and `large-runner` queue run on Tulip CT130 through the native `daisy-large-runner` registration. Dandelion no longer declares Podman, the local runner service or Podman-specific firewall rules.

Read-only checks:

```bash
ssh root@tulip '/root/runners/gitea-large-runner/configure-standard-labels.sh check'
ssh dandelion 'systemctl is-active podman-gitea-runner.service || true'
```

After explicit approval under #626, the former `/var/lib/containers` tree, two orphaned BuildKit scopes and their stale mounts were removed. About 27 GiB was reclaimed. A rollback now requires reverting the #626 removal commit, rebuilding Dandelion and downloading fresh runner images/caches; no application data is involved.

## Identity-preserving LXC cutover

The canonical cutover design is [`docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md`](../../docs/plans/GITEA-LXC-IDENTITY-CUTOVER.md), backed by `migration/cutover-contract.json`.

Key operator rules:

- the active inventory remains VM 105 until the real cutover is validated;
- staging uses `dandelion-stage` and never advertises `svc:gitea`;
- freeze writes, then create and restore a final `gitea-cutover-final` Restic snapshot;
- the ordinary daily backup unit is insufficient unchanged because it restarts Gitea;
- after the final snapshot, the VM remains stopped until success or rollback;
- never bring VM and LXC online with the canonical Tailscale identity simultaneously;
- after writes reopen on the LXC, rollback requires a new coherent snapshot back to the VM.

Validate the repository-only contract with:

```bash
hosts/dandelion/tests/gitea-lxc-cutover-plan.sh
```

No Proxmox, Tailscale, data or Notion mutation belongs to #620.

## Recovery

Recreate the VM/CT only with explicit approval, deploy the NixOS closure, restore Gitea using `docs/GITEA-BACKUP-RESTORE.md` and `docs/backups/RESTORE-STRATEGY.md`, then verify repositories, users, runners and HTTP access.
