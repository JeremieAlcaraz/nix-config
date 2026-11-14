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

A full-clone smoke test was explicitly approved and completed on disposable VMID 9101; the clone booted NixOS 24.11, answered through QEMU Guest Agent, shut down gracefully, and was fully deleted. See [`docs/history/certifications/2026-07-21-nixos-template-smoke.md`](../../docs/history/certifications/2026-07-21-nixos-template-smoke.md).

After #611, the source image boots a neutral `nixos-template` profile with Tailscale disabled. Persistent Tailscale state, machine ID and SSH host keys are absent from the source. The template NIC carries `link_down=1`, so every clone starts offline.

Before enabling a durable clone's NIC, apply its final NixOS configuration and hostname, confirm fresh machine/SSH identity generation, and verify that no retired Tailscale identity appears. Future full clones must stay on Muscari because `local-zfs` is not shared and require a separately reviewed creation/deletion plan.

## Rollback

Use the captured pre-change config from the approved change window to restore name, tags, boot order, media attachment, description, and profile fields. Do not alter disk volume identifiers. Verify afterward:

```bash
just host-check edelweiss
```
