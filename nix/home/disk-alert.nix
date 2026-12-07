# Alerte d'espace disque sur Marigold : notification macOS quand l'espace
# disponible du volume système passe sous un seuil.
#
# L'espace mesuré est celui que le Finder affiche comme « disponible »
# (NSURLVolumeAvailableCapacityForImportantUsageKey), purgeable compris :
# les snapshots Time Machine locaux font varier `df` d'une vingtaine de Go
# et déclencheraient de fausses alertes. Repli sur `df` si la lecture échoue.
#
# Désactiver : passer `enable = false` ci-dessous puis `darwin-rebuild switch`.
{ config, lib, pkgs, ... }:

let
  seuilGo = 30;         # seuil d'alerte, en Go (base 1000, comme le Finder)
  rappelHeures = 6;     # au plus une notification toutes les N heures
  stateDir = "${config.xdg.stateHome}/disk-alert";

  diskAlert = pkgs.writeShellScript "disk-alert" ''
    set -u
    etat="${stateDir}/derniere-alerte"

    octets=$(/usr/bin/osascript -l JavaScript -e '
      ObjC.import("Foundation");
      const url = $.NSURL.fileURLWithPath("/");
      const v = Ref();
      url.getResourceValueForKeyError(v, $.NSURLVolumeAvailableCapacityForImportantUsageKey, null);
      String(v[0].longLongValue);
    ' 2>/dev/null)
    case "$octets" in
      ""|*[!0-9]*) octets=$(( $(/bin/df -k / | /usr/bin/awk 'NR==2 {print $4}') * 1024 )) ;;
    esac
    libre_go=$(( octets / 1000000000 ))

    if [ "$libre_go" -lt ${toString seuilGo} ]; then
      maintenant=$(/bin/date +%s)
      dernier=$(/bin/cat "$etat" 2>/dev/null || echo 0)
      if [ $(( maintenant - dernier )) -ge ${toString (rappelHeures * 3600)} ]; then
        /usr/bin/osascript -e "display notification \"Il reste ''${libre_go} Go disponibles (seuil : ${toString seuilGo} Go).\" with title \"Espace disque faible\" sound name \"Funk\""
        echo "$maintenant" > "$etat"
      fi
    else
      /bin/rm -f "$etat"   # repassé au-dessus du seuil : alerte réarmée
    fi
    echo "$(/bin/date '+%F %T') ''${libre_go} Go disponibles"
  '';
in
{
  home.activation.diskAlertDirs = lib.hm.dag.entryBefore [ "setupLaunchAgents" ] ''
    run mkdir -p ${stateDir}
  '';

  launchd.agents.disk-alert = {
    enable = true;
    config = {
      Label = "com.jeremiealcaraz.disk-alert";
      ProgramArguments = [ "${diskAlert}" ];
      StartInterval = 3600; # toutes les heures
      RunAtLoad = true;
      ProcessType = "Background";
      StandardOutPath = "${stateDir}/disk-alert.log";
      StandardErrorPath = "${stateDir}/disk-alert.err.log";
    };
  };
}
