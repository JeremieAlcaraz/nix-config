{
  description = "Host-first, multi-runtime infrastructure with NixOS and nix-darwin outputs";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-24.11";
    nixpkgs-unstable.url = "github:NixOS/nixpkgs/nixpkgs-unstable";
    # Dedicated Gitea pin for Dandelion: bumping it upgrades only Gitea, not
    # the shared unstable consumers (Tailscale, Darwin Home Manager).
    nixpkgs-gitea.url = "github:NixOS/nixpkgs/nixpkgs-unstable";

    nix-yazi-plugins = {
      url = "github:lordkekz/nix-yazi-plugins";
      inputs.nixpkgs.follows = "nixpkgs-unstable";
    };

    j12zdotcom = {
      url = "git+https://host.tailnet.example/jeremiealcaraz/j12zdotcom.git";
      # Keep the application's own nixpkgs selection independent.
      flake = true;
    };

    sops-nix = {
      url = "github:Mic92/sops-nix";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    home-manager = {
      url = "github:nix-community/home-manager/release-24.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    darwin = {
      url = "github:lnl7/nix-darwin/nix-darwin-24.11";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    try = {
      url = "github:tobi/try";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  # Keep the conventional root flake interface while isolating Nix internals.
  outputs = inputs: import ./nix/outputs.nix inputs;
}
