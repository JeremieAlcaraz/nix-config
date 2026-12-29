{ config, pkgs, nixpkgs-unstable, ... }:

let
  unstablePkgs = import nixpkgs-unstable {
    system = "x86_64-linux";
  };
in
{
  imports = [
    ./hardware-configuration.nix
    (import ../../nix/modules/home-manager/sops.nix { defaultSopsFile = ../../hosts/mimosa/secrets/mimosa.yaml; })
    ../../nix/modules/home-manager/tailscale.nix
    ../../nix/modules/home-manager/tailscale-dns.nix   # Configuration DNS pour MagicDNS
    ../../nix/modules/home-manager/github-actions.nix  # Clés SSH pour GitHub Actions
    ../../nix/modules/monitoring/node-exporter.nix
    ../../nix/modules/monitoring/promtail.nix
    ../../nix/modules/monitoring/mimiflow-agent.nix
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

  # Keep a short rollback window while staying below the 80% root disk alert
  # on the small 31G volume. Hashed Astro assets are copied to /var/lib with
  # their own retention in webserver.nix, so Nix generations can be tighter.
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 7d";
  };

  # Deduplicate identical files in /nix/store and ask Nix to garbage collect
  # during builds before root reaches the Grafana 80% disk alert threshold.
  # On the 31G root volume, 6 GiB free is roughly the alert boundary; after GC,
  # target 8 GiB free to leave a useful safety margin.
  nix.optimise = {
    automatic = true;
    dates = [ "weekly" ];
  };

  # Nix build settings
  nix.settings = {
    sandbox = true;  # Garder la sandbox activée (sécurité)
    min-free = 6442450944; # 6 GiB: trigger GC near the 80% alert boundary
    max-free = 8589934592; # 8 GiB: target after automatic low-space GC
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
