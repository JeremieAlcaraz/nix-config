# Public gateway

Hawthorn provides the public Caddy and Cloudflare Tunnel gateway as a NixOS service. The Nix module in this directory is imported by the host configuration; secrets stay in the host SOPS manifest.
