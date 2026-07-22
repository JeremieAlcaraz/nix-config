# Runbook — Acacia

Acacia is the Ubuntu development VM declared by Packer on Crocus. VMID, storage and access policy are authoritative in `inventory.yaml`; Packer sources remain under `packer/` and host provisioning helpers under `provision/` during the documented compatibility window.

## Read-only checks

```bash
just host-check acacia
just packer-acacia-validate
```

`host-check` only queries the Proxmox VM boundary. Packer validation may require the local ignored variables file but does not create a VM.

## Build or recreation

Review `packer/README.md` and `provision/README.md`. Template builds, VM creation, boot and deletion are runtime mutations and require a separate explicit approval. Never commit `*.pkrvars.hcl` credentials.

## Recovery

Rebuild from the declared Packer template, recreate the VM with the stable inventory identity, then validate SSH access and the development toolchain. No application data restore is declared.
