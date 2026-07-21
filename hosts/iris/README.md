# Iris

Iris is a physical Proxmox VE node in the `homelab` cluster. It currently hosts the NixOS VM `mimosa`.

This directory is the declarative owner of the node identity. Guest declarations remain under their own `hosts/<name>/` directories.

Runtime changes to Iris require a separate reviewed operation; inventory maintenance is read-only.
