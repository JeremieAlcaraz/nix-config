{ config, lib, pkgs, ... }:
{
  # Configuration sketchybar migrée vers Dotbot (lien direct ~/.config/sketchybar).

  # Crée le dossier de logs pour la redirection dans aerospace.toml
  home.file.".sketchybar/.keep".text = "";
  home.file."Library/Logs/SketchyBar/.keep".text = "";

  # Nom affiché dans Réglages > Ouverture et extensions.
  home.file.".local/libexec/marigold-launch-agents/sketchybar" = {
    text = ''
      #!/bin/bash
      exec /opt/homebrew/bin/sketchybar "$@"
    '';
    executable = true;
  };

  # Supervise sketchybar avec launchd pour éviter les arrêts silencieux.
  launchd.agents.sketchybar = {
    enable = true;
    config = {
      Label = "com.jeremie.sketchybar";
      ProgramArguments = [ "${config.home.homeDirectory}/.local/libexec/marigold-launch-agents/sketchybar" ];
      RunAtLoad = true;
      KeepAlive = {
        SuccessfulExit = false;
        Crashed = true;
      };
      ProcessType = "Interactive";
      ThrottleInterval = 5;
      EnvironmentVariables = {
        PATH = "/opt/homebrew/bin:/opt/homebrew/sbin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin";
      };
      StandardOutPath = "${config.home.homeDirectory}/Library/Logs/SketchyBar/stdout.log";
      StandardErrorPath = "${config.home.homeDirectory}/Library/Logs/SketchyBar/stderr.log";
    };
  };

  home.activation.sketchybarDependencies = lib.hm.dag.entryAfter ["writeBoundary"] ''
    set -euo pipefail

    font_path="${config.home.homeDirectory}/Library/Fonts/sketchybar-app-font.ttf"
    if [ ! -f "$font_path" ]; then
      ${pkgs.curl}/bin/curl -L \
        -o "$font_path" \
        "https://github.com/kvndrsslr/sketchybar-app-font/releases/download/v2.0.5/sketchybar-app-font.ttf"
    fi

    lua_dir="${config.home.homeDirectory}/.local/share/sketchybar_lua"
    if [ ! -f "$lua_dir/sketchybar.so" ]; then
      tmp_dir="$(/usr/bin/mktemp -d)"
      ${pkgs.git}/bin/git clone https://github.com/FelixKratz/SbarLua.git "$tmp_dir/SbarLua"
      (cd "$tmp_dir/SbarLua" && ${pkgs.gnumake}/bin/make install)
      /bin/rm -rf "$tmp_dir"
    fi

    helpers_src="${config.xdg.configHome}/sketchybar/helpers"
    helpers_dst="${config.home.homeDirectory}/.local/share/sketchybar/helpers"
    if [ -d "$helpers_src" ]; then
      if [ -e "$helpers_dst" ]; then
        /bin/chmod -R u+w "$helpers_dst" || true
        /bin/rm -rf "$helpers_dst"
      fi
      /bin/mkdir -p "$helpers_dst"
      /bin/cp -R "$helpers_src"/. "$helpers_dst"/
      /bin/chmod -R u+w "$helpers_dst"
      (cd "$helpers_dst" && CC=/usr/bin/clang ${pkgs.gnumake}/bin/make)
    fi
  '';
}
