{ config, lib, pkgs, ... }:

let
  cfg = config.services.j12zdotcom-surrealist-editor;
  runtimeEnvFile = "/run/j12zdotcom/prod.env";
  secretEnvFile = "/run/secrets/j12zdotcom-prod-env";
  editorSecret = "j12zdotcom_surrealist_editor/password";
in
{
  options.services.j12zdotcom-surrealist-editor = {
    enable = lib.mkEnableOption "the database-scoped Surrealist editor identity";
    surrealdbPackage = lib.mkOption {
      type = lib.types.package;
      description = "SurrealDB package used by the production database service";
    };
  };

  config = lib.mkIf cfg.enable {
    sops.secrets.${editorSecret} = {
      sopsFile = ../../secrets/mimosa.yaml;
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "j12zdotcom-surrealist-editor.service" ];
    };

    systemd.services.j12zdotcom-surrealist-editor = {
      description = "Reconcile the database-scoped J12Z Surrealist editor";
      wantedBy = [ "multi-user.target" ];
      after = [ "j12zdotcom-surrealdb.service" ];
      requires = [ "j12zdotcom-surrealdb.service" ];
      restartTriggers = [ ./scripts/surrealist-editor-reconcile.sh ];
      unitConfig = {
        StartLimitIntervalSec = 600;
        StartLimitBurst = 20;
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "15s";
        TimeoutStartSec = 90;
        User = "root";
        Group = "root";
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        LoadCredential =
          "editor-password:${config.sops.secrets.${editorSecret}.path}";
        UMask = "0077";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
      script = ''
        set -euo pipefail

        backend_ready=0
        for i in {1..30}; do
          if ${pkgs.coreutils}/bin/timeout 2 ${pkgs.bash}/bin/bash -c \
            '</dev/tcp/127.0.0.1/8000' >/dev/null 2>&1; then
            backend_ready=1
            break
          fi
          echo "[j12zdotcom-surrealist-editor] waiting for SurrealDB backend ($i/30)"
          sleep 2
        done
        if [ "$backend_ready" != 1 ]; then
          echo "ERROR: SurrealDB backend not reachable on 127.0.0.1:8000" >&2
          exit 1
        fi

        export SURREAL_BIN=${cfg.surrealdbPackage}/bin/surreal
        export TIMEOUT_BIN=${pkgs.coreutils}/bin/timeout
        export SURREAL_ENDPOINT=http://127.0.0.1:8000
        export SURREAL_NAMESPACE=prod
        export SURREAL_DATABASE=j12z
        export EDITOR_USERNAME=surrealist_editor
        export EDITOR_PASSWORD_FILE="$CREDENTIALS_DIRECTORY/editor-password"
        exec ${pkgs.bash}/bin/bash ${./scripts/surrealist-editor-reconcile.sh}
      '';
    };
  };
}
