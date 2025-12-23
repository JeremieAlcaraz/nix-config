{ pkgs, ... }: {
  nixpkgs.config.allowUnfree = true;

  homebrew = {
    enable = true;
    casks = [ "1password" ];
  };

  users.users.jeremiealcaraz.home = "~";

  # Obligatoire pour ne pas casser l'install Determinate
  nix.enable = false;

  system.stateVersion = 4;
}
