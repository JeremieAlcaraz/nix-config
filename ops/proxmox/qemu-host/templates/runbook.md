# Runbook — HOST_NAME

## Before first apply

1. Confirm VMID `VMID` and placement on `HYPERVISOR_NAME` read-only.
2. Replace the generated provision/apply/check placeholders.
3. Choose and document the actual OS configuration mode.
4. Create SOPS secrets only under `hosts/HOST_NAME/secrets/` when required.
5. Declare backup and restore before stateful cutover.
6. Run inventory and layout validation.
7. Review dry-run output before any Proxmox, SSH, service or data mutation.

Destruction is intentionally absent and requires explicit user approval.
