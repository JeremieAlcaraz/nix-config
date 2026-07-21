# Acacia

Acacia is an Ubuntu 24.04 development VM on Crocus (VMID 133), produced through the Packer and provisioning definitions in this directory.

The host is not NixOS. Its operating contract is Packer/cloud-init plus the scripts under `provision/`; no `configuration.nix` or `hardware-configuration.nix` belongs here.
