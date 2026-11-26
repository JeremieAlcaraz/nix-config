#!/usr/bin/env bash
set -euo pipefail
umask 077
[[ $(hostname) == primrose && $(id -u) == 0 && $(uname -m) == x86_64 ]]
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

sha_check() { printf '%s  %s\n' "$1" "$2" | sha256sum --check --status; }
fetch() { curl --fail --silent --show-error --location --proto '=https' --proto-redir '=https' --max-time 120 "$1" -o "$2"; }
unpack_one() {
  local member
  member=$(tar -tzf "$1" | awk -F/ -v n="$2" '$NF == n { print }')
  [[ $member == "$2" || $member == "./$2" ]]
  tar -xOzf "$1" "$member" > "$work/$2"
  chmod 0700 "$work/$2"
}
check_version() {
  local text
  text=$("$2" --version 2>&1)
  case "$1" in
    tuios) [[ $text == *0.12.1* && $text == *850335c0* ]] ;;
    starship) [[ $text == *'starship 1.27.0'* ]] ;;
  esac
}

# Same pins as the Jasmine workspace. Refuse an existing foreign executable.
for tool in tuios starship; do
  target=/usr/local/bin/$tool
  case "$tool" in
    tuios)
      fetch https://github.com/Gaurav-Gosain/tuios/releases/download/v0.12.1/tuios_0.12.1_Linux_x86_64.tar.gz "$work/tuios.tar.gz"
      unpack_one "$work/tuios.tar.gz" tuios
      sha_check 179428196b19998a5d43e493877c3b6c9f80991efc1c8352ee50ee9adcdbcc63 "$work/tuios" ;;
    starship)
      fetch https://github.com/starship/starship/releases/download/v1.27.0/starship-x86_64-unknown-linux-musl.tar.gz "$work/starship.tar.gz"
      sha_check 10c8eb4cb3b761d9bf59ea828444c2dab36c900b7d69a69e08814b286969df89 "$work/starship.tar.gz"
      unpack_one "$work/starship.tar.gz" starship ;;
  esac
  check_version "$tool" "$work/$tool"
  if [[ -e $target || -L $target ]]; then
    [[ -f $target && ! -L $target ]] && cmp -s "$work/$tool" "$target"
  else
    staged=$(mktemp /usr/local/bin/.primrose-dev-tool.XXXXXX)
    install -m 0755 "$work/$tool" "$staged"
    if ! ln "$staged" "$target"; then rm -f "$staged"; exit 1; fi
    rm -f "$staged"
  fi
  check_version "$tool" "$target"
  printf '%s verified\n' "$tool"
done
