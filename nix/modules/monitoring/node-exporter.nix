# Module réutilisable : Node Exporter
# Expose les métriques système (CPU, RAM, disque, réseau) sur :9100
# À importer sur chaque host qu'on veut monitorer.
{ config, lib, ... }:

{
  services.prometheus.exporters.node = {
    enable = true;
    port = 9100;
    # Écoute sur toutes les interfaces (filtré par firewall)
    listenAddress = "0.0.0.0";
    # En plus des collecteurs système par défaut, exposer les unités systemd
    # liées aux backups pour alerter sur failed/stale timers depuis myosotis.
    enabledCollectors = [ "systemd" ];
    extraFlags = [
      "--collector.systemd.unit-include=(gitea-backup|n8n-backup|backup-n8n-data|.*restic.*|.*backup.*)\\.(service|timer)"
    ];
    # Collecteurs activés par défaut : cpu, memory, disk, network, filesystem, etc.
  };

  # Ouvrir le port uniquement sur l'interface Tailscale
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 9100 ];
}
