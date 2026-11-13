# Acacia

The inventory declares Acacia as an Ubuntu 24.04 development VM on Crocus (VMID 133). Its current OS was not verified during the documentation audit because the VM was stopped. The Packer project in this directory instead describes a Debian template; do not assume it reproduces the declared Ubuntu VM until that discrepancy is resolved.

The host is not NixOS. The available Packer/cloud-init definitions and provisioning scripts live under `packer/` and `scripts/provision/`; no `configuration.nix` or `hardware-configuration.nix` belongs here.
