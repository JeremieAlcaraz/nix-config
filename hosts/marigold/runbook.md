# Runbook — Marigold

Marigold is the physical macOS development workstation managed by nix-darwin. It is the controller for this infrastructure repository.

## Read-only checks

```bash
just host-check marigold
nix flake check --no-build
```

## Apply

```bash
darwin-rebuild switch --flake .#marigold
```

A Darwin switch changes the local workstation and must be intentionally invoked outside repository-only migrations.

## Recovery

Restore access to the repository and SOPS age material, install Nix and nix-darwin, then apply `.#marigold`. Keep machine-specific secrets out of Git.
