{ config, lib, modulesPath, pkgs, nixpkgs-unstable, ... }:

let
  unstablePkgs = import nixpkgs-unstable { system = "x86_64-linux"; };
in
{
  imports = [
    (modulesPath + "/virtualisation/proxmox-lxc.nix")
  ];

  system.stateVersion = "24.11";
  nixpkgs.hostPlatform = "x86_64-linux";

  proxmoxLXC = {
    enable = true;
    privileged = false;
    manageHostName = true;
    manageNetwork = false;
  };

  networking.hostName = "dandelion-stage";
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
    useRoutingFeatures = "none";
    openFirewall = false;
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
        DOMAIN = "host.tailnet.example";
        HTTP_ADDR = "0.0.0.0";
        HTTP_PORT = 3000;
        ROOT_URL = "http://host.tailnet.example:3000/";
        START_SSH_SERVER = true;
        SSH_DOMAIN = "host.tailnet.example";
        SSH_PORT = 2222;
        SSH_LISTEN_PORT = 2222;
      };
      service.DISABLE_REGISTRATION = true;
      actions.ENABLED = false;
      mailer.ENABLED = false;
      cron.ENABLED = false;
      mirror.ENABLED = false;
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

  environment.etc."dandelion-stage/SAFETY".text = ''
    staging_identity=dandelion-stage
    canonical_identity_forbidden=dandelion
    service_vip_forbidden=svc:gitea
    actions_enabled=false
    outbound_mail_enabled=false
  '';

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
      assertion = config.networking.hostName == "dandelion-stage";
      message = "The staging LXC must not use the canonical dandelion hostname";
    }
    {
      assertion = config.services.gitea.settings.actions.ENABLED == false;
      message = "Gitea Actions must remain disabled on staging";
    }
  ];
}
