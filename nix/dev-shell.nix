{ pkgs }:

pkgs.mkShell {
  name = "infra-nix-tools";

  packages = with pkgs; [
    age
    git
    jq
    mkpasswd
    openssl
    packer
    sops
  ];

  shellHook = ''
    echo "Nix tooling shell for infra"
    echo "Repository operations remain available through: just --list"
  '';
}
