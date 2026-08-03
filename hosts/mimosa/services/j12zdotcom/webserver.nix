# Configuration du runtime production j12zdotcom sur Mimosa.
# Objectifs #446 : Web Astro + Core Hono/Bun + SurrealDB local, sans exposition publique directe.

{ config, lib, pkgs, j12zdotcom, ... }:

let
  cfg = config.mimosa.webserver;

  telegramEventsChannelUrl = "https://t.me/jeremie_events";
  sitePackage = j12zdotcom.packages.x86_64-linux.site.overrideAttrs (_: {
    PUBLIC_TELEGRAM_EVENTS_CHANNEL_URL = telegramEventsChannelUrl;
  });
  corePackage = j12zdotcom.packages.x86_64-linux.core-runtime;

  appRoot = "/var/lib/j12zdotcom";
  contentReleaseRoot = "/var/lib/j12zdotcom-content-releases";
  runtimeEnvFile = "/run/j12zdotcom/prod.env";
  # Fichier SOPS obligatoire pour les secrets PROD. Les services doivent échouer
  # plutôt qu'initialiser un runtime avec des secrets fallback dangereux.
  secretEnvFile = "/run/secrets/j12zdotcom-prod-env";
  astroAssetsRoot = "${appRoot}/astro-assets";
  astroAssetsRetentionDays = 14;

  monthlyRoseTicketRefresh = pkgs.writeShellScript "j12zdotcom-monthly-rose-tickets" ''
    set -euo pipefail

    secret="$CORE_REMINDER_TRIGGER_SECRET"
    if [ -n "''${CRON_SECRET:-}" ]; then
      secret="$CRON_SECRET"
    fi

    response="$(${pkgs.curl}/bin/curl \
      --fail-with-body \
      --silent \
      --show-error \
      --max-time 30 \
      --request POST \
      --header "x-cron-secret: $secret" \
      http://127.0.0.1:3000/api/cron/tickets/monthly)"

    success="$(printf '%s' "$response" | ${pkgs.jq}/bin/jq -er '.success == true')"
    updated="$(printf '%s' "$response" | ${pkgs.jq}/bin/jq -er '.updated | numbers')"
    month="$(printf '%s' "$response" | ${pkgs.jq}/bin/jq -er '.month | strings')"
    status="$(printf '%s' "$response" | ${pkgs.jq}/bin/jq -er '.status // "credited" | strings')"

    test "$success" = true
    echo "j12zdotcom monthly rose tickets: month=$month status=$status updated=$updated"
  '';

  astroAssetsServer = pkgs.writeText "j12z-astro-assets-server.mjs" ''
    import { createReadStream, existsSync, statSync } from 'node:fs'
    import { createServer } from 'node:http'
    import { extname, normalize, resolve } from 'node:path'

    const root = resolve(process.env.ASTRO_ASSETS_ROOT ?? '${astroAssetsRoot}')
    const host = process.env.HOST ?? '0.0.0.0'
    const port = Number.parseInt(process.env.PORT ?? '4322', 10)

    const contentTypes = new Map([
      ['.css', 'text/css; charset=utf-8'],
      ['.js', 'text/javascript; charset=utf-8'],
      ['.mjs', 'text/javascript; charset=utf-8'],
      ['.json', 'application/json; charset=utf-8'],
      ['.svg', 'image/svg+xml'],
      ['.png', 'image/png'],
      ['.jpg', 'image/jpeg'],
      ['.jpeg', 'image/jpeg'],
      ['.gif', 'image/gif'],
      ['.webp', 'image/webp'],
      ['.avif', 'image/avif'],
      ['.woff', 'font/woff'],
      ['.woff2', 'font/woff2'],
    ])

    const server = createServer((request, response) => {
      const url = new URL(request.url ?? '/', `http://''${request.headers.host ?? 'localhost'}`)

      if (!url.pathname.startsWith('/_astro/')) {
        response.writeHead(404, {
          'Cache-Control': 'no-store',
          'Content-Type': 'text/plain; charset=utf-8',
        })
        response.end('Not Found')
        return
      }

      let decodedPath
      try {
        decodedPath = decodeURIComponent(url.pathname)
      } catch {
        response.writeHead(400, {
          'Cache-Control': 'no-store',
          'Content-Type': 'text/plain; charset=utf-8',
        })
        response.end('Bad Request')
        return
      }

      const candidate = resolve(root, normalize(decodedPath).replace(/^\/+/, ""))

      if (!candidate.startsWith(root + '/') || !existsSync(candidate) || !statSync(candidate).isFile()) {
        response.writeHead(404, {
          'Cache-Control': 'no-store',
          'Content-Type': 'text/plain; charset=utf-8',
        })
        response.end('Not Found')
        return
      }

      response.writeHead(200, {
        'Cache-Control': 'public, max-age=31536000, immutable',
        'Content-Type': contentTypes.get(extname(candidate)) ?? 'application/octet-stream',
      })

      if (request.method === 'HEAD') {
        response.end()
        return
      }

      createReadStream(candidate).pipe(response)
    })

    server.listen(port, host, () => {
      console.log(`j12z Astro asset server listening on http://''${host}:''${port}, root=''${root}`)
    })
  '';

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
  imports = [
    ./content-releases.nix
    ./surrealdb-backup.nix
    ./surrealist-editor.nix
    ./surrealist-web.nix
  ];

  options.mimosa.webserver.enable = lib.mkEnableOption "the j12z production runtime for mimosa";

  config = lib.mkIf cfg.enable {
    services.j12zdotcom-surrealdb-restic-backup.enable = true;
    services.j12zdotcom-surrealist-editor = {
      enable = true;
      surrealdbPackage = surrealdb_3_0_5;
    };
    services.j12zdotcom-surrealist-web.enable = true;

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
      "d ${astroAssetsRoot} 0755 j12zdotcom j12zdotcom -"
      "d ${astroAssetsRoot}/_astro 0755 j12zdotcom j12zdotcom -"
    ];

    sops.secrets = {
      "j12zdotcom-prod-env" = {
        sopsFile = ../../secrets/mimosa.yaml;
        owner = "j12zdotcom";
        group = "j12zdotcom";
        mode = "0440";
        restartUnits = [ "j12zdotcom-surrealdb.service" "j12zdotcom-core.service" "j12zdotcom.service" ];
      };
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
PUBLIC_TELEGRAM_EVENTS_CHANNEL_URL=${telegramEventsChannelUrl}
BETTER_AUTH_TRUSTED_ORIGINS=https://jeremiealcaraz.com,https://admin.jeremiealcaraz.com
CORE_CORS_ALLOWED_ORIGINS=https://jeremiealcaraz.com,https://admin.jeremiealcaraz.com
CORE_INTERNAL_BASE_URL=http://127.0.0.1:3000
CALENDAR_ENABLED=false
NTFY_ENABLED=false
NTFY_TOPIC_PREFIX=j12z-prod
CAPTCHA_ENABLED=false
EVENT_REMINDERS_CRON_ENABLED=true
EVENT_REMINDERS_CRON_INTERVAL_MS=900000
EVENT_REMINDER_D1_AUTOMATION_ENABLED=true
EVENT_REMINDER_H1_AUTOMATION_ENABLED=true
EVENT_POST_EVENT_H1_AUTOMATION_ENABLED=false
EVENT_ATTENDANCE_CREDIT_CRON_ENABLED=true
EVENT_ATTENDANCE_CREDIT_CRON_INTERVAL_MS=900000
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

    # Daily safety trigger for the idempotent monthly refresh. Running every day
    # makes a transient API or host outage self-healing instead of waiting until
    # the following month. Only the first successful run of a month updates
    # wallets; subsequent runs report status=already-current.
    systemd.services.j12zdotcom-monthly-rose-tickets = {
      description = "Refresh monthly J12Z rose tickets";
      after = [ "j12zdotcom-core.service" ];
      requires = [ "j12zdotcom-core.service" ];
      unitConfig = {
        StartLimitIntervalSec = 86400;
        StartLimitBurst = 8;
      };
      serviceConfig = {
        Type = "oneshot";
        User = "j12zdotcom";
        Group = "j12zdotcom";
        EnvironmentFile = [ runtimeEnvFile secretEnvFile ];
        ExecStart = monthlyRoseTicketRefresh;
        Restart = "on-failure";
        RestartSec = "15min";
        TimeoutStartSec = 60;
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
      };
    };

    systemd.timers.j12zdotcom-monthly-rose-tickets = {
      description = "Daily safeguard for the monthly J12Z rose ticket refresh";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        # Mimosa uses Europe/Paris; the refresh runs at 06:05 local time every day.
        OnCalendar = "*-*-* 06:05:00";
        Persistent = true;
        RandomizedDelaySec = "10min";
        Unit = "j12zdotcom-monthly-rose-tickets.service";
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

    networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 4321 4322 ];

    systemd.services.j12zdotcom-astro-assets = {
      description = "J12z cumulative Astro asset server";
      wantedBy = [ "multi-user.target" ];
      after = [ "network.target" ];
      restartTriggers = [ sitePackage astroAssetsServer ];

      serviceConfig = {
        User = "j12zdotcom";
        Group = "j12zdotcom";
        WorkingDirectory = astroAssetsRoot;
        Environment = [
          "HOST=0.0.0.0"
          "PORT=4322"
          "ASTRO_ASSETS_ROOT=${astroAssetsRoot}"
        ];
        ExecStartPre = [
          "${pkgs.coreutils}/bin/mkdir -p ${astroAssetsRoot}/_astro"
          "${pkgs.bash}/bin/bash -lc 'if [ -d ${sitePackage}/client/_astro ]; then ${pkgs.coreutils}/bin/cp -r --remove-destination --no-preserve=mode,ownership,timestamps ${sitePackage}/client/_astro/. ${astroAssetsRoot}/_astro/; fi'"
          # Refresh the currently active partial-SSG assets before pruning so a
          # long-lived content release survives an unrelated service restart.
          "${pkgs.bash}/bin/bash -lc 'if [ -d ${contentReleaseRoot}/current/_astro ]; then ${pkgs.coreutils}/bin/cp -r --remove-destination --no-preserve=mode,ownership,timestamps ${contentReleaseRoot}/current/_astro/. ${astroAssetsRoot}/_astro/; fi'"
          "${pkgs.findutils}/bin/find ${astroAssetsRoot}/_astro -type f -mtime +${toString astroAssetsRetentionDays} -delete"
          "${pkgs.findutils}/bin/find ${astroAssetsRoot}/_astro -mindepth 1 -type d -empty -delete"
        ];
        ExecStart = "${pkgs.nodejs_22}/bin/node ${astroAssetsServer}";
        Restart = "always";
        RestartSec = "5s";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ astroAssetsRoot ];
      };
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
          # Nginx owns the externally reachable 4321 boundary and serves the
          # active immutable content release before proxying non-content paths.
          "HOST=127.0.0.1"
          "PORT=4324"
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
