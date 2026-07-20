{ config, pkgs, ... }:

{
  imports = [
    ./hardware-configuration.nix
    (import ../../modules/home-manager/sops.nix { defaultSopsFile = ../../hosts/magnolia/secrets/magnolia.yaml; })
    ../../modules/home-manager/tailscale.nix
    ../../modules/home-manager/tailscale-dns.nix   # Configuration DNS pour MagicDNS
    ../../modules/home-manager/nix-serve.nix
    ../../modules/home-manager/github-actions.nix  # Clés SSH pour GitHub Actions
    ../../modules/home-manager/deployment.nix      # Clé SSH pour déploiement et GitHub
    ../../modules/monitoring/node-exporter.nix
    ../../modules/monitoring/promtail.nix
  ];

  system.stateVersion = "25.05";

  # Réseau
  networking.hostName = "magnolia";  # Infrastructure Proxmox
  networking.useDHCP = true;
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "none";
    openFirewall = false;
  };

  # Swapfile déclaratif (8 Go)
  swapDevices = [
    {
      device = "/swapfile";
      size = 8192; # MiB
    }
  ];

  # Permissions pour le dépôt j12zdotcom
  # jeremie doit pouvoir faire git fetch/reset sans sudo
  systemd.tmpfiles.rules = [
    "d /etc/j12zdotcom 0755 jeremie users - -"
    "Z /etc/j12zdotcom 0755 jeremie users - -"  # Applique récursivement
  ];
}
