# Runbook — Mimosa

Mimosa is the NixOS web VM on Iris and owns the J12Z website under `services/j12zdotcom/`.

## Read-only checks

```bash
just host-check mimosa
nix flake check --no-build
```

## Deployment

Build the Mimosa closure on Magnolia, then switch on Mimosa using `nixos-rebuild switch --flake .#mimosa` so the closure substitutes from Magnolia's cache. See `docs/MIMOSA_WEBSERVER_SETUP.md` for application details.

The first deployment of the editorial fast-release boundary also requires the dedicated Cloudflare Cache Purge token and zone ID in the Mimosa SOPS manifest. After that one normal NixOS switch, content-only activation and rollback do not rebuild NixOS or restart Astro, Core or SurrealDB.

## Editorial static releases

The full validation, upload, activation, status and rollback procedure is documented in [`services/j12zdotcom/README.md`](./services/j12zdotcom/README.md).

Read-only status:

```bash
ssh mimosa 'sudo j12z-content-release status --root /var/lib/j12zdotcom-content-releases'
```

Activation and rollback are explicit runtime mutations and must use the declared systemd units; never replace `current` manually.

## Recovery

Bootstrap with `.#mimosa-bootstrap` only when required, deploy the full Mimosa closure, restore secrets through SOPS and verify the web endpoints. VM creation, boot and DNS changes require separate approval.
