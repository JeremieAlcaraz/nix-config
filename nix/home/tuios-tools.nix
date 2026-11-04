# Popups TUIOS (worktrees, urls) et relais tuios-open sur Marigold.
#
# Révision et vendorHash : ops/tuios-tools/release.json, source unique partagée
# avec l'installation épinglée de Jasmine. Le relais : LaunchAgent à la demande
# sur un socket Unix privé, voir hosts/marigold/services/tuios-open/README.md.
{ config, lib, pkgs, ... }:

let
  release = builtins.fromJSON (builtins.readFile ../../ops/tuios-tools/release.json);
  short = builtins.substring 0 7 release.rev;
  home = config.home.homeDirectory;
  socketDir = "${home}/.local/state/tuios-open";
  logDir = "${home}/.local/log/tuios-open";

  tuiosTools = pkgs.unstable.buildGoModule {
    pname = "tuios-tools";
    version = short;
    src = builtins.fetchGit {
      url = release.repo;
      inherit (release) rev;
    };
    inherit (release.nix) vendorHash;
    subPackages = map (tool: "cmd/${tool}") release.tools;
    env.CGO_ENABLED = "0";
    ldflags = [ "-s" "-w" "-X main.version=${short}" ];
    # Les tests tournent dans le dépôt ; ici, le chemin du dossier de
    # construction peut dépasser la longueur maximale d'un socket Unix.
    doCheck = false;
  };
in
{
  home.file = lib.listToAttrs (map (tool: {
    name = ".local/bin/${tool}";
    value = {
      source = "${tuiosTools}/bin/${tool}";
      force = true;
    };
  }) release.tools);

  # launchd crée le socket, pas son dossier : privé avant le chargement.
  home.activation.tuiosOpenDirs = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
    run mkdir -p ${socketDir} ${logDir}
    run chmod 700 ${socketDir} ${logDir}
  '';

  launchd.agents.tuios-open = {
    enable = true;
    config = {
      Label = "com.jeremiealcaraz.tuios-open";
      ProgramArguments = [ "${tuiosTools}/bin/tuios-open" "serve" ];
      inetdCompatibility.Wait = false;
      Sockets.Listener = {
        SockPathName = "${socketDir}/open.sock";
        SockPathMode = 384; # 0600
      };
      StandardErrorPath = "${logDir}/error.log";
    };
  };
}
