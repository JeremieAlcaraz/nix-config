# Runbook — Acacia

The inventory declares Acacia as an Ubuntu development VM on Crocus. The separate Packer project describes a Debian template, so its ability to reproduce this VM is unverified. VMID, storage and access policy are declared in `inventory.yaml`; Packer sources are under `packer/` and host provisioning helpers under `scripts/provision/`.

## Read-only checks

```bash
just host-check acacia
just packer-acacia-validate
```

`host-check` only queries the Proxmox VM boundary. Packer validation may require the local ignored variables file but does not create a VM.

## Build or recreation

Review `packer/README.md` and `scripts/provision/README.md`, and resolve the Ubuntu/Debian discrepancy before selecting a reconstruction method. Template builds, VM creation, boot and deletion are runtime mutations and require a separate explicit approval. Never commit `*.pkrvars.hcl` credentials.

## Recovery

The reconstruction path is not certified: first identify and validate a source that reproduces the intended Ubuntu VM, then plan recreation with the stable inventory identity and validate SSH and the development toolchain. No application data restore is declared.
