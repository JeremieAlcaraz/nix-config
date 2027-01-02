# Configuration du gateway (Caddy + Cloudflare Tunnel)
# Hawthorn : Point d'entrée centralisé pour tous les services web

{ config, lib, pkgs, ... }:

let
  assetsTunnelId = "aa22a1a7-dc06-4177-a079-ada855e25c6b";
  mimiBrandTunnelId = "7e7e9bdd-fd63-4f9b-94fb-656a540391ed";

  # Configuration commune pour tous les virtualHosts
  commonSecurityHeaders = ''
    X-Frame-Options "SAMEORIGIN"
    X-Content-Type-Options "nosniff"
    X-XSS-Protection "1; mode=block"
    Referrer-Policy "strict-origin-when-cross-origin"
    Content-Security-Policy "default-src 'self'; script-src 'self' 'unsafe-inline' 'unsafe-eval' https:; style-src 'self' 'unsafe-inline' https:; img-src 'self' data: https:; font-src 'self' data: https:; frame-src 'self' https:; connect-src 'self' https:; media-src 'self' https:;"
    Permissions-Policy "geolocation=(), microphone=(), camera=()"
    -Server
  '';

  # Fonction helper pour générer la config de logs
  mkLogConfig = logFile: ''
    log {
      output file ${logFile} {
        roll_size 100mb
        roll_keep 10
        roll_keep_for 720h
      }
      format json
      level INFO
    }
  '';

  # Garage website routing is hostname-based. Both the temporary same-origin
  # route and the canonical asset hostname reuse this proxy block.
  editorialAssetsProxy = ''
    @unsupportedMethod not method GET HEAD
    respond @unsupportedMethod "Method Not Allowed" 405

    reverse_proxy http://lotus:3902 {
      header_up Host host.tailnet.example
      header_down Access-Control-Allow-Origin "*"
      header_down Cache-Control "public, max-age=300, stale-while-revalidate=86400"

      @missing status 404
      handle_response @missing {
        header Cache-Control "no-store"
        header Content-Type "text/plain; charset=utf-8"
        respond "Not Found" 404
      }
    }
  '';

  # Routage public final : Core owns /api/* and Stripe webhook; Astro owns UI/BFF.
  appRouting = ''
    # Gateway health check
    handle /health {
      respond "OK" 200
    }

    # Stripe webhook — routed directly to Core
    handle /stripe/webhook {
      reverse_proxy mimosa:3000
    }

    # Astro hashed assets: served by Mimosa's cumulative asset service so older cached HTML
    # can still resolve previous build hashes during the retention window.
    handle /_astro/* {
      reverse_proxy mimosa:4322 {
        @missing status 404
        handle_response @missing {
          header Cache-Control "no-store"
          header Content-Type "text/plain; charset=utf-8"
          respond "Not Found" 404
        }

        header_down Cache-Control "public, max-age=31536000, immutable"
      }
    }

    # Editorial event covers are mutable content, so do not let Cloudflare or browsers
    # keep stale images after a featured event/cover deploy.
    handle /covers/events/* {
      reverse_proxy mimosa:4321 {
        @missing status 404
        handle_response @missing {
          header Cache-Control "no-store"
          header Content-Type "text/plain; charset=utf-8"
          respond "Not Found" 404
        }

        header_down Cache-Control "no-store"
      }
    }

    # Astro BFF routes stay on the web server and must not be cached by shared clients.
    handle /bff/* {
      reverse_proxy mimosa:4321 {
        header_down Cache-Control "no-store"
      }
    }

    # Core backend routes must not inherit HTML/static caching semantics.
    handle /api/* {
      reverse_proxy mimosa:3000 {
        header_down Cache-Control "no-store"
      }
    }

    # Everything else → Astro web. Keep HTML/page responses revalidated.
    # Files from the Nix store all carry the same date (1970-01-01, mtime 1000 ms = 3e8), so a
    # validator built on it never changes between releases: browsers would get 304 and keep old
    # pages. Drop only these validators; real dates (content releases) still get their 304.
    handle {
      @storeDate header If-Modified-Since "Thu, 01 Jan 1970 *"
      request_header @storeDate -If-Modified-Since
      @storeEtag header If-None-Match "*-3e8\""
      request_header @storeEtag -If-None-Match

      reverse_proxy mimosa:4321 {
        header_down Cache-Control "public, max-age=0, must-revalidate"
      }
    }
  '';

  # Routage simplifié pour accès direct via Tailscale (pas de restriction IP)
  # Si on accède via le hostname Tailscale, on est déjà authentifié
  tailscaleDirectRouting = appRouting;
in
{
  # Configuration Caddy - Gateway reverse proxy
  services.caddy = {
    enable = true;

    # Pas de HTTPS auto (Cloudflare gère le TLS en amont)
    globalConfig = ''
      auto_https off

      # Trust Cloudflare Tunnel pour obtenir la vraie IP client
      servers {
        trusted_proxies static 127.0.0.1/32 ::1
        client_ip_headers CF-Connecting-IP X-Forwarded-For
        metrics
      }
    '';

    # VirtualHost principal (production)
    virtualHosts."http://jeremiealcaraz.com" = {
      extraConfig = ''
        # Compression
        encode gzip zstd

        # Headers de sécurité
        header {
          ${commonSecurityHeaders}
        }

        # Logs JSON
        ${mkLogConfig "/var/log/caddy/jeremiealcaraz.com.log"}

        # Routage public vers site principal
        ${appRouting}
      '';
    };

    # Canonical public origin for J12Z editorial media. A dedicated locally
    # managed Cloudflare tunnel keeps this hostname fully reproducible in Git.
    virtualHosts."http://assets.jeremiealcaraz.com" = {
      extraConfig = ''
        encode gzip zstd

        header {
          X-Content-Type-Options "nosniff"
          Referrer-Policy "strict-origin-when-cross-origin"
          Permissions-Policy "geolocation=(), microphone=(), camera=()"
          -Server
        }

        ${mkLogConfig "/var/log/caddy/assets.jeremiealcaraz.com.log"}

        ${editorialAssetsProxy}
      '';
    };

    # MimiBrand: an isolated loopback origin. Only explicitly published copies
    # from the dedicated website bucket can be returned by this listener.
    virtualHosts."http://brand.jeremiealcaraz.com:8086" = {
      extraConfig = ''
        bind 127.0.0.1
        header {
          Cache-Control "no-store"
          X-Content-Type-Options "nosniff"
          Content-Security-Policy "default-src 'none'; sandbox"
          -Server
        }
        @image {
          method GET HEAD
          path_regexp brandImage ^/images/[a-f0-9]{64}\.(png|jpg|webp)$
        }
        handle @image {
          reverse_proxy http://lotus:3902 {
            header_up Host host.tailnet.example
            header_down Cache-Control "no-store"
          }
        }
        respond "Not Found" 404
      '';
    };

    # VirtualHost de test (preview hawthorn)
    virtualHosts."http://hawthorn-preview.jeremiealcaraz.com" = {
      extraConfig = ''
        # Compression
        encode gzip zstd

        # Headers de sécurité
        header {
          ${commonSecurityHeaders}
        }

        # Logs JSON
        ${mkLogConfig "/var/log/caddy/hawthorn-preview.log"}

        # Routage public vers site principal
        ${appRouting}
      '';
    };

    # Endpoint Prometheus metrics (scrape par VictoriaMetrics sur myosotis)
    virtualHosts."http://:9180" = {
      extraConfig = ''
        metrics /metrics
      '';
    };

    # VirtualHost pour accès direct via Tailscale (http://hawthorn)
    virtualHosts."http://hawthorn" = {
      extraConfig = ''
        # Compression
        encode gzip zstd

        # Headers de sécurité
        header {
          ${commonSecurityHeaders}
        }

        # Logs JSON
        ${mkLogConfig "/var/log/caddy/hawthorn-tailscale.log"}

        # Routage direct (pas de restriction IP car déjà sur Tailscale)
        ${tailscaleDirectRouting}
      '';
    };
  };

  # Ouvrir les ports firewall (HTTP pour le tunnel local)
  networking.firewall = {
    allowedTCPPorts = [ 80 ];
    # Métriques Caddy accessibles uniquement via Tailscale
    interfaces."tailscale0".allowedTCPPorts = [ 9180 ];
  };

  # Secret Cloudflare Tunnel (même token que mimosa)
  sops.secrets.cloudflare-tunnel-token = {
    owner = "root";
    group = "root";
    mode = "0444";
  };

  sops.secrets.cloudflare-assets-tunnel-credentials = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  sops.secrets.cloudflare-mimibrand-tunnel-credentials = {
    owner = "root";
    group = "root";
    mode = "0400";
  };

  systemd.services.cloudflared-mimibrand = {
    description = "Cloudflare Tunnel for brand.jeremiealcaraz.com";
    after = [ "network-online.target" "caddy.service" ];
    wants = [ "network-online.target" "caddy.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      LoadCredential = "tunnel-credentials:${config.sops.secrets.cloudflare-mimibrand-tunnel-credentials.path}";
      ExecStart = "${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20243 run --credentials-file %d/tunnel-credentials --url http://127.0.0.1:8086 --http-host-header brand.jeremiealcaraz.com ${mimiBrandTunnelId}";
      Restart = "on-failure";
      RestartSec = "5s";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
    };
  };

  # Configuration Cloudflare Tunnel
  systemd.services.cloudflared-assets = {
    description = "Cloudflare Tunnel for assets.jeremiealcaraz.com";
    after = [ "network-online.target" "caddy.service" ];
    wants = [ "network-online.target" "caddy.service" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      LoadCredential = "tunnel-credentials:${config.sops.secrets.cloudflare-assets-tunnel-credentials.path}";
      ExecStart = "${pkgs.bash}/bin/bash -c 'exec ${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate --metrics 127.0.0.1:20242 run --credentials-file $CREDENTIALS_DIRECTORY/tunnel-credentials --url http://127.0.0.1:80 --http-host-header assets.jeremiealcaraz.com ${assetsTunnelId}'";
      Restart = "on-failure";
      RestartSec = "5s";
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [];
    };
  };

  systemd.services.cloudflared = {
    description = "Cloudflare Tunnel";
    after = [ "network-online.target" ];
    wants = [ "network-online.target" ];
    wantedBy = [ "multi-user.target" ];

    serviceConfig = {
      Type = "simple";
      DynamicUser = true;
      # Charger le token comme credential systemd
      LoadCredential = "tunnel-token:${config.sops.secrets.cloudflare-tunnel-token.path}";
      # Utiliser bash pour lire le token depuis $CREDENTIALS_DIRECTORY
      ExecStart = "${pkgs.bash}/bin/bash -c 'exec ${pkgs.cloudflared}/bin/cloudflared tunnel --no-autoupdate run --token $(cat $CREDENTIALS_DIRECTORY/tunnel-token)'";
      Restart = "on-failure";
      RestartSec = "5s";

      # Hardening
      NoNewPrivileges = true;
      PrivateTmp = true;
      ProtectSystem = "strict";
      ProtectHome = true;
      ReadWritePaths = [];
    };
  };
}

