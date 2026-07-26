# Portable coherent SurrealDB backup for j12zdotcom on Mimosa (issue #641).
#
# Modeled directly on hosts/dandelion/services/gitea/gitea-restic-backup.nix:
# a daily SurrealQL export + Restic snapshot to Google Drive, weekly retention
# and check timers, and a non-destructive restore smoke test that imports the
# latest export into an ephemeral in-memory SurrealDB instance.
#
# SurrealDB stays exposed only on 127.0.0.1:8000 and is never stopped for the
# backup: `surreal export` reads a coherent snapshot over the wire without
# application downtime, unlike the Gitea pipeline which must briefly stop the
# service for a filesystem-level dump.

{ config, lib, pkgs, ... }:

let
  cfg = config.services.j12zdotcom-surrealdb-restic-backup;
  secretFile = ../../secrets/mimosa.yaml;
  commonSecretFile = ../../../../secrets/common.yaml;

  surrealPackage = pkgs.stdenv.mkDerivation {
    pname = "surrealdb";
    version = "3.0.5";
    src = pkgs.fetchurl {
      url = "https://github.com/surrealdb/surrealdb/releases/download/v3.0.5/surreal-v3.0.5.linux-amd64.tgz";
      hash = "sha256-SNvrpIlnZfM+B6zCUiQHPwhQwZCHIFK5F+vaH3tDdcs=";
    };
    nativeBuildInputs = [ pkgs.autoPatchelfHook ];
    buildInputs = with pkgs; [ stdenv.cc.cc.lib ];
    unpackPhase = ''
      tar -xzf "$src"
    '';
    installPhase = ''
      install -Dm0755 surreal "$out/bin/surreal"
    '';
  };

  backupApp = pkgs.writeShellApplication {
    name = "j12zdotcom-surrealdb-restic-backup";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gawk
      gnugrep
      inetutils
      rclone
      restic
      surrealPackage
      systemd
      util-linux
    ];
    text = builtins.readFile ./scripts/surrealdb-restic-backup.sh;
  };

  restoreSmokeCore = pkgs.writeShellApplication {
    name = "j12zdotcom-surrealdb-restic-restore-smoke-core";
    runtimeInputs = with pkgs; [
      coreutils
      findutils
      gnugrep
      restic
      surrealPackage
      util-linux
    ];
    text = builtins.readFile ./scripts/surrealdb-restic-restore-smoke.sh;
  };

  restoreSmokeApp = pkgs.writeShellApplication {
    name = "j12zdotcom-surrealdb-restic-restore-smoke";
    text = ''
      export RESTIC_REPOSITORY=${lib.escapeShellArg cfg.repository}
      export RESTIC_PASSWORD_FILE=${lib.escapeShellArg config.sops.secrets."j12zdotcom_surrealdb_restic/password".path}
      export RCLONE_CONFIG=/run/j12zdotcom-surrealdb-restic/rclone.conf
      export RESTIC_CACHE_DIR=/var/cache/j12zdotcom-surrealdb-restic
      exec ${restoreSmokeCore}/bin/j12zdotcom-surrealdb-restic-restore-smoke-core "$@"
    '';
  };

  # Same fixed paths webserver.nix renders for j12zdotcom-surrealdb.service;
  # not exposed as options there, so referenced directly here to reuse the
  # exact same DATABASE_USER/DATABASE_PASSWORD/DATABASE_NAMESPACE/DATABASE_NAME
  # without duplicating a secret for this backup.
  runtimeEnvFile = "/run/j12zdotcom/prod.env";
  secretEnvFile = "/run/secrets/j12zdotcom-prod-env";

  commonEnvironment = {
    RESTIC_REPOSITORY = cfg.repository;
    RESTIC_PASSWORD_FILE = config.sops.secrets."j12zdotcom_surrealdb_restic/password".path;
    RCLONE_CONFIG = "/run/j12zdotcom-surrealdb-restic/rclone.conf";
    RESTIC_CACHE_DIR = "/var/cache/j12zdotcom-surrealdb-restic";
    SURREAL_BIN = "${surrealPackage}/bin/surreal";
  };
in
{
  options.services.j12zdotcom-surrealdb-restic-backup = {
    enable = lib.mkEnableOption "portable coherent j12zdotcom SurrealDB backups with Restic";

    repository = lib.mkOption {
      type = lib.types.str;
      default = "rclone:gdrive_crocus:mimosa-j12zdotcom-surrealdb";
      description = "Restic repository used for coherent j12zdotcom SurrealDB snapshots";
    };

    schedule = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 03:20:00";
      description = "Daily systemd calendar for the Restic canary backup";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets = {
      # gdrive_crocus is the shared Google Cloud OAuth client already used by
      # the Crocus CT application backups (calendula, bellflower, etc.).
      # Reusing it here avoids provisioning a new dedicated OAuth client for a
      # single-host workload while keeping backups off the Daisy/Dandelion
      # quotas.
      "rclone/gdrive_crocus/client_id".sopsFile = lib.mkDefault commonSecretFile;
      "rclone/gdrive_crocus/client_secret".sopsFile = lib.mkDefault commonSecretFile;
      "rclone/gdrive_crocus/token_json".sopsFile = lib.mkDefault commonSecretFile;
      "rclone/gdrive_crocus/root_folder_id".sopsFile = lib.mkDefault commonSecretFile;
      "j12zdotcom_surrealdb_restic/password" = {
        sopsFile = secretFile;
        owner = "root";
        group = "root";
        mode = "0400";
      };
    };

    systemd.tmpfiles.rules = [
      "d /run/j12zdotcom-surrealdb-restic 0700 root root -"
      "d /var/backups/j12zdotcom-surrealdb-restic 0700 root root -"
      "d /var/cache/j12zdotcom-surrealdb-restic 0700 root root -"
    ];

    systemd.services.j12zdotcom-surrealdb-restic-rclone-config = {
      description = "Render the dedicated rclone config for j12zdotcom SurrealDB Restic backups";
      wantedBy = [ "multi-user.target" ];
      before = [
        "j12zdotcom-surrealdb-restic-backup.service"
        "j12zdotcom-surrealdb-restic-prune.service"
        "j12zdotcom-surrealdb-restic-check.service"
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        UMask = "0077";
      };
      script = ''
        set -euo pipefail
        install -d -m 0700 /run/j12zdotcom-surrealdb-restic
        cat > /run/j12zdotcom-surrealdb-restic/rclone.conf <<EOF
[gdrive_crocus]
type = drive
scope = drive
client_id = $(cat ${config.sops.secrets."rclone/gdrive_crocus/client_id".path})
client_secret = $(cat ${config.sops.secrets."rclone/gdrive_crocus/client_secret".path})
token = $(cat ${config.sops.secrets."rclone/gdrive_crocus/token_json".path})
root_folder_id = $(cat ${config.sops.secrets."rclone/gdrive_crocus/root_folder_id".path})
EOF
        chmod 0600 /run/j12zdotcom-surrealdb-restic/rclone.conf
      '';
    };

    systemd.services.j12zdotcom-surrealdb-restic-backup = {
      description = "Create a coherent j12zdotcom SurrealDB Restic snapshot";
      after = [
        "network-online.target"
        "j12zdotcom-runtime-env.service"
        "j12zdotcom-surrealdb.service"
        "j12zdotcom-surrealdb-restic-rclone-config.service"
      ];
      wants = [ "network-online.target" ];
      requires = [ "j12zdotcom-runtime-env.service" "j12zdotcom-surrealdb-restic-rclone-config.service" ];
      environment = commonEnvironment // {
        SURREAL_ENDPOINT = "http://127.0.0.1:8000";
      };
      serviceConfig = {
        Type = "oneshot";
        # DATABASE_USER/DATABASE_PASSWORD/DATABASE_NAMESPACE/DATABASE_NAME come
        # from the same runtime env files j12zdotcom-surrealdb.service itself
        # uses, so the backup authenticates with the exact same credentials
        # without duplicating a secret.
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        ExecStart = "${backupApp}/bin/j12zdotcom-surrealdb-restic-backup";
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 3600;
        Nice = 10;
        IOSchedulingClass = "best-effort";
        IOSchedulingPriority = 7;
        MemoryHigh = "1G";
        MemoryMax = "1500M";
      };
    };

    systemd.services.j12zdotcom-surrealdb-restic-prune = {
      description = "Apply j12zdotcom SurrealDB Restic retention";
      after = [ "network-online.target" "j12zdotcom-surrealdb-restic-rclone-config.service" ];
      path = [ pkgs.rclone ];
      wants = [ "network-online.target" ];
      requires = [ "j12zdotcom-surrealdb-restic-rclone-config.service" ];
      environment = commonEnvironment;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = pkgs.writeShellScript "j12zdotcom-surrealdb-restic-prune" ''
          set -euo pipefail
          ${pkgs.restic}/bin/restic forget \
            --tag j12zdotcom-surrealdb-coherent \
            --keep-daily 7 \
            --keep-weekly 4 \
            --keep-monthly 6 \
            --prune
        '';
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 3600;
        Nice = 15;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.j12zdotcom-surrealdb-restic-prune = {
      description = "Weekly j12zdotcom SurrealDB Restic retention timer";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sun *-*-* 06:45:00";
        Persistent = true;
        RandomizedDelaySec = "20min";
      };
    };

    systemd.services.j12zdotcom-surrealdb-restic-check = {
      description = "Check the j12zdotcom SurrealDB Restic repository";
      after = [ "network-online.target" "j12zdotcom-surrealdb-restic-rclone-config.service" ];
      path = [ pkgs.rclone ];
      wants = [ "network-online.target" ];
      requires = [ "j12zdotcom-surrealdb-restic-rclone-config.service" ];
      environment = commonEnvironment;
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pkgs.restic}/bin/restic check --read-data-subset=10%";
        User = "root";
        UMask = "0077";
        TimeoutStartSec = 3600;
        Nice = 15;
        IOSchedulingClass = "idle";
      };
    };

    systemd.timers.j12zdotcom-surrealdb-restic-check = {
      description = "Weekly j12zdotcom SurrealDB Restic repository check";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = "Sat *-*-* 07:15:00";
        Persistent = true;
        RandomizedDelaySec = "30min";
      };
    };

    systemd.timers.j12zdotcom-surrealdb-restic-backup = {
      description = "Daily canary timer for coherent j12zdotcom SurrealDB Restic backups";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnCalendar = cfg.schedule;
        Persistent = true;
        RandomizedDelaySec = "10min";
      };
    };

    environment.systemPackages = [ restoreSmokeApp ];
  };
}
