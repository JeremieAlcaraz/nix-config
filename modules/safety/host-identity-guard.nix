# ============================================================================
# Garde-fou d'identité host
# ---------------------------------------------------------------------------
# Empêche d'activer localement une configuration NixOS destinée à un autre host.
# Exemple refusé sur magnolia : `nixos-rebuild switch --flake .#myosotis`.
# Les builds non destructifs (`nix build .#nixosConfigurations.<host>...`) ne sont
# pas concernés, car ce check est exécuté par switch-to-configuration.
# ============================================================================

{ config, lib, pkgs, ... }:

let
  cfg = config.infra.safety.hostIdentityGuard;
  expectedHost = config.networking.hostName;
in
{
  options.infra.safety.hostIdentityGuard.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = ''
      Refuse l'activation locale d'une configuration NixOS si le hostname
      runtime ne correspond pas à networking.hostName.
    '';
  };

  config = lib.mkIf cfg.enable {
    system.preSwitchChecks.hostIdentityGuard = ''
      expected_host=${lib.escapeShellArg expectedHost}
      runtime_host="$(${pkgs.nettools}/bin/hostname 2>/dev/null || true)"
      runtime_host_short="''${runtime_host%%.*}"

      if [ -n "$runtime_host_short" ] && [ "$runtime_host_short" != "$expected_host" ]; then
        printf '%s\n' \
          "" \
          "ERREUR: refus d'appliquer la configuration NixOS '$expected_host' sur le host runtime '$runtime_host_short'." \
          "" \
          "Cette garde évite d'écrire localement une génération système destinée à un autre host." \
          "" \
          "Pour reconstruire ce host :" \
          "  sudo nixos-rebuild switch --flake .#$runtime_host_short" \
          "" \
          "Pour déployer '$expected_host', exécuter le switch sur le host cible :" \
          "  ssh $expected_host 'cd /etc/nixos && sudo git fetch origin && sudo git reset --hard origin/main && sudo nixos-rebuild switch --flake .#$expected_host'" \
          "" >&2
        exit 1
      fi
    '';
  };
}
