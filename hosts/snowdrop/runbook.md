# Runbook — Snowdrop

Snowdrop is Crocus VMID 111, an Ubuntu 24.04 dotfiles sandbox. The historical name `ubuntu-vm-config` remains only in `metadata.legacy_names` and dated convergence evidence.

## Offline plan

```bash
just host-apply snowdrop
```

This does not connect to Proxmox.

## Read-only check

```bash
just host-check snowdrop
```

The check verifies that VMID 111 exists on Crocus, remains stopped and unlocked, and that Proxmox name, tags and generated cloud-init hostname match the inventory.

## Apply the canonical identity

Only run after reviewing the dry-run and current stopped config:

```bash
just host-apply snowdrop apply
```

The helper:

1. requires Crocus VMID 111 to be stopped and unlocked;
2. accepts only the canonical or declared legacy name;
3. stores a mode-0600 before snapshot under `~/.local/state/infra/qemu-identity/`;
4. updates only Proxmox `name` and `tags`;
5. proves disks, cloud-init volume, MAC, UUID, VM generation, SSH keys, resources and network are unchanged;
6. verifies the generated cloud-init hostname;
7. prints an evidence-bound rollback command.

## Guest hostname convergence and verification

Guest mutation and final verification are separate from the cold Proxmox apply:

```bash
just snowdrop-apply-guest guest:snowdrop:111
just snowdrop-verify-boot boot:snowdrop:111
```

`apply-guest` refuses unconverged or running state, boots VMID 111, waits for the QEMU Guest Agent and runs only `hostnamectl set-hostname snowdrop` when the initialized guest still reports its old local hostname. It then gracefully shuts down and confirms stopped state.

`verify-boot` performs a second boot without guest mutation, verifies `snowdrop`, gracefully shuts down and again waits for stopped state. Neither command performs a Tailscale reset, reauthentication or Notion mutation.

## Rollback

Use the exact evidence path printed by the apply:

```bash
./ops/proxmox/qemu-host/reconcile-identity.py \
  --host snowdrop rollback \
  --evidence ~/.local/state/infra/qemu-identity/<before.json> \
  --confirm rollback:snowdrop:111
```

Rollback also requires the VM to be stopped and changes only `name` and `tags`. Preserve sandbox disks and cloud-init data by default; destruction or reconstruction requires separate explicit approval.
