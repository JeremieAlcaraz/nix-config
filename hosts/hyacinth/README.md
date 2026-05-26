# hyacinth

`hyacinth` is the target flower name for CT `113`, currently named `hermes-runner` on `crocus`.

## Why it exists

It runs Hermes Agent in gateway mode for remote messaging access.

## Naming note

`iris` is intentionally not used because it is already the name of a Proxmox node / host in the infra.

## Scope

This scaffold records current state. A later task should install a proper systemd unit for the Hermes gateway.

## Provisioning

The CT is tracked as a `pve-ct-provider` LXC under `crocus`.
