{ config, lib, modulesPath, pkgs, nixpkgs-unstable, cutover ? false, ... }:

let
  unstablePkgs = import nixpkgs-unstable { system = "x86_64-linux"; };
  hostName = if cutover then "dandelion" else "dandelion-stage";
  giteaDomain = "${hostName}host.tailnet.example";
in
{
  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
    ../dandelion/services/gitea/gitea-restic-backup.nix
  ];

  system.stateVersion = "24.11";
  nixpkgs.hostPlatform = "x86_64-linux";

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
    package = unstablePkgs.gitea;
    appName = "Dandelion staging";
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
        SSH_DOMAIN = giteaDomain;
        SSH_PORT = if cutover then 22 else 2222;
        SSH_LISTEN_PORT = 2222;
      };
      service.DISABLE_REGISTRATION = true;
      actions.ENABLED = cutover;
      mailer.ENABLED = false;
      cron.ENABLED = cutover;
      mirror.ENABLED = cutover;
      webhook.ALLOWED_HOST_LIST = "loopback";
      metrics.ENABLED = true;
      session.PROVIDER = "db";
      log.LEVEL = "Info";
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
