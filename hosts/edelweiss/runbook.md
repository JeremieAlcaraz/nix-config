# Runbook — Edelweiss

## Contract

- Proxmox node: `muscari`
- VMID: `101` (stable)
- Storage: node-local `local-zfs`
- State: stopped QEMU template (`template: 1`)
- Canonical name: `edelweiss`
- Paired role: `nixos-minimal-template`

The template is never migrated as part of this workflow and is never deleted automatically. Disk volume identifiers, EFI UUIDs, SMBIOS UUIDs, MAC addresses, and disk contents are preserved.

## Offline plan

```bash
just nixos-template-normalize edelweiss dry-run
```

This performs no SSH or runtime mutation.

## Read-only conformance check

```bash
just host-check edelweiss
just nixos-template-pair-check
```

The check ignores legitimate node-local identity fields but requires the shared operational profile, no installer ISO, stopped state, and template flag.

## Apply — explicit approval required

After reviewing the dry-run and obtaining explicit approval:

```bash
just nixos-template-normalize edelweiss apply edelweiss
```

The preflight refuses a running guest or a non-template. The apply renames and normalizes configuration only; it neither starts nor deletes VMID 101 and does not rewrite `scsi0` or `efidisk0`.

## Disposable clone smoke test

Not part of normalization. A full clone must stay on Muscari because `local-zfs` is not shared. Creation, boot, inspection, shutdown, and deletion each require a separately reviewed plan; deletion requires explicit approval.

## Rollback

Use the captured pre-change config from the approved change window to restore name, tags, boot order, media attachment, description, and profile fields. Do not alter disk volume identifiers. Verify afterward:

```bash
just host-check edelweiss
```
