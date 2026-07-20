# Runbook — HOST_NAME

## Purpose

Operate the dedicated `WORKLOAD_NAME` LXC without mixing hypervisor, guest and workload declarations.

## Before first apply

1. Replace the safe placeholder logic in `scripts/provision.sh` and `scripts/apply.sh`.
2. Implement a read-only runtime check in `scripts/check.sh`.
3. Declare backup and restore before service cutover.
4. Run `just inventory-validate`.
5. Review the dry-run before any remote mutation.

## Commands

```bash
just host-provision HOST_NAME
just host-apply HOST_NAME
just host-check HOST_NAME
```

Destruction is intentionally absent. It requires a dedicated, explicitly approved operation.
