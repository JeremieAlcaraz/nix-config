# Node-local NixOS template pair

This tooling manages the two independent QEMU templates that serve the same role on non-shared `local-zfs` storage:

| Canonical identity | Node | VMID | Role |
| --- | --- | ---: | --- |
| `edelweiss` | Muscari | 101 | `nixos-minimal-template` |
| `verbena` | Crocus | 104 | `nixos-minimal-template` |

Git folder, `metadata.name`, `spec.identity.hostname`, Proxmox name, and Machines title use the canonical identity. Tags and documentation carry the shared role. There is deliberately no `runtime_name` alias.

## Modes

```bash
# Offline and non-mutating
just nixos-template-normalize edelweiss dry-run

# Remote read-only
just host-check edelweiss
just nixos-template-pair-check

# Runtime mutation, blocked without repeated identity
just nixos-template-normalize edelweiss apply edelweiss
```

`normalize.sh` preserves VMID, disks, volume identifiers, MAC, UUIDs, template state, and stopped state. It refuses to mutate a running guest, a non-template, or a guest whose foundational disk/network/firmware profile differs. Before mutation it persists the complete Proxmox config under `${XDG_STATE_HOME:-~/.local/state}/infra/nixos-template-pair/` and prints its SHA-256 for rollback evidence.

The pair checker compares the semantic profile while intentionally ignoring node-local volume IDs, MAC addresses, UUIDs, Proxmox digests, and optional raw-format spelling. It requires:

- Q35, OVMF, QEMU agent, 4 cores, 4096 MiB RAM;
- VirtIO SCSI and a 32 GiB `learnix-root` disk on local `local-zfs`;
- VirtIO networking on `vmbr0` with firewall enabled;
- boot order `scsi0;net0` and no installer ISO;
- canonical name, role/identity tags, stopped state, and `template: 1`.

Disposable clone tests are intentionally separate because they create and delete Proxmox objects. They require explicit reviewed approval and must be full clones on the source node; Proxmox does not permit `qm clone --target` from non-shared source storage.

The approved 2026-07-21 smoke tests passed on both nodes and were cleaned up completely. Evidence and the discovered guest-image identity limitation are recorded in [`docs/inventory/NIXOS-TEMPLATE-SMOKE-2026-07-21.md`](../../../docs/inventory/NIXOS-TEMPLATE-SMOKE-2026-07-21.md).
