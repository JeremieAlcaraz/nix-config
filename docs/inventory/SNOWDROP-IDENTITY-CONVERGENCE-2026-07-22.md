# Snowdrop identity convergence — 2026-07-22

Issue: #613

## Boundary

Crocus VMID 111 was converged from the historical Proxmox and guest identity `ubuntu-vm-config` / `ubuntu` to the canonical Git identity `snowdrop`.

The operation preserved the VMID, both storage volumes, MAC address, bridge, SMBIOS UUID, VM generation ID, SSH keys, CPU, memory and Ubuntu sandbox role. No storage migration, reconstruction, application, Tailscale, Notion, secret, data or Nix mutation occurred.

The VM was stopped and unlocked before each cold identity operation. The two approved guest boots ended with graceful shutdown and VMID 111 back in stopped state.

## Collision review

Read-only checks found:

- exactly one canonical `snowdrop` inventory in Git;
- no existing Proxmox guest named `snowdrop` before convergence;
- no Tailscale device named `snowdrop`, `ubuntu-vm-config` or `ubuntu`;
- no exact Notion search result titled `snowdrop`.

Notion remains untouched. Issue #594 owns the later Git-to-Machines synchronization.

## Desired identity

| Property | Before | After |
| --- | --- | --- |
| Proxmox name | `ubuntu-vm-config` | `snowdrop` |
| Generated cloud-init hostname | `ubuntu-vm-config` | `snowdrop` |
| Guest hostname | `ubuntu` | `snowdrop` |
| Tags | `config;crocus;sandbox;ubuntu;vm` | `crocus;sandbox;snowdrop;ubuntu;vm` |
| VMID | 111 | 111 |
| Power state | stopped | stopped |

The historical name remains only under `metadata.legacy_names` and dated evidence.

## Fail-closed workflow

`ops/proxmox/qemu-host/reconcile-identity.py` provides:

```bash
just qemu-identity snowdrop dry-run
just qemu-identity snowdrop check
just qemu-identity snowdrop apply snowdrop:111
just snowdrop-apply-guest guest:snowdrop:111
just snowdrop-verify-boot boot:snowdrop:111
```

The cold apply requires a stopped and unlocked VM and accepts only the canonical or declared legacy name. It records mode-0600 evidence, modifies only `name` and `tags`, compares all immutable config afterward and verifies the generated cloud-init hostname.

Because VMID 111 was already initialized, cloud-init correctly generated `hostname: snowdrop` but did not replace its existing local hostname. The separate approved `apply-guest` boot therefore ran only:

```bash
hostnamectl set-hostname snowdrop
```

through the QEMU Guest Agent. A second `verify-boot` performed no guest mutation, independently observed `snowdrop`, gracefully shut down and confirmed stopped state.

Rollback is bound to the exact host, VMID and captured evidence. Offline fixtures prove restoration of the previous name and tags while refusing running, locked, mismatched or out-of-scope targets.

## Runtime evidence

| Stage | SHA-256 |
| --- | --- |
| Original stopped configuration | `ac5c46b486c7f9502f8549dda3bc45b330986e9b061bb55caef1c8fae555c95d` |
| Reviewed cold apply retry | `3382270481990aa45cbcbc1073602854166d353d0586eb3370ab3c6687b13848` |
| Guest hostname convergence boot | `d41b79763b594333258a61916f6ce1328f231ee126616064cc6840e6ed82c98c` |
| Independent verification boot | `adac705ca2975c031d369a5d20f61676f56af7c8a69f57483725f64b52629699` |

All evidence lives outside Git under `~/.local/state/infra/qemu-identity/` with mode `0600`. SSH keys and cloud-init password fields are represented only by hashes and lengths in these documents.

## Apply retry note

The first cold apply exposed a remote-shell quoting defect for Proxmox semicolon-separated tags. `qm set` accepted the new name and first tag before the remote shell interpreted the remaining tag segments as commands and returned exit 127. The VM remained stopped; no immutable configuration changed.

The helper was immediately corrected to shell-quote every remote SSH argument with `shlex.quote`, a regression test was added, and the apply then converged the complete reviewed tag set. The original before snapshot remains the authoritative rollback evidence. A normalized comparison against that original snapshot proves that only `name`, `tags` and the Proxmox digest changed.

## Final state and reconciliation

- Proxmox name: `snowdrop`
- Tags: `crocus;sandbox;snowdrop;ubuntu;vm`
- Guest hostname through QEMU Guest Agent: `snowdrop`
- State: stopped, unlocked
- Tailscale identity collision: none

Live reconciliation after removing the tracked Snowdrop exceptions:

| Category | Count |
| --- | ---: |
| OK | 442 |
| Modeled drift | 0 |
| Observed/unsupported | 31 |
| Allow-listed | 0 |
| Fail | 0 |
