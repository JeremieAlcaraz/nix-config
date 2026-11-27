{ config, lib, ... }:

let
  homeDir = config.home.homeDirectory;
  rcloneBin = "/usr/local/bin/rclone";
  remote = "gdrive_root:";
  mountPoint = "${homeDir}/gdrive";
  logDir = "${homeDir}/Library/Logs/rclone";
  configFile = "${homeDir}/.config/rclone/rclone.conf";
  repoConfigFile = "${homeDir}/c/dotfiles/rclone/rclone.conf";
  # Nom affiché dans Réglages > Ouverture et extensions (= nom de l'exécutable).
  displayWrapper = ".local/libexec/marigold-launch-agents/Montage Google Drive";
in
{
  # Google Drive on Marigold via rclone nfsmount.
  #
  # Notes:
  # - We intentionally use /usr/local/bin/rclone, installed with the official
  #   rclone installer, because Homebrew disables macOS mount support.
  # - The OAuth config is a secret-bearing file kept out of the Nix store and
  #   symlinked directly from ~/code/dotfiles/rclone/rclone.conf.

  home.activation.ensureRcloneGDrive = lib.hm.dag.entryAfter [ "writeBoundary" ] ''
    mkdir -p "${mountPoint}" "${logDir}" "${homeDir}/.config/rclone"

    if [ -f "${repoConfigFile}" ]; then
      if [ -e "${configFile}" ] && [ ! -L "${configFile}" ]; then
        stamp="$(date +%Y%m%d-%H%M%S)"
        mv "${configFile}" "${configFile}.backup-$stamp"
        echo "rclone: config existante sauvegardée -> ${configFile}.backup-$stamp"
      fi
      ln -sfn "${repoConfigFile}" "${configFile}"
      chmod 700 "${homeDir}/.config/rclone" || true
      chmod 600 "${repoConfigFile}" || true
    else
      echo "rclone: config absente (${repoConfigFile}); lance 'rclone config' avant d'activer le montage."
    fi

    if [ ! -x "${rcloneBin}" ]; then
      echo "rclone: ${rcloneBin} introuvable ou non exécutable. Installe avec: sudo -v ; curl https://rclone.org/install.sh | sudo bash"
    fi
  '';

  home.file.".local/bin/gdrive-mount" = {
    text = ''
      #!/usr/bin/env bash
      set -euo pipefail

      exec "${rcloneBin}" nfsmount "${remote}" "${mountPoint}" \
        --config "${configFile}" \
        --vfs-cache-mode full \
        --vfs-cache-max-size 2G \
        --dir-cache-time 1h \
        --volname "Google Drive" \
        "$@"
    '';
    executable = true;
  };

  home.file.".local/bin/gdrive-unmount" = {
    text = ''
      #!/usr/bin/env bash
      set -euo pipefail

      launchctl bootout gui/$(id -u) "${homeDir}/Library/LaunchAgents/com.jeremie.rclone-gdrive.plist" 2>/dev/null || true
      umount "${mountPoint}" 2>/dev/null || diskutil unmount "${mountPoint}"
    '';
    executable = true;
  };

  home.file.".local/bin/gdrive-status" = {
    text = ''
      #!/usr/bin/env bash
      set -euo pipefail

      echo "LaunchAgent:"
      launchctl print gui/$(id -u)/com.jeremie.rclone-gdrive 2>/dev/null | sed -n '1,80p' || true
      echo
      echo "Mount:"
      mount | grep -F "${mountPoint}" || echo "not mounted"
    '';
    executable = true;
  };

  home.file.${displayWrapper} = {
    text = ''
      #!/bin/bash
      exec "${rcloneBin}" "$@"
    '';
    executable = true;
  };

  launchd.agents.rclone-gdrive = {
    enable = true;
    config = {
      Label = "com.jeremie.rclone-gdrive";
      ProgramArguments = [
        "${homeDir}/${displayWrapper}"
        "nfsmount"
        remote
        mountPoint
        "--config"
        configFile
        "--vfs-cache-mode"
        "full"
        "--vfs-cache-max-size"
        "2G"
        "--dir-cache-time"
        "1h"
        "--volname"
        "Google Drive"
        "--log-level"
        "INFO"
        "--log-file"
        "${logDir}/gdrive.log"
      ];
      RunAtLoad = true;
      KeepAlive = true;
      ProcessType = "Interactive";
      EnvironmentVariables = {
        HOME = homeDir;
        PATH = "/usr/local/bin:/opt/homebrew/bin:/opt/homebrew/sbin:/usr/bin:/bin:/usr/sbin:/sbin";
        XDG_CONFIG_HOME = "${homeDir}/.config";
      };
      StandardOutPath = "${logDir}/stdout.log";
      StandardErrorPath = "${logDir}/stderr.log";
    };
  };
}
