{ config, lib, pkgs, nixpkgs-unstable, ... }:

{
  imports = [
    ./hardware-configuration.nix
    (import ../../nix/modules/home-manager/sops.nix { defaultSopsFile = ../../hosts/magnolia/secrets/magnolia.yaml; })
    ../../nix/modules/home-manager/tailscale.nix
    ../../nix/modules/home-manager/tailscale-dns.nix   # Configuration DNS pour MagicDNS
    ../../nix/modules/home-manager/nix-serve.nix
    ../../nix/modules/home-manager/github-actions.nix  # Clés SSH pour GitHub Actions
    ../../nix/modules/home-manager/deployment.nix      # Clé SSH pour déploiement et GitHub
    ../../nix/modules/monitoring/node-exporter.nix
    ../../nix/modules/monitoring/promtail.nix
  ];

  system.stateVersion = "25.05";

  # Magnolia sert de cache à la flotte : dédupliquer le store sans supprimer
  # les fermetures non enracinées ni les générations de retour arrière.
  nix.gc.automatic = false;
  nix.optimise = {
    automatic = true;
    dates = [ "Sun *-*-* 04:30:00" ];
  };
  systemd.timers.nix-optimise.timerConfig.Persistent = lib.mkForce false;

  # Réseau
  networking.hostName = "magnolia";  # Infrastructure Proxmox
  networking.useDHCP = true;
  services.tailscale = {
    enable = true;
    # Tailscale Services need a recent client to route VIPs without accepting
    # every advertised subnet, including Magnolia's own LAN.
    package = nixpkgs-unstable.legacyPackages.${pkgs.system}.tailscale;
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
