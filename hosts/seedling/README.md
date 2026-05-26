# seedling

`seedling` is the target flower name for CT `106`, currently named `debian-ct-template-tailscale-ready` on `crocus`.

## Why it exists

It is the Debian LXC template used to create clone-and-boot containers with SSH, Tailscale and `/dev/net/tun` already prepared.

## Scope

This directory currently declares identity and intent only. It does not rebuild or modify the template.

## Provisioning

The LXC flow is based on `/skill:pve-ct-provider` and the local provider repo `~/code/pve-ct-provider`.

CT `106` is sensitive because it contains Tailscale auto-join material. Do not expose `/etc/tailscale-template/authkey`.
