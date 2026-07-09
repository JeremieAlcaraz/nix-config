{
  # Configuration centralisée du projet
  # Ce fichier contient toutes les variables globales qui peuvent être réutilisées
  # dans les modules NixOS, les scripts, et les déploiements.

  # Configuration Git forge (Gitea vs GitHub)
  gitForge = {
    # Type actuel : "gitea" ou "github"
    # Changer cette valeur pour basculer entre Gitea et GitHub
    type = "gitea";

    gitea = {
      # HTTP URL - Pour les VMs qui font seulement du pull (read-only)
      # Utilise le hostname MagicDNS Tailscale (résolu automatiquement)
      url = "http://dandelion:3000";
      domain = "dandelion:3000";
      host = "dandelion";
      port = 3000;

      # SSH URLs - Pour Magnolia et Mac qui peuvent push
      # Format: gitea@dandelion:username/repo.git
      sshUrl = "gitea@dandelion:jeremiealcaraz/infra.git";
      sshHost = "gitea@dandelion";
    };

    github = {
      url = "https://github.com";
      domain = "github.com";
      host = "github.com";
      port = 443;
    };
  };

  # URLs et domaines courants du projet
  services = {
    # n8n automation server
    n8n = {
      url = "https://n8n.jeremiealcaraz.com";
    };

    # Site web principal
    website = {
      url = "https://jeremiealcaraz.com";
    };
  };

  # Inventaire complet de l'infrastructure
  # Single source of truth pour tous les hosts (NixOS + non-NixOS)
  # Exploitable par Nix pour générer configs, scripts, diagrammes
  infrastructure = {
    # --- Proxmox nodes (Debian, pas gérés par NixOS) ---
    muscari = {
      role = "Proxmox node 1 - Hyperviseur principal";
      os = "debian";
      managed = false;
      tailscaleIp = "192.0.2.20";
      vms = [ "magnolia" "mimosa" "dandelion" "hawthorn" ];
    };
    crocus = {
      role = "Proxmox node 2 - Hyperviseur secondaire";
      os = "debian";
      managed = false;
      tailscaleIp = "192.0.2.20";
      vms = [ "whitelily" "myosotis" ];
    };
    iris = {
      role = "Proxmox node 3 - Hyperviseur secondaire";
      os = "debian";
      managed = false;
      tailscaleIp = "192.0.2.20";
      vms = [ ];
    };
    daisy = {
      role = "Proxmox node 4 - Noeud applicatif principal pour CT LXC legers";
      os = "debian";
      managed = false;
      tailscaleIp = "192.0.2.20";
      services = [ "proxmox-ve" ];
      workloads = {
        preferred = true;
        target = "CT LXC dedies et legers pour nouveaux services et workloads ex-poppy";
        runtimePreference = "process-compose first; podman/nerdctl only when already declared or needed";
      };
      storage = {
        primary = "local-zfs";
        pool = "rpool";
        disk = "1TB NVMe single-disk ZFS";
      };
    };
    poppy = {
      role = "Proxmox Backup Server - Noeud backup dedie (PBS + sync Google Drive)";
      os = "debian";
      managed = false;
      tailscaleIp = "192.0.2.20";
      services = [ "proxmox-backup-server" "rclone-sync" ];
    };

    # --- VMs NixOS (gérées par flake.nix) ---
    magnolia = {
      role = "Builder / Deployer / Cache binaire (nix-serve :5000)";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "muscari";
    };
    hawthorn = {
      role = "Gateway - Point d'entree web (Caddy + Cloudflare Tunnel)";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "muscari";
    };
    mimosa = {
      role = "Web - Site jeremiealcaraz.com";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "muscari";
    };
    dandelion = {
      role = "Gitea - Serveur Git auto-heberge";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "muscari";
    };
    whitelily = {
      role = "n8n - Serveur d'automatisation";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "crocus";
    };
    myosotis = {
      role = "Observabilite - Grafana, Loki, VictoriaMetrics";
      os = "nixos";
      managed = true;
      tailscaleIp = "192.0.2.20";
      host = "crocus";
    };
  };

  # Configuration réseau Tailscale
  tailscale = {
    network = "192.0.2.20/16";

    # IPs Tailscale (fallback, préférer les hostnames MagicDNS)
    hosts = {
      muscari = "192.0.2.20";
      crocus = "192.0.2.20";
      iris = "192.0.2.20";
      daisy = "192.0.2.20";
      magnolia = "192.0.2.20";
      dandelion = "192.0.2.20";
      whitelily = "192.0.2.20";
      mimosa = "192.0.2.20";
      hawthorn = "192.0.2.20";
      myosotis = "192.0.2.20";
      poppy = "192.0.2.20";
    };

    # Hosts monitorés par VictoriaMetrics (scrape métriques Node Exporter)
    # Ajouter un host ici = automatiquement scrapé par myosotis
    # Utilise les hostnames MagicDNS (pas les IPs) pour la résilience
    # `poppy` is intentionally excluded while the old PBS node is offline.
    # Re-add it when the replacement/new PBS is online and node_exporter is reachable.
    monitoredHosts = [ "magnolia" "hawthorn" "mimosa" "dandelion" "whitelily" "muscari" "crocus" "iris" "daisy" ];
  };
}
