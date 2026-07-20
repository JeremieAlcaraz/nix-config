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
