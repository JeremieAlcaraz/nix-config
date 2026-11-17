{ config, lib, pkgs, ... }: {
  nixpkgs.config.allowUnfree = true;

  security.pam.enableSudoTouchIdAuth = true; # Use Touch ID for sudo authentication.

  # The package is declared in ~/code/dotfiles/Brewfile. pam_reattach must run
  # before pam_tid so sudo launched inside tmux can reach the Aqua session.
  # sudo_local is Apple's persistent local override and survives macOS updates.
  system.activationScripts.sudoTouchIdTmux = lib.stringAfter [ "pam" ] ''
    /bin/cat > /etc/pam.d/sudo_local <<'EOF'
    # sudo_local: managed by ~/code/infra/hosts/marigold/configuration.nix
    auth       optional       /opt/homebrew/lib/pam/pam_reattach.so ignore_ssh
    auth       sufficient     pam_tid.so
    EOF
    /usr/sbin/chown root:wheel /etc/pam.d/sudo_local
    /bin/chmod 0444 /etc/pam.d/sudo_local
  '';

  # Homebrew (dotfiles/Brewfile) for login shells such as `just` recipes (`bash -lc`).
  # Order 1300 places it after nix-darwin's system paths (1200): macOS tools such
  # as /usr/bin/python3 keep precedence; Homebrew-only tools (yq, rg, uvx) resolve.
  environment.systemPath = lib.mkOrder 1300 [ "/opt/homebrew/bin" "/opt/homebrew/sbin" ];

  fonts.packages = [ pkgs.fira-code pkgs.jetbrains-mono ]; # Install monospace fonts.

  # === macOS global defaults (NSGlobalDomain) ===
  system.defaults.NSGlobalDomain = {
    AppleShowAllExtensions = true; # Always show file extensions in Finder.
    AppleInterfaceStyleSwitchesAutomatically = true; # Auto-switch light/dark.
    KeyRepeat = 1; # Fast key repeat rate.
    NSAutomaticCapitalizationEnabled = true; # Enable auto-capitalization.
    NSAutomaticPeriodSubstitutionEnabled = true; # Enable double-space -> period.
    NSAutomaticSpellingCorrectionEnabled = false; # Disable auto-correct.
    NSAutomaticWindowAnimationsEnabled = false; # Disable window animations.
  };

  # === Custom global defaults not exposed by nix-darwin ===
  system.defaults.CustomUserPreferences."NSGlobalDomain" = {
    AppleAccentColor = 6; # Accent color index (6 = pink).
    AppleHighlightColor = "0.819608 0.466667 0.603922 D1779A"; # Highlight color (RGB + name).
    AppleIconAppearanceTintColor = "Other";
    AppleIconAppearanceCustomTintColor = "0.819608 0.466667 0.603922 1.000000"; # #d1779a RGBA
  };

  # Disable automatic macOS Software Update steps so they stay under manual control.
  system.defaults.SoftwareUpdate.AutomaticallyInstallMacOSUpdates = false;
  # AutomaticCheckEnabled et AutomaticDownload n'existent plus dans nix-darwin 24.11
  system.defaults.CustomUserPreferences."com.apple.softwareupdate" = {
    AutomaticCheckEnabled = false;
    AutomaticDownload = false;
  };

  users.users.jeremiealcaraz.home = "~";

  system.defaults.CustomUserPreferences."org.hammerspoon.Hammerspoon" = {
    MJConfigFile = "${config.users.users.jeremiealcaraz.home}/.config/hammerspoon/init.lua";
  };

  programs.direnv.enable = true;
  programs.direnv.nix-direnv.enable = true;

  # Obligatoire pour ne pas casser l'install Determinate
  nix.enable = false;

  system.stateVersion = 4;
}
