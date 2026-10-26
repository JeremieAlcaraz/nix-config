# Runbook — Hawthorn

Hawthorn is the NixOS public gateway VM on Crocus. The Caddy and Cloudflare Tunnel module is owned by `services/public-gateway/`.

## Démarrage Proxmox

`spec.qemu.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot hawthorn check`. Convergence autorisée :
`just guest-onboot hawthorn apply hawthorn:107` (aucun redémarrage).

## Read-only checks

```bash
just host-check hawthorn
python3 scripts/garage/check-endpoint-policy.py
nix flake check --no-build
```

## Deployment

Build the Hawthorn system closure on Magnolia, then switch on Hawthorn using the cache-first repository deployment workflow. A switch, tunnel restart or DNS change is runtime-mutating and must be approved separately.

## Recovery

Recreate from the declared Verbena template only after reviewing VM identity and networking. Deploy the NixOS closure, inject SOPS material through the normal activation path, then verify Caddy and tunnel health read-only.
