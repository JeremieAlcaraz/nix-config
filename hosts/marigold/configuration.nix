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

  # 1Password CLI (op): a single source, the Nix package, installed as a real
  # file at the stable path /usr/local/bin/op (infra#934). macOS binds the
  # "data from other apps" grant (Full Disk Access) to the binary path and its
  # signature (com.1password.op, team 2BUA8C4S2C); a /nix/store path changes on
  # every version, /usr/local/bin/op does not. Raycast and 1Password's own docs
  # also look there first. Only interactive human use goes through the app;
  # agents use the `agents` service account (infra#937).
  system.activationScripts.postActivation.text = lib.mkAfter ''
    op_src="${pkgs._1password-cli}/bin/op"
    op_dst=/usr/local/bin/op
    if ! /usr/bin/cmp -s "$op_src" "$op_dst"; then
      /bin/mkdir -p /usr/local/bin
      /usr/bin/install -m 0755 -o root -g wheel "$op_src" "$op_dst.new"
      /bin/mv -f "$op_dst.new" "$op_dst"
      echo "op: installed $("$op_dst" --version) at $op_dst"
    fi
    /usr/bin/codesign --verify --strict "$op_dst" \
      || echo "op: warning, invalid signature on $op_dst" >&2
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
