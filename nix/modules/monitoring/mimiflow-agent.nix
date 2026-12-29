# Agent MimiFlow : envoie chaque minute l'état des automatisations de l'hôte, en lecture seule.
# Même code et mêmes unités que sur les hôtes Debian (ops/mimiflow/install-agent.sh).
{ config, pkgs, ... }:

let
  host = config.networking.hostName;
  index = builtins.fromJSON (builtins.readFile ../../../hosts/automations.json);
  settings = pkgs.writeText "mimiflow-agent.json" (builtins.toJSON {
    url = "https://host.tailnet.example/api/reports";
    inherit host;
    services = builtins.filter (service: service.host == host) index.services;
  });
  agent = pkgs.runCommand "mimiflow-agent" { } ''
    install -Dm644 ${../../../ops/mimiflow/agent/agent.py} $out/lib/agent.py
    install -Dm644 -t $out/lib/systemd/system \
      ${../../../ops/mimiflow/agent}/mimiflow-agent.service \
      ${../../../ops/mimiflow/agent}/mimiflow-agent.timer
  '';
in
{
  systemd.packages = [ agent ];
  systemd.services.mimiflow-agent = {
    path = [ config.systemd.package ];
    serviceConfig.ExecStart = [
      "" # remplace le chemin Debian
      "${pkgs.python3}/bin/python3 -I ${agent}/lib/agent.py --config ${settings}"
    ];
  };
  systemd.timers.mimiflow-agent.wantedBy = [ "timers.target" ];
}
