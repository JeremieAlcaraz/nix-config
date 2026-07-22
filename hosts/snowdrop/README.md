# Snowdrop

Snowdrop is Crocus VMID 111, a stopped Ubuntu 24.04 sandbox used for dotfile and machine-configuration experiments.

Its canonical identity is owned by `hosts/snowdrop/inventory.yaml`:

- Proxmox name and guest hostname: `snowdrop`
- VMID: `111`
- Hypervisor: `crocus`
- Storage: `local-zfs`
- Historical name: `ubuntu-vm-config` in `metadata.legacy_names`

## Management

```bash
just host-apply snowdrop          # offline dry-run
just host-apply snowdrop apply    # exact reviewed cold rename
just host-check snowdrop          # read-only runtime identity check
```

The apply helper refuses a running or locked VM, records rollback evidence outside Git, and permits only `name` and `tags` to change. Guest convergence and final boot verification are deliberately separate:

```bash
just snowdrop-apply-guest guest:snowdrop:111
just snowdrop-verify-boot boot:snowdrop:111
```

The first command uses the QEMU Guest Agent to run only `hostnamectl set-hostname snowdrop` when the already-converged cloud-init identity did not update an initialized guest. The second is read-only inside the guest. Both gracefully shut down and confirm that VMID 111 is stopped again.
