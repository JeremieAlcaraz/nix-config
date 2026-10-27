{ config, lib, pkgs, ... }:

let
  cfg = config.services.j12zdotcom-surrealist-web;
  domain = "surrealist.jeremiealcaraz.com";
  cloudflareZone = "jeremiealcaraz.com";
  # Stable TailVIP observed from Freesia and Mimosa. Recheck if the service is recreated.
  # A public CNAME to private MagicDNS returns NXDOMAIN for server-side clients.
  tailscaleServiceIPv4 = "192.0.2.20";
  listenerPort = 8443;
  commonSecretFile = ../../../../secrets/common.yaml;
  surrealistWeb = import ./surrealist-web-package.nix { inherit pkgs; };
  cloudflareDnsEnsure = pkgs.writeShellApplication {
    name = "j12z-surrealist-cloudflare-dns-ensure";
    runtimeInputs = [ pkgs.python3 ];
    text = ''
      exec python3 ${./scripts/cloudflare-dns-record-ensure.py} "$@"
    '';
  };
in
{
  options.services.j12zdotcom-surrealist-web.enable =
    lib.mkEnableOption "the private same-origin Surrealist Web endpoint";

  config = lib.mkIf cfg.enable {
    sops.secrets."cloudflare/jeremiealcaraz_dns_api_token" = {
      sopsFile = commonSecretFile;
      owner = "root";
      group = "root";
      mode = "0400";
      restartUnits = [ "j12z-surrealist-cloudflare-dns.service" ];
    };

    security.acme = {
      acceptTerms = true;
      defaults.email = "you@example.com";
      certs.${domain} = {
        dnsProvider = "cloudflare";
        credentialFiles."CF_DNS_API_TOKEN_FILE" =
          config.sops.secrets."cloudflare/jeremiealcaraz_dns_api_token".path;
      };
    };

    services.caddy = {
      enable = true;
      globalConfig = ''
        auto_https disable_redirects
      '';
      virtualHosts.j12z-surrealist = {
        hostName = "${domain}:${toString listenerPort}";
        listenAddresses = [ "127.0.0.1" ];
        useACMEHost = domain;
        logFormat = ''
          output file /var/log/caddy/surrealist-access.log
          format json
        '';
        extraConfig = ''
          header {
            -Server
            Strict-Transport-Security "max-age=31536000"
            X-Content-Type-Options "nosniff"
            X-Frame-Options "DENY"
            Referrer-Policy "no-referrer"
            Permissions-Policy "camera=(), microphone=(), geolocation=()"
            X-Robots-Tag "noindex, nofollow, noarchive"
          }

          @surrealdb path /rpc /version /health /import /export /graphql /ml/import /ml/export/*
          handle @surrealdb {
            reverse_proxy 127.0.0.1:8000
          }

          handle {
            root * ${surrealistWeb}
            encode zstd gzip
            try_files {path} /index.html
            file_server
          }
        '';
      };
    };

    # Réparer aussi les annonces perdues après un redémarrage de tailscaled.
    systemd.services.tailscale-serve-j12z-surrealist = {
      description = "Reconcile the private Surrealist Tailscale service";
      wantedBy = [ "multi-user.target" ];
      wants = [ "tailscaled.service" "caddy.service" ];
      after = [ "tailscaled.service" "tailscale.service" "caddy.service" ];
      path = [ config.services.tailscale.package pkgs.jq pkgs.coreutils pkgs.bash ];
      script = builtins.readFile ./scripts/surrealist-serve-reconcile.sh;
      unitConfig.StartLimitIntervalSec = 0;
      serviceConfig = {
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = "15s";
        TimeoutStartSec = "30s";
      };
    };

    systemd.timers.tailscale-serve-j12z-surrealist = {
      description = "Check the Surrealist service advertisement every minute";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitInactiveSec = "60s";
        Unit = "tailscale-serve-j12z-surrealist.service";
      };
    };

    systemd.services.j12z-surrealist-cloudflare-dns = {
      description = "Ensure the private Surrealist Cloudflare DNS record";
      wantedBy = [ "multi-user.target" ];
      after = [ "network-online.target" ];
      wants = [ "network-online.target" ];
      restartTriggers = [ cloudflareDnsEnsure ];
      unitConfig = {
        StartLimitIntervalSec = 3600;
        StartLimitBurst = 12;
      };
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        Restart = "on-failure";
        RestartSec = "5min";
        TimeoutStartSec = 60;
        LoadCredential =
          "cloudflare-token:${config.sops.secrets."cloudflare/jeremiealcaraz_dns_api_token".path}";
        UMask = "0077";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
      };
      script = ''
        exec ${cloudflareDnsEnsure}/bin/j12z-surrealist-cloudflare-dns-ensure \
          --zone-name ${cloudflareZone} \
          --token-file "$CREDENTIALS_DIRECTORY/cloudflare-token" \
          --name ${domain} \
          --content ${tailscaleServiceIPv4}
      '';
    };
  };
}
