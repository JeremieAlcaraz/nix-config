{ config, lib, modulesPath, pkgs, nixpkgs-unstable, nixpkgs-gitea, cutover ? false, ... }:

let
  unstablePkgs = import nixpkgs-unstable { system = "x86_64-linux"; };
  giteaPkgs = import nixpkgs-gitea { system = "x86_64-linux"; };
  hostName = if cutover then "dandelion" else "dandelion-stage";
  giteaDomain = "${hostName}host.tailnet.example";
  catppuccinGiteaTheme = pkgs.fetchzip {
    url = "https://github.com/catppuccin/gitea/releases/download/v1.0.1/catppuccin-gitea.tar.gz";
    sha256 = "sha256-et5luA3SI7iOcEIQ3CVIu0+eiLs8C/8mOitYlWQa/uI=";
    stripRoot = false;
  };
in
{
  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
    ./services/gitea/gitea-restic-backup.nix
    ../../nix/modules/monitoring/node-exporter.nix
  ];

  system.stateVersion = "24.11";
  nixpkgs.hostPlatform = "x86_64-linux";
  time.timeZone = "Europe/Paris";

  proxmoxLXC = {
    enable = true;
    privileged = false;
    manageHostName = true;
    manageNetwork = false;
  };

  networking.hostName = hostName;
  networking.useDHCP = false;
  networking.interfaces.eth0.useDHCP = true;
  systemd.network.wait-online.enable = false;

  networking.firewall = {
    enable = true;
    allowedTCPPorts = [ 22 3000 2222 ];
  };

  nix.settings = {
    experimental-features = [ "nix-command" "flakes" ];
    trusted-users = [ "root" "jeremie" ];
    substituters = [
      "https://cache.nixos.org"
      "http://magnolia:5000"
    ];
    trusted-public-keys = [
      "cache.nixos.org-1:6NCHdD59X431o0gWypbMrAURkbJ16ZPMQFGspcDShjY="
      "magnolia.cache:7MVdzDOzQsVItEh+ewmU4Ga8TOke40asmXY1p9nQhC0="
    ];
  };

  users.mutableUsers = false;
  users.users = {
    root.hashedPassword = "!";
    jeremie = {
      isNormalUser = true;
      createHome = true;
      home = "/home/jeremie";
      extraGroups = [ "wheel" ];
      shell = pkgs.fish;
      openssh.authorizedKeys.keys = [
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKmKLrSci3dXG3uHdfhGXCgOXj/ZP2wwQGi36mkbH/YM jeremie@mac"
        "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIL/86QE9e0ymSz67B8ShU9V5smHpdLKF+KH8tUaYudxi magnolia-deploy@github"
      ];
    };
  };

  programs.fish.enable = true;

  security.sudo = {
    enable = true;
    wheelNeedsPassword = false;
  };

  services.openssh = {
    enable = true;
    settings = {
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      PubkeyAuthentication = true;
      PermitRootLogin = "no";
    };
  };

  services.tailscale = {
    enable = true;
    package = unstablePkgs.tailscale;
    useRoutingFeatures = "none";
    openFirewall = false;
  };

  systemd.services.lxc-network-udev-trigger = {
    description = "Trigger the LXC veth udev event required by systemd-networkd";
    after = [ "systemd-udevd.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig.Type = "oneshot";
    script = ''
      ${pkgs.systemd}/bin/udevadm trigger --action=add /sys/class/net/eth0
      ${pkgs.systemd}/bin/networkctl reload
      ${pkgs.systemd}/bin/networkctl reconfigure eth0
    '';
  };

  services.postgresql = {
    enable = true;
    package = pkgs.postgresql_16;
    ensureDatabases = [ "gitea" ];
    ensureUsers = [{
      name = "gitea";
      ensureDBOwnership = true;
    }];
  };

  sops.age.keyFile = "/var/lib/sops-nix/key.txt";
  services.gitea-restic-backup.enable = cutover;

  services.gitea = {
    enable = true;
    package = giteaPkgs.gitea;
    appName = if cutover then "Dandelion" else "Dandelion staging";
    database = {
      type = "postgres";
      host = "/run/postgresql";
      name = "gitea";
      user = "gitea";
    };
    settings = {
      server = {
        DOMAIN = giteaDomain;
        HTTP_ADDR = "0.0.0.0";
        HTTP_PORT = 3000;
        ROOT_URL = if cutover then "https://${giteaDomain}/" else "http://${giteaDomain}:3000/";
        START_SSH_SERVER = true;
        # Production Git SSH is exposed by the Tailscale service, not host OpenSSH.
        # Keep the isolated stage identity and direct port unchanged.
        SSH_DOMAIN = if cutover then "host.tailnet.example" else giteaDomain;
        SSH_PORT = if cutover then 22 else 2222;
        SSH_LISTEN_PORT = 2222;
      };
      service.DISABLE_REGISTRATION = true;
      actions = {
        ENABLED = cutover;
        # Gitea 28 expires completed runs after 400 days by default; keep history.
        RUN_RETENTION_DAYS = 0;
      };
      mailer.ENABLED = false;
      cron.ENABLED = cutover;
      mirror.ENABLED = cutover;
      # Gitea 28 moved the webhook/OAuth2 allowlist to [security]; strict keeps
      # it exclusive (lax would allow every public host).
      security = {
        EGRESS_MODE = "strict";
        ALLOWED_HOST_LIST = "loopback";
      };
      metrics.ENABLED = true;
      session.PROVIDER = "db";
      log.LEVEL = "Info";
      ui = {
        DEFAULT_THEME = "catppuccin-mauve-auto";
        THEMES = "gitea,auto,arc-green,"
          + "catppuccin-blue-auto,catppuccin-flamingo-auto,catppuccin-green-auto,catppuccin-lavender-auto,catppuccin-maroon-auto,catppuccin-mauve-auto,catppuccin-peach-auto,catppuccin-pink-auto,catppuccin-red-auto,catppuccin-rosewater-auto,catppuccin-sapphire-auto,catppuccin-sky-auto,catppuccin-teal-auto,catppuccin-yellow-auto,"
          + "catppuccin-latte-blue,catppuccin-latte-flamingo,catppuccin-latte-green,catppuccin-latte-lavender,catppuccin-latte-maroon,catppuccin-latte-mauve,catppuccin-latte-peach,catppuccin-latte-pink,catppuccin-latte-red,catppuccin-latte-rosewater,catppuccin-latte-sapphire,catppuccin-latte-sky,catppuccin-latte-teal,catppuccin-latte-yellow,"
          + "catppuccin-frappe-blue,catppuccin-frappe-flamingo,catppuccin-frappe-green,catppuccin-frappe-lavender,catppuccin-frappe-maroon,catppuccin-frappe-mauve,catppuccin-frappe-peach,catppuccin-frappe-pink,catppuccin-frappe-red,catppuccin-frappe-rosewater,catppuccin-frappe-sapphire,catppuccin-frappe-sky,catppuccin-frappe-teal,catppuccin-frappe-yellow,"
          + "catppuccin-macchiato-blue,catppuccin-macchiato-flamingo,catppuccin-macchiato-green,catppuccin-macchiato-lavender,catppuccin-macchiato-maroon,catppuccin-macchiato-mauve,catppuccin-macchiato-peach,catppuccin-macchiato-pink,catppuccin-macchiato-red,catppuccin-macchiato-rosewater,catppuccin-macchiato-sapphire,catppuccin-macchiato-sky,catppuccin-macchiato-teal,catppuccin-macchiato-yellow,"
          + "catppuccin-mocha-blue,catppuccin-mocha-flamingo,catppuccin-mocha-green,catppuccin-mocha-lavender,catppuccin-mocha-maroon,catppuccin-mocha-mauve,catppuccin-mocha-peach,catppuccin-mocha-pink,catppuccin-mocha-red,catppuccin-mocha-rosewater,catppuccin-mocha-sapphire,catppuccin-mocha-sky,catppuccin-mocha-teal,catppuccin-mocha-yellow";
      };
      "git.timeout" = {
        DEFAULT = 3600;
        MIGRATE = 3600;
        MIRROR = 3600;
        CLONE = 3600;
        PULL = 3600;
        GC = 3600;
      };
    };
  };

  systemd.tmpfiles.rules = [
    "d /var/lib/dandelion-stage 0700 root root -"
    "f /var/lib/dandelion-stage/NO_PRODUCTION_IDENTITY 0600 root root -"
    "d ${config.services.gitea.stateDir}/custom/public 0755 gitea gitea -"
    "d ${config.services.gitea.stateDir}/custom/public/assets 0755 gitea gitea -"
    "L+ ${config.services.gitea.stateDir}/custom/public/assets/css - - - - ${catppuccinGiteaTheme}"
    "d ${config.services.gitea.stateDir}/custom/public/assets/img 0755 gitea gitea -"
    "L+ ${config.services.gitea.stateDir}/custom/public/assets/img/logo.svg - - - - ${../../assets/logo.svg}"
    "d ${config.services.gitea.stateDir}/custom/public/assets/custom 0755 gitea gitea -"
    "L+ ${config.services.gitea.stateDir}/custom/public/assets/custom/custom.css - - - - ${./services/gitea/gitea-custom/custom.css}"
    "d ${config.services.gitea.stateDir}/custom/templates 0755 gitea gitea -"
    "d ${config.services.gitea.stateDir}/custom/templates/custom 0755 gitea gitea -"
    "L+ ${config.services.gitea.stateDir}/custom/templates/custom/header.tmpl - - - - ${./services/gitea/gitea-custom/custom-header.tmpl}"
  ];

  environment.etc."dandelion-stage/SAFETY".text = if cutover then ''
    identity=dandelion
    cutover_mode=true
    source_vm_must_be_offline=true
    actions_enabled=true
    outbound_mail_enabled=false
  '' else ''
    staging_identity=dandelion-stage
    canonical_identity_forbidden=dandelion
    service_vip_forbidden=svc:gitea
    actions_enabled=false
    outbound_mail_enabled=false
  '';

  systemd.services.tailscale-serve-gitea = lib.mkIf cutover {
    description = "Expose Gitea through the canonical Tailscale service";
    after = [ "tailscaled.service" "gitea.service" ];
    wants = [ "tailscaled.service" "gitea.service" ];
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail
      for i in {1..60}; do
        ${pkgs.curl}/bin/curl -fsS http://127.0.0.1:3000/api/v1/version >/dev/null 2>&1 && break
        sleep 2
      done
      ${config.services.tailscale.package}/bin/tailscale serve advertise svc:gitea >/dev/null 2>&1 || true
      ${config.services.tailscale.package}/bin/tailscale serve --yes --bg --service=svc:gitea --https=443 http://127.0.0.1:3000
      ${config.services.tailscale.package}/bin/tailscale serve --yes --bg --service=svc:gitea --tcp=22 tcp://127.0.0.1:2222
    '';
  };

  environment.systemPackages = with pkgs; [
    curl
    fish
    git
    htop
    jq
    postgresql_16
    rclone
    restic
    ripgrep
  ];

  assertions = [
    {
      assertion = config.networking.hostName == hostName;
      message = "The LXC hostname must match its selected staging/cutover mode";
    }
    {
      assertion = config.services.gitea.settings.actions.ENABLED == cutover;
      message = "Gitea Actions must be disabled on staging and enabled only in cutover mode";
    }
  ];
}
