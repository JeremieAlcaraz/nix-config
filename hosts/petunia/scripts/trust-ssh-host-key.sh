#!/usr/bin/env bash
set -euo pipefail
MODE="${1:-dry-run}"
CONFIRMATION="${2:-}"
CONFIRM=TRUST-PETUNIA-SSH-HOST-KEY
known_hosts="${HOME}/.ssh/known_hosts"
identities=(petunia host.tailnet.example 192.0.2.20)
case "$MODE" in
  dry-run)
    printf 'DRY RUN: retrieve Petunia ED25519 host key through authenticated Tailscale SSH and add exact aliases to %s.\n' "$known_hosts"
    exit 0 ;;
  apply) [[ "$CONFIRMATION" == "$CONFIRM" ]] || { echo "exact confirmation required: $CONFIRM" >&2; exit 2; } ;;
  *) echo "usage: $0 [dry-run|apply] [confirmation]" >&2; exit 2 ;;
esac
pub=$(tailscale ssh root@petunia 'cat /etc/ssh/ssh_host_ed25519_key.pub')
read -r kind material _ <<<"$pub"
[[ "$kind" == ssh-ed25519 && "$material" =~ ^[A-Za-z0-9+/=]+$ ]] || { echo 'invalid Petunia host key received' >&2; exit 1; }
mkdir -p "$(dirname "$known_hosts")"
touch "$known_hosts"
chmod 0600 "$known_hosts"
for identity in "${identities[@]}"; do
  existing=$(ssh-keygen -F "$identity" -f "$known_hosts" 2>/dev/null | awk '!/^#/ {print $2" "$3}' | sort -u || true)
  if [[ -n "$existing" && "$existing" != "$kind $material" ]]; then
    echo "refusing mismatched existing SSH host key for $identity" >&2
    exit 1
  fi
  if [[ -z "$existing" ]]; then printf '%s %s %s\n' "$identity" "$kind" "$material" >>"$known_hosts"; fi
done
printf '%s\n' 'Petunia SSH host key trusted from authenticated Tailscale SSH evidence.'
