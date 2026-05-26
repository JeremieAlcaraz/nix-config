# seedling

`seedling` is the target flower name for CT `106`, currently named `debian-ct-template-tailscale-ready` on `crocus`.

## Why it exists

It is the Debian LXC template used to create clone-and-boot containers with SSH, Tailscale SSH and `/dev/net/tun` already prepared.

The goal is speed and repeatability: new LXC hosts can be cloned from this template, boot, auto-join the tailnet, regenerate local identities and become reachable without hand-installing the base OS each time.

## Current state

Observed read-only on 2026-05-25:

- CTID: `106`
- Proxmox node: `crocus`
- Proxmox state: `stopped`
- Proxmox template: `template: 1`
- OS type: Debian LXC
- Rootfs: `local-zfs:basevol-106-disk-0,size=100G`
- Resources: 2 cores, 2048 MiB RAM, 2048 MiB swap
- LXC features: `nesting=1`, unprivileged container, `/dev/net/tun` bind mount

## Provisioning source

The LXC flow is based on `/skill:pve-ct-provider` and the local provider repo:

```txt
~/code/pve-ct-provider
```

`infra` documents the template identity, safety constraints and expected checks. Low-level CT creation remains delegated to the provider flow.

## Sensitive material

CT `106` contains Tailscale auto-join material at:

```txt
/etc/tailscale-template/authkey
```

Never print, copy, paste, commit, screenshot or log this value. Documentation must only mention the path and rotation procedure, never the secret contents.

## First-boot behavior expected for clones

Clones are expected to:

- regenerate `/etc/machine-id`;
- regenerate SSH host keys;
- run Tailscale auto-join when not already authenticated;
- enable Tailscale SSH;
- advertise the new host with its own hostname.

If a clone does not get a unique machine-id, SSH host keys and Tailscale identity, it must be considered unsafe to keep.

## Clone modes

Preferred defaults:

- linked clone for disposable/test/dev hosts where speed and storage efficiency matter;
- full clone for long-lived production-ish hosts where independence from the template base volume matters.

Record the chosen mode in the target host `inventory.yaml` or runbook when creating a new LXC host.

## Scope of this directory

This directory documents the current template and safety model. It does not rebuild, refresh or rotate the template by itself.
