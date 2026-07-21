# Fleet inventory normalization — 2026-07-21

## Outcome

Issue #592 converted the remaining managed fleet to the v1 host inventory contract without changing Proxmox, Tailscale, Notion, services, data or secret values.

Final static validation result:

```text
SUMMARY v1=41 legacy=0 ok=41 warn=0 fail=0
```

The migration deliberately normalizes machine facts and relationships only. Canonical folder skeleton convergence remains #612; generated fleet indexing and live reconciliation remain #593; Notion synchronization remains #594.

## Added Proxmox nodes

| Host | Kind | Capacity recorded | Guests remain first-class |
|---|---|---|---|
| `crocus` | `proxmox-node` | 4 cores, 16 GiB, `local-zfs` | yes |
| `iris` | `proxmox-node` | 8 threads, 16 GiB, `local-zfs` | yes |
| `muscari` | `proxmox-node` | 4 cores, 16 GiB, `local-zfs` | yes |

## Added or classified QEMU guests

| Canonical host | Parent | VMID | Classification |
|---|---|---:|---|
| `magnolia` | Muscari | 100 | active NixOS production VM |
| `whitelily` | Muscari | 102 | retired NixOS archive identity; VM absent |
| `mimosa` | Iris | 103 | active NixOS production VM |
| `dandelion` | Muscari | 105 | active NixOS Gitea VM |
| `hawthorn` | Crocus | 107 | active linked NixOS VM from Verbena |
| `myosotis` | Crocus | 108 | active full-clone NixOS VM from Verbena |
| `snowdrop` | Crocus | 111 | stopped Ubuntu sandbox, observed legacy Proxmox name `ubuntu-vm-config` |
| `acacia` | Crocus | 133 | active Ubuntu development VM |

The name `snowdrop` was collision-checked against Git, current Proxmox names, Tailscale names and Notion search results. #592 records the canonical desired identity but performs no runtime rename.

## Migrated Crocus LXC inventories

The following legacy top-level inventories now use v1 and carry explicit placement, resources, LXC safety fields, Debian 13, identity, workloads, backup posture, secret ownership and management boundaries:

```text
aster       CT112  active / sandbox
calendula   CT110  active / production
hyacinth    CT113  active / lab
camellia    CT114  active / production
clover      CT115  active / production
bellflower  CT116  active / production
fuchsia     CT117  active / production
larkspur    CT118  active / production
carnation   CT119  active / production
```

`seedling` CT106 is now a v1 LXC template. `foxglove` CT109 is explicitly `missing`: its historical identity remains documented, but no recreation or start was attempted.

Live read-only inspection confirmed that the active Crocus LXC guests are unprivileged Debian 13 containers with nesting, `/dev/net/tun`, DHCP on `vmbr0`, stopped-default `onboot`, no protection flag and the recorded resource/tag contracts. Unsupported live feature details such as `fuse=1` and `keyctl=1` remain observable drift inputs for #593 rather than being hidden.

## Physical and external machines

- `marigold`: active ARM64 nix-darwin physical workstation;
- `orchid`: active Android external device managed through Termux/ADB/Tailscale workflows;
- `poppy`: retired Debian/PBS physical host with archive and recovery contracts only.

## Secret boundary

No encrypted manifest or real secret value was modified. Existing SOPS manifests remain authoritative. Runtime-only machines received `.yaml.example` key contracts and Markdown ownership documentation containing placeholders only.

## Observed runtime exception outside #592

A read-only preflight found Muscari VMID 101 `edelweiss` unexpectedly running with `template: 0` and its network link disabled. Verbena remained stopped with `template: 1`.

This conflicts temporarily with the #599 desired contract, but task history and Gitea show that #611 is actively sanitizing the inherited Whitelily guest identity. #592 performs no runtime mutation and did not stop, convert or otherwise modify Edelweiss. Ownership of returning VMID 101 to the stopped template contract remains with #611 and its separately approved runtime workflow.

## Validation boundary

This evidence proves repository schema, relationship and ownership consistency. It does not claim that every active service was restarted, restored or destructively recovered. Runtime actions remain separately approved operations.
