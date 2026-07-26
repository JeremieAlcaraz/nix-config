# Nix subsystem

This directory contains the shared Nix implementation for the multi-runtime `infra` repository.

- `outputs.nix` assembles the root flake outputs.
- `dev-shell.nix` provides optional Nix/SOPS/Packer tooling.
- `modules/` contains reusable NixOS and Home Manager modules.
- `home/` contains Home Manager configurations.

Machine identity, placement and workload ownership do **not** live here. Their source of truth is `hosts/<host>/inventory.yaml`, while host-specific Nix configuration remains in `hosts/<host>/configuration.nix`.

The root `flake.nix` intentionally stays small so standard commands such as `nix build .#...` keep working without presenting Nix as the repository-wide control plane.
