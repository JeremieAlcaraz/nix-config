# Runbook — Dandelion

Dandelion is the canonical NixOS LXC 134 on Daisy and runs native Gitea/PostgreSQL from `services/gitea/`. Persistent state lives under `/var/lib/gitea` and `/var/lib/postgresql`; the backup module and custom assets are colocated with the workload. The former VM 105 (`dandelion-rollback-vm`) was retired and deleted from Muscari on 2026-07-26 after the rollback gates were re-verified and the user explicitly approved retirement (issue #640). Its replicated disks on Crocus (`vm-105-disk-0`, `vm-105-disk-1`) and the `105-0` replication job were removed at the same time. Recovery now relies exclusively on the Restic backups declared in `services/gitea/gitea-restic-backup.nix`.

## Read-only checks

```bash
just host-check dandelion
nix flake check --no-build
```

The host check queries Proxmox only. Application checks and backup inspection must remain read-only.

## Deployment

Follow the repository deployment rule: build the Dandelion closure on Magnolia so it is available through the binary cache, then run `nixos-rebuild switch --flake .#dandelion` on Dandelion. Do not deploy another host directly from Marigold.

## Monitoring

Dandelion imports `nix/modules/monitoring/node-exporter.nix`. Node Exporter listens on
`:9100` through `tailscale0` and exposes the `gitea-restic-*` systemd services and
timers consumed by Myosotis.

Read-only checks:

```bash
ssh dandelion 'systemctl is-active prometheus-node-exporter.service'
ssh dandelion 'curl -fsS http://127.0.0.1:9100/metrics | grep -E "node_systemd_(unit_state|timer_last_trigger_seconds).*gitea-restic"'
ssh myosotis 'curl -fsSG http://127.0.0.1:8428/api/v1/query --data-urlencode '\''query=up{job="node",host="dandelion"}'\'''
```

## Restic backup

The portable backup is declared by `services/gitea/gitea-restic-backup.nix` and writes coherent snapshots to `rclone:gdrive:gitea-restic`. The LXC runs the Restic backup, check and prune timers. The old VM must remain powered off; its former timers must never run concurrently with production.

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

The cutover completed on 2026-07-23 from final snapshot `136b4b0ba2d41fe46e40f517abd0d6dbb1b0423b3ce1106a3ca6d5fbcf6655a6` after writes were frozen. The canonical Tailscale state and SSH host keys were transferred only after the source services were stopped.

Key operator rules:

- VM 105 (`dandelion-rollback-vm`) was retired and deleted from Muscari on 2026-07-26 (issue #640) after the rollback window closed under #625 and the retirement gates were re-verified and explicitly approved;
- `svc:gitea`, the node DNS and Gitea 1.26 terminate on LXC 134 exclusively;
- rollback to a VM is no longer possible; recovery must go through a fresh Restic restore (see `docs/backups/RESTORE-STRATEGY.md`) into a newly provisioned host.

Validate the repository-only contract with:

```bash
hosts/dandelion/tests/gitea-lxc-cutover-plan.sh
```

No Proxmox, Tailscale, data or Notion mutation belongs to #620.

### SSH identity checks

The LXC system OpenSSH host-key fingerprints are:

- ED25519: `SHA256:OpCkoQB75w0H/Mmp+heCpPO8SqPjtUHyc8eyFKjPqRQ`
- RSA: `SHA256:SRbMt/g/PSENemVqVlUxJKKXNELW6S0EE2QYhHdvaoc`

The node-level Tailscale Serve configuration must not claim TCP port 22: that
would redirect operator SSH to Gitea's embedded SSH server. Only `svc:gitea`
owns the Git-over-SSH forward `22 -> 127.0.0.1:2222`.

Verify both contracts:

```bash
ssh dandelion 'hostname; id -un'
ssh dandelion 'tailscale serve status --json | jq -e '\''(.TCP["22"] // null) == null and .Services["svc:gitea"].TCP["22"].TCPForward == "127.0.0.1:2222"'\'''
```

If operator SSH is unavailable, the read-only break-glass path is through Daisy:

```bash
ssh root@daisy 'pct exec 134 -- /run/current-system/sw/bin/bash -lc '\''systemctl status gitea-restic-backup.timer --no-pager'\'''
```

The declared `jeremie` authorized key is available from both Marigold and
Magnolia through their SSH agents; no private key belongs in this repository.

## Recovery

The root flake keeps `nixosConfigurations.dandelion-stage` as the buildable recovery image. It uses the same configuration with `cutover = false`, which preserves the temporary `dandelion-stage` identity and disables Actions, cron, mirrors, backup timers and `svc:gitea` publication.

Build only on Magnolia:

```bash
ssh magnolia 'cd /etc/nixos && nix build .#nixosConfigurations.dandelion-stage.config.system.build.tarball'
```

Recreate the VM/CT only with explicit approval, deploy the staging NixOS image, restore Gitea using `docs/GITEA-BACKUP-RESTORE.md` and `docs/backups/RESTORE-STRATEGY.md`, then verify repositories, users, runners and HTTP access before any separately approved identity cutover.
