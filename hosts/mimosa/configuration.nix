{ config, pkgs, nixpkgs-unstable, ... }:

let
  unstablePkgs = import nixpkgs-unstable {
    system = "x86_64-linux";
  };
in
{
  imports = [
    ./hardware-configuration.nix
    (import ../../modules/home-manager/sops.nix { defaultSopsFile = ../../secrets/mimosa.yaml; })
    ../../modules/home-manager/tailscale.nix
    ../../modules/home-manager/tailscale-dns.nix   # Configuration DNS pour MagicDNS
    ../../modules/home-manager/github-actions.nix  # Clés SSH pour GitHub Actions
    ../../modules/monitoring/node-exporter.nix
    ../../modules/monitoring/promtail.nix
  ];

  # Système
  system.stateVersion = "24.05";

  # Packages système requis pour les builds Nix
  environment.systemPackages = with pkgs; [
    cacert  # Certificats CA requis pour pnpm.fetchDeps et autres FODs
  ];

  # Réseau
  networking.hostName = "mimosa";  # Serveur web
  networking.useDHCP = true;

  # Configuration sops-nix pour la gestion des secrets
  sops = {
    secrets = {
      # Note: Le secret cloudflare-tunnel-token est défini dans webserver.nix
      # qui est importé uniquement dans la configuration "mimosa" complète
    };
  };

  # Configuration du site j12zdotcom
  # La configuration du serveur web est dans ./webserver.nix
  # Ce fichier est importé uniquement dans la configuration "mimosa" complète (via flake.nix)
  # La configuration "mimosa-bootstrap" n'importe PAS ce fichier pour éviter
  # les téléchargements npm pendant l'installation initiale
  # Note: mimosa.webserver.enable est activé dans flake.nix pour la config "mimosa"

  # Keep recent system generations and site store paths available long enough
  # for visitors with older cached HTML to still resolve hashed Astro assets.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 14d";
  };

  # Nix build settings
  nix.settings = {
    sandbox = true;  # Garder la sandbox activée (sécurité)
    # Certificats SSL pour toutes les Fixed Output Derivations (FOD)
    # Permet à pnpm.fetchDeps et autres FOD de valider les connexions HTTPS
    ssl-cert-file = "${pkgs.cacert}/etc/ssl/certs/ca-bundle.crt";
    # Accès DNS pour les FOD (requis car mimosa utilise le DNS Tailscale)
    extra-sandbox-paths = [ "/etc/resolv.conf" ];

    # Binary caches : sources de packages pré-compilés
    # Nix essaie chaque cache dans l'ordre jusqu'à trouver le package
    substituters = [
      "https://cache.nixos.org"  # Cache officiel NixOS (par défaut)
      "http://magnolia:5000"     # Notre cache local via Tailscale
    ];

    # Clés publiques pour vérifier les signatures des packages téléchargés
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "magnolia.cache:7MVdzDOzQsVItEh+ewmU4Ga8TOke40asmXY1p9nQhC0="
    ];
  };

  # Tailscale
  services.tailscale = {
    enable = true;
    # Keep Tailscale recent enough for `tailscale serve --service` support.
    package = unstablePkgs.tailscale;
    useRoutingFeatures = "none";
    # openFirewall géré par networking.firewall au-dessus
    openFirewall = false;
  };

}
