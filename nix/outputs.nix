# Nix-only outputs. The repository-wide operational entry point is ../justfile.
{ self, nixpkgs, nixpkgs-unstable, nixpkgs-gitea, nix-yazi-plugins, j12zdotcom, sops-nix, home-manager, darwin, try, ... }:
let
  system = "x86_64-linux";

  # Home Manager on Darwin needs unfree packages and the unstable overlay.
  pkgsLinux = import nixpkgs {
    inherit system;
  };

  pkgsDarwin = import nixpkgs {
    system = "aarch64-darwin";
    config.allowUnfree = true;
    overlays = [
      (final: prev: {
        unstable = import nixpkgs-unstable {
          system = "aarch64-darwin";
          config.allowUnfree = true;
        };
      })
    ];
  };
in {
  packages.${system}.surrealist-web = import ../hosts/mimosa/services/j12zdotcom/surrealist-web-package.nix {
    pkgs = pkgsLinux;
  };

  nixosConfigurations = {
    # Magnolia - Infrastructure Proxmox
    magnolia = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit nixpkgs-unstable; };
      modules = [
        ./modules/home-manager/base.nix
        ./modules/home-manager/ssh.nix
        ../hosts/magnolia/configuration.nix
        sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.jeremie = import ./home/jeremie.nix;
        }
      ];
    };

    # Mimosa Bootstrap - Configuration d'installation légère (SANS webserver)
    # Utilisez cette config pour l'installation initiale depuis l'ISO
    # Une fois installé, basculez vers "mimosa" pour activer le webserver
    mimosa-bootstrap = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit j12zdotcom nixpkgs-unstable; };
      modules = [
        ./modules/home-manager/base.nix
        ./modules/home-manager/ssh.nix
        ../hosts/mimosa/configuration.nix
        ../hosts/mimosa/services/j12zdotcom/webserver.nix
        sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.jeremie = import ./home/jeremie.nix;
        }
        # Webserver DÉSACTIVÉ - installation rapide depuis le cache
        {
          mimosa.webserver.enable = false;
        }
      ];
    };

    # Mimosa Production - Configuration complète (AVEC webserver j12zdotcom)
    # Après installation avec mimosa-bootstrap, activez cette config avec :
    #   sudo nixos-rebuild switch --flake .#mimosa
    mimosa = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit j12zdotcom nixpkgs-unstable; };
      modules = [
        ./modules/home-manager/base.nix
        ./modules/home-manager/ssh.nix
        ../hosts/mimosa/configuration.nix
        ../hosts/mimosa/services/j12zdotcom/webserver.nix
        sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.jeremie = import ./home/jeremie.nix;
        }
        # Webserver ACTIVÉ - configuration production complète
        {
          mimosa.webserver.enable = true;
        }
      ];
    };

    # Dandelion - canonical Gitea NixOS LXC on Daisy
    dandelion = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit nixpkgs-unstable nixpkgs-gitea; cutover = true; };
      modules = [
        sops-nix.nixosModules.sops
        ../hosts/dandelion/configuration.nix
      ];
    };

    # Dandelion recovery image - non-production identity and disabled effects.
    # Kept buildable so a fresh LXC can be restored without reusing canonical
    # Tailscale state, SSH host keys or running scheduled Gitea activity.
    dandelion-stage = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit nixpkgs-unstable nixpkgs-gitea; cutover = false; };
      modules = [
        sops-nix.nixosModules.sops
        ../hosts/dandelion/configuration.nix
      ];
    };

    # Myosotis - Observabilité (Grafana, Loki, VictoriaMetrics)
    myosotis = nixpkgs.lib.nixosSystem {
      inherit system;
      specialArgs = { inherit nixpkgs-unstable; };
      modules = [
        ./modules/home-manager/base.nix
        ./modules/home-manager/ssh.nix
        ../hosts/myosotis/configuration.nix
        sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.jeremie = import ./home/jeremie.nix;
        }
      ];
    };

    # Hawthorn - Gateway (Caddy + Cloudflare Tunnel)
    hawthorn = nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ./modules/home-manager/base.nix
        ./modules/home-manager/ssh.nix
        ../hosts/hawthorn/configuration.nix
        sops-nix.nixosModules.sops
        home-manager.nixosModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.users.jeremie = import ./home/jeremie.nix;
        }
      ];
    };

    # ISO d'installation personnalisée
    # Build avec: nix build .#nixosConfigurations.installer.config.system.build.isoImage
    installer = nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../iso/custom-installer.nix
      ];
    };
  };

  devShells = {
    # packer is unfree (bsl11); this shell needs allowUnfree explicitly,
    # independent of the caller's global nixpkgs.config.
    x86_64-linux.default = import ./dev-shell.nix {
      pkgs = import nixpkgs { system = "x86_64-linux"; config.allowUnfree = true; };
    };
    aarch64-darwin.default = import ./dev-shell.nix {
      pkgs = import nixpkgs { system = "aarch64-darwin"; config.allowUnfree = true; };
    };
  };

  darwinConfigurations = {
    marigold = darwin.lib.darwinSystem {
      system = "aarch64-darwin";
      modules = [
        ../hosts/marigold/configuration.nix
        home-manager.darwinModules.home-manager
        {
          home-manager.useGlobalPkgs = true;
          home-manager.useUserPackages = true;
          home-manager.backupFileExtension = "backup";
          home-manager.sharedModules = [
            sops-nix.homeManagerModules.sops
            (nix-yazi-plugins.legacyPackages.aarch64-darwin.homeManagerModules.default)
          ];
          home-manager.users.jeremiealcaraz = import ./home/marigold.nix;
          # Passer try à Home Manager
          home-manager.extraSpecialArgs = {
            inherit try nix-yazi-plugins;
          };
          # Rendre nixpkgs-unstable accessible dans les modules Home Manager
          nixpkgs.overlays = [
            (final: prev: {
              unstable = import nixpkgs-unstable {
                system = "aarch64-darwin";
                config.allowUnfree = true;
              };
            })
          ];
        }
      ];
    };
  };

  homeConfigurations = {
    jeremiealcaraz = home-manager.lib.homeManagerConfiguration {
      pkgs = pkgsDarwin;
      modules = [
        sops-nix.homeManagerModules.sops
        (nix-yazi-plugins.legacyPackages.aarch64-darwin.homeManagerModules.default)
        ./home/marigold.nix
      ];
      extraSpecialArgs = {
        inherit try nix-yazi-plugins;
      };
    };
  };
}
