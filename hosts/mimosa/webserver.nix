# Configuration du runtime production j12zdotcom sur Mimosa.
# Objectifs #446 : Web Astro + Core Hono/Bun + SurrealDB local, sans exposition publique directe.

{ config, lib, pkgs, j12zdotcom, ... }:

let
  cfg = config.mimosa.webserver;

  sitePackage = j12zdotcom.packages.x86_64-linux.site;
  corePackage = j12zdotcom.packages.x86_64-linux.core-runtime;

  appRoot = "/var/lib/j12zdotcom";
  runtimeEnvFile = "/run/j12zdotcom/prod.env";
  # Fichier SOPS obligatoire pour les secrets PROD. Les services doivent échouer
  # plutôt qu'initialiser un runtime avec des secrets fallback dangereux.
  secretEnvFile = "/run/secrets/j12zdotcom-prod-env";

  surrealdb_3_0_5 = pkgs.stdenv.mkDerivation {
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
in
{
  options.mimosa.webserver.enable = lib.mkEnableOption "the j12z production runtime for mimosa";

  config = lib.mkIf cfg.enable {
    users.groups.j12zdotcom = { };
    users.users.j12zdotcom = {
      isSystemUser = true;
      group = "j12zdotcom";
      home = appRoot;
      createHome = true;
    };

    systemd.tmpfiles.rules = [
      "d /run/j12zdotcom 0750 j12zdotcom j12zdotcom -"
      "d ${appRoot} 0750 j12zdotcom j12zdotcom -"
      "d ${appRoot}/data 0750 j12zdotcom j12zdotcom -"
      "d ${appRoot}/data/surrealdb 0750 j12zdotcom j12zdotcom -"
      "d ${appRoot}/backups 0750 j12zdotcom j12zdotcom -"
    ];

    sops.secrets."j12zdotcom-prod-env" = {
      sopsFile = ../../secrets/mimosa.yaml;
      owner = "j12zdotcom";
      group = "j12zdotcom";
      mode = "0440";
      restartUnits = [ "j12zdotcom-surrealdb.service" "j12zdotcom-core.service" "j12zdotcom.service" ];
    };

    # Environnement non secret. Les secrets réels surchargent DATABASE_PASSWORD,
    # BETTER_AUTH_SECRET, Stripe, etc. via SOPS dans ${secretEnvFile}.
    systemd.services.j12zdotcom-runtime-env = {
      description = "Render j12zdotcom production runtime environment";
      wantedBy = [ "multi-user.target" ];
      before = [ "j12zdotcom-surrealdb.service" "j12zdotcom-core.service" "j12zdotcom.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
      };
      script = ''
        install -d -m 0750 -o j12zdotcom -g j12zdotcom /run/j12zdotcom
        cat > ${runtimeEnvFile} <<'EOF'
NODE_ENV=production
LOG_LEVEL=info
DATABASE_URL=ws://127.0.0.1:8000
DATABASE_NAMESPACE=prod
DATABASE_NAME=j12z
DATABASE_USER=root
BETTER_AUTH_URL=https://jeremiealcaraz.com
PUBLIC_SITE_ORIGIN=https://jeremiealcaraz.com
APP_PUBLIC_URL=https://jeremiealcaraz.com
BETTER_AUTH_TRUSTED_ORIGINS=https://jeremiealcaraz.com
CORE_CORS_ALLOWED_ORIGINS=https://jeremiealcaraz.com
CORE_INTERNAL_BASE_URL=http://127.0.0.1:3000
CALENDAR_ENABLED=false
NTFY_ENABLED=false
CAPTCHA_ENABLED=false
EVENT_REMINDERS_CRON_ENABLED=false
EOF
        chown j12zdotcom:j12zdotcom ${runtimeEnvFile}
        chmod 0640 ${runtimeEnvFile}
      '';
    };

    systemd.services.j12zdotcom-surrealdb = {
      description = "J12z Production SurrealDB 3.0.5";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "j12zdotcom-runtime-env.service" ];
      requires = [ "j12zdotcom-runtime-env.service" ];

      serviceConfig = {
        User = "j12zdotcom";
        Group = "j12zdotcom";
        WorkingDirectory = appRoot;
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        ExecStartPre = "${pkgs.bash}/bin/bash -lc 'test -n \"$DATABASE_PASSWORD\" && test \"$DATABASE_PASSWORD\" != missing-prod-secret'";
        ExecStart = "${pkgs.bash}/bin/bash -lc 'exec ${surrealdb_3_0_5}/bin/surreal start --no-banner --log info --user \"$DATABASE_USER\" --pass \"$DATABASE_PASSWORD\" --bind 127.0.0.1:8000 surrealkv:${appRoot}/data/surrealdb/j12z-prod.db'";
        Restart = "always";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ appRoot "/run/j12zdotcom" ];
      };
    };

    systemd.services.j12zdotcom-core = {
      description = "J12z Core API Server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "j12zdotcom-surrealdb.service" ];
      requires = [ "j12zdotcom-runtime-env.service" "j12zdotcom-surrealdb.service" ];
      restartTriggers = [ corePackage ];

      serviceConfig = {
        User = "j12zdotcom";
        Group = "j12zdotcom";
        WorkingDirectory = appRoot;
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        Environment = [
          "HOST=127.0.0.1"
          "PORT=3000"
        ];
        ExecStartPre = "${pkgs.bash}/bin/bash -lc 'test -n \"$DATABASE_PASSWORD\" && test \"$DATABASE_PASSWORD\" != missing-prod-secret && test -n \"$BETTER_AUTH_SECRET\" && test -n \"$EMAIL_FROM\"'";
        ExecStart = "${pkgs.bun}/bin/bun --cwd ${corePackage}/apps/core src/index.ts";
        Restart = "always";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ appRoot "/run/j12zdotcom" ];
      };
    };

    systemd.services."tailscale-serve-j12z-surrealdb" = {
      description = "Expose j12zdotcom SurrealDB via Tailscale service svc:j12z-surrealdb";
      after = [ "tailscaled.service" "tailscale.service" "j12zdotcom-surrealdb.service" ];
      wants = [ "tailscaled.service" "tailscale.service" "j12zdotcom-surrealdb.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -euo pipefail

        backend_ready=0
        for i in {1..30}; do
          if ${pkgs.coreutils}/bin/timeout 2 ${pkgs.bash}/bin/bash -lc '</dev/tcp/127.0.0.1/8000' >/dev/null 2>&1; then
            backend_ready=1
            break
          fi
          echo "[tailscale-serve-j12z-surrealdb] waiting for SurrealDB backend... ($i/30)"
          sleep 2
        done
        if [ "$backend_ready" != 1 ]; then
          echo "[tailscale-serve-j12z-surrealdb] SurrealDB backend not reachable on 127.0.0.1:8000" >&2
          exit 1
        fi

        ${config.services.tailscale.package}/bin/tailscale serve drain svc:j12z-surrealdb >/dev/null 2>&1 || true
        ${config.services.tailscale.package}/bin/tailscale serve advertise svc:j12z-surrealdb >/dev/null 2>&1 || true
        ${config.services.tailscale.package}/bin/tailscale serve --yes --bg --service=svc:j12z-surrealdb --tcp=8000 tcp://127.0.0.1:8000
      '';
      preStop = ''
        ${config.services.tailscale.package}/bin/tailscale serve --service=svc:j12z-surrealdb --tcp=8000 off || true
      '';
    };

    systemd.services.j12zdotcom = {
      description = "J12z Astro Site Server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" "j12zdotcom-core.service" ];
      requires = [ "j12zdotcom-runtime-env.service" ];
      restartTriggers = [ sitePackage ];

      serviceConfig = {
        User = "j12zdotcom";
        Group = "j12zdotcom";
        ExecStart = "${pkgs.nodejs_22}/bin/node ${sitePackage}/server/entry.mjs";
        WorkingDirectory = sitePackage;
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        Environment = [
          "HOST=0.0.0.0"
          "PORT=4321"
        ];
        Restart = "always";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
      };
    };
  };
}
