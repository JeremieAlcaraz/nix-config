{ config, lib, pkgs, ... }:

let
  cfg = config.services.gitea-restic-backup;
  secretFile = ../../secrets/dandelion.yaml;

  backupApp = pkgs.writeShellApplication {
    name = "gitea-restic-backup";
    runtimeInputs = with pkgs; [
      coreutils
      curl
      findutils
      gnugrep
      gawk
      jq
      nettools
      postgresql_16
      rclone
      restic
      systemd
      util-linux
    ];
    text = builtins.readFile ./scripts/gitea-restic-backup.sh;
  };

  restoreSmokeCore = pkgs.writeShellApplication {
    name = "gitea-restic-restore-smoke-core";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnugrep
      postgresql_16
      rclone
      restic
      util-linux
    ];
    text = builtins.readFile ./scripts/gitea-restic-restore-smoke.sh;
  };

  restoreSmokeApp = pkgs.writeShellApplication {
    name = "gitea-restic-restore-smoke";
    text = ''
      export RESTIC_REPOSITORY=${lib.escapeShellArg cfg.repository}
      export RESTIC_PASSWORD_FILE=${lib.escapeShellArg config.sops.secrets."gitea_restic/password".path}
      export RCLONE_CONFIG=/run/gitea-restic/rclone.conf
      export RESTIC_CACHE_DIR=/var/cache/gitea-restic
      exec ${restoreSmokeCore}/bin/gitea-restic-restore-smoke-core "$@"
    '';
  };

  commonEnvironment = {
    RESTIC_REPOSITORY = cfg.repository;
    RESTIC_PASSWORD_FILE = config.sops.secrets."gitea_restic/password".path;
    RCLONE_CONFIG = "/run/gitea-restic/rclone.conf";
    RESTIC_CACHE_DIR = "/var/cache/gitea-restic";
  };
in
{
  options.services.gitea-restic-backup = {
    enable = lib.mkEnableOption "portable coherent Gitea backups with Restic";

    repository = lib.mkOption {
      type = lib.types.str;
      default = "rclone:gdrive:gitea-restic";
      description = "Restic repository used for coherent Gitea snapshots";
    };

    schedule = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 03:00:00";
      description = "Daily systemd calendar for the Restic canary backup";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      "google_drive/client_id".sopsFile = lib.mkDefault secretFile;
      "google_drive/client_secret".sopsFile = lib.mkDefault secretFile;
      "google_drive/token".sopsFile = lib.mkDefault secretFile;
      "google_drive/folder_id".sopsFile = lib.mkDefault secretFile;
      "gitea_restic/password" = {
        sopsFile = secretFile;
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };

    systemd.tmpfiles.rules = [
      "d /run/gitea-restic 0700 root root -"
      "d /var/backups/gitea-restic 0700 root root -"
      "d /var/cache/gitea-restic 0700 root root -"
    ];

    systemd.services.gitea-restic-rclone-config = {
      description = "Render the dedicated rclone config for Gitea Restic backups";
      wantedBy = [ "multi-user.target" ];
      before = [
        "gitea-restic-backup.service"
        "gitea-restic-prune.service"
        "gitea-restic-check.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        set -euo pipefail
        install -d -m 0700 /run/gitea-restic
        cat > /run/gitea-restic/rclone.conf <<EOF
[gdrive]
type = drive
scope = drive
client_id = $(cat ${config.sops.secrets."google_drive/client_id".path})
client_secret = $(cat ${config.sops.secrets."google_drive/client_secret".path})
token = $(cat ${config.sops.secrets."google_drive/token".path})
root_folder_id = $(cat ${config.sops.secrets."google_drive/folder_id".path})
EOF
        chmod 0600 /run/gitea-restic/rclone.conf
      '';
    };

    systemd.services.gitea-restic-backup = {
      description = "Create a coherent PostgreSQL and Gitea Restic snapshot";
      after = [
        "network-online.target"
        "gitea.service"
        "postgresql.service"
        "gitea-restic-rclone-config.service"
      ];
      wants = [ "network-online.target" ];
      requires = [ "gitea-restic-rclone-config.service" ];
      environment = commonEnvironment;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${backupApp}/bin/gitea-restic-backup";
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 10800;
        Nice = 10;
        IOSchedulingClass = "best-effort";
        IOSchedulingPriority = 7;
        MemoryHigh = "2G";
        MemoryMax = "3G";
      };
    };

    systemd.timers.gitea-restic-backup = {
      description = "Daily canary timer for coherent Gitea Restic backups";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Persistent = true;
        RandomizedDelaySec = "10min";
      };
    };

    systemd.services.gitea-restic-prune = {
      description = "Apply Gitea Restic retention outside application downtime";
      after = [ "network-online.target" "gitea-restic-rclone-config.service" ];
      path = [ pkgs.rclone ];
      wants = [ "network-online.target" ];
      requires = [ "gitea-restic-rclone-config.service" ];
      environment = commonEnvironment;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "gitea-restic-prune" ''
          set -euo pipefail
          ${pkgs.restic}/bin/restic forget \
            --tag gitea-coherent \
            --keep-daily 7 \
            --keep-weekly 4 \
            --keep-monthly 6 \
            --prune
        '';
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 10800;
        Nice = 15;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.gitea-restic-prune = {
      description = "Weekly Gitea Restic retention timer";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sun *-*-* 06:30:00";
        Persistent = true;
        RandomizedDelaySec = "20min";
      };
    };

    systemd.services.gitea-restic-check = {
      description = "Check a sample of the Gitea Restic repository";
      after = [ "network-online.target" "gitea-restic-rclone-config.service" ];
      path = [ pkgs.rclone ];
      wants = [ "network-online.target" ];
      requires = [ "gitea-restic-rclone-config.service" ];
      environment = commonEnvironment;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.restic}/bin/restic check --read-data-subset=5%";
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 10800;
        Nice = 15;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.gitea-restic-check = {
      description = "Weekly Gitea Restic repository check";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sat *-*-* 07:00:00";
        Persistent = true;
        RandomizedDelaySec = "30min";
      };
    };

    environment.systemPackages = [ restoreSmokeApp ];
  };
}
