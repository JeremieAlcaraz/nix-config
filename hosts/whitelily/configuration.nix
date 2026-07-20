{ config, pkgs, lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
    ./n8n.nix
    ./n8n-backup.nix
    (import ../../modules/home-manager/sops.nix { defaultSopsFile = ../../hosts/whitelily/secrets/whitelily.yaml; })
    ../../modules/home-manager/tailscale.nix
    ../../modules/home-manager/tailscale-dns.nix   # Configuration DNS pour MagicDNS
    ../../modules/monitoring/node-exporter.nix
    ../../modules/monitoring/promtail.nix
    ../../modules/monitoring/postgres-exporter.nix
  ];

  system.stateVersion = "25.05";

  # Réseau
  networking.hostName = "whitelily";  # VM n8n automation
  networking.useDHCP = true;
  services.tailscale = {
    enable = true;
    useRoutingFeatures = "none";
    openFirewall = false;
  };

  # Configuration sops-nix pour la gestion des secrets
  sops = {
    age = {
      # Utiliser UNIQUEMENT la clé age partagée (copiée depuis le Mac)
      keyFile = "/var/lib/sops-nix/key.txt";
      # Désactiver les clés SSH pour forcer l'utilisation de keyFile
      sshKeyPaths = [];
    };
    secrets = {
      # Secrets n8n (utilisés dans n8n.nix)
      "n8n/encryption_key" = { owner = "root"; group = "root"; mode = "0400"; };
      "n8n/basic_user" = { owner = "root"; group = "root"; mode = "0400"; };
      "n8n/basic_pass" = { owner = "root"; group = "root"; mode = "0400"; };
      "n8n/db_password" = { owner = "root"; group = "root"; mode = "0400"; };
      # Clé SSH pour le conteneur n8n (accès sans mot de passe à d'autres machines)
      "n8n_ssh/private_key" = { owner = "root"; group = "root"; mode = "0400"; };
      # Cloudflare Tunnel token (simplifié)
      "cloudflared/token" = { owner = "cloudflared"; group = "cloudflared"; mode = "0400"; };
      # GitHub token pour auto-update workflow
      "github/token" = { owner = "root"; group = "root"; mode = "0400"; };
    };
  };

   # ========================================================================
  # CONFIGURATION DU BACKUP AUTOMATISÉ N8N
  # ========================================================================
  
  services.n8n-backup = {
    enable = true;
    
    # Répertoire où créer les backups temporaires (avant upload GDrive)
    # Changé de /tmp à /var/backups/n8n pour plus de persistance
    backupDir = "/var/backups/n8n";
    
    # Fichier de log du backup
    logFile = "/var/log/n8n-backup.log";
    
    # Chemin dans Google Drive où stocker les backups
    # Le folder_id pointe vers le dossier "backups", donc on spécifie juste "n8n"
    gdrivePath = "n8n";

    # Note: L'ID du dossier Google Drive est lu depuis les secrets sops
    # (google_drive/folder_id) et n'a plus besoin d'être configuré ici


    # Calendrier systemd (format OnCalendar) pour l'exécution du backup
    # "*-*-* 00:00:00" = tous les jours à minuit
    # Tu peux changer pour :
    # - "*-*-* 02:00:00" = tous les jours à 2h du matin
    # - "*-*-01 00:00:00" = le 1er de chaque mois à minuit
    # - "Mon *-*-* 00:00:00" = tous les lundis à minuit
    schedule = "*-*-* 00:00:00";
    
    # Nombre de backups à garder localement dans /var/backups/n8n
    # 7 = garde les 7 backups les plus récents, supprime les plus anciens
    retentionLocal = 7;
    
    # Nombre de jours de backups à garder sur Google Drive
    # 7 = supprime automatiquement les backups de plus de 7 jours
    retentionGdrive = 7;
  };

  # Paquets système essentiels
  # Note: git est maintenant géré par modules/git.nix (importé via base.nix)
  environment.systemPackages = with pkgs; [
    htop
    restic  # Pour les backups
    gzip
  ];
}
