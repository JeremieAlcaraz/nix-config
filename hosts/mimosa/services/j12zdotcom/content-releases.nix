# Atomic activation boundary for immutable J12Z partial-SSG releases (#635).
#
# Hawthorn continues to proxy the public site to mimosa:4321. Nginx now owns
# that port locally: it serves content-owned routes from the atomic `current`
# pointer and proxies every other request to the unchanged Astro Node runtime
# on 127.0.0.1:4324.

{ config, lib, pkgs, ... }:

let
  cfg = config.mimosa.webserver;

  # Both paths live outside the application user's writable home. The Astro
  # and Core processes therefore cannot rename or delete root-owned releases
  # through parent-directory permissions.
  releaseRoot = "/var/lib/j12zdotcom-content-releases";
  incomingRoot = "/var/lib/j12zdotcom-content-incoming";
  stateRoot = "${releaseRoot}/state";
  astroAssetsRoot = "/var/lib/j12zdotcom/astro-assets";
  appUpstream = "http://127.0.0.1:4324";
  localOrigin = "http://127.0.0.1:4321";
  publicOrigin = "https://jeremiealcaraz.com";

  controller = pkgs.writeTextFile {
    name = "j12z-content-release-control";
    destination = "/bin/j12z-content-release";
    executable = true;
    text = ''
      #!${pkgs.python3}/bin/python3
      ${builtins.readFile ./content-release-control.py}
    '';
  };

  proxyToAstro = ''
    proxy_pass ${appUpstream};
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header X-Real-IP $remote_addr;
    proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
    # Hawthorn/Cloudflare terminate the public HTTPS connection before this
    # internal HTTP hop. Never expose Mimosa's scheme or port to Astro.
    proxy_set_header X-Forwarded-Host $host;
    proxy_set_header X-Forwarded-Proto https;
    proxy_set_header X-Forwarded-Port 443;
    proxy_set_header Upgrade $http_upgrade;
    proxy_set_header Connection $connection_upgrade;
    proxy_read_timeout 60s;
  '';

  # Before the first successful static activation, the marker is absent and
  # the existing application remains the compatibility source. Once the marker
  # exists, a missing content route is an authoritative 404 and can never fall
  # through to stale HTML bundled in the application package.
  contentLocation = ''
    error_page 418 = @astro;
    if (!-f ${stateRoot}/active-release.json) { return 418; }
    root ${releaseRoot}/current;
    try_files $uri $uri/index.html =404;
    add_header Cache-Control "public, max-age=0, must-revalidate" always;
  '';

  contentExactLocation = ''
    error_page 418 = @astro;
    if (!-f ${stateRoot}/active-release.json) { return 418; }
    root ${releaseRoot}/current;
    try_files $uri =404;
    add_header Cache-Control "public, max-age=0, must-revalidate" always;
  '';

  redirectWhenActive = target: ''
    error_page 418 = @astro;
    if (!-f ${stateRoot}/active-release.json) { return 418; }
    return 308 ${target};
  '';

  activationRequest = pkgs.writeShellApplication {
    name = "j12z-content-activate";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      set -euo pipefail
      if [ "$#" -ne 1 ] || [[ ! "$1" =~ ^[0-9a-f]{64}$ ]]; then
        echo "usage: j12z-content-activate <64-character-release-id>" >&2
        exit 2
      fi
      exec systemctl start "j12zdotcom-content-activate@$1.service"
    '';
  };

  activationStatus = pkgs.writeShellApplication {
    name = "j12z-content-activation-status";
    runtimeInputs = [ pkgs.systemd ];
    text = ''
      set -euo pipefail
      if [ "$#" -ne 1 ] || [[ ! "$1" =~ ^[0-9a-f]{64}$ ]]; then
        echo "usage: j12z-content-activation-status <64-character-release-id>" >&2
        exit 2
      fi
      exec systemctl status --no-pager "j12zdotcom-content-activate@$1.service"
    '';
  };
in
{
  config = lib.mkIf cfg.enable {
    users.groups.j12zdotcom-content = { };
    users.users.j12zdotcom-content-deploy = {
      isSystemUser = true;
      group = "j12zdotcom-content";
      home = incomingRoot;
      createHome = false;
      shell = "${pkgs.bashInteractive}/bin/bash";
      description = "Least-privilege upload identity for J12Z static content releases";
    };

    systemd.tmpfiles.rules = [
      "d ${releaseRoot} 0755 root root -"
      "d ${releaseRoot}/releases 0755 root root -"
      "d ${incomingRoot} 0750 j12zdotcom-content-deploy j12zdotcom-content -"
      "d ${stateRoot} 0755 root root -"
      "f ${releaseRoot}/lock 0600 root root -"
    ];

    # A dedicated token is intentionally required. The Cloudflare Tunnel token
    # is not accepted for cache purge. These two SOPS keys must be provisioned
    # before the first activation; otherwise the oneshot fails before any
    # release can remain active.
    sops.secrets."j12zdotcom-content-cloudflare-token" = {
      sopsFile = ../../secrets/mimosa.yaml;
      owner = "root";
      group = "root";
      mode = "0400";
    };
    sops.secrets."j12zdotcom-content-cloudflare-zone-id" = {
      sopsFile = ../../secrets/mimosa.yaml;
      owner = "root";
      group = "root";
      mode = "0400";
    };

    environment.systemPackages = [ controller activationRequest activationStatus ];

    systemd.services."j12zdotcom-content-activate@" = {
      description = "Validate and atomically activate J12Z content release %i";
      after = [ "network-online.target" "nginx.service" "j12zdotcom-astro-assets.service" ];
      wants = [ "network-online.target" "nginx.service" "j12zdotcom-astro-assets.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        Group = "root";
        LoadCredential = [
          "cloudflare-token:${config.sops.secrets."j12zdotcom-content-cloudflare-token".path}"
          "cloudflare-zone-id:${config.sops.secrets."j12zdotcom-content-cloudflare-zone-id".path}"
        ];
        ExecStart = "${controller}/bin/j12z-content-release activate --source ${incomingRoot}/%i --expected-release-id %i --remove-source-on-success --root ${releaseRoot} --astro-assets-root ${astroAssetsRoot} --local-origin ${localOrigin} --public-origin ${publicOrigin} --cloudflare-zone-id-file %d/cloudflare-zone-id --cloudflare-token-file %d/cloudflare-token --retention 3";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ releaseRoot incomingRoot astroAssetsRoot ];
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
      };
    };

    systemd.services.j12zdotcom-content-rollback = {
      description = "Atomically roll back the active J12Z content release";
      after = [ "network-online.target" "nginx.service" "j12zdotcom-astro-assets.service" ];
      wants = [ "network-online.target" "nginx.service" "j12zdotcom-astro-assets.service" ];
      serviceConfig = {
        Type = "oneshot";
        User = "root";
        Group = "root";
        LoadCredential = [
          "cloudflare-token:${config.sops.secrets."j12zdotcom-content-cloudflare-token".path}"
          "cloudflare-zone-id:${config.sops.secrets."j12zdotcom-content-cloudflare-zone-id".path}"
        ];
        ExecStart = "${controller}/bin/j12z-content-release rollback --root ${releaseRoot} --astro-assets-root ${astroAssetsRoot} --local-origin ${localOrigin} --public-origin ${publicOrigin} --cloudflare-zone-id-file %d/cloudflare-zone-id --cloudflare-token-file %d/cloudflare-token --retention 3";
        NoNewPrivileges = true;
        PrivateTmp = true;
        ProtectHome = true;
        ProtectSystem = "strict";
        ReadWritePaths = [ releaseRoot astroAssetsRoot ];
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
      };
    };

    # The deployment identity can upload into incoming/ but cannot manipulate
    # release pointers. Activation and rollback cross the root boundary only via
    # these audited systemd units.
    security.sudo.extraRules = [
      {
        users = [ "j12zdotcom-content-deploy" ];
        commands = [
          {
            command = "/run/current-system/sw/bin/j12z-content-activate *";
            options = [ "NOPASSWD" ];
          }
          {
            command = "/run/current-system/sw/bin/j12z-content-activation-status *";
            options = [ "NOPASSWD" ];
          }
        ];
      }
    ];

    systemd.services.nginx = {
      after = [ "j12zdotcom.service" ];
      wants = [ "j12zdotcom.service" ];
    };

    services.nginx = {
      enable = true;
      recommendedGzipSettings = true;
      recommendedOptimisation = true;
      recommendedProxySettings = true;
      recommendedTlsSettings = false;
      appendHttpConfig = ''
        map $http_upgrade $connection_upgrade {
          default upgrade;
          "" close;
        }
      '';
      virtualHosts.j12zdotcom-content-gateway = {
        default = true;
        # Keep Nginx-owned canonical redirects root-relative. Otherwise the
        # internal HTTP listener generates http://host:4321 URLs that violate
        # the site's public CSP and break Astro client navigation.
        extraConfig = ''
          absolute_redirect off;
        '';
        listen = [
          {
            addr = "0.0.0.0";
            port = 4321;
          }
        ];
        locations = {
          "@astro".extraConfig = proxyToAstro;

          # Internal automation calls Core directly on 127.0.0.1:3000. Never
          # expose the monthly mutation endpoint through the public gateway.
          "= /api/cron/tickets/monthly".extraConfig = ''
            return 404;
          '';

          "= /blog".extraConfig = redirectWhenActive "/blog/";
          "^~ /blog/".extraConfig = contentLocation;

          "= /categories".extraConfig = redirectWhenActive "/categories/";
          "^~ /categories/".extraConfig = contentLocation;

          "= /theme".extraConfig = redirectWhenActive "/theme/";
          "^~ /theme/".extraConfig = contentLocation;

          "^~ /atom/".extraConfig = contentLocation;
          "= /search-index.json".extraConfig = contentExactLocation;
          "= /content-sitemap.xml".extraConfig = contentExactLocation;

          # Content-owned non-hashed assets are served from the active release
          # when present. Missing non-content paths continue to Astro.
          "/".extraConfig = ''
            root ${releaseRoot}/current;
            try_files $uri @astro;
            add_header Cache-Control "public, max-age=0, must-revalidate" always;
          '';
        };
      };
    };
  };
}
