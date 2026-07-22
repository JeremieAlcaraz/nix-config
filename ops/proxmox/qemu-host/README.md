# Reusable QEMU host scaffold

Generate a first-class Proxmox VM declaration without creating or changing a VM.

Dry-run:

```bash
just qemu-host-scaffold example-vm 140 muscari
```

Create local files explicitly:

```bash
just qemu-host-scaffold example-vm 140 muscari apply
```

The scaffold creates inventory, documentation, safe provision/apply/check placeholders, an empty `services/` directory and `secrets/example-vm.yaml.example`. It never creates the encrypted manifest automatically and never contacts Proxmox, SSH or Tailscale.

The generated inventory starts with a generic Debian scripts profile. Replace it with the reviewed NixOS flake or other host-specific OS contract before runtime provisioning.

## Reviewed identity reconciliation

For Snowdrop/Crocus VMID 111, use the fail-closed identity helper:

```bash
just qemu-identity snowdrop dry-run
just qemu-identity snowdrop check
just qemu-identity snowdrop apply snowdrop:111
just snowdrop-apply-guest guest:snowdrop:111
just snowdrop-verify-boot boot:snowdrop:111
```

Dry-run is offline. Check is remote read-only. Apply requires the VM to be stopped and unlocked, records mode-0600 rollback evidence, and allows only `name` and `tags` to change. VMID, disks, MAC, SMBIOS UUID, VM generation ID, SSH keys, resources, network and cloud-init network data are compared before and after.

Guest convergence and final verification are separate exact-confirmation modes. `apply-guest` runs only `hostnamectl set-hostname` through the QEMU Guest Agent when cloud-init did not update an already initialized guest. `verify-boot` is read-only inside the guest. Both gracefully shut the VM down, confirm stopped state and perform no Tailscale or Notion mutation.
