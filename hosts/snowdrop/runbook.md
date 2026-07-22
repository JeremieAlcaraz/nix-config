# Runbook — Snowdrop

Snowdrop is Crocus VMID 111, currently used as an external dotfiles sandbox. The historical Proxmox name `ubuntu-vm-config` is tracked in `metadata.legacy_names`; runtime identity convergence is intentionally deferred to issue #613.

## Read-only check

```bash
just host-check snowdrop
```

The check addresses the VM by Crocus and VMID, so it does not require the deferred runtime rename.

## Operations and recovery

Do not rename, reboot or recreate the VM as part of repository layout work. Any identity convergence must follow #613 with explicit runtime approval. Preserve sandbox contents by default.
