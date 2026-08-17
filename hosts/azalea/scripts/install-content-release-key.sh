#!/usr/bin/env bash
set -euo pipefail

PUBLIC_KEY_FILE="${1:-}"
HOST="${AZALEA_SSH_HOST:-azalea}"
if [[ -z "$PUBLIC_KEY_FILE" || ! -f "$PUBLIC_KEY_FILE" ]]; then
  echo "usage: install-content-release-key.sh PUBLIC_KEY_FILE" >&2
  exit 2
fi

public_key="$(cat "$PUBLIC_KEY_FILE")"
[[ "$public_key" == ssh-ed25519\ * ]] || { echo "expected an Ed25519 public key" >&2; exit 2; }
[[ "$public_key" != *$'\n'* ]] || { echo "public key must be one line" >&2; exit 2; }

ssh -o BatchMode=yes -o ConnectTimeout=15 "root@${HOST}" \
  "install -d -m 0700 /root/.ssh; touch /root/.ssh/authorized_keys; chmod 0600 /root/.ssh/authorized_keys; grep -qxF -- '$public_key' /root/.ssh/authorized_keys || printf '%s\\n' '$public_key' >> /root/.ssh/authorized_keys"

printf 'Azalea content-release public key installed (fingerprint: ' >&2
printf '%s\n' "$public_key" | ssh-keygen -lf - | awk '{print $2}' >&2
printf 'ok\n' >&2
