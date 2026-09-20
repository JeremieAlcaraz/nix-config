# Petunia

`petunia` is the dedicated production LXC for the private MimiMacro Hub.

## Identity

- Hypervisor: Daisy
- CTID: `160`
- OS: Debian 12
- Resources: 2 vCPU, 2 GiB RAM, 1 GiB swap, 16 GiB ZFS disk
- Runtime: native systemd
- Workload: [`services/mimimacro/`](services/mimimacro/)
- Persistent state: `/var/lib/mimimacro`

## Safe commands

```bash
just host-provision petunia
just host-apply petunia
just host-check petunia
```

Provision and apply default to dry-run. Runtime creation, token installation, state migration, application deployment, Tailscale cutover and Heather cleanup require separate approvals.

Secrets are documented in [`secrets/README.md`](secrets/README.md); no value is stored in Git. Backup is required but remains unconfigured until a restore smoke test is recorded.

See [`runbook.md`](runbook.md).
