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

The pair checker compares the semantic profile while intentionally ignoring node-local volume IDs, MAC addresses, UUIDs, Proxmox digests, and optional raw-format spelling. A second read-only checker mounts the stopped root volume with `ro,noload` and verifies the generalized guest image. Together they require:

- Q35, OVMF, QEMU agent, 4 cores, 4096 MiB RAM;
- VirtIO SCSI and a 32 GiB `learnix-root` disk on local `local-zfs`;
- VirtIO networking on `vmbr0` with firewall enabled and `link_down=1`;
- boot order `scsi0;net0` and no installer ISO;
- canonical Proxmox name, role/identity tags, stopped state, and `template: 1`;
- neutral guest hostname `nixos-template`;
- no persistent Tailscale state, machine ID, or SSH host keys in the source image.

Disposable clone tests are intentionally separate because they create and delete Proxmox objects. They require explicit reviewed approval and must be full clones on the source node; Proxmox does not permit `qm clone --target` from non-shared source storage.

The approved 2026-07-21 smoke tests passed on both nodes and were cleaned up completely. After #611, both source images were rebuilt to a neutral NixOS profile, identity material was cleared, and a second pair of full-clone tests proved that clones boot offline as `nixos-template` without Tailscale state. Evidence is recorded in [`docs/history/certifications/2026-07-21-nixos-template-smoke.md`](../../../docs/history/certifications/2026-07-21-nixos-template-smoke.md).

A clone intentionally starts with its virtual NIC disconnected. Provision the final hostname/configuration, regenerate machine identity and SSH keys, then explicitly remove `link_down=1`. Enabling networking before identity provisioning is a contract violation.
