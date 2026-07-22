# Runbook — Mimosa

Mimosa is the NixOS web VM on Iris and owns the J12Z website under `services/j12zdotcom/`.

## Read-only checks

```bash
just host-check mimosa
nix flake check --no-build
```

## Deployment

Build the Mimosa closure on Magnolia, then switch on Mimosa using `nixos-rebuild switch --flake .#mimosa` so the closure substitutes from Magnolia's cache. See `docs/MIMOSA_WEBSERVER_SETUP.md` for application details.

## Recovery

Bootstrap with `.#mimosa-bootstrap` only when required, deploy the full Mimosa closure, restore secrets through SOPS and verify the web endpoints. VM creation, boot and DNS changes require separate approval.
