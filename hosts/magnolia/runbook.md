# Runbook — Magnolia

Magnolia is NixOS VM 100 on Muscari and provides the fleet binary cache. It is the build and deployment orchestrator for NixOS hosts.

## Démarrage Proxmox

`spec.qemu.onboot: true` déclare le démarrage automatique. Vérification :
`just guest-onboot magnolia check`. Convergence autorisée :
`just guest-onboot magnolia apply magnolia:100` (aucun redémarrage).

## Read-only checks

```bash
just host-check magnolia
nix flake check --no-build
```

## Deployment workflow

From Magnolia, `ra` builds all target closures and fills the cache; `da` asks each reachable target to switch locally. Do not run `nixos-rebuild switch --flake .#<other-host>` locally on Magnolia.

## Recovery

Recreate the VM only after explicit approval, deploy `.#magnolia`, restore required SOPS material, and verify that `nix-serve` exposes closures before resuming fleet deployments.
